/**
 * Quests for players: the quest packets, who may take and turn in what, the quest log, kill and
 * item credit and rewards, mixed into `dmangos.world.character.Character`.
 *
 * Quest givers show what they have for the player (`SMSG_QUESTGIVER_STATUS`), list their quests in
 * their gossip, and give them (details, accept). The quest log is the player's 20
 * `PLAYER_QUEST_LOG_*` slots: the quest, its kill counters and its state. Kills of the creatures a
 * quest asks for count (for the group near the kill too); the items it asks for count as the
 * player carries them; a quest whose objectives are met is complete, and its ender takes it back:
 * the items it asked for, then its experience, money, items (one chosen) and spell. Progress is
 * saved in `character_queststatus`.
 *
 * Not yet: quests from game objects and items, sharing with the group, timed quests' failing,
 * exploration and event objectives, reputation rewards and requirements, `questgiver_greeting`.
 */
module dmangos.world.character.questhandlers;

import std.typecons : Flag, No, Yes;


import dmangos.world.core.money : Copper;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.world.character.achievements : AchievementMark, CriteriaType;
import dmangos.world.character.taxihandlers : Taxi;
import dmangos.protocol.quest : ClientQuestPoiQuery, questPoiResponse, questPushResult, questsCompleted;
import dmangos.protocol.spell : talentsInfo;
import dmangos.world.combat.honor : Honor, HonorType;
import dmangos.world.core.defines : deathKnight;
import dmangos.world.data.database : MailItem;
import std.algorithm.searching : canFind;

/// A quest giver as the dialogs need it: a creature's or a game object's guid and quests.
struct QuestGiver
{
    ulong guid;
    const(uint)[] starts, ends;
    uint itemEntry;          /// an item in the bags that begins a quest (`startquest`); 0 otherwise
}

/// See the module documentation.
final class QuestLog
{
    import dmangos.world.character.itemhandlers : Bags;
    import dmangos.world.instances.battlefield : Battlefield;
    import dmangos.world.character.exploration : Explorer;
    import dmangos.world.gm.actions : GmActions;
    import dmangos.world.character.homebind : Homebind;
    import dmangos.world.creatures.npchandlers : NpcServices;
    import dmangos.world.objects.gameobjecthandlers : ObjectUse;
    import dmangos.world.character.reputationhandlers : Reputations;
    import dmangos.world.spells.spellhandlers : Spells;
    import dmangos.world.social.tradehandlers : Trading;
    import dmangos.world.character.roles : peer, PlayerSelf;
    import dmangos.protocol.npc : ServerGossipComplete;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.character.player : DeathState;
    import dmangos.protocol.packet : ClientGuid;
    import dmangos.protocol.npc : ClientNpcGuid;
    import dmangos.world.character : Character;
    import dmangos.scripting.registry : ScriptRuntime;
    import dmangos.world.character : PlayerDirectory;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.core.scriptworld : ScriptWorld;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.social.group : Groups;
    import dmangos.world.social.grouprelay : GroupRelay;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.bytes;

    private PlayerSelf me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        Bags bags;
        Battlefield battlefield;
        Explorer explorer;
        GmActions gmActions;
        Homebind homebind;
        NpcServices npcs;
        ObjectUse objects;
        Reputations reputations;
        Spells spells;
        Trading trading;
    }

    // What it uses of the world, handed at construction.
    private WorldContext context;
    private WorldEnvironment env;
    private GroupRelay groupRelay;
    private Groups groups;
    private PlayerDirectory players;
    private ScriptWorld scripting;
    private ScriptRuntime scripts;

    ///
    private Honor honor; /// 2.4.3's titles a quest gives

    this(Character me,
         WorldContext context,
         WorldEnvironment env,
         GroupRelay groupRelay,
         Groups groups,
         PlayerDirectory players,
         ScriptWorld scripting,
         ScriptRuntime scripts,
         Honor honor)
    {
        this.honor = honor;
        this.me = me;
        this.character = me;
        this.context = context;
        this.env = env;
        this.groupRelay = groupRelay;
        this.groups = groups;
        this.players = players;
        this.scripting = scripting;
        this.scripts = scripts;
    }

    import dmangos.world.character.questhandlers : QuestGiver;
    import dmangos.protocol.quest : ClientQuestId, ClientQuestLogRemoveQuest, ClientQuestLogSwapQuest,
        ClientQuestPushResult, ClientQuestgiverChooseReward, ClientQuestgiverQuest;
    import dmangos.world.core.money : Copper;
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.cluster.protocol : PartyQuest;
    import dmangos.log : info;
    import dmangos.world.creatures.creature : Npc;
    import dmangos.world.core.defines : nullBag, nullSlot;
    import dmangos.world.character.inventory : InventoryResult, ItemPosCount;
    import dmangos.protocol.opcodes;
    import dmangos.world.session.packets : GossipQuestItem;
    import dmangos.protocol.quest;
    import dmangos.world.character.quests;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.protocol.updatefields;

package(dmangos.world):
    package(dmangos.world) GossipQuestItem[] questMenu; // what the last quest giver offered

    // -----------------------------------------------------------------------
    // The status and the log
    // -----------------------------------------------------------------------

    /// The state of quest `id` for this player; `none` if it never took it.
    package(dmangos.world) QuestState questState(uint id)
    {
        if (auto q = id in me.state.questStatus)
            return q.status == QuestState.complete && q.rewarded && lastYears(*q) && questSlot(id) == maxQuestLogSize
                ? QuestState.none : q.status;
        return QuestState.none;
    }

    /// Whether quest `id` is not in hand: never taken, or failed (its giver offers it again, without abandoning it).
    private bool mayTake(uint id)
    {
        const state = questState(id);
        return state == QuestState.none || state == QuestState.failed;
    }

    /// Whether the log has room for `quest`: its own line (it failed), or a free one.
    private bool hasSlotFor(const ref Quest quest)
    {
        return questSlot(quest.id) < maxQuestLogSize || questSlot(0) < maxQuestLogSize;
    }

    /// Whether this player has turned quest `id` in.
    bool questRewarded(uint id)
    {
        if (auto q = id in me.state.questStatus)
            return q.rewarded && !lastYears(*q);
        return false;
    }

    /// 3.3.5a: whether `q`, turned in, is a holiday's and was done at another year's (`festivalYear`, in its timer).
    private bool lastYears(const ref QuestStatus q)
    {
        return isWotlk && holidayQuest(q.quest) && q.timer != festivalYear(env.unixTime);
    }

    /// 3.3.5a: whether quest `id` is a yearly event's, done once a year; not a daily or a repeatable one.
    private bool holidayQuest(uint id)
    {
        enum uint year = 525_600; // (minutes)
        const events = id in env.worldData.questGameEvents;
        const quest = events is null ? null : env.worldData.quests.quest(id);
        if (quest is null || quest.daily || quest.weekly || quest.repeatable)
            return false;
        foreach (e; *events)
            if (const event = e in context.calendar.gameEvents.events)
                if (event.occurence == year)
                    return true;
        return false;
    }

    /// The quest log slot holding `id`; `maxQuestLogSize` if none (0: a free slot).
    package(dmangos.world) uint questSlot(uint id)
    {
        foreach (slot; 0 .. maxQuestLogSize)
            if (me.state.values[questLogField(slot, questSlotQuest)] == id)
                return slot;
        return maxQuestLogSize;
    }

    /// Puts quest `id` in log slot `slot`, its counters and state cleared, with its timer.
    package(dmangos.world) void setSlot(uint slot, uint id, uint timer = 0)
    {
        foreach (word; 0 .. questLogStride)
            me.state.values.setSlot(questLogField(slot, word), 0);
        me.state.values.setSlot(questLogField(slot, questSlotQuest), id);
        me.state.values.setSlot(questLogField(slot, questSlotTimer), timer);
    }

    /// Sets an objective's count in a log slot (`questCounterBits` each).
    void setSlotCounter(uint slot, uint counter, uint count)
    {
        import dmangos.world.character.quests : questCounterShift, questCounterWord;

        enum uint mask = (1u << questCounterBits) - 1;
        const index = questLogField(slot, questCounterWord(counter)), shift = questCounterShift(counter);
        uint value = me.state.values[index];
        value &= ~(mask << shift);
        value |= (count & mask) << shift;
        me.state.values.setSlot(index, value);
    }

    /// A log slot's state: its complete (1) and failed (2) bits.
    void setSlotState(uint slot, uint state, bool on)
    {
        const index = questLogField(slot, questSlotState);
        const value = me.state.values[index];
        const bits = state << questStateShift;
        me.state.values.setSlot(index, on ? value | bits : value & ~bits);
    }

    /**
     * A different player directly helped this one (a heal, a helpful aura). A quest under way whose rule watches for
     * that (`QuestRule.aidWatcher`: Eris Havenfire's rescue, which the priest must do alone) has its creature near
     * told, and its script decides.
     */
    package(dmangos.world) void outsideQuestAid(ulong helper)
    {
        import dmangos.scripting.api : EntityRef;

        if (helper == me.state.guid || !EntityRef(helper).isPlayer)
            return;
        foreach (rule; scripts.questRules)
        {
            if (!rule.aidWatcher || questState(rule.quest) != QuestState.incomplete)
                continue;
            foreach (object; me.map.objectsNear(me.state.position, 100))
            {
                const ref_ = EntityRef(object.guid);
                if (ref_.isCreature && ref_.entry == rule.aidWatcher)
                {
                    scripting.signalCreature(me.map, EntityRef(me.state.guid), ref_, rule.aidSignal, 0);
                    break;
                }
            }
        }
    }

    /// The status of `id`, made if there is none.
    package(dmangos.world) ref QuestStatus statusOf(uint id)
    {
        return me.state.questStatus.require(id, QuestStatus(id));
    }

    /// `_SaveQuestStatus`: the quests whose progress changed.
    package(dmangos.world) void save()
    {
        QuestStatus[] changed;
        foreach (ref q; me.state.questStatus)
            if (q.changed)
            {
                changed ~= q;
                q.changed = false;
            }
        if (changed.length)
            env.worldDatabase.saveQuestStatus(me.state.lowGuid, changed);
    }

    // -----------------------------------------------------------------------
    // Who may take what
    // -----------------------------------------------------------------------

    bool satisfyClassRaceLevel(const ref Quest quest, bool levelToo)
    {
        if (quest.requiredClasses && !(quest.requiredClasses & (1u << (me.state.classId - 1))))
            return false;
        if (quest.requiredRaces && !(quest.requiredRaces & (1u << (me.state.race - 1))))
            return false;
        if (levelToo && (me.state.level < quest.minLevel || me.state.level > quest.maxLevel))
            return false;
        if (quest.requiredSkill && me.state.skillValue(quest.requiredSkill)[0] < quest.requiredSkillValue)
            return false;
        if (quest.requiredCondition && !npcs.conditionMet(quest.requiredCondition))
            return false;
        return true;
    }

    /// Whether quest `id` is taken and not yet turned in (CMaNGOS `IsCurrentQuest`).
    bool isCurrent(uint id)
    {
        const state = questState(id);
        return state == QuestState.incomplete || (state == QuestState.complete && !questRewarded(id));
    }

    /**
     * One of the quests before it done (positive) or taken (negative) (CMaNGOS
     * `Player::SatisfyQuestPreviousQuest`). A quest before it in an exclusive group of its own kind, "each of
     * all" (a negative `ExclusiveGroup`), counts only with every other quest of the group done (or taken)
     * too, unless the quest asked for comes after another branch (its `PrevQuestId` is not where the group leads).
     */
    bool satisfyPrevious(const ref Quest quest)
    {
        if (quest.prevQuests.length == 0)
            return true;
        static if (isWotlk)
        {
            // 3.3.5a's data (TrinityCore's) has in `prevQuestId` the one quest that must come first, whatever others lead here.
            const first = quest.prevQuestId < 0 ? -quest.prevQuestId : quest.prevQuestId;
            if (first && env.worldData.quests.quest(first) !is null)
            {
                if (!(quest.prevQuestId > 0 ? questRewarded(first) : isCurrent(first)))
                    return false;
                if (quest.prevQuests.length == 1)
                    return true;
            }
            bool othersLead;
            foreach (prev; quest.prevQuests)
                othersLead |= leadsByItsNext(prev, quest.id);
            if (!othersLead)
                return true;
        }
        foreach (prev; quest.prevQuests)
        {
            static if (isWotlk)
                if (!leadsByItsNext(prev, quest.id))
                    continue;
            const prevId = prev < 0 ? -prev : prev;
            const prevQuest = env.worldData.quests.quest(prevId);
            if (prevQuest is null)
                continue;
            const met = prev > 0 ? questRewarded(prevId) : isCurrent(prevId);
            if (!met)
                continue;
            if (prevQuest.exclusiveGroup >= 0)
                return true; // none, or one of all
            const leadsTo = prev > 0 ? quest.prevQuestId : (quest.prevQuestId < 0 ? -quest.prevQuestId : quest.prevQuestId);
            if (quest.prevQuestId != 0 && prevQuest.nextQuestId != leadsTo)
                return true; // a branch the group does not hold back
            foreach (other; env.worldData.quests.exclusiveGroups.get(prevQuest.exclusiveGroup, null))
                if (other != prevId && !(prev > 0 ? questRewarded(other) : isCurrent(other)))
                    return false;
            return true;
        }
        return false;
    }

    /// Whether `prev` (of a quest's `prevQuests`) itself names `quest` as the next.
    private bool leadsByItsNext(int prev, uint quest)
    {
        const before = env.worldData.quests.quest(prev < 0 ? -prev : prev);
        return before !is null && (before.nextQuestId < 0 ? -before.nextQuestId : before.nextQuestId) == quest;
    }

    /**
     * 3.3.5a: a quest that only leads the way to another is offered no more once that one is taken or done, or cannot be had
     * (but for its level); and the other waits while one that leads to it is in the log.
     */
    bool satisfyLeadIns(const ref Quest quest)
    {
        static if (isWotlk)
        {
            foreach (lead; quest.leadIns)
                if (questState(lead) != QuestState.none && !questRewarded(lead))
                    return false;
            if (quest.leadsTo)
                if (const target = env.worldData.quests.quest(quest.leadsTo))
                    return satisfyStatus(*target) && satisfyExclusiveGroup(*target) && satisfyPrevious(*target)
                        && satisfyClassRaceLevel(*target, levelToo: false) && satisfyLeadIns(*target)
                        && reputations.satisfyQuestReputation(*target);
        }
        return true;
    }

    /// None of its exclusive group taken or (unless repeatable) done.
    bool satisfyExclusiveGroup(const ref Quest quest)
    {
        if (quest.exclusiveGroup <= 0)
            return true;
        foreach (other; env.worldData.quests.exclusiveGroups.get(quest.exclusiveGroup, null))
        {
            if (other == quest.id)
                continue;
            const otherQuest = env.worldData.quests.quest(other);
            if (otherQuest is null)
                continue;
            if (questState(other) != QuestState.none || (!otherQuest.repeatable && questRewarded(other)))
                return false;
        }
        return true;
    }

    /// Not taken, and not done unless repeatable (2.4.3: a daily, not done today and under the day's 25).
    bool satisfyStatus(const ref Quest quest)
    {
        if (quest.daily)
            return mayTake(quest.id) && !doneToday(quest.id) && dailiesToday() < maxDailyQuests;
        if (quest.weekly)
            return mayTake(quest.id) && !doneThisWeek(quest.id);
        return mayTake(quest.id) && (quest.repeatable || !questRewarded(quest.id));
    }

    /// 3.3.5a: whether weekly quest `id` was done this week (its week in its status's timer: `weeklyWeek`).
    bool doneThisWeek(uint id)
    {
        import dmangos.world.character.quests : weeklyWeek;

        if (auto q = id in me.state.questStatus)
            return q.rewarded && q.timer == weeklyWeek(env.unixTime);
        return false;
    }

    /// 2.4.3: whether daily quest `id` was done today (its day in its status's timer: `dailyDay`).
    bool doneToday(uint id)
    {
        if (auto q = id in me.state.questStatus)
            return q.rewarded && q.timer == dailyDay(env.unixTime);
        return false;
    }

    /// 2.4.3: the dailies done today.
    uint dailiesToday()
    {
        const today = dailyDay(env.unixTime);
        uint count;
        foreach (ref q; me.state.questStatus)
            if (q.rewarded && q.timer == today)
                ++count;
        return count;
    }

    /// 2.4.3: the dailies done today in `PLAYER_FIELD_DAILY_QUESTS_1` (the client's quest log greys them).
    package(dmangos.world) void showDailies()
    {
        static if (isTbc)
        {
            const today = dailyDay(env.unixTime);
            uint i;
            foreach (ref q; me.state.questStatus)
                if (q.rewarded && q.timer == today && i < maxDailyQuests)
                    me.state.values.set!PLAYER_FIELD_DAILY_QUESTS_1(i++, q.quest);
            for (; i < maxDailyQuests; ++i)
                me.state.values.set!PLAYER_FIELD_DAILY_QUESTS_1(i, 0u);
        }
    }

    /// Whether this player may take `quest` now: every requirement met.
    package(dmangos.world) bool canTake(const ref Quest quest)
    {
        if (auto bg = battlefield.current())
        {
            import dmangos.world.instances.alterac : AlteracRules;
            if (auto rules = cast(AlteracRules) bg.rules)
                if (me.state.guid in bg.members && !rules.airQuestAllowed(quest.id, bg.members[me.state.guid].team))
                    return false;
        }

        return satisfyStatus(quest) && satisfyExclusiveGroup(quest) && satisfyClassRaceLevel(quest, levelToo: true)
            && satisfyPrevious(quest) && satisfyLeadIns(quest) && reputations.satisfyQuestReputation(quest)
            && satisfyQuestTimed(quest)
            && inSeason(quest);
    }

    /// Why `quest` may not be taken (`canTake` says it may not), as the client can say it (`invalidAlreadyOn` ...).
    uint whyNotTaken(const ref Quest quest)
    {
        if (!mayTake(quest.id))
            return invalidAlreadyOn;
        if (!quest.daily && !quest.weekly && !quest.repeatable && questRewarded(quest.id))
            return invalidAlreadyDone;
        if (quest.requiredRaces && !(quest.requiredRaces & (1u << (me.state.race - 1))))
            return invalidWrongRace;
        if (me.state.level < quest.minLevel)
            return invalidLowLevel;
        if (!satisfyQuestTimed(quest))
            return invalidOnlyOneTimed;
        return invalidDontHaveReq;
    }

    /// A quest of game events (`game_event_quest`) is given only while one of them is on.
    bool inSeason(const ref Quest quest)
    {
        const events = quest.id in env.worldData.questGameEvents;
        if (events is null)
            return true;
        foreach (e; *events)
            if (context.calendar.gameEvents.isActive(e))
                return true;
        return false;
    }

    /// One timed quest at a time.
    bool satisfyQuestTimed(const ref Quest quest)
    {
        if (!(quest.specialFlags & specialTimed))
            return true;
        foreach (ref q; me.state.questStatus)
            if (q.status == QuestState.incomplete && q.timer)
                return false;
        return true;
    }

    /// Timed quests: one whose time is up fails.
    package void updateTimed()
    {
        const now = env.unixTime;
        uint[] due;
        foreach (ref q; me.state.questStatus)
            if (q.timer && q.status == QuestState.incomplete && q.timer <= now)
                due ~= q.quest;
        foreach (id; due)
            failQuest(id);
    }

    /// Whether a giver shows `quest` as available: everything but the level, and not far above the player.
    bool canSeeStartQuest(const ref Quest quest)
    {
        enum int highLevelHideDiff = 7; // levels above the player a quest is still shown
        return satisfyClassRaceLevel(quest, levelToo: false) && satisfyExclusiveGroup(quest) && satisfyPrevious(quest)
            && satisfyLeadIns(quest) && reputations.satisfyQuestReputation(quest) && me.state.level + highLevelHideDiff >= quest.minLevel
            && me.state.level <= quest.maxLevel && inSeason(quest);
    }

    /// Whether `quest` is complete: taken, and every objective met (kills, items, money).
    package bool canComplete(uint id, const(QuestStatus)* proposed = null)
    {
        const quest = env.worldData.quests.quest(id);
        if (quest is null)
            return false;
        const status = proposed is null ? questState(id) : proposed.status;
        if (status == QuestState.complete)
            return false;
        if (quest.autoComplete && canTake(*quest))
            return true;
        if (status != QuestState.incomplete)
            return false;
        const q = proposed is null ? id in me.state.questStatus : proposed;
        foreach (i; 0 .. questObjectives)
        {
            if (quest.reqItemCount[i] && q.itemCount[i] < quest.reqItemCount[i])
                return false;
            if (quest.reqCreatureOrGoId[i] && quest.reqCreatureOrGoCount[i] && q.mobCount[i] < quest.reqCreatureOrGoCount[i])
                return false;
        }
        if (q.mobCount[0] < quest.playersToKill)
            return false;
        if ((quest.specialFlags & specialExplorationOrEvent) && !q.explored)
            return false;
        if ((quest.specialFlags & specialTimed) && q.timer == 0)
            return false;
        if (quest.rewOrReqMoney < 0 && !me.state.canAfford(Copper(-quest.rewOrReqMoney)))
            return false;
        if (quest.repObjectiveFaction && me.state.reputation !is null
            && me.state.reputation.standingWith(quest.repObjectiveFaction) < quest.repObjectiveValue)
            return false;
        return true;
    }

    /// Whether `quest` may be turned in: complete (or completing itself), not rewarded, the items carried.
    bool canReward(const ref Quest quest)
    {
        import dmangos.world.instances.alterac : AlteracRules;
        import dmangos.world.instances.alteracassaults : groundQuest;
        if (auto bg = battlefield.current())
            if (auto rules = cast(AlteracRules) bg.rules)
                if (me.state.guid in bg.members && !rules.airQuestAllowed(quest.id, bg.members[me.state.guid].team))
                    return false;
        if (quest.id == groundQuest[0] || quest.id == groundQuest[1])
        {
            auto bg = battlefield.current();
            if (bg is null || me.state.guid !in bg.members)
                return false;
            const side = bg.members[me.state.guid].team;
            auto rules = cast(AlteracRules) bg.rules;
            if (rules is null || groundQuest[side] != quest.id || !rules.groundReady(side))
                return false;
        }
        if (!quest.autoComplete && questState(quest.id) != QuestState.complete)
            return false;
        if (questRewarded(quest.id) && !quest.repeatable && !quest.daily && !quest.weekly)
            return false;
        foreach (i; 0 .. questObjectives)
            if (quest.reqItemCount[i] && me.state.inventory.count(quest.reqItemId[i]) < quest.reqItemCount[i])
                return false;
        return quest.rewOrReqMoney >= 0 || me.state.canAfford(Copper(-quest.rewOrReqMoney));
    }

    // -----------------------------------------------------------------------
    // Quest givers
    // -----------------------------------------------------------------------


    /// A creature as a quest giver.
    package(dmangos.world) QuestGiver giverOf(Npc npc)
    {
        import dmangos.world.creatures.factory : commonEntry;

        const entry = commonEntry(env.worldData, npc);
        return QuestGiver(npc.guid, env.worldData.quests.creatureStarts.get(entry, null),
            env.worldData.quests.creatureEnds.get(entry, null));
    }

    /**
     * The quest giver `guid` this player may talk to: a creature it can interact with that has
     * `npcFlags`, or a game object within reach; false if none.
     */
    package(dmangos.world) bool giverNear(ulong guid, uint npcFlags, out QuestGiver giver)
    {
        import dmangos.world.objects.gameobject : GameObject;

        if (!me.map.questSpawnVisible(me.state, guid))
            return false;
        if (auto npc = npcs.interactable(guid, npcFlags))
        {
            giver = giverOf(npc);
            return true;
        }
        // An item in the bags that begins a quest.
        if (auto item = trading.itemByGuid(guid))
        {
            const proto = item.entry in env.worldData.items;
            if (proto is null || !proto.details.startQuest)
                return false;
            giver = QuestGiver(guid, [proto.details.startQuest], null, item.entry);
            return true;
        }
        auto go = cast(GameObject) me.map.findObject(guid);
        if (go is null || me.transferring || me.state.deathState != DeathState.alive || !objects.withinInteraction(go, 2))
            return false;
        const entry = go.template_.entry;
        giver = QuestGiver(go.guid, env.worldData.quests.gameObjectStarts.get(entry, null),
            env.worldData.quests.gameObjectEnds.get(entry, null));
        return true;
    }

    /// The mark over a quest giver for this player.
    DialogStatus dialogStatus(const QuestGiver giver)
    {
        DialogStatus result = DialogStatus.none;
        foreach (id; giver.ends)
        {
            const quest = env.worldData.quests.quest(id);
            if (quest is null)
                continue;
            const status = questState(id);
            DialogStatus next = DialogStatus.none;
            if (status == QuestState.complete && !questRewarded(id))
                next = quest.repeatable ? DialogStatus.rewardRep : DialogStatus.reward2;
            else if (quest.autoComplete && canTake(*quest))
                next = quest.repeatable ? DialogStatus.rewardRep : DialogStatus.available;
            else if (status == QuestState.incomplete)
                next = DialogStatus.incomplete;
            if (next > result)
                result = next;
        }
        foreach (id; giver.starts)
        {
            const quest = env.worldData.quests.quest(id);
            if (quest is null || !mayTake(id) || !canSeeStartQuest(*quest))
                continue;
            if (!satisfyStatus(*quest))
                continue;
            DialogStatus next;
            if (me.state.level >= quest.minLevel)
            {
                enum uint lowLevelHideDiff = 4; // levels below the player a quest still shows as available
                if (quest.autoComplete)
                    next = DialogStatus.rewardRep;
                else if (quest.daily || quest.weekly) // 2.4.3: a daily's blue "!" (CMaNGOS-tbc `DIALOG_STATUS_AVAILABLE_REP`)
                    next = DialogStatus.availableRep;
                else if (me.state.level <= quest.levelFor(me.state.level) + lowLevelHideDiff)
                    next = DialogStatus.available;
                else
                    next = DialogStatus.chat;
            }
            else
                next = DialogStatus.unavailable;
            if (next > result)
                result = next;
        }
        return result;
    }

    /// The client asks for the mark over a quest giver.
    @Handles(Opcode.CMSG_QUESTGIVER_STATUS_QUERY, WorldState.inWorld)
    void handleQuestgiverStatusQuery(const ClientGuid request)
    {
        QuestGiver giver;
        if (markedGiver(request.guid, giver))
            me.deliver(questgiverStatus(request.guid, cast(uint) dialogStatus(giver)));
    }

    /// The quest giver `guid`, as a mark over it is worked out from; false if it is none or not shown.
    private bool markedGiver(ulong guid, out QuestGiver giver)
    {
        import dmangos.world.objects.gameobject : GameObject;

        if (!me.map.questSpawnVisible(me.state, guid))
            return false;
        if (auto npc = context.npcFor(me.map.findObject(guid)))
            giver = giverOf(npc);
        else if (auto go = cast(GameObject) me.map.findObject(guid))
            giver = QuestGiver(go.guid, env.worldData.quests.gameObjectStarts.get(go.template_.entry, null),
                env.worldData.quests.gameObjectEnds.get(go.template_.entry, null));
        else
            return false;
        return true;
    }

    static if (isTbc)
    /// 2.4.3's and 3.3.5a's client asks for every mark in sight (as it logs in, and as its quests change).
    static if (isWotlk)
    {
        /// 3.3.5a: the map areas of quests in the log (`quest_poi`), 25 at most as the client asks.
        @Handles(Opcode.CMSG_QUEST_POI_QUERY, WorldState.inWorld)
        void handleQuestPoiQuery(const ClientQuestPoiQuery request)
        {
            import std.algorithm.comparison : min;
            import dmangos.world.data.worlddata : QuestPoi;

            enum maxAsked = 25;
            const(QuestPoi)[] poisOf(uint quest)
            {
                const pois = quest in env.worldData.questPois;
                return pois is null ? null : *pois;
            }
            me.deliver(questPoiResponse(
                request.quests[0 .. min($, maxAsked)], &poisOf));
        }

        /// 3.3.5a: every quest the character has handed in (an addon's question).
        @Handles(Opcode.CMSG_QUERY_QUESTS_COMPLETED, WorldState.inWorld)
        void handleQueryQuestsCompleted()
        {
            me.deliver(questsCompleted(me.state.questsRewarded()));
        }
    }

    @Handles(Opcode.CMSG_QUESTGIVER_STATUS_MULTIPLE_QUERY, WorldState.inWorld)
    void handleQuestgiverStatusMultipleQuery()
    {
        import dmangos.protocol.quest : QuestMark, questgiverStatusMultiple;

        QuestMark[] marks;
        foreach (guid; me.map.objectsKnownTo(character))
        {
            QuestGiver giver;
            if (markedGiver(guid, giver) && (giver.starts.length || giver.ends.length))
                marks ~= QuestMark(guid, cast(uint) dialogStatus(giver));
        }
        me.deliver(questgiverStatusMultiple(marks));
    }

    /// The player talks to a quest giver: as gossip hello.
    @Handles(Opcode.CMSG_QUESTGIVER_HELLO, WorldState.inWorld)
    void handleQuestgiverHello(const ClientNpcGuid request)
    {
        npcs.handleGossipHello(request);
    }

    /// The quests the giver takes back or gives, for this player.
    package(dmangos.world) void prepareMenu(const QuestGiver giver)
    {
        questMenu = null;
        foreach (id; giver.ends)
        {
            const quest = env.worldData.quests.quest(id);
            if (quest is null)
                continue;
            const status = questState(id);
            if (status == QuestState.complete && !questRewarded(id))
                questMenu ~= menuItem(*quest, DialogStatus.rewardRep);
            else if (status == QuestState.incomplete)
                questMenu ~= menuItem(*quest, DialogStatus.incomplete);
        }
        foreach (id; giver.starts)
        {
            const quest = env.worldData.quests.quest(id);
            if (quest is null || !canTake(*quest))
                continue;
            questMenu ~= menuItem(*quest, quest.autoComplete ? DialogStatus.rewardRep : DialogStatus.available);
        }
    }

    /// A quest's line in a gossip menu or quest list: its icon, its level for this player, (3.3.5a) its flags and
    /// whether it repeats, its title.
    private GossipQuestItem menuItem(const ref Quest quest, uint icon)
    {
        GossipQuestItem item;
        item.quest = quest.id;
        item.icon = icon;
        item.level = quest.levelFor(me.state.level);
        static if (isWotlk)
        {
            item.flags = quest.questFlags;
            item.repeatable = quest.repeatable;
        }
        item.title = quest.title;
        return item;
    }

    /// Shows the quest menu: one quest opens at once; several are listed.
    package(dmangos.world) void sendPreparedQuest(const QuestGiver giver)
    {
        import dmangos.world.objects : HighGuid, highGuidOf;

        if (questMenu.length == 0)
            return;
        // `questgiver_greeting`: a list of several quests is headed by the giver's own words.
        const greeting = env.worldData.quests.greetingOf(cast(uint)((giver.guid >> 24) & 0xFF_FFFF),
            highGuidOf(giver.guid) == HighGuid.gameObject);
        if (questMenu.length == 1)
        {
            const item = questMenu[0];
            const quest = env.worldData.quests.quest(item.quest);
            if (item.icon == DialogStatus.rewardRep && !questRewarded(item.quest))
                return sendRequestItems(*quest, giver.guid, canReward(*quest), closeOnCancel: true);
            if (item.icon == DialogStatus.incomplete)
                return sendRequestItems(*quest, giver.guid, completable: false, closeOnCancel: true);
            return sendDetails(*quest, giver.guid, activateAccept: true, isOffer: gives(giver, item.quest));
        }
        me.deliver(questgiverQuestList(giver.guid, greeting is null ? "" : greeting.text,
            greeting is null ? 0u : greeting.emoteDelay, greeting is null ? 0u : greeting.emote, questMenu));
    }

    /// Whether `giver` gives the quest.
    static bool gives(const QuestGiver giver, uint id) => giver.starts.canFind(id);
    /// Whether `giver` takes the quest back.
    static bool takesBack(const QuestGiver giver, uint id) => giver.ends.canFind(id);
    /// Whether `giver` gives the quest or takes it back.
    static bool involves(const QuestGiver giver, uint id) => gives(giver, id) || takesBack(giver, id);

    /// An item's display id, for the quest packets' item lists (0 if unknown).
    private uint itemDisplay(uint id)
    {
        const proto = id in env.worldData.items;
        return proto is null ? 0u : proto.displayId;
    }

    /// 2.4.3's and 3.3.5a's: the honor `quest` gives the player: its honorable kills' worth at the player's level.
    private uint honorOf(const ref Quest quest)
    {
        import dmangos.world.combat.honor : killsWorthOfHonor;

        static if (isTbc)
            return quest.rewHonorableKills ? killsWorthOfHonor(quest.rewHonorableKills, me.state.level) : 0;
        else
            return 0;
    }

    /// The experience its window shows (3.3.5a's): what the quest gives at the player's level; none at the cap.
    private uint xpShown(const ref Quest quest)
    {
        return me.state.level < env.settings.maxPlayerLevel ? questXp(quest, me.state.level, env.worldData.questXpTable) : 0;
    }

    /// The money its window shows: 3.3.5a's client shows what it is told, so at the cap what the quest pays there.
    private int moneyShown(const ref Quest quest)
    {
        const atCap = isWotlk && me.state.level >= env.settings.maxPlayerLevel;
        return quest.rewOrReqMoney >= 0 && atCap ? quest.rewOrReqMoney + moneyAddedAtCap(quest) : quest.rewOrReqMoney;
    }

    /// A quest's details, with the accept button if `activateAccept`.
    void sendDetails(const ref Quest quest, ulong giver, bool activateAccept, bool isOffer = false)
    {
        bool autoAccepted;
        static if (isWotlk)
            if (isOffer && (quest.questFlags & questFlagAutoAccept) && canTake(quest))
            {
                autoAccepted = acceptQuestFrom(giver, quest.id, closeGossip: false);
                if (!autoAccepted)
                    return;
            }
        me.deliver(questDetails(quest, giver, activateAccept, &itemDisplay, moneyShown(quest), honorOf(quest),
            xpShown(quest), autoAccepted));
    }

    /// What the ender asks for (or, with nothing to ask for, the reward at once).
    void sendRequestItems(const ref Quest quest, ulong giver, bool completable, bool closeOnCancel)
    {
        if (quest.requestItemsText.length == 0 || (quest.reqItemsCount == 0 && completable))
            return sendOfferReward(quest, giver, enableNext: true);
        me.deliver(questRequestItems(quest, giver, completable, closeOnCancel, &itemDisplay));
    }

    /// The reward the ender offers.
    void sendOfferReward(const ref Quest quest, ulong giver, bool enableNext)
    {
        me.deliver(questOfferReward(quest, giver, enableNext, &itemDisplay, moneyShown(quest), honorOf(quest),
            xpShown(quest)));
    }

    /// The client asks for a quest's details from a giver that has it.
    @Handles(Opcode.CMSG_QUESTGIVER_QUERY_QUEST, WorldState.inWorld)
    void handleQuestgiverQueryQuest(const ClientQuestgiverQuest request)
    {
        QuestGiver giver;
        const near = giverNear(request.guid, 0, giver);
        const quest = env.worldData.quests.quest(request.id);
        if (!near || quest is null || !involves(giver, request.id))
            return me.deliver(imported!"dmangos.protocol.packet".packet(ServerGossipComplete()));
        sendDetails(*quest, request.guid, activateAccept: true, isOffer: gives(giver, request.id));
    }

    /// The client asks for the quest as the log shows it.
    @Handles(Opcode.CMSG_QUEST_QUERY, WorldState.inWorld)
    void handleQuestQuery(const ClientQuestId request)
    {
        const quest = env.worldData.quests.quest(request.id);
        if (quest is null)
            return;
        me.deliver(questQueryResponse(*quest, honorOf(*quest)));
    }

    /// The player accepts a quest from a giver, an item or a group member who shared it.
    @Handles(Opcode.CMSG_QUESTGIVER_ACCEPT_QUEST, WorldState.inWorld)
    void handleQuestgiverAcceptQuest(const ClientQuestgiverQuest request)
    {
        if (pending.action == PartyQuest.Action.offer && request.guid && pending.sharer == request.guid
            && pending.quest == request.id)
        {
            auto confirm = pending;
            confirm.action = PartyQuest.Action.confirm;
            groupRelay.routePartyQuest(confirm);
            return;
        }
        acceptQuestFrom(request.guid, request.id);
    }

    private bool acceptQuestFrom(ulong guid, uint id, bool fromParty = false, long deadline = 0, bool closeGossip = true)
    {
        QuestGiver giver;
        bool near = fromParty || giverNear(guid, 0x2, giver);
        if (fromParty)
            giver = QuestGiver(guid, [id], null);
        const quest = env.worldData.quests.quest(id);
        if (closeGossip)
            me.deliver(imported!"dmangos.protocol.packet".packet(ServerGossipComplete()));
        if (!near || quest is null || !gives(giver, id))
            return false;
        if (!canTake(*quest))
        {
            me.deliver(questInvalid(whyNotTaken(*quest)));
            return false;
        }
        if (!hasSlotFor(*quest))
        {
            me.deliver(questLogFull());
            return false;
        }
        add(*quest, deadline);
        // The quest's start script, the giver the source and the player the target.
        if (quest.startScript)
        {
            import dmangos.world.creatures.dbscripts : DbScriptType;

            scripting.startScript(DbScriptType.questStart, quest.startScript, me.map, giver.guid, me.state.guid);
        }
        // The giver's script hears of it: an escort sets off, say.
        if (auto creature = cast(Creature) me.map.findObject(giver.guid))
        {
            import dmangos.scripting.api : EntityRef, QuestAccepted;

            creature.ai.raiseFrom(QuestAccepted(EntityRef(me.state.guid), id));
        }
        // A game object giver's script too (the Crystalline Tear).
        else if (auto go = cast(imported!"dmangos.world.objects.gameobject".GameObject) me.map.findObject(giver.guid))
        {
            import dmangos.scripting.api : EntityRef;

            context.objectScripts.gameObjectQuestAccepted(go, me.map, EntityRef(me.state.guid), id);
        }
        if (fromParty)
            questShareResponse(guid, QuestShare.accepted);
        // An escort for the party: each member who could take it is asked to (`SMSG_QUEST_CONFIRM_ACCEPT`).
        if (quest.questFlags & questFlagPartyAccept)
            offerToParty(*quest);
        // The item that began it goes, unless the quest asks for it or gives it.
        if (giver.itemEntry && quest.srcItemId != giver.itemEntry)
        {
            import std.algorithm.searching : canFind;

            if (!quest.reqItemId[].canFind(giver.itemEntry))
                if (auto item = trading.itemByGuid(guid))
                {
                    me.state.inventory.destroy(item.bagSlot, item.slot);
                    me.flushInventory(Yes.moneyChanged);
                }
        }
        if (canComplete(id))
            completeQuest(id);
        if (quest.srcSpell)
            if (const spell = env.worldData.spells.spell(quest.srcSpell))
                spells.castSpell(spell, SpellTargets(TargetFlags.self, me.state.guid), Yes.triggered, 0);
        me.flushPlayerChanges();
        return true;
    }

    /// Adds the quest to the log, its objectives at zero (items: what is carried), its starting item given.
    package(dmangos.world) void add(const ref Quest quest, long sharedDeadline = 0)
    {
        objectsStale = true;
        const failedSlot = questSlot(quest.id);
        const slot = failedSlot < maxQuestLogSize ? failedSlot : questSlot(0);
        auto q = &statusOf(quest.id);
        q.status = QuestState.incomplete;
        q.explored = false;
        q.mobCount = 0;
        q.itemCount = 0;
        q.changed = true;
        // A timed quest: its end, in the log and saved.
        q.timer = 0;
        if (quest.specialFlags & specialTimed)
            q.timer = sharedDeadline ? sharedDeadline : env.unixTime + quest.limitTime;
        setSlot(slot, quest.id, cast(uint) q.timer);
        if (const missing = missingSourceItems(quest))
            gmActions.giveItem(quest.srcItemId, missing, Yes.received, No.created); // "You receive"
        foreach (i; 0 .. questObjectives)
            if (quest.reqItemId[i])
            {
                const have = me.state.inventory.count(quest.reqItemId[i]);
                q.itemCount[i] = have < quest.reqItemCount[i] ? have : quest.reqItemCount[i];
            }
        static if (isWotlk)
            me.state.markAchievement(AchievementMark.questTaken, quest.id);
        info!"%s: '%s' took quest %s (%s)"(me.remoteAddress, me.state.name, quest.id, quest.title);
    }

    /// How many of its starting item `quest` (just taken) still has to give: every quest in the log that begins with the
    /// item needs its own (the four Beached Sea Creatures' bones), but of one the player may have once only, one does.
    private uint missingSourceItems(const ref Quest quest)
    {
        import std.algorithm.comparison : min;

        if (!quest.srcItemId)
            return 0;
        const own = quest.srcItemCount ? quest.srcItemCount : 1;
        const have = me.state.inventory.count(quest.srcItemId);
        const proto = quest.srcItemId in env.worldData.items;
        if (have && (proto is null || proto.maxCount > 0))
            return 0;
        uint needed;
        foreach (slot; 0 .. maxQuestLogSize)
            if (const taken = env.worldData.quests.quest(me.state.values[questLogField(slot, questSlotQuest)]))
                if (taken.srcItemId == quest.srcItemId)
                    needed += taken.srcItemCount ? taken.srcItemCount : 1;
        return needed > have ? min(own, needed - have) : 0;
    }

    /// Whether the player earned `item` as a quest's reward: no other quest takes it back.
    private bool earned(uint item)
    {
        import std.algorithm.searching : canFind;

        foreach (id, ref q; me.state.questStatus)
            if (q.rewarded)
                if (const done = env.worldData.quests.quest(id))
                    if (done.rewItemId[].canFind(item) || done.rewChoiceItemId[].canFind(item))
                        return true;
        return false;
    }

    /// The quest's objectives met; the log shows it complete.
    package void completeQuest(uint id)
    {
        objectsStale = true;
        auto q = &statusOf(id);
        q.status = QuestState.complete;
        q.changed = true;
        const slot = questSlot(id);
        if (slot < maxQuestLogSize)
            setSlotState(slot, 1, on: true);
        me.deliver(questUpdateComplete(id));
        // A flag quest (`QUEST_FLAGS_AUTO_REWARDED`) is turned in as soon as it is complete (CMaNGOS `CompleteQuest`).
        if (const quest = env.worldData.quests.quest(id))
            if (quest.questFlags & questFlagAutoRewarded)
                rewardQuest(*quest, 0);
    }

    /// The quest's place found (or its event happened); complete if that was all.
    package(dmangos.world) void areaExploredOrEventHappens(uint id, QuestStatus[uint]* proposed = null)
    {
        const slot = questSlot(id);
        if (proposed !is null)
        {
            auto q = (*proposed).get(id, me.state.questStatus.get(id, QuestStatus(id)));
            const previous = q;
            if (slot < maxQuestLogSize && q.status != QuestState.failed)
                q.explored = true;
            if (canComplete(id, &q))
                q.status = QuestState.complete;
            if (q.status != previous.status || q.explored != previous.explored)
                (*proposed)[id] = q;
            return;
        }
        if (slot < maxQuestLogSize)
        {
            auto q = &statusOf(id);
            if (!q.explored && q.status != QuestState.failed) // (a failed quest gets no further)
            {
                setSlotState(slot, 1, on: true);
                me.deliver(questUpdateComplete(id));
                q.explored = true;
                q.changed = true;
            }
        }
        if (canComplete(id))
            completeQuest(id);
        me.flushPlayerChanges();
    }

    /// A script's kill credit, sent.
    package(dmangos.world) void scriptKillCredit(uint entry, ulong guid, QuestStatus[uint]* proposed = null)
    {
        creditCreatureOrGo(cast(int) entry, 0, guid, kill: true, proposed);
    }

    /// Kill credit of `entry` to this player and the members of its group on its map (2.4.3's
    /// `SPELL_EFFECT_KILL_CREDIT_GROUP`: CMaNGOS-tbc `RewardPlayerAndGroupAtEvent`).
    package(dmangos.world) void groupKillCredit(uint entry)
    {
        scriptKillCredit(entry, 0);
        if (auto group = groups.of(me.state.guid))
            foreach (ref slot; group.members)
                if (slot.guid != me.state.guid)
                    if (auto other = cast(typeof(character)) players.onlinePlayer(slot.guid))
                        if (other.map is me.map)
                            other.quests.scriptKillCredit(entry, 0);
    }

    /// A quest under way failed (a script found the player too far, or its creature dead).
    package(dmangos.world) void failQuest(uint id, QuestStatus[uint]* proposed = null)
    {
        if (proposed is null)
            objectsStale = true;
        auto q = id in me.state.questStatus;
        QuestStatus preview;
        if (proposed !is null && q !is null)
        {
            preview = (*proposed).get(id, *q);
            q = &preview;
        }
        if (q is null || q.status != QuestState.incomplete)
            return;
        q.status = QuestState.failed;
        q.changed = true;
        if (proposed !is null)
        {
            (*proposed)[id] = *q;
            return;
        }
        const slot = questSlot(id);
        if (slot < maxQuestLogSize)
            setSlotState(slot, 2, on: true); // failed
        const quest = env.worldData.quests.quest(id);
        const timed = quest !is null && (quest.specialFlags & specialTimed);
        if (timed)
            q.timer = 0; // its time is gone
        me.deliver(questUpdateFailed(id, timed));
        me.flushPlayerChanges();
    }

    /**
     * The player released its spirit: its quests that must be done alive (`QUEST_FLAGS_STAY_ALIVE`) and are not
     * yet complete fail (CMaNGOS `Player::FailQuestsOnDeath`, from `BuildPlayerRepop`).
     */
    package void failOnDeath()
    {
        uint[] failing;
        foreach (id, ref q; me.state.questStatus)
            if (q.status == QuestState.incomplete)
                if (const quest = env.worldData.quests.quest(id))
                    if ((quest.questFlags & questFlagStayAlive) && !quest.autoComplete)
                        failing ~= id;
        foreach (id; failing)
            failQuest(id);
    }

    /// An objective no longer met (an item given away).
    void incomplete(uint id)
    {
        objectsStale = true;
        auto q = &statusOf(id);
        q.status = QuestState.incomplete;
        q.changed = true;
        const slot = questSlot(id);
        if (slot < maxQuestLogSize && !q.explored) // (the event or place it asks for stays done)
            setSlotState(slot, 1, on: false);
    }

    /// The player turns to a quest's ender: what it asks for.
    @Handles(Opcode.CMSG_QUESTGIVER_COMPLETE_QUEST, WorldState.inWorld)
    void handleQuestgiverCompleteQuest(const ClientQuestgiverQuest request)
    {
        QuestGiver giver;
        const near = giverNear(request.guid, 0x2, giver);
        const quest = env.worldData.quests.quest(request.id);
        if (!near || quest is null || !takesBack(giver, request.id))
            return;
        sendRequestItems(*quest, request.guid, canReward(*quest), closeOnCancel: false);
    }

    /// The client asks for the rewards to choose from.
    @Handles(Opcode.CMSG_QUESTGIVER_REQUEST_REWARD, WorldState.inWorld)
    void handleQuestgiverRequestReward(const ClientQuestgiverQuest request)
    {
        QuestGiver giver;
        const near = giverNear(request.guid, 0x2, giver);
        const quest = env.worldData.quests.quest(request.id);
        if (!near || quest is null || !takesBack(giver, request.id))
            return;
        if (canComplete(request.id))
            completeQuest(request.id);
        if (questState(request.id) != QuestState.complete && !quest.autoComplete)
            return;
        sendOfferReward(*quest, request.guid, enableNext: true);
    }

    /// The player chose a reward: the quest turned in; the next quest of the chain offered.
    @Handles(Opcode.CMSG_QUESTGIVER_CHOOSE_REWARD, WorldState.inWorld)
    void handleQuestgiverChooseReward(const ClientQuestgiverChooseReward request)
    {
        if (request.reward >= questRewardChoices)
            return;
        QuestGiver giver;
        const near = giverNear(request.guid, 0x2, giver);
        const quest = env.worldData.quests.quest(request.id);
        if (!near || quest is null || !takesBack(giver, request.id))
            return;
        if (!canReward(*quest) || !roomForRewards(*quest, request.reward))
            return sendOfferReward(*quest, request.guid, enableNext: true);
        rewardQuest(*quest, request.reward);
        if (quest.rewMailTemplateId)
            sendMail(*quest, request.guid);
        // The quest's complete script, the ender the source and the player the target.
        if (quest.completeScript)
        {
            import dmangos.world.creatures.dbscripts : DbScriptType;

            scripting.startScript(DbScriptType.questEnd, quest.completeScript, me.map, request.guid, me.state.guid);
        }
        if (auto creature = cast(Creature) me.map.findObject(request.guid))
        {
            import dmangos.scripting.api : EntityRef, QuestRewarded;

            creature.ai.raiseFrom(QuestRewarded(EntityRef(me.state.guid), request.id));
        }
        else if (auto go = cast(imported!"dmangos.world.objects.gameobject".GameObject) me.map.findObject(request.guid))
        {
            import dmangos.scripting.api : EntityRef;

            context.objectScripts.gameObjectQuestRewarded(go, me.map, EntityRef(me.state.guid), request.id);
        }
        if (quest.nextQuestInChain)
            if (const next = env.worldData.quests.quest(quest.nextQuestInChain))
                if (gives(giver, next.id) && canTake(*next))
                    sendDetails(*next, request.guid, activateAccept: true, isOffer: true);
    }

    /// Whether there is room for the chosen item and the others.
    bool roomForRewards(const ref Quest quest, uint reward)
    {
        ItemPosCount[] dest;
        bool full;
        if (quest.rewChoiceCount && quest.rewChoiceItemId[reward])
            full |= me.state.inventory.canStoreNew(nullBag, nullSlot, dest, quest.rewChoiceItemId[reward],
                quest.rewChoiceItemCount[reward]) != InventoryResult.ok;
        foreach (i; 0 .. questRewards)
            if (quest.rewItemId[i])
                full |= me.state.inventory.canStoreNew(nullBag, nullSlot, dest, quest.rewItemId[i], quest.rewItemCount[i])
                    != InventoryResult.ok;
        if (full)
            bags.sendEquipError(InventoryResult.inventoryFull);
        return !full;
    }

    /**
     * Turns the quest in: the items asked for taken, the rewards given (the chosen item, the others,
     * experience or at the top level money, money, the spell), the log slot freed, the quest done.
     */
    /**
     * The letter a quest sends once rewarded: from its ender (a creature), with its template's text and
     * the first item its template's loot gives, after the quest's delay.
     */
    void sendMail(const ref Quest quest, ulong ender)
    {
        import dmangos.world.data.database : MailRecord;
        import dmangos.world.character.loot : Loot;
        import dmangos.world.objects : HighGuid, highGuidOf;

        enum ubyte mailCreature = 3, mailGameObject = 4;
        MailRecord m;
        m.messageType = highGuidOf(ender) == HighGuid.gameObject ? mailGameObject : mailCreature;
        m.sender = cast(uint)((ender >> 24) & 0xFF_FFFF); // the ender's entry
        m.receiver = me.state.lowGuid;
        m.templateId = quest.rewMailTemplateId;
        if (const template_ = env.worldData.loot.mail[quest.rewMailTemplateId])
        {
            auto loot = new Loot(0, null);
            loot.owners[me.state.guid] = true;
            loot.fill(template_, env.worldData.loot, env.worldData.items, me.map.random, (uint c) => npcs.conditionMet(c), null);
            foreach (lootItem; loot.items)
                if (auto item = me.state.inventory.create(lootItem.itemId, lootItem.count, lootItem.randomPropertyId))
                {
                    const record = item.record;
                    env.worldDatabase.saveLooseItem(record, me.state.lowGuid);
                    m.items ~= MailItem(record.guid, record.entry);
                    break; // a letter holds one item
                }
        }
        context.postOffice.postMail(m, quest.rewMailDelaySecs);
    }

    // 3.3.5a: a quest done against an achievement's clock counts as it is handed in (the others by the scan).
    static if (isWotlk)
        private void countTimedQuest(const ref Quest quest)
        {
            me.state.countAchievement(CriteriaType.completeQuest, quest.id);
        }

    /// Quest `quest` handed in, for its reward `reward` (of those to choose from). 3.3.5a: a Dungeon Finder's reward
    /// quest (`dungeonFinder`) is handed in once a day (as a daily), and its reward told by the Dungeon Finder.
    void rewardQuest(const ref Quest quest, uint reward, Flag!"dungeonFinder" dungeonFinder = No.dungeonFinder)
    {
        if (auto copy = battlefield.current())
            if (copy.paused)
                return me.systemMessage("This battleground is paused.");
        scope (success) // a battleground's turn-ins (Alterac Valley's armor scraps, its offerings)
            if (auto copy = battlefield.current())
            {
                copy.rules.questRewarded(copy, me.state.guid, quest.id);
                copy.objectiveChanged();
            }
        objectsStale = true;
        foreach (i; 0 .. questObjectives)
            if (quest.reqItemId[i])
                me.state.inventory.destroyCount(quest.reqItemId[i], quest.reqItemCount[i]);
        if (quest.rewChoiceCount && quest.rewChoiceItemId[reward])
            gmActions.giveItem(quest.rewChoiceItemId[reward], quest.rewChoiceItemCount[reward], Yes.received, No.created, No.showInChat);
        // Received from the quest, not made, and no chat line of its own: the reward window lists them
        // (CMaNGOS `RewardQuest`).
        foreach (i; 0 .. questRewards)
            if (quest.rewItemId[i])
                gmActions.giveItem(quest.rewItemId[i], quest.rewItemCount[i], Yes.received, No.created, No.showInChat);
        const slot = questSlot(quest.id);
        if (slot < maxQuestLogSize)
            setSlot(slot, 0);
        const xp = questXp(quest, me.state.level, env.worldData.questXpTable);
        uint maxLevelMoney;
        if (me.state.level < env.settings.maxPlayerLevel)
            explorer.giveXP(xp);
        else
            maxLevelMoney = moneyAddedAtCap(quest);
        // A quest pays (rewOrReqMoney > 0), or costs what canReward saw the purse hold (< 0).
        if (quest.rewOrReqMoney >= 0)
            me.state.receive(Copper(quest.rewOrReqMoney) + Copper(maxLevelMoney));
        else
        {
            me.state.pay(Copper(-quest.rewOrReqMoney));
            me.state.receive(Copper(maxLevelMoney));
        }
        reputations.rewardQuestReputation(quest);
        auto q = &statusOf(quest.id);
        q.status = quest.repeatable || quest.daily || quest.weekly ? QuestState.none : QuestState.complete;
        q.rewarded = true;
        q.changed = true;
        static if (isWotlk)
        {
            if (quest.daily && me.state.achievementDaily !is null)
                me.state.achievementDaily();
            if (const money = (quest.rewOrReqMoney > 0 ? quest.rewOrReqMoney : 0) + maxLevelMoney)
                me.state.countAchievement(CriteriaType.questMoney, 0,
                    money);
            countTimedQuest(quest);
        }
        if (quest.daily || dungeonFinder) // (2.4.3: its day, `dailyDay`)
        {
            q.timer = dailyDay(env.unixTime);
            if (quest.daily)
                showDailies();
        }
        else if (quest.weekly) // (3.3.5a: its week)
            q.timer = imported!"dmangos.world.character.quests".weeklyWeek(env.unixTime);
        else if (isWotlk && holidayQuest(quest.id)) // (its year)
            q.timer = festivalYear(env.unixTime);
        if (quest.charTitleId) // (2.4.3: a title, `CharTitles.dbc`'s)
            if (const title = env.clientData.charTitles.lookup(quest.charTitleId))
                honor.learnTitle(title.bitIndex);
        static if (isWotlk) // (a Death Knight's talent points)
            if (quest.rewTalents && me.state.classId == deathKnight)
            {
                me.state.values.set!PLAYER_CHARACTER_POINTS1(me.state.values.get!PLAYER_CHARACTER_POINTS1
                    + quest.rewTalents);
                import dmangos.world.character.talenthandlers : glyphsOf, talentRanks;

                me.deliver(talentsInfo( // its talent frame's points
                    me.state.values.get!PLAYER_CHARACTER_POINTS1, talentRanks(env.clientData, me.state),
                    glyphsOf(me.state)));
            }
        // 2.4.3: honor, its honorable kills' worth at the player's level (CMaNGOS-tbc `RewardQuest`)
        const honorGiven = honorOf(quest);
        if (honorGiven)
            honor.addPoints(honorGiven, HonorType.honorable);
        if (!dungeonFinder)
            me.deliver(questComplete(quest.id, me.state.level < env.settings.maxPlayerLevel ? xp : 0u,
                cast(uint)(quest.rewOrReqMoney + maxLevelMoney), quest.rewItemId[], quest.rewItemCount[], honorGiven));
        // `RewSpellCast` is cast on the player; else `RewSpell`.
        const spellId = quest.rewSpellCast ? quest.rewSpellCast : quest.rewSpell;
        if (spellId)
            if (const spell = env.worldData.spells.spell(spellId))
                spells.castSpell(spell, SpellTargets(TargetFlags.self, me.state.guid), Yes.triggered, 0);
        me.flushInventory(Yes.moneyChanged);
        save();
        info!"%s: '%s' turned in quest %s (%s xp)"(me.remoteAddress, me.state.name, quest.id, xp);
    }

    // -----------------------------------------------------------------------
    // Sharing
    // -----------------------------------------------------------------------

    private PartyQuest pending;

    package void writeOffer(ref ByteWriter w)
    {
        import dmangos.serialization : serialize;

        serialize(w, pending);
    }

    package void readOffer(ref ByteReader r)
    {
        import dmangos.serialization : deserialize;

        pending = deserialize!PartyQuest(r);
    }

    private void offerToParty(const ref Quest quest, PartyQuest.Action action = PartyQuest.Action.escort)
    {
        auto group = groups.of(me.state.guid);
        if (group is null)
            return;
        auto status = quest.id in me.state.questStatus;
        if (status is null)
            return;
        const at = me.state.position;
        foreach (ref slot; group.members)
            if (slot.guid != me.state.guid)
            {
                auto offer = PartyQuest(action, me.state.guid, slot.guid, group.id, quest.id, me.map.id, me.instanceId,
                    at.x, at.y, at.z, status.timer);
                groupRelay.routePartyQuest(offer);
            }
    }

    /**
     * Whether a quest shared (`message`) reaches this player: 1.12 and 2.4.3, in the sharer's copy of its map (and
     * 10 yards of it); 3.3.5a anywhere outside a battleground (patch 3.0.2's notes: "Quests can be shared with party
     * members at any distance", in raids, "but not battlegrounds").
     */
    private bool sharedHere(const ref PartyQuest message)
    {
        import dmangos.world.instances.bgqueue : BattlegroundType, battlegroundOfMap;

        static if (isWotlk)
            return battlegroundOfMap(message.map) == BattlegroundType.none
                && battlegroundOfMap(me.map.id) == BattlegroundType.none;
        else
            return message.map == me.map.id && message.instance == me.instanceId;
    }

    package(dmangos.world) void receivePartyQuest(const ref PartyQuest message)
    {
        auto group = groups.of(me.state.guid);
        if (group is null || group.id != message.group || groups.of(message.sharer) !is group
            || groups.of(message.member) !is group || (message.deadline && message.deadline <= env.unixTime))
            return;
        const quest = env.worldData.quests.quest(message.quest);
        if (quest is null)
            return;
        final switch (message.action)
        {
        case PartyQuest.Action.confirm:
            if (canShare(quest.id))
            {
                PartyQuest grant = message;
                grant.action = PartyQuest.Action.grant;
                grant.deadline = me.state.questStatus[quest.id].timer;
                groupRelay.routePartyQuest(grant);
            }
            return;
        case PartyQuest.Action.grant:
            if (pending.action == PartyQuest.Action.offer && pending.sharer == message.sharer
                && pending.quest == quest.id && pending.group == message.group)
            {
                pending = PartyQuest.init;
                acceptQuestFrom(message.sharer, quest.id, fromParty: true, message.deadline);
            }
            return;
        case PartyQuest.Action.escort:
            if (!(quest.questFlags & questFlagPartyAccept) || !canTake(*quest)
                || (pending.sharer && pending.quest != quest.id))
                return;
            pending = message;
            npcs.closeGossip();
            me.deliver(questConfirmAccept(quest.id, quest.title, message.sharer));
            return;
        case PartyQuest.Action.offer:
            if (!sharedHere(message) || !(quest.questFlags & questFlagSharable))
                return;
            questShareResponse(message.sharer, QuestShare.sharing);
            const at = me.state.position;
            if (!isWotlk && (at.x - message.x) ^^ 2 + (at.y - message.y) ^^ 2 + (at.z - message.z) ^^ 2 > 100)
                return questShareResponse(message.sharer, QuestShare.tooFar);
            if (!satisfyStatus(*quest))
                return questShareResponse(message.sharer, QuestShare.haveQuest);
            if (questState(quest.id) == QuestState.complete)
                return questShareResponse(message.sharer, QuestShare.finished);
            if (!canTake(*quest))
                return questShareResponse(message.sharer, QuestShare.cantTake);
            if (!hasSlotFor(*quest))
                return questShareResponse(message.sharer, QuestShare.logFull);
            if (pending.sharer)
                return questShareResponse(message.sharer, QuestShare.busy);
            pending = message;
            sendDetails(*quest, message.sharer, activateAccept: true);
            return;
        }
    }

    /**
     * A member takes the escort it was offered: the one who offered it is in its group (its party, for a
     * quest not for raids), and it may take the quest.
     */
    @Handles(Opcode.CMSG_QUEST_CONFIRM_ACCEPT, WorldState.inWorld)
    void handleQuestConfirmAccept(const ClientQuestId request)
    {
        const quest = request.id in env.worldData.quests.quests;
        if (quest is null || !(quest.questFlags & questFlagPartyAccept) || !pending.sharer
            || pending.action != PartyQuest.Action.escort || pending.quest != request.id)
            return;
        auto group = groups.of(me.state.guid);
        if (group is null || pending.group != group.id || groups.of(pending.sharer) !is group)
            return;
        const deadline = pending.deadline;
        pending = PartyQuest.init;
        if ((!deadline || deadline > env.unixTime) && canTake(*quest))
        {
            add(*quest, deadline);
            me.flushInventory(Yes.moneyChanged); // its source item
            me.flushPlayerChanges();
        }
    }

    /// What became of a quest shared with a group member (`MSG_QUEST_PUSH_RESULT`).
    enum QuestShare : ubyte
    {
        sharing = 0,
        cantTake = 1,
        accepted = 2,
        declined = 3,
        tooFar = 4,
        busy = 5,
        logFull = 6,
        haveQuest = 7,
        finished = 8,
    }

    /// Whether the player may share quest `id`: a sharable quest under way.
    private bool canShare(uint id)
    {
        const quest = env.worldData.quests.quest(id);
        if (quest is null || !(quest.questFlags & questFlagSharable))
            return false;
        const q = id in me.state.questStatus;
        return q !is null && (q.status == QuestState.incomplete || (q.status == QuestState.complete && !q.rewarded));
    }

    private void questShareResponse(ulong sharer, QuestShare result)
    {
        const pushed = questPushResult(me.state.guid, cast(ubyte) result);
        context.deliverTo(sharer, pushed.opcode, pushed.body_);
    }

    @Handles(Opcode.CMSG_PUSHQUESTTOPARTY, WorldState.inWorld)
    void handlePushQuestToParty(const ClientQuestId request)
    {
        if (canShare(request.id))
            offerToParty(*env.worldData.quests.quest(request.id), PartyQuest.Action.offer);
    }

    @Handles(Opcode.MSG_QUEST_PUSH_RESULT, WorldState.inWorld)
    void handleQuestPushResult(const ClientQuestPushResult request)
    {
        if (pending.sharer && request.result <= QuestShare.finished)
            questShareResponse(pending.sharer, cast(QuestShare) request.result);
        pending = PartyQuest.init;
    }

    /// The player closed the quest giver's window.
    @Handles(Opcode.CMSG_QUESTGIVER_CANCEL, WorldState.inWorld)
    void handleQuestgiverCancel()
    {
        me.deliver(imported!"dmangos.protocol.packet".packet(ServerGossipComplete()));
    }

    /// The player swapped two quest log slots.
    @Handles(Opcode.CMSG_QUESTLOG_SWAP_QUEST, WorldState.inWorld)
    void handleQuestLogSwapQuest(const ClientQuestLogSwapQuest request)
    {
        if (request.a == request.b || request.a >= maxQuestLogSize || request.b >= maxQuestLogSize)
            return;
        foreach (i; 0 .. questLogStride)
        {
            const slotA = questLogField(request.a, i), slotB = questLogField(request.b, i);
            const first = me.state.values[slotA];
            me.state.values.setSlot(slotA, me.state.values[slotB]);
            me.state.values.setSlot(slotB, first);
        }
        me.flushPlayerChanges();
    }

    /// The player abandoned a quest.
    @Handles(Opcode.CMSG_QUESTLOG_REMOVE_QUEST, WorldState.inWorld)
    void handleQuestLogRemoveQuest(const ClientQuestLogRemoveQuest request)
    {
        if (request.slot >= maxQuestLogSize)
            return;
        const id = me.state.values[questLogField(request.slot, questSlotQuest)];
        if (id)
        {
            // The item the quest gave to start it (`SrcItemId`) is taken back (CMaNGOS `TakeQuestSourceItem`).
            if (const quest = env.worldData.quests.quest(id))
                if (quest.srcItemId && !earned(quest.srcItemId))
                {
                    me.state.inventory.destroyCount(quest.srcItemId, quest.srcItemCount ? quest.srcItemCount : 1, true);
                    me.flushInventory();
                }
            auto q = &statusOf(id);
            q.status = QuestState.none;
            q.mobCount = 0;
            q.itemCount = 0;
            q.changed = true;
        }
        setSlot(request.slot, 0);
        objectsStale = true;
        me.flushPlayerChanges();
        save();
    }

    // -----------------------------------------------------------------------
    // Objectives
    // -----------------------------------------------------------------------

    /// A creature of `entry` killed counts for the quests that ask for it (in a raid group, raid quests only); in a
    /// heroic or 25-player copy `kind` is that difficulty's, whose own credits count too. Each kind counts once.
    package(dmangos.world) void killedMonster(uint entry, ulong guid, uint kind = 0)
    {
        uint[6] counted;
        size_t n;
        void count(uint one)
        {
            if (!one || counted[0 .. n].canFind(one))
                return;
            counted[n++] = one;
            creditCreatureOrGo(cast(int) one, 0, guid, kill: true);
        }

        // Its kill credits first: the kinds a quest names for it and its like (TrinityCore's `KilledMonster`)
        uint[2] kinds = [entry, kind];
        foreach (one; kinds)
            if (const credits = one in env.worldData.killCredits)
                foreach (credit; *credits)
                    count(credit);
        foreach (one; kinds)
            count(one);
    }

    /**
     * Whether `quest` progresses here: not in a raid group, or a raid quest (`QUEST_TYPE_RAID`; CMaNGOS
     * `Quest::IsAllowedInRaid`, `Quests.IgnoreRaid` off). In a raid group kills, quest drops and quest objects
     * count only for raid quests. In a copy it has to leave (out of the group it belongs to, the countdown on), none
     * counts: the player "can't complete quest objectives" until it rejoins (a 2006 guide; patch 1.3.1 keeps a raid's
     * copy raid-only "regardless of whether you are currently in that raid group": docs/research/rules-followup.md, 6).
     */
    bool allowedHere(const ref Quest quest)
    {
        enum uint questTypeRaid = 62;
        if (!homebind.welcomeHere)
            return false;
        if (quest.type == questTypeRaid)
            return true;
        // 3.3.5a: its "Raid (10)" and "Raid (25)" types (QuestInfo.dbc 88, 89), and a quest flagged for raids
        // (`QUEST_FLAGS_RAID` 0x40: TrinityCore's; Victory in Wintergrasp, the battleground quests)
        static if (isWotlk)
            if (quest.type == 88 || quest.type == 89 || (quest.questFlags & 0x40))
                return true;
        auto group = groups.of(me.state.guid);
        return group is null || !group.isRaid;
    }

    /**
     * The player's talk with `entry` (a gossip menu closed by its option): "speak to" objectives, which name the
     * creature with no spell, count it (CMaNGOS `Player::TalkedToCreature`).
     */
    package(dmangos.world) void talkedToCreature(uint entry, ulong guid)
    {
        creditCreatureOrGo(cast(int) entry, 0, guid);
    }

    /**
     * A spell (0: a use) of this player's hit the creature or game object `guid`: its quest objectives count
     * for the player, or in a group for each member at the group reward distance, alive or not yet released
     * (CMaNGOS `Player::RewardPlayerAndGroupAtCast`). Pets do not count.
     */
    package(dmangos.world) void rewardPlayerAndGroupAtCast(ulong guid, uint spell, ushort remoteOwner = 0)
    {
        import dmangos.world.character : Character;
        import dmangos.world.creatures.creature : Creature;
        import dmangos.world.objects.gameobject : GameObject;
        import dmangos.world.objects.movement : Position;
        import dmangos.world.character.player : DeathState;
        import dmangos.world.cluster.replication : Replica;
        import dmangos.protocol.updatefields : OBJECT_FIELD_ENTRY, TypeId;

        int target;
        Position at;
        auto object = me.map.findObject(guid);
        if (remoteOwner)
        {
            auto copy = cast(Replica) object;
            if (copy is null || copy.owner != remoteOwner || copy.meleeController)
                return;
            const entry = cast(int) copy.fields.get!OBJECT_FIELD_ENTRY;
            if (copy.fields.type == TypeId.unit)
                target = entry;
            else if (copy.fields.type == TypeId.gameObject)
                target = -entry;
            else
                return;
            at = copy.position;
        }
        else if (auto creature = cast(Creature) object)
        {
            if (creature.petOwner)
                return;
            target = cast(int) creature.template_.entry;
            at = creature.position;
        }
        else if (auto go = cast(GameObject) object)
        {
            target = -cast(int) go.template_.entry;
            at = go.position;
        }
        else
            return;
        auto group = groups.of(me.state.guid);
        if (group is null)
            return creditCreatureOrGo(target, spell, guid);
        foreach (ref slot; group.members)
            if (auto member = players.onlinePlayer(slot.guid))
                if (member.state !is null && member.state.deathState != DeathState.ghost
                        && (member is character || member.looting.atGroupRewardDistance(me.map, at)))
                    member.quests.creditCreatureOrGo(target, spell, guid);
    }

    /**
     * Credit for a kill, or a spell cast on a creature or game object: `target` (a creature's entry, or minus a game
     * object's) counts for the objectives that ask for it with `spell` (0: killed, or used).
     */
    private void creditCreatureOrGo(int target, uint spell, ulong guid, bool kill = false,
        QuestStatus[uint]* proposed = null)
    {
        foreach (slot; 0 .. maxQuestLogSize)
        {
            const id = me.state.values[questLogField(slot, questSlotQuest)];
            if (id == 0)
                continue;
            const quest = env.worldData.quests.quest(id);
            auto q = id in me.state.questStatus;
            QuestStatus preview;
            if (proposed !is null && q !is null)
            {
                preview = (*proposed).get(id, *q);
                q = &preview;
            }
            if (quest is null || q is null || q.status != QuestState.incomplete || !quest.killOrCast)
                continue;
            if (kill && !allowedHere(*quest))
                continue;
            foreach (i; 0 .. questObjectives)
            {
                if (quest.reqCreatureOrGoId[i] != target || quest.reqSpellCast[i] != spell)
                    continue;
                if (q.mobCount[i] >= quest.reqCreatureOrGoCount[i])
                    continue;
                ++q.mobCount[i];
                q.changed = true;
                if (proposed !is null)
                {
                    if (canComplete(id, q))
                        q.status = QuestState.complete;
                    (*proposed)[id] = *q;
                    continue;
                }
                objectsStale = true;
                me.deliver(questUpdateAddKill(id, target, q.mobCount[i], quest.reqCreatureOrGoCount[i], guid));
                setSlotCounter(slot, i, q.mobCount[i]);
                if (canComplete(id))
                    completeQuest(id);
            }
        }
        if (proposed is null)
            me.flushPlayerChanges();
    }

    /// A flight ended at taxi node `node`. Into the Soulgrinder's vision guide: that is its event.
    package void flightEnded(uint node)
    {
        enum uint questVision = 10_525;
        if (isTbc && node == Taxi.visionNode)
            areaExploredOrEventHappens(questVision);
    }

    /// 3.3.5a: an honorable kill, for the quests that ask for players killed in their zone (No Mercy!, Make Them Pay!).
    package(dmangos.world) void killedPlayer()
    {
        foreach (slot; 0 .. maxQuestLogSize)
        {
            const id = me.state.values[questLogField(slot, questSlotQuest)];
            const quest = id ? env.worldData.quests.quest(id) : null;
            auto q = id in me.state.questStatus;
            if (quest is null || q is null || q.status != QuestState.incomplete || q.mobCount[0] >= quest.playersToKill
                || quest.zoneOrSort != me.state.zone || !allowedHere(*quest))
                continue;
            ++q.mobCount[0];
            q.changed = true;
            me.deliver(questUpdateAddPlayerKill(id, q.mobCount[0], quest.playersToKill));
            setSlotCounter(slot, 0, q.mobCount[0]);
            if (canComplete(id))
                completeQuest(id);
            me.flushPlayerChanges();
        }
    }

    /// The quest objects the client has may sparkle otherwise now: set when the quests or their items change.
    private bool objectsStale;

    /**
     * Each tick, if the quests changed: the quest objects (chests and goobers whose quests need them) the client
     * has are sent their sparkle (`GAMEOBJECT_DYN_FLAGS`) again, as it is for this player now.
     */
    package void refreshObjects()
    {
        import dmangos.world.objects.gameobject : GameObject;

        if (!objectsStale || me.map is null || me.state is null)
            return;
        objectsStale = false;
        explorer.updateAreaSpells(); // (a quest's phase, among others)
        if (me.map.questSpawnPhases.length)
            me.map.refreshVisibility(character);
        foreach (o; me.map.objectsNear(me.state.position, env.settings.visibilityDistance))
            if (auto go = cast(GameObject) o)
                if (go.activatesFor !is null)
                    me.map.refreshViewer(me.state.guid, go);
    }

    /// Whether the player is on a battleground's map.
    @property bool inBattlegroundMap()
    {
        const entry = me.map is null ? null : env.clientData.maps.lookup(me.map.id);
        return entry !is null && entry.isBattleground;
    }

    /// Whether a quest under way still needs `target` (as `creditCreatureOrGo` counts it).
    package(dmangos.world) bool needsCreatureOrGo(int target)
    {
        foreach (id, ref q; me.state.questStatus)
        {
            if (q.status != QuestState.incomplete)
                continue;
            if (const quest = env.worldData.quests.quest(id))
            {
                if (target < 0 && !allowedHere(*quest))
                    continue; // a quest object of a non-raid quest is shut in a raid group
                foreach (i; 0 .. questObjectives)
                    if (quest.reqCreatureOrGoId[i] == target && q.mobCount[i] < quest.reqCreatureOrGoCount[i])
                        return true;
            }
        }
        return false;
    }

    /**
     * After items were added or removed: what the player carries of each item
     * its quests ask for, as their counts; a quest whose items are all there is complete, and one that
     * lost some is not.
     */
    package void itemsChanged()
    {
        if (me.state is null)
            return;
        foreach (slot; 0 .. maxQuestLogSize)
        {
            const id = me.state.values[questLogField(slot, questSlotQuest)];
            if (id == 0)
                continue;
            const quest = env.worldData.quests.quest(id);
            auto q = id in me.state.questStatus;
            if (quest is null || q is null || !quest.deliver)
                continue;
            if (q.status != QuestState.incomplete && q.status != QuestState.complete)
                continue;
            foreach (i; 0 .. questObjectives)
            {
                if (!quest.reqItemId[i])
                    continue;
                const have = me.state.inventory.count(quest.reqItemId[i]);
                const counted = have < quest.reqItemCount[i] ? have : quest.reqItemCount[i];
                if (counted == q.itemCount[i])
                    continue;
                if (counted > q.itemCount[i] && quest.reqItemId[i] != boughtItem)
                    me.deliver(questUpdateAddItem(quest.reqItemId[i], counted - q.itemCount[i]));
                q.itemCount[i] = counted;
                q.changed = true;
                objectsStale = true; // a chest that holds it may stop (or start) sparkling
            }
            if (q.status == QuestState.incomplete && canComplete(id))
                completeQuest(id);
            else if (q.status == QuestState.complete)
                foreach (i; 0 .. questObjectives)
                    if (quest.reqItemId[i] && q.itemCount[i] < quest.reqItemCount[i])
                    {
                        incomplete(id);
                        break;
                    }
        }
    }

    /// The item being bought from a vendor, whose progress the client tells from the purchase itself (0: none).
    package uint boughtItem;

    /// Whether a quest taken still asks for the item (a quest drop it may loot).
    package(dmangos.world) bool hasForItem(uint item)
    {
        foreach (slot; 0 .. maxQuestLogSize)
        {
            const id = me.state.values[questLogField(slot, questSlotQuest)];
            if (id == 0)
                continue;
            const quest = env.worldData.quests.quest(id);
            auto q = id in me.state.questStatus;
            if (quest is null || q is null || q.status != QuestState.incomplete)
                continue;
            if (!allowedHere(*quest) && !inBattlegroundMap)
                continue; // hidden in a raid group, but in a battleground
            foreach (i; 0 .. questObjectives)
            {
                if (quest.reqItemId[i] == item && q.itemCount[i] < quest.reqItemCount[i])
                    return true;
                if (quest.reqSourceId[i] == item && me.state.inventory.count(item) < quest.reqSourceCount[i])
                    return true;
            }
        }
        return false;
    }
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

/// Two nearby clients see different quest scenes; a hidden quest giver rejects direct queries.
unittest
{
    import core.time : msecs;
    import std.algorithm.searching : canFind;
    import dmangos.bytes : ByteWriter;
    import dmangos.world.objects.gameobject : GameObjectSpawn, GameObjectTemplate, GameObjectType;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.character.quests : Quest, QuestPhaseState, QuestSpawnPhase, questFlagAutoRewarded;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    enum uint questId = 58901, prerequisite = 58902, prop = 58903;
    const at = Position(-8949.95f, -132.49f, 83.53f);
    auto db = newDatabase();
    auto context = newCreationContext(db);
    Quest quest;
    quest.id = questId;
    quest.method = 2;
    context.worldData.quests.quests[questId] = quest;
    Quest earlier;
    earlier.id = prerequisite;
    earlier.questFlags = questFlagAutoRewarded;
    context.worldData.quests.quests[prerequisite] = earlier;
    context.worldData.quests.gameObjectEnds[prop] = [questId];
    context.worldData.quests.link();
    context.worldData.questSpawnPhases[makeGuid(HighGuid.unit, trainerSpawn)] =
        [QuestSpawnPhase(questId, QuestPhaseState.inactive | QuestPhaseState.failed)];
    context.worldData.questSpawnPhases[makeGuid(HighGuid.gameObject, prop)] =
        [QuestSpawnPhase(questId, QuestPhaseState.active | QuestPhaseState.complete | QuestPhaseState.rewarded),
         QuestSpawnPhase(prerequisite, QuestPhaseState.rewarded)];
    context.worldData.gameObjectTemplates[prop] = GameObjectTemplate(entry: prop, type: GameObjectType.questGiver);
    auto map = context.map(0);
    const spawn = GameObjectSpawn(guid: prop, entry: prop, x: at.x, y: at.y, z: at.z);
    auto object = context.objectFactory.make(spawn);
    map.addObject(object);
    const trainer = makeGuid(HighGuid.unit, creatureTrainer, trainerSpawn);
    auto alice = loggedIn(context, db, 7, "Alice", at);
    auto bob = loggedIn(context, db, 8, "Bob", at);
    auto a = alice.session.character;
    auto b = bob.session.character;
    alice.read();
    bob.read();
    assert(map.seesObject(7, trainer) && map.seesObject(8, trainer));
    assert(!map.seesObject(7, object.guid) && !map.seesObject(8, object.guid));

    bool getsStatus(ref TestClient client, ulong giver)
    {
        client.write(Opcode.CMSG_QUESTGIVER_STATUS_QUERY, ClientGuid(giver));
        return opcodesOf(client.read()).canFind(Opcode.SMSG_QUESTGIVER_STATUS);
    }

    a.quests.add(quest);
    assert(!getsStatus(alice, trainer), "phase applies to requests immediately, before the visibility tick");
    alice.session.update(50.msecs);
    assert(!map.seesObject(7, trainer) && !map.seesObject(7, object.guid), "both quest conditions are required");
    assert(map.seesObject(8, trainer) && !map.seesObject(8, object.guid));
    a.quests.add(earlier);
    a.quests.areaExploredOrEventHappens(prerequisite);
    alice.session.update(50.msecs);
    assert(map.seesObject(7, object.guid) && getsStatus(alice, object.guid));
    assert(!getsStatus(bob, object.guid));

    a.quests.failQuest(questId);
    alice.session.update(50.msecs);
    assert(map.seesObject(7, trainer) && !map.seesObject(7, object.guid));
    alice.write(Opcode.CMSG_QUESTLOG_REMOVE_QUEST, [ubyte(0)]);
    a.quests.add(quest);
    a.quests.areaExploredOrEventHappens(questId);
    alice.session.update(50.msecs);
    assert(map.seesObject(7, object.guid) && !map.seesObject(7, trainer));
    ByteWriter choose;
    choose.put(object.guid);
    choose.put(questId);
    choose.put(0u);
    alice.write(Opcode.CMSG_QUESTGIVER_CHOOSE_REWARD, choose.data);
    alice.session.update(50.msecs);
    assert(map.seesObject(7, object.guid) && !map.seesObject(7, trainer) && db.questRows[7][questId].rewarded);

    b.quests.add(earlier);
    b.quests.areaExploredOrEventHappens(prerequisite);
    b.quests.add(quest);
    bob.session.update(50.msecs);
    assert(map.seesObject(8, object.guid) && !map.seesObject(8, trainer));
    bob.write(Opcode.CMSG_QUESTLOG_REMOVE_QUEST, [ubyte(0)]);
    bob.session.update(50.msecs);
    assert(!map.seesObject(8, object.guid) && map.seesObject(8, trainer));
    assert(map.seesObject(7, object.guid), "the other player's turn-in survives their neighbor abandoning");
}

/**
 * A whole quest: the trainer offers it, Anduin takes it, kills the innkeeper and loots the jerky it
 * asks for (both count), and turns it in for its money, experience and item.
 */
unittest
{
    import core.time : MonoTime;
    import std.algorithm.searching : canFind;
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.character.loothandlers : ClientLootSlot, killIt, lootableInnkeeper;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.protocol.opcodes;
    import dmangos.world.session.packets : ClientGuid, ClientNpcGuid;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.character.quests;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.protocol.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    Quest q;
    q.id = 5001;
    q.method = 2;
    q.minLevel = 1;
    q.maxLevel = 255;
    q.questLevel = 1;
    q.title = "Mischief at the Inn";
    q.requestItemsText = "Well?";
    q.reqCreatureOrGoId[0] = creatureInnkeeper;
    q.reqCreatureOrGoCount[0] = 1;
    q.reqItemId[0] = itemJerky;
    q.reqItemCount[0] = 1;
    q.rewOrReqMoney = 35;
    q.rewMoneyMaxLevel = 60;
    q.rewMailTemplateId = 103; // a letter a day later, with jerky
    q.rewMailDelaySecs = 86_400;
    q.rewItemId[0] = itemShirt;
    q.rewItemCount[0] = 1;
    context.worldData.quests.quests[q.id] = q;
    context.worldData.quests.creatureStarts[creatureTrainer] = [q.id];
    context.worldData.quests.creatureEnds[creatureTrainer] = [q.id];
    context.worldData.quests.link();

    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    anduin.read();
    auto me = cast(PlayerState) anduin.session.state;
    me.values.set!PLAYER_NEXT_LEVEL_XP(400u); // the test data has no experience table
    auto trainer = cast(Creature) context.map(0).findObject(makeGuid(HighGuid.unit, creatureTrainer, trainerSpawn));
    trainer.values.addFlags!UNIT_NPC_FLAGS(0x2);
    trainer.movement.position = Position(-8948.5f, -132.49f, 83.53f, 0);
    auto victim = lootableInnkeeper(context);

    uint statusOfTrainer()
    {
        anduin.write(Opcode.CMSG_QUESTGIVER_STATUS_QUERY, ClientGuid(trainer.guid));
        auto reply = anduin.read();
        assert(reply.length && reply[$ - 1].opcode == Opcode.SMSG_QUESTGIVER_STATUS);
        auto r = ByteReader(reply[$ - 1].body_);
        r.read!ulong;
        return r.read!uint;
    }

    assert(statusOfTrainer() == DialogStatus.available, "a quest to give: the exclamation mark");
    anduin.write(Opcode.CMSG_GOSSIP_HELLO, ClientNpcGuid(trainer.guid));
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_GOSSIP_MESSAGE));

    ByteWriter accept;
    accept.put(trainer.guid);
    accept.put(q.id);
    anduin.write(Opcode.CMSG_QUESTGIVER_ACCEPT_QUEST, accept.data);
    anduin.read();
    assert(me.values[PLAYER_QUEST_LOG_1_1] == q.id && me.questStatus[q.id].status == QuestState.incomplete);
    assertSeesItself(anduin); // the quest is in the client's log too
    assert(statusOfTrainer() == DialogStatus.incomplete);

    // The kill counts; its jerky (a quest drop as well as a plain one here) counts as it is looted.
    killIt(anduin, victim, now);
    auto killed = opcodesOf(anduin.read());
    assert(killed.canFind(Opcode.SMSG_QUESTUPDATE_ADD_KILL) && me.questStatus[q.id].mobCount[0] == 1);
    anduin.write(Opcode.CMSG_LOOT, ClientGuid(victim.guid));
    anduin.read();
    anduin.write(Opcode.CMSG_AUTOSTORE_LOOT_ITEM, ClientLootSlot(0));
    const looted = opcodesOf(anduin.read());
    assert(looted.canFind(Opcode.SMSG_QUESTUPDATE_ADD_ITEM) && looted.canFind(Opcode.SMSG_QUESTUPDATE_COMPLETE));
    assert(me.questStatus[q.id].status == QuestState.complete);
    assertSeesItself(anduin); // its counts and its state
    assert(statusOfTrainer() == DialogStatus.reward2, "the question mark");

    // Turned in: the jerky taken, 35 copper and the shirt given, 100 experience.
    const money = me.money, xp = me.values[PLAYER_XP];
    ByteWriter request;
    request.put(trainer.guid);
    request.put(q.id);
    anduin.write(Opcode.CMSG_QUESTGIVER_COMPLETE_QUEST, request.data);
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_QUESTGIVER_REQUEST_ITEMS));
    ByteWriter choose;
    choose.put(trainer.guid);
    choose.put(q.id);
    choose.put(0u);
    {
        import dmangos.world.character.loot : lootRow;

        context.worldData.loot.mail.add(103, lootRow(itemJerky, 100, 0, 1, 1, 0)); // the letter's jerky (after the kill's loot)
    }
    anduin.write(Opcode.CMSG_QUESTGIVER_CHOOSE_REWARD, choose.data);
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_QUESTGIVER_QUEST_COMPLETE));
    assertSeesItself(anduin); // out of the log; the money, the experience, the shirt
    assert(me.inventory.count(itemJerky) == 0 && me.inventory.count(itemShirt) == 1);
    assert(me.money == money + Copper(35) && me.values[PLAYER_XP] == xp + questXp(q, 1)); // 60 / 0.6f
    assert(me.questStatus[q.id].rewarded && me.values[PLAYER_QUEST_LOG_1_1] == 0);
    assert(db.questRows[7][q.id].rewarded, "saved");
    assert(statusOfTrainer() == DialogStatus.none, "nothing more");
    // The quest's letter: from the trainer, its template's, the jerky in it, a day from now.
    bool letter;
    foreach (ref m; db.mails)
        if (m.receiver == 7 && m.templateId == 103)
            letter = m.messageType == 3 && m.sender == creatureTrainer && m.items.length && m.items[0].entry == itemJerky
                && m.deliverTime >= context.unixTime + 86_400 - 5;
    assert(letter, "the quest's letter is on its way");
}

/**
 * A sharable quest shared with the group: the member near is offered it, takes it from the one who
 * shared it, and that one hears it was accepted. An item that begins a quest gives it, and goes.
 */
unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.world.objects.movement : Position;
    import dmangos.protocol.opcodes;
    import dmangos.world.session.packets : ClientGroupName;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.character.quests : Quest, QuestState, QuestStatus, questFlagSharable;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.protocol.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    Quest q = {id: 9300, method: 2, maxLevel: 60, questFlags: questFlagSharable, title: "Shared"};
    q.reqCreatureOrGoId[0] = 6;
    q.reqCreatureOrGoCount[0] = 3;
    q.specialFlags = 0x20;
    context.worldData.quests.quests[9300] = q;
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto jaina = loggedIn(context, db, 8, "Jaina", Position(-8945, -132, 83.5f));
    anduin.write(Opcode.CMSG_GROUP_INVITE, ClientGroupName("jaina"));
    jaina.write(Opcode.CMSG_GROUP_ACCEPT, null);
    auto me = cast(PlayerState) anduin.session.state, her = cast(PlayerState) jaina.session.state;
    me.questStatus[9300] = QuestStatus(9300, QuestState.incomplete);
    anduin.read();
    jaina.read();

    ByteWriter push;
    push.put(9300u);
    anduin.write(Opcode.CMSG_PUSHQUESTTOPARTY, push.data);
    assert(opcodesOf(jaina.read()).canFind(Opcode.SMSG_QUESTGIVER_QUEST_DETAILS), "offered");
    ByteWriter accept;
    accept.put(me.guid);
    accept.put(9300u);
    jaina.write(Opcode.CMSG_QUESTGIVER_ACCEPT_QUEST, accept.data);
    assert(her.questStatus.get(9300, QuestStatus.init).status == QuestState.incomplete, "taken");
    // Anduin hears: sharing, then accepted.
    ubyte[] answers;
    foreach (packet; anduin.read())
        if (packet.opcode == Opcode.MSG_QUEST_PUSH_RESULT)
            answers ~= packet.body_[8];
    assert(answers == [0, 2]);

    // An item that begins a quest (its `startquest`): its quest's details for its guid, then taken, the item gone.
    context.worldData.items.edit(itemJerky).details.startQuest = 9301;
    Quest found = {id: 9301, method: 2, maxLevel: 60, title: "A note"};
    found.reqCreatureOrGoId[0] = 6;
    found.reqCreatureOrGoCount[0] = 1;
    found.specialFlags = 0x20;
    context.worldData.quests.quests[9301] = found;
    anduin.session.character.storeLoot(itemJerky, 1, 0, No.sendError);
    ulong noteGuid;
    foreach (item; me.inventory.all())
        if (item.entry == itemJerky)
            noteGuid = item.fullGuid;
    ByteWriter query;
    query.put(noteGuid);
    query.put(9301u);
    anduin.read();
    anduin.write(Opcode.CMSG_QUESTGIVER_QUERY_QUEST, query.data);
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_QUESTGIVER_QUEST_DETAILS));
    ByteWriter take;
    take.put(noteGuid);
    take.put(9301u);
    anduin.write(Opcode.CMSG_QUESTGIVER_ACCEPT_QUEST, take.data);
    assert(me.questStatus.get(9301, QuestStatus.init).status == QuestState.incomplete && me.inventory.count(itemJerky) == 0);
}

/// A timed quest: its end in the log; one at a time; failed with the timer's notice when its time is up.
unittest
{
    import core.time : msecs, MonoTime, seconds;
    import std.algorithm.searching : canFind;
    import dmangos.world.objects.movement : Position;
    import dmangos.protocol.opcodes;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.character.quests : Quest, QuestState, specialTimed;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.protocol.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    Quest q = {id: 9500, method: 2, maxLevel: 60, title: "Hurry", specialFlags: specialTimed | 0x02, limitTime: 60};
    context.worldData.quests.quests[9500] = q;
    Quest other = {id: 9501, method: 2, maxLevel: 60, title: "Hurry too", specialFlags: specialTimed, limitTime: 60};
    context.worldData.quests.quests[9501] = other;
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    anduin.read();
    auto me = cast(PlayerState) anduin.session.state;
    const start = context.unixTime;
    anduin.session.character.quests.add(context.worldData.quests.quests[9500]);
    assert(me.values[imported!"dmangos.world.character.quests".questLogField(0, imported!"dmangos.world.character.quests".questSlotTimer)] == start + 60, "its end in the log");
    assert(!anduin.session.character.quests.canTake(context.worldData.quests.quests[9501]), "one timed quest at a time");
    now += 30.seconds;
    anduin.session.update(30_000.msecs);
    assert(me.questStatus[9500].status == QuestState.incomplete);
    anduin.read();
    now += 31.seconds;
    anduin.session.update(31_000.msecs);
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_QUESTUPDATE_FAILEDTIMER));
    assert(me.questStatus[9500].status == QuestState.failed && me.questStatus[9500].timer == 0);
    assert(!anduin.session.character.quests.canComplete(9500));
}

/// `questgiver_greeting`: a giver's list of several quests is headed by its words and emote.
unittest
{
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.protocol.opcodes;
    import dmangos.world.character.quests : Quest, QuestGreeting;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    foreach (uint id; [9700, 9701])
    {
        Quest q = {id: id, method: 2, maxLevel: 60, title: "Errand"};
        q.reqCreatureOrGoId[0] = 6;
        q.reqCreatureOrGoCount[0] = 1;
        q.specialFlags = 0x20;
        context.worldData.quests.quests[id] = q;
        context.worldData.quests.creatureStarts[creatureTrainer] ~= id;
    }
    context.worldData.quests.greetings[creatureTrainer] = QuestGreeting("Hail, citizen.", 2, 0);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    anduin.read();
    const trainer = makeGuid(HighGuid.unit, creatureTrainer, trainerSpawn);
    import dmangos.world.creatures.creature : Creature;
    import dmangos.protocol.updatefields : UNIT_NPC_FLAGS;

    (cast(Creature) context.map(0).findObject(trainer)).values.set!UNIT_NPC_FLAGS(2u); // a quest giver only: no gossip
    ByteWriter hello;
    hello.put(trainer);
    anduin.write(Opcode.CMSG_QUESTGIVER_HELLO, hello.data);
    bool seen;
    foreach (packet; anduin.read())
        if (packet.opcode == Opcode.SMSG_QUESTGIVER_QUEST_LIST)
        {
            auto r = ByteReader(packet.body_);
            assert(r.read!ulong == trainer && r.readCString == "Hail, citizen.");
            r.read!uint;
            assert(r.read!uint == 2, "its emote");
            seen = true;
        }
    assert(seen);
}

/// An escort for the party: a member who takes it has the rest of the group asked to, and one who confirms has it too.
unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.bytes : ByteWriter;
    import dmangos.world.objects.movement : Position;
    import dmangos.protocol.opcodes;
    import dmangos.world.session.packets : ClientGroupName;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.character.quests : Quest, QuestState, QuestStatus, questFlagPartyAccept, questFlagSharable, specialTimed;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    Quest q = {id: 9310, method: 2, maxLevel: 60, questFlags: questFlagSharable | questFlagPartyAccept, title: "Escort"};
    q.specialFlags = 0x20 | specialTimed;
    q.limitTime = 900;
    context.worldData.quests.quests[9310] = q;
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto jaina = loggedIn(context, db, 8, "Jaina", Position(-8945, -132, 83.5f));
    auto varian = loggedIn(context, db, 9, "Varian", Position(-8946, -133, 83.5f));
    anduin.write(Opcode.CMSG_GROUP_INVITE, ClientGroupName("jaina"));
    jaina.write(Opcode.CMSG_GROUP_ACCEPT, null);
    anduin.write(Opcode.CMSG_GROUP_INVITE, ClientGroupName("varian"));
    varian.write(Opcode.CMSG_GROUP_ACCEPT, null);
    auto me = cast(PlayerState) anduin.session.state, him = cast(PlayerState) varian.session.state;
    me.questStatus[9310] = QuestStatus(9310, QuestState.incomplete);
    const deadline = context.unixTime + 300;
    me.questStatus[9310].timer = deadline;
    anduin.read();
    jaina.read();
    varian.read();

    // Jaina moves to a second node. Each side sees the same party and the other's presence.
    import dmangos.cluster.protocol : PartyQuest, PresenceEntry;
    import dmangos.world.social.group : Groups;
    import core.time : seconds;

    auto destination = newCreationContext(db);
    destination.worldData.quests.quests[q.id] = q;
    auto groupState = Groups.stateOf(context.groups.of(me.guid));
    destination.groups.mirror(groupState);
    auto relay = new TestPlayerRelay(context, destination);
    context.cluster.regionOwnerAround = (uint, Position, float) => destination.nodeId;
    jaina.session.update(5.seconds);
    assert(relay.remote !is null);
    context.remotePlayers.presence(2, Yes.full, [PresenceEntry(guid: 8)], null);
    destination.remotePlayers.presence(1, Yes.full, [PresenceEntry(guid: 7), PresenceEntry(guid: 9)], null);
    context.cluster.sendPartyQuest = (ushort node, const ref PartyQuest m) {
        assert(node == 2);
        destination.groupRelay.receivePartyQuest(m);
        return true;
    };
    destination.cluster.sendPartyQuest = (ushort node, const ref PartyQuest m) {
        assert(node == 1);
        context.groupRelay.receivePartyQuest(m);
        return true;
    };
    destination.cluster.deliverRemote = (ushort node, ulong guid, ushort op, const(ubyte)[] body_) {
        assert(node == 1);
        context.deliverTo(guid, cast(Opcode) op, body_);
    };
    jaina.read();

    // Shared with Jaina, who takes it: Varian is asked to take it as well.
    ByteWriter push;
    push.put(9310u);
    anduin.write(Opcode.CMSG_PUSHQUESTTOPARTY, push.data);
    assert(opcodesOf(jaina.read()).canFind(Opcode.SMSG_QUESTGIVER_QUEST_DETAILS), "offered across nodes");
    varian.read();
    ByteWriter accept;
    accept.put(me.guid);
    accept.put(9310u);
    jaina.write(Opcode.CMSG_QUESTGIVER_ACCEPT_QUEST, accept.data);
    assert(opcodesOf(varian.read()).canFind(Opcode.SMSG_QUEST_CONFIRM_ACCEPT), "asked");
    ByteWriter confirm;
    confirm.put(9310u);
    varian.write(Opcode.CMSG_QUEST_CONFIRM_ACCEPT, confirm.data);
    assert(him.questStatus.get(9310, QuestStatus.init).status == QuestState.incomplete, "taken");
    assert(relay.remote.character.state.questStatus[9310].timer == deadline);
    assert(him.questStatus[9310].timer == deadline);
}
