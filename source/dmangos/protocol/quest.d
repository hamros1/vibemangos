/**
 * The quest packets of the 1.12 client (docs/PROTOCOL.md): a quest giver's mark, list, details, request and
 * reward; a quest as the log shows it; the log's updates; refusals.
 */
module dmangos.protocol.quest;

import dmangos.serialization;
import dmangos.bytes : ByteWriter;
import dmangos.protocol.packet : Packet;
import dmangos.protocol.opcodes : Opcode;
import dmangos.protocol.npc : GossipQuestItem;

import dmangos.clientversion : isTbc;
import dmangos.clientversion : isWotlk;

/// A quest's objectives, reward choices, rewards and reputation rewards, at most.
enum uint questObjectives = 4, questRewardChoices = 6, questRewards = 4, questReputations = 5;

enum uint questFlagStayAlive = 0x01, questFlagPartyAccept = 0x02, questFlagSharable = 0x08,
    questFlagNoMoneyForXp = 0x100 /* 3.3.5a */, questFlagHiddenRewards = 0x200,
    questFlagAutoRewarded = 0x400, questFlagAutoAccept = 0x80000;

/// 3.3.5a's area of a quest on the world map (`quest_poi`): its objective (-1 where it is handed in), where, and its
/// outline in world coordinates (`quest_poi_point`).
struct QuestPoi
{
    uint id;
    int objectiveIndex;
    uint mapId, worldMapAreaId, floor, priority, flags;
    int[2][] points;
}

/// The honor a quest's packets name: 3.3.5a's client takes it in tenths (TrinityCore 3.3.5 `BuildQuestRewards`).
private enum uint honorTenths = isWotlk ? 10 : 1;

/// The display id of an item, for the reward and request lists (0 if unknown).
alias DisplayOf = uint delegate(uint item);

/**
 * 3.3.5a's number of a mark (TrinityCore 3.3.5 `QuestGiverStatus`; the client's `OnQuestGiverStatus` takes 0 to 10):
 * it put three low-level marks after `chat` (2). `status` is a 2.4.3 number; only the packet differs.
 */
ubyte wotlkQuestMark(uint status) pure nothrow @nogc @safe
{
    static immutable ubyte[9] marks = [0, 1, 2, 5, 6, 7, 8, 9, 10];
    return status < marks.length ? marks[status] : 0;
}

unittest
{
    assert(wotlkQuestMark(0) == 0 && wotlkQuestMark(2) == 2, "low-level available");
    assert(wotlkQuestMark(3) == 5 && wotlkQuestMark(6) == 8 && wotlkQuestMark(8) == 10, "incomplete, available, reward");
    assert(wotlkQuestMark(9) == 0);
}

/// `SMSG_QUESTGIVER_STATUS`: the mark over the quest giver `giver` (a `DialogStatus`).
Packet questgiverStatus(ulong giver, uint status)
{
    ByteWriter w;
    w.put(giver);
    static if (isWotlk)
        w.put(wotlkQuestMark(status));
    else static if (isTbc)
        w.put(cast(ubyte) status); // 2.4.3: a byte (CMaNGOS-tbc and OregonCore `SendQuestGiverStatus`)
    else
        w.put(status);
    return Packet(Opcode.SMSG_QUESTGIVER_STATUS, w.data);
}

/// A quest giver and its mark (a `DialogStatus`).
struct QuestMark
{
    ulong giver;
    uint status;
}

/// 2.4.3's and 3.3.5a's `SMSG_QUESTGIVER_STATUS_MULTIPLE`: the marks of all those in sight (2.4.3's each a byte, as
/// its single mark: CMaNGOS-tbc `HandleQuestgiverStatusMultipleQuery`).
Packet questgiverStatusMultiple(const(QuestMark)[] marks)
{
    ByteWriter w;
    w.put(cast(uint) marks.length);
    foreach (mark; marks)
    {
        w.put(mark.giver);
        static if (isWotlk)
            w.put(wotlkQuestMark(mark.status));
        else
            w.put(cast(ubyte) mark.status);
    }
    return Packet(Opcode.SMSG_QUESTGIVER_STATUS_MULTIPLE, w.data);
}

unittest
{
    // (3.3.5a's mark 10 for "a reward"; 2.4.3's its own 8)
    enum ubyte reward = isWotlk ? 10 : 8;
    assert(questgiverStatusMultiple([QuestMark(7, 8)]).body_ == [1, 0, 0, 0, 7, 0, 0, 0, 0, 0, 0, 0, reward]);
}

/// `SMSG_QUESTGIVER_QUEST_LIST`: the quests `giver` has for the player, under its greeting.
Packet questgiverQuestList(ulong giver, string greeting, uint emoteDelay, uint emote, const(GossipQuestItem)[] quests)
{
    ByteWriter w;
    w.put(giver);
    w.putCString(greeting);
    w.put(emoteDelay);
    w.put(emote);
    import dmangos.protocol.npc : maxGossipEntries;

    if (quests.length > maxGossipEntries) // (the client's list holds no more)
        quests = quests[0 .. maxGossipEntries];
    w.put(cast(ubyte) quests.length);
    foreach (item; quests)
    {
        w.put(item.quest);
        w.put(item.icon);
        w.put(cast(uint) item.level);
        static if (isWotlk)
        {
            w.put(item.flags);
            w.put(item.repeatable);
        }
        w.putCString(item.title);
    }
    return Packet(Opcode.SMSG_QUESTGIVER_QUEST_LIST, w.data);
}

/// The reward items: id, count, display.
private void putRewardItems(ref ByteWriter w, const(uint)[] ids, const(uint)[] counts, scope DisplayOf displayOf)
{
    uint n;
    foreach (id; ids)
        if (id)
            ++n;
    w.put(n);
    foreach (i, id; ids)
        if (id)
        {
            w.put(id);
            w.put(counts[i]);
            w.put(displayOf(id));
        }
}

/**
 * 3.3.5a's reward tail (the details, the offer, the quest query): the title, talents, arena points and the
 * reputations (`putWotlkReputations`)
 * (TrinityCore 3.3.5's `QuestGiverQuestDetails`, `QuestGiverOfferRewardMessage`, `QueryQuestInfoResponse`).
 */
private void putWotlkRewardTail(Quest)(ref ByteWriter w, const ref Quest quest)
{
    w.put(quest.charTitleId);
    w.put(quest.rewTalents);
    w.put(0u); // arena points
    w.put(0u); // the reputation flags
    putWotlkReputations(w, quest);
}

/**
 * 3.3.5a's five reputation rewards: the factions, the value ids, the overrides. The client shows one only if its value
 * id names a `QuestFactionReward.dbc` amount (the id's sign picks the row), and then takes the override, in hundredths,
 * if any (baaronz/decomp `CGQuestInfo::ProcessQuestLogRewardFactions`). Ours are whole points: id 1 (or -1 for a
 * loss), and the points in hundredths.
 */
private void putWotlkReputations(Quest)(ref ByteWriter w, const ref Quest quest)
{
    foreach (f; quest.rewRepFaction)
        w.put(f);
    foreach (v; quest.rewRepValue)
        w.put(v > 0 ? 1 : v < 0 ? -1 : 0);
    foreach (v; quest.rewRepValue)
        w.put(v * 100);
}

static if (isWotlk)
{
    /**
     * 3.3.5a's quest dialogs, as the client reads them (baaronz/decomp `OnQuestGiverQuestDetails`,
     * `OnQuestGiverRequestItems`, `OnQuestGiverOfferReward`; TrinityCore 3.3.5's writers): an informing unit, a
     * launched byte, the quest's flags, the suggested players, the experience and the reward tail; counts the client
     * bounds its arrays by, so a short packet is a crash.
     */
    private Packet wotlkQuestDetails(Quest)(const ref Quest quest, ulong giver, bool autoLaunched,
        scope DisplayOf displayOf, int money, uint honor, uint xp, bool autoAccepted)
    {
        ByteWriter w;
        w.put(giver);
        w.put(0UL); // the informing unit (a quest shared by another player)
        w.put(quest.id);
        w.putCString(quest.title);
        w.putCString(quest.details);
        w.putCString(quest.objectives);
        w.put(ubyte(autoLaunched));
        w.put(autoAccepted ? quest.questFlags : quest.questFlags & ~questFlagAutoAccept);
        w.put(quest.suggestedPlayers);
        w.put(ubyte(0)); // start cheat
        if (quest.questFlags & questFlagHiddenRewards)
        {
            w.put(0u);
            w.put(0u);
            w.put(0u);
        }
        else
        {
            putRewardItems(w, quest.rewChoiceItemId[], quest.rewChoiceItemCount[], displayOf);
            putRewardItems(w, quest.rewItemId[], quest.rewItemCount[], displayOf);
            w.put(cast(uint) money);
        }
        w.put(xp);
        w.put(honor * honorTenths);
        w.put(0.0f); // the honor multiplier (ours is in `honor`)
        w.put(quest.rewSpell);
        w.put(quest.rewSpellCast);
        putWotlkRewardTail(w, quest);
        uint emotes;
        foreach (e; quest.detailsEmote)
            if (e)
                ++emotes;
        w.put(emotes);
        foreach (i; 0 .. emotes)
        {
            w.put(quest.detailsEmote[i]);
            w.put(quest.detailsEmoteDelay[i]);
        }
        return Packet(Opcode.SMSG_QUESTGIVER_QUEST_DETAILS, w.data);
    }

    /// ditto
    private Packet wotlkOfferReward(Quest)(const ref Quest quest, ulong giver, bool autoLaunched,
        scope DisplayOf displayOf, int money, uint honor, uint xp)
    {
        ByteWriter w;
        w.put(giver);
        w.put(quest.id);
        w.putCString(quest.title);
        w.putCString(quest.offerRewardText);
        w.put(ubyte(autoLaunched));
        w.put(quest.questFlags);
        w.put(quest.suggestedPlayers);
        uint emotes;
        foreach (e; quest.offerRewardEmote)
        {
            if (e == 0)
                break;
            ++emotes;
        }
        w.put(emotes);
        foreach (i; 0 .. emotes)
        {
            w.put(quest.offerRewardEmoteDelay[i]);
            w.put(quest.offerRewardEmote[i]);
        }
        putRewardItems(w, quest.rewChoiceItemId[], quest.rewChoiceItemCount[], displayOf);
        putRewardItems(w, quest.rewItemId[], quest.rewItemCount[], displayOf);
        w.put(cast(uint) money);
        w.put(xp);
        w.put(honor * honorTenths);
        w.put(0.0f); // the honor multiplier (ours is in `honor`)
        w.put(0u);   // (read, not used)
        w.put(quest.rewSpell);
        w.put(quest.rewSpellCast);
        putWotlkRewardTail(w, quest);
        return Packet(Opcode.SMSG_QUESTGIVER_OFFER_REWARD, w.data);
    }

    /// 3.3.5a's quest query reply (TrinityCore 3.3.5's `QueryQuestInfoResponse`; the client's `QuestCache::Unpack`
    /// reads the texts unbounded into fixed buffers: they are cut to fit).
    private Packet wotlkQuestQueryResponse(Quest)(const ref Quest quest)
    {
        static string cut(string text, size_t most) { return text.length > most ? text[0 .. most] : text; }

        ByteWriter w;
        const hidden = (quest.questFlags & questFlagHiddenRewards) != 0;
        w.put(quest.id);
        w.put(quest.method);
        w.put(cast(uint) quest.questLevel);
        w.put(quest.minLevel);
        w.put(cast(uint) quest.zoneOrSort);
        w.put(quest.type);
        w.put(quest.suggestedPlayers);
        w.put(quest.repObjectiveFaction);
        w.put(quest.repObjectiveValue);
        w.put(0u);
        w.put(0u); // (the other side's objective faction and value)
        w.put(quest.nextQuestInChain);
        w.put(quest.rewXpDifficulty);
        w.put(hidden ? 0u : cast(uint) quest.rewOrReqMoney);
        w.put(quest.rewMoneyMaxLevel);
        w.put(quest.rewSpell);
        w.put(quest.rewSpellCast);
        w.put(0u);   // honor
        w.put(cast(float) quest.rewHonorableKills); // the honor multiplier
        w.put(quest.srcItemId);
        w.put(quest.questFlags);
        w.put(quest.charTitleId);
        w.put(quest.playersToKill);
        w.put(quest.rewTalents);
        w.put(0u); // arena points
        w.put(0u); // the reputation flags
        foreach (i; 0 .. questRewards)
        {
            w.put(hidden ? 0u : quest.rewItemId[i]);
            w.put(hidden ? 0u : quest.rewItemCount[i]);
        }
        foreach (i; 0 .. questRewardChoices)
        {
            w.put(hidden ? 0u : quest.rewChoiceItemId[i]);
            w.put(hidden ? 0u : quest.rewChoiceItemCount[i]);
        }
        putWotlkReputations(w, quest);
        w.put(quest.pointMapId);
        w.put(quest.pointX);
        w.put(quest.pointY);
        w.put(quest.pointOpt);
        w.putCString(quest.title);
        w.putCString(cut(quest.objectives, 2047));
        w.putCString(quest.details);
        w.putCString(quest.endText);
        w.putCString(""); // the completion log text
        foreach (i; 0 .. questObjectives)
        {
            const target = quest.reqCreatureOrGoId[i];
            w.put(target < 0 ? (cast(uint) -target) | 0x80000000 : cast(uint) target);
            w.put(quest.reqCreatureOrGoCount[i]);
            w.put(quest.reqSourceId[i]);
            w.put(quest.reqSourceCount[i]);
        }
        enum wotlkItemObjectives = 6; // (3.3.5a asks six items; the data has four)
        foreach (i; 0 .. wotlkItemObjectives)
        {
            w.put(i < questObjectives ? quest.reqItemId[i] : 0u);
            w.put(i < questObjectives ? quest.reqItemCount[i] : 0u);
        }
        foreach (i; 0 .. questObjectives)
            w.putCString(cut(quest.objectiveText[i], 255));
        return Packet(Opcode.SMSG_QUEST_QUERY_RESPONSE, w.data);
    }
}

/// `SMSG_QUESTGIVER_QUEST_DETAILS`: a quest's details, with the accept button if `activateAccept`. (`quest`, here and
/// below: a `dmangos.world.character.quests.Quest`. `money`, `honor`, `xp`: what it gives this player; 1.12's window
/// shows neither, 2.4.3's honor alone.)
Packet questDetails(Quest)(const ref Quest quest, ulong giver, bool activateAccept, scope DisplayOf displayOf,
    int money, uint honor = 0, uint xp = 0, bool autoAccepted = false)
{
    static if (isWotlk)
        return wotlkQuestDetails(quest, giver, activateAccept, displayOf, money, honor, xp, autoAccepted);
    else
    {
    ByteWriter w;
    w.put(giver);
    w.put(quest.id);
    w.putCString(quest.title);
    w.putCString(quest.details);
    w.putCString(quest.objectives);
    w.put(uint(activateAccept));
    static if (isTbc)
        w.put(quest.suggestedPlayers); // 2.4.3 (CMaNGOS-tbc, OregonCore `SendQuestGiverQuestDetails`)
    if (quest.questFlags & questFlagHiddenRewards)
    {
        w.put(0u);
        w.put(0u);
        w.put(0u);
    }
    else
    {
        putRewardItems(w, quest.rewChoiceItemId[], quest.rewChoiceItemCount[], displayOf);
        putRewardItems(w, quest.rewItemId[], quest.rewItemCount[], displayOf);
        w.put(cast(uint) money);
    }
    static if (isTbc)
        w.put(honor * 10); // 2.4.3: the honor rewarded, times 10 (CMaNGOS-tbc, OregonCore)
    w.put(quest.rewSpell);
    static if (isTbc)
    {
        w.put(quest.rewSpellCast);
        w.put(quest.charTitleId); // 2.4.3: the title rewarded (OregonCore `GossipDef.cpp`)
    }
    uint emotes;
    foreach (e; quest.detailsEmote)
        if (e)
            ++emotes;
    w.put(emotes);
    foreach (i; 0 .. emotes)
    {
        w.put(quest.detailsEmote[i]);
        w.put(quest.detailsEmoteDelay[i]);
    }
    return Packet(Opcode.SMSG_QUESTGIVER_QUEST_DETAILS, w.data);
    }
}

/// `SMSG_QUESTGIVER_REQUEST_ITEMS`: what the ender asks for; `completable` lights its button.
Packet questRequestItems(Quest)(const ref Quest quest, ulong giver, bool completable, bool closeOnCancel,
    scope DisplayOf displayOf)
{
    ByteWriter w;
    w.put(giver);
    w.put(quest.id);
    w.putCString(quest.title);
    w.putCString(quest.requestItemsText);
    w.put(completable ? quest.completeEmoteDelay : quest.incompleteEmoteDelay);
    w.put(completable ? quest.completeEmote : quest.incompleteEmote);
    w.put(uint(closeOnCancel));
    static if (isWotlk)
        w.put(quest.questFlags); // 3.3.5a: the quest's flags (`OnQuestGiverRequestItems`; without it a crash)
    static if (isTbc)
        w.put(quest.suggestedPlayers); // 2.4.3 (CMaNGOS-tbc `SendQuestGiverRequestItems`)
    w.put(quest.rewOrReqMoney < 0 ? cast(uint) -quest.rewOrReqMoney : 0u);
    w.put(quest.reqItemsCount);
    foreach (i; 0 .. questObjectives)
        if (quest.reqItemId[i])
        {
            w.put(quest.reqItemId[i]);
            w.put(quest.reqItemCount[i]);
            w.put(displayOf(quest.reqItemId[i]));
        }
    static if (!isTbc)
        w.put(0x02u); // (2.4.3's has no 0x02, CMaNGOS-tbc and OregonCore)
    w.put(completable ? 0x03u : 0u);
    w.put(0x04u);
    w.put(0x08u);
    w.put(0x10u);
    return Packet(Opcode.SMSG_QUESTGIVER_REQUEST_ITEMS, w.data);
}

/// `SMSG_QUESTGIVER_OFFER_REWARD`: the reward the ender offers.
/// (`honor`, `xp`: as `questDetails`'s.)
Packet questOfferReward(Quest)(const ref Quest quest, ulong giver, bool enableNext, scope DisplayOf displayOf,
    int money, uint honor = 0, uint xp = 0)
{
    static if (isWotlk)
        return wotlkOfferReward(quest, giver, enableNext, displayOf, money, honor, xp);
    else
    {
    ByteWriter w;
    w.put(giver);
    w.put(quest.id);
    w.putCString(quest.title);
    w.putCString(quest.offerRewardText);
    w.put(uint(enableNext));
    static if (isTbc)
        w.put(quest.suggestedPlayers); // 2.4.3 (CMaNGOS-tbc `SendQuestGiverOfferReward`)
    uint emotes;
    foreach (e; quest.offerRewardEmote)
    {
        if (e == 0)
            break;
        ++emotes;
    }
    w.put(emotes);
    foreach (i; 0 .. emotes)
    {
        w.put(quest.offerRewardEmoteDelay[i]);
        w.put(quest.offerRewardEmote[i]);
    }
    putRewardItems(w, quest.rewChoiceItemId[], quest.rewChoiceItemCount[], displayOf);
    putRewardItems(w, quest.rewItemId[], quest.rewItemCount[], displayOf);
    w.put(cast(uint) money);
    static if (isTbc)
    {
        w.put(honor * 10); // the honor rewarded, times 10
        w.put(0x08u); // (a constant, in both cores)
    }
    w.put(quest.rewSpell);
    w.put(quest.rewSpellCast);
    static if (isTbc)
        w.put(quest.charTitleId); // the title rewarded
    return Packet(Opcode.SMSG_QUESTGIVER_OFFER_REWARD, w.data);
    }
}

/// `SMSG_QUEST_QUERY_RESPONSE`: the quest as the log shows it.
Packet questQueryResponse(Quest)(const ref Quest quest, uint honor = 0)
{
    static if (isWotlk)
        return wotlkQuestQueryResponse(quest);
    else
    {
    ByteWriter w;
    w.put(quest.id);
    w.put(quest.method);
    w.put(cast(uint) quest.questLevel);
    w.put(cast(uint) quest.zoneOrSort);
    w.put(quest.type);
    static if (isTbc)
        w.put(quest.suggestedPlayers); // 2.4.3 (CMaNGOS-tbc, OregonCore `SendQuestQueryResponse`)
    w.put(quest.repObjectiveFaction);
    w.put(quest.repObjectiveValue);
    w.put(0u);
    w.put(0u);
    w.put(quest.nextQuestInChain);
    const hidden = (quest.questFlags & questFlagHiddenRewards) != 0;
    w.put(hidden ? 0u : cast(uint) quest.rewOrReqMoney);
    w.put(quest.rewMoneyMaxLevel);
    w.put(quest.rewSpell);
    static if (isTbc)
    {
        w.put(quest.rewSpellCast);
        w.put(honor); // the honor rewarded (not times 10 here: CMaNGOS-tbc, OregonCore)
    }
    w.put(quest.srcItemId);
    w.put(quest.questFlags);
    static if (isTbc)
        w.put(quest.charTitleId); // the title rewarded
    foreach (i; 0 .. questRewards)
    {
        w.put(hidden ? 0u : quest.rewItemId[i]);
        w.put(hidden ? 0u : quest.rewItemCount[i]);
    }
    foreach (i; 0 .. questRewardChoices)
    {
        w.put(hidden ? 0u : quest.rewChoiceItemId[i]);
        w.put(hidden ? 0u : quest.rewChoiceItemCount[i]);
    }
    w.put(quest.pointMapId);
    w.put(quest.pointX);
    w.put(quest.pointY);
    w.put(quest.pointOpt);
    w.putCString(quest.title);
    w.putCString(quest.objectives);
    w.putCString(quest.details);
    w.putCString(quest.endText);
    foreach (i; 0 .. questObjectives)
    {
        const target = quest.reqCreatureOrGoId[i];
        w.put(target < 0 ? (cast(uint) -target) | 0x80000000 : cast(uint) target);
        w.put(quest.reqCreatureOrGoCount[i]);
        w.put(quest.reqItemId[i]);
        w.put(quest.reqItemCount[i]);
    }
    foreach (i; 0 .. questObjectives)
        w.putCString(quest.objectiveText[i]);
    return Packet(Opcode.SMSG_QUEST_QUERY_RESPONSE, w.data);
    }
}

/// `SMSG_QUESTGIVER_QUEST_INVALID`: the quest cannot be taken, for `reason` (`invalidAlreadyOn`, ...).
Packet questInvalid(uint reason)
{
    ByteWriter w;
    w.put(reason);
    return Packet(Opcode.SMSG_QUESTGIVER_QUEST_INVALID, w.data);
}

/// `SMSG_QUESTLOG_FULL`
Packet questLogFull()
{
    return Packet(Opcode.SMSG_QUESTLOG_FULL, null);
}

/// `SMSG_QUESTUPDATE_COMPLETE`: the quest's objectives are done.
Packet questUpdateComplete(uint quest)
{
    ByteWriter w;
    w.put(quest);
    return Packet(Opcode.SMSG_QUESTUPDATE_COMPLETE, w.data);
}

/// `SMSG_QUESTUPDATE_FAILED`, or `SMSG_QUESTUPDATE_FAILEDTIMER` for a timed quest whose time ran out.
Packet questUpdateFailed(uint quest, bool timed)
{
    ByteWriter w;
    w.put(quest);
    return Packet(timed ? Opcode.SMSG_QUESTUPDATE_FAILEDTIMER : Opcode.SMSG_QUESTUPDATE_FAILED, w.data);
}

/**
 * `SMSG_QUESTGIVER_QUEST_COMPLETE`: the quest was turned in, for `xp` and `money`, with the items `itemIds`
 * (and `itemCounts`) given, the empty ids left out.
 */
Packet questComplete(uint quest, uint xp, uint money, const(uint)[] itemIds = null, const(uint)[] itemCounts = null,
    uint honor = 0)
{
    ByteWriter w;
    w.put(quest);
    static if (isWotlk)
    {
        // 3.3.5a: the experience, money, honor, bonus talents and arena points; no items (the client's
        // `OnQuestGiverQuestComplete`, baaronz/decomp)
        w.put(xp);
        w.put(money);
        w.put(honor * honorTenths);
        w.put(0u);
        w.put(0u);
    }
    else
    {
        w.put(0x03u);
        w.put(xp);
        w.put(money);
        static if (isTbc)
            w.put(honor); // 2.4.3 (2.3.0's): the honor rewarded (CMaNGOS-tbc `SendQuestReward`)
        uint n;
        foreach (id; itemIds)
            if (id)
                ++n;
        w.put(n);
        foreach (i, id; itemIds)
            if (id)
            {
                w.put(id);
                w.put(itemCounts[i]);
            }
    }
    return Packet(Opcode.SMSG_QUESTGIVER_QUEST_COMPLETE, w.data);
}

/// `SMSG_QUEST_CONFIRM_ACCEPT`: `sharer` started an escort quest the player may join.
Packet questConfirmAccept(uint quest, string title, ulong sharer)
{
    ByteWriter w;
    w.put(quest);
    w.putCString(title);
    w.put(sharer);
    return Packet(Opcode.SMSG_QUEST_CONFIRM_ACCEPT, w.data);
}

/**
 * `SMSG_QUESTUPDATE_ADD_KILL`: one more of the quest's objective `target` (a creature, or a game object: negative)
 * is done, `count` of `required`, by `guid`.
 */
Packet questUpdateAddKill(uint quest, int target, uint count, uint required, ulong guid)
{
    ByteWriter w;
    w.put(quest);
    // A game object's entry as the client expects it: with the high bit.
    w.put(target < 0 ? cast(uint)(-target) | 0x8000_0000 : cast(uint) target);
    w.put(count);
    w.put(required);
    w.put(guid);
    return Packet(Opcode.SMSG_QUESTUPDATE_ADD_KILL, w.data);
}

/// `SMSG_QUESTUPDATE_ADD_PVP_KILL` (3.3.5a): `count` of the `required` players are killed.
Packet questUpdateAddPlayerKill(uint quest, uint count, uint required)
{
    ByteWriter w;
    w.put(quest);
    w.put(count);
    w.put(required);
    return Packet(Opcode.SMSG_QUESTUPDATE_ADD_PVP_KILL, w.data);
}

/// `SMSG_QUESTUPDATE_ADD_ITEM`: `added` more of the quest item `item`.
Packet questUpdateAddItem(uint item, uint added)
{
    ByteWriter w;
    w.put(item);
    w.put(added);
    return Packet(Opcode.SMSG_QUESTUPDATE_ADD_ITEM, w.data);
}

/// `MSG_QUEST_PUSH_RESULT`: how `who` took a quest shared with it (`result`).
Packet questPushResult(ulong who, ubyte result)
{
    ByteWriter w;
    w.put(who);
    w.put(result);
    return Packet(Opcode.MSG_QUEST_PUSH_RESULT, w.data);
}

/// A quest at a quest giver: `CMSG_QUESTGIVER_QUERY_QUEST`, `CMSG_QUESTGIVER_ACCEPT_QUEST`,
/// `CMSG_QUESTGIVER_COMPLETE_QUEST`, `CMSG_QUESTGIVER_REQUEST_REWARD`
struct ClientQuestgiverQuest
{
    ulong guid; /// the quest giver
    uint id;
}

/// `CMSG_QUEST_QUERY`, `CMSG_QUEST_CONFIRM_ACCEPT`, `CMSG_PUSHQUESTTOPARTY`
struct ClientQuestId
{
    uint id;
}

/// `CMSG_QUESTGIVER_CHOOSE_REWARD`
struct ClientQuestgiverChooseReward
{
    ulong guid;
    uint id;
    uint reward;
}

/// `MSG_QUEST_PUSH_RESULT`
struct ClientQuestPushResult
{
    ulong unused;
    ubyte result;
}

/// `CMSG_QUESTLOG_SWAP_QUEST`
struct ClientQuestLogSwapQuest
{
    ubyte a;
    ubyte b;
}

/// `CMSG_QUESTLOG_REMOVE_QUEST`
struct ClientQuestLogRemoveQuest
{
    ubyte slot;
}

/// 3.3.5a's `CMSG_QUEST_POI_QUERY`: the quests whose map areas the client lacks (it asks for 25 at most).
struct ClientQuestPoiQuery
{
    @LengthPrefix!uint uint[] quests;
}

/**
 * 3.3.5a's `SMSG_QUEST_POI_QUERY_RESPONSE`: each quest asked, and its areas (`quest_poi`): id, objective (-1 where
 * it is handed in), map, world map area, floor, priority, flags, then its outline's points (baaronz/decomp
 * `CGQuestLog::HandlePOIQueryResponse`). A quest with none has a count of 0.
 */
Packet questPoiResponse(const(uint)[] quests, scope const(QuestPoi)[] delegate(uint quest) poisOf)
{
    ByteWriter w;
    w.put(cast(uint) quests.length);
    foreach (quest; quests)
    {
        const pois = poisOf(quest);
        w.put(quest);
        w.put(cast(uint) pois.length);
        foreach (ref poi; pois)
        {
            w.put(poi.id);
            w.put(poi.objectiveIndex);
            w.put(poi.mapId);
            w.put(poi.worldMapAreaId);
            w.put(poi.floor);
            w.put(poi.priority);
            w.put(poi.flags);
            w.put(cast(uint) poi.points.length);
            foreach (point; poi.points)
            {
                w.put(point[0]);
                w.put(point[1]);
            }
        }
    }
    return Packet(Opcode.SMSG_QUEST_POI_QUERY_RESPONSE, w.data);
}

/// 3.3.5a's `SMSG_QUERY_QUESTS_COMPLETED_RESPONSE`: the quests handed in, a count and their ids (the cores' estimate,
/// TrinityCore 3.3.5 `HandleQueryQuestsCompleted`).
Packet questsCompleted(const(uint)[] quests)
{
    ByteWriter w;
    w.put(cast(uint) quests.length);
    foreach (quest; quests)
        w.put(quest);
    return Packet(Opcode.SMSG_QUERY_QUESTS_COMPLETED_RESPONSE, w.data);
}

unittest
{
    const poi = QuestPoi(0, -1, 0, 23, 0, 0, 1, [[2148, -5252]]);
    const(QuestPoi)[] of(uint quest) { return quest == 1 ? [poi] : null; }
    const packet = questPoiResponse([1, 2], &of);
    assert(packet.body_.length == 4 + (8 + 7 * 4 + 4 + 8) + 8);
    assert(questsCompleted([5, 6]).body_ == [2, 0, 0, 0, 5, 0, 0, 0, 6, 0, 0, 0]);
}
