/**
 * A player's chat: messages, emotes, whispers, being away, the who list.
 */
module dmangos.world.social.chathandlers;

import std.typecons : Flag, No, Yes;
import dmangos.clientversion : isWotlk;
import dmangos.world.character.achievements : CountedOn, CriteriaType;
import dmangos.protocol.packet : packet;
import dmangos.world.social : Contacts, FriendsResult;
import dmangos.world.spells.crowdcontrol : CrowdControl;

final class Chat
{
    import dmangos.world.spells.aurahandlers : PlayerAuras;
    import dmangos.world.instances.battlefield : Battlefield;
    import dmangos.world.gm.commands : Commands;
    import dmangos.world.gm.gmsession : GmSession;
    import dmangos.world.social.grouphandlers : Grouping;
    import dmangos.world.social.guildhandlers : Guilding;
    import dmangos.world.character.teleport : Travel;
    import dmangos.world.character.roles : peer, PlayerSelf;
    import dmangos.protocol.chat : ClientEmote;
    import std.format : format;
    import dmangos.log;
    import dmangos.world.social.group : GroupUpdate;
    import dmangos.protocol.opcodes;
    import dmangos.world.session.packets;
    import dmangos.world.spells.auras : AuraInterrupt;
    import dmangos.world.character.player : DeathState, PlayerFlags;
    import dmangos.world.social.channelservice : ChannelOp;
    import dmangos.protocol.chat : chatPacket;
    import dmangos.world.session.queries : ClientChat, ClientWho, whoList, WhoEntry;
    import dmangos.world.data.clientdata : EmotesTextEntry;
    import dmangos.world.character.teleport : Teleport;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.protocol.opcodes : ChatType;
    import dmangos.protocol.packet : ClientGuid;
    import dmangos.protocol.chat : ClientTextEmote;
    import dmangos.protocol.opcodes : Language, Opcode;
    import dmangos.world.character : Character, PlayerDirectory;
    import dmangos.world.cluster.hooks : ClusterHooks;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.social.group : Groups;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.bytes;

    private PlayerSelf me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        PlayerAuras auras;
        Battlefield battlefield;
        Commands commands;
        GmSession gmSession;
        Grouping grouping;
        Guilding guild;
        Travel travel;
    }

    // What it uses of the world, handed at construction.
    private ClusterHooks cluster;
    private WorldContext context;
    private WorldEnvironment env;
    private Groups groups;
    private PlayerDirectory players;
    private Contacts contacts;
    private CrowdControl crowdControl;

    package(dmangos.world) uint floodLines;          // flood protection: chat lines counted until `floodTime`
    package(dmangos.world) long floodTime;

    ///
    this(Character me,
         ClusterHooks cluster,
         WorldContext context,
         WorldEnvironment env,
         Groups groups,
         PlayerDirectory players,
         Contacts contacts,
         CrowdControl crowdControl)
    {
        this.contacts = contacts;
        this.crowdControl = crowdControl;
        this.me = me;
        this.character = me;
        this.cluster = cluster;
        this.context = context;
        this.env = env;
        this.groups = groups;
        this.players = players;
    }

    /// The client tells a player who whispered this one that they are ignored (`CHAT_MSG_IGNORED`).
    @Handles(Opcode.CMSG_CHAT_IGNORED, WorldState.inWorld)
    void handleChatIgnored(const ClientGuid request)
    {
        if (auto other = players.onlinePlayer(request.guid))
            if (other.state !is null)
                other.deliver(chatPacket(ChatType.CHAT_MSG_IGNORED, Language.LANG_UNIVERSAL,
                    me.state.guid, me.state.name));
    }

    /// The client's own emote (only none and the wave are allowed): those who see the player see it.
    @Handles(Opcode.CMSG_EMOTE, WorldState.inWorld)
    void handleEmote(const ClientEmote request)
    {
        import dmangos.world.character.player : DeathState;

        enum uint emoteNone = 0, emoteWave = 3;
        if (me.state.deathState != DeathState.alive || (request.emote != emoteNone && request.emote != emoteWave))
            return;
        auras.interrupt(AuraInterrupt.animCancels);
        const emote = packet(ServerEmote(request.emote, me.state.guid));
        me.map.sendToWatchers(character, emote, Yes.includeSelf);
    }

    /**
     * A chat message, by its type. The GM parts: flood protection for
     * players without permissions, the moderator's mute, commands in the chat types they are read
     * from, everyone understanding staff with `staff.support`, and the GM tag.
     */
    @Handles(Opcode.CMSG_MESSAGECHAT, WorldState.inWorld)
    void handleMessageChat(const ClientChat chat)
    {
        // Addon messages (`SendAddonMessage`) go to the party, the raid, the guild, the battleground or a whisper's
        // player as they are: in their own language, never a command, not flood-counted.
        if (chat.language == Language.LANG_ADDON)
        {
            switch (chat.type)
            {
            case ChatType.CHAT_MSG_PARTY, ChatType.CHAT_MSG_RAID, ChatType.CHAT_MSG_GUILD,
                ChatType.CHAT_MSG_BATTLEGROUND, ChatType.CHAT_MSG_WHISPER:
                if (chat.text.length)
                    sendChat(chat, Language.LANG_ADDON);
                return;
            default:
                return;
            }
        }
        if (flooding() || muted(chat.type))
            return;
        const language = spokenLanguage(chat);
        if (chat.type == ChatType.CHAT_MSG_AFK || chat.type == ChatType.CHAT_MSG_DND)
            return setAway(chat.type, chat.text);
        if (chat.text.length == 0)
            return;
        switch (chat.type)
        {
        case ChatType.CHAT_MSG_SAY, ChatType.CHAT_MSG_YELL, ChatType.CHAT_MSG_PARTY, ChatType.CHAT_MSG_RAID,
            ChatType.CHAT_MSG_RAID_LEADER, ChatType.CHAT_MSG_RAID_WARNING, ChatType.CHAT_MSG_GUILD,
            ChatType.CHAT_MSG_OFFICER, ChatType.CHAT_MSG_CHANNEL:
            if (commands.parseCommands(chat.text))
                return;
            break;
        default:
            break;
        }
        sendChat(chat, language);
    }

    /// Flood protection: a player without permissions who says more than `floodLines` in `floodSeconds` is told
    /// to wait (`floodMessage`), and true.
    private bool flooding()
    {
        const config = env.settings;
        const now = env.unixTime;
        if (!me.isStaff && config.floodLines && config.floodSeconds)
        {
            if (now >= floodTime)
            {
                floodLines = 0;
                floodTime = now + config.floodSeconds;
            }
            if (++floodLines > config.floodLines)
            {
                if (config.floodMessage)
                    me.systemMessage(format!("Your message has triggered serverside flood protection. "
                        ~ "You can speak again in %s seconds.")(floodTime - now));
                return true;
            }
        }
        return false;
    }

    /// True (and told) if a moderator muted the player (`.account mute`) and the chat type is one the mute silences.
    private bool muted(ChatType type)
    {
        const now = env.unixTime;
        switch (type)
        {
        case ChatType.CHAT_MSG_EMOTE, ChatType.CHAT_MSG_SAY, ChatType.CHAT_MSG_YELL, ChatType.CHAT_MSG_WHISPER,
            ChatType.CHAT_MSG_CHANNEL:
            if (me.account.muteTime && me.account.muteTime >= now) // `.account mute`
            {
                me.systemMessage("Your voice is currently muted by a moderator.");
                return true;
            }
            break;
        default:
            break;
        }
        return false;
    }

    /// The language a message goes out in: understood by all from staff and with shared chat, a curse's tongue.
    private Language spokenLanguage(const ClientChat chat)
    {
        const config = env.settings;
        // The `c` permission, and with shared chat everyone, are understood by all.
        Language language = chat.language;
        if (me.allowsStaff("staff.support") || config.allowTwoSideInteractionChat)
            language = Language.LANG_UNIVERSAL;
        else if (config.allowTwoSideInteractionGroup && (chat.type == ChatType.CHAT_MSG_PARTY
            || chat.type == ChatType.CHAT_MSG_RAID || chat.type == ChatType.CHAT_MSG_RAID_LEADER
            || chat.type == ChatType.CHAT_MSG_RAID_WARNING))
            language = Language.LANG_UNIVERSAL;
        else
        {
            // Curse of Tongues: `SPELL_AURA_MOD_LANGUAGE` makes it speak the aura's tongue (CMaNGOS's `HandleMessagechatOpcode`).
            import dmangos.world.spells.ids : AuraType;

            foreach (aura; me.state.auras.list)
                foreach (i; 0 .. 3)
                    if ((aura.effects & (1 << i)) && aura.type(i) == AuraType.modLanguage)
                        language = cast(Language) aura.misc(i);
        }
        return language;
    }

    /// The message to those who hear it, by its type.
    private void sendChat(const ClientChat chat, Language language)
    {
        const config = env.settings;
        switch (chat.type)
        {
        case ChatType.CHAT_MSG_SAY:
            sayAround(chat.type, language, chat.text, config.listenRangeSay);
            break;
        case ChatType.CHAT_MSG_YELL:
            sayAround(chat.type, language, chat.text, config.listenRangeYell);
            break;
        case ChatType.CHAT_MSG_EMOTE:
            sayAround(chat.type, Language.LANG_UNIVERSAL, chat.text, config.listenRangeTextEmote);
            break;
        case ChatType.CHAT_MSG_WHISPER:
            whisper(chat.target, chat.text);
            break;
        case ChatType.CHAT_MSG_PARTY:
            if (auto group = groups.of(me.state.guid))
                group.broadcast(chatPacket(isWotlk && group.isLeader(me.state.guid)
                    ? ChatType.CHAT_MSG_PARTY_LEADER : chat.type, language, me.state.guid, chat.text,
                    me.state.chatTag), group.subGroupOf(me.state.guid));
            break;
        case ChatType.CHAT_MSG_RAID:
        case ChatType.CHAT_MSG_RAID_LEADER:
            auto raid = groups.of(me.state.guid);
            if (raid is null || !raid.isRaid
                || chat.type == ChatType.CHAT_MSG_RAID_LEADER && !raid.isLeader(me.state.guid))
                break;
            raid.broadcast(chatPacket(chat.type, language, me.state.guid, chat.text,
                me.state.chatTag));
            break;
        case ChatType.CHAT_MSG_RAID_WARNING:
            auto group = groups.of(me.state.guid);
            if (group is null)
                break;
            if (group.isRaid ? !group.isLeader(me.state.guid) && !group.isAssistant(me.state.guid)
                : config.chatRestrictedRaidWarnings)
                break;
            group.broadcast(chatPacket(chat.type, language, me.state.guid, chat.text,
                me.state.chatTag));
            break;
        case ChatType.CHAT_MSG_CHANNEL:
            channelChat(chat, language);
            break;
        case ChatType.CHAT_MSG_BATTLEGROUND, ChatType.CHAT_MSG_BATTLEGROUND_LEADER:
            if (commands.parseCommands(chat.text))
                return;
            if (auto copy = battlefield.current())
                copy.teamChat(me.state.guid, chat.type, language, chat.text, me.state.chatTag);
            break;
        case ChatType.CHAT_MSG_GUILD, ChatType.CHAT_MSG_OFFICER:
            guild.chat(chat.type == ChatType.CHAT_MSG_OFFICER, language, chat.text);
            break;
        default:
            trace!"%s: chat type %s is not supported yet"(me.remoteAddress, chat.type);
            break;
        }
    }

    /// A message to a channel: in a language the player knows, its own side's for one understood by all.
    private void channelChat(const ClientChat chat, Language language)
    {
        import dmangos.world.data.clientdata : Team;
        import dmangos.world.core.defines : languageSkills;

        if (!me.allowsStaff("staff.support") && !env.settings.allowTwoSideInteractionChat)
        {
            if (chat.language != Language.LANG_UNIVERSAL)
            {
                const skill = chat.language in languageSkills;
                if (skill is null)
                    return me.systemMessage("Unknown language.");
                if (!me.state.skillValue(*skill)[1])
                    return me.systemMessage("You have not learned that language.");
            }
            if (language == Language.LANG_UNIVERSAL)
                language = env.clientData.teamForRace(me.state.race) == Team.horde
                    ? Language.LANG_ORCISH : Language.LANG_COMMON;
        }
        context.channelCommand(character, ChannelOp.say, chat.channel, chat.text, language);
    }

    /// Who is online, on this node and (in a cluster) on the others.
    @Handles(Opcode.CMSG_WHO, WorldState.inWorld)
    void handleWho(const ClientWho request)
    {
        // Each with its guild's name (the mirror holds every guild of the realm, a remote player's too).
        string guildOf(ulong guid)
        {
            auto g = guild.mirror.of(cast(uint) guid);
            return g is null ? "" : g.name;
        }
        WhoEntry[] candidates;
        foreach (who; players.onlinePlayers)
        {
            const p = who.state;
            candidates ~= WhoEntry(p.data.name, guildOf(p.data.guid), p.data.level, p.data.classId, p.data.race, p.data.zone,
                cast(uint) env.clientData.teamForRace(p.data.race), who.security, p.data.gender);
        }
        foreach (ref r; context.remotePlayers.all)
            candidates ~= WhoEntry(r.entry.name, guildOf(r.entry.guid), r.entry.level, r.entry.classId, r.entry.race, r.entry.zone,
                cast(uint) env.clientData.teamForRace(r.entry.race), r.entry.security, r.entry.gender);
        const config = env.settings;
        string areaName(uint zone)
        {
            if (const area = env.clientData.areas.lookup(zone))
                return area.name[0];
            return "";
        }
        me.deliver(whoList(request, candidates, cast(uint) env.clientData.teamForRace(me.state.race),
            me.security, config.allowTwoSideWhoList, config.gmLevelInWhoList, config.maxWhoListReturns, &areaName));
    }

    /// Everyone within `range` yards hears it, the speaker included (say, yell, text emotes).
    void sayAround(ChatType type, Language language, string text, float range)
    {
        if (travel.teleporting == Teleport.far)
            return;
        const said = chatPacket(type, language, me.state.guid, text, me.state.chatTag);
        auto copy = type == ChatType.CHAT_MSG_EMOTE ? battlefield.current() : null;
        if (copy is null || !copy.crossRealm)
            return me.map.sendInRange(me.state.position, range, said);

        // A player emote normally gets its speaker from the name cache. Its emote formatter uses the bare name.
        foreach (who; me.map.near(me.state.position, range))
            if (const speaker = copy.foreignChatName(who.state.guid, me.state.guid))
                who.deliver(chatPacket(ChatType.CHAT_MSG_TEXT_EMOTE, language, me.state.guid, speaker ~ " " ~ text,
                    me.state.chatTag));
            else
                who.deliver(said);
    }

    /**
     * A whisper: anyone online, of the same
     * faction unless one of the two has GM permissions; an away or busy player's message comes back.
     * A player whispering a GM with the GM tag on gets an automatic reply instead, unless the GM
     * allowed it (`.gm allowwhispers`).
     */
    void whisper(string to, string text)
    {
        import dmangos.world.session.whisper : deliverWhisper, WhisperFrom;

        const from = WhisperFrom(me.state.guid, me.state.race, me.isStaff, me.state.chatTag);
        import dmangos.world.core.online : OnlinePlayer;
        OnlinePlayer target = players.onlinePlayer(to);
        if (target is null)
            if (auto copy = battlefield.current())
                target = copy.alliedWhisperTarget(me.state.guid, to);
        if (target !is null)
            return deliverWhisper(target, from, text, env.settings.allowTwoSideInteractionChat,
                (ulong sender) => grouping.sessionOf(target).chat.allowsWhispersFrom(sender),
                (ubyte race) => cast(uint) env.clientData.teamForRace(race), (Opcode op, const(ubyte)[] b) => me.deliver(op, b));
        // Another node's player: its node checks and delivers, and answers this one.
        const remote = players.remotePlayer(to);
        if (remote is null || cluster.whisperRemote is null)
            return me.send(ServerChatPlayerNotFound(to));
        cluster.whisperRemote(remote.node, remote.entry.guid, from, text);
    }

    /// Whether this player, a GM with its tag on, hears whispers from `sender` (`.gm allowwhispers`).
    package(dmangos.world) bool allowsWhispersFrom(ulong sender)
    {
        return (sender in gmSession.allowedWhispers) !is null;
    }

    /**
     * `/afk` and `/dnd`: set with a message, or
     * the default one; the same command without a message clears it; the two exclude each other.
     */
    void setAway(ChatType type, string message)
    {
        const flag = type == ChatType.CHAT_MSG_AFK ? PlayerFlags.afk : PlayerFlags.dnd;
        const other = flag == PlayerFlags.afk ? PlayerFlags.dnd : PlayerFlags.afk;
        const defaultMessage = flag == PlayerFlags.afk ? "Away from Keyboard" : "Do not Disturb";
        if (me.state.hasFlag(flag))
        {
            if (message.length == 0)
                me.state.setFlag(flag, on: false);
            else
                me.state.autoReply = message;
        }
        else
        {
            me.state.autoReply = message.length ? message : defaultMessage;
            me.state.setFlag(other, on: false);
            me.state.setFlag(flag, on: true);
        }
        me.flushPlayerChanges();
        static if (isWotlk)
            contacts.tellFriends(FriendsResult.flagsChanged);
        if (auto group = groups.of(me.state.guid))
            group.updatePlayerOutOfRange(character, GroupUpdate.status);
    }

    /// A text emote: the animation for those who see the player, the text for those in range.
    @Handles(Opcode.CMSG_TEXT_EMOTE, WorldState.inWorld)
    void handleTextEmote(const ClientTextEmote request)
    {
        if (travel.teleporting == Teleport.far || crowdControl.outOfControl)
            return;
        enum : uint { oneshotNone = 0, stateSleep = 12, stateSit = 13, stateKneel = 68 }
        const textEntry = env.clientData.emotesText.lookup(request.textEmote);
        if (textEntry is null)
            return;
        static if (isWotlk)
            me.state.countAchievement(CriteriaType.doEmote, request.textEmote, 1,
                CountedOn(me.map.unit(request.target)));

        // A one-shot animation, or a state that lasts until the player moves.
        const emote = textEntry.emote;
        if (emote != oneshotNone && emote != stateSleep && emote != stateSit && emote != stateKneel)
            auras.interrupt(AuraInterrupt.animCancels);
        if (emote != oneshotNone && emote != stateSleep && emote != stateSit && emote != stateKneel)
            if (const entry = env.clientData.emotes.lookup(emote))
            {
                if (entry.emoteType)
                {
                    me.state.setEmoteState(emote);
                    me.flushPlayerChanges();
                }
                else
                    me.map.sendToWatchers(character, packet(ServerEmote(emote, me.state.guid)), Yes.includeSelf);
            }

        // "<player> waves at <target>." for everyone within the text emote range.
        string targetName;
        auto copy = battlefield.current();
        const crossRealm = copy !is null && copy.crossRealm;
        if (const target = crossRealm ? copy.memberSession(request.target) : players.onlinePlayer(request.target))
            targetName = target.state.name;
        else if (auto creature = cast(Creature) me.map.findObject(request.target))
        {
            targetName = creature.template_.name;
            // Its script hears it.
            if (creature.ai !is null && creature.alive)
                creature.ai.receivedEmote(me.state.guid, request.textEmote);
        }
        const range = env.settings.listenRangeTextEmote;
        import dmangos.protocol.chat : textEmote;

        const basePacket = textEmote(me.state.guid, request.textEmote, request.emoteNum, targetName);
        if (!crossRealm)
            return me.map.sendInRange(me.state.position, range, basePacket);

        // The 1.12 emote packet carries the target's name and the sender's GUID. FrameXML displays a text-emote
        // chat line verbatim, allowing the foreign sender's realm to appear without changing the name cache.
        foreach (who; me.map.near(me.state.position, range))
        {
            const viewer = who.state.guid;
            const foreignTarget = copy.foreignChatName(viewer, request.target);
            const name = foreignTarget.length ? foreignTarget : targetName;
            if (const speaker = copy.foreignChatName(viewer, me.state.guid))
                if (const line = observerEmote(*textEntry, speaker, name, viewer == request.target))
                {
                    who.deliver(chatPacket(ChatType.CHAT_MSG_TEXT_EMOTE,
                        Language.LANG_UNIVERSAL, me.state.guid, line, me.state.chatTag));
                    continue;
                }
            who.deliver(foreignTarget.length
                ? textEmote(me.state.guid, request.textEmote, request.emoteNum, foreignTarget) : basePacket);
        }
    }

    /// How an onlooker or the target sees a built-in emote, from the extracted client strings.
    string observerEmote(const ref EmotesTextEntry entry, string speaker, string target, bool targetsViewer)
    {
        import dmangos.world.instances.battleground : formatServerString;

        enum untargeted = 4, targeted = 0, atYou = 1, femaleOffset = 8;
        string patternFor(size_t index)
        {
            if (me.state.gender != 0)
                if (const female = env.clientData.emotesTextData.lookup(entry.text[index + femaleOffset]))
                    if (const text = female.text)
                        return text;
            if (const row = env.clientData.emotesTextData.lookup(entry.text[index]))
                return row.text;
            return null;
        }

        const index = targetsViewer ? atYou : target.length ? targeted : untargeted;
        auto pattern = patternFor(index);
        if (!pattern.length && index != untargeted)
            pattern = patternFor(untargeted);
        return pattern.length ? formatServerString(pattern, [speaker, target]) : null;
    }
}
