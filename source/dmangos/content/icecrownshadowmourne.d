/// The three infusions of Shadow's Edge, each earned in a fight of the 25-player Icecrown Citadel.
module dmangos.content.icecrownshadowmourne;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.icecrown : raidMode;

    /// The spell an abomination's driver fills the blade with.
    package enum uint shadowInfusion = 71_516;
    private enum uint unsatedCraving = 71_168; // the aura of the wielded axe
    private enum uint gushingWound = 72_132, thirstQuenched = 72_154, frostInfusion = 72_292, frostImbued = 72_290;
    package enum uint unholyQuest = 24_749, bloodQuest = 24_756, frostQuest = 24_757;

    immutable SpellRule[] spellRules = [SpellRule(shadowInfusion, paysVehicleEnergy: true)];

    private immutable uint[3] blades = [shadowInfusion, thirstQuenched, frostImbued];
    private immutable uint[3] quests = [unholyQuest, bloodQuest, frostQuest];

    /// The boss of `quest` died: who infused the blade in this fight has done it.
    package void creditInfusion(ref CreatureContext me, uint quest)
    {
        if (!(me.askDungeon(raidMode) & 1))
            return;
        EntityRef[25] raid;
        foreach (player; raid[0 .. me.playersNear(150, raid[])])
            foreach (i, wanted; quests)
                if (wanted == quest && me.hasAura(player, blades[i]))
                {
                    me.removeAura(player, blades[i]);
                    me.questEvent(player, quest);
                }
    }

    /// Lana'thel's mirror falls on the wielder: the blade drinks from its bearer until it has fed three times.
    package void mirrorFell(ref CreatureContext me, EntityRef player)
    {
        if ((me.askDungeon(raidMode) & 1) && me.questStatus(player, bloodQuest) == QuestProgress.incomplete
            && me.hasAura(player, unsatedCraving) && !me.hasAura(player, thirstQuenched)
            && !me.hasAura(player, gushingWound))
            me.castAs(player, gushingWound, player, triggered: true);
    }

    /// The wielder bit another vampire into being.
    package void fedBlade(ref CreatureContext me, EntityRef player)
    {
        const wounds = me.auraStacks(player, gushingWound);
        if (!wounds)
            return;
        if (wounds < 3)
            me.castAs(player, gushingWound, player, triggered: true);
        else
        {
            me.removeAura(player, gushingWound);
            me.castAs(player, thirstQuenched, player, triggered: true);
        }
    }

    /// Sindragosa's breath (25 players) fills the blade; the fourth leaves it imbued.
    @spell("spell_icecrown_frost_infusion")
    @spellIds(71_056, 71_058)
    struct BreathInfusion
    {
        void on(ref SpellContext s, const ref EffectDamage e)
        {
            if (!e.target.isPlayer || !s.hasAura(e.target, unsatedCraving)
                || s.hasAura(e.target, frostImbued)
                || s.questStatus(e.target, frostQuest) != QuestProgress.incomplete)
                return;
            if (s.auraStacks(e.target, frostInfusion) < 3)
                s.castSpell(e.target, frostInfusion, e.target);
            else
            {
                s.removeAura(e.target, frostInfusion);
                s.castSpell(e.target, frostImbued, e.target);
            }
        }
    }
}
