/**
 * A player's reputations in the world: loading and saving them, their packets, the reputation
 * kills and quests give, and the client's faction opcodes, mixed into
 * `dmangos.world.session.Character`.
 *
 * Kills give the reputations of `creature_onkill_reputation` (shared in a group like experience,
 * half to the team faction where it says so, up to its rank cap); quests their `RewRepFaction`
 * ones. Less for kills grey to the player and gains from quests at least 6 levels below it, down to
 * `rate_reputation_lowlevel_kill` and `_quest`; `reputation_reward_rate` scales each faction's.
 * The client sets war, the inactive list and the watched faction itself.
 */
module dmangos.world.character.reputationhandlers;

import std.typecons : Flag, No, Yes;

import dmangos.protocol.reputation : ClientFactionFlag, ClientSetWatchedFaction;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.protocol.packet : Packet;

/// See the module documentation.
final class Reputations
{
    import dmangos.world.combat.honor : Honor;
    import dmangos.world.combat.combathandlers : Melee;
    import dmangos.world.character.questhandlers : QuestLog;
    import dmangos.world.character.roles : peer, PlayerInWorld;
    import dmangos.world.session : Handles, WorldState;

    import dmangos.world.core.worldenvironment : WorldEnvironment;

    private PlayerInWorld me;
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        Honor honor;
        Melee melee;
        QuestLog quests;
    }

    private WorldEnvironment env;

    ///
    this(PlayerInWorld me, WorldEnvironment env)
    {
        this.me = me;
        this.env = env;
    }

    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.log : info;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.character.experience : isGray;
    import dmangos.protocol.opcodes;
    import dmangos.world.character.quests : Quest, questReputations, QuestState;
    import dmangos.world.combat.relations : ReputationRank;
    import dmangos.world.character.reputation;
    import dmangos.protocol.updatefields;

    /// `ReputationSource`
    enum ReputationSource { kill, quest, spell }

    /// The reputations loaded from the database, for a player made from its saved character.
    package Reputation loadedReputation(uint guid, ubyte race, ubyte classId)
    {
        auto reputation = new Reputation(env.clientData, 1u << (race - 1), 1u << (classId - 1));
        reputation.load(env.worldDatabase.loadReputation(guid));
        return reputation;
    }

    /// Saves the factions that changed.
    package(dmangos.world) void saveReputation()
    {
        if (me.state is null || me.state.reputation is null)
            return;
        const rows = me.state.reputation.takeChanged();
        if (rows.length)
            env.worldDatabase.saveReputation(me.state.lowGuid, rows);
    }

    /// The whole list, as `SMSG_INITIALIZE_FACTIONS`.
    package Packet initialReputations()
    {
        import dmangos.protocol.reputation : FactionLine, initializeFactions;

        FactionLine[] lines;
        foreach (ref s; me.state.reputation.states)
        {
            lines ~= FactionLine(cast(ubyte)(s.exists ? s.flags : 0), s.exists ? s.standing : 0);
            s.needSend = false;
        }
        assert(lines.length == reputationListSize);
        me.state.reputation.made = null;
        return initializeFactions(lines);
    }

    /**
     * The factions newly in the list, then the standings changed,
     * `first` (the one changed on purpose) leading.
     */
    void sendReputationChanges(int first)
    {
        auto rep = me.state.reputation;
        import dmangos.protocol.reputation : factionStanding, factionVisible, StandingChange;

        foreach (id; rep.made)
            me.deliver(factionVisible(id));
        rep.made = null;
        StandingChange[] changes;
        void add(size_t id)
        {
            changes ~= StandingChange(cast(uint) id, rep.states[id].standing);
            rep.states[id].needSend = false;
        }
        if (first >= 0 && first < reputationListSize && rep.states[first].exists)
            add(first);
        foreach (id, ref s; rep.states)
            if (s.exists && s.needSend)
                add(id);
        if (changes.length == 0)
            return;
        me.deliver(factionStanding(changes));
    }

    /**
     * `amount` more with `faction` (its related factions sharing unless `noSpillover`); the client told; quests waiting on the standing looked at.
     */
    package(dmangos.world) void modifyReputation(uint faction, int amount, bool noSpillover = false)
    {
        const entry = env.clientData.factions.lookup(faction);
        if (entry is null || me.state.reputation is null)
            return;
        me.state.reputation.change(entry, amount, true, env.worldData.spillovers, noSpillover);
        sendReputationChanges(entry.reputationListId);
        reputationChanged(faction);
    }

    /// The standing with `faction` becomes `standing`, unless it is as high already; its related factions share in it.
    package(dmangos.world) bool raiseTo(uint faction, int standing)
    {
        const entry = env.clientData.factions.lookup(faction);
        if (entry is null || me.state.reputation is null || me.state.reputation.standingWith(entry) >= standing)
            return false;
        me.state.reputation.change(entry, standing, incremental: false, env.worldData.spillovers);
        sendReputationChanges(entry.reputationListId);
        reputationChanged(faction);
        return true;
    }

    /// A standing changed: a quest whose objective is this standing completes when it is reached.
    void reputationChanged(uint faction)
    {
        foreach (id, ref q; me.state.questStatus)
            if (q.status == QuestState.incomplete)
                if (const quest = env.worldData.quests.quest(id))
                    if (quest.repObjectiveFaction == faction && quests.canComplete(id))
                        quests.completeQuest(id);
    }

    /// The reputation `rep` from `source` is worth to this player: less for low levels, scaled by the rates.
    int reputationGain(ReputationSource source, int rep, uint faction, uint level)
    {
        import std.algorithm.comparison : max;

        import std.math : lround;
        // The auras' share (`MOD_REPUTATION_GAIN`: Diplomacy; for kills `MOD_FACTION_REPUTATION_GAIN` by faction) and
        // the cut for low levels are of gains only: the tooltips speak of "reputation gains", and a loss on Classic is
        // the plain amount (measured by VMaNGOS).
        import dmangos.world.spells.ids : AuraType;

        float percent = 100;
        if (rep > 0)
        {
            percent += me.state.auras.total(AuraType.modReputationGain);
            if (source == ReputationSource.kill)
                percent += me.state.auras.totalByMisc(AuraType.modFactionReputationGain, cast(int) faction);
        }
        const current = me.state.level;
        if (level > 0 && rep > 0)
        {
            // A grey kill: a fifth (Wowpedia "Reputation": "Grey mobs used to give 20% of the normal reputation
            // until the release of Patch 3.0.8").
            if (source == ReputationSource.kill && isGray(current, level))
                percent *= env.settings.rateReputationLowLevelKill;
            else if (source == ReputationSource.quest && current > level + 5)
                percent *= max(env.settings.rateReputationLowLevelQuest, 1.0f - 0.2f * (current - (level + 5)));
        }
        if (percent <= 0)
            return 0;
        if (const rates = faction in env.worldData.reputationRates)
        {
            const rate = (*rates)[source == ReputationSource.quest ? 0 : source == ReputationSource.kill ? 1 : 2];
            if (rate <= 0)
                return 0;
            percent *= rate;
        }
        // To the nearest: Diplomacy makes 8 of 7 (TrinityCore issue 16213, measured on retail).
        return cast(int) lround(env.settings.rateReputationGain * rep * percent / 100.0f);
    }

    static if (isWotlk)
    /**
     * Whom this player champions here, 0 nobody: 3.3.5a's tabards of the Argent Crusade, the Knights of the Ebon Blade,
     * the Kirin Tor and the Wyrmrest Accord have it earn their reputation in the dungeons of level 80 (the tooltips;
     * TrinityCore 3.3.5 `Player::RewardReputation`).
     */
    private uint championedHere()
    {
        static immutable uint[2][] champions = [[57_819, 1106], [57_820, 1098], [57_821, 1090], [57_822, 1091]];
        enum uint championLevel = 80, raidType = 2;
        foreach (champion; champions)
            if (me.state.auras.find(champion[0]) !is null && me.map !is null)
                foreach (ref dungeon; env.clientData.lfgDungeons.rows)
                    if (dungeon.mapId == me.map.id && dungeon.difficulty == me.map.difficulty
                            && dungeon.targetLevel == championLevel && dungeon.type != raidType)
                        return champion[1];
        return 0;
    }

    /// What a kill does to the factions it concerns.
    package(dmangos.world) void rewardKillReputation(Creature victim, float rate)
    {
        rewardKillReputation(victim.template_.entry, victim.values.level, rate);
    }

    /// ditto, by the creature's entry and level (a kill on another node)
    package(dmangos.world) void rewardKillReputation(uint creatureEntry, uint level, float rate)
    {
        import std.math : lround;
        import dmangos.world.data.clientdata : Team;

        const onKill = creatureEntry in env.worldData.onKillReputation;
        if (onKill is null || me.state.reputation is null)
            return;
        const team = env.clientData.teamForRace(me.state.race);
        static if (isWotlk)
            const championed = championedHere();
        else
            enum uint championed = 0;
        foreach (i; 0 .. 2)
        {
            if (!onKill.faction[i] || (onKill.teamDependent && team != (i == 0 ? Team.alliance : Team.horde)))
                continue;
            const faction = championed ? championed : onKill.faction[i];
            const amount = cast(int) lround(reputationGain(ReputationSource.kill, onKill.value[i], faction, level) * rate);
            const entry = env.clientData.factions.lookup(faction);
            if (entry is null || me.state.reputation.rankWith(entry) > onKill.maxStanding[i])
                continue;
            modifyReputation(faction, amount);
            // Team factions get half (Wiki).
            if (onKill.teamAward[i] && entry.team)
                modifyReputation(entry.team, amount / 2);
        }
    }

    /// The reputation a quest turned in gives.
    package(dmangos.world) void rewardQuestReputation(const ref Quest quest)
    {
        const level = quest.questLevel > 0 ? cast(uint) quest.questLevel : me.state.level;
        foreach (i; 0 .. questReputations)
            if (quest.rewRepFaction[i] && quest.rewRepValue[i])
                modifyReputation(quest.rewRepFaction[i],
                    reputationGain(ReputationSource.quest, quest.rewRepValue[i], quest.rewRepFaction[i], level));
    }

    /**
     * How a unit or object of `factionTemplate` (with `unitFlags`) and this player regard each other: its reaction
     * to the player, and the player's to it (for the client's interaction rules: `Npcs.interactable`,
     * `Objects.clientWouldUse`).
     */
    package(dmangos.world) imported!"dmangos.world.combat.relations".ReputationRank[2] reactionsWith(uint factionTemplate,
        uint unitFlags = 0)
    {
        import dmangos.world.combat.relations : reactionTo, Relating;

        return reactionsWith(Relating.nonPlayer(unitFlags, env.clientData.factionTemplates.lookup(factionTemplate)));
    }

    /// ditto, for a unit as the relations see it.
    package(dmangos.world) imported!"dmangos.world.combat.relations".ReputationRank[2] reactionsWith(
        const imported!"dmangos.world.combat.relations".Relating other)
    {
        import dmangos.world.combat.relations : reactionTo;

        const self = melee.relatingNow();
        return [reactionTo(other, self, env.clientData), reactionTo(self, other, env.clientData)];
    }

    /**
     * The price discount (buying, repairs, flights) with the faction of the NPC's template (`faction`): 1.12's 10% off
     * at honored and above; 2.3's 5% a rank from friendly, 20% at exalted (2.3.0 patch notes, docs/VERSIONS.md; the
     * 3.3.5a client's `CGUnit_C::GetPlayerDiscount`, baaronz/decomp, shows its costs so; CMaNGOS-tbc alike).
     */
    package(dmangos.world) float reputationPriceDiscount(uint factionTemplate)
    {
        const t = env.clientData.factionTemplates.lookup(factionTemplate);
        if (t is null || !t.faction || me.state.reputation is null)
            return 1;
        const rank = me.state.reputation.rankWith(t.faction);
        static if (isTbc)
            return rank <= ReputationRank.neutral ? 1 : 1 - 0.05f * (rank - ReputationRank.neutral);
        else
            return rank >= ReputationRank.honored ? 0.9f : 1;
    }

    /**
     * The price discount for buying: 10% off at Honored with the vendor's faction, and
     * 10% more for a rank of 3 (a visual rank: Sergeant) at a vendor friendly to the player's side.
     */
    package(dmangos.world) float buyPriceDiscount(uint factionTemplate)
    {
        import dmangos.world.combat.relations : isFriend, Relating;

        float discount = reputationPriceDiscount(factionTemplate);
        if (honor.honorRank.visualRank >= 3)
            if (const t = env.clientData.factionTemplates.lookup(factionTemplate))
                if (isFriend(Relating.nonPlayer(0, t), melee.relatingNow(), env.clientData))
                    discount -= 0.1f;
        return discount;
    }

    /**
     * The repair discount: as a purchase's (`buyPriceDiscount`). Blizzard's rank table gives rank 3 a "10% discount
     * on goods and repairs from faction NPCs" (docs/research/rules-verification.md, 666 and 670); it gave 5% from
     * rank byte 6 and 5% more from 8, at a PvP-flagged repairer only.
     */
    package float repairDiscount(uint factionTemplate)
    {
        return buyPriceDiscount(factionTemplate);
    }

    /// Whether the player is within the standings the quest asks for.
    package bool satisfyQuestReputation(const ref Quest quest)
    {
        if (me.state.reputation is null)
            return true;
        if (quest.requiredMinRepFaction
            && me.state.reputation.standingWith(quest.requiredMinRepFaction) < quest.requiredMinRepValue)
            return false;
        if (quest.requiredMaxRepFaction
            && me.state.reputation.standingWith(quest.requiredMaxRepFaction) >= quest.requiredMaxRepValue)
            return false;
        return true;
    }

package(dmangos.world):
    /// The player sets or clears war with a faction.
    @Handles(Opcode.CMSG_SET_FACTION_ATWAR, WorldState.inWorld)
    void handleSetFactionAtWar(const ClientFactionFlag request)
    {
        const on = request.flag != 0;
        if (me.state.reputation.mayToggleAtWar(request.id, on, me.state.inCombat))
            me.state.reputation.setAtWarById(request.id, on);
    }

    /// The player moves a faction to or from the inactive list.
    @Handles(Opcode.CMSG_SET_FACTION_INACTIVE, WorldState.inWorld)
    void handleSetFactionInactive(const ClientFactionFlag request)
    {
        me.state.reputation.setInactive(request.id, request.flag != 0);
    }

    /// Reactions forced by auras (`SPELL_AURA_FORCE_REACTION`: disguises), by faction (`ReputationMgr::m_forcedReactions`).
    package(dmangos.world) ReputationRank[uint] forcedReactions;

    /**
     * `SPELL_AURA_FORCE_REACTION` begins (`apply`) or ends (`Aura::HandleForceReaction`): `faction` reacts to the
     * player as `rank`, the client told (`SMSG_SET_FORCED_REACTIONS`: each faction and rank). Friendly now, the
     * player and that faction's creatures stop fighting each other (`StopAttackFaction`).
     */
    package(dmangos.world) void forceReaction(uint faction, int rank, bool apply)
    {
        if (apply)
            forcedReactions[faction] = cast(ReputationRank) rank;
        else
            forcedReactions.remove(faction);
        import dmangos.protocol.reputation : ForcedReaction;

        ForcedReaction[] forced;
        foreach (id, rank_; forcedReactions)
            forced ~= ForcedReaction(id, uint(rank_));
        me.deliver(imported!"dmangos.protocol.reputation".forcedReactions(forced));
        if ((apply && rank >= ReputationRank.friendly)
                || (!apply && me.state.reputation.rankWith(faction) >= ReputationRank.friendly))
            stopAttackFaction(faction);
    }

    /// The fights with `faction`'s creatures end: this player's swing at one, and theirs at it (`StopAttackFaction`).
    private void stopAttackFaction(uint faction)
    {
        bool ofFaction(Creature c)
        {
            const t = c is null ? null : env.clientData.factionTemplates.lookup(c.values.factionTemplate);
            return t !is null && t.faction == faction;
        }

        if (melee.attacking && ofFaction(cast(Creature) me.map.findObject(melee.attacking)))
            melee.stop(No.clientInitiated);
        foreach (guid; melee.threateners)
            if (auto c = cast(Creature) me.map.findObject(guid))
                if (ofFaction(c) && c.ai !is null)
                    c.ai.forget(me.state.guid);
    }

    /// The player picks the faction shown on the experience bar.
    @Handles(Opcode.CMSG_SET_WATCHED_FACTION, WorldState.inWorld)
    void handleSetWatchedFaction(const ClientSetWatchedFaction request)
    {
        me.state.values.set!PLAYER_FIELD_WATCHED_FACTION_INDEX(request.index);
        me.flushPlayerChanges();
    }
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

/**
 * A kill of a creature with `creature_onkill_reputation` raises the player's standing with its
 * faction (the client told it is now in the list, and how it stands) and half as much with the
 * faction's team; a creature grey to the player gives a fifth; the client's war checkbox; the
 * standings saved and loaded at the next login.
 */
unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.clientversion : byVersion;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : factionFormat;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.protocol.opcodes;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.character.quests : Quest;
    import dmangos.world.combat.relations : ReputationRank;
    import dmangos.world.character.reputation : FactionFlag;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.protocol.updatefields;
    import dmangos.world.data.worlddata : OnKillReputation;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    // The faction ID, list ID, masks, base values, flags and team occupy the same slots on all three clients.
    uint[] faction(uint id, uint list, uint flags, uint team)
    {
        auto row = new uint[factionFormat.length];
        row[0] = id;
        row[1] = list;
        row[14] = flags;
        row[18] = team;
        return row;
    }
    enum uint guild = 72, team = 469;
    context.editClientData.factions = typeof(context.editClientData.factions).parse(buildDbc(factionFormat,
        [faction(guild, 3, 0, team), faction(team, 5, 0, 0)]), "Faction.dbc");
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    anduin.read();
    auto me = cast(PlayerState) anduin.session.state;
    auto keeper = cast(Creature) context.map(0).findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    keeper.values.setLevel(1u);
    context.worldData.onKillReputation[creatureInnkeeper] = OnKillReputation([guild, 0], [ReputationRank.exalted, 0],
        [true, false], [25, 0], false);

    anduin.session.character.reputations.rewardKillReputation(keeper, 1);
    auto got = anduin.read();
    assert(opcodesOf(got).canFind(Opcode.SMSG_SET_FACTION_VISIBLE));
    assert(me.reputation.standingWith(guild) == 25 && me.reputation.standingWith(team) == 12, "half to the team");
    // `SMSG_SET_FACTION_STANDING`: the guild's, then the team's.
    int[] standings;
    foreach (packet; got)
        if (packet.opcode == Opcode.SMSG_SET_FACTION_STANDING)
        {
            auto r = ByteReader(packet.body_);
            // TBC prefixes a float bonus. Wrath also prefixes a flag for the reputation effect.
            enum prefixBytes = byVersion!(0, 4, 5);
            assert(r.readBytes(prefixBytes) == new ubyte[prefixBytes]);
            foreach (_; 0 .. r.read!uint)
                standings ~= [r.read!int, r.read!int];
            assert(r.empty);
        }
    assert(standings == [3, 25, 5, 12]);

    // A creature grey to a level 20 player: a fifth.
    me.data.level = 20;
    anduin.session.character.reputations.rewardKillReputation(keeper, 1);
    assert(me.reputation.standingWith(guild) == 25 + 5);

    Quest quest;
    quest.questLevel = 1;
    quest.rewRepFaction[0 .. 2] = [guild, team];
    quest.rewRepValue[0 .. 2] = [250, -500];
    anduin.session.character.reputations.rewardQuestReputation(quest);
    assert(me.reputation.standingWith(guild) == 80 && me.reputation.standingWith(team) == -486);

    // War, by the client's checkbox.
    ByteWriter w;
    w.put(3u);
    w.put(ubyte(1));
    anduin.write(Opcode.CMSG_SET_FACTION_ATWAR, w.data);
    assert(me.reputation.atWarWith(context.clientData.factions.lookup(guild)));

    // Saved at logout, there at the next login.
    anduin.write(Opcode.CMSG_LOGOUT_REQUEST, null);
    const rows = db.loadReputation(me.data.guid);
    assert(rows.length == 2 && rows.canFind!(r => r.faction == guild && r.standing == 80
        && (r.flags & (FactionFlag.visible | FactionFlag.atWar)) == (FactionFlag.visible | FactionFlag.atWar)));
}

// A spell's REPUTATION effect: the caster's standing with the faction of its misc value grows by its value.
unittest
{
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : factionFormat, spellRangeFormat;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : ImplicitTarget, SpellEffect;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    context.editClientData.spellRanges = typeof(context.editClientData.spellRanges).parse(buildDbc(spellRangeFormat,
        [spellRangeRow(1, 0, 30)]), "SpellRange.dbc");
    enum uint armorsmiths = 72;
    auto row = new uint[factionFormat.length];
    row[0] = armorsmiths;
    row[1] = 3;
    context.editClientData.factions = typeof(context.editClientData.factions).parse(buildDbc(factionFormat, [row]), "Faction.dbc");
    enum uint favour = 90701;
    context.worldData.spells.byId[favour] = testSpell(favour, SpellEffect.reputation, ImplicitTarget.caster, 500);
    context.worldData.spells.edit(favour).miscValue[0] = armorsmiths;
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    anduin.read();
    auto me = cast(PlayerState) anduin.session.state;
    me.spells ~= favour;
    anduin.castSpell(1, favour);
    anduin.read();
    assert(me.reputation.standingWith(armorsmiths) == 500);
}

/// A disguise (`SPELL_AURA_FORCE_REACTION`): the faction's reaction forced and told to the client, then undone.
unittest
{
    import dmangos.bytes : ByteReader;
    import dmangos.world.spells.auras : AuraType, makeAura;
    import dmangos.world.combat.relations : ReputationRank;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    enum uint disguise = 91_901, defias = 15;
    context.worldData.spells.byId[disguise] = testSpell(disguise, 6, 1, 0);
    context.worldData.spells.edit(disguise).casting.applyAuraName[0] = AuraType.forceReaction;
    context.worldData.spells.edit(disguise).miscValue[0] = defias;
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto me = anduin.session.character;
    anduin.read();
    auto aura = makeAura(context.worldData.spells.spell(disguise), me.state.guid, 1, -1, Yes.positive,
        [int(ReputationRank.friendly), 0, 0]);
    me.auras.add(aura);
    auto r = ByteReader(bodyOf(anduin.read(), Opcode.SMSG_SET_FORCED_REACTIONS));
    assert(r.read!uint == 1 && r.read!uint == defias && r.read!uint == ReputationRank.friendly);
    assert((*me.melee.relatingNow().forced).get(defias, ReputationRank.hated) == ReputationRank.friendly);
    me.auras.removeAura(me.state.auras.find(disguise));
    assert(bodyOf(anduin.read(), Opcode.SMSG_SET_FORCED_REACTIONS) == [0, 0, 0, 0], "none forced now");
}
