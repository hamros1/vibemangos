/// The build 8606 caster receives initial, refreshed, re-entering and cleared debuff durations.
module dmangos.world.tests.realscripts_tbcauraview;

version (unittest):
version (ClientTbc):

unittest
{
    import core.time : seconds;
    import std.algorithm.searching : canFind;
    import std.typecons : Yes;
    import dmangos.bytes : ByteReader;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.scripting.api : Reaction;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.spells.casting : SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classWarrior, realData;
    import dmangos.world.tests.testclient : ServerPacketRead;

    if (!haveRealData())
        return;

    enum uint curse = 702;
    const at = Position(-8835, 615, 93);
    auto s = new Scene(0, at, [classWarrior, classWarrior], 70);
    const here = Position(at.x + 5, at.y, at.z);
    auto target = s.summon(299, here); // young wolf
    target.ai.hostReactState(Reaction.passive);
    const info = realData().spells.spell(curse);
    assert(info !is null);
    auto caster = s.heroes[0].session.character;
    void castCurse()
    {
        const result = caster.spells.castSpell(info, SpellTargets(TargetFlags.unit, target.guid), Yes.triggered, 0);
        assert(result == SpellCastResult.ok);
    }
    void timer(const(ServerPacketRead)[] packets, Opcode opcode, int remaining, int full, ubyte slot)
    {
        foreach (p; packets)
            if (p.opcode == opcode)
            {
                auto r = ByteReader(p.body_);
                assert(r.readPackedGuid() == target.guid);
                assert(r.read!ubyte == slot && r.read!uint == curse);
                assert(r.read!int == full && r.read!int == remaining && r.remaining == 0);
                return;
            }
        assert(0, "the caster did not receive the expected duration packet");
    }

    castCurse();
    auto effect = target.auras.find(curse, caster.state.guid);
    assert(effect !is null && effect.duration > 0);
    timer(s.heroes[0].read(), Opcode.SMSG_SET_EXTRA_AURA_INFO, effect.duration, effect.maxDuration, effect.slot);
    assert(!s.heroes[1].read().canFind!(p => p.opcode == Opcode.SMSG_SET_EXTRA_AURA_INFO));
    const full = effect.maxDuration;
    s.run(3.seconds);
    assert(effect.duration < full);
    castCurse();
    effect = target.auras.find(curse, caster.state.guid);
    assert(effect.duration == full);
    timer(s.heroes[0].read(), Opcode.SMSG_SET_EXTRA_AURA_INFO_NEED_UPDATE, full, full, effect.slot);

    target.movement.position.x += 250;
    s.map.objectRelocated(target);
    s.run(3.seconds);
    assert((target.guid in s.heroes[0].view.fields) is null && effect.duration < full);
    target.movement.position = here;
    s.map.objectRelocated(target);
    const reentry = s.heroes[0].read();
    bool created;
    foreach (p; reentry)
    {
        if (p.opcode == Opcode.SMSG_INIT_EXTRA_AURA_INFO)
        {
            assert(created, "the aura list arrived before the target's create block");
            break;
        }
        created |= p.opcode == Opcode.SMSG_UPDATE_OBJECT || p.opcode == Opcode.SMSG_COMPRESSED_UPDATE_OBJECT;
    }
    assert((target.guid in s.heroes[0].view.fields) !is null, "the target did not re-enter the caster's view");
    timer(reentry, Opcode.SMSG_INIT_EXTRA_AURA_INFO, effect.duration, full, effect.slot);
    assert(!s.heroes[1].read().canFind!(p => p.opcode == Opcode.SMSG_INIT_EXTRA_AURA_INFO));

    target.loseAura(effect);
    foreach (p; s.heroes[0].read())
        if (p.opcode == Opcode.SMSG_CLEAR_EXTRA_AURA_INFO)
        {
            auto r = ByteReader(p.body_);
            assert(r.readPackedGuid() == target.guid && r.read!uint == curse && r.remaining == 0);
            return;
        }
    assert(0, "the caster's aura duration was not cleared");
}
