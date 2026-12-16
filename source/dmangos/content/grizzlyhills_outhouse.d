/// Doing Your Duty: the Amberpine outhouse, its occupant's trials and the noises within.
module dmangos.content.grizzlyhills_outhouse;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint doingYourDuty = 12_227, sliderCider = 37_247, bunnyEntry = 27_326;
    private enum uint indisposed = 53_017, indisposedNoises = 48_341, groans = 48_382, createAmberseeds = 48_330;
    private enum uint cameraShake = 47_533, dustField = 48_329;
    private enum uint vacantText = 12_779, occupiedText = 12_775;
    private enum uint manSound = 12_670, womanSound = 12_671; // Grizzly_Hills_Outhouse_01 and _02
    private enum float bunnyReach = 5;
    private enum ubyte lastGroan = 5; // 18 seconds of one every 3.5
    private enum Tag entered = tag!"grizzly.outhouse.entered";

    immutable SpellRule[] spellRules = [SpellRule(indisposedNoises, pulsesOnCreature: true)];

    @gameObject("go_wrath_amberpine_outhouse")
    struct AmberpineOuthouse
    {
        private bool occupied(ref GameObjectContext me)
        {
            const bunny = me.creatureNearby(bunnyEntry, bunnyReach);
            return bunny && me.hasAura(bunny, indisposedNoises);
        }

        private bool needsIt(ref GameObjectContext me, EntityRef player)
        {
            return me.questStatus(player, doingYourDuty) == QuestProgress.incomplete && me.hasItem(player, sliderCider);
        }

        void on(ref GameObjectContext me, const ref ObjectUsed e)
        {
            me.consume();
            GossipMenu menu;
            const taken = occupied(me);
            if (!taken && needsIt(me, e.player))
                menu.add(GossipIcon.chat, "Use the outhouse.", 1);
            me.sendGossip(e.player, taken ? occupiedText : vacantText, menu);
        }

        void on(ref GameObjectContext me, const ref GossipSelect e)
        {
            me.consume();
            if (e.action != 1 || occupied(me) || !needsIt(me, e.player))
                return;
            me.castSpell(e.player, indisposed, e.player);
            me.castSpell(e.player, createAmberseeds, e.player);
        }
    }

    /// The seeds come out; the bunny hears who is inside.
    @spell("spell_wrath_create_amberseeds") @spellIds(createAmberseeds)
    struct CreateAmberseeds
    {
        void on(ref SpellContext spell, const ref SpellCast e)
        {
            EntityRef[1] bunny;
            if (spell.creaturesNearby(e.caster, bunnyEntry, 2 * bunnyReach, bunny[]))
                spell.signal(bunny[0], entered, spell.genderOf(e.caster));
        }
    }

    @creature("npc_wrath_outhouse_bunny_grizzly")
    struct OuthouseBunny
    {
        ubyte heard;
        bool woman;

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != entered)
                return;
            heard = 0;
            woman = e.value != 0;
            me.castSelf(indisposedNoises, triggered: true);
        }

        void on(ref CreatureContext me, const ref CreatureCastFinished e)
        {
            if (e.spell != groans)
                return;
            me.playSound(woman ? womanSound : manSound);
            me.castSelf(++heard < lastGroan ? cameraShake : dustField, triggered: true);
        }
    }
}
