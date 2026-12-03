/**
 * The melee and combat-log packets of the 1.12 client (docs/PROTOCOL.md): swings and their errors, damage shields,
 * dispels, periodic auras, environmental damage, kills and the durability lost at death.
 */
module dmangos.protocol.combat;

import std.typecons : Nullable;
import dmangos.serialization;
import dmangos.bytes;
import dmangos.protocol.packet : Packet;
import dmangos.world.session.opcodes : Opcode;
import dmangos.world.spells.auras : Aura, AuraType;
import dmangos.world.combat : MeleeDamage;
import dmangos.world.character.environment : EnvironmentalDamage;

/// A damage line's school as the client reads it: 1.12 its index, 2.4.3 its mask (CMaNGOS-tbc and OregonCore).
uint schoolOnWire(uint school) pure nothrow @nogc @safe
{
    return imported!"dmangos.clientversion".isTbc ? 1u << school : school;
}

/// `SMSG_ATTACKERSTATEUPDATE`: one damage line, no debug block.
Packet attackerStateUpdate(const ref MeleeDamage d)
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
Packet attackStopPacket(ulong attacker, ulong victim, bool dead)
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
    static if (imported!"dmangos.clientversion".isTbc)
        w.put(spell); // 2.4.3: the shield's spell (CMaNGOS-tbc and OregonCore)
    w.put(damage);
    w.put(schoolOnWire(school));
    return Packet(Opcode.SMSG_SPELLDAMAGESHIELD, w.data);
}

/// `SMSG_SPELLDISPELLOG`: `caster` dispelled `spells`' auras from `target` (2.4.3's names the dispelling spell, and
/// whether each was dispelled (0) or cleansed: CMaNGOS-tbc and OregonCore `EffectDispel`).
Packet dispelLog(ulong target, ulong caster, const(uint)[] spells, uint dispelling = 0)
{
    ByteWriter w;
    w.putPackedGuid(target);
    w.putPackedGuid(caster);
    static if (imported!"dmangos.clientversion".isTbc)
    {
        w.put(dispelling);
        w.put(ubyte(0));
    }
    w.put(cast(uint) spells.length);
    foreach (spell; spells)
    {
        w.put(spell);
        static if (imported!"dmangos.clientversion".isTbc)
            w.put(ubyte(0));
    }
    return Packet(Opcode.SMSG_SPELLDISPELLOG, w.data);
}

/**
 * `SMSG_PERIODICAURALOG` of `aura`'s effect `i` ticking on `target`: a damage tick's `amount`, school and
 * `absorbed`; a heal's `amount`; a mana leech's power, `amount` and `gainMultiplier`; else the power
 * (`powerOrSchool`) and the `amount` gained or taken.
 */
Packet periodicAuraLog(ulong target, const Aura aura, size_t i, uint amount, uint powerOrSchool, uint absorbed = 0,
    float gainMultiplier = 0)
{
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
        w.put(schoolOnWire(aura.spell.casting.school));
        w.put(absorbed);
        w.put(0);
        break;
    case AuraType.periodicHeal, AuraType.obsModHealth:
        w.put(amount);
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

unittest
{
    import dmangos.world.combat : HitInfo, VictimState;

    MeleeDamage d;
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
    assert(attackStopPacket(1, 0, true).body_[$ - 4 .. $] == [0, 0, 0, 0], "no victim: no death flag");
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
