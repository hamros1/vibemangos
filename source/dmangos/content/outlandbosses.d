/**
 * Outland's world bosses: Doom Lord Kazzak (Hellfire Peninsula), Doomwalker (Shadowmoon Valley) and Terokk (Terokkar
 * Forest, called at his shrine by "Summon Terokk").
 *
 * Facts from CMaNGOS-tbc's `boss_doomlord_kazzak.cpp`, `boss_doomwalker.cpp` and `boss_terokk.cpp` (their lines,
 * timers, places and spells), the world DB (Kazzak's and Doomwalker's spell lists 1872801 and 1771101, which cast their
 * spells as they are; the Skyguard Aces' paths; texts) and 2.4.3's Spell.dbc (each spell cast below is there; each line
 * in `script_text` or `broadcast_text`).
 * - Kazzak: his words as he comes, at the pull, at a kill, at his death; at his Enrage his frenzy and words; a player
 *   he kills heals him (Capture Soul); Twisted Reflection heals the attacker when a marked player takes damage;
 *   Mark of Kazzak drains a twentieth of its mana user's most each second and, drained dry, bursts.
 * - Doomwalker: his words at the pull, a kill, Earthquake and his death, his frenzy at his Enrage; Mark of Death on a
 *   player he kills, which kills that player again near him (Aura of Death) while he lives; Overrun charges five
 *   players in turn, trampling those in his way; Earthquake knocks down those in it, one time in two; as he comes the
 *   demons of the Legion's camp about him go.
 * - Terokk: his coming (Red Lightning, his words, his shadow), in nine seconds he fights the nearest player; Shadow
 *   Bolt Volley, Cleave, Chosen One (his words) with Will of the Arakkoa God; at half three Skyguard Aces come and
 *   circle the shrine (their leader's words); at a quarter his words and Divine Shield each 22 seconds, an Ace's flare
 *   at a place by the shrine and its Ancient Flames there 15 seconds on, which take the shield away and enrage him
 *   (his emote); his death, the Aces' words and their return.
 * Done here, as this engine has them not: Capture Soul's heal at a kill (48473's proc), Mark of Kazzak's share of the
 * most mana, Doomwalker's Mark of Death pulse (37127 is not in 2.4.3: each ten seconds those within 100 yards with
 * the mark, an estimate), Overrun's charge (its spawn 32632 is not in 2.4.3: each run ends five yards past its
 * player), Earthquake's knockdowns (no trigger spell in 2.4.3), Ancient Flames' end of the shield (40720 is not in
 * 2.4.3: each tick on him, and Terokk within ten yards of their mark while they burn), the Skyguard Target placed by
 * the script (the flare's own summon, at random within ten yards of the shrine's stalker).
 * Not done: the Aces' mounts and formation (all three take their leader's path); the demons about Doomwalker go
 * rather than die.
 */
module dmangos.content.outlandbosses;

import dmangos.scripting;
import std.math : atan2, cos, sin;

enum Tag terokkFlames = tag!"outlandbosses.terokk_flames";

private enum uint npcTerokk = 21_838, npcSkyguardAce = 23_377, npcSkyguardTarget = 23_277, npcInvisibleStalker = 15_214;

/// Doom Lord Kazzak: his spells are his spell list's; his words, Capture Soul's heal and his frenzy are his script's.
@creature("boss_doomlord_kazzak")
struct DoomLordKazzak
{
    void on(ref CreatureContext me, const ref Spawned e)
    {
        // "I remember well the sting of defeat ...", "Invaders, you dangle upon the precipice of oblivion! ..."
        me.sayText(me.random(2) ? 20_076 : 15_895);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(me.random(2) ? 20_077 : 20_078); // "The Legion will conquer all!", "All mortals will perish!"
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (!e.victim.isPlayer)
            return;
        me.castSelf(32_966, triggered: true); // Capture Soul
        static immutable uint[3] lines = [20_081, 20_082, 20_083]; // "Kirel narak!", "Contemptible wretch!", ...
        me.sayText(lines[me.random(3)]);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        // "The Legion... will never... fall.", "Impudent whelps, you only delay the inevitable. ..."
        me.sayText(me.random(2) ? 20_084 : 16_432);
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell != 32_964) // Enrage
            return;
        me.sayText(1191); // "%s goes into a frenzy!"
        me.sayText(me.random(2) ? 20_079 : 20_080); // "All life must be eradicated!", "I'll rip the flesh ..."
    }
}

/// Twisted Reflection (21063): damage to the marked player triggers a heal from the aura's caster to the attacker.
@spell("spell_twisted_reflection") @spellIds(21_063)
struct TwistedReflection
{
    void on(ref SpellContext s, const ref AuraProcced e)
    {
        if (e.damage && e.byAlive && s.health(e.caster)
            && s.castSpell(e.caster, 21_064, e.by) == ActionResult.ok)
            s.consume();
    }
}

/// Mark of Kazzak (32960): each tick a twentieth of its target's most mana; drained dry, the target bursts (32961),
/// and the mark goes.
@spell("spell_mark_of_doomlord_kazzak")
struct MarkOfDoomLordKazzak
{
    void on(ref SpellContext s, const ref AuraTickEnded e)
    {
        const most = s.maxPower(e.target, Power.mana);
        if (most <= 0)
            return;
        const left = s.power(e.target, Power.mana) - most / 20;
        s.setPower(e.target, Power.mana, left > 0 ? left : 0);
        if (left > 0)
            return;
        s.castSpell(e.target, 32_961, EntityRef.init);
        s.removeAura(e.target, s.spellId);
    }
}

/// Doomwalker: his spells are his spell list's; his words, Mark of Death and Overrun's charges are his script's.
@creature("boss_doomwalker")
struct Doomwalker
{
    enum uint overrun = 32_636, overrunDamage = 32_637, markOfDeathAura = 37_125, markOfDeath = 37_128;
    enum uint overrunPoint = 1;
    // own timers: Overrun's trampling each quarter second while he charges.
    enum Step : ubyte { trample }
    Schedule!Step steps;
    ubyte overrunsLeft;
    bool charging;

    private void reset(ref CreatureContext me)
    {
        steps.cancel(Step.trample);
        overrunsLeft = 0;
        charging = false;
        me.removeAura(me.self, markOfDeathAura);
        me.combatMovement(on: true);
        me.melee(on: true);
    }

    void on(ref CreatureContext me, const ref Spawned e)
    {
        reset(me);
        // The Legion's camp about him goes as he comes (a dreadlord, ravagers, assassins, summoners, succubi).
        static immutable uint[5] demons = [21_166, 22_857, 22_858, 22_859, 22_860];
        EntityRef[32] found;
        foreach (entry; demons)
            foreach (one; found[0 .. me.creaturesNearby(entry, 200, found[])])
                me.despawn(one);
    }

    void on(ref CreatureContext me, const ref Reset e) { reset(me); }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.castSelf(markOfDeathAura, triggered: true);
        me.sayText(20_941); // "Do not proceed. You will be eliminated."
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (!e.victim.isPlayer)
            return;
        me.castAs(e.victim, markOfDeath, e.victim, triggered: true);
        static immutable uint[3] lines = [20_946, 20_947, 20_948]; // "Threat level zero.", "Directive accomplished."...
        me.sayText(lines[me.random(3)]);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        me.sayText(20_949); // "System failure in five, f-o-u-r..."
        me.removeAura(me.self, markOfDeathAura);
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        switch (e.spell)
        {
        case overrun:
            overrunsLeft = 5;
            nextOverrun(me);
            break;
        case 33_653: me.sayText(1191); break; // Enrage: "%s goes into a frenzy!"
        case 32_686: me.sayText(me.random(2) ? 20_942 : 20_943); break; // "Tectonic disruption commencing.", ...
        default: break;
        }
    }

    /// The next of Overrun's runs: at a player within 30 yards, to five yards past; none left (or no player), back
    /// to the fight.
    private void nextOverrun(ref CreatureContext me)
    {
        EntityRef[40] fighting, near;
        uint n;
        foreach (who; fighting[0 .. me.threatList(fighting[])])
            if (who.isPlayer && me.distanceTo(who) <= 30)
                near[n++] = who;
        const target = overrunsLeft && n ? near[me.random(n)] : EntityRef.init;
        Location from, to;
        if (!target || !me.locationOf(me.self, from) || !me.locationOf(target, to))
            return endOverrun(me);
        --overrunsLeft;
        const angle = atan2(to.y - from.y, to.x - from.x);
        me.faceAngle(angle);
        me.sayText(me.random(2) ? 20_944 : 20_945); // "Trajectory locked.", "Engage maximum speed."
        charging = true;
        me.combatMovement(on: false);
        me.melee(on: false);
        me.moveNow(Location(to.x + 5 * cos(angle), to.y + 5 * sin(angle), to.z, angle), overrunPoint, run: true);
        steps.after(Step.trample, 250.msecs);
    }

    private void endOverrun(ref CreatureContext me)
    {
        charging = false;
        overrunsLeft = 0;
        steps.cancel(Step.trample);
        me.removeAura(me.self, overrun);
        me.combatMovement(on: true);
        me.melee(on: true);
        if (!me.inCombat)
            return;
        me.resetThreat();
        if (const nearest = me.selectTarget(Pick.nearest))
            me.attack(nearest);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point == overrunPoint && charging)
            nextOverrun(me);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (!charging || !me.inCombat)
            return;
        me.castSelf(overrunDamage);
        steps.after(Step.trample, 250.msecs);
    }
}

/// Earthquake (32686): one time in two its tick knocks down the player in it (Knockdown, 13360).
@spell("spell_earthquake_doomwalker")
struct DoomwalkerEarthquake
{
    void on(ref SpellContext s, const ref AuraTicked e)
    {
        if (e.effect == 1 && e.target.isPlayer && s.random(2))
            s.castSpell(e.target, 13_360, e.target);
    }
}

/// Mark of Death (37125, Doomwalker's): each tick the players within 100 yards marked by him (37128) die again
/// (Aura of Death, 37131).
@spell("spell_mark_of_death") @spellIds(37_125)
struct DoomwalkerMarkOfDeath
{
    void on(ref SpellContext s, const ref AuraTicked e)
    {
        EntityRef[40] near;
        foreach (player; near[0 .. s.playersNear(e.target, 100, near[])])
            if (s.hasAura(player, Doomwalker.markOfDeath))
                s.castSpell(player, 37_131, player);
    }
}

/// "Summon Terokk" (event 15014): Terokk at his shrine, if he is not there already; he goes ten minutes out of a fight.
@scriptedEvent("event_summon_terokk")
struct SummonTerokk
{
    void on(ref EventContext c, const ref EventStarted e)
    {
        enum Location shrine = Location(-3788.856f, 3507.526f, 286.8846f, 3.159046f);
        c.consume();
        if (!c.creatureNear(npcTerokk, shrine, 300))
            c.summon(npcTerokk, shrine, 600_000);
    }
}

/// Terokk: comes at his shrine, fights; at half the Skyguard Aces, at a quarter his shield and their flames.
@creature("boss_terokk")
struct Terokk
{
    enum uint divineShield = 40_733, enrage = 28_747, chosenOne = 40_726;
    static immutable Ability[] abilities = [
        { label: "volley", spell: 40_721, aim: Aim.self, first: span(4000), every: span(4000, 15_000) },
        { label: "cleave", spell: 15_284, aim: Aim.victim, first: span(6000, 9000), every: span(7000, 15_000) },
        { label: "chosenOne", spell: chosenOne, aim: Aim.randomPlayer, first: span(30_000), every: span(30_000) },
        { label: "divineShield", spell: divineShield, aim: Aim.self, first: span(0), every: span(22_000),
          when: check("shielding") },
    ];
    Abilities!abilities casts;
    // own timers: his coming's beats (lightning, words, the fight at nine seconds); the Ace's flames 15 seconds after
    // its flare, and a look each second while they burn (15 seconds) whether he stands in them.
    enum Step : ubyte { words, fight, flames, burning }
    Schedule!Step steps;
    bool shieldPhase;
    ubyte burnsLeft;
    EntityRef[3] aces;
    EntityRef target; // the flare's Skyguard Target

    bool shielding(ref CreatureContext me) { return shieldPhase; }

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.unitFlags(UnitFlag.immuneToPlayer);
        me.reactState(Reaction.passive);
        me.castSelf(24_240, triggered: true); // Spawn - Red Lightning
        steps.after(Step.words, 2.seconds);
    }

    void on(ref CreatureContext me, const ref Reset e) { clear(me); }

    void on(ref CreatureContext me, const ref Evaded e) { clear(me); }

    private void clear(ref CreatureContext me)
    {
        shieldPhase = false;
        burnsLeft = 0;
        steps.cancel(Step.flames);
        steps.cancel(Step.burning);
        foreach (ref ace; aces)
        {
            if (ace)
                me.despawn(ace);
            ace = EntityRef.init;
        }
        if (target)
            me.despawn(target);
        target = EntityRef.init;
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.words:
            me.castSelf(41_408, triggered: true); // Shadowform
            me.say(-1_001_278); // "Who calls me to this world? The stars are not yet aligned... ..."
            steps.after(Step.fight, 7.seconds);
            break;
        case Step.fight:
            me.unitFlags(UnitFlag.immuneToPlayer, set: false);
            me.reactState(Reaction.aggressive);
            if (const p = me.playerNearby(60))
                me.attack(p);
            break;
        case Step.flames:
            if (!aces[1] || !target)
                break;
            me.castAs(aces[1], 40_657, target, triggered: true); // Ancient Flames (at once: it flies its round)
            burnsLeft = 15;
            steps.after(Step.burning, 1.seconds);
            break;
        case Step.burning:
            if (target && me.distanceTo(target) <= 10)
                cleansed(me);
            if (--burnsLeft)
                steps.after(Step.burning, 1.seconds);
            break;
        }
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (e.crossed(50) && !aces[0])
            callAces(me);
        if (e.crossed(25) && !shieldPhase)
        {
            shieldPhase = true;
            me.say(-1_001_280); // "Kwa! You cannot kill me, I am immortal!"
            if (aces[0])
                me.sayOther(aces[0], -1_001_283); // "Quickly! Use the flames and support the ground troops. ..."
        }
    }

    /// Three Skyguard Aces from the north-east: passive, deathless, they fly to the shrine and circle it.
    private void callAces(ref CreatureContext me)
    {
        enum Location from = Location(-3335.223f, 3431.947f, 426.3864f), above = Location(-3548.36f, 3463.1f, 365.912f);
        foreach (i, ref ace; aces)
        {
            ace = me.summon(npcSkyguardAce, Location(from.x, from.y + i * 3, from.z));
            if (!ace)
                continue;
            me.unitFlagsOf(ace, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            me.moveCreature(ace, Location(above.x, above.y + i * 3, above.z), 1, run: true);
        }
        if (aces[0])
            me.sayOther(aces[0], -1_001_282); // "Enemy sighted! Fall into formation and prepare for bombing maneuvers!"
    }

    void on(ref CreatureContext me, const ref SummonedArrived e)
    {
        if (e.point == 1 && e.summoned.entry == npcSkyguardAce)
            me.walkPathOf(e.summoned, 1, run: true); // their circle above the shrine
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        switch (e.spell)
        {
        case chosenOne:
            me.castSelf(40_722); // Will of the Arakkoa God
            me.say(-1_001_279, e.target); // "Show me what you're made of, $n!"
            break;
        case divineShield:
            me.removeAura(me.self, enrage);
            flare(me);
            break;
        default: break;
        }
    }

    /// An Ace's flare: a Skyguard Target at random within ten yards of the shrine's stalker, its mark, and in 15
    /// seconds the Ace's Ancient Flames at it.
    private void flare(ref CreatureContext me)
    {
        Location at;
        const stalker = me.creatureNearby(npcInvisibleStalker, 70);
        if (!aces[1] || !stalker || !me.locationOf(stalker, at))
            return;
        if (target)
            me.despawn(target);
        const angle = me.random(628) / 100.0f, distance = me.random(11);
        const place = Location(at.x + distance * cos(angle), at.y + distance * sin(angle), at.z);
        target = me.summon(npcSkyguardTarget, place, 40_000);
        if (!target)
            return;
        me.castAs(target, 40_656, target, triggered: true); // Skyguard Flare (its mark)
        steps.after(Step.flames, 15.seconds);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == terokkFlames)
            cleansed(me);
    }

    /// In the Ancient Flames: his shield gone, he is enraged.
    private void cleansed(ref CreatureContext me)
    {
        if (!me.inCombat || !me.hasAura(me.self, divineShield))
            return;
        me.removeAura(me.self, divineShield);
        me.castSelf(enrage);
        me.say(-1_001_281); // "%s becomes enraged as his shield shatters."
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        steps.cancel(Step.flames);
        steps.cancel(Step.burning);
        if (target)
            me.despawn(target);
        if (!aces[0])
            return;
        me.sayOther(aces[0], -1_001_284, e.killer); // "They did it! Enemy down! Return to base!"
        foreach (ace; aces)
            if (ace)
            {
                me.walkPathOf(ace, 2, run: true);
                me.despawn(ace, 30_000);
            }
    }
}

/// Ancient Flames (40657): each tick on Terokk takes his Divine Shield away (the work of 40720, not in 2.4.3), and he
/// is enraged (his script; it also looks each second whether he stands within ten yards of the flames' mark).
@spell("spell_terokk_ancient_flames")
struct TerokkAncientFlames
{
    void on(ref SpellContext s, const ref AuraTicked e)
    {
        if (e.target.entry == npcTerokk)
            s.signal(e.target, terokkFlames);
    }
}
