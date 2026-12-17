/// It Goes to 11... (11421): the captured harpoon guns burn the Dragonflayers' three installations, whose defenders
/// come flying. And the Iron Rune Constructs' data (11489, 11494): the relic read through, its reader's master has it.
module dmangos.content.howlingfjord_harpoons;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import core.time : seconds;

    private enum uint westGun = 27_993; // (the other: 27992)

    /// An installation hit by the Fiery Harpoon: credit for the gunner, the lieutenant's word and the defenders.
    @creature("npc_wrath_dragonflayer_installation")
    struct DragonflayerInstallation
    {
        private enum uint harpoonBlast = 43_990, defender = 24_533, icehammer = 24_665;
        private enum uint defenderPaths = 24_533_000; // `waypoint_path`: and the defender's number
        private enum uint defenderStaysMs = 180_000, mostDefenders = 8;
        private enum Location icehammerAt = Location(967.7, -5248.5, 189.3, 4.61);
        /// The defenders each installation sends at the gun that struck it: the first, and how many.
        private struct Wave { uint installation; ubyte[2] first, count; uint[2] lines; }
        private static immutable Wave[] waves = [
            // The longhouse is destroyed! Alarms can be heard; Defend yourself, soldier! ... with the fiery lance!
            { 24_538, [1, 11], [4, 4], [23_623, 23_624] },
            // Direct hit on the dockhouse!; Don't give 'em an inch, soldier!
            { 24_646, [5, 15], [3, 3], [23_625, 23_626] },
            // The Vrykul storage facility is up in flames!; Knock 'em out of the sky!
            { 24_647, [8, 18], [3, 3], [23_637, 23_638] },
        ];

        void on(ref CreatureContext me, const ref SpellHit e)
        {
            if (e.spell != harpoonBlast)
                return;
            auto gun = e.caster;
            auto gunner = gun.isPlayer ? gun : me.passengerIn(gun, 0);
            if (!gunner.isPlayer)
                return;
            me.killCredit(gunner, me.self.entry);
            EntityRef[mostDefenders] flying;
            foreach (wave; waves)
                if (wave.installation == me.self.entry && me.creaturesNearby(defender, 400, flying[]) < mostDefenders)
                    send(me, wave, gun.entry == westGun ? 1 : 0, gunner);
        }

        private void send(ref CreatureContext me, const ref Wave wave, size_t gun, EntityRef gunner)
        {
            const lieutenant = me.summon(icehammer, icehammerAt, 5_000);
            foreach (line; wave.lines)
                me.sayAs(lieutenant, line, gunner);
            foreach (n; wave.first[gun] .. wave.first[gun] + wave.count[gun])
            {
                Waypoint start;
                if (!me.waypointOf(defenderPaths + n, 0, start))
                    continue;
                const flier = me.summon(defender, start.at, defenderStaysMs);
                me.signal(flier, setOff, defenderPaths + n);
            }
        }
    }

    enum Tag setOff = tag!"harpoons.set_off"; // (its value: the path)

    /// A defender on its proto-drake: round its path, throwing harpoons; the Fiery Lance bursts it.
    @creature("npc_wrath_dragonflayer_defender")
    struct DragonflayerDefender
    {
        private enum uint harpoonToss = 44_188, fieryLance = 43_997, corpseExplosion = 43_999;
        static immutable Ability[] abilities = [
            { label: "toss", spell: harpoonToss, first: span(100, 1000), every: span(1500, 2000) },
        ];
        Abilities!abilities casts;

        void on(ref CreatureContext me, const ref Spawned e) { me.flying(on: true); }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == setOff)
                me.walkTablePath(e.value, run: true);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e) { me.rangedMode(on: true, 95); }

        void on(ref CreatureContext me, const ref SpellHit e)
        {
            if (e.spell == fieryLance)
                me.castSelf(corpseExplosion, triggered: true);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            me.mount(0);
            me.despawn(4_000);
        }
    }

    /// Collect Data runs five seconds on the relic; then whoever steers the construct is credited, and the relic goes.
    @creature("npc_wrath_iron_dwarf_relic")
    struct IronDwarfRelic
    {
        private enum uint collect = 44_550, collectThere = 44_610; // each quest's construct its own
        enum Step : ubyte { read }
        Schedule!Step steps;
        private EntityRef construct;

        void on(ref CreatureContext me, const ref SpellHit e)
        {
            if (construct || (e.spell != collect && e.spell != collectThere))
                return;
            construct = e.caster;
            steps.after(Step.read, 5.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            const reader = me.ownerOf(construct);
            construct = EntityRef.init;
            if (!reader.isPlayer)
                return;
            me.killCredit(reader, me.self.entry);
            me.despawn(1_000);
        }
    }
}
