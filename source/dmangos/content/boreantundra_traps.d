/// The two D.E.H.T.A. traps. Only the matching quest item sets their events in motion.
module dmangos.content.boreantundra_traps;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint bait = 46_085, smash = 46_201, snares = 11_865, rescue = 11_876;
    private enum uint trapper = 25_835, calf = 25_850, fur = 187_983;
    private enum Tag releaseCalf = tag!"borean_trap.release_calf";

    immutable SpellRule[] spellRules = [
        SpellRule(bait, usesNamedObject: true, requiresUsableObject: true),
        SpellRule(smash, usesNamedObject: true, requiresUsableObject: true),
    ];

    @gameObject("go_wrath_borean_caribou_trap")
    struct CaribouTrap
    {
        enum Step : ubyte { catchTrapper }
        Schedule!Step sequence;
        EntityRef placer, approaching;

        void on(ref GameObjectContext me, const ref ObjectUsed e)
        {
            me.consume();
            if (e.spell != bait || placer || me.questStatus(e.player, snares) != QuestProgress.incomplete)
                return;
            Location at = me.location;
            import std.math : cos, sin;

            at.x += 21 * cos(at.orientation);
            at.y += 21 * sin(at.orientation);
            approaching = me.summon(trapper, at, 19_000);
            if (!approaching)
                return;
            placer = e.player;
            me.summonObject(fur, me.location, 12);
            me.objectFlags(me.self, ObjectFlag.noInteract, set: true);
            me.customAnim();
            me.moveCreature(approaching, me.location, 1, run: false);
            sequence.after(Step.catchTrapper, 10.seconds);
        }

        void on(ref GameObjectContext me, Step step)
        {
            if (approaching && placer && me.questStatus(placer, snares) == QuestProgress.incomplete)
            {
                me.killCredit(placer, trapper);
                me.castSpell(approaching, 46_104, approaching);
            }
            approaching = placer = EntityRef.init;
            me.usedUp();
        }
    }

    @gameObject("go_wrath_borean_mammoth_trap")
    struct MammothTrap
    {
        enum Step : ubyte { reset }
        Schedule!Step sequence;
        bool sprung;

        void on(ref GameObjectContext me, const ref ObjectUsed e)
        {
            me.consume();
            if (e.spell != smash || sprung || me.questStatus(e.player, rescue) != QuestProgress.incomplete)
                return;
            const captive = me.creatureNearby(calf, 5);
            if (!captive)
                return;
            sprung = true;
            me.open(open: true);
            me.objectFlags(me.self, ObjectFlag.noInteract, set: true);
            me.killCredit(e.player, calf);
            me.signal(captive, releaseCalf, cast(int)e.player.guid);
            sequence.after(Step.reset, 45.seconds);
        }

        void on(ref GameObjectContext me, Step step)
        {
            sprung = false;
            me.objectFlags(me.self, ObjectFlag.noInteract, set: false);
            me.open(open: false);
        }
    }

    @creature("npc_wrath_borean_mammoth_calf")
    struct MammothCalf
    {
        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != releaseCalf || !e.from.isGameObject || !e.value)
                return;
            me.reactState(Reaction.passive);
            me.standState(StandState.stand);
            Location away = me.location;
            import std.math : cos, sin;

            away.x += 15 * cos(away.orientation);
            away.y += 15 * sin(away.orientation);
            me.moveNow(away, 1);
            me.despawn(6000);
        }
    }
}
