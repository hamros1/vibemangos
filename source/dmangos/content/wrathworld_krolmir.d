/// Krolmir, Hammer of Storms (13010): King Jokkum carries the player to the Temple of Storms, calls Thorim down and
/// gives him back his hammer.
module dmangos.content.wrathworld_krolmir;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import core.time : msecs, seconds;

    /// The king in Dun Niffelem, spoken to: half a second on, he who carries the player comes.
    @spell("spell_wrath_jokkum_scriptcast") @spellIds(61_319)
    struct JokkumScriptcast
    {
        private enum uint summonJokkum = 56_541;

        void on(ref SpellContext spell, const ref AuraEnded e)
        {
            if (e.expired) // (and not as the ride begins)
                spell.castSpell(e.target, summonJokkum, e.target);
        }
    }

    /// Who says what at the temple (`broadcast_text`), so long after the line before.
    private struct Line { bool thorims; uint text; uint afterMs; }

    private immutable Line[] talk = [
        { false, 31_018, 1000 },  // Thorim! Come, show yourself!
        { true, 31_001, 24_000 }, // King Jokkum, you have summoned me?
        { false, 31_051, 5000 },  // The deeds of your servant
        { true, 31_003, 7000 },   // Jokkum, son of Arngrim
        { true, 31_062, 7000 },   // I would ask your forgiveness
        { false, 31_052, 9000 },  // Never have such humble words
        { false, 31_053, 8000 },  // The events of that dark day
        { false, 31_054, 9000 },  // To signify our reforged friendship
        { false, 31_057, 6000 },  // As the great explosion
        { true, 31_063, 5000 },   // Krolmir... I thank you Jokkum
        { false, 31_059, 9000 },  // We welcome the opportunity
        { false, 31_060, 5000 },  // I must return to Dun Niffelem
    ];

    @creature("npc_wrath_king_jokkum")
    struct KingJokkum
    {
        private enum uint toTemple = 123_033_101, homeward = 123_033_102; // `waypoint_path`
        private enum uint thorim = 30_390, riding = 56_606, kneel = 68_442, killCredit = 56_545;
        private enum uint krolmir = 192_492, runeOfKrolmir = 188_142, hammerSeconds = 400;
        private enum uint holdOn = 31_000, thorimStaysMs = 130_000;
        private enum size_t thorimComes = 0, thorimRises = 5, hammerShown = 7;
        private enum Location thorimAt = Location(7886.03, -3239.36, 849.436, 3.76958);
        private enum Location hammerAt = Location(7867.19, -3255.75, 853.38, 2.32193);

        enum Step : ubyte { setOff, speak, thorimKneels, farewell, leave }
        Schedule!Step steps;
        private EntityRef god;
        private uint path, point, line;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            me.scriptedCharm(on: true); // (his seat is a driver's: the way is his own all the same)
            steps.after(Step.setOff, 2.seconds);
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (!path || e.point != point)
                return;
            ++point;
            walkOn(me);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.setOff:
                me.sayText(holdOn, me.passengerIn(me.self, 0));
                walk(me, toTemple);
                break;
            case Step.speak:
                speak(me);
                break;
            case Step.thorimKneels:
                me.castAs(god, kneel, god, triggered: true);
                break;
            case Step.farewell:
                const rider = me.passengerIn(me.self, 0);
                if (rider.isPlayer)
                {
                    me.castSpell(killCredit, rider, triggered: true);
                    me.removeAura(rider, riding);
                }
                steps.after(Step.leave, 1.seconds);
                break;
            case Step.leave:
                walk(me, homeward);
                break;
            }
        }

        private void speak(ref CreatureContext me)
        {
            const now = talk[line];
            if (now.thorims)
                me.sayAs(god, now.text, me.self);
            else
                me.sayText(now.text);
            if (line == thorimComes)
            {
                god = me.summon(thorim, thorimAt, thorimStaysMs);
                steps.after(Step.thorimKneels, 5.seconds);
            }
            else if (line == thorimRises)
                me.removeAura(god, kneel);
            else if (line == hammerShown)
                foreach (object; [krolmir, runeOfKrolmir])
                    me.summonObject(object, hammerAt, hammerSeconds);
            if (++line < talk.length)
                steps.after(Step.speak, talk[line].afterMs.msecs);
            else
                steps.after(Step.farewell, 4.seconds);
        }

        private void walk(ref CreatureContext me, uint along)
        {
            path = along;
            point = 0;
            walkOn(me);
        }

        private void walkOn(ref CreatureContext me)
        {
            Waypoint next;
            if (me.waypointOf(path, point, next))
                return me.moveNow(next.at, point, run: true);
            const there = path == toTemple;
            path = 0;
            if (there)
                steps.after(Step.speak, talk[0].afterMs.msecs);
            else
                me.despawn();
        }
    }
}
