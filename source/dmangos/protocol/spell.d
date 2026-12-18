/**
 * The spell packets of the 1.12 client (docs/PROTOCOL.md): a cast's result, start, go and failure, and the
 * combat log's spell lines (damage, heal, energize, execute, miss).
 */
module dmangos.protocol.spell;

import std.typecons : Flag, No, Yes;

import dmangos.protocol.packet : ServerPacket;
import dmangos.serialization;
import dmangos.bytes;
import dmangos.protocol.packet : Packet;
import dmangos.world.session.opcodes : Opcode;
import dmangos.world.spells.casting : castFlagUnknown2, castFlagUnknown9, executeTarget, SpellCastResult, SpellMissInfo,
    SpellTargets, TargetFlags, TargetResult;
import dmangos.world.spells : SpellInfo;

import dmangos.clientversion : isTbc;
import dmangos.clientversion : isWotlk;
import dmangos.protocol.combat : schoolOnWire;

/**
 * `SMSG_CAST_RESULT`: 0 for success, or 2 and the reason. 2.4.3's has no status: the reason and the client's
 * `castCount` (its cast's number, from `CMSG_CAST_SPELL`), and success is not sent (CMaNGOS-tbc `SendCastResult`; see
 * `WorldSession.deliverCastResult`).
 */
Packet castResultPacket(uint spell, SpellCastResult result, const SpellInfo* info = null, ubyte castCount = 0,
    uint missingReagent = 0)
{
    ByteWriter w;
    static if (isWotlk)
    {
        // 3.3.5a: the cast's number, the spell, the reason (the client's `Packet_SMSG_CAST_FAILED`, baaronz/decomp)
        w.put(castCount);
        w.put(spell);
        w.put(cast(ubyte) result);
    }
    else
    {
        w.put(spell);
    }
    if (!isTbc && result == SpellCastResult.ok)
        w.put(ubyte(0));
    else
    {
        static if (!isTbc)
            w.put(ubyte(2));
        static if (!isWotlk)
            w.put(cast(ubyte) result);
        static if (isTbc && !isWotlk)
            w.put(castCount);
        if (info !is null && result == SpellCastResult.equippedItemClass)
        {
            w.put(cast(uint) info.equippedItemClass);
            w.put(cast(uint) info.equippedItemSubClassMask);
        }
        else if (missingReagent && result == SpellCastResult.reagents)
            w.put(missingReagent); // the one lacking (the 3.3.5a client names it: `Spell_C_HaveSpellReagents`)
        else if (isTbc && missingReagent && result == SpellCastResult.needMoreItems)
        {
            // what to prospect or mill, and how many it takes (the 3.3.5a client's `Spell_C_SpellFailed`: the item,
            // then the count)
            w.put(missingReagent);
            w.put(5u);
        }
        else if (info !is null && result == SpellCastResult.reagents)
        {
            foreach (i, reagent; info.reagents)
                if (reagent > 0)
                {
                    w.put(cast(uint) reagent);
                    break;
                }
        }
        else if (info !is null && result == SpellCastResult.requiresSpellFocus)
            w.put(info.casting.requiresSpellFocus);
        else if (info !is null && result == SpellCastResult.totems)
            foreach (totem; info.casting.totems)
                if (totem)
                    w.put(totem);
        static if (isTbc)
            if (info !is null && result == SpellCastResult.totemCategory)
                foreach (kind; info.casting.totemCategories)
                    if (kind)
                    {
                        w.put(kind);
                        break;
                    }
    }
    return Packet(Opcode.SMSG_CAST_RESULT, w.data.dup);
}

static if (isWotlk)
unittest
{
    assert(castResultPacket(31_252, SpellCastResult.needMoreItems, null, 3, 2770).body_
        == [3, 0x14, 0x7A, 0, 0, 0x37, 0xD2, 0x0A, 0, 0, 5, 0, 0, 0]);
}

/// A pet's cast refused, to its owner: `castResultPacket`'s, or 2.4.3's `SMSG_PET_CAST_FAILED` (the same without the
/// cast count: CMaNGOS-tbc `Spell::SendCastResult`).
Packet petCastFailed(uint spell, SpellCastResult result, const SpellInfo* info = null)
{
    auto refusal = castResultPacket(spell, result, info);
    static if (isWotlk) // (3.3.5a's is the cast failure's own: `Packet_SMSG_PET_CAST_FAILED`)
        refusal = Packet(Opcode.SMSG_PET_CAST_FAILED, refusal.body_);
    else static if (isTbc)
        refusal = Packet(Opcode.SMSG_PET_CAST_FAILED, refusal.body_[0 .. 5] ~ refusal.body_[6 .. $]);
    return refusal;
}

/**
 * `SMSG_SPELL_START` (2.4.3's has the caster's `castCount` after the spell). Its first guid is the item cast from
 * (`castItem`), or the caster: the client starts the item's cooldown, not the spell's, from it (the 3.3.5a client's
 * `OnSpellGo`, baaronz/decomp; CMaNGOS-classic writes the item there too).
 */
/**
 * 2.4.3 and 3.3.5a: the projectile a ranged spell shows (cast flag 0x20): its display id and inventory type, the
 * ammo's or a thrown weapon's own (OregonCore `WriteAmmoToPacket`; baaronz/decomp `Spell_C` reads them after the
 * targets and calls `UpdateAmmoModel`). None: no flag.
 */
struct SpellAmmo
{
    uint displayId;
    uint inventoryType;
}

private enum uint castFlagAmmo = 0x20;
// 3.3.5a's supplementary cast data and the flag that suppresses a GCD for a controlled unit.
private enum uint castFlagPowerLeft = 0x800, castFlagNoGlobalCooldown = 0x40000, castFlagRuneList = 0x200000;

/**
 * 3.3.5a: the runes a Death Knight's cast spent, in its `SMSG_SPELL_GO` (cast flags 0x800 and 0x200000, which the
 * client needs both of: baaronz/decomp `PendingSpellCast::OnSpellGo`): the ready runes before and after, a bit each,
 * and each spent rune's refresh, out of 255.
 */
struct SpellRunes
{
    bool shown; ///
    ubyte before, after; ///
    ubyte[6] progress; ///
}

Packet spellStartPacket(ulong caster, uint spell, uint castTimeMs, const ref SpellTargets targets, ubyte castCount = 0,
    ulong castItem = 0, SpellAmmo ammo = SpellAmmo.init)
{
    ByteWriter w;
    w.putPackedGuid(castItem ? castItem : caster);
    w.putPackedGuid(caster);
    static if (isWotlk)
    {
        // 3.3.5a: the cast's number before the spell, the flags 32 bits (the client's `OnSpellStartPacket`)
        w.put(castCount);
        w.put(spell);
        w.put(uint(castFlagUnknown2) | (ammo.displayId ? castFlagAmmo : 0));
    }
    else
    {
        w.put(spell);
        static if (isTbc)
            w.put(castCount);
        w.put(cast(typeof(castFlagUnknown2))(castFlagUnknown2 | (ammo.displayId ? castFlagAmmo : 0)));
    }
    w.put(castTimeMs);
    targets.write(w);
    static if (isTbc)
        if (ammo.displayId)
        {
            w.put(ammo.displayId);
            w.put(ammo.inventoryType);
        }
    return Packet(Opcode.SMSG_SPELL_START, w.data.dup);
}

/// 3.3.5a's `SMSG_ADD_RUNE_POWER`: runes made ready (a bit each), their refresh ended (`CGRuneInfo::AddRunePower`).
Packet addRunePower(uint runes)
{
    ByteWriter w;
    w.put(runes);
    return Packet(Opcode.SMSG_ADD_RUNE_POWER, w.data.dup);
}

/// 3.3.5a's `SMSG_CONVERT_RUNE`: rune `rune` (0-5) is now of `type` (3: death; `CGRuneInfo::ConvertRune`).
Packet convertRune(ubyte rune, ubyte type)
{
    ByteWriter w;
    w.put(rune);
    w.put(type);
    return Packet(Opcode.SMSG_CONVERT_RUNE, w.data.dup);
}

/// `SMSG_SPELL_GO`: who was hit, who missed (and how), and the targets.
Packet spellGoPacket(ulong caster, uint spell, const(TargetResult)[] results, const ref SpellTargets targets,
    ulong castItem = 0, ubyte castCount = 0, SpellAmmo ammo = SpellAmmo.init, SpellRunes runes = SpellRunes.init,
    bool skipGlobalCooldown = false)
{
    ByteWriter w;
    w.putPackedGuid(castItem ? castItem : caster); // (the item cast from: `spellStartPacket`)
    w.putPackedGuid(caster);
    static if (isWotlk)
    {
        w.put(castCount); // (as `spellStartPacket`)
        w.put(spell);
        w.put(uint(castFlagUnknown9) | (ammo.displayId ? castFlagAmmo : 0)
            | (runes.shown ? castFlagPowerLeft | castFlagRuneList : 0)
            | (skipGlobalCooldown ? castFlagNoGlobalCooldown : 0));
    }
    else
    {
        w.put(spell);
        w.put(cast(typeof(castFlagUnknown9))(castFlagUnknown9 | (ammo.displayId ? castFlagAmmo : 0)));
    }
    static if (isTbc)
    {
        import core.time : MonoTime;
        w.put(cast(uint)(MonoTime.currTime - MonoTime.zero).total!"msecs"); // 2.4.3: the server's clock, in ms
    }
    // The client has one byte for each list's length. Only the listed targets are capped.
    foreach (listMisses; [false, true])
    {
        ubyte count;
        const offset = w.data.length;
        w.put(count);
        foreach (r; results)
            if ((r.miss != SpellMissInfo.none) == listMisses)
            {
                if (count == ubyte.max)
                    break;
                w.put(r.guid);
                if (listMisses)
                {
                    w.put(cast(ubyte) r.miss);
                    if (r.miss == SpellMissInfo.reflect)
                        w.put(ubyte(0)); // the reflected spell's own result: a hit (CMaNGOS `Spell::WriteSpellGoTargets`)
                }
                ++count;
            }
        w.patch(offset, count);
    }
    targets.write(w);
    static if (isWotlk)
        if (runes.shown)
        {
            w.put(0u); // the power left: unread for a rune spell
            w.put(runes.before);
            w.put(runes.after);
            foreach (i, progress; runes.progress)
                if (runes.before & (1 << i) && !(runes.after & (1 << i)))
                    w.put(progress);
        }
    static if (isTbc)
        if (ammo.displayId) // (after the targets; 3.3.5a: before the location byte; OregonCore `SendSpellGo`)
        {
            w.put(ammo.displayId);
            w.put(ammo.inventoryType);
        }
    static if (isWotlk)
        if (targets.mask & imported!"dmangos.world.spells.casting".TargetFlags.destLocation)
            w.put(ubyte(0)); // 3.3.5a: a byte after a location target (TrinityCore 3.3.5's `SendSpellGo`)
    return Packet(Opcode.SMSG_SPELL_GO, w.data.dup);
}

/// `SMSG_SPELL_FAILURE` (to everyone around) for an interrupted cast.
Packet spellFailurePacket(ulong caster, uint spell, SpellCastResult result, ubyte castCount = 0)
{
    ByteWriter w;
    w.putPackedGuid(caster);
    static if (isWotlk)
        w.put(castCount); // 3.3.5a: the cast's number
    w.put(spell);
    w.put(cast(ubyte) result);
    return Packet(Opcode.SMSG_SPELL_FAILURE, w.data.dup);
}

/**
 * An interrupted or failed cast as those around see it: `SMSG_SPELL_FAILURE`, and in 3.3.5a `SMSG_SPELL_FAILED_OTHER`
 * too, the packet its client stops another's cast bar by (survey 2 #10; TrinityCore 3.3.5 `Spell::SendInterrupted`
 * sends both, alike).
 */
Packet[] spellFailurePackets(ulong caster, uint spell, SpellCastResult result, ubyte castCount = 0)
{
    auto failure = spellFailurePacket(caster, spell, result, castCount);
    static if (isWotlk)
        return [failure, Packet(Opcode.SMSG_SPELL_FAILED_OTHER, failure.body_.dup)];
    else
        return [failure];
}

/// `SMSG_SPELLNONMELEEDAMAGELOG`; `victimHealth` the target's health before the damage (3.3.5a tells what the damage
/// had beyond it, the combat log's "(N overkill)", as TrinityCore 3.3.5 does).
Packet nonMeleeDamageLog(ulong target, ulong attacker, uint spell, uint damage, uint school, uint absorb, int resist,
    Flag!"periodic" periodic, uint blocked, Flag!"crit" crit, uint victimHealth = uint.max)
{
    enum uint hitTypeCrit = 0x02;
    ByteWriter w;
    w.putPackedGuid(target);
    w.putPackedGuid(attacker);
    w.put(spell);
    w.put(damage);
    static if (isWotlk)
        w.put(damage > victimHealth ? damage - victimHealth : 0u); // overkill (`HandleSpellNonMeleeDamageLog`, baaronz/decomp)
    w.put(cast(ubyte) schoolOnWire(school));
    w.put(absorb);
    w.put(resist);
    w.put(ubyte(periodic));
    w.put(ubyte(0));
    w.put(blocked);
    w.put(crit ? hitTypeCrit : 0u);
    w.put(ubyte(0));
    return Packet(Opcode.SMSG_SPELLNONMELEEDAMAGELOG, w.data.dup);
}

/// `SMSG_SPELLHEALLOG`
Packet healLog(ulong target, ulong caster, uint spell, uint amount, bool crit, uint absorbed = 0)
{
    ByteWriter w;
    w.putPackedGuid(target);
    w.putPackedGuid(caster);
    w.put(spell);
    w.put(amount);
    static if (isWotlk) // overhealing and absorbed (`HandleSpellHealLog`, baaronz/decomp)
    {
        w.put(0u);
        w.put(absorbed);
    }
    w.put(ubyte(crit));
    static if (isTbc)
        w.put(ubyte(0)); // 2.4.3 (CMaNGOS-tbc and OregonCore `SendHealSpellLog`)
    return Packet(Opcode.SMSG_SPELLHEALLOG, w.data.dup);
}

/// `SMSG_SPELLENERGIZELOG`
Packet energizeLog(ulong target, ulong caster, uint spell, uint power, uint amount)
{
    ByteWriter w;
    w.putPackedGuid(target);
    w.putPackedGuid(caster);
    w.put(spell);
    w.put(power);
    w.put(amount);
    return Packet(Opcode.SMSG_SPELLENERGIZELOG, w.data.dup);
}

/**
 * `SMSG_SPELLLOGEXECUTE` of one effect on one target (CMaNGOS's `SpellLog::AddLog` and `SendToSet`): the
 * caster, the spell, one effect, one target, and what the effect writes of it (`targetData`: the target's
 * packed guid, then for some effects more: a power drain's amount, power and multiplier, extra attacks'
 * count, an interrupted spell). It gives the client's combat log its line ("X drains 30 Mana from Y",
 * "You gain 1 extra attack", "You interrupt ..."). The targets' guids are packed, as the 1.12 client reads
 * them (CMaNGOS writes them whole).
 */
Packet executeLog(ulong caster, uint spell, uint effect, const(ubyte)[] targetData)
{
    ByteWriter w;
    w.putPackedGuid(caster);
    w.put(spell);
    w.put(1u); // effects
    w.put(effect);
    w.put(1u); // targets of it
    w.putBytes(targetData);
    return Packet(Opcode.SMSG_SPELLLOGEXECUTE, w.data.dup);
}

/// `SMSG_SPELLLOGMISS` for one target.
Packet spellMissLog(uint spell, ulong caster, ulong target, SpellMissInfo miss)
{
    ByteWriter w;
    w.put(spell);
    w.put(caster);
    w.put(ubyte(0));
    w.put(1u);
    w.put(target);
    w.put(cast(ubyte) miss);
    return Packet(Opcode.SMSG_SPELLLOGMISS, w.data.dup);
}

static if (!isTbc) // (1.12's layout; 2.4.3's and 3.3.5a's differ)
unittest
{
    TargetResult[] crowd;
    foreach (ulong guid; 10 .. 266)
    {
        crowd ~= TargetResult(guid, SpellMissInfo.none);
        crowd ~= TargetResult(guid + 1000, SpellMissInfo.resist);
    }
    const targets = SpellTargets.init;
    auto packet = ByteReader(spellGoPacket(1, 2, crowd, targets).body_);
    assert(packet.readPackedGuid() == 1 && packet.readPackedGuid() == 1);
    assert(packet.read!uint == 2 && packet.read!ushort == castFlagUnknown9);
    assert(packet.read!ubyte == ubyte.max);
    foreach (ulong guid; 10 .. 265)
        assert(packet.read!ulong == guid);
    assert(packet.read!ubyte == ubyte.max);
    foreach (ulong guid; 1010 .. 1265)
        assert(packet.read!ulong == guid && packet.read!ubyte == SpellMissInfo.resist);
    assert(SpellTargets.read(packet).mask == TargetFlags.self && packet.empty);

    const lock = SpellTargets(mask: TargetFlags.locked, gameObject: 0xF110_0000_0000_0042);
    ByteWriter encoded;
    lock.write(encoded);
    auto encodedLock = ByteReader(encoded.data);
    assert(SpellTargets.read(encodedLock) == lock && encodedLock.empty);
}

///
unittest
{
    import dmangos.bytes : ByteReader;

    const body_ = executeLog(0x10, 5138, 8, executeTarget(0xF130000000000042UL, 30u, 0u, 1.5f)).body_;
    auto r = ByteReader(body_);
    assert(r.readPackedGuid == 0x10 && r.read!uint == 5138 && r.read!uint == 1 && r.read!uint == 8 && r.read!uint == 1);
    assert(r.read!ulong == 0xF130000000000042UL && r.read!uint == 30 && r.read!uint == 0 && r.read!float == 1.5f);
    assert(r.empty);
}

/// `SMSG_LEARNED_SPELL`
struct ServerLearnedSpell
{
    mixin ServerPacket!(Opcode.SMSG_LEARNED_SPELL);
    uint spell;
    static if (isWotlk)
        ushort slot; /// 3.3.5a: and a slot (the client's `Packet_SMSG_LEARNED_SPELL`)
}

/// `SMSG_REMOVED_SPELL`
struct ServerRemovedSpell
{
    mixin ServerPacket!(Opcode.SMSG_REMOVED_SPELL);
    static if (isWotlk)
        uint spell; /// (3.3.5a's ids are 32 bits)
    else
        ushort spell;
}

/// One spellbook entry of `SMSG_INITIAL_SPELLS`.
struct InitialSpell
{
    static if (isWotlk)
        uint spell; /// (3.3.5a's ids are 32 bits: `Packet_SMSG_INITIAL_SPELLS`, baaronz/decomp)
    else
        ushort spell;
    ushort unknown; /// "it's not slot id"
}

/// One cooldown of `SMSG_INITIAL_SPELLS`.
struct InitialCooldown
{
    static if (isWotlk)
        uint spell; /// (3.3.5a's ids are 32 bits)
    else
        ushort spell;
    ushort item;
    ushort category;
    uint spellMs;    /// the spell's own cooldown left (0 when its category's is given)
    uint categoryMs; /// its category's cooldown left
}

/// `SMSG_INITIAL_SPELLS`: the spellbook and the cooldowns running.
struct ServerInitialSpells
{
    mixin ServerPacket!(Opcode.SMSG_INITIAL_SPELLS);
    ubyte unknown;
    @LengthPrefix!ushort InitialSpell[] spells;
    @LengthPrefix!ushort InitialCooldown[] cooldowns;
}

/// `SMSG_PLAY_SPELL_VISUAL`: a visual kit (`SpellVisualKit.dbc`) on an object.
struct ServerPlaySpellVisual
{
    mixin ServerPacket!(Opcode.SMSG_PLAY_SPELL_VISUAL);
    ulong guid;
    uint kit;
}

/// `SMSG_PLAY_SPELL_IMPACT`
struct ServerPlaySpellImpact
{
    mixin ServerPacket!(Opcode.SMSG_PLAY_SPELL_IMPACT);
    ulong guid;
    uint kit;
}

/// `SMSG_SUPERCEDED_SPELL`: a higher rank replaces a spell in the spellbook and on the action bars.
struct ServerSupercededSpell
{
    mixin ServerPacket!(Opcode.SMSG_SUPERCEDED_SPELL);
    static if (isWotlk)
    {
        uint oldSpell; /// (3.3.5a's ids are 32 bits)
        uint newSpell;
    }
    else
    {
        ushort oldSpell;
        ushort newSpell;
    }
}

/// A spell and how long it is locked out, for `spellCooldown`.
struct SpellLockout
{
    uint spell;
    uint ms;
}

/// `SMSG_SPELL_COOLDOWN`: player `guid`'s spells locked out (a school's lockout, an interrupt's).
Packet spellCooldown(ulong guid, const(SpellLockout)[] spells)
{
    ByteWriter w;
    w.put(guid);
    static if (isTbc)
        w.put(ubyte(0)); // 2.4.3: flags (1: the global cooldown too)
    foreach (s; spells)
    {
        w.put(s.spell);
        w.put(s.ms);
    }
    return Packet(Opcode.SMSG_SPELL_COOLDOWN, w.data);
}

/// `SMSG_CANCEL_AUTO_REPEAT`: the auto-repeated spell (Auto Shot, a wand) stops.
Packet cancelAutoRepeat()
{
    return Packet(Opcode.SMSG_CANCEL_AUTO_REPEAT, null);
}

/// `SMSG_SPELL_DELAYED`: player `guid`'s cast is pushed back by `ms`.
Packet spellDelayed(ulong guid, uint ms)
{
    ByteWriter w;
    static if (isTbc)
        w.putPackedGuid(guid);
    else
        w.put(guid);
    w.put(ms);
    return Packet(Opcode.SMSG_SPELL_DELAYED, w.data);
}

/// `MSG_CHANNEL_START`: the player channels `spell` for `ms` (2.4.3's names the `caster` first).
Packet channelStart(ulong caster, uint spell, uint ms)
{
    ByteWriter w;
    static if (isTbc)
        w.putPackedGuid(caster);
    w.put(spell);
    w.put(ms);
    return Packet(Opcode.MSG_CHANNEL_START, w.data);
}

/// `MSG_CHANNEL_UPDATE`: `ms` of the channel are left (0: it ended) (2.4.3's names the `caster` first).
Packet channelUpdate(ulong caster, uint ms)
{
    ByteWriter w;
    static if (isTbc)
        w.putPackedGuid(caster);
    w.put(ms);
    return Packet(Opcode.MSG_CHANNEL_UPDATE, w.data);
}

/// `SMSG_SPELLINSTAKILLLOG`: `spell` killed `target` outright.
Packet instakillLog(ulong target, uint spell, ulong caster = 0)
{
    ByteWriter w;
    static if (isTbc)
        w.put(caster); // 2.4.3: the caster first (CMaNGOS-tbc and OregonCore)
    w.put(target);
    w.put(spell);
    return Packet(Opcode.SMSG_SPELLINSTAKILLLOG, w.data);
}

/// `SMSG_CLEAR_COOLDOWN`: player `guid`'s cooldown of `spell` is over; `SMSG_COOLDOWN_EVENT`: it starts now (a
/// cooldown that waits for an event: a stealth's, a combat's end).
Packet clearCooldown(uint spell, ulong guid)
{
    ByteWriter w;
    w.put(spell);
    w.put(guid);
    return Packet(Opcode.SMSG_CLEAR_COOLDOWN, w.data);
}

/// ditto
Packet cooldownEvent(uint spell, ulong guid)
{
    ByteWriter w;
    w.put(spell);
    w.put(guid);
    return Packet(Opcode.SMSG_COOLDOWN_EVENT, w.data);
}

/// `SMSG_UPDATE_AURA_DURATION`: the aura in `slot` lasts `ms` more.
Packet updateAuraDuration(ubyte slot, uint ms)
{
    ByteWriter w;
    w.put(slot);
    w.put(ms);
    return Packet(Opcode.SMSG_UPDATE_AURA_DURATION, w.data);
}

/**
 * 2.4.3's `SMSG_SET_EXTRA_AURA_INFO`: the aura of `spell` in `slot` of the unit `target`, the caster's own, lasts `maxMs`
 * (-1: until cancelled) and has `ms` left, for the caster's target frame (both cores' `SendAuraDurationToCaster`,
 * CMaNGOS-tbc and OregonCore, which agree on the layout).
 */
Packet extraAuraInfo(ulong target, ubyte slot, uint spell, int maxMs, int ms)
{
    ByteWriter w;
    w.putPackedGuid(target);
    w.put(slot);
    w.put(spell);
    w.put(maxMs);
    w.put(cast(uint)(maxMs == -1 || ms < 0 ? 0 : ms));
    return Packet(Opcode.SMSG_SET_EXTRA_AURA_INFO, w.data);
}

/// `SMSG_SET_FLAT_SPELL_MODIFIER` (`flat`), `SMSG_SET_PCT_SPELL_MODIFIER`: the talents' modifier `op` of the spells of
/// family bit `bit` is `value` now.
Packet spellModifier(bool flat, ubyte bit, ubyte op, int value)
{
    ByteWriter w;
    w.put(bit);
    w.put(op);
    w.put(value);
    return Packet(flat ? Opcode.SMSG_SET_FLAT_SPELL_MODIFIER : Opcode.SMSG_SET_PCT_SPELL_MODIFIER, w.data);
}

/// `MSG_TALENT_WIPE_CONFIRM`: trainer `trainer` would reset the talents for `cost` (0, 0: nothing to reset).
Packet talentWipeConfirm(ulong trainer, uint cost)
{
    ByteWriter w;
    w.put(trainer);
    w.put(cost);
    return Packet(Opcode.MSG_TALENT_WIPE_CONFIRM, w.data);
}

/// `SMSG_FEIGN_DEATH_RESISTED`
Packet feignDeathResisted()
{
    return Packet(Opcode.SMSG_FEIGN_DEATH_RESISTED, null);
}

/// `CMSG_LEARN_TALENT`
struct ClientLearnTalent
{
    uint talentId;
    uint rank;
}

/// `CMSG_LEARN_PREVIEW_TALENTS` (3.3.5a): the ranks the frame's preview chose, learned in order.
/// The most ranks a talent preview can hold: one a talent point (3.3.5a: 71 at level 80), with room to spare.
enum size_t maxPreviewRanks = 100;

struct ClientLearnPreviewTalents
{
    @LengthPrefix!uint ClientLearnTalent[] talents;
}

/// A talent and its rank (0 the first) in `talentsInfo`.
struct TalentRank
{
    uint talentId;
    ubyte rank;
}

/**
 * `SMSG_TALENTS_INFO` (3.3.5a): a player's (not a pet's) points left and its one talent group, active, with its
 * ranks and its six glyphs (the client's `ReadTalentGroups`, baaronz/decomp; TrinityCore 3.3.5
 * `Player::SendTalentsInfoData`).
 */
Packet talentsInfo(uint unspent, const(TalentRank)[] ranks, const ushort[6] glyphs = [0, 0, 0, 0, 0, 0])
{
    ByteWriter w;
    w.put(ubyte(0)); // not a pet's
    putTalentGroups(w, unspent, ranks, glyphs);
    return Packet(Opcode.SMSG_TALENTS_INFO, w.data);
}

/// `SMSG_TALENTS_INFO` (3.3.5a) of the player's pet: the points left and its ranks.
Packet petTalentsInfo(uint unspent, const(TalentRank)[] ranks)
{
    ByteWriter w;
    w.put(ubyte(1)); // a pet's
    w.put(unspent);
    w.put(cast(ubyte) ranks.length);
    foreach (r; ranks)
    {
        w.put(r.talentId);
        w.put(r.rank);
    }
    return Packet(Opcode.SMSG_TALENTS_INFO, w.data);
}

/// The points left and the talent groups, as `talentsInfo` and 3.3.5a's inspect send them (the client's
/// `ReadTalentGroups`).
void putTalentGroups(ref ByteWriter w, uint unspent, const(TalentRank)[] ranks,
    const ushort[6] glyphs = [0, 0, 0, 0, 0, 0]) pure @safe
{
    putTalentGroups(w, unspent, [TalentGroup(ranks, glyphs)], 0);
}

/// A talent group (3.3.5a's dual specialization): its ranks and its six glyphs.
struct TalentGroup
{
    const(TalentRank)[] ranks;
    ushort[6] glyphs;
}

/// ditto: `groups` (one or two, in order), `active` the one in use
void putTalentGroups(ref ByteWriter w, uint unspent, const(TalentGroup)[] groups, ubyte active) pure @safe
{
    w.put(unspent);
    w.put(cast(ubyte) groups.length);
    w.put(active);
    foreach (ref g; groups)
    {
        w.put(cast(ubyte) g.ranks.length);
        foreach (r; g.ranks)
        {
            w.put(r.talentId);
            w.put(r.rank);
        }
        enum ubyte glyphSlots = 6;
        w.put(glyphSlots);
        foreach (glyph; g.glyphs)
            w.put(glyph);
    }
}

/// `SMSG_TALENTS_INFO` (3.3.5a) of a player of two talent groups (`putTalentGroups`)
Packet talentGroupsInfo(uint unspent, const(TalentGroup)[] groups, ubyte active)
{
    ByteWriter w;
    w.put(ubyte(0)); // not a pet's
    putTalentGroups(w, unspent, groups, active);
    return Packet(Opcode.SMSG_TALENTS_INFO, w.data);
}

/// A worn item as 3.3.5a's inspect shows it (the client's `ReadInspectItems`, baaronz/decomp Player_C.cpp).
struct InspectItem
{
    uint entry;                 /// 0: nothing worn there
    ushort[12] enchantments;    /// by enchantment slot; 0 none
    ushort randomProperty;
    ulong creator;
    uint seed;
}

/**
 * 3.3.5a's `SMSG_INSPECT_TALENT`: `guid` (packed), its talent groups (`putTalentGroups`), then each worn slot's item
 * (a mask of the slots, then each: its entry, a mask of its enchantments and each of them, its random property, its
 * creator packed, its seed) (`Packet_SMSG_INSPECT_TALENT`, `ReadInspectItems`, baaronz/decomp Player_C.cpp).
 */
Packet wotlkInspectTalent(ulong guid, uint unspent, const(TalentRank)[] ranks,
    const ushort[6] glyphs, const ref InspectItem[19] items)
{
    ByteWriter w;
    w.putPackedGuid(guid);
    putTalentGroups(w, unspent, ranks, glyphs);
    uint mask;
    foreach (i, ref item; items)
        if (item.entry)
            mask |= 1u << i;
    w.put(mask);
    foreach (ref item; items)
        if (item.entry)
        {
            w.put(item.entry);
            ushort enchantMask;
            foreach (k, e; item.enchantments)
                if (e)
                    enchantMask |= cast(ushort)(1 << k);
            w.put(enchantMask);
            foreach (e; item.enchantments)
                if (e)
                    w.put(e);
            w.put(item.randomProperty);
            w.putPackedGuid(item.creator);
            w.put(item.seed);
        }
    return Packet(Opcode.SMSG_INSPECT_TALENT, w.data);
}

/// 3.3.5a's `CMSG_REMOVE_GLYPH`: the socket emptied.
struct ClientRemoveGlyph
{
    uint slot;
}

/// `CMSG_CANCEL_AURA`
struct ClientCancelAura
{
    uint spell;
}

/// `CMSG_CANCEL_CAST`, `CMSG_CANCEL_CHANNELLING`
struct ClientSpellId
{
    uint id;
}

/// `CMSG_UNLEARN_SKILL`
struct ClientUnlearnSkill
{
    uint skill;
}

/// `CMSG_CAST_SPELL`
struct ClientCastSpell
{
    static if (isWotlk)
    {
        // 3.3.5a: the cast's number first, then the spell, the cast flags, the targets (and a missile's trajectory
        // after them, with flag 2: not read) (the client's `Spell_C_SendCast`, baaronz/decomp)
        ubyte castCount;
        uint id;
        ubyte castFlags;
    }
    else
    {
        uint id;
        static if (isTbc)
            ubyte castCount; /// 2.4.3: the client's number for this cast, echoed in its result and start
    }
    SpellTargets targets;

    static if (isWotlk)
        Packet encode() const
        {
            ByteWriter w;
            w.put(castCount);
            w.put(id);
            w.put(castFlags);
            targets.write(w);
            return Packet(Opcode.CMSG_CAST_SPELL, w.data);
        }
}

/// `CMSG_CANCEL_CAST`: the spell whose cast the client cancels (3.3.5a: after the cast's number).
struct ClientCancelCast
{
    static if (isWotlk)
        ubyte castCount;
    uint id;
}

/// `CMSG_USE_ITEM`
struct ClientUseItem
{
    ubyte bag, slot;
    static if (isWotlk)
    {
        // 3.3.5a: the cast's number, the spell, the item, the glyph slot, the cast flags (`Spell_C_SendCast`)
        ubyte castCount;
        uint spellId;
        ulong itemGuid;
        uint glyphSlot;
        ubyte castFlags;
    }
    else
    {
        ubyte spellCount;
        static if (isTbc)
        {
            ubyte castCount; /// 2.4.3: as `ClientCastSpell`'s
            ulong itemGuid;  /// 2.4.3: the item used
        }
    }
    SpellTargets targets;

    static if (isWotlk)
    {
        ulong destinationTransport;

        static ClientUseItem read(ref ByteReader r)
        {
            ClientUseItem request;
            request.bag = r.read!ubyte;
            request.slot = r.read!ubyte;
            request.castCount = r.read!ubyte;
            request.spellId = r.read!uint;
            request.itemGuid = r.read!ulong;
            request.glyphSlot = r.read!uint;
            request.castFlags = r.read!ubyte;
            request.targets = SpellTargets.read(r, request.destinationTransport);
            return request;
        }

        Packet encode() const
        {
            ByteWriter w;
            w.put(bag);
            w.put(slot);
            w.put(castCount);
            w.put(spellId);
            w.put(itemGuid);
            w.put(glyphSlot);
            w.put(castFlags);
            targets.write(w, destinationTransport);
            return Packet(Opcode.CMSG_USE_ITEM, w.data);
        }
    }
}

/// `SMSG_UPDATE_COMBO_POINTS` (2.4.3): the combo points and the target they are on (1.12 keeps them in player fields).
Packet updateComboPoints(ulong target, ubyte points)
{
    ByteWriter w;
    w.putPackedGuid(target);
    w.put(points);
    return Packet(Opcode.SMSG_UPDATE_COMBO_POINTS, w.data);
}

unittest
{
    assert(updateComboPoints(0x05, 3).body_ == [0x01, 0x05, 0x03]);
}

/// 3.3.5a's logs, as its client reads them: a spell's damage and a heal with a crit.
static if (isWotlk)
unittest
{
    const hit = nonMeleeDamageLog(5, 7, 133, 100, 2, 3, 4, No.periodic, 6, Yes.crit).body_;
    // target, caster, spell, damage, overkill, school, absorbed, resisted, 2 bytes, blocked, the crit's bit, a byte
    assert(hit.length == 2 + 2 + 4 + 4 + 4 + 1 + 4 + 4 + 2 + 4 + 4 + 1);
    assert(hit[8 .. 17] == [100, 0, 0, 0, 0, 0, 0, 0, 4] && hit[17] == 3 && hit[21] == 4 && hit[27] == 6 && hit[31] == 2);
    const heal = healLog(5, 7, 2050, 50, crit: true).body_;
    // target, caster, spell, amount, overhealing, absorbed, crit, a byte
    assert(heal.length == 2 + 2 + 4 + 4 + 4 + 4 + 1 + 1 && heal[8] == 50 && heal[20] == 1);
}
