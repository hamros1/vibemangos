/// Those who serve the player by gossip: the engineers' wormhole, the stable masters' lost companions, the Argent
/// Tournament's squires and the fliers to the two airships over Icecrown.
module dmangos.content.northrend_services;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import core.time : seconds;

    /// Wormhole Generator: Northrend (67833). It takes only who opened it; the sixth way is seldom there.
    @creature("npc_wrath_wormhole")
    struct Wormhole
    {
        private enum uint ominous = 14_785; // This tear in the fabric of time and space looks ominous.
        private struct Way { string name; uint spell; }
        private static immutable Way[] ways = [
            { "Borean Tundra", 67_834 }, { "Howling Fjord", 67_838 }, { "Sholazar Basin", 67_835 },
            { "Icecrown", 67_836 }, { "Storm Peaks", 67_837 }, { "Underground...", 68_081 },
        ];
        private enum uint underground = 5, undergroundOneIn = 100; // (no source has the true chance)
        private bool deep;

        void on(ref CreatureContext me, const ref Spawned e) { deep = me.random(undergroundOneIn) == 0; }

        void on(ref CreatureContext me, const ref GossipHello e)
        {
            me.consume();
            if (e.player != me.owner)
                return;
            GossipMenu menu;
            foreach (i, way; ways)
                if (i != underground || deep)
                    menu.add(GossipIcon.chat, way.name, cast(uint) i);
            me.sendGossip(e.player, ominous, menu, withQuests: false);
        }

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            me.consume();
            me.closeGossip(e.player);
            if (e.player == me.owner && e.action < ways.length && (e.action != underground || deep))
                me.castSpell(ways[e.action].spell, e.player, triggered: true);
        }
    }

    /// A stable master teaches again the companion a quest once gave, to one who has lost it (menu 9820's conditions).
    @creature("npc_wrath_stable_attendant") @keepsDatabaseAi
    struct StableAttendant
    {
        private enum uint lostCompanions = 9820;
        private static immutable uint[] teach = [
            54_573, // Miniwing
            54_611, // Jubling
            54_619, // sprite darter hatchling
            54_631, // worg pup
            54_634, // Smolderweb hatchling
            54_677, // Prairie Chicken
            54_688, // wolpertinger
        ];

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            if (e.menu != lostCompanions)
                return;
            me.consume();
            me.closeGossip(e.player);
            const option = e.option;
            if (option < teach.length)
                me.castSpell(teach[option], e.player, triggered: true);
        }
    }

    /// Argent Squire and Argent Gruntling: three minutes as a bank, a trader or a mailbox, then four hours of rest;
    /// and the pennant of a city whose champion the player is.
    @creature("npc_wrath_argent_tournament_attendant")
    struct TournamentAttendant
    {
        private enum uint squire = 33_238, tiredPlayer = 67_334;
        private enum uint gossipFlag = 0x1, vendorFlag = 0x80, bankerFlag = 0x2_0000, mailboxFlag = 0x400_0000;
        private struct Errand { uint[2] aura; uint flag; NpcWindow window; } // (the squire's aura, the gruntling's)
        private static immutable Errand[] errands = [
            { [67_368, 68_849], bankerFlag, NpcWindow.bank },
            { [67_377, 68_851], vendorFlag, NpcWindow.vendor },
            { [67_376, 68_850], mailboxFlag, NpcWindow.mailbox },
        ];
        private static immutable uint[2][] pennants = [
            [63_443, 63_446], // Darnassus, Sen'jin
            [63_439, 63_441], // Exodar, Undercity
            [63_442, 63_444], // Gnomeregan, Orgrimmar
            [63_440, 63_438], // Ironforge, Silvermoon
            [62_727, 63_445], // Stormwind, Thunder Bluff
        ];

        void on(ref CreatureContext me, const ref Spawned e) { me.npcFlags(gossipFlag); }

        void on(ref CreatureContext me, const ref GossipHello e)
        {
            foreach (errand; errands)
                if (me.hasAura(me.self, errand.aura[kind(me)]))
                {
                    me.consume();
                    return me.openWindow(e.player, errand.window);
                }
        }

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            me.consume();
            me.closeGossip(e.player);
            const option = e.option, mine = kind(me);
            if (option < errands.length)
            {
                if (me.hasAura(e.player, tiredPlayer))
                    return;
                const errand = errands[option];
                me.npcFlags(gossipFlag | errand.flag);
                me.castSelf(errand.aura[mine], triggered: true);
                me.castAs(e.player, tiredPlayer, e.player, triggered: true);
                me.openWindow(e.player, errand.window);
            }
            else if (option - errands.length < pennants.length)
            {
                foreach (pennant; pennants)
                    me.removeAura(me.self, pennant[mine]);
                me.castSelf(pennants[option - errands.length][mine], triggered: true);
            }
        }

        void on(ref CreatureContext me, const ref AuraRemoved e)
        {
            foreach (errand; errands)
                if (e.spell == errand.aura[kind(me)])
                    me.npcFlags(gossipFlag);
        }

        private static size_t kind(ref CreatureContext me) { return me.self.entry == squire ? 0 : 1; }
    }

    /// Preparations for War (13418, 13419): the mount Officer Van Rossem or Sky-Reaver Klum lends flies to Icecrown and
    /// round the airship there; its rider gets off over the deck, a parachute opened, or is left at Dalaran's landing.
    @creature("npc_wrath_airship_flight")
    struct AirshipFlight
    {
        private enum uint paths = 23_500_000; // `waypoint_path`: and the mount's entry
        private enum uint flight = 48_602, riding = 46_598, parachute = 50_553, toDalaran = 57_461;
        enum Step : ubyte { setOff }
        Schedule!Step steps;
        private uint point;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.scriptedCharm(on: true); // (the way is the mount's, though its seat is a driver's)
            me.castSelf(flight, triggered: true);
            steps.after(Step.setOff, 3.seconds);
        }

        void on(ref CreatureContext me, Step step) { flyOn(me); }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (e.point != point)
                return;
            ++point;
            flyOn(me);
        }

        void on(ref CreatureContext me, const ref VehiclePassengerChanged e)
        {
            if (e.boarded)
                return;
            me.castAs(e.player, parachute, e.player, triggered: true);
            me.despawn(1_000);
        }

        private void flyOn(ref CreatureContext me)
        {
            Waypoint next;
            if (me.waypointOf(paths + me.self.entry, point, next))
                return me.moveNow(next.at, point, run: true);
            const rider = me.passengerIn(me.self, 0);
            if (!rider)
                return me.despawn();
            me.removeAura(rider, riding);
            me.castAs(rider, toDalaran, rider, triggered: true);
        }
    }
}
