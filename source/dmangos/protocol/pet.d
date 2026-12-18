/**
 * The pet packets of the 1.12 client (docs/PROTOCOL.md): the pet bar and spellbook, its name, the stable, the
 * results of taming, feeding, renaming and untraining.
 */
module dmangos.protocol.pet;

import dmangos.serialization;
import dmangos.bytes : ByteReader, ByteWriter;
import dmangos.protocol.packet : Packet;
import dmangos.protocol.spell : ClientLearnTalent;
import dmangos.protocol.opcodes : Opcode;
import dmangos.protocol.spell : SpellTargets;
import dmangos.clientversion : isTbc, isWotlk;

/// What the pet was last told to do.
enum CommandState : ubyte
{
    stay = 0,
    follow = 1,
    attack = 2,
    dismiss = 3,
}

/// An action and its type in one word.
uint actionButton(uint action, ubyte type) pure nothrow @nogc @safe
{
    return (action & 0x00FF_FFFF) | uint(type) << 24;
}

/// A cooldown of a pet's spell, for `SMSG_PET_SPELLS`.
struct PetCooldown
{
    uint spell;
    uint spellMs;
    uint category;
    uint categoryMs;
}

/// One stabled (or the current) pet, for `MSG_LIST_STABLED_PETS`.
struct StableEntry
{
    uint number;
    uint entry;
    uint level;
    string name;
    uint loyalty;
    ubyte slot; /// 1: the current pet; 2, 3: the stable slots; 3 also: a dismissed pet
}

/// How a creature reacts to others.
enum ReactState : ubyte
{
    passive,    /// never attacks
    defensive,  /// fights back
    aggressive, /// also attacks on sight
}

/**
 * `SMSG_PET_SPELLS`: the pet, its react and command states, the ten
 * buttons, the spells it knows (for the spellbook) and its cooldowns. An empty body (just a zero
 * guid) takes the bar away. `bar`: its `buttons` (`dmangos.world.creatures.pet.ActionBar`); `spells`: each its
 * `spell` and `active` (`dmangos.world.data.database.PetSpellRecord`).
 */
Packet petSpellsPacket(Bar, Spell)(ulong pet, ReactState react, CommandState command, const ref Bar bar,
    const(Spell)[] spells, const(PetCooldown)[] cooldowns, uint family = 0)
{
    ByteWriter w;
    w.put(pet);
    static if (isWotlk)
        w.put(cast(ushort) family); // 3.3.5a: the pet's family, for its talents (the client's `Packet_SMSG_PET_SPELLS`)
    w.put(0u);
    w.put(cast(ubyte) react);
    w.put(cast(ubyte) command);
    w.put(cast(ushort) 0);
    foreach (b; bar.buttons)
        w.put(b);
    w.put(cast(ubyte) spells.length);
    foreach (s; spells)
        w.put(actionButton(s.spell, s.active));
    w.put(cast(ubyte) cooldowns.length);
    foreach (c; cooldowns)
    {
        static if (isWotlk)
            w.put(uint(c.spell)); // (3.3.5a's ids are 32 bits)
        else
            w.put(cast(ushort) c.spell);
        w.put(cast(ushort) c.category);
        w.put(c.spellMs);
        w.put(c.categoryMs);
    }
    return Packet(Opcode.SMSG_PET_SPELLS, w.data);
}

/// `CMSG_PET_LEARN_TALENT` (3.3.5a): a rank (0 the first) of a talent for a hunter's pet.
struct ClientPetLearnTalent
{
    ulong pet;
    ClientLearnTalent talent;
}

/// `CMSG_LEARN_PREVIEW_TALENTS_PET` (3.3.5a): those chosen in the pet frame's preview.
struct ClientPetLearnPreviewTalents
{
    ulong pet;
    @LengthPrefix!uint ClientLearnTalent[] talents;
}

/// `SMSG_PET_SPELLS` with only a zero guid: the owner has no pet bar any more.
Packet noPetSpellsPacket()
{
    ByteWriter w;
    w.put(0UL);
    return Packet(Opcode.SMSG_PET_SPELLS, w.data);
}

/// `SMSG_PET_NAME_QUERY_RESPONSE`; `name` null: no such pet.
Packet petNameQueryResponse(uint number, string name, uint timestamp)
{
    ByteWriter w;
    w.put(number);
    if (name is null)
    {
        w.put(cast(ubyte) 0);
        w.put(0u);
        w.put(cast(ubyte) 0);
        return Packet(Opcode.SMSG_PET_NAME_QUERY_RESPONSE, w.data);
    }
    w.putCString(name);
    w.put(timestamp);
    static if (isTbc)
        w.put(ubyte(0)); // 2.4.3: no declined forms of the name (CMaNGOS-tbc and OregonCore)
    return Packet(Opcode.SMSG_PET_NAME_QUERY_RESPONSE, w.data);
}

/// `MSG_LIST_STABLED_PETS`: the stable master's list of the player's pets and its bought slots.
Packet stableListPacket(ulong npc, uint slotsBought, const(StableEntry)[] pets)
{
    ByteWriter w;
    w.put(npc);
    w.put(cast(ubyte) pets.length);
    w.put(cast(ubyte) slotsBought);
    foreach (p; pets)
    {
        w.put(p.number);
        w.put(p.entry);
        w.put(p.level);
        w.putCString(p.name);
        static if (!isWotlk) // (3.3.5a's pets have none: `Ui/StableInfo.cpp`, baaronz/decomp)
            w.put(p.loyalty);
        w.put(p.slot);
    }
    return Packet(Opcode.MSG_LIST_STABLED_PETS, w.data);
}

/// `SMSG_PET_TAME_FAILURE`: why the taming failed.
Packet petTameFailure(ubyte reason)
{
    return Packet(Opcode.SMSG_PET_TAME_FAILURE, [reason]);
}

/// `SMSG_PET_ACTION_FEEDBACK`: why the pet's action failed.
Packet petActionFeedback(ubyte feedback)
{
    return Packet(Opcode.SMSG_PET_ACTION_FEEDBACK, [feedback]);
}

/// `SMSG_PET_BROKEN`: the pet ran away.
Packet petBroken()
{
    return Packet(Opcode.SMSG_PET_BROKEN, null);
}

/// `SMSG_PET_NAME_INVALID`: the name is not allowed. 2.4.3's says why (`PET_NAME_INVALID`, 1), the name, and no
/// declined forms (CMaNGOS-tbc `SendPetNameInvalid`).
Packet petNameInvalid(string name = null)
{
    static if (isTbc)
    {
        ByteWriter w;
        w.put(1u);
        w.putCString(name);
        w.put(ubyte(0));
        return Packet(Opcode.SMSG_PET_NAME_INVALID, w.data);
    }
    else
        return Packet(Opcode.SMSG_PET_NAME_INVALID, null);
}

/// `SMSG_PET_UNLEARN_CONFIRM`: untraining pet `pet` costs `cost` (copper).
Packet petUnlearnConfirm(ulong pet, uint cost)
{
    ByteWriter w;
    w.put(pet);
    w.put(cost);
    return Packet(Opcode.SMSG_PET_UNLEARN_CONFIRM, w.data);
}

/// `SMSG_STABLE_RESULT`
Packet stableResult(ubyte result)
{
    return Packet(Opcode.SMSG_STABLE_RESULT, [result]);
}

/// `SMSG_PET_MODE`: pet `pet`'s mode: its react and command states (or its actions disabled).
Packet petMode(ulong pet, uint mode)
{
    ByteWriter w;
    w.put(pet);
    w.put(mode);
    return Packet(Opcode.SMSG_PET_MODE, w.data);
}

/// `SMSG_SPELL_COOLDOWN` of a pet: pet `pet`'s `spell` cools down for `recoveryMs`.
Packet petSpellCooldown(ulong pet, uint spell, uint recoveryMs)
{
    ByteWriter w;
    w.put(pet);
    static if (isTbc)
        w.put(ubyte(1)); // 2.4.3: the flags (a pet's: the global cooldown too, CMaNGOS-tbc `Creature::AddCooldown`)
    w.put(spell);
    w.put(recoveryMs);
    return Packet(Opcode.SMSG_SPELL_COOLDOWN, w.data);
}

/// `CMSG_PET_ACTION`
struct ClientPetAction
{
    ulong guid;
    uint data;
    ulong targetGuid;
}

/// `CMSG_PET_NAME_QUERY`
struct ClientPetNameQuery
{
    uint number;
    ulong guid;
}

/// `CMSG_PET_RENAME`
struct ClientPetRename
{
    ulong guid;
    @CString string name;
}

/// `CMSG_PET_CAST_SPELL`
struct ClientPetCastSpell
{
    ulong guid;
    static if (isWotlk)
        ubyte castCount; /// 3.3.5a: the cast's number, then the spell and the cast flags (TrinityCore 3.3.5)
    uint spell;
    static if (isWotlk)
        ubyte castFlags;
    SpellTargets targets;

    static if (isWotlk)
    {
        ulong destinationTransport; /// The destination is relative to this object's position.

        static ClientPetCastSpell read(ref ByteReader r)
        {
            ClientPetCastSpell request;
            request.guid = r.read!ulong;
            request.castCount = r.read!ubyte;
            request.spell = r.read!uint;
            request.castFlags = r.read!ubyte;
            request.targets = SpellTargets.read(r, request.destinationTransport);
            return request;
        }

        Packet encode() const
        {
            ByteWriter w;
            w.put(guid);
            w.put(castCount);
            w.put(spell);
            w.put(castFlags);
            targets.write(w, destinationTransport);
            return Packet(Opcode.CMSG_PET_CAST_SPELL, w.data);
        }
    }
}

/// `CMSG_PET_SET_ACTION`: one button set, or two swapped.
struct ClientPetSetAction
{
    ulong guid;
    uint[2] position, data;
    uint count; /// 1 or 2: not on the wire

    static ClientPetSetAction read(ref ByteReader reader)
    {
        ClientPetSetAction result;
        result.guid = reader.read!ulong;
        result.count = reader.remaining >= 16 ? 2 : 1;
        foreach (i; 0 .. result.count)
        {
            result.position[i] = reader.read!uint;
            result.data[i] = reader.read!uint;
        }
        return result;
    }
}

/// `CMSG_PET_SPELL_AUTOCAST`
struct ClientPetSpellAutocast
{
    ulong guid;
    uint spell;
    ubyte on;
}

/// `CMSG_PET_CANCEL_AURA`
struct ClientPetCancelAura
{
    ulong guid;
    uint spell;
}

/// `CMSG_UNSTABLE_PET`, `CMSG_STABLE_SWAP_PET`: a stabled pet taken out (or swapped for the one out).
struct ClientUnstablePet
{
    ulong npc;
    uint number; /// the pet's
}

/**
 * 2.4.3's `SMSG_TOTEM_CREATED`: totem `totem` in the totem bar's `slot`, for `ms`, of `spell` (the cores' layout:
 * CMaNGOS-tbc `EffectSummonTotem`, TrinityCore 3.3.5 the same).
 */
Packet totemCreated(ubyte slot, ulong totem, uint ms, uint spell)
{
    import dmangos.bytes : ByteWriter;

    ByteWriter w;
    w.put(slot);
    w.put(totem);
    w.put(ms);
    w.put(spell);
    return Packet(Opcode.SMSG_TOTEM_CREATED, w.data.dup);
}

unittest
{
    assert(totemCreated(2, 7, 120_000, 3599).body_.length == 1 + 8 + 4 + 4);
}
