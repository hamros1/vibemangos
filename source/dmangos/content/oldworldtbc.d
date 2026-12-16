/**
 * 2.4.3's scripts in the old world: Anchorite Truuen's walk to Uther's tomb in the Western Plaguelands ("Tomb of
 * the Lightbringer", 9446); Keeper Clintar's dreamwalker spirit gathering the relics of Aviana in Moonglade ("No
 * Mere Dream", 10965), and the Grasp of the Emerald Dream that wakes it; and Before the Storm, the demons pouring
 * out of the Dark Portal in the Blasted Lands at the expansion's launch (game event 100): Agent Proudwell's
 * battle and the Infernaling Summoner's portal hounds.
 *
 * Facts from CMaNGOS-tbc's `western_plaguelands.cpp`, `moonglade.cpp` and `world_eastern_kingdoms.cpp` (points,
 * lines, places, timers), the world DB (`script_waypoint` 17238 and 22916, `script_texts`, the event's spawns) and
 * 2.4.3's Spell.dbc. Done differently: Before the Storm is Agent Proudwell's, the spawn the event brings (CMaNGOS
 * runs it from the continent's script, told of the event); its demons stay when the event ends (CMaNGOS takes them
 * away with it). The spirit unseen is its template's invisible model (CMaNGOS hides it); its relic stops are its
 * own emote state, ended at the next point. `world_map_eastern_kingdoms`'s other parts (the Shade of the Horseman,
 * Brewfest's Dark Iron attack, the Stranglethorn fever waves, the Gurubashi arena's crier) are not here: they need
 * the game events and named spawn groups no script hears of.
 */
module dmangos.content.oldworldtbc;

import dmangos.scripting;
import std.math : atan2;

/**
 * Anchorite Truuen: "Tomb of the Lightbringer" taken, he walks the player to Uther's tomb, his words on the way;
 * Scourge twice on him; High Priest Thel'danis's welcome; at the tomb he kneels, Uther's ghost comes (the quest's
 * event for the player and the group), speaks twice, and he rises.
 */
@creature("npc_anchorite_truuen")
struct AnchoriteTruuen
{
    enum uint quest = 9446, theldanis = 1854, wraith = 1802, vision = 4472, zombie = 4475, utherGhost = 17_233;
    private static immutable Location[4] zombiesAt = [Location(1123.08f, -1738.70f, 61.65f, 3.63f),
        Location(1117.07f, -1763.47f, 62.72f, 1.83f), Location(1096.79f, -1719.14f, 62.69f, 4.88f),
        Location(1068.92f, -1739.68f, 62.23f, 6.21f)];

    Escort escort = { despawnAfterMs: 1000 };
    EntityRef uther;

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest != quest || escort.active)
            return;
        uther = EntityRef.init;
        me.say(-1_000_910); // "Shall we begin, my friend?"
        escort.start(me, e.player, quest);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        switch (escort.reached(me, e) + 1) // the database's point; 0: not the escort's
        {
        case 5: me.say(-1_000_911); break; // "This area is known to be full of foul Scourge. ..."
        case 6: me.say(-1_000_912); break; // "Very well, let us continue."
        case 11:
            me.say(-1_000_913); // "Beware! We are attacked!"
            me.summon(vision, Location(1045.26f, -1576.50f, 62.42f, 2.82f), 30_000, me.self);
            me.summon(wraith, Location(1021.74f, -1547.49f, 63.44f, 5.24f), 30_000, me.self);
            break;
        case 12: me.say(-1_000_914); break; // "It must be the purity of the Mark of the Lightbringer ..."
        case 22:
            me.say(-1_000_915); // "We are beset upon again! Defend yourself!"
            foreach (at; zombiesAt)
                me.summon(zombie, at, 30_000, me.self);
            break;
        case 23: me.say(-1_000_916); break; // "This land truly needs to be cleansed by the Light! ..."
        case 36:
            if (const priest = me.creatureNearby(theldanis, 60))
                me.sayOther(priest, -1_000_917); // "Be welcome, friends!"
            break;
        case 39:
            me.standState(StandState.kneel);
            uther = me.summon(utherGhost, Location(972.96f, -1824.82f, 82.54f, 0.27f), 45_000);
            me.groupQuestEvent(escort.player, quest);
            break;
        case 40:
            Location from, to;
            if (me.locationOf(uther, from) && me.locationOf(me.self, to))
                me.faceAngleOf(uther, atan2(to.y - from.y, to.x - from.x));
            me.sayOther(uther, -1_000_918); // "Thank you for coming here in remembrance of me. ..."
            break;
        case 41: me.sayOther(uther, -1_000_919); break; // "Please, rise my friend. Keep the Blessing ..."
        case 42: me.standState(StandState.stand); break;
        default: break;
        }
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        escort.fail(me);
    }
}

/// The Grasp of the Emerald Dream's word to a dreamwalker spirit: the player who cast it.
enum Tag clintarGrasped = tag!"oldworldtbc.clintar_grasped";

/**
 * Keeper Clintar's dreamwalker spirit, one of several unseen at the Dreamwarden's: grasped by a player's Grasp of
 * the Emerald Dream it takes Clintar's look and leads the player to the three reliquaries (each a while at work
 * there, then its words); the Aspect of the Raven falls on it on the way; back at Lurosa its last words and the
 * player's credit, and it goes (unseen again at its respawn).
 */
@creature("npc_clintar_dw_spirit")
struct ClintarSpirit
{
    enum uint entry = 22_916, ravenAspect = 22_915, clintarModel = 21_129, emoteUseStanding = 133;
    Escort escort = { despawnAfterMs: 1000 };

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != clintarGrasped || escort.active || !e.from.isPlayer)
            return;
        me.display(clintarModel);
        me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToNpc, set: false);
        escort.start(me, e.from, 0); // as CMaNGOS's: the quest stays when the player is lost
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        switch (escort.reached(me, e) + 1)
        {
        case 1: me.say(-1_000_280, escort.player); break; // "A shadowy, sinister presence has invaded ..."
        case 14, 27, 36: me.emoteState(emoteUseStanding); break;
        case 15:
            me.emoteState(0);
            me.say(-1_000_283, escort.player); // "That's the first relic, but there are still two more. ..."
            break;
        case 28:
            me.emoteState(0);
            me.say(-1_000_284, escort.player); // "I've recovered the second relic. ..."
            break;
        case 32: me.summon(ravenAspect, Location(7465.321f, -3088.515f, 429.006f, 5.550f), 10_000, me.self); break;
        case 37:
            me.emoteState(0);
            // "We have all three of the relics, but my energy is rapidly fading. ..."
            me.say(-1_000_285, escort.player);
            break;
        case 50:
            me.say(-1_000_286, escort.player); // "Lurosa, I am entrusting the Relics of Aviana to $n, ..."
            me.killCredit(escort.player, entry);
            break;
        default: break;
        }
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        // "The Emerald Dream will never be yours!" / "Begone from this place!"
        me.say(me.random(2) ? -1_000_282 : -1_000_281);
    }
}

/// The Grasp of the Emerald Dream (39601): not while its caster has it (refused as a bad target, where CMaNGOS fizzles
/// it); its first effect wakes the spirit it hit.
@spell("spell_grasp_of_the_emerald_dream")
struct GraspOfTheEmeraldDream
{
    void on(ref SpellContext it, const ref CastChecked e)
    {
        if (it.hasAura(e.caster, 39_601))
            it.refuse();
    }

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect == 0)
            it.signal(e.target, clintarGrasped);
    }
}

/**
 * Agent Proudwell, at the Argent Dawn's lines before the Dark Portal while Before the Storm lasts: the battle is his.
 * Demons come out of the portal every one to five seconds while fewer than sixteen of his are about; every 20 to 30
 * seconds with no captain of theirs alive, five to ten seconds on a Dreadknight with two infernals or a Felguard
 * Lieutenant with a fel stalker and an anguisher. Every five to ten seconds with no leader of the defenders here
 * and fewer than four Argent Protectors or Guardians standing, a leader comes up the road with two of his own at his
 * back (Lord Marshal Raynor with Stormwind marshals, Justinius the Harbinger with Azuremyst vindicators, or Melgromm
 * Highmountain with Thunder Bluff huntsmen), his words as he comes and every minute or so; three minutes on he
 * leaves with his parting words.
 */
@creature("npc_agent_proudwell")
struct AgentProudwell
{
    enum : uint
    {
        dreadknight = 19_288, lieutenant = 19_391, felguard = 19_284, voidwalker = 19_287, infernal = 19_285,
        felStalker = 19_286, anguisher = 19_290, argentGuardian = 19_322, argentProtector = 19_320,
    }
    private static immutable uint[5] invaderKinds = [felguard, voidwalker, infernal, felStalker, anguisher];
    private static immutable uint[2] dreadknightPack = [infernal, infernal], lieutenantPack = [felStalker, anguisher];
    private static immutable float[2] guardAngles = [3.839724f, 2.443461f]; // 220 and 140 degrees: at his back
    private enum Location portalAt = Location(-11_900.3f, -3207.62f, -14.7534f, 0.146405f),
        portalAt2 = Location(-11_901.25f, -3202.272f, -14.7534f, 0.146405f),
        captainAt = Location(-11_891.5f, -3207.01f, -14.798f, 0.146405f),
        roadAt = Location(-11_815.1f, -3190.39f, -30.7338f, 3.32447f);

    /// A leader of the defenders: who, who comes with him, and his lines (`script_texts`).
    private static struct Leader { uint entry, guard; int arrives, leaves; immutable(int)[] lines; }
    private static immutable Leader[3] leaders = [
        // "Marshals... brothers and sisters of the sword. ..." / "Argent Dawn! We go to gather more aid! ..."
        Leader(19_385, 19_386, -1_015_080, -1_015_086, [-1_015_081, -1_015_082, -1_015_083, -1_015_084, -1_015_085]),
        // "Soldiers of Azeroth, you now fight against the vile Burning Crusade. ..." / "Fight on, good people ..."
        Leader(18_966, 19_407, -1_015_087, -1_015_091, [-1_015_088, -1_015_089, -1_015_090]),
        // "Hunters, to me! ..." / "My brethren, my comrades-in-arms! I must go to seek the forces of the Horde ..."
        Leader(18_969, 19_406, -1_015_092, -1_015_099,
            [-1_015_093, -1_015_094, -1_015_095, -1_015_096, -1_015_097, -1_015_098]),
    ];

    // own timers: the battle's, CMaNGOS's continent script's, kept by the one spawn the event brings.
    enum Step : ubyte { invader, captainCheck, captain, defenders, leaderComes, leaderSpeaks, leaderLeaves }
    Schedule!Step steps;
    ubyte invaders, captains, leaderKind;
    EntityRef leader;
    EntityRef[2] guards;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        steps.after(Step.invader, 1.seconds);
        steps.after(Step.captainCheck, 30.seconds);
        steps.after(Step.defenders, 30.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.invader:
            if (invaders < 16 && invade(me, invaderKinds[me.random(5)]))
                ++invaders;
            steps.after(Step.invader, (1000 + me.random(4001)).msecs);
            break;
        case Step.captainCheck:
            if (captains == 0)
                steps.after(Step.captain, (5000 + me.random(5001)).msecs);
            steps.after(Step.captainCheck, (20_000 + me.random(10_001)).msecs);
            break;
        case Step.captain:
            const dread = me.random(2) == 0;
            if (me.summon(dread ? dreadknight : lieutenant, captainAt))
                ++captains;
            foreach (kind; dread ? dreadknightPack : lieutenantPack)
                if (invade(me, kind))
                    ++invaders;
            break;
        case Step.defenders:
            if (!leader && (standing(me, argentProtector) < 4 || standing(me, argentGuardian) < 4))
            {
                steps.after(Step.leaderComes, 1.seconds);
                steps.after(Step.leaderSpeaks, (45_000 + me.random(45_001)).msecs);
            }
            steps.after(Step.defenders, (5000 + me.random(5001)).msecs);
            break;
        case Step.leaderComes: leaderComes(me); break;
        case Step.leaderSpeaks:
            if (leader)
            {
                const lines = leaders[leaderKind].lines;
                me.sayOther(leader, lines[me.random(cast(uint) lines.length)]);
            }
            steps.after(Step.leaderSpeaks, (60_000 + me.random(30_001)).msecs);
            break;
        case Step.leaderLeaves:
            if (leader && me.alive(leader))
                me.sayOther(leader, leaders[leaderKind].leaves);
            if (leader)
                me.despawn(leader, 2000);
            foreach (c; guards)
                if (c)
                    me.despawn(c, 2000);
            leader = EntityRef.init;
            guards = guards.init;
            break;
        }
    }

    private bool invade(ref CreatureContext me, uint kind)
    {
        return cast(bool) me.summon(kind, me.random(2) ? portalAt : portalAt2);
    }

    private static size_t standing(ref CreatureContext me, uint entry)
    {
        EntityRef[8] found;
        return me.creaturesNearby(entry, 80, found[]);
    }

    private void leaderComes(ref CreatureContext me)
    {
        foreach (c; guards) // (a fallen leader's men, if still out)
            if (c)
                me.despawn(c, 2000);
        guards = guards.init;
        leaderKind = cast(ubyte) me.random(3);
        const kind = leaders[leaderKind];
        leader = me.summon(kind.entry, roadAt);
        if (!leader)
            return;
        me.sayOther(leader, kind.arrives);
        foreach (i, angle; guardAngles)
        {
            guards[i] = me.summon(kind.guard, roadAt);
            me.followOf(guards[i], leader, 5, angle);
        }
        steps.after(Step.leaderLeaves, 180.seconds);
    }

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        const entry = e.summoned.entry;
        if (e.summoned == leader)
            leader = EntityRef.init; // his men stay out their three minutes
        else if (entry == dreadknight || entry == lieutenant)
        {
            if (captains > 0)
                --captains;
        }
        else if (invaders > 0 && (entry == felguard || entry == voidwalker || entry == infernal
            || entry == felStalker || entry == anguisher))
            --invaders;
    }
}

/**
 * The Infernaling Summoner by the portal: 15 seconds after it comes, and every one to two minutes after, Agent
 * Proudwell casts Summon Infernaling Portal Hound by it; once more when a player uses it.
 */
@gameObject("go_infernaling_summoner_portal_hound")
struct InfernalingSummoner
{
    enum uint proudwell = 19_942, spellSummonPortalHound = 33_708;

    // own timers: CMaNGOS's object AI, its summons' rhythm.
    enum Step : ubyte { summon }
    Schedule!Step steps;

    void on(ref GameObjectContext it, const ref Spawned e)
    {
        steps.after(Step.summon, 15.seconds);
    }

    void on(ref GameObjectContext it, Step step)
    {
        summon(it);
        steps.after(Step.summon, (60_000 + it.random(60_001)).msecs);
    }

    void on(ref GameObjectContext it, const ref ObjectUsed e)
    {
        summon(it);
    }

    private static void summon(ref GameObjectContext it)
    {
        if (const agent = it.creatureNearby(proudwell, 150))
            it.castSpell(agent, spellSummonPortalHound, agent, triggered: true);
    }
}

unittest
{
    import dmangos.content.testhost : Driven, creatureRef;
    alias self = dmangos.content.oldworldtbc;

    // Truuen: the walk, the Scourge, the tomb, Uther's words.
    auto truuen = Driven!self.make("npc_anchorite_truuen");
    truuen.host.pathLength = 42;
    truuen.raise(QuestAccepted(truuen.host.player, AnchoriteTruuen.quest));
    assert(truuen.host.did("say -1000910"));
    truuen.walk(41);
    assert(truuen.host.did("summon 4472") && truuen.host.did("summon 4475") && truuen.host.did("group event 9446"));
    assert(truuen.host.did("stand 8") && truuen.host.did("say of 17233 -1000919"));

    // The spirit: grasped, it leads the player to the relics and gives the credit at Lurosa's.
    auto spirit = Driven!self.make("npc_clintar_dw_spirit");
    spirit.host.pathLength = 50;
    spirit.raise(Signal(spirit.host.player, clintarGrasped));
    spirit.walk(49);
    assert(spirit.host.did("say -1000283") && spirit.host.did("summon 22915") && spirit.host.did("credit 22916"));

    // Before the Storm: the portal spews demons, a captain comes, the defenders' leader with his two.
    auto agent = Driven!self.make("npc_agent_proudwell");
    agent.raise(Spawned());
    agent.tick(45_000);
    size_t demons, guards;
    foreach (l; agent.host.log)
    {
        demons += l == "summon 19284" || l == "summon 19287" || l == "summon 19286" || l == "summon 19290";
        guards += l == "summon 19386";
    }
    assert(demons > 0 && agent.host.did("summon 19288") && agent.host.did("summon 19385") && guards == 2);
    assert(agent.host.did("say of 19385 -1015080") && agent.host.did("follow of 19386"));
    agent.tick(180_000);
    assert(agent.host.did("despawn other 19385"));
}
