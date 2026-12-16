/**
 * Pilgrim's Bounty (3.3.5a): the Bountiful Tables and the Turkey Tracker.
 *
 * From the client's Spell.dbc: each spell below, what a Feast On uses up (its value: a serving's aura), what a serving
 * lets its chair do (its value: a "Can Eat" aura, which Feast On needs), and five stacks of each helping. From
 * TrinityCore 3.3.5's world data and scripts: which chair serves what, the plates' seats, and that all five helpings at
 * five stacks are The Spirit of Sharing, the credit of "Sharing a Bountiful Feast" (14064, 14065).
 *
 * - A table's five chairs each serve one food, without end. A player in a chair eats what its chair has (`Feast On`),
 *   and passes the chair's own food to another chair of the table: a serving there, which lasts five minutes.
 * - Food passed at a player, not its chair, is thrown at it (the food fight), and lands before it all the same.
 */
module dmangos.content.holidays_pilgrimsbounty;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint table = 32_823, spiritOfSharing = 61_849, eatVisual = 61_826;
    private enum ubyte playerSeat = 0, plateHolderSeat = 6, chairs = 5;
    private enum uint fullHelping = 5;

    /// A food of the table: its chair, and each spell about it.
    private struct Food
    {
        uint chair;
        uint server;   /// the chair's own: its food never runs out
        uint serving;  /// passed to a chair: one helping a stack
        uint canEat;   /// on a chair with any of either
        uint plated;   /// what lies on the chair's plate
        uint feast;    /// the rider's button
        uint helpings; /// on the player who ate
        uint wellFed;  /// after five of them
        uint pass;     /// the rider's button
        uint passed;   /// on the player who passed (its achievement)
        uint toPlate;  /// the food flying to a plate
        uint toPlayer; /// or at somebody
    }

    private immutable Food[chairs] foods = [
        // Turkey, cranberries, stuffing, sweet potatoes, pie
        Food(34_812, 61_796, 61_807, 61_801, 61_835, 61_784, 61_842, 65_414, 66_250, 66_373, 61_822, 61_928),
        Food(34_823, 61_793, 61_804, 61_798, 61_833, 61_785, 61_841, 65_412, 66_261, 66_372, 61_821, 61_925),
        Food(34_819, 61_795, 61_806, 61_800, 61_836, 61_788, 61_843, 65_416, 66_259, 66_375, 61_823, 61_927),
        Food(34_824, 61_797, 61_808, 61_802, 61_837, 61_786, 61_844, 65_410, 66_262, 66_376, 61_824, 61_929),
        Food(34_822, 61_794, 61_805, 61_799, 61_838, 61_787, 61_845, 65_415, 66_260, 66_374, 61_825, 61_926),
    ];

    /// The food one of whose spells (`which`) is `spell`; null if none.
    private immutable(Food)* foodOf(string[] which)(uint spell) pure nothrow @nogc @trusted
    {
        foreach (ref food; foods)
            static foreach (name; which)
                if (__traits(getMember, food, name) == spell)
                    return &food;
        return null;
    }

    /// The table `who` sits at, as a chair or in one; none if it does not.
    private EntityRef tableOf(ref SpellContext it, EntityRef who)
    {
        auto at = it.vehicleOf(who);
        if (who.isPlayer)
            at = at ? it.vehicleOf(at) : at;
        return at && at.entry == table ? at : EntityRef.init;
    }

    /// The plate before `chair`; none if there is none yet.
    private EntityRef plateOf(ref SpellContext it, EntityRef chair)
    {
        const at = tableOf(it, chair);
        const holder = at ? it.passengerIn(at, plateHolderSeat) : at;
        if (holder)
            foreach (ubyte seat; 0 .. chairs)
                if (it.passengerIn(at, seat) == chair)
                    return it.passengerIn(holder, seat);
        return EntityRef.init;
    }

    /// A table: once its chairs stand about it, each serves its food.
    @creature("npc_wrath_bountiful_table")
    struct BountifulTable
    {
        // own timers: it fights nobody.
        enum Step : ubyte { serve }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e) { steps.after(Step.serve, 3.seconds); }

        void on(ref CreatureContext me, Step step)
        {
            size_t serving;
            foreach (ubyte seat; 0 .. chairs)
            {
                const chair = me.passengerIn(me.self, seat);
                if (!chair)
                    continue;
                foreach (ref food; foods)
                    if (food.chair == chair.entry)
                    {
                        if (!me.hasAura(chair, food.server))
                            me.castAs(chair, food.server, chair, triggered: true);
                        serving++;
                    }
            }
            if (serving < chairs) // one not seated yet
                steps.after(Step.serve, 3.seconds);
        }
    }

    /// Food before a chair, its own or a serving: it can be eaten, and lies on the plate, until the last is gone.
    @spell("spell_wrath_bounty_serving")
    @spellIds(61_793, 61_794, 61_795, 61_796, 61_797, 61_804, 61_805, 61_806, 61_807, 61_808)
    struct FoodServed
    {
        void on(ref SpellContext it, const ref AuraApplied e)
        {
            const food = foodOf!(["server", "serving"])(it.spellId);
            it.castSpell(e.target, food.canEat, e.target);
            if (const plate = plateOf(it, e.target))
                it.castSpell(e.target, food.plated, plate);
        }

        void on(ref SpellContext it, const ref AuraEnded e)
        {
            const food = foodOf!(["server", "serving"])(it.spellId);
            if (it.hasAura(e.target, it.spellId == food.server ? food.serving : food.server))
                return;
            it.removeAura(e.target, food.canEat);
            if (const plate = plateOf(it, e.target))
                it.removeAura(plate, food.plated);
        }
    }

    /// Feast On: a helping for the player in the chair, off a serving if one was passed here. Five helpings of a food
    /// are its Well Fed; five of each, The Spirit of Sharing.
    @spell("spell_wrath_bounty_feast_on") @spellIds(61_784, 61_785, 61_786, 61_787, 61_788)
    struct FeastOn
    {
        /// (The aura the spell asks of its caster: a chair with that food before it.)
        void on(ref SpellContext it, const ref CastChecked e)
        {
            if (!it.hasAura(e.caster, foodOf!(["feast"])(it.spellId).canEat))
                it.refuse();
        }

        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            const food = foodOf!(["feast"])(it.spellId);
            const eater = it.passengerIn(e.caster, playerSeat);
            if (!eater.isPlayer)
                return;
            it.castSpell(eater, eatVisual, eater);
            it.castSpell(e.caster, food.helpings, eater);
            if (const left = it.auraStacks(e.caster, food.serving))
            {
                if (left > 1)
                    it.setAuraStacks(e.caster, food.serving, left - 1);
                else
                    it.removeAura(e.caster, food.serving);
            }
            if (it.auraStacks(eater, food.helpings) >= fullHelping)
                it.castSpell(eater, food.wellFed, eater);
            foreach (ref each; foods)
                if (it.auraStacks(eater, each.helpings) < fullHelping)
                    return;
            it.castSpell(eater, spiritOfSharing, eater);
            foreach (ref each; foods)
                it.removeAura(eater, each.helpings);
        }
    }

    /// Pass The Turkey and its kin: to another chair of the table, or thrown at the player in it.
    @spell("spell_wrath_bounty_pass") @spellIds(66_250, 66_259, 66_260, 66_261, 66_262)
    struct PassTheFood
    {
        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            const food = foodOf!(["pass"])(it.spellId);
            const giver = it.passengerIn(e.caster, playerSeat);
            const chair = e.target.isPlayer ? it.vehicleOf(e.target) : e.target;
            const at = tableOf(it, e.caster);
            if (!giver || !at || !chair || chair == e.caster || tableOf(it, chair) != at)
                return;
            const plate = plateOf(it, chair);
            if (!plate)
                return;
            it.castSpell(giver, food.passed, giver);
            if (e.target.isPlayer)
                it.castSpell(giver, food.toPlayer, e.target);
            else
                it.castSpell(giver, food.toPlate, plate);
            it.castSpell(e.caster, food.serving, chair);
        }
    }

    /// Turkey Tracker: forty Wild Turkeys, each within thirty seconds of the last ("The Turkinator").
    @spell("spell_wrath_turkey_tracker") @spellIds(62_014)
    struct TurkeyTracker
    {
        enum uint counted = 62_015, triumph = 62_021, triumphant = 40;
        // Turkey Hunter!, Turkey Domination!, Turkey Slaughter!, TURKEY TRIUMPH!
        private static immutable uint[4] lines = [33_163, 33_164, 33_165, 33_167];

        void on(ref SpellContext it, const ref EffectHit e)
        {
            if (e.effect != 1)
                return;
            it.consume();
            const killed = it.auraStacks(e.target, it.spellId);
            if (!killed || killed % 10 || killed > triumphant || it.hasAura(e.target, triumph))
                return;
            it.sayBroadcast(e.caster, lines[killed / 10 - 1], e.target);
            it.castSpell(e.target, counted, e.target);
            if (killed < triumphant)
                return;
            it.castSpell(e.target, triumph, e.target);
            it.removeAura(e.target, it.spellId);
        }
    }

    unittest
    {
        assert(foodOf!(["feast"])(61_787).chair == 34_822 && foodOf!(["server", "serving"])(61_808).canEat == 61_802);
        assert(foodOf!(["pass"])(61_787) is null);
    }
}
