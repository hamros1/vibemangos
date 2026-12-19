/**
 * The spell effects of a player's cast beyond damage, healing and auras (`dmangos.world.spells.spellhandlers`
 * keeps those), mixed into `dmangos.world.character.Character`: what a fight is about (threat, taunts,
 * leaving every fight), moving at once (charging, leaping), taking power and health (burns, drains, leeches),
 * extra swings, removing a mechanic's auras, distracting, the hunters' traps, and getting unstuck.
 *
 * Each does what CMaNGOS's `Spell::Effect...` does, and tells the clients as it does: the combat log's
 * `SMSG_SPELLLOGEXECUTE` (`dmangos.world.spells.casting.executeLog`), the damage and heal logs, a charge's
 * `SMSG_MONSTER_MOVE`. A creature's half (its threat list, its taunts) is `dmangos.world.creatures.ai`'s.
 */
module dmangos.world.spells.effecthandlers;

import std.typecons : Flag, No, Yes;
import dmangos.clientversion : isTbc, isWotlk;

import dmangos.world.objects.movement : Position;
import dmangos.protocol.gameobject : gameObjectSpawnAnim;
import dmangos.protocol.spell : feignDeathResisted;
import dmangos.world.combat.unit : SwingRetaliationReply;
import dmangos.world.spells.casting : TargetMask;

/// `BASE_CHARGE_SPEED`: yards a second of a charge whose spell has no speed of its own.
enum float baseChargeSpeed = 27;

/// How far a leap looks ahead at a time, and the steepest slope it climbs (CMaNGOS's
/// `TARGET_LOCATION_CASTER_FRONT_LEAP`).
enum float leapStep = 2, leapMaxSlope = 50; // yards, degrees

/**
 * Where a leap (Blink) of `distance` yards along `from`'s facing ends: step by step, each step on the ground
 * (`groundAt` near a height; NaN where there is none), clear of what is built (`clear`), and no steeper than
 * `leapMaxSlope`; the last good step is where it lands, `from` itself if the first is not.
 */
Position leapDestination(Position from, float distance, scope float delegate(float x, float y, float z) groundAt,
    scope bool delegate(Position a, Position b) clear)
{
    import std.math : atan, ceil, cos, isNaN, PI, sin;

    if (distance <= 0)
        return from;
    const steps = cast(uint) ceil(distance / leapStep);
    const dx = distance * cos(from.orientation) / steps, dy = distance * sin(from.orientation) / steps;
    const stepLength = distance / steps;
    Position at = from;
    foreach (_; 0 .. steps)
    {
        auto next = Position(at.x + dx, at.y + dy, at.z + 1, from.orientation);
        const ground = groundAt(next.x, next.y, next.z);
        if (isNaN(ground))
            break; // no ground to land on (a cliff's edge, water: CMaNGOS swims on; here it stops)
        next.z = ground;
        if (!clear(at, next))
            break;
        const climb = next.z > at.z ? next.z - at.z : at.z - next.z;
        if (atan(climb / stepLength) > leapMaxSlope * PI / 180)
            break;
        at = next;
    }
    return at;
}

///
unittest
{
    import std.math : isClose, isNaN;

    const start = Position(0, 0, 10, 0); // facing +x
    float flat(float, float, float) { return 10; }
    bool open(Position, Position) { return true; }
    auto end = leapDestination(start, 20, &flat, &open);
    assert(isClose(end.x, 20) && isClose(end.y, 0, 0.0, 1e-4) && end.z == 10, "the whole way on flat ground");

    // A wall at x = 7: the last step before it.
    bool wall(Position a, Position b) { return b.x < 7; }
    end = leapDestination(start, 20, &flat, &wall);
    assert(isClose(end.x, 6), "stopped before the wall");

    // A cliff's edge at x = 9 (no ground after), and a steep rise at x = 13.
    float cliff(float x, float, float) { return x > 9 ? float.nan : 10; }
    assert(isClose(leapDestination(start, 20, &cliff, &open).x, 8));
    float rise(float x, float, float) { return x > 13 ? 20 : 10; }
    assert(isClose(leapDestination(start, 20, &rise, &open).x, 12), "too steep to climb");
}

/// See the module documentation.
final class SpellEffects
{
    import dmangos.world.spells.aurahandlers : PlayerAuras;
    import dmangos.world.character.death : Death;
    import dmangos.world.combat.combathandlers : Melee;
    import dmangos.world.session.movementhandlers : PlayerMovement;
    import dmangos.world.creatures.pethandlers : Pets;
    import dmangos.world.combat.pvp : PvP;
    import dmangos.world.spells.spellhandlers : Spells;
    import dmangos.world.character.taxihandlers : Taxi;
    import dmangos.world.character.teleport : Travel;
    import dmangos.world.character.roles : peer, PlayerInWorld;
    import dmangos.world.character : Character, PlayerDirectory;
    import dmangos.world.core.idsource : IdSource;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.objects.ships : Ships;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.bytes;

    private PlayerInWorld me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        PlayerAuras auras;
        Death death;
        Melee melee;
        PlayerMovement movement;
        Pets pets;
        PvP pvp;
        Spells spells;
        Taxi taxi;
        Travel travel;
    }

    // What it uses of the world, handed at construction.
    private WorldEnvironment env;
    private Ships fleet;
    private IdSource ids;
    private PlayerDirectory players;

    ///
    this(Character me, WorldEnvironment env, Ships fleet, IdSource ids, PlayerDirectory players)
    {
        this.me = me;
        this.character = me;
        this.env = env;
        this.fleet = fleet;
        this.ids = ids;
        this.players = players;
    }

    import std.math : atan2, cos, isNaN, sin, sqrt;
    import dmangos.bytes : ByteWriter;
    import dmangos.world.spells.auras : Aura, AuraType;
    import dmangos.world.spells.effecthandlers : baseChargeSpeed;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.core.defines : Power, UnitFlags;
    import dmangos.world.combat.relations : canAttack;
    import dmangos.world.spells.modifiers : SpellModOp;
    import dmangos.world.objects.gameobject : GameObject;
    import dmangos.world.objects.movement : Position;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.world.spells.casting : executeTarget, SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.protocol.spell : executeLog, healLog, energizeLog;
    import dmangos.world.spells.ids;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.combat.unit : UnitKind, UnitRef;
    import dmangos.protocol.updatefields;

    /// 2.4.3's Misdirection, 3.3.5a's Tricks of the Trade (effect 130): the spell, the ally the threat goes to, its share.
    private struct ThreatRedirect
    {
        uint spell;
        ulong ally;
        uint percent;
    }

    private ThreatRedirect redirect;

    /// Effect 130 of `spell` cast on `ally`: the threat this player causes goes to it, `percent` of it, while the spell's
    /// aura (or its follow-up's: Misdirection's 35079 once it is used, Tricks of the Trade's 59628) is on this player
    /// (TrinityCore 3.3.5 `EffectRedirectThreat`, its Misdirection and Tricks of the Trade scripts).
    package(dmangos.world) void redirectThreat(uint spell, ulong ally, uint percent)
    {
        redirect = ThreatRedirect(spell, ally, percent > 100 ? 100 : percent);
    }

    /// The ally this player's threat goes to (0: none), and its share of it (`redirectThreat`).
    package(dmangos.world) ulong threatRedirect(out float share)
    {
        share = 0;
        if (!redirect.spell)
            return 0;
        // (Vigilance's 59665 is no aura: it lasts while its 50720 does)
        const followUp = redirect.spell == 34_477 ? 35_079 : redirect.spell == 57_934 ? 59_628
            : redirect.spell == 59_665 ? 50_720 : 0;
        if (me.state is null || (me.state.auras.find(redirect.spell) is null
                && (!followUp || me.state.auras.find(followUp) is null)))
        {
            redirect = ThreatRedirect.init; // (its time is up)
            return 0;
        }
        share = redirect.percent / 100.0f;
        return redirect.ally;
    }

    /// The combat log's line of effect `i` of `spell` on its target (`dmangos.world.spells.damage.logExecute`).
    private void logExecute(const(SpellInfo)* spell, size_t i, const(ubyte)[] targetData)
    {
        import dmangos.world.spells.caster : Caster;
        static import dmangos.world.spells.damage;

        auto caster = Caster.of(character);
        dmangos.world.spells.damage.logExecute(caster, spell, i, targetData);
    }

    /// The player `guid` on this map: this one, or another online here; null if neither.
    private typeof(character) playerHere(ulong guid)
    {
        if (guid == me.state.guid)
            return character;
        auto other = players.onlinePlayer(guid);
        return other !is null && other.state !is null && other.map is me.map ? other : null;
    }

    /// The living creature `guid` here, with its AI; null if none.
    private Creature livingCreature(ulong guid)
    {
        auto creature = cast(Creature) me.map.findObject(guid);
        return creature !is null && creature.alive && creature.ai !is null ? creature : null;
    }

    // -----------------------------------------------------------------------
    // Threat and taunts
    // -----------------------------------------------------------------------

    /**
     * `SPELL_EFFECT_THREAT` (Distracting Shot, Cower, Feint): the creature's threat of this player changes by
     * `value`, times the player's threat auras for the spell's school (`MOD_THREAT`). Threat added pulls it into a
     * fight; threat taken never leaves less than none, and a creature not fighting the player is left alone.
     */
    package void threatEffect(const(SpellInfo)* spell, size_t i, ulong target, int value)
    {
        auto creature = livingCreature(target);
        if (creature is null || creature.petOwner || !me.state.alive)
            return;
        const school = spell.casting.school;
        const amount = value * (school < 7 ? me.state.damageMods.threat[school] : 1);
        const had = creature.ai.threatOf(me.state.guid);
        if (amount > 0)
        {
            creature.ai.attackedBy(me.unit);
            creature.ai.addThreat(me.unit, amount);
        }
        else if (had > 0)
            creature.ai.addThreat(me.unit, amount < -had ? -had : amount);
        else
            return;
        me.map.wake(creature.guid);
        logExecute(spell, i, executeTarget(target));
    }

    /**
     * Out of every fight at once (CMaNGOS's `CombatStop`: Vanish, Divine Intervention, a successful Feign
     * Death): the player stops attacking, every creature fighting it forgets it, and it is out of combat.
     */
    package(dmangos.world) void leaveAllFights()
    {
        melee.stop(No.clientInitiated);
        foreach (guid; melee.threatenedBy.keys)
            if (auto creature = livingCreature(guid))
                creature.ai.forget(me.state.guid);
        melee.threatenedBy = null;
        melee.combatUntil = env.now();
        const flags = me.state.values.unitFlags;
        if (flags & UnitFlags.inCombat)
        {
            me.state.values.set!UNIT_FIELD_FLAGS(flags & ~UnitFlags.inCombat);
            pvp.pvpLeftCombat();
        }
        me.flushPlayerChanges();
    }

    /**
     * The enemies' casts at this player stop (CMaNGOS's `InterruptSpellsCastedOnMe`): within 100 yd, a creature's
     * or a player's cast or channel at it; with `inFlight` (Vanish, Divine Intervention) a player's missiles on
     * their way to it too.
     */
    private void interruptCastsAtMe(bool inFlight)
    {
        import dmangos.world.combat.relations : canAttack;
        import dmangos.world.spells.casting : SpellCastResult;

        enum float reach = 100;
        const mine = melee.relatingNow(); // the player's relating
        foreach (creature; me.map.creaturesNear(me.state.position, reach))
            if (creature.alive && creature.ai !is null && creature.ai.castingAt(me.state.guid)
                    && canAttack(mine, creature.ai.relatingOf, env.clientData))
                creature.ai.interruptCast();
        foreach (u; me.map.playersNear(me.state.position, reach))
        {
            auto other = u.session;
            if (other is null || other is character || other.state is null || !canAttack(mine, other.melee.relatingNow(), env.clientData))
                continue;
            if (other.spells.generic.active && other.spells.generic.targets.unit == me.state.guid)
                other.spells.interruptCast(SpellCastResult.interrupted);
            if (other.spells.channel.spell !is null && other.spells.channel.target == me.state.guid)
                other.spells.channel.end(Yes.cancelled);
            if (inFlight)
            {
                import std.algorithm.iteration : filter;
                import std.array : array;

                other.spells.pendingHits = other.spells.pendingHits.filter!(h => h.target != me.state.guid).array;
            }
        }
    }

    /**
     * `SPELL_EFFECT_SANCTUARY` (Vanish, Divine Intervention): the target leaves every fight, the enemies' spells
     * at it stop, even those on their way; Vanish frees its rogue of what roots or slows it as well ("Also breaks
     * movement impairing effects": its tooltip; its 18461 is in no Spell.dbc).
     */
    package void sanctuary(const(SpellInfo)* spell, size_t i, ulong target)
    {
        enum uint familyRogue = 8;
        enum ulong vanish = 0x800;
        auto who = playerHere(target);
        if (who is null)
            return;
        who.effects.interruptCastsAtMe(inFlight: true);
        who.effects.leaveAllFights();
        if (spell.casting.spellFamilyName == familyRogue && (spell.casting.spellFamilyFlags & vanish))
            who.classRules.breakMovementImpairing();
        logExecute(spell, i, executeTarget(target));
    }

    /// A creature's `SPELL_EFFECT_SANCTUARY` at this player (Aspect of Arlokk): it leaves every fight (`EffectSanctuary`).
    package void sanctuaryByCreature(const(SpellInfo)* spell, size_t i, ulong caster)
    {
        if (me.state is null)
            return;
        interruptCastsAtMe(inFlight: true);
        leaveAllFights();
    }

    /// A successful Feign Death lasts: creatures leave the player alone (`untouchable`).
    package(dmangos.world) bool feigningDeath;

    /**
     * `SPELL_AURA_FEIGN_DEATH` began (`apply`) or ended (CMaNGOS's `HandleFeignDeath`, `SetFeignDeath`). It may
     * be seen through: the roll of the player's own spell missing the highest-level creature fighting it; then
     * `SMSG_FEIGN_DEATH_RESISTED` and it only stops attacking. Otherwise it leaves every fight, its casts and
     * shots stop, and creatures leave it be until it stands up. Either way it looks dead while the aura lasts
     * (`UNIT_DYNFLAG_DEAD`, `AuraSet`).
     */
    void feignDeathAura(const Aura aura, bool apply)
    {
        import std.random : uniform01;
        import dmangos.world.spells.casting : spellMissChance;

        if (!apply)
        {
            if (!me.state.auras.has(AuraType.feignDeath))
                feigningDeath = false;
            return;
        }
        if (me.map is null) // loaded with the character: nobody fights it yet
            return cast(void)(feigningDeath = true);
        float resist = 0;
        foreach (guid; melee.threatenedBy.keys)
            if (auto creature = livingCreature(guid))
                if (!creature.petOwner)
                {
                    const chance = spellMissChance(me.state.level, creature.values.level, victimIsPlayer: false);
                    resist = chance > resist ? chance : resist;
                }
        // Less by the spell's hit modifiers (Improved Feign Death: "Reduces the chance your Feign Death ability will
        // be resisted by $s1%")
        resist -= spells.spellMod(SpellModOp.resistMissChance, aura.spell, 0.0f);
        if (spells.generic.active)
            spells.interruptCast(SpellCastResult.interrupted);
        spells.autoRepeat.stop();
        if (uniform01(me.map.random) * 100 < resist)
        {
            me.deliver(feignDeathResisted());
            melee.stop(No.clientInitiated);
            return;
        }
        feigningDeath = true;
        interruptCastsAtMe(inFlight: false); // (CMaNGOS's `HandleFeignDeath`: those on their way still land)
        leaveAllFights();
    }

    private float[ulong] fadedThreat; /// the threat Fade took from each creature, given back as it ends

    /**
     * `SPELL_AURA_MOD_TOTAL_THREAT` (Fade): while it lasts the player has its (negative) amount less threat with
     * every creature fighting it, never below none; as it ends that is given back (CMaNGOS's
     * `threatTemporaryFade`).
     */
    void fadeThreat(const Aura aura, size_t i, bool apply)
    {
        if (me.state is null || me.map is null || aura.caster != me.state.guid)
            return;
        if (apply)
        {
            foreach (guid; melee.threatenedBy.keys)
                if (auto creature = livingCreature(guid))
                {
                    const had = creature.ai.threatOf(me.state.guid);
                    const want = -float(aura.amount[i]);
                    const take = want < had ? want : had;
                    if (take <= 0)
                        continue;
                    creature.ai.addThreat(me.unit, -take);
                    fadedThreat[guid] = fadedThreat.get(guid, 0) + take;
                }
            return;
        }
        foreach (guid, took; fadedThreat)
            if (auto creature = livingCreature(guid))
                if ((me.state.guid in creature.ai.threatList) !is null)
                    creature.ai.addThreat(me.unit, took);
        fadedThreat = null;
    }

    /**
     * `SPELL_AURA_TRACK_CREATURES` (Track Beasts, Sense Demons), `SPELL_AURA_TRACK_RESOURCES` (Find Herbs, Find
     * Minerals, Find Treasure): the bit of the misc value's type (from 1) in `PLAYER_TRACK_CREATURES` or
     * `PLAYER_TRACK_RESOURCES`, for the minimap (CMaNGOS's `HandleAuraTrackCreatures`).
     */
    void trackingAura(const Aura aura, size_t i, bool apply)
    {
        if (aura.type(i) == AuraType.trackStealthed) // Track Hidden: `PLAYER_FIELD_BYTE_TRACK_STEALTHED`
        {
            enum ubyte trackStealthed = 0x02;
            const bytes = me.state.values.getByte!PLAYER_FIELD_BYTES(0);
            me.state.values.setByte!PLAYER_FIELD_BYTES(0, cast(ubyte)(me.state.auras.has(AuraType.trackStealthed)
                ? bytes | trackStealthed : bytes & ~trackStealthed));
            return;
        }
        const misc = aura.misc(i);
        if (misc < 1 || misc > 32)
            return;
        const bit = 1u << (misc - 1);
        if (aura.type(i) == AuraType.trackCreatures)
        {
            const now = me.state.values.get!PLAYER_TRACK_CREATURES;
            me.state.values.set!PLAYER_TRACK_CREATURES(apply ? now | bit : now & ~bit);
        }
        else
        {
            const now = me.state.values.get!PLAYER_TRACK_RESOURCES;
            me.state.values.set!PLAYER_TRACK_RESOURCES(apply ? now | bit : now & ~bit);
        }
    }

    /**
     * `SPELL_AURA_MOD_UNATTACKABLE` (Divine Intervention): as it begins the player leaves every fight; while any
     * lasts nothing may target it (`UNIT_FLAG_UNTARGETABLE`; CMaNGOS's `HandleModUnattackable`).
     */
    void unattackableAura(bool apply)
    {
        if (apply && me.map !is null)
            leaveAllFights();
        const flags = me.state.values.unitFlags;
        me.state.values.set!UNIT_FIELD_FLAGS(me.state.auras.has(AuraType.modUnattackable) ? flags | UnitFlags.untargetable
            : flags & ~UnitFlags.untargetable);
    }

    /// The attack power `victim`'s auras give a ranged attack at it (Hunter's Mark).
    package int rangedAttackerBonus(UnitRef victim)
    {
        final switch (victim.kind)
        {
        case UnitKind.none:
            return 0;
        case UnitKind.player:
            return victim.session.state.auras.total(AuraType.rangedAttackPowerAttackerBonus);
        case UnitKind.creature:
            return victim.creature.auras.total(AuraType.rangedAttackPowerAttackerBonus);
        }
    }

    // -----------------------------------------------------------------------
    // Drains over time
    // -----------------------------------------------------------------------

    /// A tick of this player's leech on `victim` (`dmangos.world.spells.auraapplication.leechTick`).
    package void leechTick(UnitRef victim, Aura aura, size_t i, uint damage)
    {
        import dmangos.world.spells.caster : Caster;
        static import dmangos.world.spells.auraapplication;

        auto caster = Caster.of(character);
        dmangos.world.spells.auraapplication.leechTick(caster, victim, aura, i, damage);
    }

    /// A tick of this player's mana leech on `victim` (`dmangos.world.spells.auraapplication.manaLeechTick`).
    package void manaLeechTick(UnitRef victim, Aura aura, size_t i, uint amount)
    {
        import dmangos.world.spells.caster : Caster;
        static import dmangos.world.spells.auraapplication;

        auto caster = Caster.of(character);
        dmangos.world.spells.auraapplication.manaLeechTick(caster, victim, aura, i, amount);
    }

    // -----------------------------------------------------------------------
    // What strikes back and what is shared
    // -----------------------------------------------------------------------

    /**
     * A swing `attacker` struck at this player was blocked: each `SPELL_AURA_PROC_TRIGGER_DAMAGE` aura that procs
     * on being struck (Holy Shield, Blessing of Sanctuary: `spell_proc_event` has them on a block only) rolls its
     * chance and hurts the attacker by its amount in its spell's school (`SMSG_SPELLNONMELEEDAMAGELOG`), a charge
     * used (CMaNGOS's `HandleProcTriggerDamageAuraProc`).
     */
    package(dmangos.world) void blockDamageProcs(UnitRef attacker,
        scope SwingRetaliationReply reply = null)
    {
        import std.random : uniform01;
        import dmangos.world.spells.aurahandlers : ProcFlag;
        import dmangos.protocol.spell : nonMeleeDamageLog;
        import dmangos.world.combat.unit : Blow, dealDamage;

        import dmangos.world.spells.classspells : ofFamily, SpellFamily;

        enum uint holyShieldIcon = 453;
        if (!attacker || me.state is null)
            return;
        Aura[] spent;
        foreach (aura; me.state.auras.list.dup)
        {
            if (!(aura.spell.casting.procFlags & ProcFlag.takeMeleeSwing))
                continue;
            foreach (i; 0 .. 3)
            {
                if (!(aura.effects & (1 << i)) || aura.type(i) != AuraType.procTriggerDamage || aura.amount[i] <= 0)
                    continue;
                if (uniform01(me.map.random) * 100 >= aura.spell.casting.procChance || !attacker.alive)
                    continue;
                const school = aura.spell.casting.school;
                // (2.4.3: by its damage modifiers, Improved Holy Shield's, and the percents of its school's damage)
                const fighter = attacker.fighter;
                const damage = !isTbc ? cast(uint) aura.amount[i] : spells.spellDamageFactors(cast(uint) spells
                    .spellMod(SpellModOp.damage, aura.spell, aura.amount[i]), school, fighter.creatureType,
                    fighter.damageTaken, fighter.damageTakenFlat);
                auto blow = Blow.spell(school);
                // Holy Shield: its damage causes 20% more threat (1.12's tooltip; spell_threat's flat 20 to 40 is not
                // it), 2.4.3's "35% additional threat".
                if (ofFamily(aura.spell, SpellFamily.paladin) && aura.spell.casting.spellIconId == holyShieldIcon)
                    blow.threat = isTbc ? 1.35f : 1.2f;
                if (reply !is null)
                {
                    const threat = school < 7 ? me.state.damageMods.threat[school] : 1;
                    reply(damage, school, aura.spell.id, blow.threat * threat);
                }
                else
                {
                    auras.tellAround(attacker.combatGuid, nonMeleeDamageLog(
                        attacker.combatGuid, me.state.guid, aura.spell.id, damage, school, 0, 0, No.periodic, 0, No.crit));
                    dealDamage(me.unit, attacker, damage, blow);
                }
                if (aura.charges && --aura.charges == 0)
                    spent ~= aura;
                me.state.auras.showCharges(aura, me.state.values);
            }
        }
        foreach (aura; spent)
            auras.removeAura(aura);
    }

    /**
     * `SPELL_AURA_SPLIT_DAMAGE_FLAT` (Blessing of Sacrifice) on this player: of `damage` of school `school` about
     * to hit it, up to each aura's amount goes to the aura's caster instead, if it is another player here and
     * alive (logged as the protected player's damage to it: CMaNGOS's split damage). Returns what was split off.
     */
    package uint splitDamage(uint school, ref uint damage)
    {
        import dmangos.protocol.spell : nonMeleeDamageLog;
        import dmangos.world.combat.unit : Blow, dealDamage;

        uint split;
        foreach (aura; me.state.auras.list.dup)
            foreach (i; 0 .. 3)
            {
                if (damage == 0 || !(aura.effects & (1 << i)) || aura.type(i) != AuraType.splitDamageFlat
                        || !(aura.misc(i) & (1 << school)) || aura.amount[i] <= 0 || aura.caster == me.state.guid)
                    continue;
                auto caster = playerHere(aura.caster);
                if (caster is null || !caster.state.alive)
                    continue;
                const take = damage < cast(uint) aura.amount[i] ? damage : cast(uint) aura.amount[i];
                damage -= take;
                split += take;
                auras.tellAround(caster.state.guid, nonMeleeDamageLog(caster.state.guid,
                    me.state.guid, aura.spell.id, take, school, 0, 0, No.periodic, 0, No.crit));
                dealDamage(UnitRef.init, caster.unit, take, Blow.spell(school));
            }
        return split;
    }

    // -----------------------------------------------------------------------
    // Moving at once
    // -----------------------------------------------------------------------

    /**
     * `SPELL_EFFECT_CHARGE` (Charge, Intercept, Feral Charge): the player runs to its target at the spell's
     * speed (27 yards a second if it has none) and stops at its reach, facing it: the clients are shown the run
     * (`SMSG_MONSTER_MOVE` of the player, which its own client follows too), and the player is where it ends.
     * At an enemy it starts attacking (CMaNGOS's `EffectCharge`, `MoveCharge`).
     */
    package void chargeEffect(const(SpellInfo)* spell, ulong target, Flag!"behind" behind = No.behind)
    {
        import dmangos.vmap.math : Vector3;
        import dmangos.world.creatures.motion : nextSplineId;
        import dmangos.world.spells.landing : chargeEnd;
        import dmangos.protocol.movement : monsterMove;
        import dmangos.world.objects.spline : MoveSpline, SplineFlags;

        auto victim = me.map.unit(target);
        if (!victim || target == me.state.guid || !me.state.alive)
            return;
        const from = me.state.position;
        Position end = chargeEnd(me.map, from, victim);
        if (behind) // 3.3.5a's Feral Charge - Cat: "Causes you to leap behind an enemy" (`TARGET_DEST_TARGET_BACK`)
        {
            import std.math : cos, sin, PI;

            enum gap = 1.5f;
            const at = victim.position, back = at.orientation + PI;
            end = Position(at.x + gap * cos(back), at.y + gap * sin(back), at.z, at.orientation);
        }
        if (end.distanceSq2d(from) >= 0.01f)
        {
            auto path = me.map.pathBetween(Vector3(from.x, from.y, from.z), Vector3(end.x, end.y, end.z));
            if (path.length < 2)
                path = [Vector3(from.x, from.y, from.z), Vector3(end.x, end.y, end.z)];
            path[0] = Vector3(from.x, from.y, from.z);
            const speed = spell.casting.speed > 0 ? spell.casting.speed : baseChargeSpeed;
            auto spline = MoveSpline(path, SplineFlags.runMode | SplineFlags.finalAngle, speed, nextSplineId(),
                end.orientation);
            me.map.sendToWatchers(character, monsterMove(me.state.guid, spline), Yes.includeSelf);
        }
        arriveAt(end);
        if (victim.kind == UnitKind.creature)
            melee.attack(victim.creature);
        else if (auto other = playerHere(target))
            if (canAttack(melee.relatingNow(), other.melee.relatingNow(), env.clientData))
                melee.attackPlayer(other);
    }

    /**
     * 3.3.5a's `SPELL_EFFECT_CAST_BUTTON` (Call of the Elements, of the Ancestors, of the Spirits): "Simultaneously
     * places up to 4 totems specified in the Totem Bar": the totem spells on its action buttons (132 and its misc
     * value on, as many as its second), each one known, cast at once; their mana is paid together first, and none
     * is cast without enough of it.
     */
    package void castButtons(const(SpellInfo)* spell, size_t i)
    {
        import dmangos.world.core.defines : maxActionButtons, Power;
        import dmangos.world.spells.casting : SpellTargets, TargetFlags;
        import dmangos.world.spells.ids : SpellEffect;

        enum firstTotemButton = 132;
        enum ubyte spellButton = 0; // (`ACTION_BUTTON_SPELL`: the packed button's high byte)
        const first = firstTotemButton + spell.miscValue[i], last = first + spell.casting.miscValueB[i];
        const(SpellInfo)*[] totems;
        int mana;
        foreach (b; first .. (last < maxActionButtons ? last : maxActionButtons))
        {
            const packed = me.state.actionButtons[b];
            const id = packed & 0xFF_FFFF;
            if (!id || (packed >> 24) != spellButton || !me.state.hasSpell(id))
                continue;
            if (auto totem = env.worldData.spells.spell(id))
                foreach (j; 0 .. 3)
                    if (totem.effect[j] >= SpellEffect.summonTotemSlot1 && totem.effect[j] <= SpellEffect.summonTotemSlot4)
                    {
                        totems ~= totem;
                        mana += spells.costOf(*totem);
                        break;
                    }
        }
        const have = cast(int) me.state.values.power(Power.mana);
        if (!totems.length || mana > have)
            return;
        me.state.values.setPower(Power.mana, have - mana);
        foreach (totem; totems) // (as `ClassRules.castCustom` does)
            spells.castSpell(totem, SpellTargets(TargetFlags.unit, me.state.guid), Yes.triggered, 0);
    }

    /// The server moved the player to `at` on its map (a charge): there for the map, and for its movement check.
    private void arriveAt(Position at)
    {
        me.state.movement.position = at;
        movement.checkpoint = at;
        movement.checkpointTime = env.now();
        me.map.relocated(character);
    }

    /**
     * `SPELL_EFFECT_LEAP` (Blink): the player is teleported its radius ahead along its facing, stopping before
     * what is built and where the ground falls away or climbs too steeply (`leapDestination`); without map
     * data the ground is taken as level.
     */
    package void leap(const(SpellInfo)* spell, size_t i)
    {
        import dmangos.world.spells.casting : radius;
        import dmangos.world.spells.landing : blinkEnd;

        const distance = spells.spellMod(SpellModOp.radius, spell, radius(*spell, i, env.clientData));
        travel.commandTeleport(me.state.mapId, blinkEnd(me.map, me.state.position, distance));
    }

    /**
     * `SPELL_EFFECT_STUCK` (Stuck, from the help menu): a ghost goes to its graveyard; the living hearth home if
     * the Hearthstone is in the bags and ready, else are nudged ten yards ahead (CMaNGOS's `EffectStuck`).
     */
    package void stuck()
    {
        import dmangos.world.character.player : DeathState;

        enum uint hearthstoneSpell = 8690, hearthstoneItem = 6948;
        if (taxi.flying)
            return;
        if (me.state.deathState == DeathState.ghost)
            return death.repopAtGraveyard();
        if (spells.cooldowns.ready(hearthstoneSpell) && me.state.inventory.count(hearthstoneItem) > 0)
            if (const hearth = env.worldData.spells.spell(hearthstoneSpell))
            {
                spells.castSpell(hearth, SpellTargets(TargetFlags.self, me.state.guid), Yes.triggered, 0);
                return;
            }
        auto at = me.state.position;
        at.x += 10 * cos(at.orientation);
        at.y += 10 * sin(at.orientation);
        const ground = me.map.groundHeight(at.x, at.y, at.z + 5, No.swim);
        import dmangos.world.core.terrain : invalidHeight;

        if (ground > invalidHeight)
            at.z = ground;
        travel.commandTeleport(me.state.mapId, at);
    }

    // -----------------------------------------------------------------------
    // Power and health
    // -----------------------------------------------------------------------

    /// A unit's power of `power` now, and whether that is its power at all (`dmangos.world.spells.damage.unitPower`).
    private bool powerOf(UnitRef who, Power power, out uint now)
    {
        import dmangos.world.spells.damage : unitPower;

        return unitPower(who, power, now);
    }

    /// The effect's multiplier (`EffectMultipleValue`) as the caster's talents make it (`SPELLMOD_MULTIPLE_VALUE`).
    package float multiplier(const(SpellInfo)* spell, size_t i)
    {
        return spells.spellMod(SpellModOp.multipleValue, spell, spell.casting.multipleValue[i]);
    }

    // -----------------------------------------------------------------------
    // Extra swings, mechanics, distraction
    // -----------------------------------------------------------------------

    package(dmangos.world) ubyte extraAttacks;          /// swings owed by Sword Specialization, Reckoning (`updateMeleeAttackingState`)
    package(dmangos.world) bool extraAttacksExecuting;  /// ... being swung: they grant no more of them




    /**
     * `SPELL_EFFECT_DISTRACT` (Distract): a creature out of combat stops, faces the spot thrown at and stands
     * so for `value` seconds (`CreatureAI.distract`; CMaNGOS's `EffectDistract`).
     */
    package void distract(const(SpellInfo)* spell, size_t i, ulong target, int value, const ref SpellTargets targets)
    {
        auto creature = livingCreature(target);
        if (creature is null || creature.ai.inCombat)
            return;
        const at = (targets.mask & TargetFlags.destLocation)
            ? Position(targets.dest[0], targets.dest[1], targets.dest[2]) : me.state.position;
        creature.ai.distract(at, value * 1000);
        logExecute(spell, i, executeTarget(target));
    }

    // -----------------------------------------------------------------------
    // The hunters' traps (`SPELL_EFFECT_SUMMON_OBJECT_SLOT1` .. 4)
    // -----------------------------------------------------------------------

    private ulong[4] trapSlots;   /// this player's traps by slot (fire, frost, nature, ...): their guids
    private int[4] trapTimes;     /// ... and ms each lasts yet

    package(dmangos.world) const(ubyte)[] playerTrapState(ulong removed)
    {
        import dmangos.serialization : serialize;

        ByteWriter state;
        state.put(ubyte(0));
        ubyte count;
        foreach (slot, guid; trapSlots)
            if (guid && guid != removed)
                if (auto trap = me.map.gameObjectAt(guid))
                {
                    ByteWriter object;
                    serialize(object, trap.spawn);
                    trap.saveState(object, fleet.transportNow());
                    state.put(cast(ubyte) slot);
                    state.put(trapTimes[slot]);
                    state.put(cast(uint) object.length);
                    state.putBytes(object.data);
                    ++count;
                }
        if (!count)
            return null;
        state.patch(0, count);
        return state.data;
    }

    package(dmangos.world) void restorePlayerTraps(ref ByteReader state, int elapsed)
    {
        import dmangos.serialization : deserialize;
        import dmangos.world.objects.gameobject : GameObjectSpawn, GameObjectType;
        import dmangos.world.objects : temporaryCounterStart;

        if (state.empty)
            return;
        foreach (_; 0 .. state.read!ubyte)
        {
            const slot = state.read!ubyte;
            const left = state.read!int;
            auto object = ByteReader(state.readBytes(state.read!uint));
            if (slot >= trapSlots.length || trapSlots[slot] || left <= elapsed)
                continue;
            const spawn = deserialize!GameObjectSpawn(object);
            const proto = spawn.entry in env.worldData.gameObjectTemplates;
            if (proto is null || proto.type != GameObjectType.trap || spawn.guid < temporaryCounterStart
                || spawn.guid > 0xFF_FFFF || spawn.map != me.map.id
                || !env.clientData.isValidMapCoord(spawn.map, spawn.x, spawn.y, spawn.z, spawn.orientation))
                continue;
            auto trap = new GameObject(spawn, proto);
            trap.owner = me.state.guid;
            trap.instanceId = me.map.instanceId;
            trap.loadState(object, fleet.transportNow());
            trapSlots[slot] = trap.guid;
            trapTimes[slot] = left == int.max ? left : left - elapsed;
            me.map.addObject(trap);
        }
    }

    /**
     * A trap is put down (`SPELL_EFFECT_SUMMON_OBJECT_SLOT1` .. 4: Freezing, Frost, Immolation and Explosive
     * Trap): the game object of the effect's entry at the spot thrown at, else at the player's feet (its
     * radius ahead), owned by the player and of its level, for the spell's duration; the slot's old one goes
     * (CMaNGOS's `EffectSummonObject`). It springs on the first enemy within its radius (`updateTraps`).
     */
    package void summonTrap(const(SpellInfo)* spell, size_t i, const ref SpellTargets targets)
    {
        import dmangos.world.objects.gameobject : GameObjectSpawn;
        import dmangos.world.spells.casting : duration, radius;

        const slot = cast(size_t)(spell.effect[i] - SpellEffect.summonObjectSlot1);
        const entry = cast(uint) spell.miscValue[i];
        const t = entry in env.worldData.gameObjectTemplates;
        if (slot >= trapSlots.length || t is null)
            return;
        removeTrap(slot);
        auto at = me.state.position;
        if (targets.mask & TargetFlags.destLocation)
            at = Position(targets.dest[0], targets.dest[1], targets.dest[2], at.orientation);
        else if (const r = radius(*spell, i, env.clientData))
        {
            at.x += r * cos(at.orientation);
            at.y += r * sin(at.orientation);
        }
        GameObjectSpawn spawn = {guid: ids.nextTemporaryCounter(), entry: entry, map: me.map.id, x: at.x, y: at.y,
            z: at.z, orientation: at.orientation, respawnSeconds: -1};
        spawn.rotation = [0, 0, sin(at.orientation / 2), cos(at.orientation / 2)];
        auto go = new GameObject(spawn, t);
        go.owner = me.state.guid;
        go.instanceId = me.map.instanceId;
        go.values.set!OBJECT_FIELD_CREATED_BY(me.state.guid);
        go.values.set!GAMEOBJECT_LEVEL(me.state.level);
        me.map.addObject(go);
        static if (!isWotlk) // (3.3.5a gave its number to the boss frames)
            me.map.sendToObservers(go.guid, gameObjectSpawnAnim(go.guid));
        const ms = spells.modDuration(spell, duration(*spell, env.clientData, me.state.level));
        trapSlots[slot] = go.guid;
        trapTimes[slot] = ms > 0 ? ms : int.max;
        pets.checkpointSummons(Yes.immediate);
    }

    /// 3.3.5a: `go`, put down by a spell of this player for `ms`, springs as a hunter's trap does, if it is one with a
    /// spell (the Gift of the Harvester's cloud).
    package void keepTrap(GameObject go, int ms)
    {
        import std.algorithm.searching : countUntil;
        import dmangos.clientversion : isWotlk;
        import dmangos.world.objects.gameobject : GameObjectType;

        if (!isWotlk || go.template_.type != GameObjectType.trap || !go.template_.trap.spell)
            return;
        const free = trapSlots[].countUntil(0);
        const slot = free < 0 ? trapSlots.length - 1 : free;
        removeTrap(slot);
        trapSlots[slot] = go.guid;
        trapTimes[slot] = ms > 0 ? ms : int.max;
    }

    /// The game object this player put down in `slot` (`SPELL_EFFECT_SUMMON_OBJECT_SLOT1` .. 4: a trap, 3.3.5a's
    /// Demonic Circle); 0 if none.
    package(dmangos.world) ulong slotObject(size_t slot) const
    {
        return slot < trapSlots.length ? trapSlots[slot] : 0;
    }

    /// The trap of `slot` goes (if any).
    private void removeTrap(size_t slot)
    {
        if (trapSlots[slot] && me.map !is null)
            me.map.removeObject(trapSlots[slot]);
        trapSlots[slot] = 0;
    }

    /// The player's traps go (it left the map, or logs out).
    package(dmangos.world) void removeTraps()
    {
        foreach (slot; 0 .. trapSlots.length)
            removeTrap(slot);
    }

    /**
     * The player's traps, each tick: one whose time is up goes; one ready springs on the first enemy creature
     * or player within its radius (`GameObject.trapRadius`), alive and not evading: its spell is cast by the
     * trap's owner at it, from the trap's place (an area's centre, a ground effect's spot), then the trap waits
     * its cooldown (4 seconds if none) and goes after its charges (CMaNGOS's trap `GameObject::Update` and
     * `Use`).
     */
    package void updateTraps(int diff)
    {
        import dmangos.world.objects.gameobject : GoLootState;

        foreach (slot, guid; trapSlots)
        {
            if (!guid)
                continue;
            auto go = cast(GameObject) me.map.findObject(guid);
            if (go is null || (trapTimes[slot] != int.max && (trapTimes[slot] -= diff) <= 0))
            {
                removeTrap(slot);
                continue;
            }
            const radius = go.trapRadius;
            const spellId = go.template_.trap.spell;
            if (radius <= 0 || spellId == 0 || env.unixTime < go.trapReadyAt || go.lootState != GoLootState.ready)
                continue;
            const victim = trapVictim(go.position, radius);
            if (!victim)
                continue;
            const oldReady = go.trapReadyAt;
            const oldUses = go.trapUses;
            const spent = go.springTrapCharge(env.unixTime);
            if (!pets.checkpointSummons(Yes.immediate, spent ? guid : 0))
            {
                go.trapReadyAt = oldReady;
                go.trapUses = oldUses;
                continue;
            }
            springTrap(go, spellId, victim);
            if (spent)
                removeTrap(slot);
        }
    }

    /// The first enemy of this player within `radius` of `at`: a creature, else a player; 0 if none. A stealthed one only
    /// as near the trap as this player would see it from there (CMaNGOS's estimate: no source gives the distance).
    private ulong trapVictim(Position at, float radius)
    {
        import dmangos.world.combat : Fighter, stealthDetectRange;

        const self = me.state.fighter;
        bool noticed(const Fighter other)
        {
            return !other.stealthed || other.position.distanceSq2d(at) < stealthDetectRange(self, other) ^^ 2;
        }

        foreach (creature; me.map.creaturesNear(at, radius))
            if (creature.alive && creature.ai !is null && !creature.ai.evading && spells.spellEnemy(creature)
                    && creature.position.distanceSq2d(at) <= radius * radius && noticed(creature.fighter))
                return creature.guid;
        foreach (who; me.map.near(at, radius))
            if (auto other = spells.enemyPlayer(who.state.guid))
                if (other.state !is null && other.state.alive && noticed(other.state.fighter))
                    return other.state.guid;
        return 0;
    }

    /// The trap's spell, cast by its owner at `victim` from the trap's place.
    private void springTrap(GameObject go, uint spellId, ulong victim)
    {
        const spell = env.worldData.spells.spell(spellId);
        if (spell is null)
            return;
        auto targets = SpellTargets(cast(TargetMask)(TargetFlags.unit | TargetFlags.sourceLocation | TargetFlags.destLocation),
            victim);
        targets.source = targets.dest = [go.position.x, go.position.y, go.position.z];
        spells.castSpell(spell, targets, Yes.triggered, 0);
    }
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

version (unittest)
{
    import core.time : MonoTime;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.core.map : Map;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.spells.ids;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.tests.testclient : ServerPacketRead, TestClient;

    /**
     * A world for the effects' tests: Anduin, a human warrior of level 60 with 3000 health, beside the innkeeper,
     * made an enemy of level 60 with 5000 health and 1000 mana. Its spells always hit and never crit; the radius
     * index 1 is 20 yards, the duration index 1 ten seconds.
     */
    final class Arena
    {
        import dmangos.world.core.context : WorldContext;
        import dmangos.world.data.database : MemoryWorldDatabase;

        MemoryWorldDatabase db;
        WorldContext context;
        MonoTime now;
        TestClient hero;
        PlayerState me;
        Creature keeper;
        Map map;

        this()
        {
            import dmangos.dbc : buildDbc;
            import dmangos.world.data.clientdata : factionTemplateFormat, spellCastTimesFormat, spellDurationFormat,
                spellRadiusFormat, spellRangeFormat;
            import dmangos.world.objects : HighGuid, makeGuid;
            import dmangos.world.tests.testclient : loggedIn, newCreationContext, newDatabase;
            import dmangos.world.tests.testdata : creatureInnkeeper, innkeeperSpawn, spellRangeRow;
            import dmangos.protocol.updatefields;

            db = newDatabase();
            context = newCreationContext(db);
            now = MonoTime.currTime;
            context.clock = () => now;
            import dmangos.bytes : bits = floatBits;
            context.editClientData.spellCastTimes = typeof(context.editClientData.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
                [[1u, 0, 0, 0]]), "SpellCastTimes.dbc");
            context.editClientData.spellRanges = typeof(context.editClientData.spellRanges).parse(buildDbc(spellRangeFormat,
                [spellRangeRow(1, 0, 40)]), "SpellRange.dbc");
            context.editClientData.spellRadii = typeof(context.editClientData.spellRadii).parse(buildDbc(spellRadiusFormat,
                [[1u, bits(20), 0, 0]]), "SpellRadius.dbc");
            context.editClientData.spellDurations = typeof(context.editClientData.spellDurations).parse(buildDbc(spellDurationFormat,
                [[1u, 10_000, 0, 10_000]]), "SpellDuration.dbc");
            hero = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
            hero.read();
            me = cast(PlayerState) hero.session.state;
            map = context.map(0);
            keeper = cast(Creature) map.findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
            enum uint players = 1, monsters = 8;
            const humans = me.values.factionTemplate;
            context.editClientData.factionTemplates = typeof(context.editClientData.factionTemplates).parse(buildDbc(
                factionTemplateFormat, [[humans, 1, 0, players | 2, 2, monsters, 0, 0, 0, 0, 0, 0, 0, 0],
                [14u, 14, 0, monsters, monsters, players, 0, 0, 0, 0, 0, 0, 0, 0]]), "FactionTemplate.dbc");
            keeper.factionTemplate = context.clientData.factionTemplates.lookup(14);
            keeper.values.setFactionTemplate(14u);
            keeper.values.setLevel(60u);
            keeper.values.setMaxHealth(5000u);
            keeper.values.setHealth(5000u);
            keeper.values.setByte!UNIT_FIELD_BYTES_0(3, 0); // mana
            keeper.values.setMaxPower(0, 1000u);
            keeper.values.setPower(0, 1000u);
            me.data.level = 60;
            me.values.setLevel(60u);
            me.values.setMaxHealth(3000u);
            me.values.setHealth(3000u);
        }

        /// A spell of one effect at `target` (an `ImplicitTarget`), that always hits and never crits.
        SpellInfo* spell(uint id, uint effect, uint target, int value)
        {
            import dmangos.world.spells.spellhandlers : testSpell;

            context.worldData.spells.byId[id] = testSpell(id, effect, target, value);
            auto s = context.worldData.spells.edit(id);
            s.casting.dmgClass = DamageClass.none;
            s.attributesEx2 |= 0x20000000; // SPELL_ATTR_EX2_CANT_CRIT
            return s;
        }

        /// The spell cast, triggered (no cost, no cooldown), at `target` (none: the player).
        void cast_(uint id, ulong target = 0)
        {
            hero.session.character.spells.castTriggeredAt(id, target);
        }

        /// `ms` pass for the player and its map.
        void tick(int ms)
        {
            import core.time : msecs;

            now += ms.msecs;
            hero.session.update(ms.msecs);
            map.update(ms.msecs);
        }

        /// The bodies of the packets with `opcode` among `packets`.
        static const(ubyte)[][] bodies(const(ServerPacketRead)[] packets, Opcode opcode)
        {
            const(ubyte)[][] found;
            foreach (p; packets)
                if (p.opcode == opcode)
                    found ~= p.body_;
            return found;
        }
    }
}

/// Threat: Distracting Shot's threat pulls the creature and is in its list; Cower's takes some back (never below
/// none); each tells the combat log.
unittest
{
    auto a = new Arena;
    enum uint distracting = 96001, cower = 96002;
    a.spell(distracting, SpellEffect.threat, ImplicitTarget.enemy, 300);
    a.spell(cower, SpellEffect.threat, ImplicitTarget.enemy, -200);
    a.cast_(distracting, a.keeper.guid);
    assert(a.keeper.ai.inCombat && a.keeper.ai.threatOf(a.me.guid) == 300, "pulled, with its threat");
    assert(Arena.bodies(a.hero.read(), Opcode.SMSG_SPELLLOGEXECUTE).length == 1);
    a.cast_(cower, a.keeper.guid);
    assert(a.keeper.ai.threatOf(a.me.guid) == 100);
    a.cast_(cower, a.keeper.guid);
    assert(a.keeper.ai.threatOf(a.me.guid) == 0, "never below none");
}

/// Taunts: a creature fighting another is made to attack the taunter, its threat raised to the top's, and its
/// taunt aura holds it there although the other gains more; a creature already on the taunter is not taunted
/// again.
unittest
{
    import dmangos.world.spells.auras : AuraType;
    import dmangos.world.tests.testclient : loggedIn;

    auto a = new Arena;
    auto other = loggedIn(a.context, a.db, 8, "Varian", Position(-8950.5f, -131.5f, 83.53f, 1.97f));
    other.read();
    auto varian = other.session.character;
    a.keeper.ai.attackedBy(varian.unit);
    a.keeper.ai.addThreat(varian.unit, 1000);
    a.keeper.ai.addThreat(a.hero.session.character.unit, 10);
    enum uint growl = 96003;
    auto s = a.spell(growl, SpellEffect.attackMe, ImplicitTarget.enemy, 0);
    s.effect[1] = SpellEffect.applyAura;
    s.implicitTargetA[1] = ImplicitTarget.enemy;
    s.casting.applyAuraName[1] = AuraType.modTaunt;
    s.casting.durationIndex = 1;
    a.cast_(growl, a.keeper.guid);
    assert(a.keeper.ai.currentVictim == a.me.guid && a.keeper.ai.threatOf(a.me.guid) == 1000,
        "on the taunter, its threat the top's");
    a.keeper.ai.addThreat(varian.unit, 5000);
    a.tick(100);
    assert(a.keeper.ai.currentVictim == a.me.guid, "held by the taunt while it lasts");
    assert(Arena.bodies(a.hero.read(), Opcode.SMSG_SPELLLOGEXECUTE).length == 1);
    a.cast_(growl, a.keeper.guid);
    assert(Arena.bodies(a.hero.read(), Opcode.SMSG_SPELLLOGEXECUTE).length == 0, "not taunted again");
    a.tick(10_000);
    assert(a.keeper.ai.currentVictim == varian.state.guid, "the taunt over, the most hated again");
}

/// Charge: the player runs to the creature (`SMSG_MONSTER_MOVE` of itself), stands at its reach, and attacks it.
unittest
{
    import std.math : abs, sqrt;
    import dmangos.bytes : ByteReader;
    import dmangos.protocol.updatefields;

    auto a = new Arena;
    enum uint charge = 96004;
    a.spell(charge, SpellEffect.charge, ImplicitTarget.enemy, 0);
    auto start = a.keeper.position;
    start.x += 15;
    a.me.movement.position = start;
    a.cast_(charge, a.keeper.guid);
    const moves = Arena.bodies(a.hero.read(), Opcode.SMSG_MONSTER_MOVE);
    assert(moves.length == 1);
    auto r = ByteReader(moves[0]);
    assert(r.readPackedGuid == a.me.guid, "its own client runs it");
    const at = a.me.position, to = a.keeper.position;
    const apart = sqrt(at.distanceSq2d(to));
    assert(abs(apart - a.keeper.values.get!UNIT_FIELD_COMBATREACH) < 0.01f, "at its reach");
    assert(a.hero.session.character.melee.attacking == a.keeper.guid, "and attacking it");
}

/// Blink: twenty yards ahead (no map data here: level ground), by a near teleport.
unittest
{
    import std.math : abs, cos, sin;

    auto a = new Arena;
    enum uint blink = 96005;
    auto s = a.spell(blink, SpellEffect.leap, ImplicitTarget.caster, 0);
    s.casting.radiusIndex[0] = 1;
    const from = a.me.position;
    a.cast_(blink);
    assert(Arena.bodies(a.hero.read(), Opcode.MSG_MOVE_TELEPORT_ACK).length == 1);
    const to = a.me.position;
    assert(abs(to.x - (from.x + 20 * cos(from.orientation))) < 0.1f
        && abs(to.y - (from.y + 20 * sin(from.orientation))) < 0.1f);
}

/// Mana Burn burns mana and hurts by it times the multiplier; Dark Pact's drain gives the caster what it took
/// (energize and execute logs); Death Coil heals its caster by its damage; Lay on Hands heals the caster's whole
/// health.
unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.world.tests.testclient : opcodesOf;
    import dmangos.protocol.updatefields;

    auto a = new Arena;
    enum uint burn = 96006, pact = 96007, coil = 96008, hands = 96009;
    auto s = a.spell(burn, SpellEffect.powerBurn, ImplicitTarget.enemy, 200);
    s.casting.multipleValue[0] = 0.5f;
    s.casting.school = 6; // arcane
    a.cast_(burn, a.keeper.guid);
    assert(a.keeper.values.power(0) == 800, "200 mana burned");
    const burned = 5000 - a.keeper.values.health;
    assert(burned > 0 && burned <= 100, "half of it as damage (some resisted at most)");
    assert(opcodesOf(a.hero.read()).canFind(Opcode.SMSG_SPELLNONMELEEDAMAGELOG));

    // The player a mage for the drain: mana its power too.
    a.me.values.setByte!UNIT_FIELD_BYTES_0(3, 0);
    a.me.values.setMaxPower(0, 3000u);
    a.me.values.setPower(0, 100u);
    s = a.spell(pact, SpellEffect.powerDrain, ImplicitTarget.enemy, 150);
    s.casting.multipleValue[0] = 1;
    a.cast_(pact, a.keeper.guid);
    assert(a.keeper.values.power(0) == 650 && a.me.values.power(0) == 250);
    const drained = opcodesOf(a.hero.read());
    assert(drained.canFind(Opcode.SMSG_SPELLENERGIZELOG) && drained.canFind(Opcode.SMSG_SPELLLOGEXECUTE));

    a.me.values.setHealth(1000u);
    s = a.spell(coil, SpellEffect.healthLeech, ImplicitTarget.enemy, 300);
    s.casting.multipleValue[0] = 1;
    s.casting.school = 5; // shadow
    const before = a.keeper.values.health;
    a.cast_(coil, a.keeper.guid);
    const dealt = before - a.keeper.values.health;
    assert(dealt > 0 && a.me.values.health == 1000 + dealt, "healed by what it dealt");
    assert(opcodesOf(a.hero.read()).canFind(Opcode.SMSG_SPELLHEALLOG));

    a.spell(hands, SpellEffect.healMaxHealth, ImplicitTarget.caster, 0);
    a.me.values.setHealth(1u);
    a.cast_(hands);
    assert(a.me.values.health == 3000);
}

/// Sword Specialization's extra swing: owed, logged, and swung at the victim at the next melee update.
unittest
{
    import dmangos.world.session.packets : ClientGuid;

    auto a = new Arena;
    enum uint sword = 96010;
    a.spell(sword, SpellEffect.addExtraAttacks, ImplicitTarget.caster, 1);
    a.hero.write(Opcode.CMSG_ATTACKSWING, ClientGuid(a.keeper.guid));
    a.tick(10);
    a.hero.read();
    a.cast_(sword);
    assert(a.hero.session.character.effects.extraAttacks == 1);
    assert(Arena.bodies(a.hero.read(), Opcode.SMSG_SPELLLOGEXECUTE).length == 1);
    a.tick(10);
    assert(a.hero.session.character.effects.extraAttacks == 0);
    assert(Arena.bodies(a.hero.read(), Opcode.SMSG_ATTACKERSTATEUPDATE).length >= 1, "swung");
}

/// Escape Artist frees the player of its rooting auras (by mechanic), not of the others.
unittest
{
    import dmangos.world.spells.auras : AuraType, makeAura;

    auto a = new Arena;
    enum uint net = 96011, buff = 96012, escape = 96013;
    enum uint mechanicRoot = 7;
    auto s = a.spell(net, SpellEffect.applyAura, ImplicitTarget.caster, 0);
    s.casting.applyAuraName[0] = AuraType.modRoot;
    s.casting.mechanic = mechanicRoot;
    s = a.spell(buff, SpellEffect.applyAura, ImplicitTarget.caster, 5);
    s.casting.applyAuraName[0] = AuraType.modStat;
    s = a.spell(escape, SpellEffect.dispelMechanic, ImplicitTarget.caster, 10);
    s.miscValue[0] = mechanicRoot;
    auto session = a.hero.session.character;
    session.auras.add(makeAura((net in a.context.worldData.spells.byId), a.keeper.guid, 60, 10_000, No.positive, [0, 0, 0]));
    session.auras.add(makeAura((buff in a.context.worldData.spells.byId), a.me.guid, 60, 10_000, Yes.positive, [5, 0, 0]));
    a.cast_(escape);
    assert(a.me.auras.find(net) is null && a.me.auras.find(buff) !is null);
}

/// Vanish (sanctuary): every creature fighting the player forgets it, and it is out of combat; Fade lowers its
/// threat while it lasts; Feign Death looks dead, and unless seen through leaves the fight.
unittest
{
    import dmangos.world.spells.auras : AuraSet, AuraType;
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.tests.testclient : opcodesOf;
    import std.algorithm.searching : canFind;
    import dmangos.protocol.updatefields;

    auto a = new Arena;
    enum uint vanish = 96014, feign = 96015, fade = 96016;
    a.spell(vanish, SpellEffect.sanctuary, ImplicitTarget.caster, 0);
    auto session = a.hero.session.character;
    a.hero.write(Opcode.CMSG_ATTACKSWING, ClientGuid(a.keeper.guid));
    a.tick(10);
    assert(a.keeper.ai.inCombat && (a.me.values.unitFlags & UnitFlags.inCombat));
    // The creature's cast at it under way: Vanish stops it (CMaNGOS's `InterruptSpellsCastedOnMe`).
    {
        import dmangos.dbc : buildDbc;
        import dmangos.world.data.clientdata : spellCastTimesFormat;

        a.context.editClientData.spellCastTimes = typeof(a.context.editClientData.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
            [[1u, 0, 0, 0], [2u, 3000, 0, 3000]]), "SpellCastTimes.dbc");
        enum uint bolt = 96037;
        auto b = a.spell(bolt, SpellEffect.schoolDamage, ImplicitTarget.unit, 10);
        b.casting.castingTimeIndex = 2;
        b.casting.interruptFlags = 0x0F;
        b.casting.preventionType = 1;
        assert(a.keeper.ai.castSpell(bolt in a.context.worldData.spells.byId, a.me.guid, 0));
        assert(a.keeper.ai.castingAt(a.me.guid), "casting at the player");
    }
    a.cast_(vanish);
    assert((a.me.guid in a.keeper.ai.threatList) is null && !(a.me.values.unitFlags & UnitFlags.inCombat));
    assert(session.melee.attacking == 0, "it stopped attacking");
    assert(!a.keeper.ai.castingNow, "its cast at the player stopped");

    // Fade: 100 threat less while it lasts, back after.
    auto s = a.spell(fade, SpellEffect.applyAura, ImplicitTarget.caster, -100);
    s.casting.applyAuraName[0] = AuraType.modTotalThreat;
    s.casting.durationIndex = 1;
    a.keeper.ai.attackedBy(session.unit);
    a.keeper.ai.addThreat(session.unit, 300);
    a.cast_(fade);
    assert(a.keeper.ai.threatOf(a.me.guid) == 200);
    a.tick(10_000);
    assert(a.keeper.ai.threatOf(a.me.guid) == 300, "given back");

    // Feign Death against a creature of its own level: seen through 4% of the time.
    s = a.spell(feign, SpellEffect.applyAura, ImplicitTarget.caster, 0);
    s.casting.applyAuraName[0] = AuraType.feignDeath;
    s.casting.durationIndex = 1;
    a.cast_(feign);
    assert(a.me.values.get!UNIT_DYNAMIC_FLAGS & AuraSet.dynDead, "it looks dead");
    if (session.effects.feigningDeath)
        assert((a.me.guid in a.keeper.ai.threatList) is null && session.unit.untouchable);
    session.auras.removeAura(a.me.auras.find(feign));
    assert(a.me.alive && !(a.me.values.get!UNIT_DYNAMIC_FLAGS & AuraSet.dynDead) && !session.effects.feigningDeath);

    session.effects.leaveAllFights();
    a.cast_(feign);
    assert(session.effects.feigningDeath);
    {
        import dmangos.world.creatures.creature : CreatureTemplate, staticFlag2IgnoreFeignDeath;

        assert(session.unit.untouchableTo(a.keeper), "a creature leaves the feigning player be");
        auto seer = new CreatureTemplate;
        *seer = *a.keeper.template_;
        seer.staticFlags2 = staticFlag2IgnoreFeignDeath;
        const own = a.keeper.template_;
        a.keeper.template_ = seer;
        assert(!session.unit.untouchableTo(a.keeper), "IGNORE_FEIGN_DEATH sees through it");
        a.keeper.template_ = own;
    }
    a.hero.read();
    a.tick(1);
    assert(opcodesOf(a.hero.read()).canFind(Opcode.SMSG_START_MIRROR_TIMER));
    a.tick(10_000);
    const expired = opcodesOf(a.hero.read());
    assert(!a.me.alive && !session.effects.feigningDeath && expired.canFind(Opcode.SMSG_STOP_MIRROR_TIMER));
    assert(!expired.canFind(Opcode.SMSG_DURABILITY_DAMAGE_DEATH));
}

/// Distract: the creature stands facing the spot for the effect's seconds, then moves as before.
unittest
{
    import std.math : abs, atan2;
    import dmangos.world.creatures.motion : DistractMovement;

    auto a = new Arena;
    enum uint distract = 96017;
    a.spell(distract, SpellEffect.distract, ImplicitTarget.enemiesAroundDest, 5);
    a.context.worldData.spells.edit(distract).casting.radiusIndex[0] = 1;
    auto spot = a.keeper.position;
    spot.y += 5;
    auto targets = SpellTargets(TargetFlags.destLocation, 0);
    targets.dest = [spot.x, spot.y, spot.z];
    a.hero.session.character.spells.castSpell((distract in a.context.worldData.spells.byId), targets, Yes.triggered, 0);
    assert(cast(DistractMovement) a.keeper.generator !is null && !a.keeper.ai.inCombat);
    assert(abs(a.keeper.position.orientation - atan2(5.0f, 0.0f)) < 0.01f, "facing the spot");
    a.tick(5100);
    a.tick(100);
    assert(cast(DistractMovement) a.keeper.generator is null, "over");
}

/// A hunter's trap: put down, it springs on the enemy within its radius (its spell on it, from the trap's owner),
/// and with one charge it is gone; a second of the same slot replaces the first.
unittest
{
    import dmangos.world.spells.auras : AuraType;
    import dmangos.world.objects.gameobject : GameObject, GameObjectTemplate, GameObjectType;

    auto a = new Arena;
    enum uint trapSpell = 96018, freeze = 96019, trapEntry = 96020;
    GameObjectTemplate t = {entry: trapEntry, type: GameObjectType.trap, displayId: 1, name: "Freezing Trap"};
    t.data[9] = 1;    // stealthed (`TrapData`)
    t.data[0] = 12;   // hunter trap lock
    t.data[2] = 3;
    t.data[3] = freeze;
    t.data[4] = 1;    // one charge
    a.context.worldData.gameObjectTemplates[trapEntry] = t;
    auto s = a.spell(freeze, SpellEffect.applyAura, ImplicitTarget.enemy, 0);
    s.casting.applyAuraName[0] = AuraType.modStun;
    s.casting.durationIndex = 1;
    s = a.spell(trapSpell, SpellEffect.summonObjectSlot1, ImplicitTarget.caster, 0);
    s.miscValue[0] = trapEntry;
    s.casting.durationIndex = 1;
    auto at = a.keeper.position;
    at.x += 10;
    a.me.movement.position = at;
    a.cast_(trapSpell);
    auto session = a.hero.session.character;
    const first = session.effects.trapSlots[0];
    assert(first && cast(GameObject) a.map.findObject(first) !is null);
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : lockFormat;
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.tests.testclient : loggedIn, newCreationContext;
    import dmangos.world.cluster.replication : encodeState;
    import dmangos.grid : cellKeyAt;

    auto trap = cast(GameObject) a.map.findObject(first);
    auto spot = at;
    spot.x -= 6;
    spot.orientation = 0;
    auto observer = loggedIn(a.context, a.db, 9, "Observer", spot, characterLevel: a.me.data.level);
    auto rogue = observer.session.character;
    assert(!a.map.seesTrap(rogue.state, first, at));
    assert(a.map.seesTrap(a.me, first, at));
    auto detection = a.spell(2836, SpellEffect.applyAura, ImplicitTarget.caster, 70);
    detection.casting.applyAuraName[0] = AuraType.modStealthDetect;
    detection.miscValue[0] = 1;
    bool isNew;
    rogue.state.auras.apply(makeAura(detection, rogue.state.guid, 1, -1, Yes.positive, [70, 0, 0]),
        rogue.state.values, isNew);
    assert(a.map.seesTrap(rogue.state, first, at));

    auto remoteContext = newCreationContext(a.db);
    remoteContext.worldData.gameObjectTemplates[trapEntry] = t;
    auto remote = remoteContext.map(0);
    remote.replicaCreated(1, cellKeyAt(at.x, at.y), first, encodeState(trap, 0));
    assert(remote.seesTrap(rogue.state, first, at));
    rogue.state.movement.position.orientation = 3.14f;
    assert(!remote.seesTrap(rogue.state, first, at));
    rogue.state.movement.position = spot;

    uint[] lock = new uint[lockFormat.length];
    lock[0] = 12; lock[1] = 2; lock[9] = 4;
    a.context.editClientData.locks = typeof(a.context.editClientData.locks).parse(buildDbc(lockFormat, [lock]), "Lock.dbc");
    auto disarm = a.spell(1842, SpellEffect.openLock, ImplicitTarget.caster, 200);
    disarm.miscValue[0] = 4;
    rogue.objects.openLock(disarm, 0, first, 0);
    assert(a.map.findObject(first) is null);
    a.cast_(trapSpell);
    assert(session.effects.trapSlots[0] != first && a.map.findObject(first) is null, "the slot's old trap gone");
    a.tick(100);
    assert(a.keeper.auras.find(freeze) is null, "nobody near it yet");
    a.keeper.movement.position = at;
    a.tick(100);
    assert(a.keeper.auras.find(freeze) !is null, "sprung on the creature");
    assert(session.effects.trapSlots[0] == 0, "its one charge used");
}

/// Drains over time: Drain Life's ticks heal the caster by their damage; Drain Mana's give it the mana.
unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.world.spells.auras : AuraType;
    import dmangos.world.tests.testclient : opcodesOf;
    import dmangos.protocol.updatefields;

    auto a = new Arena;
    enum uint life = 96021, mana = 96022;
    auto s = a.spell(life, SpellEffect.applyAura, ImplicitTarget.enemy, 50);
    s.casting.applyAuraName[0] = AuraType.periodicLeech;
    s.casting.amplitude[0] = 1000;
    s.casting.durationIndex = 1;
    s.casting.school = 5;
    a.me.values.setHealth(1000u);
    a.cast_(life, a.keeper.guid);
    a.hero.read();
    a.tick(1000);
    const took = 5000 - a.keeper.values.health;
    const read = a.hero.read();
    assert(opcodesOf(read).canFind(Opcode.SMSG_SPELLNONMELEEDAMAGELOG));
    const heals = Arena.bodies(read, Opcode.SMSG_SPELLHEALLOG);
    assert(heals.length == 1);
    {
        import dmangos.bytes : ByteReader;

        auto r = ByteReader(heals[0]);
        assert(r.readPackedGuid == a.me.guid && r.readPackedGuid == a.me.guid && r.read!uint == life);
        assert(took > 0 && r.read!uint == took, "healed by the tick"); // (the innkeeper's swings hurt meanwhile)
    }

    a.me.values.setByte!UNIT_FIELD_BYTES_0(3, 0);
    a.me.values.setMaxPower(0, 3000u);
    a.me.values.setPower(0, 0u);
    s = a.spell(mana, SpellEffect.applyAura, ImplicitTarget.enemy, 40);
    s.casting.applyAuraName[0] = AuraType.periodicManaLeech;
    s.casting.amplitude[0] = 1000;
    s.casting.durationIndex = 1;
    s.casting.multipleValue[0] = 1;
    a.cast_(mana, a.keeper.guid);
    a.hero.read();
    a.tick(1000);
    assert(a.keeper.values.power(0) == 960 && a.me.values.power(0) >= 40);
    assert(opcodesOf(a.hero.read()).canFind(Opcode.SMSG_PERIODICAURALOG));
}

/// A creature slain under Curse of Doom: now and then (one time in twenty) a Doomguard comes, 18662's demon, of the
/// warlock's level; mostly none (`spell_curse_of_doom`). Fixed seeds, tried in turn until both are seen.
unittest
{
    import std.algorithm.iteration : filter;
    import std.algorithm.searching : count;
    import std.random : Random;
    import dmangos.world.spells.auras : AuraType;
    import dmangos.world.tests.testdata : creatureInnkeeper;
    import dmangos.world.combat.unit : Blow, dealDamage;
    import dmangos.protocol.updatefields;

    size_t demons, none;
    foreach (uint seed; 0 .. 400)
    {
        auto a = new Arena;
        auto doom = a.spell(603, SpellEffect.applyAura, ImplicitTarget.enemy, 100);
        doom.casting.applyAuraName[0] = AuraType.periodicDamage;
        doom.casting.amplitude[0] = 60_000;
        doom.casting.durationIndex = 1;
        auto effect = a.spell(18662, SpellEffect.summonDemon, ImplicitTarget.caster, 1);
        effect.miscValue[0] = creatureInnkeeper; // (the test data's creature, for the Doomguard)
        a.cast_(603, a.keeper.guid);
        assert(a.keeper.auras.find(603) !is null);
        a.keeper.values.setHealth(1u);
        a.map.random = Random(seed);
        dealDamage(a.map.unit(a.me.guid), a.map.unitOf(a.keeper), 10, Blow.periodic(0));
        assert(!a.keeper.alive, "slain");
        auto risen = a.map.creaturesNear(a.keeper.position, 30)
            .filter!(c => c.template_.entry == creatureInnkeeper && c.alive && c !is a.keeper);
        const n = risen.count;
        assert(n <= 1, "one Doomguard at most");
        if (n == 1)
        {
            assert(risen.front.values.level == 60, "of the warlock's level");
            ++demons;
        }
        else
            ++none;
        if (demons && none > 5)
            break;
    }
    assert(demons >= 1 && none > 5 * demons, "now and then a Doomguard, mostly none");
}

/// A health funnel (Blood Siphon, 24322: a raider's blood into Hakkar): each tick its caster loses the amount, and
/// the creature it is on is healed by as much (CMaNGOS's `PERIODIC_HEALTH_FUNNEL`, a leech the other way round).
unittest
{
    import dmangos.world.spells.auras : AuraType;
    import dmangos.protocol.updatefields;

    auto a = new Arena;
    enum uint siphon = 96029;
    auto s = a.spell(siphon, SpellEffect.applyAura, ImplicitTarget.enemy, 200);
    s.casting.applyAuraName[0] = AuraType.periodicHealthFunnel;
    s.casting.amplitude[0] = 1000;
    s.casting.durationIndex = 1;
    a.me.values.setMaxHealth(5000u);
    a.me.values.setHealth(5000u);
    a.keeper.values.setHealth(1000u);
    a.cast_(siphon, a.keeper.guid);
    a.tick(1000);
    const lost = 5000 - a.me.values.health;
    const gained = cast(int) a.keeper.values.health - 1000;
    import std.format : format;
    // (Its innkeeper's swings may hurt it a little meanwhile.)
    assert(lost >= 200 && gained == 200, format!"lost %s, gained %s"(lost, gained));
}

/// What auras show: tracking bits, Hunter's Mark's flag and its attack power for shots, Aspect of the Beast's
/// untrackable flag, Bestial Wrath's size; all gone with them.
unittest
{
    import std.math : isClose;
    import dmangos.world.spells.auras : AuraSet, AuraType;
    import dmangos.protocol.updatefields;

    auto a = new Arena;
    enum uint beasts = 96023, herbs = 96024, mark = 96025, aspect = 96026, wrath = 96027;
    auto s = a.spell(beasts, SpellEffect.applyAura, ImplicitTarget.caster, 0);
    s.casting.applyAuraName[0] = AuraType.trackCreatures;
    s.miscValue[0] = 1;
    s.casting.durationIndex = 1;
    s = a.spell(herbs, SpellEffect.applyAura, ImplicitTarget.caster, 0);
    s.casting.applyAuraName[0] = AuraType.trackResources;
    s.miscValue[0] = 2;
    s.casting.durationIndex = 1;
    a.cast_(beasts);
    a.cast_(herbs);
    assert(a.me.values.get!PLAYER_TRACK_CREATURES == 1 && a.me.values.get!PLAYER_TRACK_RESOURCES == 2);

    s = a.spell(mark, SpellEffect.applyAura, ImplicitTarget.enemy, 0);
    s.casting.applyAuraName[0] = AuraType.modStalked;
    s.effect[1] = SpellEffect.applyAura;
    s.implicitTargetA[1] = ImplicitTarget.enemy;
    s.casting.applyAuraName[1] = AuraType.rangedAttackPowerAttackerBonus;
    s.basePoints[1] = 139;
    s.baseDice[1] = 1;
    s.casting.durationIndex = 1;
    a.cast_(mark, a.keeper.guid);
    assert(a.keeper.values.get!UNIT_DYNAMIC_FLAGS & AuraSet.dynTrackUnit, "tracked on the minimap");
    assert(a.hero.session.character.effects.rangedAttackerBonus(a.map.unitOf(a.keeper)) == 140);

    s = a.spell(aspect, SpellEffect.applyAura, ImplicitTarget.caster, 0);
    s.casting.applyAuraName[0] = AuraType.untrackable;
    s.casting.durationIndex = 1;
    s = a.spell(wrath, SpellEffect.applyAura, ImplicitTarget.caster, 10);
    s.casting.applyAuraName[0] = AuraType.modScale;
    s.casting.durationIndex = 1;
    const scale = a.me.values.get!OBJECT_FIELD_SCALE_X;
    a.cast_(aspect);
    a.cast_(wrath);
    assert(a.me.values.getByte!UNIT_FIELD_BYTES_1(3) & AuraSet.visUntrackable);
    assert(isClose(a.me.values.get!OBJECT_FIELD_SCALE_X, scale * 1.1f));
    a.tick(10_000);
    assert(a.me.values.get!PLAYER_TRACK_CREATURES == 0 && a.me.values.get!PLAYER_TRACK_RESOURCES == 0);
    assert(!(a.me.values.getByte!UNIT_FIELD_BYTES_1(3) & AuraSet.visUntrackable));
    assert(isClose(a.me.values.get!OBJECT_FIELD_SCALE_X, scale), "its size back");
    assert(!(a.keeper.values.get!UNIT_DYNAMIC_FLAGS & AuraSet.dynTrackUnit));
}

/// Regeneration's auras: a share in combat, a percentage more out of it, flat health in or out of combat, a power's
/// rate; Bloodrage counts as combat.
unittest
{
    import std.math : isClose;
    import dmangos.world.spells.auras : AuraType, makeAura;
    import dmangos.world.core.defines : Power, Stat;
    import dmangos.protocol.updatefields;

    auto a = new Arena;
    auto me = a.me;
    me.values.set!UNIT_FIELD_STAT0(Stat.spirit, 100u);
    const base = me.healthRegenPerFiveSeconds(1, inCombat: false);
    assert(base > 0 && me.healthRegenPerFiveSeconds(1, true) == 0, "none in combat");
    SpellInfo duringCombat, regen, armor, innervate, bloodrage;
    duringCombat.id = 96030;
    duringCombat.effect[0] = SpellEffect.applyAura;
    duringCombat.casting.applyAuraName[0] = AuraType.modRegenDuringCombat;
    regen = duringCombat;
    regen.id = 96031;
    regen.casting.applyAuraName[0] = AuraType.modHealthRegenPercent;
    armor = duringCombat;
    armor.id = 96032;
    armor.casting.applyAuraName[0] = AuraType.modHealthRegenInCombat;
    innervate = duringCombat;
    innervate.id = 96033;
    innervate.casting.applyAuraName[0] = AuraType.modPowerRegenPercent;
    innervate.miscValue[0] = Power.energy;
    bloodrage = duringCombat;
    bloodrage.id = 29131;
    bloodrage.casting.applyAuraName[0] = AuraType.interruptRegen;
    auto session = a.hero.session.character;
    session.auras.add(makeAura(&duringCombat, me.guid, 60, -1, Yes.positive, [30, 0, 0]));
    assert(isClose(me.healthRegenPerFiveSeconds(1, true), base * 0.3f, 1e-6), "30% kept in combat");
    session.auras.add(makeAura(&regen, me.guid, 60, -1, Yes.positive, [100, 0, 0]));
    assert(isClose(me.healthRegenPerFiveSeconds(1, false), base * 2), "twice as fast out of combat");
    session.auras.add(makeAura(&armor, me.guid, 60, -1, Yes.positive, [3, 0, 0]));
    assert(isClose(me.healthRegenPerFiveSeconds(1, true), base * 0.3f + 3, 1e-6), "and 3 per five seconds always");
    session.auras.add(makeAura(&innervate, me.guid, 60, -1, Yes.positive, [100, 0, 0]));
    assert(me.powerRegenFactor(Power.energy) == 2 && me.powerRegenFactor(Power.mana) == 1);
    assert(!me.regenInterrupted);
    session.auras.add(makeAura(&bloodrage, me.guid, 60, -1, Yes.positive, [0, 0, 0]));
    assert(me.regenInterrupted, "Bloodrage: no regeneration as out of combat");
}

/// Stuck: with no Hearthstone in the bags, a nudge ten yards ahead.
unittest
{
    import std.math : abs, cos;

    auto a = new Arena;
    enum uint stuck = 96034;
    a.spell(stuck, SpellEffect.stuck, ImplicitTarget.caster, 0);
    while (a.me.inventory.count(6948))
        a.me.inventory.destroyCount(6948, 1);
    const from = a.me.position;
    a.cast_(stuck);
    assert(Arena.bodies(a.hero.read(), Opcode.MSG_MOVE_TELEPORT_ACK).length == 1);
    assert(abs(a.me.position.x - (from.x + 10 * cos(from.orientation))) < 0.1f);
}

/// Track Hidden's flag while it lasts; Divine Intervention's untargetable flag, and out of the fight.
unittest
{
    import dmangos.world.spells.auras : AuraType;
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.protocol.updatefields;

    auto a = new Arena;
    enum uint hidden = 96035, intervention = 96036;
    auto s = a.spell(hidden, SpellEffect.applyAura, ImplicitTarget.caster, 0);
    s.casting.applyAuraName[0] = AuraType.trackStealthed;
    s.casting.durationIndex = 1;
    s = a.spell(intervention, SpellEffect.applyAura, ImplicitTarget.caster, 0);
    s.casting.applyAuraName[0] = AuraType.modUnattackable;
    s.casting.durationIndex = 1;
    a.keeper.ai.attackedBy(a.hero.session.character.unit);
    a.cast_(hidden);
    a.cast_(intervention);
    assert(a.me.values.getByte!PLAYER_FIELD_BYTES(0) & 0x02);
    assert((a.me.values.unitFlags & UnitFlags.untargetable) && (a.me.guid in a.keeper.ai.threatList) is null);
    a.tick(10_000);
    assert(!(a.me.values.getByte!PLAYER_FIELD_BYTES(0) & 0x02));
    assert(!(a.me.values.unitFlags & UnitFlags.untargetable));
}
