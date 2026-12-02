/**
 * The guild packets of the 1.12 client (docs/PROTOCOL.md): the guild's query, info, roster, events and command
 * results; invitations; charters (petitions); the tabard designer.
 */
module dmangos.protocol.guild;

import dmangos.serialization;
import dmangos.bytes : ByteWriter;
import dmangos.protocol.packet : Packet;
import dmangos.world.data.database : GuildRecord;
import dmangos.world.social.guild : GuildCommand, GuildError, GuildEvent, maxRanks;
import dmangos.world.session.opcodes : Opcode;

/// `SMSG_GUILD_COMMAND_RESULT`: `command` on `text` came to `result`.
Packet guildCommandResult(GuildCommand command, string text, GuildError result)
{
    ByteWriter w;
    w.put(cast(uint) command);
    w.putCString(text);
    w.put(cast(uint) result);
    return Packet(Opcode.SMSG_GUILD_COMMAND_RESULT, w.data);
}

/// `SMSG_GUILD_EVENT`: `event` with up to three strings, and a guid (0: none).
Packet guildEvent(GuildEvent event, const(string)[] strings, ulong guid = 0)
{
    ByteWriter w;
    w.put(cast(ubyte) event);
    w.put(cast(ubyte) strings.length);
    foreach (s; strings)
        w.putCString(s);
    if (guid)
        w.put(guid);
    return Packet(Opcode.SMSG_GUILD_EVENT, w.data);
}

/// `SMSG_GUILD_QUERY_RESPONSE`: the guild's name, ten rank names, its tabard.
Packet guildQueryResponse(const ref GuildRecord record)
{
    ByteWriter w;
    w.put(record.id);
    w.putCString(record.name);
    foreach (i; 0 .. maxRanks)
        w.putCString(i < record.ranks.length ? record.ranks[i].name : "");
    foreach (part; record.emblem)
        w.put(part);
    return Packet(Opcode.SMSG_GUILD_QUERY_RESPONSE, w.data);
}

/// `SMSG_GUILD_INFO`: the guild's name, when it was founded, its members and their accounts.
Packet guildInfo(string name, uint day, uint month, uint year, uint members, uint accounts)
{
    ByteWriter w;
    w.putCString(name);
    w.put(day);
    w.put(month);
    w.put(year);
    w.put(members);
    w.put(accounts);
    return Packet(Opcode.SMSG_GUILD_INFO, w.data);
}

/// A member as `guildRoster` lists them.
struct RosterMember
{
    ulong guid;
    bool online;
    string name;
    uint rank;
    ubyte level, classId;
    uint zone;
    float daysOffline; /// sent only for a member offline
    string publicNote, officerNote;
    ubyte gender;       /// 2.4.3 shows it
}

/// `SMSG_GUILD_ROSTER`: the message of the day, the guild's info, its ranks' rights, its members.
Packet guildRoster(string motd, string info, const(uint)[] rankRights, const(RosterMember)[] members)
{
    ByteWriter w;
    w.put(cast(uint) members.length);
    w.putCString(motd);
    w.putCString(info);
    w.put(cast(uint) rankRights.length);
    foreach (rights; rankRights)
    {
        w.put(rights);
        // 2.4.3: the rank's gold a day from the guild bank, and each of its six tabs' rights and slots a day (no
        // guild bank yet: none) (CMaNGOS-tbc and OregonCore `Guild::Roster`)
        static if (imported!"dmangos.clientversion".isTbc)
            foreach (_; 0 .. 1 + 6 * 2)
                w.put(0u);
    }
    foreach (ref m; members)
    {
        w.put(m.guid);
        w.put(cast(ubyte) m.online);
        w.putCString(m.name);
        w.put(m.rank);
        w.put(m.level);
        w.put(m.classId);
        static if (imported!"dmangos.clientversion".isTbc)
            w.put(m.gender);
        w.put(m.zone);
        if (!m.online)
            w.put(m.daysOffline);
        w.putCString(m.publicNote);
        w.putCString(m.officerNote);
    }
    return Packet(Opcode.SMSG_GUILD_ROSTER, w.data);
}

/// `SMSG_GUILD_INVITE`: `inviter` asks this player into `guild`.
Packet guildInvite(string inviter, string guild)
{
    ByteWriter w;
    w.putCString(inviter);
    w.putCString(guild);
    return Packet(Opcode.SMSG_GUILD_INVITE, w.data);
}

/// `SMSG_GUILD_DECLINE`: `who` declined the invitation.
Packet guildDecline(string who)
{
    ByteWriter w;
    w.putCString(who);
    return Packet(Opcode.SMSG_GUILD_DECLINE, w.data);
}

/// `SMSG_PETITION_SHOWLIST`: the petitioner `npc`'s one charter: its item, model, price and signatures needed.
Packet petitionShowList(ulong npc, uint charter, uint displayId, uint cost, uint signsNeeded)
{
    ByteWriter w;
    w.put(npc);
    w.put(ubyte(1));
    w.put(uint(1));
    w.put(charter);
    w.put(displayId);
    w.put(cost);
    w.put(uint(imported!"dmangos.clientversion".isTbc ? 0 : 1)); // (2.4.3's guild charter: 0, CMaNGOS-tbc and OregonCore)
    w.put(signsNeeded);
    return Packet(Opcode.SMSG_PETITION_SHOWLIST, w.data);
}

/// `SMSG_PETITION_SHOW_SIGNATURES`: charter `charter` (of low guid `charterLow`), its owner and its signers.
Packet petitionShowSignatures(ulong charter, ulong owner, uint charterLow, const(ulong)[] signers)
{
    ByteWriter w;
    w.put(charter);
    w.put(owner);
    w.put(charterLow);
    w.put(cast(ubyte) signers.length);
    foreach (s; signers)
    {
        w.put(s);
        w.put(uint(0));
    }
    return Packet(Opcode.SMSG_PETITION_SHOW_SIGNATURES, w.data);
}

/// `SMSG_PETITION_QUERY_RESPONSE`: what charter `charterLow` says: its owner, the guild's name, the signatures needed.
Packet petitionQueryResponse(uint charterLow, ulong owner, string name, uint signsNeeded)
{
    ByteWriter w;
    w.put(charterLow);
    w.put(owner);
    w.putCString(name);
    w.put(ubyte(0));
    // 2.4.3: the signatures needed twice, then 0, and at the end whether it is an arena team's (CMaNGOS-tbc and
    // OregonCore `SendPetitionQueryOpcode`)
    static if (imported!"dmangos.clientversion".isTbc)
    {
        w.put(signsNeeded);
        w.put(signsNeeded);
        w.put(uint(0));
    }
    else
    {
        w.put(uint(1));
        w.put(signsNeeded);
        w.put(signsNeeded);
    }
    foreach (_; 0 .. 4)
        w.put(uint(0));
    w.put(ushort(0));
    foreach (_; 0 .. 4)
        w.put(uint(0));
    static if (imported!"dmangos.clientversion".isTbc)
        w.put(uint(0)); // a guild's
    return Packet(Opcode.SMSG_PETITION_QUERY_RESPONSE, w.data);
}

/// `SMSG_PETITION_SIGN_RESULTS`: `signer` signing `charter` came to `result`.
Packet petitionSignResults(ulong charter, ulong signer, uint result)
{
    ByteWriter w;
    w.put(charter);
    w.put(signer);
    w.put(result);
    return Packet(Opcode.SMSG_PETITION_SIGN_RESULTS, w.data);
}

/// `MSG_PETITION_DECLINE`: `who` declined to sign.
Packet petitionDecline(ulong who)
{
    ByteWriter w;
    w.put(who);
    return Packet(Opcode.MSG_PETITION_DECLINE, w.data);
}

/// `SMSG_TURN_IN_PETITION_RESULTS`
Packet turnInPetitionResults(uint result)
{
    ByteWriter w;
    w.put(result);
    return Packet(Opcode.SMSG_TURN_IN_PETITION_RESULTS, w.data);
}

/// `MSG_TABARDVENDOR_ACTIVATE`: the tabard designer `npc`'s window.
Packet tabardVendorActivate(ulong npc)
{
    ByteWriter w;
    w.put(npc);
    return Packet(Opcode.MSG_TABARDVENDOR_ACTIVATE, w.data);
}

/// `MSG_SAVE_GUILD_EMBLEM`: saving the emblem came to `result`.
Packet saveGuildEmblem(uint result)
{
    ByteWriter w;
    w.put(result);
    return Packet(Opcode.MSG_SAVE_GUILD_EMBLEM, w.data);
}

unittest
{
    assert(guildEvent(GuildEvent.motd, ["Hello"]).body_ == [2, 1, 'H', 'e', 'l', 'l', 'o', 0]);
    GuildRecord r;
    r.id = 7;
    r.name = "Knights";
    const q = guildQueryResponse(r);
    assert(q.opcode == Opcode.SMSG_GUILD_QUERY_RESPONSE && q.body_[4 .. 12] == cast(const(ubyte)[]) "Knights\0");
}

/// `CMSG_GUILD_QUERY`
struct ClientGuildQuery
{
    uint id;
}

/// `CMSG_GUILD_CREATE`, `CMSG_GUILD_INVITE`, `CMSG_GUILD_REMOVE`, `CMSG_GUILD_LEADER`, `CMSG_GUILD_ADD_RANK`
struct ClientGuildName
{
    @CString string name;
}

/// `CMSG_PETITION_BUY`
struct ClientPetitionBuy
{
    ulong npc;
    uint unused;
    ulong unused2;
    @CString string name;
}

/// `CMSG_PETITION_QUERY`
struct ClientPetitionQuery
{
    uint unused; // the guild: the charter's low guid
    ulong charter;
}

/// `CMSG_OFFER_PETITION`
struct ClientOfferPetition
{
    static if (imported!"dmangos.clientversion".isTbc)
        uint unknown; /// 2.4.3 (CMaNGOS-tbc and OregonCore `HandleOfferPetitionOpcode`)
    ulong charter;
    ulong target;
}

/// `CMSG_GUILD_RANK`
struct ClientGuildRank
{
    uint id;
    uint rights;
    @CString string name;
}

/// `CMSG_GUILD_INFO_TEXT`
struct ClientGuildInfoText
{
    @CString @MaxLength(500) string text;
}

/// `CMSG_GUILD_MOTD`: left out, the message of the day cleared.
struct ClientGuildMotd
{
    @Optional @CString string motd;
}

/// `CMSG_GUILD_SET_PUBLIC_NOTE`, `CMSG_GUILD_SET_OFFICER_NOTE`
struct ClientGuildNote
{
    @CString string name;
    @CString @MaxLength(31) string note;
}

/// `MSG_SAVE_GUILD_EMBLEM`: the emblem's style and colour, its border's style and colour, the background's colour.
struct ClientSaveGuildEmblem
{
    ulong vendor;
    uint[5] emblem;
}
