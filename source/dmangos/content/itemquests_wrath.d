/// Northrend's and Acherus' quest items that need a script: the Trident of Naz'jan, the Gift of the Harvester,
/// and Shadow's Edge, which feeds on Icecrown's souls.
module dmangos.content.itemquests_wrath;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint leviroth = 26_452, impale = 47_170;
    private enum uint gothik = 28_658, harvesterGift = 12_698, gift = 52_479;
    private enum uint ghoulRises = 52_490, ghostRises = 52_505, ghoulCredit = 52_517;
    private enum uint shadowsFate = 71_169, soulFeast = 71_203;

    immutable SpellRule[] spellRules = [SpellRule(shadowsFate, notifiesOnCreatureDeath: true)];

    /**
     * The Trident of Naz'jan (The Emissary, 11626): Leviroth, asleep and out of reach under Riplash, is impaled: wakes
     * with $s1% of his health gone (Leviroth Self-Impale) and may be fought.
     */
    @spell("spell_wrath_item_impale_leviroth") @spellIds(impale)
    struct ImpaleLeviroth
    {
        enum percent = 93; // (Leviroth Self-Impale's amount)

        void on(ref SpellContext it, const ref EffectHit e)
        {
            if (e.target.entry != leviroth)
                return;
            it.consume();
            const health = it.health(e.target), wound = cast(uint)(it.maxHealth(e.target) * cast(ulong) percent / 100);
            if (health <= wound) // impaled already
                return;
            it.unitFlags(e.target, UnitFlag.immuneToPlayer, set: false);
            it.setHealth(e.target, health - wound);
            it.attack(e.target, e.caster);
        }
    }

    /// The Gift of the Harvester (The Gift That Keeps On Giving, 12698): a Scarlet Miner dies of it and rises, a ghoul
    /// that follows the knight, or as a ghost that does not.
    @spell("spell_wrath_item_gift_of_the_harvester") @spellIds(gift)
    struct GiftOfTheHarvester
    {
        void on(ref SpellContext it, const ref EffectHit e)
        {
            if (e.effect != 0)
                return;
            it.consume();
            const knight = e.caster.isPlayer ? e.caster : it.ownerOf(e.caster);
            if (knight)
                it.castSpell(knight, it.random(2) ? ghoulRises : ghostRises, e.target);
        }
    }

    /// A ghoul of the Gift: brought before Gothik, it counts for its knight, and Gothik takes it.
    @creature("npc_wrath_scarlet_ghoul")
    struct ScarletGhoul
    {
        enum Step : ubyte { look }
        enum float beforeGothik = 12;
        Schedule!Step sequence;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            sequence.after(Step.look, 1.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            const knight = me.owner;
            if (!knight.isPlayer || !me.creatureNearby(gothik, beforeGothik)
                    || me.questStatus(knight, harvesterGift) != QuestProgress.incomplete)
            {
                sequence.after(Step.look, 1.seconds);
                return;
            }
            me.castSpell(ghoulCredit, knight, triggered: true);
            me.despawn(3000);
        }
    }

    /// Shadow's Edge (A Feast of Souls, 24547): only a creature of Icecrown's own is marked, not a player or what one
    /// commands.
    @spell("spell_wrath_item_unsated_craving") @spellIds(71_168)
    struct UnsatedCraving
    {
        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (!e.by.isCreature || it.playerControlled(e.by) || it.hasAura(e.by, shadowsFate))
                it.refuse();
        }
    }

    /// Shadow's Fate: as its bearer dies, the axe's wielder feasts on its soul.
    @spell("spell_wrath_item_shadows_fate") @spellIds(shadowsFate)
    struct ShadowsFate
    {
        void on(ref SpellContext it, const ref AuraEnded e)
        {
            if (e.effect == 0 && e.caster.isPlayer && it.health(e.target) == 0)
                it.castSpell(e.caster, soulFeast, e.caster);
        }
    }
}
