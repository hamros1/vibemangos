/**
 * The melee and combat-log packets of the 1.12 client (docs/PROTOCOL.md): swings and their errors, damage shields,
 * dispels, periodic auras, environmental damage, kills and the durability lost at death.
 */
module dmangos.protocol.combat;

import std.typecons : Flag, No, Nullable, Yes;
import dmangos.serialization;
import dmangos.bytes;
import dmangos.protocol.packet : Packet;
import dmangos.protocol.opcodes : Opcode;
import dmangos.clientversion : isTbc, isWotlk;

/// The kinds of environmental damage (CMaNGOS `EnvironmentalDamageType`).
enum EnvironmentalDamage : ubyte
{
    exhausted = 0,
    drowning = 1,
    fall = 2,
    lava = 3,
    slime = 4,
    fire = 5,
    fallToVoid = 6, /// under the map: shown as a fall, without the durability a fall to death costs
}

/// Flags of a swing in `SMSG_ATTACKERSTATEUPDATE`.
enum HitInfo : uint
{
    normalSwing = 0x00000000,
    normalSwing2 = 0x00000002,
    leftSwing = 0x00000004,
    miss = 0x00000010,
    absorb = 0x00000020,
    resist = 0x00000040,
    criticalHit = 0x00000080,
    block = 0x00000800,
    glancing = 0x00004000,
    crushing = 0x00008000,
    noAction = 0x00010000,
    swingNoHitSound = 0x00080000,
}

/// What happened to the victim of a swing, as `SMSG_ATTACKERSTATEUPDATE` says.
enum VictimState : uint
{
    unaffected = 0,
    normal = 1,
    dodge = 2,
    parry = 3,
    interrupt = 4,
    blocks = 5,
    evades = 6,
    isImmune = 7,
    deflects = 8,
}

/// Wrath's authoritative value for a unit's predicted power bar.
Packet powerUpdate(ulong guid, ubyte power, uint value)
{
    ByteWriter w;
    w.putPackedGuid(guid);
    w.put(power);
    w.put(value);
    return Packet(Opcode.SMSG_POWER_UPDATE, w.data);
}

/// A damage line's school as the client reads it: 1.12 its index, 2.4.3 its mask (CMaNGOS-tbc and OregonCore).
uint schoolOnWire(uint school) pure nothrow @nogc @safe
{
    return isTbc ? 1u << school : school;
}

/**
 * 3.3.5a's hit-info bits for 1.12's (`HitInfo`): an absorb and a resist are each split into all and part of the
 * damage (the client writes their amounts only with one of them), and the later bits move (the client's
 * `ATTACKROUNDINFO::Unpack` and `CGUnit_C::OnAttackerStateUpdate`, baaronz/decomp).
 */
uint wotlkHitInfo(uint hitInfo, uint damage, uint absorbed) pure nothrow @nogc @safe
{

    static immutable uint[2][] moved = [
        [HitInfo.normalSwing2, 0x2], [HitInfo.leftSwing, 0x4], [HitInfo.miss, 0x10],
        [HitInfo.resist, 0x100], [HitInfo.criticalHit, 0x200], [HitInfo.block, 0x2000],
        [HitInfo.glancing, 0x10000], [HitInfo.crushing, 0x20000], [HitInfo.noAction, 0x40000],
        [HitInfo.swingNoHitSound, 0x200000],
    ];
    uint wire;
    foreach (m; moved)
        if (hitInfo & m[0])
            wire |= m[1];
    if ((hitInfo & HitInfo.absorb) || absorbed)
        wire |= damage == 0 ? 0x20 : 0x40; // all of it absorbed, or part
    return wire;
}

unittest
{

    assert(wotlkHitInfo(HitInfo.normalSwing2 | HitInfo.criticalHit, 100, 0) == 0x202, "a crit is not a resist");
    assert(wotlkHitInfo(HitInfo.normalSwing2 | HitInfo.absorb, 0, 40) == 0x22);
    assert(wotlkHitInfo(HitInfo.normalSwing2 | HitInfo.block | HitInfo.glancing, 10, 0) == 0x12002);
}

/// `SMSG_ATTACKERSTATEUPDATE`: one damage line, no debug block; `victimHealth` the victim's health before the blow
/// (3.3.5a tells what the damage had beyond it). `d`: the swing, as `dmangos.world.combat.MeleeDamage` has it.
Packet attackerStateUpdate(Damage)(const ref Damage d, uint victimHealth = uint.max)
{
    static if (isWotlk)
        return wotlkAttackerStateUpdate(d, d.damage > victimHealth ? d.damage - victimHealth : 0);
    else
        return classicAttackerStateUpdate(d);
}

/**
 * 3.3.5a's: the overkill after the damage (the combat log's "(N overkill)": TrinityCore 3.3.5 takes the damage past
 * the victim's health), the absorbed and resisted amounts only with their hit-info bits, the victim's state a byte,
 * the blocked amount only with the block bit (`ATTACKROUNDINFO::Unpack`).
 */
private Packet wotlkAttackerStateUpdate(Damage)(const ref Damage d, uint overkill)
{
    enum uint absorbBits = 0x60, resistBits = 0x180, blockBit = 0x2000;
    const hitInfo = wotlkHitInfo(d.hitInfo, d.damage, d.absorbed) | (d.blocked ? blockBit : 0);
    ByteWriter w;
    w.put(hitInfo);
    w.putPackedGuid(d.attacker);
    w.putPackedGuid(d.target);
    w.put(d.damage);
    w.put(overkill);
    w.put(ubyte(1));
    w.put(schoolOnWire(d.school));
    w.put(float(d.damage));
    w.put(d.damage);
    if (hitInfo & absorbBits)
        w.put(d.absorbed);
    if (hitInfo & resistBits)
        w.put(uint(0));
    w.put(cast(ubyte) d.targetState);
    w.put(uint(0));
    w.put(uint(0)); // spell id
    if (hitInfo & blockBit)
        w.put(d.blocked);
    return Packet(Opcode.SMSG_ATTACKERSTATEUPDATE, w.data);
}

private Packet classicAttackerStateUpdate(Damage)(const ref Damage d)
{
    ByteWriter w;
    w.put(d.hitInfo);
    w.putPackedGuid(d.attacker);
    w.putPackedGuid(d.target);
    w.put(d.damage);
    w.put(ubyte(1));
    w.put(schoolOnWire(d.school));
    w.put(float(d.damage));
    w.put(d.damage);
    w.put(d.absorbed);
    w.put(int(0));  // resisted
    w.put(cast(uint) d.targetState);
    w.put(uint(0));
    w.put(uint(0)); // spell id
    w.put(d.blocked);
    return Packet(Opcode.SMSG_ATTACKERSTATEUPDATE, w.data);
}

/// `SMSG_ATTACKSTART`: `attacker` starts swinging at `victim`.
Packet attackStartPacket(ulong attacker, ulong victim)
{
    ByteWriter w;
    w.put(attacker);
    w.put(victim);
    return Packet(Opcode.SMSG_ATTACKSTART, w.data);
}

/// `SMSG_ATTACKSTOP`: `victim` 0 for none; `dead` says the attacker died.
Packet attackStopPacket(ulong attacker, ulong victim, Flag!"dead" dead)
{
    ByteWriter w;
    w.putPackedGuid(attacker);
    w.putPackedGuid(victim);
    w.put(uint(victim && dead ? 1 : 0));
    return Packet(Opcode.SMSG_ATTACKSTOP, w.data);
}

/// `SMSG_ENVIRONMENTALDAMAGELOG`: who, the kind (a fall under the map shows as a fall), and the damage.
Packet environmentalDamageLog(ulong guid, EnvironmentalDamage type, uint damage, uint absorbed, int resisted)
{
    ByteWriter w;
    w.put(guid);
    w.put(cast(ubyte)(type == EnvironmentalDamage.fallToVoid ? EnvironmentalDamage.fall : type));
    w.put(damage);
    w.put(absorbed);
    w.put(resisted);
    return Packet(Opcode.SMSG_ENVIRONMENTALDAMAGELOG, w.data.dup);
}

/// `SMSG_ATTACKSWING_NOTINRANGE`: the swing's target is out of reach.
Packet attackSwingNotInRange() { return Packet(Opcode.SMSG_ATTACKSWING_NOTINRANGE, null); }

/// `SMSG_ATTACKSWING_BADFACING`: the swing's target is not in front.
Packet attackSwingBadFacing() { return Packet(Opcode.SMSG_ATTACKSWING_BADFACING, null); }

/// `SMSG_ATTACKSWING_DEADTARGET`: the swing's target is dead.
Packet attackSwingDeadTarget() { return Packet(Opcode.SMSG_ATTACKSWING_DEADTARGET, null); }

/// `SMSG_ATTACKSWING_CANT_ATTACK`: the swing's target may not be attacked.
Packet attackSwingCantAttack() { return Packet(Opcode.SMSG_ATTACKSWING_CANT_ATTACK, null); }

/// `SMSG_SPELLDAMAGESHIELD`: `victim`'s damage shield (Thorns) hurt `attacker` by `damage` of `school`.
Packet damageShieldLog(ulong victim, ulong attacker, uint damage, uint school, uint spell = 0)
{
    ByteWriter w;
    w.put(victim);
    w.put(attacker);
    static if (isTbc)
        w.put(spell); // 2.4.3: the shield's spell (CMaNGOS-tbc and OregonCore)
    w.put(damage);
    static if (isWotlk)
        w.put(0u); // overkill, none told
    w.put(schoolOnWire(school));
    return Packet(Opcode.SMSG_SPELLDAMAGESHIELD, w.data);
}

/**
 * 2.4.3's `SMSG_SPELLSTEALLOG`: `caster` stole `spells`' auras from `target` with `stealing`, each "stolen" (0), not
 * passed on (the cores': CMaNGOS-tbc `EffectStealBeneficialBuff`, TrinityCore 3.3.5's alike).
 */
Packet spellStealLog(ulong target, ulong caster, uint stealing, const(uint)[] spells)
{
    ByteWriter w;
    w.putPackedGuid(target);
    w.putPackedGuid(caster);
    w.put(stealing);
    w.put(ubyte(0));
    w.put(cast(uint) spells.length);
    foreach (spell; spells)
    {
        w.put(spell);
        w.put(ubyte(0));
    }
    return Packet(Opcode.SMSG_SPELLSTEALLOG, w.data);
}

/**
 * 2.4.3's `SMSG_DISPEL_FAILED`: `caster`'s `dispelling` failed to take `spells`' auras from `target` (they held: the
 * cores', CMaNGOS-tbc `EffectDispel`).
 */
Packet dispelFailed(ulong caster, ulong target, uint dispelling, const(uint)[] spells)
{
    ByteWriter w;
    w.put(caster);
    w.put(target);
    w.put(dispelling);
    foreach (spell; spells)
        w.put(spell);
    return Packet(Opcode.SMSG_DISPEL_FAILED, w.data);
}

/// `SMSG_SPELLDISPELLOG`: `caster` dispelled `spells`' auras from `target` (2.4.3's names the dispelling spell, and
/// whether each was dispelled (0) or cleansed: CMaNGOS-tbc and OregonCore `EffectDispel`).
Packet dispelLog(ulong target, ulong caster, const(uint)[] spells, uint dispelling = 0,
    Flag!"cleansed" cleansed = No.cleansed)
{
    ByteWriter w;
    w.putPackedGuid(target);
    w.putPackedGuid(caster);
    static if (isTbc)
    {
        w.put(dispelling);
        w.put(ubyte(0));
    }
    w.put(cast(uint) spells.length);
    foreach (i, spell; spells)
    {
        w.put(spell);
        static if (isTbc)
            w.put(ubyte(cleansed ? 1 : 0));
    }
    return Packet(Opcode.SMSG_SPELLDISPELLOG, w.data);
}

/// 3.3.5a's `SMSG_SPELLBREAKLOG`: `attacker`'s `by` (0: a swing) broke the harmful `spells` on `target` (the client's
/// `CombatLog::HandleSpellRemoveLog`, which adds SPELL_AURA_BROKEN or SPELL_AURA_BROKEN_SPELL).
static if (isWotlk)
Packet breakLog(ulong target, ulong attacker, const(uint)[] spells, uint by)
{
    return Packet(Opcode.SMSG_SPELLBREAKLOG, dispelLog(target, attacker, spells, by, Yes.cleansed).body_);
}

static if (isWotlk)
unittest
{
    assert(breakLog(5, 7, [118], 133).body_ == [1, 5, 1, 7, 133, 0, 0, 0, 0, 1, 0, 0, 0, 118, 0, 0, 0, 1]);
    assert(dispelLog(5, 7, [118], 527).body_[$ - 1] == 0);
}

/**
 * `SMSG_PERIODICAURALOG` of `aura`'s effect `i` ticking on `target`: a damage tick's `amount`, school and
 * `absorbed` and `resisted`; a heal's `amount`; a mana leech's power, `amount` and `gainMultiplier`; else the power
 * (`powerOrSchool`) and the `amount` gained or taken. `aura`: a `dmangos.world.spells.auras.Aura`.
 */
Packet periodicAuraLog(Aura)(ulong target, const Aura aura, size_t i, uint amount, uint powerOrSchool,
    uint absorbed = 0, float gainMultiplier = 0, uint resisted = 0)
{
    alias AuraType = typeof(aura.type(i));
    ByteWriter w;
    w.putPackedGuid(target);
    w.putPackedGuid(aura.caster);
    w.put(aura.spell.id);
    w.put(1u);
    w.put(cast(uint) aura.type(i));
    switch (aura.type(i))
    {
    case AuraType.periodicDamage, AuraType.periodicDamagePercent: // (89 read as damage: the 3.3.5a client's
        w.put(amount);                                           // `HandlePeriodicAuraLog`, baaronz/decomp)
        static if (isWotlk)
            w.put(0u); // overkill, none told
        w.put(schoolOnWire(aura.spell.casting.school));
        w.put(absorbed);
        w.put(resisted);
        static if (isWotlk)
            w.put(ubyte(0)); // not critical
        break;
    case AuraType.periodicHeal, AuraType.obsModHealth:
        w.put(amount);
        static if (isWotlk) // overhealing, absorbed; not critical
        {
            w.put(0u);
            w.put(absorbed);
            w.put(ubyte(0));
        }
        break;
    case AuraType.periodicManaLeech:
        w.put(powerOrSchool);
        w.put(amount);
        w.put(gainMultiplier);
        break;
    default:
        w.put(powerOrSchool);
        w.put(amount);
        break;
    }
    return Packet(Opcode.SMSG_PERIODICAURALOG, w.data);
}

/// `SMSG_PARTYKILLLOG`: `killer` dealt `victim` its killing blow.
Packet partyKillLog(ulong killer, ulong victim)
{
    ByteWriter w;
    w.put(killer);
    w.put(victim);
    return Packet(Opcode.SMSG_PARTYKILLLOG, w.data);
}

static if (!isWotlk) // (1.12's and 2.4.3's layout; 3.3.5a's differs)
unittest
{

    static struct Swing
    {
        ulong attacker, target;
        uint hitInfo;
        VictimState targetState;
        uint school, damage, blocked, absorbed;
    }
    Swing d;
    d.attacker = 1;
    d.target = 0xF130_0000_0000_0001;
    d.hitInfo = HitInfo.normalSwing2 | HitInfo.criticalHit;
    d.damage = 42;
    d.targetState = VictimState.normal;
    const update = attackerStateUpdate(d).body_;
    // hit info, packed guids (mask and 1 byte; mask and 3), total, one line (school, float, whole, absorb, resist),
    // state, two zeros, blocked
    assert(update.length == 4 + 2 + 4 + 4 + 1 + 20 + 4 + 4 + 4 + 4);
    assert(update[0 .. 4] == [0x82, 0, 0, 0] && update[10] == 42);
    assert(attackStartPacket(1, 2).body_.length == 16);
    assert(attackStopPacket(1, 0, Yes.dead).body_[$ - 4 .. $] == [0, 0, 0, 0], "no victim: no death flag");
    assert(environmentalDamageLog(7, EnvironmentalDamage.fallToVoid, 100, 0, 0).body_[8] == EnvironmentalDamage.fall);
    assert(environmentalDamageLog(7, EnvironmentalDamage.lava, 100, 5, -3).body_.length == 8 + 1 + 4 + 4 + 4);
}

/// `SMSG_AI_REACTION`: creature `guid` reacts (`reaction`: 2, hostile).
Packet aiReaction(ulong guid, uint reaction)
{
    ByteWriter w;
    w.put(guid);
    w.put(reaction);
    return Packet(Opcode.SMSG_AI_REACTION, w.data);
}

/// `SMSG_CANCEL_COMBAT`: the client stops swinging.
Packet cancelCombat()
{
    return Packet(Opcode.SMSG_CANCEL_COMBAT, null);
}

/// `CMSG_SETSHEATHED`
struct ClientSetSheathed
{
    uint sheathed;
}

/// `CMSG_TOGGLE_PVP`: on or off; left out, the other way round.
struct ClientTogglePvP
{
    @Optional Nullable!ubyte on;
}

/**
 * 3.3.5a's `SMSG_THREAT_UPDATE`, or with `victimChanged` `SMSG_HIGHEST_THREAT_UPDATE`: `unit`'s threat list, each
 * unit's threat in hundredths, highest first; the latter names its victim first (baaronz/decomp
 * `CGUnit_C::UpdateThreat`).
 */
Packet threatUpdate(ulong unit, const(ulong)[] guids, const(uint)[] amounts, ulong victim, bool victimChanged)
in (guids.length == amounts.length)
{
    ByteWriter w;
    w.putPackedGuid(unit);
    if (victimChanged)
        w.putPackedGuid(victim);
    w.put(cast(uint) guids.length);
    foreach (i, guid; guids)
    {
        w.putPackedGuid(guid);
        w.put(amounts[i]);
    }
    return Packet(victimChanged ? Opcode.SMSG_HIGHEST_THREAT_UPDATE : Opcode.SMSG_THREAT_UPDATE, w.data);
}

/// 3.3.5a's `SMSG_THREAT_REMOVE`: `who` is off `unit`'s threat list.
Packet threatRemove(ulong unit, ulong who)
{
    ByteWriter w;
    w.putPackedGuid(unit);
    w.putPackedGuid(who);
    return Packet(Opcode.SMSG_THREAT_REMOVE, w.data);
}

/// 3.3.5a's `SMSG_THREAT_CLEAR`: `unit`'s threat list is empty.
Packet threatClear(ulong unit)
{
    ByteWriter w;
    w.putPackedGuid(unit);
    return Packet(Opcode.SMSG_THREAT_CLEAR, w.data);
}

unittest
{
    const update = threatUpdate(0x1, [0x2, 0x3], [500, 100], 0x2, victimChanged: true);
    assert(update.opcode == Opcode.SMSG_HIGHEST_THREAT_UPDATE && update.body_ == [1, 1, 1, 2, 2, 0, 0, 0, 1, 2, 0xF4,
        1, 0, 0, 1, 3, 100, 0, 0, 0]);
    assert(threatUpdate(0x1, null, null, 0, false).body_ == [1, 1, 0, 0, 0, 0]);
    assert(threatRemove(0x1, 0x2).body_ == [1, 1, 1, 2] && threatClear(0x1).body_ == [1, 1]);
}
