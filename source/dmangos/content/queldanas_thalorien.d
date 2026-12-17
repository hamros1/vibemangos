/// Thalorien Dawnseeker (24535, 24563), of Quel'Delar: at his remains the Sunwell's captain makes his last stand again,
/// and the sword's bearer stands by him.
module dmangos.content.queldanas_thalorien;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import core.time : seconds;

    @creature("npc_wrath_thalorien_dawnseeker_s_remains")
    struct ThalorienRemains
    {
        private enum uint examineMenu = 10_908, credit = 37_601;
        private enum uint thalorien = 37_205, defender = 37_211, morlen = 37_542;
        private enum uint zombie = 37_538, ghoul = 37_539, raider = 37_541;
        private enum uint bloodPresence = 50_689, polymorphVisual = 27_123;
        private enum uint salute = 66, ready2H = 375; // emotes
        private enum uint longestMs = 900_000, defendersStayMs = 37_000;
        private enum Location captainAt = Location(11_795.32, -7070.48, 26.28, 5.67);
        private enum Location standAt = Location(11_788.46, -7063.38, 25.8, 3.05);
        private enum Location morlenAt = Location(11_766.46, -7050.08, 26.2, 5.64);
        private static immutable Location[] defendersAt = [
            Location(11_803.4, -7076.2, 25.94, 2.5), Location(11_802.9, -7073.22, 25.65, 2.43), Location(11_799.1, -7078.56, 26.12, 2.53),
            Location(11_800.5, -7076.83, 26.12, 2.44), Location(11_804.1, -7071.37, 25.46, 2.43), Location(11_801.8, -7075.04, 26.12, 2.43),
            Location(11_804.6, -7074.42, 25.72, 2.44), Location(11_800.7, -7079.65, 26.29, 2.46), Location(11_802.1, -7077.96, 26.17, 2.46),
            Location(11_805.9, -7072.61, 25.55, 2.43),
        ];
        private enum Location sunwellWay = Location(11_927.8, -7061.3, 32);
        private static immutable Location[][] waves = [
            [Location(11_768, -7059.98, 24.87, 6.25), Location(11_768.3, -7065.48, 24.54, 6.23), Location(11_768.2, -7057.22, 25.08, 6.23),
                Location(11_768.3, -7068.29, 24.51, 6.27), Location(11_768.1, -7062.75, 24.66, 6.25)],
            [Location(11_763.4, -7058.62, 25.34), Location(11_763.3, -7062.83, 25.19), Location(11_763.6, -7054.38, 25.7),
                Location(11_763.4, -7066.9, 25.26), Location(11_763.4, -7071.17, 24.9)],
            [Location(11_758.3, -7062.78, 25.16, 6.25), Location(11_757.5, -7056.01, 26.02, 6.25), Location(11_758.1, -7069.71, 25.32, 6.25)],
        ];
        private static immutable uint[] waveOf = [zombie, ghoul, raider];
        private static immutable uint[] waveLines = [
            37_162, // Forward!
            37_301, // Ghouls, slay this pathetic high elf!
            37_302, // You will fall before the might of the Scourge. Crypt raiders ...
        ];

        static immutable Beat[] opening = [
            { at: 3000, text: 37_154, by: thalorien },  // We must defend the Sunwell from the enemy at all costs.
            { at: 8000, text: 37_155, by: thalorien },  // I am ordering you to withdraw to the Sunwell proper ...
            { at: 14_000, text: 37_156, by: thalorien }, // I will make my stand here ...
            { at: 21_000, text: 37_157, by: thalorien }, // It has been a great honor to fight beside you ...
            { at: 25_000, call: "saluteHim" },
            { at: 28_000, call: "withdraw" },
            { at: 30_000, call: "takeHisStand" },
            { at: 34_000, text: 37_158, by: thalorien }, // You, stranger... Will you stand with me?
            { at: 40_000, call: "morlenComes" },
            { at: 43_000, text: 37_159, by: thalorien }, // Listen well, Scourge defilers.
            { at: 49_000, text: 37_160, by: morlen },    // You will fall as your lands and your city have before you.
            { at: 56_000, call: "nextWave" },
        ];
        static immutable Beat[] ending = [
            { at: 2000, text: 37_196, by: thalorien },  // I... I wasn't meant to survive this attack.
            { at: 2001, call: "creditThem" },
            { at: 7000, text: 37_197, by: thalorien },  // Why has this happened?
            { at: 14_000, text: 37_198, by: thalorien }, // It's Quel'Delar! You possess the sword!
            { at: 14_001, call: "seeTheSword" },
            { at: 19_000, text: 37_199, by: thalorien }, // I don't know how, but the blade has chosen you ...
            { at: 25_000, call: "kneel" },
            { at: 30_000, call: "over" },
        ];
        Sequence!(opening, "opening") lastStand;
        Sequence!(ending, "ending") afterwards;
        enum Step : ubyte { attack, nextWave, morlenSpeaks, morlenAttacks, tooLong }
        Schedule!Step steps;
        private EntityRef captain, lieutenant, bearer;
        private ubyte wave; // the waves sent

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            if (e.menu != examineMenu)
                return;
            me.consume();
            me.closeGossip(e.player);
            if (captain)
                return;
            me.npcFlags(0);
            bearer = e.player;
            wave = 0;
            captain = me.summon(thalorien, captainAt, longestMs);
            foreach (at; defendersAt)
                me.summon(defender, at, defendersStayMs);
            lastStand.start();
            steps.after(Step.tooLong, (longestMs / 1000).seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.attack:
                setLoose(me, waveOf[wave - 1]);
                break;
            case Step.nextWave:
                nextWave(me);
                break;
            case Step.morlenSpeaks:
                me.sayAs(lieutenant, 37_167); // I shall kill you myself!
                steps.after(Step.morlenAttacks, 1.seconds);
                break;
            case Step.morlenAttacks:
                setLoose(me, morlen);
                break;
            case Step.tooLong:
                over(me);
                break;
            }
        }

        void on(ref CreatureContext me, const ref SummonedDied e)
        {
            if (!captain || e.gone)
                return;
            if (e.summoned == captain)
                return over(me); // he fell: his remains wait again
            if (e.summoned == lieutenant)
                return afterwards.start();
            if (!wave || e.summoned.entry != waveOf[wave - 1])
                return;
            EntityRef[8] left;
            foreach (other; left[0 .. me.creaturesNearby(waveOf[wave - 1], 150, left[])])
                if (other != e.summoned && me.alive(other))
                    return;
            steps.after(wave < waves.length ? Step.nextWave : Step.morlenSpeaks, 2.seconds);
        }

        void saluteHim(ref CreatureContext me)
        {
            EntityRef[defendersAt.length] line;
            foreach (soldier; line[0 .. me.creaturesNearby(defender, 100, line[])])
                me.emoteOf(soldier, salute);
        }

        void withdraw(ref CreatureContext me)
        {
            EntityRef[defendersAt.length] line;
            foreach (i, soldier; line[0 .. me.creaturesNearby(defender, 100, line[])])
            {
                Location to = sunwellWay;
                to.y += i * 1.5f - 6;
                me.moveCreature(soldier, to, 0, run: true);
            }
        }

        void takeHisStand(ref CreatureContext me) { me.moveCreature(captain, standAt, 0, run: false); }

        void morlenComes(ref CreatureContext me)
        {
            lieutenant = me.summon(morlen, morlenAt, longestMs);
            me.castAs(lieutenant, bloodPresence, lieutenant, triggered: true);
        }

        void nextWave(ref CreatureContext me)
        {
            if (!captain || wave >= waves.length)
                return;
            me.sayAs(lieutenant, waveLines[wave]);
            foreach (at; waves[wave])
                me.summon(waveOf[wave], at, longestMs);
            ++wave;
            steps.after(Step.attack, 3.seconds);
        }

        void creditThem(ref CreatureContext me)
        {
            EntityRef[20] near;
            foreach (player; near[0 .. me.playersNearby(60, near[])])
                me.killCredit(player, credit);
        }

        void seeTheSword(ref CreatureContext me) { me.castAs(captain, polymorphVisual, captain, triggered: true); }

        void kneel(ref CreatureContext me) { me.standStateOf(captain, StandState.kneel); }

        void over(ref CreatureContext me)
        {
            lastStand.stop();
            afterwards.stop();
            steps.clear();
            captain = lieutenant = bearer = EntityRef.init;
            EntityRef[20] found;
            foreach (entry; [thalorien, defender, morlen, zombie, ghoul, raider])
                foreach (creature; found[0 .. me.creaturesNearby(entry, 200, found[])])
                    me.despawn(creature);
            me.restoreNpcFlags();
        }

        private void setLoose(ref CreatureContext me, uint entry)
        {
            EntityRef[8] found;
            foreach (foe; found[0 .. me.creaturesNearby(entry, 150, found[])])
            {
                me.unitFlagsOf(foe, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
                me.attack(foe, captain);
            }
        }
    }
}
