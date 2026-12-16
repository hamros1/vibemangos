/**
 * Wintergrasp's soldiers, whose deaths count for the killer's side's ranks, and the registrars in the
 * cities. Their queue, its texts and the engineers' vehicles are data (the gossip menus and their conditions).
 */
module dmangos.content.wintergrasp_people;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    @creature("npc_wrath_wintergrasp_promotion_officer")
    struct WintergraspSoldier
    {
        void on(ref CreatureContext me, const ref Died e)
        {
            const killer = e.killer.isPlayer ? e.killer : me.ownerOf(e.killer);
            if (killer.isPlayer)
                me.wintergraspKill(killer);
        }
    }

    @creature("npc_wrath_wintergrasp_battle_registrar")
    struct WintergraspRegistrar
    {
        enum Step : ubyte { armor }
        Schedule!Step steps;

        private enum uint frostArmor = 12_544;

        void on(ref CreatureContext me, const ref Spawned e) { steps.every(Step.armor, 1.seconds, 180.seconds); }

        void on(ref CreatureContext me, Step step) { me.castSelf(frostArmor); }
    }
}
