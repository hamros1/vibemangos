/**
 * Auras on players and the creatures they cast at: applying them, what they do, their periodic
 * ticks, and cancelling them; mixed into `dmangos.world.character.Character`.
 *
 * What an aura does while it lasts: stats, resistances, armor and attack power (the stats are worked
 * out again), speeds (and mounts), water walking, slow fall and hover (`dmangos.world.character.moveorders`),
 * breathing under water (`dmangos.world.character.environment`), a stance or form, being rooted or stunned, and
 * periodic effects:
 * damage and heals over time, food's health and drink's mana, energize, triggered spells. Auras end
 * when their time is up, when cancelled (positive ones), at death, and by what their
 * `AuraInterruptFlags` say: standing up (food and drink), moving, taking damage, casting, attacking.
 * Auras are saved with the character and loaded at login and arrival. A player's shields (school absorbs, mana shields) take damage before it lands; damage shields
 * strike back at melee attackers; auras that trigger a spell proc on melee swings and damaging spells,
 * dealt and taken, and on kills.
 * A party area aura (a paladin's) is given each second to the caster's group members on its map within
 * its radius. Not yet: procs on other events, saved charges (an aura loaded at login has its full charges).
 */
module dmangos.world.spells.aurahandlers;

import std.typecons : Flag, No, Yes;


import dmangos.world.spells.setbonuses : bonusOf, finePercent;
import dmangos.world.spells.ids;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.protocol.movement : MoveOrder;
import dmangos.protocol.packet : Packet;
import dmangos.protocol.spell : extraAuraInfo, spellModifier, updateAuraDuration;
import dmangos.protocol.worldstate : phaseShiftChange;
import dmangos.world.character.achievements : CountedOn, CriteriaType;
import dmangos.world.character.quests : AreaSpell;
import dmangos.world.combat : resilienceReduced;
import dmangos.world.combat.unit : SwingRetaliationReply, UnitKind;
import dmangos.world.objects : isPlayerGuid;
import dmangos.world.objects.dynobject : DynamicObject;
import dmangos.world.objects.updatefields : shapeshiftFormByte, shapeshiftFormField;
import dmangos.world.spells.auraapplication : leechTick, manaLeechTick, remoteLeechTick, remoteManaLeechTick, triggerWithValue;
import dmangos.world.spells.diminishing : DiminishingReturns;
import dmangos.world.spells : SpellInfo;
import dmangos.world.spells.procs : ProcHit;
import dmangos.world.spells.glyphs : glyphTick, guardianSpirit;
import dmangos.world.spells.wotlklanded : totemTick, polymorphLook, rejuvenationJumps, roarOfSacrifice;
import dmangos.world.spells.spelllinks : linkedAuras, linkedEnds;

/// Whether `spell` has an area aura for the whole raid (3.3.5a's `SPELL_EFFECT_APPLY_AREA_AURA_RAID`).
bool raidAreaAura(const(imported!"dmangos.world.spells".SpellInfo)* spell)
{
    return spell.hasEffect(SpellEffect.applyAreaAuraRaid);
}

/**
 * The mana its `MOD_POWER_REGEN` auras give in 5 seconds (drink). 2.4.3's and 3.3.5a's drinks (`spell_drink`: Morning
 * Glory Dew, Star's Tears, ...) give theirs by their next effect, a periodic dummy (850 mana in 5 seconds: 34291), the
 * regeneration's own amount none, as CMaNGOS-tbc's `spell_drink` copies it. (CMaNGOS waits for the dummy's first tick
 * in an arena, its own unconfirmed rule; not here.)
 */
int manaRegenAuras(S)(const ref S set)
{
    int sum = set.totalByMisc(AuraType.modPowerRegen, 0);
    foreach (aura; set.list)
        foreach (i; 0 .. 2)
            if ((aura.effects & (3 << i)) == (3 << i) && aura.type(i) == AuraType.modPowerRegen && aura.misc(i) == 0
                    && aura.amount[i] == 0 && aura.type(i + 1) == AuraType.periodicDummy && aura.amount[i + 1] > 0)
                sum += aura.amount[i + 1];
    return sum;
}

/// See the module documentation.
/// Events auras may proc on (`procFlags`).
enum ProcFlag : uint
{
    kill = 0x2,                /// it killed something worth experience
    dealMeleeSwing = 0x4,      /// it hit with a melee swing
    takeMeleeSwing = 0x8,      /// a melee swing hit it
    dealMeleeAbility = 0x10,   /// its melee ability (Sinister Strike, Mortal Strike) hit
    takeMeleeAbility = 0x20,   /// a melee ability hit it
    dealRangedAttack = 0x40,   /// its ranged attack (Auto Shot, a wand) hit
    takeRangedAttack = 0x80,   /// a ranged attack hit it
    dealRangedAbility = 0x100, /// its ranged ability (Aimed Shot) hit
    takeRangedAbility = 0x200, /// a ranged ability hit it
    dealHelpfulAbility = 0x400,
    takeHelpfulAbility = 0x800,
    dealHarmfulAbility = 0x1000,
    takeHarmfulAbility = 0x2000,
    dealHelpfulSpell = 0x4000, /// its heal landed
    takeHelpfulSpell = 0x8000, /// a heal landed on it
    dealHarmfulSpell = 0x10000, /// its damaging spell hit
    takeHarmfulSpell = 0x20000, /// a damaging spell hit it
    dealHarmfulPeriodic = 0x40000, /// its damage over time ticked
    takeHarmfulPeriodic = 0x80000, /// a damage over time ticked on it
    dealOffHandHit = 0x800000, /// 2.4.3's: its off-hand weapon hit (Combat Potency's only one)
}

final class PlayerAuras
{
    import dmangos.world.spells.casting : SpellCastResult;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.combat.unit : UnitRef;
    import dmangos.world.character : Character;
    import dmangos.scripting.registry : ScriptRuntime;
    import dmangos.world.character : PlayerDirectory;
    import dmangos.world.cluster.hooks : ClusterHooks;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.objects.ships : Ships;
    import dmangos.world.social.group : Groups;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.bytes;

    private Character me;

    // What it uses of the world, handed at construction.
    private ClusterHooks cluster;
    private WorldContext context;
    private WorldEnvironment env;
    private Ships fleet;
    private Groups groups;
    private PlayerDirectory players;
    private ScriptRuntime scripts;

    ///
    this(Character me,
         ClusterHooks cluster,
         WorldContext context,
         WorldEnvironment env,
         Ships fleet,
         Groups groups,
         PlayerDirectory players,
         ScriptRuntime scripts)
    {
        this.me = me;
        this.cluster = cluster;
        this.context = context;
        this.env = env;
        this.fleet = fleet;
        this.groups = groups;
        this.players = players;
        this.scripts = scripts;
    }

    import dmangos.protocol.spell : ClientCancelAura;
    import dmangos.protocol.combat : damageShieldLog;
    import dmangos.world.spells.ids;
    import core.time : Duration;
    import std.random : uniform01;
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.world.spells.auras;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.core.defines : knownPower, Power, UnitFlags;
    import dmangos.world.objects.movement : baseMoveSpeed, MoveType;
    import dmangos.world.session.opcodes;
    import dmangos.world.character.player : DeathState;
    import dmangos.world.combat.relations : canAttack;
    import dmangos.world.spells.casting : duration, effectValue, heartbeatResistChance, SpellTargets, TargetFlags;
    import dmangos.world.combat : armorReducedDamage;
    import dmangos.world.session.packets : ServerStandStateUpdate;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.objects.updatefields;

package(dmangos.world):
    float manaFromDrink = 0; // drink's mana not yet whole

    /// `SPELL_EFFECT_APPLY_AURA` by this player at `target` (`dmangos.world.spells.auraapplication.applyAura`).
    package(dmangos.world) void applyAuraEffect(const(SpellInfo)* spell, size_t i, ulong target, ubyte effects = 0)
    {
        import dmangos.world.spells.caster : Caster;
        import dmangos.world.spells.auraapplication : applyAura;

        auto caster = Caster.of(me);
        applyAura(caster, spell, i, me.map.unit(target), effects);
        static if (isTbc && !isWotlk)
            if (me.state !is null && target != me.state.guid)
                sendExtraAuraInfo(spell, target);
    }

    /// 2.4.3: this player's aura of `spell` on the unit `target`: its time, for this player's target frame.
    package(dmangos.world) void sendExtraAuraInfo(const(SpellInfo)* spell, ulong target)
    {
        auto unit = me.map.unit(target);
        auto set = unit ? unit.auraSet : null;
        if (set is null)
            return;
        const aura = set.find(spell.id, me.state.guid);
        if (aura is null || aura.slot == noSlot || aura.passive)
            return;
        me.deliver(extraAuraInfo(target, aura.slot, spell.id, aura.maxDuration,
            aura.duration));
    }

    // -----------------------------------------------------------------------
    // Area auras (`SPELL_EFFECT_APPLY_AREA_AURA_PARTY`)
    // -----------------------------------------------------------------------

    private Duration sinceAreaAuras;
    /// Whose area aura of which spell.
    private static struct AreaAuraKey
    {
        ulong source;
        uint spell;
    }

    private ulong[][AreaAuraKey] areaAuraGiven; /// the players given it
    import dmangos.cluster.protocol : PartyAreaAura;

    private struct ReceivedAreaAura
    {
        PartyAreaAura renewal;
        Aura aura;
    }

    private ReceivedAreaAura[AreaAuraKey] receivedAreaAuras;

    private static ubyte partyAuraEffects(const(SpellInfo)* spell)
    {
        ubyte effects;
        foreach (i; 0 .. 3)
            if (spell.effect[i] == SpellEffect.applyAreaAuraParty || spell.effect[i] == SpellEffect.applyAreaAuraRaid)
                effects |= cast(ubyte)(1 << i);
        return effects;
    }

    /// Whether `spell` has an area aura for the party.
    private static bool partyAreaAura(const(SpellInfo)* spell)
    {
        return partyAuraEffects(spell) != 0;
    }

    private static bool inPartyAuraRange(Position at, Position source, float radius)
    {
        return at.distanceSq(source) <= radius * radius;
    }

    package void renewPartyAreaAura(const(SpellInfo)* spell, const ref PartyAreaAura renewal)
    {
        import std.math : isFinite;

        const expiresIn = cast(int)(renewal.deadline - fleet.transportNow());
        if (expiresIn <= 0 || expiresIn > PartyAreaAura.lifetime + 500 || renewal.radius <= 0
            || !isFinite(renewal.radius) || !env.clientData.isValidMapCoord(renewal.map, renewal.x, renewal.y, renewal.z)
            || !inPartyAuraRange(me.state.position, Position(renewal.x, renewal.y, renewal.z), renewal.radius)
            || me.dueling.duelingWith(renewal.controller))
            return;
        const effects = renewal.effects & partyAuraEffects(spell);
        if (!effects)
            return;
        const key = AreaAuraKey(renewal.source, renewal.spell);
        if (const previous = key in receivedAreaAuras)
            if (cast(int)(renewal.deadline - previous.renewal.deadline) <= 0 && previous.aura is me.state.auras.find(spell.id))
                return;
        auto aura = me.state.auras.find(spell.id);
        if (aura !is null && aura.caster != renewal.source)
            return;
        if (aura !is null && (aura.amount != renewal.values || aura.effects != effects))
        {
            removeAura(aura);
            aura = null;
        }
        if (aura is null)
        {
            aura = makeAura(spell, renewal.source, renewal.level, -1, Yes.positive, renewal.values);
            aura.effects = cast(ubyte) effects;
            add(aura);
        }
        if (me.state.auras.find(spell.id, renewal.source) is aura)
            receivedAreaAuras[key] = ReceivedAreaAura(renewal, aura);
    }

    private void expirePartyAreaAuras()
    {
        const now = fleet.transportNow();
        foreach (key; receivedAreaAuras.keys)
        {
            auto row = receivedAreaAuras[key];
            const r = &row.renewal;
            if (cast(int)(r.deadline - now) > 0 && me.state.alive && me.map.id == r.map && me.map.instanceId == r.instance
                && me.remoteSpells.sameAuraSubgroup(r.controller, me.state.guid, r.group, raidAreaAura(row.aura.spell))
                && !me.dueling.duelingWith(r.controller)
                && inPartyAuraRange(me.state.position, Position(r.x, r.y, r.z), r.radius))
                continue;
            receivedAreaAuras.remove(key);
            if (me.state.auras.find(key.spell, key.source) is row.aura)
                removeAura(row.aura);
        }
    }

    /// The radius of `spell`'s party area aura.
    private float areaAuraRadius(const(SpellInfo)* spell)
    {
        import dmangos.world.spells.casting : radius;

        foreach (i; 0 .. 3)
            if (spell.effect[i] == SpellEffect.applyAreaAuraParty || spell.effect[i] == SpellEffect.applyAreaAuraRaid) // (the player's talents: Totemic Mastery)
            {
                import dmangos.world.spells.modifiers : SpellModOp;

                return me.spells.spellMod(SpellModOp.radius, spell, radius(*spell, i, env.clientData));
            }
        return 0;
    }

    /**
     * Once a second: each party area aura this player cast on itself (a paladin's aura), and each of its
     * totems', is given to the members of its group on this map within its radius (and, a totem's, to the
     * player too), as the source's aura (its caster the source); those who left the radius or the group, or
     * whose source lost it, lose it.
     */
    package(dmangos.world) void updateArea(Duration elapsed)
    {
        import core.time : seconds;
        import dmangos.world.cluster.replication : Replica;
        import std.algorithm.comparison : min;
        import std.algorithm.searching : canFind;
        import dmangos.world.character.player : DeathState;

        sinceAreaAuras += elapsed;
        if (sinceAreaAuras < 1.seconds || me.state is null)
            return;
        sinceAreaAuras = Duration.zero;
        expirePartyAreaAuras();
        me.petAuras.updatePetAreaAuras(); // (`dmangos.world.creatures.petauras`)
        struct Source
        {
            ulong guid;
            Position at;
            Aura[] auras;
            bool toOwner; /// the player itself gets it too (a totem's)
        }
        Source[] sources;
        {
            Aura[] own;
            if (me.state.deathState == DeathState.alive)
                foreach (aura; me.state.auras.list)
                    if (aura.caster == me.state.guid && partyAreaAura(aura.spell))
                        own ~= aura;
            sources ~= Source(me.state.guid, me.state.position, own, false);
        }
        foreach (totem; me.pets.ownTotems())
        {
            Aura[] given;
            foreach (aura; totem.auras.list)
                if (partyAreaAura(aura.spell))
                    given ~= aura;
            sources ~= Source(totem.guid, totem.position, given, true);
        }
        // Its pet's (an imp's Blood Pact, a felhunter's Paranoia), as a totem's.
        if (auto pet = me.pets.ownPet)
            if (pet !is me.pets.charmed_ && me.map.findObject(pet.guid) is pet)
            {
                Aura[] given;
                if (pet.alive)
                    foreach (aura; pet.auras.list)
                        if (aura.caster == pet.guid && partyAreaAura(aura.spell))
                            given ~= aura;
                sources ~= Source(pet.guid, pet.position, given, true);
            }
        // The party's (its subgroup's), and the rest of its raid's, whom 3.3.5a's raid auras reach.
        typeof(me)[] members = [me], raidMembers;
        Replica[] remote, raidRemote;
        auto group = groups.of(me.state.guid);
        if (group !is null)
            foreach (ref m; group.members)
                if (m.guid != me.state.guid)
                {
                    const party = m.subGroup == group.subGroupOf(me.state.guid);
                    if (auto s = players.onlinePlayer(m.guid))
                    {
                        if (s.state !is null && s.map is me.map)
                            (party ? members : raidMembers) ~= s;
                    }
                    else if (cluster.sendPartyAreaAura !is null && env.canWrite())
                        if (auto copy = cast(Replica) me.map.findObject(m.guid))
                            (party ? remote : raidRemote) ~= copy;
                }
        // Sources that lost an aura (or are gone) take it back first, so a replacing source's is given now.
        bool[AreaAuraKey] current;
        foreach (ref src; sources)
            foreach (aura; src.auras)
                if (aura.effects & partyAuraEffects(aura.spell))
                    current[AreaAuraKey(src.guid, aura.spell.id)] = true;
        foreach (key, given; areaAuraGiven.dup)
            if (key !in current)
            {
                areaAuraGiven.remove(key);
                takeAreaAuraKey(key, given);
            }
        foreach (ref src; sources)
            foreach (aura; src.auras)
            {
                const key = AreaAuraKey(src.guid, aura.spell.id);
                const r = areaAuraRadius(aura.spell);
                const effects = aura.effects & partyAuraEffects(aura.spell);
                if (!effects)
                    continue;
                ulong[] given;
                const raid = raidAreaAura(aura.spell);
                foreach (m; raid ? members ~ raidMembers : members)
                {
                    if ((m is me && !src.toOwner) || m.state.deathState != DeathState.alive
                        || m.dueling.duelingWith(me.state.guid))
                        continue;
                    if (!inPartyAuraRange(m.state.position, src.at, r))
                        continue;
                    given ~= m.state.guid;
                    m.auras.receivedAreaAuras.remove(key);
                    if (m.state.auras.find(aura.spell.id) is null)
                    {
                        auto granted = makeAura(aura.spell, src.guid, aura.casterLevel, -1, Yes.positive, aura.amount);
                        granted.effects = cast(ubyte) effects;
                        m.auras.add(granted);
                    }
                }
                foreach (recipient; raid ? remote ~ raidRemote : remote)
                    if (inPartyAuraRange(recipient.position, src.at, r))
                    {
                        const ms = aura.duration < 0 ? PartyAreaAura.lifetime
                            : min(cast(uint) aura.duration, PartyAreaAura.lifetime);
                        const renewal = PartyAreaAura(src.guid, me.state.guid, recipient.guid, group.id, aura.spell.id,
                            me.map.id, me.map.instanceId, fleet.transportNow() + ms, aura.casterLevel,
                            src.at.x, src.at.y, src.at.z, r, aura.amount, cast(ubyte) effects);
                        me.map.holdCasterReplica(src.guid, recipient.owner, ms + 1_000);
                        cluster.sendPartyAreaAura(recipient.owner, renewal);
                    }
                foreach (g; areaAuraGiven.get(key, null))
                    if (!given.canFind(g))
                        takeAreaAura(g, aura.spell.id, src.guid);
                areaAuraGiven[key] = given;
            }
    }

    /// The area auras this player gives go from everyone it gave them to (it leaves, dies, logs out).
    package(dmangos.world) void areaOnLeave()
    {
        foreach (key, given; areaAuraGiven)
            takeAreaAuraKey(key, given);
        areaAuraGiven = null;
        foreach (key, received; receivedAreaAuras)
            if (me.state.auras.find(key.spell, key.source) is received.aura)
                removeAura(received.aura);
        receivedAreaAuras = null;
    }

    private void takeAreaAuraKey(const AreaAuraKey key, const(ulong)[] given)
    {
        foreach (g; given)
            takeAreaAura(g, key.spell, key.source);
    }

    /// Player `member` loses the aura of `spell` that `source` gave it.
    private void takeAreaAura(ulong member, uint spell, ulong source)
    {
        auto s = member == me.state.guid ? me : players.onlinePlayer(member);
        if (s is null || s.state is null)
            return;
        foreach (aura; s.state.auras.list.dup)
            if (aura.spell.id == spell && aura.caster == source)
                s.auras.removeAura(aura);
    }

    /**
     * Damage of `school` (an index) about to hit this player: its shields take what they can, and the
     * rest is left in `damage`. A school absorb (Power Word: Shield, Ice Barrier) takes up to what it has
     * left; a mana shield too, while the player has the mana, each point costing the effect's multiple
     * value in mana. A shield used up goes. Returns what was absorbed.
     */
    public uint absorbIncoming(uint school, ref uint damage, ulong attacker = 0)
    {
        if (me.state is null || damage == 0)
            return 0;
        static if (isTbc)
            damage = me.classRules.cheatDeathProtection(damage);
        const absorbed = me.unit.absorbShields(school, damage, attacker); // (`attacker`: Reflective Shield's)
        me.effects.splitDamage(school, damage); // Blessing of Sacrifice: a share to its paladin
        me.petAuras.splitDamagePct(school, damage); // Soul Link: a share to the demon (`dmangos.world.creatures.petauras`)
        roarOfSacrifice(me, school, damage);
        static if (isTbc)
            damage = me.classRules.cheatDeath(guardianSpirit(me, damage));
        if (absorbed)
            me.flushPlayerChanges();
        return absorbed;
    }

    private bool inProc; /// casting what procs cast

    /**
     * Something happened to this player (`flags`: `ProcFlag`s) with `other`, the unit it struck or that struck
     * it, and `hit` tells how (the spell, a crit, a dodge): its auras that proc on it do what they do
     * (`dmangos.world.spells.procs`, `runProcs`). A spell cast by a proc does not set off procs itself.
     */
    package(dmangos.world) void procAuras(uint flags, UnitRef other, ProcHit hit
        = ProcHit.init)
    {
        if (me.state is null || !me.state.alive || inProc)
            return;
        inProc = true;
        scope (exit)
            inProc = false;
        me.procs.runProcs(flags, other, hit);
    }

    /**
     * A melee swing of `attacker`'s hit this player: each damage shield (Thorns) hurts the attacker by its
     * amount, in its spell's school (`SMSG_SPELLDAMAGESHIELD`).
     */
    package(dmangos.world) void damageShields(UnitRef attacker,
        scope SwingRetaliationReply reply = null)
    {
        import dmangos.bytes : ByteWriter;
        import dmangos.world.combat.unit : Blow, dealDamage;

        if (me.state is null || !attacker)
            return;
        uint[2][] hits; // damage, school
        foreach (aura; me.state.auras.list)
            foreach (i; 0 .. 3)
                if ((aura.effects & (1 << i)) && aura.type(i) == AuraType.damageShield && aura.amount[i] > 0)
                    hits ~= [cast(uint) aura.amount[i], aura.spell.casting.school];
        foreach (hit; hits)
        {
            if (!attacker.alive)
                return;
            if (reply !is null)
            {
                reply(hit[0], hit[1], 0, 1);
                continue;
            }
            me.map.sendToWatchers(me, damageShieldLog(me.state.guid, attacker.combatGuid, hit[0], hit[1]), Yes.includeSelf);
            dealDamage(me.unit, attacker, hit[0], Blow.spell());
        }
    }

    /// Whether `spell`'s first effect strikes the enemies around its destination (and not its unit).
    private static bool atDestination(const(SpellInfo)* spell)
    {
        return spell.implicitTargetA[0] == ImplicitTarget.enemiesAroundDest;
    }

    /// A channel's tick at what it is channelled at: a unit (here or another node's), or a spot (2.4.3's Blizzard:
    /// its area's dynamic object), the tick then at the spot; a Forever realm's tick around it (Mind Sear's), there.
    private void castAtChannelled(const(imported!"dmangos.world.spells".SpellInfo)* spell, ulong channelled)
    {
        import dmangos.world.spells.classspells : CustomValues;
        import dmangos.world.cluster.replication : Replica;

        auto found = me.map.findObject(channelled);
        if (auto spot = cast(DynamicObject) found)
        {
            auto at = SpellTargets(TargetFlags.destLocation);
            at.dest = [spot.position.x, spot.position.y, spot.position.z];
            me.spells.castSpell(spell, at, Yes.triggered, 0);
        }
        else if (auto replica = cast(Replica) found)
            me.spells.castProcAtReplica(spell, replica, CustomValues.init);
        else if (env.settings.forever && atDestination(spell) && found !is null) // (a tick around it: Mind Sear's)
        {
            auto at = SpellTargets(TargetFlags.destLocation);
            at.dest = [found.position.x, found.position.y, found.position.z];
            me.spells.castSpell(spell, at, Yes.triggered, 0);
        }
        else
            me.spells.castSpell(spell, SpellTargets(TargetFlags.unit, channelled), Yes.triggered, 0);
    }

    /// A transform's model on (`apply`), or the newest left's (`auraEffects`).
    private void transform(Aura aura, size_t i, bool apply)
    {
        import dmangos.world.creatures.creature : chooseDisplay;

        if (!apply)
            return restoreDisplay();
        enum uint pinkPig = 16358; // an unknown creature's
        aura.amount[i] = 0;
        if (const misc = aura.misc(i))
        {
            const t = cast(uint) misc in env.worldData.creatureTemplates;
            aura.amount[i] = polymorphLook(me.map.unit(aura.caster), aura.spell, misc,
                t is null ? pinkPig : cast(int) chooseDisplay(*t, me.map.random));
        }
        if (aura.amount[i] > 0 && me.state.deathState == DeathState.alive)
            me.state.values.set!UNIT_FIELD_DISPLAYID(aura.amount[i]);
    }

    /// The mount shown (0: none); 2.4.3 also flags the unit mounted (`UNIT_FLAG_MOUNT`, CMaNGOS-tbc `Unit::Mount`).
    private void setMountDisplay(uint display)
    {
        me.state.values.set!UNIT_FIELD_MOUNTDISPLAYID(display);
        static if (isTbc)
        {
            enum uint unitFlagMount = 0x08000000;
            const unitFlags = me.state.values.unitFlags;
            me.state.values.set!UNIT_FIELD_FLAGS(display ? unitFlags | unitFlagMount : unitFlags & ~unitFlagMount);
        }
    }

    /// The aura on this player: its effects begin (if new), its duration shown.
    package(dmangos.world) bool add(Aura aura, uint presetStacks = 0)
    {
        bool isNew;
        if (auto displaced = me.state.auras.displacedBy(aura, me.state.values)) // another's that may not stay beside it
            removeAura(displaced);
        const had = me.state.auras.find(aura.spell.id, aura.caster);
        const stacksBefore = had is null ? 0 : had.stacks;
        auto applied = me.state.auras.apply(aura, me.state.values, isNew, presetStacks);
        if (applied is null)
            return false;
        if (isNew)
        {
            auraEffects(applied, apply: true);
            me.spells.cooldowns.auraLanded(applied); // (Anniversary's Sated)
            static if (isWotlk) // ("gain an aura": TrinityCore's `GAIN_AURA`, as it is applied)
                me.state.countAchievement(CriteriaType.gainAura, applied.spell.id, 1,
                    CountedOn(me.map.unit(applied.caster)));
        }
        else if (changesStats(applied)) // one more stack (Blessing of the Claw's health): the stats of its amounts again
            me.state.refreshEquipmentStats(env.worldData);
        checkpointEncounterAura(applied);
        sendDuration(applied);
        if (applied.spell.links.length && (isNew || applied.stacks > stacksBefore) && me.map !is null)
            linkedAuras(me.unit, applied);
        me.flushPlayerChanges();
        if (isNew) // its spell's script hears of each of its effects (whoever cast it)
        {
            import dmangos.scripting.api : AuraApplied, EntityRef;

            foreach (i; 0 .. 3)
                if (applied.effects & (1 << i))
                    me.scriptHooks.spellEvent(applied.spell, AuraApplied(EntityRef(applied.caster), EntityRef(me.state.guid),
                        cast(ubyte) i, applied.amount[i]));
        }
        // A creature's or its own, one more stack: its script hears (Gronn Lord's Grasp: stoned at five).
        else if (applied.stacks > stacksBefore && stacksBefore)
        {
            import dmangos.scripting.api : AuraStacked, EntityRef;

            if (applied.caster == me.state.guid)
                me.scriptHooks.spellEvent(applied.spell, AuraStacked(EntityRef(me.state.guid), EntityRef(me.state.guid),
                    applied.stacks));
            else if (auto caster = me.map.creatureAt(applied.caster))
                if (caster.ai !is null)
                    caster.ai.spellScriptEvent(applied.spell, AuraStacked(EntityRef(caster.guid),
                        EntityRef(me.state.guid), applied.stacks));
        }
        return true;
    }

    /**
     * The model the player shows without the transform that went: the newest transform left's (a harmful one
     * first), else its own (CMaNGOS's `RestoreDisplayId`). A ghost keeps its wisp.
     */
    private void restoreDisplay()
    {
        if (me.state.deathState != DeathState.alive)
            return;
        int model;
        bool harmful;
        foreach (aura; me.state.auras.list)
            foreach (i; 0 .. 3)
                if ((aura.effects & (1 << i)) && aura.type(i) == AuraType.transform && aura.amount[i] > 0
                        && (!harmful || !aura.positive))
                {
                    model = aura.amount[i];
                    harmful = !aura.positive;
                }
        me.state.values.set!UNIT_FIELD_DISPLAYID(model > 0 ? cast(uint) model : me.state.values.get!UNIT_FIELD_NATIVEDISPLAYID);
    }

    /// A script set `aura`'s stacks: the stats its amounts count in are worked out again.
    package void stacksChanged(const Aura aura)
    {
        if (changesStats(aura))
            me.state.refreshEquipmentStats(env.worldData);
    }

    /// The transform aura of `spell` on this player shows `model` (a script's: the Orb of Deception's); false if it
    /// has no such aura.
    package bool transformModel(uint spell, uint model)
    {
        auto aura = me.state is null || model == 0 ? null : me.state.auras.find(spell);
        if (aura is null)
            return false;
        foreach (i; 0 .. 3)
            if ((aura.effects & (1 << i)) && aura.type(i) == AuraType.transform)
                aura.amount[i] = cast(int) model;
        restoreDisplay();
        me.flushPlayerChanges();
        return true;
    }

    /// This player's diminishing returns on crowd control in PvP (`dmangos.world.spells.diminishing`).
    private DiminishingReturns diminishing;

    /**
     * How long a hostile aura of `spell` lasting `ms`, cast by a player or a player's pet or totem, lasts on this
     * player: diminished by the auras of its category before it (full, half, a quarter); 0 when it is immune to them
     * for now.
     */
    package int diminishedDuration(const(SpellInfo)* spell, int ms)
    {
        import dmangos.world.spells.diminishing : drCategory, pvpCapOf;

        uint level;
        return diminishing.apply(drCategory(*spell), ms, env.now(), level, pvpCapOf(*spell));
    }

    /// A modifier's last charge spent (`Spells.spendChargedMods`): it ends, and what follows (`Procs.chargedModSpent`).
    package(dmangos.world) void removeSpent(Aura aura)
    {
        me.procs.chargedModSpent(aura);
    }

    /// The aura ends (`expired`: its time ran out): its slot empties, its effects end.
    package(dmangos.world) void removeAura(Aura aura, bool expired = false)
    {
        if (!aura.positive) // a diminished one's 15 seconds count from its end, broken early or not
            diminishing.ended(imported!"dmangos.world.spells.diminishing".drCategory(*aura.spell), env.now());
        me.state.auras.remove(aura, me.state.values);
        auraEffects(aura, apply: false);
        if (aura.caster == me.state.guid)
            me.spells.cooldowns.eventEnded(aura.spell); // Presence of Mind's cooldown starts now
        static if (isWotlk) // (still flying when the warning ran out: set down)
            if (expired && (aura.spell.id == restrictedFlightDalaran || aura.spell.id == restrictedFlightWintergrasp))
                if (const down = env.worldData.spells.spell(parachute))
                {
                    import dmangos.world.spells.casting : SpellTargets, TargetFlags;

                    me.spells.castSpell(down, SpellTargets(TargetFlags.self, me.state.guid), Yes.triggered, 0);
                }
        checkpointEncounterAura(aura);
        if (aura.spell.links.length && me.map !is null)
            linkedEnds(me.unit, aura);
        static if (isTbc)
            if (expired)
            {
                bloom(aura);
                me.classRules.ranOut(aura); // (Invisibility's fade, Guardian Spirit's glyph)
            }
        if (expired) // (a Forever realm's Bloom)
        {
            import dmangos.world.spells.foreverhooks : foreverAuraEnded;

            foreverAuraEnded(me.map, me.map.unit(me.state.guid), aura, dispelled: false);
        }
        me.flushPlayerChanges();
        {
            import dmangos.scripting.api : AuraEnded, EntityRef;

            foreach (i; 0 .. 3)
                if (aura.effects & (1 << i))
                    me.scriptHooks.spellEvent(aura.spell, AuraEnded(EntityRef(aura.caster), EntityRef(me.state.guid), cast(ubyte) i,
                        expired, aura.scriptValue,
                        spent: aura.type(i) == AuraType.schoolAbsorb && aura.amount[i] <= 0));
        }
        if (me.battlefield.battleground_.instance)
            if (auto copy = me.battlefield.current())
                copy.rules.auraLost(copy, me.state.guid, aura.spell.id); // a flag's: it falls
        // Its caster's class rules, as a creature's aura tells them (Wyvern Sting's poison as it wakes, Improved
        // Scorpid Sting's stamina with the sting): a player was never told (audit 2026-12-01).
        if (aura.caster != me.state.guid && me.map !is null)
            if (auto caster = me.map.unit(aura.caster))
                caster.auraEndedOn(me.unit, aura);
    }

    /**
     * 2.4.3: Lifebloom ran its time: it blooms, healing its holder for its second effect's amount (33778, "Lifebloom";
     * the bloom is the holder's, as Earth Shield's heal: the cores' cast it as the druid's). 3.3.5a's by its stacks,
     * "and the Druid regains half the cost of the spell" (its tooltip; 64372's mana, a stack's half each, as
     * TrinityCore's script; the druid here).
     */
    package(dmangos.world) void bloom(const Aura aura)
    {
        import dmangos.world.spells.classspells : CustomValues;

        enum uint lifebloomBloom = 33778;
        enum uint familyDruid = 7;
        enum ulong lifebloomFlag = 0x10_0000_0000;
        const s = aura.spell;
        if (s.casting.spellFamilyName != familyDruid || !(s.casting.spellFamilyFlags & lifebloomFlag) || aura.amount[1] <= 0
            || !me.state.alive)
            return;
        const stacks = isWotlk && aura.stacks ? cast(int) aura.stacks : 1;
        me.classRules.castCustom(lifebloomBloom, me.state.guid, CustomValues.first(aura.amount[1] * stacks));
        static if (isWotlk)
            if (auto druid = cast(Character) me.map.find(aura.caster))
                if (druid.state !is null && druid.state.alive)
                {
                    enum uint manaBack = 64_372;
                    const cost = s.casting.manaCost + s.casting.manaCostPercentage * druid.state.stats.baseMana / 100;
                    druid.classRules.castCustom(manaBack, druid.state.guid, CustomValues.first(cast(int)(cost * stacks / 2)));
                }
    }

    /**
     * The player is in shapeshift form `form` (0: none): its `UNIT_FIELD_BYTES_1` byte, and the creature type the form
     * makes it (`SpellShapeshiftForm.dbc`: a beast in Cat Form, which Hibernate may take: audit 2026-12-01, R13; none,
     * a humanoid again).
     */
    private void takeForm(ubyte form)
    {
        me.state.values.setByte!(shapeshiftFormField)(shapeshiftFormByte, form);
        me.state.formCreatureType = 0;
        if (form)
            if (const entry = env.clientData.spellShapeshiftForms.lookup(form))
                if (entry.creatureType > 0)
                    me.state.formCreatureType = entry.creatureType;
    }

    /// The negative auras go, and with `positive` the positive ones too (not the passive).
    package(dmangos.world) void dispelAll(bool positive)
    {
        if (me.state is null)
            return;
        foreach (aura; me.state.auras.list.dup)
            if (!aura.passive && (positive || !aura.positive))
                removeAura(aura);
    }

    /// `SMSG_UPDATE_AURA_DURATION`: how long the aura in its slot lasts, for the client's buff bar.
    package(dmangos.world) void sendDuration(const Aura aura)
    {
        if (aura.slot == noSlot || aura.passive)
            return;
        static if (isWotlk) // with the aura itself
            me.state.auras.writeSlot(aura, me.state.values);
        else
            me.deliver(updateAuraDuration(aura.slot, cast(uint) aura.duration));
    }

    /**
     * Whether one of the aura's effects counts in the player's stats (an attribute, resistance, attack power, health or
     * power, a skill, damage done or taken, the melee chances or a speed of attack or cast), so that its coming, going or
     * stacking works them out again. Another's (Defensive State's, a periodic damage's) leaves them, and with them a
     * game master's `.modify hp`, as they are.
     */
    static bool changesStats(const Aura aura)
    {
        import dmangos.world.spells.tooltipeffects : hiddenEffectsOf;

        if (hiddenEffectsOf(aura.spell.id).length > 0) // what only its tooltip gives
            return true;
        foreach (i; 0 .. 3)
            if (aura.effects & (1 << i))
                switch (aura.type(i))
                {
                case AuraType.modStat, AuraType.modPercentStat, AuraType.modResistance, AuraType.modAttackPower,
                    AuraType.modRangedAttackPower, AuraType.modIncreaseHealth, AuraType.modIncreaseEnergy,
                    AuraType.modTotalStatPercentage, AuraType.modBaseResistancePct, AuraType.modResistancePct,
                    AuraType.modIncreaseHealthPercent, AuraType.modIncreaseEnergyPercent, AuraType.modBaseHealthPct, AuraType.modAttackPowerPct,
                    AuraType.modOffhandDamagePct, AuraType.modSkill, AuraType.modSkillTalent,
                    AuraType.modDamagePercentDone, AuraType.modDamagePercentTaken, AuraType.modDamageTaken, AuraType.modDamageDoneVersus, AuraType.modDamageDoneVersusAuraState,
                    AuraType.modCritPercentVersus, AuraType.modThreat, AuraType.modMechanicResistance, AuraType.modShieldBlockvaluePct,
                    AuraType.modShieldBlockvalue, AuraType.modArmorPenetrationPct,
                    AuraType.modMeleeHaste, AuraType.modRangedHaste, AuraType.modAttackSpeed, AuraType.modRangedAmmoHaste,
                    AuraType.modResistanceExclusive, AuraType.modCastingSpeed, AuraType.modResistanceOfStatPercent,
                    AuraType.modCombatSpeed,
                    AuraType.modCritPercent, AuraType.modDodgePercent, AuraType.modParryPercent, AuraType.modBlockPercent,
                    AuraType.modCritChanceAll, AuraType.modBlockCritChance, AuraType.deflectSpells,
                    AuraType.trackCreatures: // (a Forever realm's Improved Tracking: `foreverrules.improvedTracking`)
                case AuraType.modDisarm, AuraType.modDisarmOffhand, AuraType.modDisarmRanged: // the weapon's damage
                    return true;
                default:
                    break;
                }
        return false;
    }

    private void updateNpcCharm(Aura aura, size_t effect, bool apply)
    {
        if (aura.type(effect) == AuraType.aoeCharm || (scripts !is null && scripts.rule(aura.spell.id).npcCharmControlsPlayer))
            me.crowdControl.npcCharmChanged(aura, apply);
    }

    /**
     * What an aura's effects do as it begins (`apply`) and ends: the aura types this
     * server handles.
     */
    /// A mechanic's immunity that purges, applied: the player's auras of that mechanic go (`auraEffects`).
    private void purgeMechanics(Aura aura, bool apply)
    {
        import dmangos.world.spells.auras : purgedBy;

        if (apply)
            foreach (other; me.state.auras.list.dup)
                if (other.purgedBy(aura))
                    removeAura(other);
    }

    /// 3.3.5a's Intervene on it (aura 231): "reducing their total threat by $59667s1%" (59667's -10), with each
    /// creature near that fights it.
    private void intervened(const Aura aura)
    {
        static if (isWotlk)
            if (aura.caster != me.state.guid && me.map !is null)
                if (const cut = env.worldData.spells.spell(59_667))
                    foreach (c; me.map.creaturesNear(me.state.position, 100))
                        if (c.ai !is null && me.state.guid in c.ai.threatList)
                            c.ai.modifyThreatPercent(me.state.guid, cut.basePoints[0] + 1);
    }

    private void invisibilityChanged(Aura aura, bool apply)
    {
        if (apply)
            interrupt(AuraInterrupt.stealthInvisCancels, aura);
        enum ubyte glow = 0x40; // PLAYER_FIELD_BYTE2_INVISIBILITY_GLOW
        enum glowByte = isWotlk ? 3 : 1;
        const bytes = me.state.values.getByte!PLAYER_FIELD_BYTES2(glowByte);
        const glowing = me.state.auras.has(AuraType.modInvisibility);
        me.state.values.setByte!PLAYER_FIELD_BYTES2(glowByte, cast(ubyte)(glowing ? bytes | glow : bytes & ~glow));
        if (me.map !is null)
            me.map.refreshVisibility(me);
    }

    void auraEffects(Aura aura, bool apply)
    {
        bool speeds, movement, movementAuras, breathing, stats = changesStats(aura);
        me.classRules.auraChanged(aura, apply); // a seal
        me.petAuras.ownerAuraChanged(aura, apply); // a talent of its pet's (`dmangos.world.creatures.petauras`)
        foreach (i; 0 .. 3)
        {
            if (!(aura.effects & (1 << i)))
                continue;
            switch (aura.type(i))
            {
            case AuraType.aoeCharm, AuraType.modCharm:
                updateNpcCharm(aura, i, apply);
                break;
            // Speeds (`dmangos.world.character.moveorders`: `speedRate`), 2.4.3's flight speeds too.
            case AuraType.modIncreaseSpeed, AuraType.modDecreaseSpeed, AuraType.modIncreaseSwimSpeed,
                    AuraType.modIncreaseMountedSpeed, AuraType.modSpeedAlways, AuraType.modMountedSpeedAlways,
                    AuraType.modSpeedNotStack, AuraType.modMountedSpeedNotStack, AuraType.useNormalMovementSpeed,
                    AuraType.modFlightSpeed, AuraType.modFlightSpeedStacking, AuraType.modFlightSpeedNotStacking,
                    AuraType.modFlightSpeedMountedStacking, AuraType.modFlightSpeedMountedNotStacking:
                speeds = true;
                break;
            // (2.4.3: flying; a flying mount's speed lets it fly)
            case AuraType.waterWalk, AuraType.featherFall, AuraType.hover, AuraType.fly, AuraType.modFlightSpeedMounted:
                movementAuras = speeds = true;
                break;
            case AuraType.waterBreathing, AuraType.modWaterBreathing:
                breathing = true;
                break;
            case AuraType.forceReaction: // a disguise: `dmangos.world.character.reputationhandlers`
                me.reputations.forceReaction(cast(uint) aura.misc(i), aura.amount[i], apply);
                break;
            // A transform (the Wondervolt's shapes, a hex): the model of its misc value's creature (a script's for none:
            // the Orb of Deception's), until it goes and the newest left shows (CMaNGOS's `HandleAuraTransform`).
            case AuraType.transform:
                transform(aura, i, apply);
                break;
            case AuraType.mounted:
                speeds = true; // mounted, the mount's speed counts instead of the speed on foot
                uint display;
                if (apply)
                    if (const t = cast(uint) aura.misc(i) in env.worldData.creatureTemplates)
                        display = t.modelId1;
                setMountDisplay(display);
                interrupt(apply ? AuraInterrupt.mounting : AuraInterrupt.dismount, aura);
                me.mounting.petModeAtMount(apply); // the pet's bar greyed out while riding (`dmangos.world.character.mounting`)
                break;
            // An immunity purges what ends with one (a carried flag: `AURA_INTERRUPT_FLAG_INVULNERABILITY_BUFF_CANCELS`):
            // an effect immunity that helps, a school immunity with `SPELL_ATTR_EX_IMMUNITY_PURGES_EFFECT`.
            case AuraType.effectImmunity, AuraType.schoolImmunity:
                enum uint invulnerabilityCancels = 0x00200000, immunityPurges = 0x00008000;
                if (apply && (aura.type(i) == AuraType.effectImmunity ? aura.positive
                        : (aura.spell.attributesEx & immunityPurges) != 0))
                    interrupt(invulnerabilityCancels, aura); // not itself (Silithyst, 29519, has both)
                break;
            // A mechanic's immunity that purges (Berserker Rage and fear, Blessing of Freedom and roots): the
            // player's auras of that mechanic go (CMaNGOS's `RemoveAurasAtMechanicImmunity`).
            case AuraType.mechanicImmunity, AuraType.mechanicImmunityMask:
                purgeMechanics(aura, apply);
                break;
            case AuraType.retainComboPoints: // Premeditation ran out: its combo points with it
                if (!apply)
                    me.spells.combo.retainedExpired(aura.amount[i]);
                break;
            case AuraType.addFlatModifier, AuraType.addPctModifier: // talents: the client's numbers
                if (me.map !is null) // in the world (at login they all go at once: `sendAllSpellMods`)
                    spellModChanged(aura, i);
                break;
            case AuraType.modStealth: // who sees it changes (`Map`'s `playerSees`); a carried flag falls
                if (apply)
                    interrupt(AuraInterrupt.stealthInvisCancels, aura);
                if (me.map !is null)
                    me.map.refreshVisibility(me);
                break;
            case AuraType.modInvisibility:
                invisibilityChanged(aura, apply);
                break;
            case AuraType.addCasterHitTrigger:
                if (apply)
                    intervened(aura);
                break;
            case AuraType.overrideSpells, AuraType.setVehicleId:
                import dmangos.world.spells.overridebars : updateOverridePresentation;
                static if (isWotlk)
                    updateOverridePresentation(aura.type(i), me.map, me.state.guid, env.clientData, me.state.values,
                        me.state.auras);
                break;
            case AuraType.modInvisibilityDetection, AuraType.phase: // what it sees changes
                sightChanged(aura.type(i));
                break;
            case AuraType.modShapeshift:
                // One form, one stance at a time: the one it was in ends first.
                if (apply)
                    foreach (other; me.state.auras.list.dup)
                        if (other !is aura && other.has(AuraType.modShapeshift))
                            removeAura(other);
                takeForm(apply ? cast(ubyte) aura.misc(i) : 0);
                if (apply)
                    interrupt(AuraInterrupt.shapeshifting, aura);
                me.talents.refreshFormBoundPassives(); // the form's own passives, its talents'
                if (apply)
                    me.classRules.shapeshifted(cast(ubyte) aura.misc(i));
                if (apply && me.map !is null) // (in the world: a stance taken, not one put back at login)
                    me.physicalClasses.warriorStanceTaken();
                break;
            case AuraType.modRoot:
                movement = true;
                break;
            case AuraType.feignDeath: // creatures let the player be, if it is not seen through
                me.effects.feignDeathAura(aura, apply);
                break;
            case AuraType.modTotalThreat: // Fade: less threat with every creature, while it lasts
                me.effects.fadeThreat(aura, i, apply);
                break;
            // Tracking: the minimap's creature types and resources (`PLAYER_TRACK_CREATURES`, `_RESOURCES`), a bit
            // for each type (the misc value, from 1).
            case AuraType.trackCreatures, AuraType.trackResources, AuraType.trackStealthed:
                me.effects.trackingAura(aura, i, apply);
                break;
            case AuraType.modUnattackable: // Divine Intervention: out of every fight, and nothing may target it
                me.effects.unattackableAura(apply);
                break;
            // Crowd control (CMaNGOS's `SetStunned`, `SetFleeing`, `SetConfused`, silence, pacify, disarm): on the
            // unit's flags while any such aura lasts; as it begins, what it stops stops.
            case AuraType.modStun:
                movement = true;
                crowdControlChanged(apply, Yes.stopsCasting);
                break;
            case AuraType.modFear:
                crowdControlChanged(apply, Yes.stopsCasting);
                break;
            case AuraType.modConfuse:
                crowdControlChanged(apply, Yes.stopsCasting);
                break;
            case AuraType.modSilence:
                crowdControlChanged(apply, No.stopsCasting);
                if (apply && me.spells.generic.active && me.spells.generic.spell.casting.preventionType == 1)
                    me.spells.interruptCast(SpellCastResult.interrupted);
                if (apply && me.spells.channel.spell !is null && me.spells.channel.spell.casting.preventionType == 1)
                    me.spells.channel.end(Yes.cancelled);
                break;
            case AuraType.modPacify, AuraType.modPacifySilence: // (60, both: Hex's "cannot attack or cast spells")
                crowdControlChanged(apply, aura.type(i) == AuraType.modPacify ? No.stopsCasting : Yes.stopsCasting);
                if (apply)
                    me.melee.stop(No.clientInitiated);
                break;
            case AuraType.modDisarm:
                crowdControlChanged(apply, No.stopsCasting);
                break;
            case AuraType.preventsFleeing: // a fear on it stops or starts fleeing
                crowdControlChanged(apply: false, No.stopsCasting);
                break;
            default:
                break;
            }
        }
        // Food and drink sit down.
        if (apply && (aura.spell.casting.auraInterruptFlags & AuraInterrupt.standingCancels)
            && me.state.values.getByte!UNIT_FIELD_BYTES_1(0) == 0)
        {
            me.state.setStandState(1);
            me.send(ServerStandStateUpdate(1));
        }
        refreshAuraStats(aura, apply, stats);
        if (speeds)
            me.moveOrders.refreshSpeeds();
        if (movement)
            refreshRooted();
        if (movementAuras)
            me.moveOrders.refreshMovementAuras();
        if (breathing)
            me.surroundings.refreshWaterBreathing();
    }

    private void refreshAuraStats(Aura aura, bool apply, bool stats)
    {
        // The health Last Stand's aura grants (12976, `MOD_INCREASE_HEALTH`: "grants you 30% of your maximum hit
        // points... After the effect expires, the hit points are lost"): the health itself, not only its maximum.
        // 3.3.5a's Survival Instincts' (50322) and Vampiric Blood's (55233) alike.
        enum uint lastStandHealth = 12976, instinctsHealth = 50_322;
        int granted;
        foreach (i; 0 .. 3)
            if ((aura.effects & (1 << i)) && aura.type(i) == AuraType.modIncreaseHealth && me.map !is null
                    && (aura.spell.id == lastStandHealth || (isWotlk && (aura.spell.id == instinctsHealth || aura.spell.id == 55_233))))
                granted += aura.amount[i];
        const healthBefore = cast(int) me.state.values.health;
        if (stats)
            me.state.refreshEquipmentStats(env.worldData);
        else
            me.state.setSpellBonusFields();
        if (granted && me.state.alive)
        {
            const max = cast(int) me.state.values.maxHealth;
            int health = apply ? healthBefore + granted : healthBefore - granted;
            health = health < 1 ? 1 : health > max ? max : health;
            me.state.values.setHealth(cast(uint) health);
        }
    }

    /// Rooted while any root or stun lasts (and stunned while a stun does).
    void refreshRooted()
    {
        const stunned = me.state.auras.has(AuraType.modStun);
        const rooted = stunned || me.state.auras.has(AuraType.modRoot);
        const flags = me.state.values.unitFlags;
        me.state.values.set!UNIT_FIELD_FLAGS(stunned ? flags | UnitFlags.stunned : flags & ~UnitFlags.stunned);
        if (rooted)
            me.gmActions.sendMovementOrder(MoveOrder.root);
        else if (me.state.deathState != DeathState.corpse)
            me.gmActions.sendMovementOrder(MoveOrder.unroot);
    }

    // -----------------------------------------------------------------------
    // The client's spell modifiers
    // -----------------------------------------------------------------------

    /**
     * The total of the player's modifiers of `type` (`ADD_FLAT_MODIFIER` or `ADD_PCT_MODIFIER`) for `op` whose
     * spell mask has `bit`: what the client adds to the spells of its family with that bit (CMaNGOS's
     * `Player::AddSpellMod`). The client shows tooltips, costs, cast times and ranges with them, and refuses a cast
     * at a talent's longer range without them.
     */
    private int spellModTotal(AuraType type, int op, uint bit)
    {
        int total;
        foreach (aura; me.state.auras.list)
            foreach (i; 0 .. 3)
                if ((aura.effects & (1 << i)) && aura.type(i) == type && aura.misc(i) == op
                        && (aura.spell.itemType[i] & (1u << bit)))
                    total += aura.amount[i];
        return total;
    }

    private void sendSpellMod(AuraType type, uint bit, int op, int value)
    {
        me.deliver(spellModifier(type == AuraType.addFlatModifier, cast(ubyte) bit,
            cast(ubyte) op, value));
    }

    /// A modifier came or went (effect `i` of `aura`): the client's totals for each bit of its mask, anew.
    private void spellModChanged(Aura aura, size_t i)
    {
        const type = aura.type(i), op = aura.misc(i), mask = aura.spell.itemType[i];
        foreach (uint bit; 0 .. 32)
            if (mask & (1u << bit))
                sendSpellMod(type, bit, op, spellModTotal(type, op, bit));
    }

    /// What the player sees changes: it sees through invisibility, or (3.3.5a) its phases changed.
    private void sightChanged(AuraType type)
    {
        if (type == AuraType.phase)
            phasesChanged();
        else if (me.map !is null)
            me.map.refreshVisibility(me);
    }

    /**
     * The spells of the zone and the area the player is in (`area_spell`; 3.3.5a's phases among them): an aura of such
     * a spell that no rule here allows any more ends, and one an automatic rule here gives starts. On a new area, on
     * arrival, and when the quests change (`Explorer.updateAreaSpells`). `conditionMet`: whether the player meets a
     * condition (`conditions`).
     */
    package(dmangos.world) void updateAreaSpells(scope bool delegate(uint) conditionMet)
    {
        // 2.4.3: out of where one may fly (through the Dark Portal, by a portal, into a battleground), flying ends: a
        // flying mount, Flight Form (CMaNGOS-tbc `UpdateAreaDependentAuras` drops what the place now refuses)
        static if (isTbc)
            if (me.state !is null && !me.spells.flyingAllowedHere()
                && !env.settings.classicChanges.flyingMountsRun)
            {
                Aura[] grounded;
                foreach (aura; me.state.auras.list)
                    if (aura.spell.casting.attributesEx4 & me.spells.onlyFlyingAreas)
                        grounded ~= aura;
                foreach (aura; grounded)
                    removeAura(aura);
            }
        if (me.state !is null && env.settings.classicChanges.flyingMountsRun) // (flying or not, by where it is now)
            me.moveOrders.refreshMovementAuras();
        static if (isWotlk)
            if (me.state !is null)
                refreshIcecrownBuff();
        const rules = env.worldData.areaSpells;
        if (!env.worldData.areaBoundSpells.length || me.state is null)
            return;
        const zone = me.state.zone, area = me.state.area;
        const places = zone == area ? [zone] : [zone, area];
        Aura[] ending;
        foreach (aura; me.state.auras.list)
            if (!areaAllows(aura.spell.id, conditionMet))
                ending ~= aura;
        foreach (aura; ending)
            removeAura(aura);
        foreach (place; places)
            foreach (ref r; rules.get(place, null))
                if (r.automatic && holds(r, conditionMet) && me.state.auras.find(r.spell) is null)
                    me.spells.castTriggeredAt(r.spell, 0);
    }

    /// 3.3.5a: Icecrown Citadel's buff (`classic_changes.icecrown_buff_*`) inside it, by the player's side; none out of it.
    private void refreshIcecrownBuff()
    {
        import std.algorithm.searching : canFind;
        import dmangos.world.core.classicchanges : hellscreamsWarsong, icecrownCitadel, strengthOfWrynn;
        import dmangos.world.data.clientdata : Team;

        const horde = env.clientData.teamForRace(me.state.race) == Team.horde;
        const wanted = me.state.mapId == icecrownCitadel
            ? env.settings.classicChanges.icecrownBuff(env.unixTime, horde) : 0;
        Aura[] ending;
        foreach (aura; me.state.auras.list)
            if (aura.spell.id != wanted && (hellscreamsWarsong[].canFind(aura.spell.id)
                    || strengthOfWrynn[].canFind(aura.spell.id)))
                ending ~= aura;
        foreach (aura; ending)
            removeAura(aura);
        if (wanted && me.state.auras.find(wanted) is null)
            me.spells.castTriggeredAt(wanted, 0);
    }

    /// 3.3.5a's warnings to a flyer in a no-fly area; when one runs out, `parachute` sets the flyer down.
    private enum uint restrictedFlightDalaran = 58_600, restrictedFlightWintergrasp = 58_730, parachute = 58_601;

    /// Whether the zone and area the player is in allow `spell`: one with no `area_spell` rows anywhere, or one a rule
    /// here holds for (TrinityCore's `SpellInfo::CheckLocation`, CMaNGOS's `GetSpellAllowedInLocationError`).
    package(dmangos.world) bool areaAllows(uint spell, scope bool delegate(uint) conditionMet)
    {
        if (spell !in env.worldData.areaBoundSpells)
            return true;
        const zone = me.state.zone, area = me.state.area;
        foreach (place; zone == area ? [zone] : [zone, area])
            foreach (ref r; env.worldData.areaSpells.get(place, null))
                if (r.spell == spell && holds(r, conditionMet))
                    return true;
        return false;
    }

    /// Whether the rule `r` holds for the player: its quests' progress, race, gender, other aura and condition.
    private bool holds(const ref AreaSpell r,
        scope bool delegate(uint) conditionMet)
    {
        import dmangos.world.character.quests : questPhaseState;

        if (r.gender != 2 && r.gender != me.state.gender)
            return false;
        if (r.raceMask && !(r.raceMask & (1u << (me.state.race - 1))))
            return false;
        if (r.questStart && !(r.questStartStates & questPhaseState(r.questStart in me.state.questStatus)))
            return false;
        if (r.questEnd && !(r.questEndStates & questPhaseState(r.questEnd in me.state.questStatus)))
            return false;
        const other = r.auraSpell < 0 ? -r.auraSpell : r.auraSpell;
        if (other && (me.state.auras.find(other) is null) == (r.auraSpell > 0))
            return false;
        // 3.3.5a: Dalaran's and Wintergrasp's "Restricted Flight Area" only for one flying there (TrinityCore 3.3.5
        // `SpellArea::IsFitToRequirements`: the cores' estimate)
        static if (isWotlk)
            if (r.spell == restrictedFlightDalaran || r.spell == restrictedFlightWintergrasp)
            {
                bool flying;
                foreach (aura; me.state.auras.list)
                    flying |= (aura.spell.casting.attributesEx4 & me.spells.onlyFlyingAreas) != 0;
                if (!flying)
                    return false;
            }
        return !r.condition || conditionMet(r.condition);
    }

    /**
     * 3.3.5a: the player's phases, from its phase auras (each one's misc value its phase bits; none: the normal
     * world's, 1). When they change, the client is told (it shows only its phases' world states) and what the
     * player sees is worked out again.
     */
    package(dmangos.world) void phasesChanged()
    {
        uint phases;
        foreach (aura; me.state.auras.list)
            foreach (i; 0 .. 3)
                if (aura.type(i) == AuraType.phase)
                    phases |= aura.misc(i);
        if (phases == 0)
            phases = 1;
        if (phases == me.state.phaseMask)
            return;
        me.state.phaseMask = phases;
        if (me.map is null)
            return; // at login: `sendPhases` once in the world
        sendPhases();
        me.map.refreshVisibility(me);
    }

    /// 3.3.5a: tells the client the player's phases (`SMSG_PHASE_SHIFT_CHANGE`), if not the normal world's.
    package(dmangos.world) void sendPhases(bool evenIfNormal = true)
    {
        static if (isWotlk)
            if (evenIfNormal || me.state.phaseMask != 1)
                me.deliver(phaseShiftChange(me.state.phaseMask));
    }

    /// Every modifier total the player has, for a client logging in or arriving after a far teleport.
    package(dmangos.world) void sendAllSpellMods()
    {
        foreach (type; [AuraType.addFlatModifier, AuraType.addPctModifier])
        {
            uint[int] masks; // op: the bits any modifier of it has
            foreach (aura; me.state.auras.list)
                foreach (i; 0 .. 3)
                    if ((aura.effects & (1 << i)) && aura.type(i) == type)
                        masks[aura.misc(i)] |= aura.spell.itemType[i];
            foreach (op, mask; masks)
                foreach (uint bit; 0 .. 32)
                    if (mask & (1u << bit))
                        if (const total = spellModTotal(type, op, bit))
                            sendSpellMod(type, bit, op, total);
        }
    }

    /**
     * A crowd control aura came or went: the player's unit flags as its auras have them now
     * (`AuraSet.crowdControlFlags`); `stopsCasting`: as one begins (`apply`), the cast and channel under way stop
     * (a stun, a fear, a disorientation).
     */
    private void crowdControlChanged(bool apply, Flag!"stopsCasting" stopsCasting)
    {
        import dmangos.world.spells.auras : crowdControlUnitFlags;

        // All of them again from the auras, as a creature's (a fear held off by `PREVENTS_FLEEING` too).
        const flags = me.state.values.unitFlags;
        me.state.values.set!UNIT_FIELD_FLAGS((flags & ~crowdControlUnitFlags) | me.state.auras.crowdControlFlags);
        if (apply && stopsCasting)
        {
            me.spells.interruptCast(SpellCastResult.interrupted);
            if (me.spells.channel.spell !is null)
                me.spells.channel.end(Yes.cancelled);
        }
    }

    /// What standing up, moving, damage, casting or attacking ends (`except`: the aura that causes it, kept).
    package(dmangos.world) void interrupt(uint flags, const Aura except = null)
    {
        if (me.state is null)
            return;
        foreach (aura; me.state.auras.interruptedBy(flags))
            if (aura !is except)
                removeAura(aura);
    }

    /**
     * What casting `spell` ends (CMaNGOS's `RemoveAurasOnCast`): the auras with `flag`, but its own aura from
     * this player, Stealth for a spell allowed while stealthed (Pick Pocket, Distract), and invisibility for one
     * allowed while invisible.
     */
    package void interruptOnCast(uint flag, const(SpellInfo)* spell)
    {
        enum uint dispelStealth = 5, dispelInvisibility = 6;
        enum uint allowWhileStealthed = 0x00000020, allowWhileInvisible = 0x00004000; // attributes ex, ex 2
        if (me.state is null)
            return;
        foreach (aura; me.state.auras.interruptedBy(flag))
        {
            if (aura.spell.id == spell.id && aura.caster == me.state.guid)
                continue;
            if (aura.spell.casting.dispel == dispelStealth && (spell.attributesEx & allowWhileStealthed))
                continue;
            if (aura.spell.casting.dispel == dispelInvisibility && (spell.attributesEx2 & allowWhileInvisible))
                continue;
            removeAura(aura);
        }
    }

    /// Every aura goes on death but the passive ones and those that last through it (CMaNGOS `RemoveAllAurasOnDeath`).
    package(dmangos.world) void removeOnDeath()
    {
        enum uint allowAuraWhileDead = 0x00100000; // SPELL_ATTR_EX3_ALLOW_AURA_WHILE_DEAD: flasks, Deserter, sickness
        foreach (aura; me.state.auras.list.dup)
            if (!aura.passive && !(aura.spell.casting.attributesEx3 & allowAuraWhileDead))
                removeAura(aura);
    }

    /// Saves the auras that last (not passive ones), as they are now.
    package(dmangos.world) void saveAuras()
    {
        import dmangos.world.data.database : AuraRecord;

        AuraRecord[] rows;
        foreach (aura; me.state.auras.list)
            if (!aura.passive && aura.duration != 0 && (!partyAreaAura(aura.spell) || aura.caster == me.state.guid))
                rows ~= AuraRecord(aura.caster, aura.spell.id, aura.stacks, aura.amount, aura.periodTimer,
                    aura.maxDuration, aura.duration, aura.savedEffectMask, aura.charges);
        env.worldDatabase.saveAuras(me.state.lowGuid, rows);
    }

    private bool loadingSavedAuras;

    /// Whether an aura of `spell` is part of its raid's crash checkpoint (its script module's `SpellRule`).
    private bool recoverableEncounterAura(uint spell)
    {
        return scripts.rule(spell).keptThroughCrash;
    }

    private void checkpointEncounterAura(const Aura aura)
    {
        if (!loadingSavedAuras && me.connection.gatewayHome.node && recoverableEncounterAura(aura.spell.id))
            me.pets.checkpointSummons(Yes.immediate);
    }

    package(dmangos.world) const(ubyte)[] encounterAuraRecoveryState()
    {
        ByteWriter state;
        foreach (aura; me.state.auras.list)
            if (recoverableEncounterAura(aura.spell.id))
            {
                if (!state.length)
                {
                    state.put(me.map.id);
                    state.put(me.map.instanceId);
                    state.put(fleet.transportNow());
                }
                aura.saveState(state);
            }
        return state.data;
    }

    package(dmangos.world) void restoreEncounterAuraRecovery(ref ByteReader state)
    {
        import std.algorithm.comparison : max;

        if (state.empty || state.read!uint != me.map.id || state.read!uint != me.map.instanceId)
            return;
        const elapsed = max(0, cast(int)(fleet.transportNow() - state.read!uint));
        loadingSavedAuras = true;
        scope (exit) loadingSavedAuras = false;
        while (!state.empty)
        {
            auto aura = Aura.loadState(state, (uint id) => env.worldData.spells.spell(id));
            if (aura.spell is null || !recoverableEncounterAura(aura.spell.id))
                continue;
            // Sapphiron's freeze waits with his air phase, which a crash pauses, and Kel'Thuzad's Frost Blast and Detonate
            // Mana with his fight: they keep the time they had.
            const lost = scripts.rule(aura.spell.id).pausesWithFight ? 0 : elapsed;
            if (aura.duration >= 0 && aura.duration <= lost)
                continue;
            if (aura.duration > 0)
                aura.duration -= lost;
            foreach (i, period; aura.period)
                if (period > 0)
                {
                    const due = aura.periodTimer[i] - lost;
                    aura.periodTimer[i] = due > 0 ? due : period - (-due % period);
                }
            aura.slot = noSlot;
            add(aura);
        }
    }

    /// Loads the auras saved at the last logout, with the time they had left.
    package(dmangos.world) void load(bool recovered = false)
    {
        import dmangos.world.spells.auras : enableAuraEffect;

        loadingSavedAuras = true;
        scope (exit) loadingSavedAuras = false;
        foreach (ref row; env.worldDatabase.loadAuras(me.state.lowGuid))
        {
            const spell = env.worldData.spells.spell(row.spell);
            if (spell is null || row.remaining == 0 || (partyAreaAura(spell) && row.caster != me.state.guid))
                continue;
            if (recovered && row.caster == me.state.guid && me.spells.recoverableChannelAura(*spell))
                continue; // the gateway's channel checkpoint supplies its current timing
            if (ownChannelGone(*spell, row))
                continue; // the channel it belonged to ended with the session it ran in
            if (recovered && recoverableEncounterAura(row.spell))
                continue; // the gateway checkpoint also records dispels since the last periodic save
            auto aura = makeAura(spell, row.caster, me.state.level, row.maxDuration,
                Aura.savedPositive(*spell, row.effectMask) ? Yes.positive : No.positive, row.amount);
            ubyte groundEffects;
            foreach (i, effect; spell.effect)
                if (effect == SpellEffect.persistentAreaAura && (row.effectMask & (1 << i)))
                    groundEffects |= cast(ubyte)(1 << i);
            if (groundEffects)
            {
                aura.positive = false;
                aura.effects = 0;
                aura.detachedChannel = true;
                foreach (i; 0 .. spell.effect.length)
                    if (groundEffects & (1 << i))
                        enableAuraEffect(aura, i, row.amount[i]);
            }
            aura.duration = row.remaining;
            if (row.charges)
                aura.charges = row.charges;
            aura.stacks = row.stacks ? row.stacks : 1;
            foreach (i; 0 .. 3)
                if (aura.period[i] > 0 && row.periodTimer[i] > 0)
                    aura.periodTimer[i] = row.periodTimer[i];
            add(aura);
            // Its own Presence of Mind still on: the spell held in use again, its cooldown to start as it ends.
            enum uint cooldownOnEvent = 0x02000000; // SPELL_ATTR_COOLDOWN_ON_EVENT
            if (row.caster == me.state.guid && (spell.attributes & cooldownOnEvent))
                me.spells.cooldowns.holdForEvent(spell);
        }
    }

    /**
     * A saved aura of the player's own channel (Evocation, Tranquility) whose channel is not running here: saved as
     * the player left, crashed or moved, it would come back on its own, ticking while the player moves and casts.
     * A channel carried here (a clean handoff) keeps its aura; a channel's ground effect comes back detached, as its
     * own handling below does.
     */
    private bool ownChannelGone(const ref SpellInfo spell, const ref imported!"dmangos.world.data.database".AuraRecord row)
    {
        enum uint channeled = 0x04, selfChanneled = 0x40;
        if (row.caster != me.state.guid || !(spell.attributesEx & (channeled | selfChanneled)))
            return false;
        if (me.spells.channel.spell !is null && me.spells.channel.spell.id == spell.id)
            return false;
        foreach (i, effect; spell.effect)
            if (effect == SpellEffect.persistentAreaAura && (row.effectMask & (1 << i)))
                return false;
        return true;
    }

    /// A positive aura the player clicks off.
    @Handles(Opcode.CMSG_CANCEL_AURA, WorldState.inWorld)
    void handleCancelAura(const ClientCancelAura request)
    {
        if (auto aura = me.state.auras.find(request.spell))
            if (mayCancel(aura))
            {
                import dmangos.scripting.api : AuraCancelling, CastRefusal, EntityRef;
                import dmangos.world.spells.classspells : ofFamily, SpellFamily;

                CastRefusal kept;
                if (me.scriptHooks.spellEvent(aura.spell, AuraCancelling(EntityRef(aura.caster),
                        EntityRef(me.state.guid)), kept))
                    return; // its script keeps it (Sentry Totem: the sight switched instead)

                const cancelledStealth = ofFamily(aura.spell, SpellFamily.rogue, 0x400000) && aura.has(AuraType.modStealth);
                removeAura(aura);
                if (cancelledStealth)
                    foreach (id; [11327u, 11329u]) // Vanish's enhanced stealth, ranks 1 and 2
                        if (auto vanish = me.state.auras.find(id))
                            removeAura(vanish);
            }
    }

    static if (isWotlk)
        /// 3.3.5a: the player's growth auras (`MOD_SCALE`) that it may cancel go: a positive one, not passive, without
        /// "can't cancel" (the cores' estimate, TrinityCore 3.3.5 `HandleCancelGrowthAuraOpcode`).
        @Handles(Opcode.CMSG_CANCEL_GROWTH_AURA, WorldState.inWorld)
        void handleCancelGrowthAura()
        {
            Aura[] growths;
            foreach (aura; me.state.auras.list)
                if (aura.has(AuraType.modScale) && mayCancel(aura))
                    growths ~= aura;
            foreach (aura; growths)
                removeAura(aura);
        }

    /// A creature's damage over time on the player, `amount` a tick: armor takes off physical, but for a bleed's;
    /// 2.x's resilience its share.
    private uint creatureTickTaken(const Aura aura, uint amount)
    {
        uint damage = amount;
        if (aura.spell.casting.school == 0 && !aura.spell.isBleed)
            damage = cast(uint) armorReducedDamage(aura.casterLevel, me.state.fighter.armor, damage);
        return resilienceReduced(damage, me.state.fighter, aura.spell.casting.dmgClass);
    }

    /// The auras' time passes: their ticks, then those that ended; drink's mana.
    void update(Duration elapsed)
    {
        const ms = cast(int) elapsed.total!"msecs";
        if (ms <= 0)
            return;
        if ((heartbeatIn -= ms) <= 0)
        {
            heartbeatIn = heartbeatMs;
            auraHeartbeat();
        }
        if (me.state.auras.list.length == 0)
            return;
        AuraTick[] ticks;
        Aura[] expired, heartbeats;

        bool savedTick; // a tick its rule has saved with the raid's checkpoint (`SpellRule.savedEachTick`)
        me.state.auras.update(ms, ticks, expired, heartbeats);
        foreach (tick; ticks)
        {
            import dmangos.scripting.api : AuraTickEnded, EntityRef;

            selfTick(tick.aura, tick.effect);
            savedTick |= tick.aura.duration > 0 && scripts.rule(tick.aura.spell.id).savedEachTick;
            if (me.state is null)
                return;
            me.scriptHooks.spellEvent(tick.aura.spell, AuraTickEnded(EntityRef(tick.aura.caster), EntityRef(me.state.guid),
                cast(ubyte) tick.effect));
        }
        // A raid checkpoint can save this health before the next tick. Keep the remaining ticks with it.
        if (savedTick && me.state.alive)
            me.pets.checkpointSummons(Yes.immediate);
        // Crowd control breaking early (`SPELL_ATTR_HEARTBEAT_RESIST`).
        foreach (aura; heartbeats)
        {
            import std.algorithm.searching : canFind;

            if (!expired.canFind(aura) && uniform01(me.map.random) * 100 < aura.heartbeatChance)
                expired ~= aura;
        }
        // Drink (`MOD_POWER_REGEN` of mana) adds its mana every 5 seconds' worth.
        // 3.3.5a: and gear's mana every 5 seconds (`itemModManaRegeneration`), as such an aura's
        auto drink = float(manaRegenAuras(me.state.auras) + me.state.stats.manaPer5);
        // 2.4.3's `MOD_MANA_REGEN_FROM_STAT` (219: Dreamstate, Unrelenting Storm): a percent of a stat, as mana in 5 s
        // (CMaNGOS-tbc `UpdateManaRegen`)
        static if (isTbc)
            foreach (aura; me.state.auras.list)
                foreach (k; 0 .. 3)
                    if ((aura.effects & (1 << k)) && aura.type(k) == AuraType.modManaRegenFromStat && aura.misc(k) >= 0
                            && aura.misc(k) < 5)
                        drink += me.state.values.get!UNIT_FIELD_STAT0(aura.misc(k)) * aura.amount[k] / 100.0f;
        if (drink > 0 && me.state.deathState == DeathState.alive && !me.state.powerRegenBlocked(Power.mana))
        {
            manaFromDrink += drink * ms / 5000.0f;
            if (manaFromDrink >= 1)
            {
                me.state.modifyPower(Power.mana, cast(int) manaFromDrink);
                manaFromDrink -= cast(int) manaFromDrink;
            }
        }
        foreach (aura; expired)
        {
            if (aura.maxDuration > 0 && aura.duration <= 0 && aura.has(AuraType.feignDeath) && me.effects.feigningDeath
                && me.state.deathState == DeathState.alive)
                return me.death.playerDied(No.byCreature);
            removeAura(aura, true);
        }
        if (ticks.length || drink > 0)
            me.flushPlayerChanges();
    }

    private enum int heartbeatMs = 5000; // CMaNGOS's `GetHeartbeatDuration`
    private int heartbeatIn = heartbeatMs; // until the player's next heartbeat

    /// The player's heartbeat: the scripts of its auras' spells hear of each effect (food's chewing).
    private void auraHeartbeat()
    {
        import dmangos.scripting.api : AuraHeartbeat, EntityRef;

        foreach (aura; me.state.auras.list.dup)
            foreach (i; 0 .. 3)
                if (aura.effects & (1 << i))
                    me.scriptHooks.spellEvent(aura.spell, AuraHeartbeat(EntityRef(aura.caster), EntityRef(me.state.guid), cast(ubyte) i));
    }

    /// A tick of a `SPELL_AURA_PERIODIC_TRIGGER_SPELL` on this player: its spell cast (`selfTick`).
    private void triggerTick(Aura aura, size_t i)
    {
        import dmangos.world.spells.difficulty : forDifficulty;

        if (totemTick(me, aura) || me.classRules.periodicTrigger(aura, i) || me.classRules.rapidRecuperationTick(aura, i))
            return;
        // Another's (Kel'Thuzad's Detonate Mana), or one that names no spell (the Magic Eater's food): its script's.
        if ((aura.caster != me.state.guid || !aura.spell.triggerSpell[i]) && me.scriptHooks.scriptedAuraTick(aura, i))
            return;
        if (const spell = forDifficulty(env, me.map, env.worldData.spells.spell(aura.spell.triggerSpell[i])))
        {
            // A channel's ticks (Arcane Missiles' missiles) go at what it is channelled at.
            const channelled = aura.caster == me.state.guid ? me.spells.channel.targetOf(aura.spell) : 0;
            if (channelled && channelled != me.state.guid)
                castAtChannelled(spell, channelled);
            else
                me.spells.castSpell(spell, SpellTargets(TargetFlags.self, me.state.guid), Yes.triggered, 0);
        }
    }

    /// 3.3.5a: a tick of an aura on this player whose spell carries its value (Mind Flay's): its caster casts it.
    private void triggerWithValueTick(Aura aura, size_t i, uint amount)
    {
        import dmangos.world.spells.caster : Caster;

        if (tickedByPlayer(aura, i, amount))
            return;
        if (auto by = cast(Creature) me.map.findObject(aura.caster)) // a creature's
            if (by.alive && by.ai !is null)
            {
                auto caster = Caster.of(by, me.map, context);
                triggerWithValue(caster, me.unit, aura, i, amount);
            }
    }

    /**
     * A tick of a player's aura on this one, its caster's doing, as on a creature: another player's drain or mana
     * drain (a duel, world PvP); a player's damage over time and 3.3.5a's ticks with a value, this one's own too
     * (Hellfire's, Hand of Salvation's), by
     * `auraapplication.periodicTick` (its script's amount, a partial resist, its caster's procs: audit 2026-12-01,
     * R02 to R04). False if it is not one: the tick goes on as a creature's.
     */
    private bool tickedByPlayer(Aura aura, size_t i, uint amount)
    {
        import dmangos.world.spells.caster : Caster;

        const type = tickKind(aura, i);
        const own = aura.caster == me.state.guid;
        if (own && type != AuraType.periodicDamage && type != AuraType.periodicTriggerSpellWithValue)
            return false;
        auto by = own ? me : players.onlinePlayer(aura.caster);
        if (by is null || by.map !is me.map || by.state is null)
            return false;
        if (type == AuraType.periodicLeech)
            by.effects.leechTick(me.unit, aura, i, amount);
        else if (type == AuraType.periodicManaLeech)
            by.effects.manaLeechTick(me.unit, aura, i, amount);
        else if (type == AuraType.periodicDamage)
        {
            auto caster = Caster.of(by);
            imported!"dmangos.world.spells.auraapplication".periodicTick(caster, me.unit, aura, i);
        }
        else if (type == AuraType.periodicTriggerSpellWithValue) // 3.3.5a: Mind Flay's, Hand of Salvation's
        {
            auto caster = Caster.of(by);
            triggerWithValue(caster, me.unit, aura, i, amount);
        }
        else
            return false;
        return true;
    }

    /**
     * A periodic dummy's tick: its spell's script's (`AuraTicked`: Brewfest's ram's pace, whoever cast it); 3.3.5a's
     * listed ones; 2.4.3's Aspect of the Viper's: "regenerating mana equal to up to $s1% of his Intellect plus $s2% of
     * his level every 5 sec. The lower the hunter's current mana, the more mana will be regenerated" (its tooltip): the
     * full amount at no mana, none at full, in between by the mana missing (our reading), by the tick's share of 5 s.
     */
    private void dummyTick(Aura aura, size_t i)
    {
        import dmangos.world.core.defines : Stat;
        import dmangos.world.spells.auras : ticksAsDummy;

        if (ticksAsDummy(aura.spell)) // 3.3.5a's: its caster's doing (`ClassRules.periodicDummyTick`)
        {
            auto by = aura.caster == me.state.guid ? me : players.onlinePlayer(aura.caster);
            if (by !is null && by.map is me.map && by.state !is null)
                by.classRules.periodicDummyTick(aura, i, me.unit);
            return;
        }

        if (!(isTbc && !isWotlk) || aura.spell.id != 34_074)
            return cast(void) me.scriptHooks.scriptedAuraTick(aura, i);

        enum uint beastLord = 38_390; // "by an additional $s1% of your Intellect"
        ref v = me.state.values;
        const maxMana = v.maxPower(Power.mana);
        if (maxMana == 0 || aura.period[i] <= 0)
            return;
        const missing = 1 - float(v.power(Power.mana)) / maxMana;
        const full = v.get!UNIT_FIELD_STAT0(Stat.intellect) * (aura.amount[0] + bonusOf(me, beastLord)) / 100.0f
            + v.level * aura.spell.simpleValue(1) / 100.0f; // (its second effect a dummy: no aura amount)
        const mana = cast(int)(full * missing * aura.period[i] / 5000);
        if (mana <= 0)
            return;
        me.state.modifyPower(Power.mana, mana);
        periodicLog(me.state.guid, aura, i, mana, Power.mana);
    }

    /// One periodic tick of an aura on this player.
    /**
     * 3.3.5a's Revitalize: "Your Rejuvenation and Wild Growth spells have a $s1% chance to restore $48540s1 Energy,
     * $/10;48541s1 Rage, $48542s1% Mana or $/10;48543s1 Runic Power per tick" (its tooltip): a tick of `aura` here, its
     * druid having the talent, gives this player its power's (TrinityCore's script: the holder casts it on itself).
     */
    private void revitalized(Aura aura)
    {
        import std.random : uniform01;
        import dmangos.world.core.defines : Power;
        import dmangos.world.spells.classspells : CustomValues;

        enum uint druid = 7, energy = 48_540, rage = 48_541, mana = 48_542, runicPower = 48_543;
        enum ulong rejuvenation = 0x10, wildGrowth = 0x400_0000_0000_0000;
        static immutable uint[] ranks = [48_539, 48_544, 48_545];
        if (!isWotlk || aura.spell.casting.spellFamilyName != druid
                || !(aura.spell.casting.spellFamilyFlags & (rejuvenation | wildGrowth)))
            return;
        auto caster = cast(Character) me.map.find(aura.caster);
        if (caster is null || caster.state is null)
            return;
        foreach (rank; ranks)
            if (auto talent = caster.state.auras.find(rank))
            {
                if (uniform01(me.map.random) * 100 >= talent.amount[0])
                    return;
                const power = me.state.values.powerType;
                if (power == Power.mana)
                    if (const spell = env.worldData.spells.spell(mana))
                        me.classRules.castCustom(mana, me.state.guid, CustomValues.first(
                            cast(int)(me.state.values.maxPower(Power.mana) * spell.simpleValue(0) / 100)));
                if (power != Power.mana)
                    me.classRules.castCustom(power == Power.energy ? energy : power == Power.rage ? rage : runicPower,
                        me.state.guid);
                return;
            }
    }

    /// `healed`, a heal over time's tick of `aura`'s effect `i`, as a Forever realm's Wild Growth declines.
    private uint foreverDecline(Aura aura, size_t i, uint healed)
    {
        import dmangos.world.spells.foreverdruid : declineFactor, wildGrowthFactor, wotlkWildGrowthRanks;
        import dmangos.world.spells.setbonuses : wildGrowthShare;
        import std.algorithm.comparison : max, min;
        import std.algorithm.searching : canFind;

        const wotlkGrowth = isWotlk && wotlkWildGrowthRanks.canFind(aura.spell.id); // (3.3.5a's declines too)
        if ((!env.settings.forever && !wotlkGrowth) || aura.period[i] <= 0 || aura.maxDuration <= 0)
            return healed;
        const ticks = aura.maxDuration / aura.period[i];
        const tick = min(ticks, (aura.maxDuration - max(0, aura.duration)) / aura.period[i]);
        return cast(uint)(healed * (wotlkGrowth
            ? wildGrowthShare(cast(Character) me.map.find(aura.caster), declineFactor(tick, ticks))
            : wildGrowthFactor(env.clientData, aura.spell.id, tick, ticks)));
    }

    void selfTick(Aura aura, size_t i)
    {
        if (me.state.deathState != DeathState.alive)
            return;
        ref v = me.state.values;
        const amount = aura.amount[i] > 0 ? aura.amount[i] * cast(int) aura.stacks : 0; // (one stack's amount)
        uint healed, healingAbsorbed;
        switch (tickKind(aura, i))
        {
        case AuraType.periodicHeal:
            healed = foreverDecline(aura, i, me.state.auras.tickHealingTaken(amount, aura.spell.casting.school));
            revitalized(aura); // (3.3.5a's)
            rejuvenationJumps(aura, me.unit);
            if (auto healer = isWotlk ? cast(Character) me.map.find(aura.caster) : null) // Test of Faith
                if (healer.state !is null)
                    healed = cast(uint) glyphTick(healer, aura.spell, me.unit, cast(int) healed);
            healingAbsorbed = me.unit.absorbHealing(aura.spell.casting.school, healed);
            break;
        case AuraType.modRegen:
            healed = amount;
            break;
        case AuraType.obsModHealth:
            healed = cast(uint)(ulong(v.maxHealth) * finePercent(me, aura, i, amount) / 10_000);
            me.scriptHooks.scriptedAuraTick(aura, i); // (a holiday's food: Well Fed)
            break;
        case AuraType.obsModMana:
            me.state.modifyPower(Power.mana, cast(int)(v.maxPower(Power.mana) * amount / 100));
            return periodicLog(me.state.guid, aura, i, amount, Power.mana);
        case AuraType.periodicEnergize:
            if (knownPower(aura.misc(i)))
                me.state.modifyPower(cast(Power) aura.misc(i), amount);
            return periodicLog(me.state.guid, aura, i, amount, cast(uint) aura.misc(i));
        case AuraType.periodicTriggerSpellWithValue: // 3.3.5a: Mind Flay's
            return triggerWithValueTick(aura, i, amount);
        case AuraType.periodicDummy:
            return dummyTick(aura, i);
        case AuraType.periodicTriggerSpell:
            return triggerTick(aura, i);
        case AuraType.periodicLeech, AuraType.periodicManaLeech:
            if (tickedByPlayer(aura, i, amount)) // another player's drain: its caster's doing, as on a creature
                return;
            if (aura.type(i) == AuraType.periodicManaLeech)
            {
                if (aura.caster != me.state.guid && isPlayerGuid(aura.caster))
                    return remoteManaLeechTick(context, me.unit, aura, i);
                // A creature's, here: the tick any caster's is (design audit A5).
                if (auto drainer = cast(Creature) me.map.findObject(aura.caster))
                    if (drainer.alive && drainer.ai !is null)
                    {
                        import dmangos.world.spells.caster : Caster;

                        auto by = Caster.of(drainer, me.map, context);
                        return manaLeechTick(by, me.unit, aura, i, amount);
                    }
                return creatureManaLeechTick(aura, i, amount);
            }
            goto case AuraType.periodicDamage; // a creature's: damage over time
        case AuraType.periodicDamage:
        {
            if (tickedByPlayer(aura, i, amount)) // a player's, this one's own too (Hellfire's)
                return;
            // A creature's damage over time (armor takes off physical, not a bleed's), as its script has it (Infest).
            const scripted = aura.caster == me.state.guid ? 0 : me.scriptHooks.scriptedTickAmount(aura, i, amount);
            if (scripted <= 0)
                return;
            uint damage = creatureTickTaken(aura, scripted);
            auto attacker = me.map.unit(aura.caster);
            if (aura.type(i) == AuraType.periodicLeech && !attacker && isPlayerGuid(aura.caster))
                return remoteLeechTick(context, me.unit, aura, i, damage);
            if (aura.type(i) == AuraType.periodicLeech)
            {
                // A creature's drain, the creature here: the tick any caster's is (combat, threat, its procs, the heal
                // back by the heal rules), on the damage less armor (design audit A5).
                if (auto drainer = cast(Creature) me.map.findObject(aura.caster))
                    if (drainer.alive && drainer.ai !is null)
                    {
                        import dmangos.world.spells.caster : Caster;

                        auto by = Caster.of(drainer, me.map, context);
                        return leechTick(by, me.unit, aura, i, damage);
                    }
            }
            const absorbed = absorbIncoming(aura.spell.casting.school, damage);
            import dmangos.world.combat.unit : Blow, dealDamage;
            if (aura.type(i) != AuraType.periodicLeech)
            {
                periodicLog(me.state.guid, aura, i, damage, 0, absorbed);
                if (!attacker && isPlayerGuid(aura.caster))
                    return me.remoteSpells.dealRemotePeriodicDamage(me.unit, aura, damage, i);
                return dealDamage(attacker, me.unit, damage, Blow.periodic());
            }
            // Its creature gone: the periodic damage log (as CMaNGOS's leech sends), and the damage.
            import dmangos.protocol.spell : nonMeleeDamageLog;

            const school = aura.spell.casting.school;
            tellAround(me.state.guid, nonMeleeDamageLog(me.state.guid, aura.caster, aura.spell.id, damage, school, absorbed, 0, Yes.periodic, 0, No.crit));
            const dealt = damage < v.health ? damage : v.health;
            dealDamage(attacker, me.unit, damage, Blow.periodic(school));
            if (auto drainer = cast(Creature) me.map.findObject(aura.caster))
                if (drainer.alive)
                {
                    const health = drainer.values.health, top = drainer.values.maxHealth;
                    const back = cast(uint)(dealt * (aura.spell.casting.multipleValue[i] > 0 ? aura.spell.casting.multipleValue[i] : 1));
                    drainer.values.setHealth(health + back > top ? top : health + back);
                    me.map.flushObjectChanges(drainer);
                }
            return;
        }
        default:
            return;
        }
        if (aura.type(i) == AuraType.periodicHeal) // what the healer's class rules do at its ticks
            if (auto healer = me.map.unit(aura.caster))
                if (healer.kind == UnitKind.player)
                    healer.session.procs.healTicked(me.unit, aura.spell, healed);
        const health = v.health, maxHealth = v.maxHealth;
        if (health >= maxHealth && !healingAbsorbed)
            return;
        v.setHealth(health + healed > maxHealth ? maxHealth : health + healed);
        if (aura.type(i) != AuraType.modRegen) // food shows no log
            periodicLog(me.state.guid, aura, i, healed, 0, healingAbsorbed);
        if (aura.type(i) == AuraType.periodicHeal)
            healedOverTime(aura, health + healed > maxHealth ? maxHealth - health : healed);
    }

    /**
     * A heal over time's tick healed this player `effective`: it angers as a heal does (less by the healer's
     * talents); another's is 2.4.3's Spiritual Attunement's to share.
     */
    private void healedOverTime(Aura aura, int effective)
    {
        import dmangos.world.spells.damage : periodicHealThreat;

        if (aura.caster != me.state.guid)
            me.classRules.healedByOther(effective);
        if (auto healer = me.map.unit(aura.caster))
            periodicHealThreat(healer, me.unit, aura.spell, effective);
    }

    /**
     * A creature's drain of this player's power (Mark of Kazzak, `SPELL_AURA_PERIODIC_MANA_LEECH`): as much as the
     * tick takes, if the player has it, and to the creature by the effect's multiplier if it has that power.
     */
    private void creatureManaLeechTick(Aura aura, size_t i, uint amount)
    {
        const kind = aura.misc(i);
        if (kind < 0 || kind > Power.happiness)
            return;
        const power = cast(Power) kind;
        ref v = me.state.values;
        if (v.maxPower(power) == 0)
            return;
        const now = v.power(power);
        const drained = now < amount ? now : amount;
        me.state.modifyPower(power, -cast(int) drained);
        auto drainer = cast(Creature) me.map.findObject(aura.caster);
        const factor = drainer !is null && drainer.alive && drainer.values.maxPower(power) > 0
            ? me.effects.multiplier(aura.spell, i) : 0.0f;
        periodicLog(me.state.guid, aura, i, drained, power, 0, factor);
        const gain = cast(uint)(drained * factor);
        if (gain == 0)
            return;
        const top = drainer.values.maxPower(power), has = drainer.values.power(power);
        drainer.values.setPower(power, has + gain > top ? top : has + gain);
        me.map.flushObjectChanges(drainer);
    }

    /// A periodic aura's log (`dmangos.world.spells.auraapplication.periodicLog`).
    void periodicLog(ulong target, const Aura aura, size_t i, uint amount, uint powerOrSchool, uint absorbed = 0,
        float gainMultiplier = 0)
    {
        import dmangos.world.spells.caster : Caster;
        static import dmangos.world.spells.auraapplication;

        auto caster = Caster.of(me);
        dmangos.world.spells.auraapplication.periodicLog(caster, target, aura, i, amount, powerOrSchool, absorbed, gainMultiplier);
    }

    /// A log about `target` (this player or another unit) for everyone who sees it, and for this player.
    package(dmangos.world) void tellAround(ulong target, const Packet packet)
    {
        tellAround(target, packet.opcode, packet.body_);
    }

    /// ditto
    package(dmangos.world) void tellAround(ulong target, Opcode opcode, const(ubyte)[] body_)
    {
        if (target == me.state.guid)
            return me.map.sendToWatchers(me, opcode, body_, Yes.includeSelf);
        me.map.sendToObservers(target, opcode, body_);
        if (!me.map.seesObject(me.state.guid, target))
            me.deliver(opcode, body_);
    }

    /// See `UnitRef.auraTick` (`dmangos.world.spells.auraapplication.periodicTick`).
    public void auraTick(Creature target, Aura aura, size_t i)
    {
        import dmangos.world.spells.caster : Caster;
        import dmangos.world.spells.auraapplication : periodicTick;

        if (me.state is null)
            return;
        auto caster = Caster.of(me);
        periodicTick(caster, target, aura, i);
    }

    /// The spells of the items carried cast on pickup (`ITEM_SPELLTRIGGER` 5), as last put on (`refreshPickupSpells`).
    private uint[] pickupSpells;

    /**
     * The on-pickup spells of the items carried (trigger 5 in 2.4.3's item data: the Tainted Core's Paralyze, the
     * B-Ball's, the Water Bucket's): each new one is cast on this player; each whose items are all gone comes off.
     * Banked items count too, as they did not leave the player.
     */
    package(dmangos.world) void refreshPickupSpells()
    {
        import std.algorithm.searching : canFind;

        enum uint onPickup = 5;
        uint[] now;
        foreach (item; me.state.inventory.all())
            if (me.state.inventory.byGuid(item.fullGuid) is item) // (not one sold, in a buyback slot)
                foreach (ref use; item.proto.details.spells)
                    if (use.id && use.trigger == onPickup && !now.canFind(use.id))
                        now ~= use.id;
        if (now.length == 0 && pickupSpells.length == 0)
            return;
        foreach (id; pickupSpells)
            if (!now.canFind(id))
                if (auto aura = me.state.auras.find(id))
                    removeAura(aura);
        foreach (id; now)
            if (!pickupSpells.canFind(id))
                me.spells.castForcedOnSelf(id);
        pickupSpells = now;
    }
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

/**
 * A buff raises a stat while it lasts and shows on the buff bar; food sits the player down and heals
 * every 5 seconds until it stands; damage over time ticks on a creature; a speed buff speeds up;
 * a buff can be cancelled.
 */
unittest
{
    import core.time : MonoTime, msecs, seconds;
    import std.algorithm.searching : canFind, count;
    import dmangos.dbc : buildDbc;
    import dmangos.bytes : ByteWriter;
    import dmangos.world.spells.auras : AuraType, maxPositiveAuras;
    import dmangos.world.data.clientdata : factionTemplateFormat, spellCastTimesFormat, spellDurationFormat,
        spellRangeFormat;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.core.defines : Stat;
    import dmangos.world.objects.movement : MoveType, Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.opcodes;
    import dmangos.world.session.packets : ClientStandStateChange;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    context.editClientData.spellCastTimes = typeof(context.editClientData.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
        [[1u, 0, 0, 0]]), "SpellCastTimes.dbc");
    context.editClientData.spellRanges = typeof(context.editClientData.spellRanges).parse(buildDbc(spellRangeFormat,
        [spellRangeRow(1, 0, 30)]), "SpellRange.dbc");
    context.editClientData.spellDurations = typeof(context.editClientData.spellDurations).parse(buildDbc(spellDurationFormat,
        [[1u, 10_000, 0, 10_000], [2u, 9000, 0, 9000], [3u, -1, 0, -1]]), "SpellDuration.dbc");
    enum uint wits = 91001, meal = 91002, gash = 91003, haste = 91004;
    with (context.worldData.spells)
    {
        byId[wits] = testSpell(wits, 6, 1, 2);                    // +2 intellect, 10 s
        byId.edit(wits).casting.applyAuraName[0] = AuraType.modStat;
        byId.edit(wits).miscValue[0] = Stat.intellect;
        byId.edit(wits).casting.durationIndex = 1;
        byId[meal] = testSpell(meal, 6, 1, 16);                   // 16 health every 5 s, sitting
        byId.edit(meal).casting.applyAuraName[0] = AuraType.modRegen;
        byId.edit(meal).casting.durationIndex = 3;
        byId.edit(meal).casting.auraInterruptFlags = 0x00040000;
        byId.edit(meal).attributes = 0x08000000;                       // castable while sitting
        byId[gash] = testSpell(gash, 6, 6, 5);                    // 5 damage every 3 s for 9 s
        byId.edit(gash).casting.applyAuraName[0] = AuraType.periodicDamage;
        byId.edit(gash).casting.amplitude[0] = 3000;
        byId.edit(gash).casting.durationIndex = 2;
        byId.edit(gash).casting.school = 1;
        byId.edit(gash).casting.dmgClass = DamageClass.none; // no hit roll: the test must not depend on a 1% miss
        byId[haste] = testSpell(haste, 6, 1, 50);                 // 50% faster
        byId.edit(haste).casting.applyAuraName[0] = AuraType.modIncreaseSpeed;
        byId.edit(haste).casting.durationIndex = 1;
    }
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    anduin.read();
    auto me = cast(PlayerState) anduin.session.state;
    me.spells ~= [wits, meal, gash, haste];

    ubyte[] castAt(uint spell, ulong target)
    {
        ByteWriter w;
        w.put(spell);
        SpellTargets(target ? TargetFlags.unit : TargetFlags.self, target).write(w);
        return w.data.dup;
    }

    void tick(int ms)
    {
        now += ms.msecs;
        anduin.session.update(ms.msecs);
        context.map(0).update(ms.msecs);
    }

    // The buff: two more intellect, in the first positive slot, for ten seconds.
    const intellect = me.values.get!UNIT_FIELD_STAT0(Stat.intellect);
    anduin.write(Opcode.CMSG_CAST_SPELL, castAt(wits, 0));
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_UPDATE_AURA_DURATION));
    assert(me.values.get!UNIT_FIELD_STAT0(Stat.intellect) == intellect + 2 && me.values.auraSpell(0) == wits);
    tick(10_100);
    assert(me.values.get!UNIT_FIELD_STAT0(Stat.intellect) == intellect && me.values.auraSpell(0) == 0,
        "it ended");
    anduin.read();

    // Food: sitting, 16 health every 5 seconds; standing up ends it.
    me.values.setHealth(10u);
    now += 2.seconds;
    anduin.write(Opcode.CMSG_CAST_SPELL, castAt(meal, 0));
    assert(me.values.getByte!UNIT_FIELD_BYTES_1(0) == 1, "sat down");
    tick(5000);
    assert(me.values.health >= 26, "16 from the food (and the regeneration of sitting)");
    anduin.write(Opcode.CMSG_STANDSTATECHANGE, ClientStandStateChange(0));
    assert(me.auras.list.length == 0);
    anduin.read();

    // Damage over time on the innkeeper (an enemy): three ticks of 5.
    enum uint players = 1, monsters = 8;
    const humans = me.values.factionTemplate;
    context.editClientData.factionTemplates = typeof(context.editClientData.factionTemplates).parse(buildDbc(factionTemplateFormat,
        [[humans, 1, 0, players | 2, 2, monsters, 0, 0, 0, 0, 0, 0, 0, 0], [14u, 14, 0, monsters, monsters, players, 0,
        0, 0, 0, 0, 0, 0, 0]]), "FactionTemplate.dbc");
    auto keeper = cast(Creature) context.map(0).findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    keeper.factionTemplate = context.clientData.factionTemplates.lookup(14);
    keeper.values.setMaxHealth(500u);
    keeper.values.setHealth(500u);
    keeper.values.setLevel(1u);
    (cast(PlayerState) me).values.setLevel(60u); // so that the spell is not resisted
    (cast(PlayerState) me).data.level = 60;
    now += 2.seconds;
    anduin.write(Opcode.CMSG_CAST_SPELL, castAt(gash, keeper.guid));
    assert(keeper.auras.list.length == 1 && keeper.values.auraSpell(maxPositiveAuras) == gash);
    foreach (_; 0 .. 10)
        tick(1000);
    assert(keeper.values.health == 485, "three ticks");
    assert(keeper.auras.list.length == 0 && keeper.values.auraSpell(maxPositiveAuras) == 0, "and it ended");
    assert(opcodesOf(anduin.read()).count(Opcode.SMSG_PERIODICAURALOG) == 3);

    // With +30 holy damage done: 30 times 9 s over 15 s, over 3 ticks: 6 more a tick.
    {
        enum uint devotion = 91005;
        context.worldData.spells.byId[devotion] = testSpell(devotion, 6, 1, 30);
        context.worldData.spells.edit(devotion).casting.applyAuraName[0] = AuraType.modDamageDone;
        context.worldData.spells.edit(devotion).miscValue[0] = 1 << 1; // holy
        import dmangos.world.spells.auras : makeAura;

        auto bonus = makeAura((devotion in context.worldData.spells.byId), me.guid, 60, -1, Yes.positive, [30, 0, 0]);
        bonus.passive = true;
        anduin.session.character.auras.add(bonus);
        now += 2.seconds;
        anduin.write(Opcode.CMSG_CAST_SPELL, castAt(gash, keeper.guid));
        foreach (_; 0 .. 10)
            tick(1000);
        assert(keeper.values.health == 485 - 3 * 11, "three ticks of 5 and 6");
        anduin.session.character.auras.removeAura((cast(PlayerState) me).auras.find(devotion));
        anduin.read();
    }

    // Faster; then the buff is clicked off.
    now += 2.seconds;
    anduin.write(Opcode.CMSG_CAST_SPELL, castAt(haste, 0));
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_FORCE_RUN_SPEED_CHANGE));
    assert(me.speeds[MoveType.run] == 7.0f * 1.5f);
    ByteWriter cancel;
    cancel.put(haste);
    anduin.write(Opcode.CMSG_CANCEL_AURA, cancel.data);
    assert(me.speeds[MoveType.run] == 7.0f && me.auras.list.length == 0);
}

/// Auras last across a logout: saved with the time they had left, and back at the next login.
unittest
{
    import dmangos.dbc : buildDbc;
    import dmangos.world.spells.auras : AuraType;
    import dmangos.world.data.clientdata : spellDurationFormat;
    import dmangos.world.data.database : AuraRecord;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    enum uint wits = 91001;
    context.worldData.spells.byId[wits] = testSpell(wits, 6, 1, 2);
    context.worldData.spells.edit(wits).casting.applyAuraName[0] = AuraType.modStat;
    context.worldData.spells.edit(wits).miscValue[0] = 3;
    context.worldData.spells.edit(wits).casting.procCharges = 3;
    db.auraRows[7] = [AuraRecord(7, wits, 1, [2, 0, 0], [0, 0, 0], 60_000, 42_000, 1)];
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    anduin.read();
    auto me = cast(PlayerState) anduin.session.state;
    assert(me.auras.list.length == 1 && me.auras.list[0].duration == 42_000 && me.values.auraSpell(0) == wits);
    assert(me.auras.list[0].charges == 3, "old saves without charge counts use the spell default");
    me.auras.list[0].charges = 1;
    anduin.write(Opcode.CMSG_LOGOUT_REQUEST, null);
    import core.time : seconds;

    anduin.session.update(25.seconds);
    assert(db.auraRows[7].length == 1 && db.auraRows[7][0].remaining > 0, "saved again at logout");
    assert(db.auraRows[7][0].charges == 1);
    auto relog = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    assert((cast(PlayerState) relog.session.state).auras.list[0].charges == 1);
    auto destination = newCreationContext(db);
    destination.worldData.spells.byId[wits] = *context.worldData.spells.spell(wits);
    auto relay = new TestPlayerRelay(context, destination);
    context.cluster.regionOwnerAround = (uint, Position, float) => destination.nodeId;
    relog.session.update(5.seconds);
    assert((cast(PlayerState) relay.remote.state).auras.list[0].charges == 1);
}

/// Shields: a school absorb takes damage until used up, then goes; a mana shield pays mana for what it takes.
unittest
{
    import dmangos.world.spells.auras : AuraType, makeAura;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto jaina = loggedIn(context, db, 3, "Jaina", Position(-8949.95f, -132.49f, 83.53f, 0));
    jaina.read();
    auto session = jaina.session.character;
    enum uint shield = 91101, manaShield = 91102;
    with (context.worldData.spells)
    {
        byId[shield] = testSpell(shield, 6, 1, 50);
        byId.edit(shield).casting.applyAuraName[0] = AuraType.schoolAbsorb;
        byId.edit(shield).miscValue[0] = 127; // every school
        byId[manaShield] = testSpell(manaShield, 6, 1, 100);
        byId.edit(manaShield).casting.applyAuraName[0] = AuraType.manaShield;
        byId.edit(manaShield).miscValue[0] = 1; // physical
        byId.edit(manaShield).casting.multipleValue[0] = 2;
    }
    auto me = cast(PlayerState) jaina.session.state;
    session.auras.add(makeAura(shield in context.worldData.spells.byId, me.guid, 1, -1, Yes.positive, [50, 0, 0]));
    uint damage = 30;
    assert(session.auras.absorbIncoming(4, damage) == 30 && damage == 0, "fire, all of it");
    damage = 30;
    assert(session.auras.absorbIncoming(0, damage) == 20 && damage == 10, "the last 20");
    assert(!me.auras.has(AuraType.schoolAbsorb), "used up: gone");

    // A mana shield: 2 mana a point; with 30 mana it takes 15.
    session.auras.add(makeAura(manaShield in context.worldData.spells.byId, me.guid, 1, -1, Yes.positive, [100, 0, 0]));
    me.values.setPower(0, 30u);
    damage = 40;
    assert(session.auras.absorbIncoming(0, damage) == 15 && damage == 25 && me.values.power(0) == 0);
    damage = 10;
    assert(session.auras.absorbIncoming(4, damage) == 0, "fire is not its school");
}

/// A party area aura: its caster's group members near get it, those who move away lose it, and all do when it ends.
unittest
{
    import core.time : msecs;
    import dmangos.dbc : buildDbc;
    import dmangos.world.spells.auras : AuraType;
    import dmangos.world.data.clientdata : spellRadiusFormat;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.session.packets : ClientGroupName;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.spells.casting : ImplicitTarget;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    import dmangos.bytes : bits = floatBits;
    context.editClientData.spellRadii = typeof(context.editClientData.spellRadii).parse(buildDbc(spellRadiusFormat,
        [[1u, bits(30), 0, 0]]), "SpellRadius.dbc");
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto jaina = loggedIn(context, db, 8, "Jaina", Position(-8945, -132.49f, 83.53f));
    anduin.write(Opcode.CMSG_GROUP_INVITE, ClientGroupName("jaina"));
    jaina.write(Opcode.CMSG_GROUP_ACCEPT, null);
    assert(context.groups.of(8) !is null);
    enum uint devotion = 97300;
    context.worldData.spells.byId[devotion] = testSpell(devotion, 35, ImplicitTarget.caster, 25);
    context.worldData.spells.edit(devotion).casting.applyAuraName[0] = AuraType.modResistance;
    context.worldData.spells.edit(devotion).casting.radiusIndex[0] = 1;
    auto session = anduin.session.character;
    auto her = cast(PlayerState) jaina.session.state;
    auto him = cast(PlayerState) anduin.session.state;
    session.spells.castTriggeredAt(devotion, 0);
    assert(him.auras.find(devotion) !is null, "on the paladin");
    session.auras.updateArea(1000.msecs);
    assert(her.auras.find(devotion) !is null, "and on the member near");

    her.movement.position = Position(-8800, -132.49f, 83.53f, 0); // far off
    session.auras.updateArea(1000.msecs);
    assert(her.auras.find(devotion) is null, "gone as she left");
    her.movement.position = Position(-8945, -132.49f, 83.53f, 0);
    session.auras.updateArea(1000.msecs);
    assert(her.auras.find(devotion) !is null, "back");

    session.auras.removeAura(him.auras.find(devotion));
    session.auras.updateArea(1000.msecs);
    assert(her.auras.find(devotion) is null, "gone with the paladin's");
}

/// A dispel updates the gateway checkpoint even when the ordinary character save still has the debuff.
unittest
{
    import dmangos.cluster.protocol : SimulationOwner;
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : AuraType, SpellEffect;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    enum uint blue = 23153;
    context.worldData.spells.byId[blue] = testSpell(blue, SpellEffect.applyAura, 6, 0);
    context.worldData.spells.edit(blue).casting.applyAuraName[0] = AuraType.modDecreaseSpeed;
    auto client = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto session = client.session.character;
    client.session.gatewayHome = SimulationOwner(4, 1);
    auto aura = makeAura(context.worldData.spells.spell(blue), 123, 60, 600_000, No.positive, [10, 0, 0]);
    assert(session.auras.add(aura) && db.loadPlayerSummons(7).length, "the newly applied debuff was checkpointed");
    session.auras.saveAuras();
    assert(db.loadAuras(7).length == 1);
    session.auras.removeAura(aura);
    assert(!db.loadPlayerSummons(7).length, "the last encounter aura was removed from the checkpoint");
    session.auras.load(true);
    assert(session.state.auras.find(blue) is null, "the old periodic save did not resurrect the dispelled aura");
}

/// 3.3.5a phasing: a player's phases are its phase auras' bits together, and the normal world's (1) with none.
unittest
{
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : AuraType, SpellEffect;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    enum uint second = 91201, third = 91202;
    foreach (id, phases; [second: 2, third: 4])
    {
        context.worldData.spells.byId[id] = testSpell(id, SpellEffect.applyAura, 1, 0);
        context.worldData.spells.edit(id).casting.applyAuraName[0] = AuraType.phase;
        context.worldData.spells.edit(id).miscValue[0] = phases;
    }
    auto client = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto session = client.session.character;
    assert(session.state.phaseMask == 1, "the normal world's");
    auto inSecond = makeAura(context.worldData.spells.spell(second), session.state.guid, 60, -1, Yes.positive, [0, 0, 0]);
    auto inThird = makeAura(context.worldData.spells.spell(third), session.state.guid, 60, -1, Yes.positive, [0, 0, 0]);
    assert(session.auras.add(inSecond) && session.state.phaseMask == 2, "the aura's phase only");
    assert(session.auras.add(inThird) && session.state.phaseMask == (2 | 4), "both auras' phases");
    session.auras.removeAura(inSecond);
    assert(session.state.phaseMask == 4);
    session.auras.removeAura(inThird);
    assert(session.state.phaseMask == 1, "back in the normal world");
}

/// A root with `SPELL_ATTR_HEARTBEAT_RESIST` on a creature keeps its chance to break, and breaks at a heartbeat.
unittest
{
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.spells.casting : spellAttrHeartbeatResist, SpellTargets, TargetFlags;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : AuraType, SpellEffect;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    enum uint roots = 91_701;
    context.editClientData.spellDurations = typeof(context.editClientData.spellDurations).parse(imported!"dmangos.dbc".buildDbc(
        imported!"dmangos.world.data.clientdata".spellDurationFormat, [[6u, 8000, 0, 8000]]), "SpellDuration.dbc");
    context.worldData.spells.byId[roots] = testSpell(roots, SpellEffect.applyAura, 6, 0); // at the target
    with (context.worldData.spells.edit(roots))
    {
        casting.durationIndex = 6;
        casting.applyAuraName[0] = AuraType.modRoot;
        attributes = spellAttrHeartbeatResist;
        casting.attributesEx3 = 0x00040000; // SPELL_ATTR_EX3_ALWAYS_HIT: the hit roll left out of the test
        casting.school = 3;
    }
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    auto me = anduin.session.character;
    const innkeeper = makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn);
    auto keeper = cast(Creature) context.map(0).findObject(innkeeper);
    me.spells.castSpell(context.worldData.spells.spell(roots), SpellTargets(TargetFlags.unit, innkeeper), Yes.triggered, 0);
    auto aura = keeper.auras.find(roots);
    assert(aura !is null && aura.heartbeatChance > 0, "the chance to miss it, kept");
    aura.duration = 8000;
    aura.setHeartbeatResist(100, 8000); // certain, to see it break
    keeper.updateAuras(3000);
    assert(keeper.auras.find(roots) !is null);
    keeper.updateAuras(1500);
    assert(keeper.auras.find(roots) is null, "broken at the heartbeat");
}

// A saved aura of the player's own channel comes back only with its channel: after a crash and a fresh login the
// channel is gone, and so is its aura. Its other auras come back.
unittest
{
    import dmangos.world.data.database : AuraRecord;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.spells : SpellEffect, SpellInfo;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    enum uint evocation = 91_511, blessing = 91_512;
    SpellInfo channel;
    channel.id = evocation;
    channel.attributesEx = 0x04; // channeled
    channel.effect[0] = SpellEffect.applyAura;
    context.worldData.spells.byId[evocation] = channel;
    SpellInfo buff;
    buff.id = blessing;
    buff.effect[0] = SpellEffect.applyAura;
    context.worldData.spells.byId[blessing] = buff;
    enum ulong anduin = 7;
    AuraRecord channelled, kept;
    channelled.caster = kept.caster = anduin;
    channelled.spell = evocation;
    kept.spell = blessing;
    channelled.maxDuration = channelled.remaining = 8_000;
    kept.maxDuration = kept.remaining = 60_000;
    channelled.effectMask = kept.effectMask = 1;
    db.auraRows[7] = [channelled, kept];
    auto client = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    auto me = client.session.character;
    assert(me.state.auras.find(evocation) is null, "no channel, no channel aura");
    assert(me.state.auras.find(blessing) !is null);
}

