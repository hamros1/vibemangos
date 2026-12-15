/// The second wave of spell hooks on build 8606 and the imported world: a summon's (a land mine that stays, a reaper
/// of its maker's level, Force of Nature's treants come at once, a coaxed marmot possessed and let go), a destination's
/// (a flare gun's rider high above), a creature's finished
/// cast (Entangling Roots's cloud), an unseen creature's watch, an aura's kept place (the Exploding Heart), a peon
/// sent home after Death Coil, corpses raised once, Renataki's first Thousand Blades and not its copies, the charmed
/// ravager's dig, `UNIT_FIELD_FLAGS_2`, an aura state.
module dmangos.world.tests.realrules_hooksB;
version (ClientTbc):

import std.format : format;
import std.typecons : Yes;
import dmangos.world.creatures.creature : Creature, TempSpawnType;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.movement : Position;
import dmangos.world.tests.encountertestparty : Party;

private enum uint outland = 530;
private enum Position nagrand = Position(-735, 6944, 33); // by the Throne of the Elements

private Party party(WorldData d, ClientData c, Position at = nagrand)
{
    auto p = new Party(d, c, outland, at);
    p.keepAtFullHealth = p.lastingHealth = true;
    p.tick();
    return p;
}

private Creature summon(Party p, uint entry, Position at)
{
    auto one = p.world.summonCreature(p.map, entry, at, TempSpawnType.manual, 0, 0);
    assert(one !is null, format!"creature %s summoned"(entry));
    p.tick();
    return one;
}

/// `c` casts `spell` at `target` (`triggered`: as its own triggered spell, else as from its list).
private void creatureCasts(Party p, Creature c, uint spell, ulong target, bool triggered = true)
{
    import dmangos.world.creatures.eventai : castTriggered, castForceCast;

    const ok = c.ai.castSpell(p.world.worldData.spells.spell(spell), target, (triggered ? castTriggered : 0) | castForceCast);
    assert(ok, format!"%s cast %s: %s"(c.spawn.entry, spell, c.ai.castRefusal));
    p.tick();
}

private Position beside(Position at, float dx, float dy = 0) { return Position(at.x + dx, at.y + dy, at.z, 0); }

/// The summon hook: a Goblin Land Mine stays as its player walks off; a Compact Harvest Reaper at its maker's
/// level; Force of Nature's treants come at once (37846).
private void summons(WorldData d, ClientData c)
{
    auto p = party(d, c);
    auto me = p.players[0].character;
    me.spells.castTriggeredAt(4100, me.state.guid); // Goblin Land Mine
    p.tick();
    auto mines = p.mobs(7527);
    assert(mines.length == 1, "the land mine");
    const at = mines[0].position;
    p.move(0, beside(nagrand, 12));
    foreach (_; 0 .. 30)
        p.tick();
    assert(mines[0].position.distanceSq(at) < 1, "the mine stayed where it came");

    auto smith = summon(p, 3993, beside(nagrand, 6, 6)); // a Venture Co. Machine Smith
    smith.values.setLevel(44);
    creatureCasts(p, smith, 7979, smith.guid); // Compact Harvest Reaper
    auto reapers = p.mobs(2676);
    assert(reapers.length == 1 && reapers[0].values.level == 44, "the reaper at its maker's level");

    me.spells.castTriggeredAt(33_831, me.state.guid); // Force of Nature
    p.waitUntil(() => p.mobs(1964).length > 0, 2, "a treant");
    p.waitUntil(() => p.sawCast(37_846), 2, "the treant's own Force of Nature");
}

/// The Kodohide Drum's marmot: possessed as it comes, gone with the drum's aura.
private void coaxMarmot(WorldData d, ClientData c)
{
    auto p = party(d, c, Position(3346, 5781, -6.5)); // by a Marmot Den (185207), the drum's spell focus
    auto me = p.players[0].character;
    import dmangos.world.spells.casting : SpellCastResult, SpellTargets, TargetFlags;

    const result = me.spells.castSpell(p.world.worldData.spells.spell(38_544), SpellTargets(TargetFlags.self,
        me.state.guid), Yes.triggered, 0); // Coax Marmot
    assert(result == SpellCastResult.ok, format!"the drum beaten: %s"(result));
    Creature marmot;
    p.waitUntil(() {
        foreach (m; p.mobs(22_189))
            if (m.summon.summoner == me.state.guid)
                marmot = m;
        return marmot !is null;
    }, 5, "the marmot come"); // (the drum beaten three seconds)
    p.waitUntil(() => me.pets.charmed is marmot, 2, "the marmot possessed");
    auto drum = me.state.auras.find(38_544);
    assert(drum !is null, "the drum's aura");
    me.auras.removeAura(drum);
    p.waitUntil(() => p.map.creatureAt(marmot.guid) is null, 3, "the marmot gone with the aura");
    assert(me.pets.charmed is null, "the possession over");
}

/// The destination hook: the Kor'kron Flare Gun's rider 25 yards up.
private void destinations(WorldData d, ClientData c)
{
    auto p = party(d, c);
    auto me = p.players[0].character;
    me.spells.castTriggeredAt(38_119, me.state.guid); // Calling Kor'kron Wind Rider
    p.tick();
    auto riders = p.mobs(21_998);
    assert(riders.length == 1, "the wind rider");
    assert(riders[0].position.z > me.state.position.z + 20, format!"the rider above (%s)"(riders[0].position.z));

}

/// The cast-finished hook: the Coilfang Enchantress's Entangling Roots calls its Lightning Cloud.
private void entanglingRoots(WorldData d, ClientData c)
{
    auto p = party(d, c);
    auto me = p.players[0].character;
    auto enchantress = summon(p, 17_961, beside(me.state.position, 8));
    creatureCasts(p, enchantress, 32_173, me.state.guid);
    p.waitUntil(() => p.sawCast(32_193), 5, "the Lightning Cloud after the roots");
}

/// The sight hook: an unseen Raging Soul (Greater Invisibility) finds the players near it.
private void unseenWatch(WorldData d, ClientData c)
{
    auto p = party(d, c);
    auto soul = summon(p, 18_506, beside(nagrand, 15));
    p.waitUntil(() => soul.auras.find(32_811) !is null, 3, "the soul unseen");
    foreach (i; 0 .. 3)
        p.move(i, beside(soul.position, 2));
    p.waitUntil(() => soul.ai.inCombat, 5, "the soul upon the players");
}

/// The aura's kept place: five wounds, and five yards walked from the first, the heart explodes.
private void explodingHeart(WorldData d, ClientData c)
{
    auto p = party(d, c);
    auto me = p.players[0].character;
    auto smith = summon(p, 3993, beside(nagrand, 3, 3));
    foreach (_; 0 .. 30)
    {
        const aura = me.state.auras.find(27_673);
        if (aura !is null && aura.stacks >= 5)
            break;
        creatureCasts(p, smith, 27_673, me.state.guid); // Five Fat Finger Exploding Heart Technique
    }
    assert(me.state.auras.find(27_673) !is null && me.state.auras.find(27_673).stacks >= 5, "five wounds");
    foreach (_; 0 .. 15)
        p.tick();
    assert(me.state.auras.find(27_673) !is null, "standing still: no explosion");
    p.move(0, beside(nagrand, -7));
    p.waitUntil(() => me.state.auras.find(27_673) is null, 3, "the wounds gone, walked off");
    assert(p.sawCast(27_676), "the Exploding Heart");
}

/// Nethekurse's Death Coil on a Fel Orc Convert: its fear over, out of a fight, it walks back.
private void deathCoil(WorldData d, ClientData c)
{
    auto p = party(d, c);
    const home = beside(nagrand, 15, 10);
    auto convert = summon(p, 17_083, home);
    auto nethekurse = summon(p, 16_807, beside(nagrand, 18, 10));
    creatureCasts(p, nethekurse, 30_741, convert.guid);
    p.waitUntil(() => convert.auras.find(30_741) !is null, 2, "the convert in horror");
    p.waitUntil(() => convert.auras.find(30_741) is null, 15, "its horror over");
    p.waitUntil(() => convert.position.distanceSq(home) < 4, 15, "the convert back at its place");
}

/// Raise Dead: a corpse its spell names, dead (`spell_script_target` type 2), not the living necrolyte, which the
/// spell names too; a skeleton (19460) raised.
private void raiseDead(WorldData d, ClientData c)
{
    auto p = party(d, c);
    auto necrolyte = summon(p, 19_422, beside(nagrand, 20, 20));
    auto grunt = summon(p, 16_871, beside(nagrand, 22, 21));
    p.hit(grunt, grunt.values.health);
    p.tick();
    assert(!grunt.alive, "the grunt's corpse");
    creatureCasts(p, necrolyte, 34_019, p.players[0].character.state.guid); // (at its victim, as its EventAI)
    p.waitUntil(() => p.mobs(19_460).length == 1, 2, "a skeleton raised");
    assert(p.mobs(19_460)[0].position.distanceSq(grunt.position) < 25, "raised at the corpse");
}

/// Renataki's Thousand Blades: his own cast throws more blades at others he fights; a triggered copy none.
private void thousandBlades(WorldData d, ClientData c)
{
    import dmangos.world.creatures.eventai : castForceCast;

    auto p = party(d, c);
    auto renataki = summon(p, 15_084, beside(nagrand, 2));
    foreach (player; p.players)
        renataki.ai.addThreat(p.map.unit(player.character.state.guid), 10);
    p.tick();
    const victim = p.players[0].character.state.guid;
    const before = p.log.casts.get(24_649, 0);
    creatureCasts(p, renataki, 24_649, victim, triggered: true);
    const triggeredOnly = p.log.casts.get(24_649, 0) - before;
    assert(triggeredOnly == 1, format!"a triggered copy throws no more (%s)"(triggeredOnly));
    renataki.ai.castSpell(p.world.worldData.spells.spell(24_649), victim, castForceCast);
    p.waitUntil(() => p.log.casts.get(24_649, 0) >= before + 4, 5, "his own cast's blades at the other two");
}

/// The charmed ravager sent to dig: the mound gone, a root dug up, the ravager its master's again.
private void ravagerDig(WorldData d, ClientData c)
{
    auto p = party(d, c);
    auto me = p.players[0].character;
    auto ravager = summon(p, 24_922, beside(nagrand, 4));
    p.world.summonWildGameObject(p.map, 187_073, beside(nagrand, 10, 3), 300); // a Razorthorn Dirt Mound
    me.spells.castTriggeredAt(44_881, ravager.guid); // Charm Ravager
    p.waitUntil(() => ravager.petOwner == me.state.guid, 2, "the ravager charmed");
    creatureCasts(p, ravager, 44_935, ravager.guid); // Expose Razorthorn Root
    p.waitUntil(() => p.hasObject(187_072), 10, "a Razorthorn Root dug up");
    p.waitUntil(() => !p.hasObject(187_073), 2, "the mound gone");
    p.waitUntil(() => !ravager.ai.scriptedCharm, 4, "the ravager its master's again");
}

/// `UNIT_FIELD_FLAGS_2` (Birth - No Visual) and an aura state (Fel Rage 3's Hypothermia).
private void flagsAndStates(WorldData d, ClientData c)
{
    auto p = party(d, c);
    auto me = p.players[0].character;
    auto smith = summon(p, 3993, beside(nagrand, 5, 5));
    creatureCasts(p, smith, 40_031, smith.guid); // Birth - No Visual (Instant Spawn)
    assert(smith.values.unitFlags2 & 0x20, "shown without a fade-in");
    enum uint hypothermia = 1u << 18;
    creatureCasts(p, smith, 41_625, me.state.guid); // Fel Rage 3
    assert(me.state.auras.find(41_625) !is null, "Fel Rage 3 on the player");
    assert(me.state.values.auraStates & hypothermia, "Hypothermia's state with it");
    me.auras.removeAura(me.state.auras.find(41_625));
    p.tick();
    assert(!(me.state.values.auraStates & hypothermia), "the state gone with it");
}

void checkHooksB(WorldData d, ClientData c)
{
    import core.exception : AssertError;
    import std.stdio : stderr;

    bool passed = true;
    foreach (check; [&summons, &coaxMarmot, &destinations, &entanglingRoots, &unseenWatch, &explodingHeart,
        &deathCoil, &raiseDead, &thousandBlades, &ravagerDig, &flagsAndStates])
        try
            check(d, c);
        catch (AssertError e)
        {
            stderr.writeln(e);
            passed = false;
        }
    assert(passed, "2.4.3 spell hooks' assertions failed");
}
