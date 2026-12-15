/**
 * Isle of Quel'Danas: the Converted Sentry ("Erratic Behavior", 11524, and "Further Conversions", 11525): the
 * sentry a player converts reports, gives the credit and patrols a while; and the Shattered Sun Offensive's quest
 * givers of the Sun's Reach reclamation (`npc_suns_reach_reclamation`), who hand each counted turn-in on to the
 * realm-wide reclamation (`dmangos.world.events.sunsreach`: its phases, works, game events and world states).
 *
 * Facts from CMaNGOS-tbc's `isle_of_queldanas.cpp` (its timers and lines) and `suns_reach_reclamation.cpp` (which
 * quests count), the world DB and 2.4.3's Spell.dbc (Converted Sentry Credit, 45009, is there). Its patrol is its own:
 * points picked within 15 yards of where it came. "A Magnanimous Benefactor" counts as a hundred of Anchorite Ayuri's
 * ten-gold donations (its thousand gold, for "her cause", by its words); the quest givers' progress words are the
 * world DB's gossip, which the client fills from the reclamation's world states. The Dawnblades' shooting back is in
 * `tbcspellsa` and `tbcspellsb`.
 */
module dmangos.content.queldanas;

import dmangos.scripting;
import std.math : cos, sin;

/// The Converted Sentry: 2.5 seconds after it comes, one of its two lines and the credit; it patrols about the spot
/// 7.5 seconds more, and goes.
@creature("npc_converted_sentry")
struct ConvertedSentry
{
    // own timers: its report 2.5 seconds after it came.
    enum Step : ubyte { report }
    Schedule!Step steps;
    Location post;
    bool reported;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive); // it heeds nobody coming near
        post = me.location;
        steps.after(Step.report, 2500.msecs);
    }

    void on(ref CreatureContext me, Step step)
    {
        reported = true;
        // "Deployment successful. Trespassers will be neutralized." / "Objective acquired. Initiating security ..."
        me.say(me.random(2) ? -1_000_188 : -1_000_189);
        me.castSelf(45_009); // Converted Sentry Credit
        me.despawn(7500);
        patrol(me);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (reported && e.point == 1)
            patrol(me);
    }

    private void patrol(ref CreatureContext me)
    {
        const angle = me.random(628) / 100.0f, range = me.random(1500) / 100.0f;
        me.moveTo(Location(post.x + range * cos(angle), post.y + range * sin(angle), post.z), 1);
    }
}

/**
 * The Sun's Reach reclamation's quest givers (Exarch Nasuun, Vindicator Xayann, Captain Theris Dawnhearth, Mar'nah,
 * Smith Hauthaa, Battlemage Arynna, Harbinger Inuuro, Magister Ilastar, Vindicator Kaalan, the Anchorites Ayuri and
 * Kairthos, Archmage Ne'thul): a counted quest turned in is handed on, as one turn-in of its counter (a hundred for
 * "A Magnanimous Benefactor").
 */
@creature("npc_suns_reach_reclamation")
struct SunsReachQuestGiver
{
    /// The quests counted: quest, counter (`dmangos.world.events.sunsreach.SunsReachCounter`), turn-ins.
    enum uint[3][] counted = [
        [11_524, 0, 1],   // Erratic Behavior: the staging area
        [11_496, 1, 1],   // The Sanctum Wards
        [11_538, 2, 1],   // The Battle for the Sun's Reach Armory: the Sanctum
        [11_532, 3, 1],   // Distraction at the Dead Scar
        [11_542, 4, 1],   // Intercept the Reinforcements: the Armory
        [11_539, 5, 1],   // Taking the Harbor
        [11_513, 6, 1],   // Intercepting the Mana Cells: the portal
        [11_535, 7, 1],   // Making Ready: the anvil
        [11_520, 8, 1],   // Discovering Your Roots: the alchemy lab
        [11_545, 9, 1],   // A Charitable Donation: the monument
        [11_549, 9, 100], // A Magnanimous Benefactor: a thousand gold, a hundred donations
    ];

    void on(ref CreatureContext me, const ref QuestRewarded e)
    {
        foreach (c; counted)
            if (c[0] == e.quest)
                me.sunsReachHandIn(c[1], c[2]);
    }
}

unittest
{
    import dmangos.content.testhost : Driven;

    auto giver = Driven!(dmangos.content.queldanas).make("npc_suns_reach_reclamation");
    giver.raise(QuestRewarded(EntityRef.init, 11_538));
    giver.raise(QuestRewarded(EntityRef.init, 11_549));
    giver.raise(QuestRewarded(EntityRef.init, 11_548)); // Your Continued Support: the monument built, not counted
    assert(giver.host.did("suns reach 2 1") && giver.host.did("suns reach 9 100") && giver.host.log.length == 2);
}

unittest
{
    import dmangos.content.testhost : Driven;

    auto sentry = Driven!(dmangos.content.queldanas).make("npc_converted_sentry");
    sentry.raise(Spawned());
    sentry.tick(2500);
    assert(sentry.host.did("say -1000189") && sentry.host.did("cast 45009") && sentry.host.did("despawn"));
}
