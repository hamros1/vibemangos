/**
 * Commander Eligor Dawnbringer's lecture on Naxxramas at Light's Trust: he goes from image to image, one for each
 * wing, and has it show each of the wing's masters as he speaks of them. Lines: broadcast_text 27050 to 27082.
 */
module dmangos.content.dragonblight_eligor;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint imageChannel = 49_519, imageStays = 27_059;
    private enum float imageReach = 12, audienceReach = 20;
    private enum Tag show = tag!"eligor.show_image"; // its value: the creature the image becomes
    private static immutable uint[] audience = [27_160, 27_162, 27_164]; // the 7th Legion's men

    immutable SpellRule[] spellRules = [SpellRule(imageChannel, explicitTargetEffects: 1)];

    private struct Topic
    {
        uint image, text;
    }

    private struct Wing
    {
        uint opening;
        Location stand;
        Topic[] topics;
    }

    private static immutable Wing[] wings = [
        { 27_054, Location(3805.45, -682.91, 222.29, 2.79), [ // the pinnacle: Sapphiron, Kel'Thuzad
            { 27_767, 27_079 }, { 27_766, 27_080 }, { 27_766, 27_081 }, { 27_766, 27_082 } ] },
        { 27_053, Location(3807.51, -691.09, 221.97, 2.09), [ // Razuvious, Gothik, the horsemen
            { 27_768, 27_060 }, { 27_769, 27_061 }, { 27_770, 27_062 }, { 27_771, 27_063 }, { 27_772, 27_064 },
            { 27_772, 27_065 } ] },
        { 27_052, Location(3797.23, -690.56, 222.50, 1.13), [ // Patchwerk, Grobbulus, Gluth, Thaddius
            { 27_773, 27_074 }, { 27_774, 27_075 }, { 27_782, 27_077 }, { 27_775, 27_078 } ] },
        { 27_051, Location(3804.04, -672.31, 222.50, 4.58), [ // Anub'Rekhan, Faerlina, Maexxna
            { 27_776, 27_066 }, { 27_777, 27_070 }, { 27_778, 27_073 } ] },
        { 27_050, Location(3815.10, -680.26, 221.98, 2.86), [ // Noth, Heigan, Loatheb
            { 27_779, 27_055 }, { 27_780, 27_056 }, { 27_780, 27_057 }, { 27_781, 27_058 } ] },
    ];

    @creature("npc_wrath_commander_eligor_dawnbringer")
    struct CommanderEligor
    {
        private enum Point : uint { image = 1, home }
        enum Step : ubyte { begin, speak }
        Schedule!Step steps;
        Location home;
        EntityRef image;
        ubyte wing, topic;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            home = me.location;
            wing = cast(ubyte) me.random(wings.length);
            steps.after(Step.begin, 15.seconds);
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            steps.clear();
            steps.after(Step.begin, 60.seconds);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e) { steps.clear(); }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.begin:
                topic = 0;
                me.sayText(wings[wing].opening);
                me.moveNow(wings[wing].stand, Point.image, run: false);
                break;
            case Step.speak:
                speak(me);
                break;
            }
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (e.point == Point.home)
            {
                me.faceAngle(home.orientation);
                turnAudience(me);
                steps.after(Step.begin, 60.seconds);
            }
            else if (e.point == Point.image)
            {
                me.faceAngle(wings[wing].stand.orientation);
                turnAudience(me);
                image = wingImage(me);
                steps.after(Step.speak, 2.seconds);
            }
        }

        /// The wing's image, whichever of its masters it shows.
        private EntityRef wingImage(ref CreatureContext me)
        {
            foreach (const ref shown; wings[wing].topics)
                if (const found = me.creatureNearby(shown.image, imageReach))
                    return found;
            return EntityRef.init;
        }

        private void speak(ref CreatureContext me)
        {
            const topics = wings[wing].topics;
            if (topic == topics.length) // the last image stays on display
            {
                me.interrupt();
                me.sayText(imageStays);
                wing = cast(ubyte)((wing + 1 + me.random(wings.length - 1)) % wings.length);
                me.moveNow(home, Point.home, run: false);
                return;
            }
            if (image)
            {
                me.signal(image, show, topics[topic].image);
                me.castSpell(imageChannel, image, triggered: true);
            }
            me.sayText(topics[topic].text);
            topic++;
            steps.after(Step.speak, 18.seconds);
        }

        private void turnAudience(ref CreatureContext me)
        {
            import std.math : atan2;

            const here = me.location;
            EntityRef[16] found;
            foreach (entry; audience)
                foreach (listener; found[0 .. me.creaturesNearby(entry, audienceReach, found[])])
                {
                    Location at;
                    if (me.locationOf(listener, at))
                        me.faceAngleOf(listener, atan2(here.y - at.y, here.x - at.x));
                }
        }
    }

    /// An image of the lecture, which becomes whom the commander speaks of.
    @creature("npc_wrath_naxxramas_image")
    struct NaxxramasImage
    {
        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == show)
                me.changeEntry(cast(uint) e.value);
        }
    }
}
