/**
 * What a pet knows and how it comes to know it, mixed into `dmangos.world.creatures.pethandlers.Pets`: taught and
 * untrained by its trainer (1.12, 2.4.3); on 3.3.5a, which has neither training nor loyalty:
 * $(UL
 * $(LI Its family's abilities by its level, each at its highest rank there: the spells `SkillLineAbility.dbc` gives a pet
 *   with its family's two skill lines (a wolf's Bite, Furious Howl, Growl and Cower; an imp's Firebolt and Blood Pact),
 *   by their spell levels (`learnAbilitiesByLevel`). One learned anew casts by itself only if the rank before did.)
 * $(LI A beast's talents: a point at level 20 and one each four levels after, and what its hunter's Beast Mastery adds
 *   (aura 145), spent in the tree of its family's kind (`CreatureFamily.dbc`'s Ferocity, Tenacity or Cunning against
 *   `TalentTab.dbc`'s mask), three points a row. The client is told them by `SMSG_TALENTS_INFO`, and the points left by
 *   the second byte of `UNIT_FIELD_BYTES_1`.)
 * )
 * The points, rows and the free reset are TrinityCore 3.3.5's (`Pet::GetMaxTalentPointsForLevel`,
 * `Player::LearnPetTalent`, `Player::ResetPetTalents`).
 */
module dmangos.world.creatures.petabilities;

import dmangos.clientversion : isWotlk;

/// The talent points a 3.3.5a hunter's pet of `level` has by itself.
uint petTalentPoints(uint level) pure nothrow @nogc @safe
{
    return level >= 20 ? (level - 16) / 4 : 0;
}

unittest
{
    assert(petTalentPoints(19) == 0 && petTalentPoints(20) == 1 && petTalentPoints(23) == 1 && petTalentPoints(80) == 16);
}

/// See the module documentation.
mixin template PetAbilities()
{
    import dmangos.world.core.money : Copper;

    /// The pet out learns (or forgets) `spell` (a game master's doing); its bar is sent again and it is saved.
    package(dmangos.world) void learnsSpell(uint spell, bool learns)
    {
        auto state = petState();
        const info = env.worldData.spells.spell(spell);
        if (state is null || info is null)
            return;
        if (learns)
            state.learn(spell, info.isPassive, isAutocastable(*info));
        else
            state.unlearn(spell);
        sendSpells();
        write(PetSlot.current);
    }

    /**
     * What untraining the pet costs: 10 silver the first time (or a day after the last), then 50 silver, then
     * a gold, then a gold more each time, at most 10 gold.
     */
    private uint untrainCost()
    {
        auto state = petState();
        if (state is null)
            return 0;
        enum uint silver = 100, gold = 10_000;
        const days = (env.unixTime - state.resetTime) / 86_400;
        if (state.resetCost < 10 * silver || days > 0)
            return 10 * silver;
        if (state.resetCost < 50 * silver)
            return 50 * silver;
        if (state.resetCost < gold)
            return gold;
        return state.resetCost + gold > 10 * gold ? 10 * gold : state.resetCost + gold;
    }

    /// Whether a pet trainer would untrain the pet: a hunter's, knowing more than one spell.
    package(dmangos.world) bool mayUntrain()
    {
        auto state = petState();
        static if (isWotlk)
            return talentsOf(state).length > 0;
        else
        return state !is null && state.type == PetType.hunter && state.spells.length > 1;
    }

    /// The pet trainer offers to untrain the pet: `SMSG_PET_UNLEARN_CONFIRM` with its cost.
    package(dmangos.world) void offerUntrain()
    {
        if (!mayUntrain())
            return;
        static if (isWotlk) // (free, and at once: TrinityCore 3.3.5 `Player::ResetPetTalents`)
            return forgetTalents();
        else
            me.deliver(petUnlearnConfirm(pet_.guid, untrainCost()));
    }

    /**
     * The player has the pet untrained: for its cost, the pet forgets the spells it was taught (its passive
     * ones stay), and its training points are its level times its loyalty level less one.
     */
    @Handles(Opcode.CMSG_PET_UNLEARN, WorldState.inWorld)
    void handlePetUnlearn(const ClientGuid request)
    {
        import dmangos.world.character.inventory : BuyResult;

        auto pet = ownNamed(request.guid);
        if (pet is null || !mayUntrain())
            return;
        const cost = Copper(untrainCost());
        if (!me.state.canAfford(cost))
            return me.bags.sendBuyError(BuyResult.notEnoughMoney, null, 0);
        auto state = petState();
        foreach (s; state.spells.dup)
            if (const info = env.worldData.spells.spell(s.spell))
                if (!info.isPassive)
                    state.unlearn(s.spell);
        state.trainingPoints = cast(int)(pet.values.level * (state.loyalty > 0 ? state.loyalty - 1 : 0));
        static if (!isWotlk) // (3.3.5a has no training points)

            pet.values.set!UNIT_TRAINING_POINTS(shownTrainingPoints(state));
        me.map.flushObjectChanges(pet);
        state.resetCost = cost.amount;
        state.resetTime = env.unixTime;
        me.state.pay(cost);
        me.flushPlayerChanges();
        sendSpells();
        write(PetSlot.current);
    }

    static if (isWotlk)
    {
        import dmangos.protocol.pet : ClientPetLearnPreviewTalents, ClientPetLearnTalent;
        import dmangos.protocol.spell : petTalentsInfo, TalentRank;
        import dmangos.world.data.clientdata : maxTalentRank, TalentEntry;

        /// Teaches `creature` its family's abilities up to `level`, each at its highest rank, and takes higher ones.
        private void learnAbilitiesByLevel(Creature creature, uint level)
        {
            enum ubyte withItsSkill = 2; // (`SkillLineAbility.dbc`: learned on getting the skill)
            auto state = creature.petData;
            const family = env.clientData.creatureFamilies.lookup(creature.template_.family);
            if (family is null)
                return;
            static struct Ability { const(SpellInfo)* best; bool listed; }
            Ability[uint] chains;
            uint[] order;
            foreach (skill; family.skillLines)
                if (skill)
                    foreach (ability; env.clientData.abilitiesForSkill(skill))
                    {
                        const spell = env.worldData.spells.spell(ability.spellId);
                        if (ability.learnOnGetSkill != withItsSkill || spell is null || !spell.spellLevel || spell.isPassive)
                            continue;
                        const first = firstRankOf(spell.id);
                        auto chain = &chains.require(first);
                        if (!chain.listed)
                            order ~= first;
                        chain.listed = true;
                        if (spell.spellLevel <= level && (chain.best is null || spell.spellLevel > chain.best.spellLevel))
                            chain.best = spell;
                    }
            foreach (first; order)
            {
                const best = chains[first].best;
                uint known;
                foreach (s; state.spells)
                    if (firstRankOf(s.spell) == first)
                        known = s.spell;
                if (best is null && known)
                    state.unlearn(known);
                else if (best !is null && known != best.id)
                    state.learn(best.id, best.isPassive, isAutocastable(*best), known, known ? No.off : Yes.off);
            }
        }

        /// A talent the pet has, and its rank (0 the first).
        private static struct PetTalent { const(TalentEntry)* talent; ubyte rank; }

        /// Whether the pet's kind has `talent` in its tree.
        private bool ofItsKind(const(TalentEntry)* talent)
        {
            const tab = talent is null ? null : env.clientData.talentTabs.lookup(talent.talentTab);
            const family = env.clientData.creatureFamilies.lookup(pet_.template_.family);
            return tab !is null && family !is null && family.petTalentType >= 0
                && (tab.petTalentMask & 1u << family.petTalentType) != 0;
        }

        /// The talents the pet `state` is of has.
        private PetTalent[] talentsOf(const PetState state)
        {
            PetTalent[] found;
            if (state is null || pet_ is null || state.type != PetType.hunter)
                return found;
            foreach (ref talent; env.clientData.talents.rows)
                if (ofItsKind(&talent))
                    foreach_reverse (ubyte rank; 0 .. maxTalentRank)
                        if (talent.rankId[rank] && state.knows(talent.rankId[rank]))
                        {
                            found ~= PetTalent(&talent, rank);
                            break;
                        }
            return found;
        }

        /// The points the pet has in all, by its level and its owner's talents.
        private uint talentPoints()
        {
            import dmangos.world.creatures.petabilities : petTalentPoints;
            import dmangos.world.spells.auras : AuraType;

            return petTalentPoints(pet_.values.level) + me.state.auras.total(AuraType.modPetTalentPoints);
        }

        private static uint spentOn(const(PetTalent)[] talents)
        {
            uint spent;
            foreach (t; talents)
                spent += t.rank + 1;
            return spent;
        }

        /// The client told the beast's talents and the points left; more spent than it has now, and all are forgotten.
        package(dmangos.world) void showTalentPoints()
        {
            auto state = petState();
            if (state is null || state.type != PetType.hunter)
                return;
            const talents = talentsOf(state);
            const spent = spentOn(talents), points = talentPoints();
            if (spent > points)
                return forgetTalents();
            pet_.values.setPetTalentPoints(cast(ubyte)(points - spent));
            me.map.flushObjectChanges(pet_);
            TalentRank[] ranks;
            foreach (t; talents)
                ranks ~= TalentRank(t.talent.talentId, t.rank);
            me.deliver(petTalentsInfo(points - spent, ranks));
        }

        /// The beast forgets its talents; its points are free again.
        private void forgetTalents()
        {
            auto state = petState();
            foreach (t; talentsOf(state))
                state.unlearn(t.talent.rankId[t.rank]);
            talentsChanged();
        }

        private void talentsChanged()
        {
            me.petAuras.refreshPassives(pet_);
            showPetStats(pet_, full: false);
            sendSpells();
            write(PetSlot.current);
        }

        /// The player spends the beast's points on rank `rank` (0 the first) of talent `id`; whether it learned it.
        private bool learnTalent(ulong pet, uint id, uint rank)
        {
            enum uint pointsPerRow = 3;
            auto state = petState();
            const talent = env.clientData.talents.lookup(id);
            if (ownNamed(pet) is null || state is null || state.type != PetType.hunter || rank >= pointsPerRow
                    || talent is null || !ofItsKind(talent))
                return false;
            const talents = talentsOf(state);
            uint ranksKnown, inTree;
            bool needed = talent.dependsOn == 0;
            foreach (t; talents)
            {
                if (t.talent.talentId == id)
                    ranksKnown = t.rank + 1;
                if (t.talent.talentId == talent.dependsOn && t.rank >= talent.dependsOnRank)
                    needed = true;
                inTree += t.rank + 1;
            }
            const spell = env.worldData.spells.spell(talent.rankId[rank]);
            if (spell is null || rank + 1 <= ranksKnown || !needed || inTree < talent.row * pointsPerRow
                    || spentOn(talents) + rank + 1 - ranksKnown > talentPoints())
                return false;
            state.learn(spell.id, spell.isPassive, isAutocastable(*spell), ranksKnown ? talent.rankId[ranksKnown - 1] : 0,
                Yes.off);
            return true;
        }

        /// `CMSG_PET_LEARN_TALENT`
        @Handles(Opcode.CMSG_PET_LEARN_TALENT, WorldState.inWorld)
        void handlePetLearnTalent(const ClientPetLearnTalent request)
        {
            if (learnTalent(request.pet, request.talent.talentId, request.talent.rank))
                talentsChanged();
            else
                showTalentPoints();
        }

        /// `CMSG_LEARN_PREVIEW_TALENTS_PET`: the ranks chosen in the pet frame's preview, in turn.
        @Handles(Opcode.CMSG_LEARN_PREVIEW_TALENTS_PET, WorldState.inWorld)
        void handlePetLearnPreviewTalents(const ClientPetLearnPreviewTalents request)
        {
            import dmangos.protocol.spell : maxPreviewRanks;

            if (request.talents.length > maxPreviewRanks)
                return; // (each one searches the talents: a packet of thousands would hold the world up)
            bool learned;
            foreach (t; request.talents)
                learned |= learnTalent(request.pet, t.talentId, t.rank);
            if (learned)
                talentsChanged();
            else
                showTalentPoints();
        }
    }
}
