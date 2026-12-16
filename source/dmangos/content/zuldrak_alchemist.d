/// The Alchemist's Apprentice collects six timed ingredients at Finklestein's cauldron.
module dmangos.content.zuldrak_alchemist;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint apprentice = 12_541, alchemist = 28_205, credit = 28_248;
    private enum uint participant = 51_216, potCheck = 51_046, spoiled = 27_688;
    private enum Tag stir = tag!"zuldrak.alchemist_stir";

    private struct Ingredient
    {
        uint item, request, text;
    }

    private immutable Ingredient[21] ingredients = [
        Ingredient(38_338, 51_018, 27_647), Ingredient(38_341, 51_055, 27_648),
        Ingredient(38_337, 51_057, 27_649), Ingredient(38_339, 51_059, 27_650),
        Ingredient(38_381, 51_062, 27_651), Ingredient(38_384, 51_064, 27_652),
        Ingredient(38_386, 51_067, 27_653), Ingredient(38_393, 51_069, 27_654),
        Ingredient(38_396, 51_072, 27_655), Ingredient(38_397, 51_077, 27_656),
        Ingredient(38_398, 51_079, 27_657), Ingredient(38_369, 51_081, 27_658),
        Ingredient(38_343, 51_083, 27_659), Ingredient(38_370, 51_085, 27_660),
        Ingredient(38_340, 51_087, 27_661), Ingredient(38_344, 51_091, 27_663),
        Ingredient(38_346, 51_093, 27_664), Ingredient(38_336, 51_095, 27_665),
        Ingredient(38_379, 51_097, 27_666), Ingredient(38_342, 51_100, 27_667),
        Ingredient(38_345, 51_102, 27_668)];
    private immutable ubyte[6] starts = [0, 0, 0, 11, 11, 16];
    private immutable ubyte[6] choices = [11, 11, 11, 5, 5, 5];
    private immutable uint[6] instructions = [27_633, 27_633, 27_633, 27_690, 27_684, 27_682];

    @creature("npc_wrath_alchemist_finklestein")
    struct Finklestein
    {
        enum Step : ubyte { checkTimers }
        struct Attempt
        {
            EntityRef player;
            ubyte round, ingredient;
        }
        Schedule!Step sequence;
        Attempt[] attempts;

        void on(ref CreatureContext me, const ref GossipHello e)
        {
            me.consume();
            GossipMenu menu;
            if (me.questStatus(e.player, apprentice) == QuestProgress.incomplete && find(e.player) == attempts.length)
                menu.add(GossipIcon.chat, "I am ready to fetch your ingredients.", 1);
            me.sendGossip(e.player, 13_097, menu);
        }

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            if (e.action != 1 || me.questStatus(e.player, apprentice) != QuestProgress.incomplete
                    || find(e.player) != attempts.length)
                return;
            me.consume();
            me.castSpell(participant, e.player, triggered: true);
            attempts ~= Attempt(e.player);
            request(me, attempts[$ - 1]);
            if (attempts.length == 1)
                sequence.every(Step.checkTimers, 1.seconds);
        }

        private size_t find(EntityRef player)
        {
            foreach (i, ref attempt; attempts)
                if (attempt.player == player)
                    return i;
            return attempts.length;
        }

        private void request(ref CreatureContext me, ref Attempt attempt)
        {
            attempt.ingredient = cast(ubyte)(starts[attempt.round] + me.random(choices[attempt.round]));
            const ingredient = ingredients[attempt.ingredient];
            me.sayText(instructions[attempt.round], attempt.player);
            me.castSpell(ingredient.request, attempt.player, triggered: true);
            me.sayText(ingredient.text, attempt.player);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != stir || !e.from.isPlayer || me.questStatus(e.from, apprentice) != QuestProgress.incomplete)
                return;
            const slot = find(e.from);
            if (slot == attempts.length)
                return;
            auto attempt = &attempts[slot];
            const ingredient = ingredients[attempt.ingredient];
            if (!me.hasAura(e.from, ingredient.request) || me.takeItem(e.from, ingredient.item) != 1)
            {
                end(me, slot, complete: false);
                return;
            }
            me.removeAura(e.from, ingredient.request);
            if (++attempt.round == choices.length)
                end(me, slot, complete: true);
            else
                request(me, *attempt);
        }

        void on(ref CreatureContext me, Step step)
        {
            for (size_t i = attempts.length; i != 0; --i)
            {
                const attempt = attempts[i - 1];
                if (!me.alive(attempt.player) || me.distanceTo(attempt.player) > 85
                        || !me.hasAura(attempt.player, ingredients[attempt.ingredient].request))
                    end(me, i - 1, complete: false);
            }
        }

        private void end(ref CreatureContext me, size_t slot, bool complete)
        {
            const left = attempts[slot];
            attempts[slot] = attempts[$ - 1];
            --attempts.length;
            me.removeAura(left.player, ingredients[left.ingredient].request);
            me.removeAura(left.player, participant);
            if (complete)
                me.killCredit(left.player, credit);
            else if (me.alive(left.player))
                me.sayText(spoiled, left.player);
            if (!attempts.length)
                sequence.cancel(Step.checkTimers);
        }
    }

    @spell("spell_wrath_zuldrak_cauldron") @spellIds(potCheck)
    struct Cauldron
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (e.effect != 0 || !e.caster.isPlayer)
                return;
            EntityRef[1] teachers;
            if (spell.creaturesNearby(e.caster, alchemist, 25, teachers[]))
            {
                spell.consume();
                spell.signal(teachers[0], stir);
            }
        }
    }
}
