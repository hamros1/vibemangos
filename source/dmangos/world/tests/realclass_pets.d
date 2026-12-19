/**
 * The warlock's and the hunter's pet talents, tested on the real data (`dmangos.world.tests.realspelltests`): each by what
 * its 1.12.1 tooltip claims, on a demon summoned or a beast tamed (`dmangos.world.creatures.petauras` gives a pet its passive
 * auras and its owner's talents' share; `dmangos.world.creatures.procs` its procs).
 */
module dmangos.world.tests.realclass_pets;

import std.typecons : Flag, No, Yes;
import dmangos.clientversion : isTbc;
import dmangos.world.creatures.ai : ReactState;
import dmangos.world.spells.casting : SpellCastResult;

version (unittest):

import core.time : Duration, msecs, seconds;
import std.algorithm.iteration : filter, map;
import std.algorithm.searching : canFind;
import std.array : array;
import std.format : format;
import std.math : isClose, round;
import dmangos.bytes : ByteReader;
import dmangos.world.spells.auras : Aura, AuraType, makeAura;
import dmangos.world.character : Character;
import dmangos.world.character.player : CharacterData;
import dmangos.world.creatures.creature : Creature, TempSpawnType;
import dmangos.world.objects.movement : MoveType;
import dmangos.protocol.opcodes : Opcode;
import dmangos.world.tests.realspelltests : haveRealData, RealWorld;
import dmangos.world.spells.casting : SpellTargets, TargetFlags;
import dmangos.world.spells : SpellInfo;
import dmangos.world.tests.testclient;
import dmangos.world.tests.testdata : raceOrc;
import dmangos.protocol.updatefields;

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

private enum ubyte classWarlock = 9, classHunter = 3;
private enum ubyte raceDwarf = 3;
private enum uint summonImp = 688, summonVoidwalker = 697, summonSuccubus = 712, summonFelhunter = 691;
private enum uint stonetuskBoar = 113;

private enum Position stormwindMaster = Position(-8835.76f, 490.08f, 109.70f);

private void flyFromStormwind(ref TestClient client, Character who)
{
    import dmangos.world.character.taxi : learnNode;
    import dmangos.world.objects : HighGuid, makeGuid;

    learnNode(who.state.data.taxiMask, 2);
    learnNode(who.state.data.taxiMask, 4);
    ByteWriter request;
    request.put(makeGuid(HighGuid.unit, 352, 79658)); // Dungar Longdrink, Stormwind
    request.put(2u);
    request.put(4u); // Sentinel Hill
    client.write(Opcode.CMSG_ACTIVATETAXI, request.data);
    assert(who.taxi.flying, "the native Stormwind taxi should depart");
}

private void leaveMap(ref TestClient client, Character who, uint map, Position at)
{
    assert(who.travel.teleportTo(map, at, null, 0, Yes.checked));
    client.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    client.read();
    assert(who.state.mapId == map);
}

private uint paidVoidwalker(ref RealWorld w, Character who)
{
    import dmangos.world.creatures.pethandlers : soulShard;

    who.gmSession.castTimeCheat = true;
    who.state.values.setPower(0, who.state.values.maxPower(0));
    if (!who.state.knowsSpell(summonVoidwalker))
        who.state.spells ~= summonVoidwalker;
    assert(who.gmActions.giveItem(soulShard, 1, Yes.received, No.created));
    const result = who.spells.castSpell(spellOf(w, summonVoidwalker), SpellTargets(TargetFlags.self, 0), No.triggered, 0);
    assert(result == SpellCastResult.ok, format!"Summon Voidwalker failed with %s"(result));
    assert(who.pets.ownPet !is null && who.inventory.count(soulShard) == 0);
    return who.pets.ownPet.petData.number;
}

/// A shard is refunded on a paid taxi once, even after ordinary transfers and a worker handoff.
unittest
{
    import dmangos.rules : rules;
    import dmangos.world.creatures.pet : PetSlot;
    import dmangos.world.creatures.pethandlers : soulShard;

    if (!rules.taxiDismissesPets || !haveRealData())
        return;
    auto w = RealWorld.make();
    auto clock = &w.now;
    w.context.clock = () => *clock;
    auto client = loggedIn(w.context, w.db, 23, "Taxisummoner", stormwindMaster,
        characterLevel: 60, setup: (ref row) { row.classId = classWarlock; row.money = 1000; });
    auto who = client.session.character;
    const petId = paidVoidwalker(w, who);

    leaveMap(client, who, 1, Position(1622, -4378, 31));
    leaveMap(client, who, 0, stormwindMaster);
    auto old = w.context;
    w.context = new WorldContext(old.config, w.db, old.worldData, old.editClientData, old.accounts);
    w.context.clock = () => *clock;
    w.context.next.item = 10_000; // the worker's own block
    auto relay = new TestPlayerRelay(old, w.context);
    assert(who.migrateTo(w.context.nodeId));
    who = relay.remote.character;
    assert(who.pets.ownPet !is null && who.pets.ownPet.petData.number == petId);
    client.read();

    const before = who.state.money;
    flyFromStormwind(client, who);
    assert(who.pets.ownPet is null && who.inventory.count(soulShard) == 1 && who.state.money < before);
    const balance = who.state.money.amount;
    assert(w.db.moneySaves[23][0] == balance);
    assert(w.db.loadPets(23)[0].slot == PetSlot.notInSlot);
    assert(opcodesOf(client.read()).canFind(Opcode.SMSG_ITEM_PUSH_RESULT));
    auto inventory = w.db.itemOwners.byKeyValue.filter!(row => row.value == 23)
        .map!(row => w.db.itemRows[row.key]).array;
    assert(inventory.length == 1 && inventory[0].entry == soulShard);
    who.taxi.update(5_000);
    client.write(Opcode.CMSG_LOGOUT_REQUEST, null);
    const saved = w.db.progressSaves[$ - 1];
    assert(saved.taxiPath.length);
    auto resumed = loggedIn(w.context, w.db, 23, "Taxisummoner", saved.position, map: saved.map,
        characterLevel: 60, setup: (ref row) {
            row.classId = classWarlock;
            row.money = balance;
            row.taxiPath = saved.taxiPath;
            row.items = inventory;
        });
    who = resumed.session.character;
    assert(who.taxi.flying && who.pets.ownPet is null && who.inventory.count(soulShard) == 1);
    who.taxi.update(120_000);
    assert(!who.taxi.flying && who.pets.ownPet is null && who.inventory.count(soulShard) == 1);
}

/// A login-restored demon, an Imp and a hunter's pet leave the flight master without a refund.
unittest
{
    import dmangos.rules : rules;
    import dmangos.world.creatures.pet : PetSlot;
    import dmangos.world.creatures.pethandlers : soulShard;

    if (!rules.taxiDismissesPets || !haveRealData())
        return;
    auto w = RealWorld.make();
    auto clock = &w.now;
    w.context.clock = () => *clock;
    auto warlock(ref CharacterData row) { row.classId = classWarlock; row.money = 500; }
    auto client = loggedIn(w.context, w.db, 24, "Flightlock", stormwindMaster, characterLevel: 60, setup: &warlock);
    auto who = client.session.character;
    const petId = paidVoidwalker(w, who);
    client.write(Opcode.CMSG_LOGOUT_REQUEST, null);
    client = loggedIn(w.context, w.db, 24, "Flightlock", stormwindMaster, characterLevel: 60, setup: &warlock);
    who = client.session.character;
    assert(who.pets.ownPet !is null && who.pets.ownPet.petData.number == petId);
    flyFromStormwind(client, who);
    who.taxi.update(120_000);
    assert(!who.taxi.flying && who.pets.ownPet is null && who.inventory.count(soulShard) == 0);
    assert(w.db.loadPets(24)[0].slot == PetSlot.notInSlot);

    auto freeDemon = loggedIn(w.context, w.db, 27, "Taxihelper", stormwindMaster, characterLevel: 60, setup: &warlock);
    who = freeDemon.session.character;
    warlockWith(w, freeDemon, summonVoidwalker);
    flyFromStormwind(freeDemon, who);
    who.taxi.update(120_000);
    assert(!who.taxi.flying && who.pets.ownPet is null && who.inventory.count(soulShard) == 0);

    auto imp = loggedIn(w.context, w.db, 25, "Flightimp", stormwindMaster, characterLevel: 60, setup: &warlock);
    who = imp.session.character;
    warlockWith(w, imp, summonImp);
    flyFromStormwind(imp, who);
    who.taxi.update(120_000);
    assert(!who.taxi.flying && who.pets.ownPet is null && who.inventory.count(soulShard) == 0);

    auto hunter = loggedIn(w.context, w.db, 26, "Flightbeast", stormwindMaster, race: raceDwarf,
        characterLevel: 60, setup: (ref row) { row.classId = classHunter; row.money = 500; });
    who = hunter.session.character;
    const beastId = tamed(w, hunter).petData.number;
    flyFromStormwind(hunter, who);
    who.taxi.update(120_000);
    assert(!who.taxi.flying && who.pets.ownPet is null && who.inventory.count(soulShard) == 0);
    who.spells.castTriggeredAt(883, who.state.guid); // Call Pet
    assert(who.pets.ownPet !is null && who.pets.ownPet.petData.number == beastId);
}

/// The real spell `id`.
private const(SpellInfo)* spellOf(ref RealWorld w, uint id)
{
    const s = w.context.worldData.spells.spell(id);
    assert(s !is null, format!"no spell %s"(id));
    return s;
}

/// Time passes: for the character and its map.
private void pass(ref RealWorld w, ref TestClient who, Duration elapsed)
{
    w.now += elapsed;
    who.session.character.update(elapsed);
    w.context.map(0).update(elapsed);
}

/// A level 60 warlock (`guid`), with the demon of `summon` out.
private Creature warlockWith(ref RealWorld w, ref TestClient who, uint summon)
{
    auto me = who.session.character;
    me.spells.castSpell(spellOf(w, summon), SpellTargets(TargetFlags.self, 0), Yes.triggered, 0);
    who.read();
    auto pet = me.pets.ownPet;
    assert(pet !is null && pet.alive, format!"no demon of %s"(summon));
    pass(w, who, 100.msecs);
    return pet;
}

/// A level 60 hunter's pet: a Stonetusk Boar tamed.
private Creature tamed(ref RealWorld w, ref TestClient who)
{
    auto me = who.session.character;
    auto at = me.state.position;
    at.y -= 3;
    auto beast = w.context.summonCreature(w.context.map(0), stonetuskBoar, at, TempSpawnType.manual, 0, 0);
    me.pets.tameBeastChannelDone(beast.guid);
    who.read();
    auto pet = me.pets.ownPet;
    assert(pet !is null && pet.alive, "no beast tamed");
    pass(w, who, 100.msecs);
    return pet;
}

/// The talent (a rank of one) learned: its passive aura on the owner; the pet's stats follow at its next tick.
private void talent(ref RealWorld w, ref TestClient who, uint id)
{
    auto me = who.session.character;
    me.talents.applyPassive(spellOf(w, id));
    assert(me.state.auras.find(id) !is null, format!"talent %s on"(id));
    pass(w, who, 100.msecs);
}

/// The aura of `id` off the character.
private void drop(ref RealWorld w, ref TestClient who, uint id)
{
    auto me = who.session.character;
    while (auto aura = me.state.auras.find(id))
        me.auras.removeAura(aura);
    pass(w, who, 100.msecs);
}

/// A kobold in front of `who` with health enough for a test's blows, its creature.
private Creature foe(ref RealWorld w, ref TestClient who)
{
    who.session.character.state.movement.position.orientation = 0;
    auto c = cast(Creature) w.context.map(0).findObject(w.enemy(who));
    c.values.setMaxHealth(1_000_000u);
    c.values.setHealth(1_000_000u);
    return c;
}

/// `pet` casts `spell` at `target` as its owner tells it to; whether it did.
private bool petCasts(ref RealWorld w, Creature pet, uint spell, ulong target)
{
    import dmangos.world.creatures.petai : PetSpellOrder;

    pet.ai.petCooldowns = null;
    pet.ai.petCategoryCooldowns = null;
    pet.values.setPower(0, pet.values.maxPower(0));
    return pet.ai.petCastByCommand(spellOf(w, spell), target) == PetSpellOrder.started;
}

/// An ordered Bite starts the approach, then spends focus when the pet reaches its target.
unittest
{
    if (isTbc || !haveRealData())
        return;
    import dmangos.protocol.pet : ClientPetAction;
    import dmangos.world.creatures.pet : ActiveState, CommandState, actionButton;

    enum bite = 17253u; // Bite rank 1, Spell.dbc
    auto w = RealWorld.make();
    auto hunter = w.character(17, "Brann", classHunter, 60, [], raceDwarf);
    auto pet = tamed(w, hunter);
    pet.petData.learn(bite, false, false);
    auto target = foe(w, hunter);
    target.movement.position = pet.position;
    target.movement.position.x += 18;
    const focus = pet.values.maxPower(2);
    pet.values.setPower(2, focus);
    hunter.write(Opcode.CMSG_PET_ACTION, ClientPetAction(pet.guid, actionButton(bite, ActiveState.disabled), target.guid));
    assert(pet.ai.currentVictim == target.guid, "an ordered Bite beyond melee range starts the attack");
    assert(bite !in pet.ai.petCooldowns && pet.values.power(2) == focus);
    auto map = w.context.map(0);
    pet.ai.petUpdate(1);
    assert(bite !in pet.ai.petCooldowns);
    target.movement.position.x = pet.position.x + 2;
    pet.ai.petUpdate(1);
    assert(bite in pet.ai.petCooldowns && pet.values.power(2) < focus);

    pet.ai.petCooldowns = null;
    pet.ai.petCategoryCooldowns = null;
    target.movement.position.x = pet.position.x + 18;
    hunter.write(Opcode.CMSG_PET_ACTION, ClientPetAction(pet.guid, actionButton(bite, ActiveState.disabled), target.guid));
    hunter.write(Opcode.CMSG_PET_ACTION, ClientPetAction(pet.guid, actionButton(CommandState.follow, ActiveState.command), 0));
    target.movement.position.x = pet.position.x + 2;
    pet.ai.petUpdate(1);
    assert(!pet.ai.currentVictim && bite !in pet.ai.petCooldowns, "Follow cancels the queued opener");
}

/// Dash and Dive are self-buffs used on the approach when enabled, and Charge keeps its own path.
unittest
{
    if (isTbc || !haveRealData())
        return;
    enum dash = 23099u, dive = 23145u, charge = 7371u; // rank 1 casts in Spell.dbc
    foreach (id; [dash, dive, charge])
    {
        auto w = RealWorld.make();
        auto hunter = w.character(17, "Brann", classHunter, 60, [], raceDwarf);
        auto pet = tamed(w, hunter);
        auto map = w.context.map(0);
        auto target = foe(w, hunter);
        target.movement.position = pet.position;
        target.movement.position.x += 18;
        pet.petData.learn(id, false, true);
        pet.values.setPower(2, pet.values.maxPower(2));
        pet.ai.petAttack(map.unitOf(target));
        pet.ai.petUpdate(1);
        assert(id in pet.ai.petCooldowns, format!"pet used opener %s while approaching"(id));
        if (id == charge)
        {
            const chargePath = pet.spline.id;
            assert(pet.spline.showable && pet.spline.duration < 1000, "Charge launches its rush");
            pet.ai.petUpdate(1);
            assert(pet.spline.id == chargePath, "chase does not replace the Charge path");
        }
        else
            assert(pet.auras.find(id) !is null, "the speed boost targets the pet");
    }
}

/// The spell damage logs of `spell` since the last read: the damage of each.
private uint[] damageLogs(ref TestClient who, uint spell)
{
    uint[] logs;
    foreach (p; who.read())
        if (p.opcode == Opcode.SMSG_SPELLNONMELEEDAMAGELOG)
        {
            auto r = ByteReader(p.body_);
            r.readPackedGuid();
            r.readPackedGuid();
            if (r.read!uint == spell)
                logs ~= r.read!uint;
        }
    return logs;
}

/// The periodic aura logs of `spell` about `target` since the last read: the amount of each.
private uint[] periodicLogs(ref TestClient who, ulong target, uint spell)
{
    uint[] logs;
    foreach (p; who.read())
        if (p.opcode == Opcode.SMSG_PERIODICAURALOG)
        {
            auto r = ByteReader(p.body_);
            if (r.readPackedGuid() != target)
                continue;
            r.readPackedGuid();
            if (r.read!uint != spell)
                continue;
            r.read!uint;
            r.read!uint;
            logs ~= r.read!uint;
        }
    return logs;
}

/// `who` takes the item `entry` and puts it on.
private void equip(ref TestClient who, uint entry)
{
    import dmangos.world.core.defines : inventorySlotBag0;
    import dmangos.world.session.packets : ClientItemPos;

    auto me = who.session.character;
    foreach (skill; [45u, 46, 226]) // bows, guns, crossbows
        me.state.setSkill(skill, 300, 300);
    me.state.refreshChances(me.env.worldData);
    me.storeLoot(entry, 1, 0, No.sendError);
    foreach (ubyte s; 23 .. 39)
        if (const item = me.state.inventory[inventorySlotBag0, s])
            if (item.entry == entry)
            {
                who.write(Opcode.CMSG_AUTOEQUIP_ITEM, ClientItemPos(inventorySlotBag0, s));
                break;
            }
    who.read();
}

/// What a pet's stat field reads, rounded as the pet's stats are.
private uint scaled(uint value, double factor)
{
    return cast(uint) round(value * factor);
}

// ---------------------------------------------------------------------------
// The groundwork
// ---------------------------------------------------------------------------

/**
 * A pet's passive auras are its family's (`CreatureFamily.dbc`, `SkillLineAbility.dbc`): a tamed beast's "Tamed Pet
 * Passive" 8875, 19580 .. 19591, 20784, and its family's own (a boar's 7000); an imp's 18728, 18737, 18740. Without
 * talents, the first change nothing; an orc's Command (20576, 20575: "Damage dealt by Hunter and Warlock pets
 * increased by 5%") adds to 8875 and 18727.
 */
unittest
{
    if (!haveRealData())
        return;
    auto w = RealWorld.make();
    auto hunter = w.character(1, "Rexxar", classHunter, 60, [], raceOrc);
    auto beast = tamed(w, hunter);
    foreach (id; [8875, 19580, 19581, 19582, 19589, 19591, 20784])
        assert(beast.auras.find(id) !is null, format!"the beast's passive %s"(id));
    foreach (id; [19580, 19581, 19582, 19589, 19591, 20784])
        assert(beast.auras.find(id).amount[0] == 0, "nothing without the hunter's talents");
    // The boar's own (7000: 10% less physical damage, 9% more armor, 4% more health), in its stats.
    const base = beast.petData.base;
    assert(beast.values.maxHealth == scaled(base.health, 1.04)
        && beast.values.get!UNIT_FIELD_RESISTANCES(0) == scaled(base.armor, 1.09), "a boar's tougher");
    assert(isClose(beast.fighter.damageDone[0], 0.9f * 1.05f), "and weaker, but for its orc hunter's Command (5% more)");
    auto warlock = w.character(2, "Gul'dan", classWarlock, 60, []);
    auto imp = warlockWith(w, warlock, summonImp);
    foreach (id; [18728, 18737, 18740])
        assert(imp.auras.find(id) !is null, format!"the imp's passive %s"(id));
    // An orc warlock's Command (20575) on its voidwalker's melee (18727's "Damage increased by 0%").
    auto orc = w.character(3, "Ner'zhul", classWarlock, 60, [], raceOrc);
    auto voidwalker = warlockWith(w, orc, summonVoidwalker);
    assert(orc.session.character.state.auras.find(20575) !is null, "Command, the orc's");
    assert(isClose(voidwalker.fighter.damageDone[0], 1.05f), format!"5%% more: %s"(voidwalker.fighter.damageDone[0]));
}

/**
 * A hunter's pet's focus (the owner's choice of CMaNGOS-classic's rate: no 1.12 source): 100 at most, 24 back every
 * 4 s (in combat too), a focus spell paying its cost (Claw: 25).
 */
unittest
{
    if (!haveRealData())
        return;
    auto w = RealWorld.make();
    auto hunter = w.character(4, "Hemet", classHunter, 60, [], raceOrc);
    auto beast = tamed(w, hunter);
    assert(beast.values.maxPower(2) == 100);
    beast.values.setPower(2, 50u);
    auto map = w.context.map(0);
    beast.ai.regenerateFocus(3999);
    assert(beast.values.power(2) == 50, "not before 4 s");
    beast.ai.regenerateFocus(1);
    assert(beast.values.power(2) == 74, "24 at 4 s");
    foreach (_; 0 .. 3)
        beast.ai.regenerateFocus(4000);
    assert(beast.values.power(2) == 100, "no more than 100");
    const claw = w.context.worldData.spells.spell(16827);
    assert(claw !is null && claw.casting.powerType == 2 && claw.casting.manaCost == 25, "Claw costs 25 focus");
}

// ---------------------------------------------------------------------------
// Warlock
// ---------------------------------------------------------------------------

/// Fel Stamina (18748 .. 18752): "Increases the maximum Health of your Imp, Voidwalker, Succubus, and Felhunter by 15%";
/// Fel Intellect (18731, 18743 .. 18746): "... maximum Mana ... by 15%". 3% a rank.
unittest
{
    if (!haveRealData())
        return;
    foreach (summon; [summonImp, summonVoidwalker, summonSuccubus, summonFelhunter])
    {
        auto w = RealWorld.make();
        auto warlock = w.character(1, "Gul'dan", classWarlock, 60, []);
        auto demon = warlockWith(w, warlock, summon);
        const health = demon.values.maxHealth, mana = demon.values.maxPower(0);
        foreach (rank, ids; [[18748u, 18731], [18749u, 18743], [18750u, 18744], [18751u, 18745], [18752u, 18746]])
        {
            talent(w, warlock, ids[0]);
            talent(w, warlock, ids[1]);
            const factor = 1 + 0.03 * (rank + 1);
            assert(demon.values.maxHealth == scaled(health, factor), format!"Fel Stamina %s on %s: %s of %s"(
                rank + 1, summon, demon.values.maxHealth, health));
            assert(demon.values.maxPower(0) == scaled(mana, factor), format!"Fel Intellect %s on %s"(
                rank + 1, summon));
            assert(demon.values.health == demon.values.maxHealth, "a full demon stays full");
            drop(w, warlock, ids[0]);
            drop(w, warlock, ids[1]);
        }
        assert(demon.values.maxHealth == health, "and back without them");
    }
}

/// Unholy Power (18769 .. 18773): "Increases the damage done by your Voidwalker, Succubus, and Felhunter's melee
/// attacks by 20%", 4% a rank.
unittest
{
    if (!haveRealData())
        return;
    foreach (summon; [summonVoidwalker, summonSuccubus, summonFelhunter])
    {
        auto w = RealWorld.make();
        auto warlock = w.character(1, "Gul'dan", classWarlock, 60, []);
        auto demon = warlockWith(w, warlock, summon);
        assert(isClose(demon.fighter.damageDone[0], 1.0f));
        foreach (rank, id; [18769u, 18770, 18771, 18772, 18773])
        {
            talent(w, warlock, id);
            assert(isClose(demon.fighter.damageDone[0], 1 + 0.04f * (rank + 1)), format!"Unholy Power %s: %s"(rank + 1,
                demon.fighter.damageDone[0]));
            drop(w, warlock, id);
        }
    }
}

/**
 * Improved Imp (18694 .. 18696): "Increases the effect of your Imp's Firebolt, Fire Shield, and Blood Pact spells by
 * 30%". The Imp casts Fire Shield on its warlock and Blood Pact (given to the warlock as its party): their amounts;
 * Firebolt's damage at a kobold, within its range made 30% more.
 */
unittest
{
    if (!haveRealData())
        return;
    enum uint fireShield = 2947, bloodPact = 6307, firebolt = 3110;
    int[2] shield, pact;
    uint[][2] bolts;
    foreach (with_; 0 .. 2)
    {
        auto w = RealWorld.make();
        auto warlock = w.character(1, "Gul'dan", classWarlock, 60, []);
        auto me = warlock.session.character;
        if (with_)
            talent(w, warlock, 18696);
        auto imp = warlockWith(w, warlock, summonImp);
        assert(petCasts(w, imp, fireShield, me.state.guid), "Fire Shield");
        assert(petCasts(w, imp, bloodPact, imp.guid), "Blood Pact");
        pass(w, warlock, 1100.msecs); // its party gets Blood Pact at the next second
        const s = me.state.auras.find(fireShield), p = me.state.auras.find(bloodPact);
        assert(s !is null && p !is null, "Fire Shield and Blood Pact on the warlock");
        shield[with_] = s.amount[0];
        pact[with_] = p.amount[0];
        assert(imp.auras.find(bloodPact).amount[0] == pact[with_], "the imp's own the same");
        auto kobold = foe(w, warlock);
        warlock.read();
        foreach (_; 0 .. 600)
        {
            if (!imp.ai.castingNow)
                petCasts(w, imp, firebolt, kobold.guid);
            pass(w, warlock, 100.msecs);
            bolts[with_] ~= damageLogs(warlock, firebolt);
            if (bolts[with_].length >= 8)
                break;
        }
        assert(bolts[with_].length >= 8, format!"Firebolts landed: %s %s %s"(bolts[with_], imp.ai.castRefusal, imp.alive));
    }
    assert(shield[1] == cast(int)(shield[0] * 1.3) && pact[1] == cast(int)(pact[0] * 1.3), format!"30%%: %s %s"(shield, pact));
    // Firebolt's damage: a roll within its range (7 to 9 at the imp's level), a crit half again; with the talent, the
    // range is 30% higher (9 to 11; a kobold resists no fire). Eight of each: their means, apart by about 2.4.
    import std.algorithm.iteration : sum;

    assert(bolts[1].sum * bolts[0].length > bolts[0].sum * bolts[1].length, format!"Firebolt %s, %s"(bolts[0], bolts[1]));
}

/// Improved Firebolt (18126, 18127): "Reduces the casting time of your Imp's Firebolt spell by 1 sec" (0.5 a rank).
unittest
{
    if (!haveRealData())
        return;
    enum uint firebolt = 3110;
    uint castMs(uint rank)
    {
        auto w = RealWorld.make();
        auto warlock = w.character(1, "Gul'dan", classWarlock, 60, []);
        if (rank)
            talent(w, warlock, rank);
        auto imp = warlockWith(w, warlock, summonImp);
        auto kobold = foe(w, warlock);
        warlock.read();
        assert(petCasts(w, imp, firebolt, kobold.guid), "Firebolt cast");
        foreach (p; warlock.read())
            if (p.opcode == Opcode.SMSG_SPELL_START)
            {
                auto r = ByteReader(p.body_);
                r.readPackedGuid();
                r.readPackedGuid();
                if (r.read!uint != firebolt)
                    continue;
                r.read!ushort;
                return r.read!uint;
            }
        assert(false, "no Firebolt started");
    }
    const plain = castMs(0);
    assert(castMs(18126) == plain - 500 && castMs(18127) == plain - 1000, format!"Firebolt's %s ms"(plain));
}

/// Improved Lash of Pain (18128, 18129): "Reduces the cooldown of your Succubus' Lash of Pain spell by 6 sec" (3 a rank).
unittest
{
    if (!haveRealData())
        return;
    enum uint lashOfPain = 7814;
    int cooldown(uint rank)
    {
        auto w = RealWorld.make();
        auto warlock = w.character(1, "Gul'dan", classWarlock, 60, []);
        if (rank)
            talent(w, warlock, rank);
        auto succubus = warlockWith(w, warlock, summonSuccubus);
        auto kobold = foe(w, warlock);
        assert(petCasts(w, succubus, lashOfPain, kobold.guid), "Lash of Pain");
        return succubus.ai.petCategoryCooldowns.get(spellOf(w, lashOfPain).category, 0);
    }
    const plain = cooldown(0);
    assert(plain == 12_000 && cooldown(18128) == 9_000 && cooldown(18129) == 6_000);
}

/**
 * Improved Succubus (18754 .. 18756): "Increases the effect of your Succubus' Lash of Pain and Soothing Kiss spells by
 * 30%, and increases the duration of your Succubus' Seduction and Lesser Invisibility spells by 30%": the durations
 * of the auras, and the values of Lash of Pain and Soothing Kiss as the succubus casts them.
 */
unittest
{
    if (!haveRealData())
        return;
    enum uint seduction = 6358, lesserInvisibility = 7870, lashOfPain = 7814, soothingKiss = 6360;
    int[2] seduced, invisible, lash, kiss;
    foreach (with_; 0 .. 2)
    {
        auto w = RealWorld.make();
        auto warlock = w.character(1, "Gul'dan", classWarlock, 60, []);
        auto me = warlock.session.character;
        if (with_)
            talent(w, warlock, 18756);
        auto succubus = warlockWith(w, warlock, summonSuccubus);
        assert(petCasts(w, succubus, lesserInvisibility, succubus.guid));
        invisible[with_] = succubus.auras.find(lesserInvisibility).maxDuration;
        succubus.loseAura(succubus.auras.find(lesserInvisibility));
        auto kobold = foe(w, warlock);
        succubus.ai.react = ReactState.passive; // (her blows would wake it)
        foreach (_; 0 .. 400)
        {
            if (!succubus.ai.castingNow)
                petCasts(w, succubus, seduction, kobold.guid);
            pass(w, warlock, 100.msecs);
            if (auto aura = kobold.auras.find(seduction))
            {
                seduced[with_] = aura.maxDuration;
                break;
            }
        }
        assert(seduced[with_] > 0, "Seduction landed");
        lash[with_] = me.petAuras.effectMod(spellOf(w, lashOfPain), 0, 1000, succubus);
        kiss[with_] = me.petAuras.effectMod(spellOf(w, soothingKiss), 0, -1000, succubus);
    }
    assert(invisible[1] == cast(int)(invisible[0] * 1.3) && seduced[1] == cast(int)(seduced[0] * 1.3),
        format!"durations %s %s"(invisible, seduced));
    assert(lash == [1000, 1300] && kiss == [-1000, -1300], format!"%s %s"(lash, kiss));
}

/**
 * Improved Voidwalker (18705 .. 18707): "Increases the effectiveness of your Voidwalker's Torment, Consume Shadows,
 * Sacrifice and Suffering spells by 30%": Torment's threat on a kobold, Consume Shadows' heal, Sacrifice's shield on the
 * warlock (the voidwalker dies of it).
 */
unittest
{
    if (!haveRealData())
        return;
    enum uint torment = 7809, consumeShadows = 17767, sacrifice = 7812;
    float[2] threat;
    int[2] heal, shield;
    foreach (with_; 0 .. 2)
    {
        auto w = RealWorld.make();
        auto warlock = w.character(1, "Gul'dan", classWarlock, 60, []);
        auto me = warlock.session.character;
        if (with_)
            talent(w, warlock, 18707);
        auto voidwalker = warlockWith(w, warlock, summonVoidwalker);
        auto kobold = foe(w, warlock);
        assert(petCasts(w, voidwalker, torment, kobold.guid), "Torment");
        threat[with_] = kobold.ai.threatOf(voidwalker.guid);
        assert(petCasts(w, voidwalker, consumeShadows, voidwalker.guid), "Consume Shadows");
        heal[with_] = voidwalker.auras.find(consumeShadows).amount[0];
        assert(petCasts(w, voidwalker, sacrifice, voidwalker.guid), "Sacrifice");
        auto aura = me.state.auras.find(sacrifice);
        assert(aura !is null && !voidwalker.alive, "the warlock shielded, the voidwalker gone");
        shield[with_] = aura.amount[0];
    }
    assert(threat[0] > 0 && isClose(threat[1], cast(int)(threat[0] * 1.3)), format!"Torment %s"(threat));
    assert(heal[1] == cast(int)(heal[0] * 1.3) && shield[1] == cast(int)(shield[0] * 1.3), format!"%s %s"(heal, shield));
}

/**
 * Master Demonologist (23785, 23822 .. 23825): "Grants both the Warlock and the summoned demon an effect as long as
 * that demon is active. Imp - Reduces threat caused by 20%. Voidwalker - Reduces physical damage taken by 10%.
 * Succubus - Increases all damage caused by 10%. Felhunter - Increases all resistances by 1 per level." Rank 5's: the
 * demon's aura (`spell_pet_auras`) and its copy on the warlock (`SPELL_EFFECT_APPLY_AREA_AURA_PET`), gone with it.
 */
unittest
{
    if (!haveRealData())
        return;
    foreach (summon; [summonImp, summonVoidwalker, summonSuccubus, summonFelhunter])
    {
        auto w = RealWorld.make();
        auto warlock = w.character(1, "Gul'dan", classWarlock, 60, []);
        auto me = warlock.session.character;
        talent(w, warlock, 23825);
        const shadowBefore = me.state.values.get!UNIT_FIELD_RESISTANCES(5);
        auto demon = warlockWith(w, warlock, summon);
        pass(w, warlock, 1.seconds); // the warlock's copy at the next second
        const f = me.state.fighter, d = demon.fighter;
        switch (summon)
        {
        case summonImp:
            assert(isClose(me.state.damageMods.threat[0], 0.8f) && isClose(me.state.damageMods.threat[4], 0.8f),
                "Imp: 20% less threat");
            assert(demon.auras.find(23829) !is null);
            break;
        case summonVoidwalker:
            assert(isClose(f.damageTaken[0], 0.9f) && isClose(d.damageTaken[0], 0.9f) && isClose(f.damageTaken[5], 1),
                "Voidwalker: 10% less physical damage taken, both");
            break;
        case summonSuccubus:
            assert(isClose(f.damageDone[0], 1.1f) && isClose(d.damageDone[0], 1.1f)
                && isClose(me.state.damageMods.school[5], 1.1f), "Succubus: 10% more damage, both");
            break;
        default:
            assert(me.state.values.get!UNIT_FIELD_RESISTANCES(5) == shadowBefore + 60
                && demon.values.get!UNIT_FIELD_RESISTANCES(5) >= 60, "Felhunter: 60 more at level 60, both");
            break;
        }
        me.pets.unsummon(0);
        pass(w, warlock, 1.seconds);
        foreach (id; [23829u, 23840, 23844, 23836])
            assert(me.state.auras.find(id) is null, "gone with its demon");
    }
}

/**
 * Soul Link (19028): "When active, 30% of all damage taken by the caster is taken by your Imp, Voidwalker, Succubus,
 * or Felhunter demon instead. In addition, both the demon and master will inflict 3% more damage. Lasts as long as the
 * demon is active."
 */
unittest
{
    if (!haveRealData())
        return;
    enum uint soulLink = 19028, linked = 25228;
    auto w = RealWorld.make();
    auto warlock = w.character(1, "Gul'dan", classWarlock, 60, [soulLink]);
    auto me = warlock.session.character;
    auto voidwalker = warlockWith(w, warlock, summonVoidwalker);
    w.now += 2.seconds;
    assert(w.castAt(warlock, soulLink, voidwalker.guid) == SpellCastResult.ok);
    assert(voidwalker.auras.find(linked) !is null && me.state.auras.find(linked) !is null, "both linked");
    assert(isClose(me.state.damageMods.school[5], 1.03f) && isClose(voidwalker.fighter.damageDone[0], 1.03f), "3% more");
    const petHealth = voidwalker.values.health;
    uint damage = 1000;
    me.auras.absorbIncoming(0, damage);
    assert(damage == 700 && voidwalker.values.health == petHealth - 300, "30% to the demon");
    // The demon's own link splits nothing: what hits it, it takes.
    voidwalker.values.setHealth(petHealth);
    imported!"dmangos.world.combat.unit".dealDamage(imported!"dmangos.world.combat.unit".UnitRef.init,
        w.context.map(0).unitOf(voidwalker), 100, imported!"dmangos.world.combat.unit".Blow.spell());
    assert(voidwalker.values.health == petHealth - 100);
    me.pets.unsummon(0);
    pass(w, warlock, 1.seconds);
    assert(me.state.auras.find(linked) is null, "as long as the demon is active");
}

/**
 * Demonic Sacrifice (18788): "sacrifices your summoned demon to grant you an effect that lasts 30 min. The effect is
 * canceled if any Demon is summoned. Imp: Increases your Fire damage by 15%. Voidwalker: Restores 3% of total Health
 * every 4 sec. Succubus: Increases your Shadow damage by 15%. Felhunter: Restores 2% of total Mana every 4 sec."
 */
unittest
{
    if (!haveRealData())
        return;
    enum uint demonicSacrifice = 18788;
    foreach (row; [[summonImp, 18789u], [summonVoidwalker, 18790u], [summonSuccubus, 18791u], [summonFelhunter, 18792u]])
    {
        auto w = RealWorld.make();
        auto warlock = w.character(1, "Gul'dan", classWarlock, 60, [demonicSacrifice]);
        auto me = warlock.session.character;
        auto demon = warlockWith(w, warlock, row[0]);
        w.now += 2.seconds;
        assert(w.castAt(warlock, demonicSacrifice, demon.guid) == SpellCastResult.ok);
        assert(!demon.alive, "the demon sacrificed");
        auto aura = me.state.auras.find(row[1]);
        assert(aura !is null && aura.maxDuration == 30 * 60 * 1000, format!"its effect %s, 30 minutes"(row[1]));
        if (row[0] == summonImp)
            assert(isClose(me.state.damageMods.school[2], 1.15f), "15% more fire damage");
        else if (row[0] == summonSuccubus)
            assert(isClose(me.state.damageMods.school[5], 1.15f), "15% more shadow damage");
        else if (row[0] == summonVoidwalker)
        {
            const most = me.state.values.maxHealth;
            me.state.values.setHealth(most / 2);
            warlock.read();
            pass(w, warlock, 4.seconds);
            assert(periodicLogs(warlock, me.state.guid, row[1]) == [most * 3 / 100], "3% of its health in 4 seconds");
        }
        warlockWith(w, warlock, summonImp);
        assert(me.state.auras.find(row[1]) is null, "canceled as a demon is summoned");
    }
}

// ---------------------------------------------------------------------------
// Hunter
// ---------------------------------------------------------------------------

/**
 * The hunter's talents on its pet's stats: Endurance Training (19583 .. 19587: "Increases the Health of your pets by
 * 15%", 3% a rank), Thick Hide (19609, 19610, 19612: "Increases the Armor rating of your pets by 30%", 10% a rank),
 * Unleashed Fury (19616 .. 19620: "Increases the damage done by your pets by 20%", 4% a rank), Ferocity (19598 ..
 * 19602: "Increases the critical strike chance of your pets by 15%", 3% a rank), Bestial Swiftness (19596: "Increases
 * the outdoor movement speed of your pets by 30%").
 */
unittest
{
    if (!haveRealData())
        return;
    auto w = RealWorld.make();
    auto hunter = w.character(1, "Rexxar", classHunter, 60, [], raceDwarf);
    auto beast = tamed(w, hunter);
    // (a boar's own: 4% more health, 9% more armor, 10% less damage)
    const health = beast.petData.base.health, armor = beast.petData.base.armor;
    const crit = beast.fighter.crit, run = beast.speeds[MoveType.run];
    foreach (rank, id; [19583u, 19584, 19585, 19586, 19587])
    {
        talent(w, hunter, id);
        assert(beast.values.maxHealth == scaled(health, 1.04 * (1 + 0.03 * (rank + 1))),
            format!"Endurance Training %s"(rank + 1));
        drop(w, hunter, id);
    }
    foreach (rank, id; [19609u, 19610, 19612])
    {
        talent(w, hunter, id);
        assert(beast.values.get!UNIT_FIELD_RESISTANCES(0) == scaled(armor, 1.09 * (1 + 0.1 * (rank + 1))),
            format!"Thick Hide %s: %s of %s"(rank + 1, beast.values.get!UNIT_FIELD_RESISTANCES(0), armor));
        drop(w, hunter, id);
    }
    foreach (rank, id; [19616u, 19617, 19618, 19619, 19620])
    {
        talent(w, hunter, id);
        assert(isClose(beast.fighter.damageDone[0], 0.9f * (1 + 0.04f * (rank + 1))),
            format!"Unleashed Fury %s: %s"(rank + 1, beast.fighter.damageDone[0]));
        drop(w, hunter, id);
    }
    foreach (rank, id; [19598u, 19599, 19600, 19601, 19602])
    {
        talent(w, hunter, id);
        assert(isClose(beast.fighter.crit, crit + 3 * (rank + 1)), format!"Ferocity %s"(rank + 1));
        drop(w, hunter, id);
    }
    talent(w, hunter, 19596);
    assert(isClose(beast.speeds[MoveType.run], run * 1.3f), format!"Bestial Swiftness: %s of %s"(
        beast.speeds[MoveType.run], run));
    drop(w, hunter, 19596);
    assert(isClose(beast.speeds[MoveType.run], run));
}

/// Frenzy (19621 .. 19625): "Gives your pet a 100% chance to gain a 30% attack speed increase for 8 sec after dealing
/// a critical strike" (20% a rank): Frenzy Effect (19615) after the pet's crits, never without the talent.
unittest
{
    if (!haveRealData())
        return;
    enum uint frenzyEffect = 19615;
    foreach (with_; 0 .. 2)
    {
        auto w = RealWorld.make();
        auto hunter = w.character(1, "Rexxar", classHunter, 60, [], raceDwarf);
        if (with_)
            talent(w, hunter, 19625);
        auto beast = tamed(w, hunter);
        auto kobold = foe(w, hunter);
        beast.ai.petAttack(w.context.map(0).unitOf(kobold));
        uint crits, swings;
        bool frenzied;
        foreach (_; 0 .. 1200) // two minutes
        {
            pass(w, hunter, 100.msecs);
            foreach (p; hunter.read())
                if (p.opcode == Opcode.SMSG_ATTACKERSTATEUPDATE)
                {
                    auto r = ByteReader(p.body_);
                    const hitInfo = r.read!uint;
                    if (r.readPackedGuid() != beast.guid)
                        continue;
                    ++swings;
                    if (hitInfo & 0x80) // HITINFO_CRITICALHIT
                        ++crits;
                }
            if (auto aura = beast.auras.find(frenzyEffect))
            {
                frenzied = true;
                assert(with_ && crits > 0, "after a crit, with the talent only");
                assert(aura.maxDuration == 8000 && aura.amount[0] == 30);
                break;
            }
        }
        assert(crits > 0, format!"the pet crit: %s of %s"(crits, swings));
        assert(frenzied == (with_ == 1), with_ ? "Frenzy after its crit" : "no Frenzy without the talent");
    }
}

/**
 * Intimidation (19577): "Command your pet to intimidate the target on the next successful melee attack, causing a
 * high amount of threat and stunning the target for 3 sec." The pet's next hit stuns its target (24394) and angers it;
 * its aura is spent.
 */
unittest
{
    if (!haveRealData())
        return;
    enum uint intimidation = 19577, intimidated = 24394;
    auto w = RealWorld.make();
    auto hunter = w.character(1, "Rexxar", classHunter, 60, [intimidation], raceDwarf);
    auto beast = tamed(w, hunter);
    auto kobold = foe(w, hunter);
    w.now += 2.seconds;
    assert(w.castAt(hunter, intimidation, beast.guid) == SpellCastResult.ok);
    assert(beast.auras.find(intimidation) !is null, "on the pet");
    beast.ai.petAttack(w.context.map(0).unitOf(kobold));
    foreach (_; 0 .. 100)
    {
        pass(w, hunter, 100.msecs);
        if (kobold.auras.find(intimidated) !is null)
            break;
    }
    auto stun = kobold.auras.find(intimidated);
    assert(stun !is null && stun.maxDuration == 3000, "stunned for 3 seconds");
    assert(beast.auras.find(intimidation) is null, "spent");
    assert(kobold.ai.threatOf(beast.guid) >= 580, "a high amount of threat");
}

/// Spirit Bond (19578, 20895): "While your pet is active, you and your pet will regenerate 2% of total health every
/// 10 sec" (1% at rank 1): its aura (24529, `spell_pet_auras`) on the pet and on the hunter, a tick every 10 seconds.
unittest
{
    if (!haveRealData())
        return;
    enum uint spiritBond = 24529;
    auto w = RealWorld.make();
    auto hunter = w.character(1, "Rexxar", classHunter, 60, [], raceDwarf);
    auto me = hunter.session.character;
    talent(w, hunter, 20895);
    auto beast = tamed(w, hunter);
    pass(w, hunter, 1.seconds);
    assert(beast.auras.find(spiritBond) !is null && me.state.auras.find(spiritBond) !is null, "on both");
    const most = me.state.values.maxHealth, petMost = beast.values.maxHealth;
    me.state.values.setHealth(most / 2);
    beast.values.setHealth(petMost / 2);
    hunter.read();
    foreach (_; 0 .. 10)
        pass(w, hunter, 1.seconds);
    const packets = hunter.read();
    uint[] mine, pets;
    foreach (p; packets)
        if (p.opcode == Opcode.SMSG_PERIODICAURALOG)
        {
            auto r = ByteReader(p.body_);
            const target = r.readPackedGuid();
            r.readPackedGuid();
            if (r.read!uint != spiritBond)
                continue;
            r.read!uint;
            r.read!uint;
            (target == me.state.guid ? mine : pets) ~= r.read!uint;
        }
    assert(mine == [most * 2 / 100] && pets == [petMost * 2 / 100], format!"2%% each: %s %s"(mine, pets));
}

/**
 * Improved Mend Pet (19572, 19573): "Gives the Mend Pet spell a 50% chance of cleansing 1 Curse, Disease, Magic or
 * Poison effect from the pet each tick" (15% at rank 1): a poison on the pet is cleansed (24406) within Mend Pet's
 * five ticks, and Mend Pet heals the pet.
 */
unittest
{
    if (!haveRealData())
        return;
    enum uint mendPet = 136, poison = 744; // 744: Poison, of a poison's dispel type (4)
    foreach (with_; 0 .. 2)
    {
        auto w = RealWorld.make();
        auto hunter = w.character(1, "Rexxar", classHunter, 60, [mendPet], raceDwarf);
        if (with_)
            talent(w, hunter, 19573);
        auto beast = tamed(w, hunter);
        bool isNew;
        beast.auras.apply(makeAura(spellOf(w, poison), 0x1234, 60, 60_000, No.positive, [1, 0, 0]), beast.values, isNew);
        const most = beast.values.maxHealth;
        beast.values.setHealth(most / 2);
        w.now += 2.seconds;
        assert(w.castAt(hunter, mendPet, beast.guid) == SpellCastResult.ok);
        foreach (_; 0 .. 60)
            pass(w, hunter, 100.msecs);
        assert(beast.values.health > most / 2, "Mend Pet heals");
        assert((beast.auras.find(poison) is null) == (with_ == 1), with_ ? "cleansed" : "not without the talent");
    }
}

/// Improved Scorpid Sting (19491, 19493, 19494): "Reduces the Stamina of targets affected by your Scorpid Sting by 30%
/// of the amount of Strength reduced" (10% a rank): 19486 on the target, by that share.
unittest
{
    if (!haveRealData())
        return;
    enum uint scorpidSting = 3043, staminaReduced = 19486;
    foreach (rank, id; [0u, 19491, 19493, 19494])
    {
        auto w = RealWorld.make();
        auto hunter = w.character(1, "Rexxar", classHunter, 60, [scorpidSting], raceDwarf);
        if (id)
            talent(w, hunter, id);
        equip(hunter, 2504); // a Worn Shortbow, and Rough Arrows: a sting is shot
        {
            import dmangos.world.session.packets : ClientSetAmmo;

            enum uint roughArrow = 2512;
            hunter.session.character.storeLoot(roughArrow, 200, 0, No.sendError);
            hunter.write(Opcode.CMSG_SET_AMMO, ClientSetAmmo(roughArrow));
            hunter.read();
        }
        auto kobold = foe(w, hunter);
        kobold.movement.position.x += 12; // beyond the bow's least range
        SpellCastResult[] results;
        foreach (_; 0 .. 20)
        {
            w.now += 2.seconds;
            results ~= w.castAt(hunter, scorpidSting, kobold.guid);
            pass(w, hunter, 1.seconds); // (its flight)
            if (kobold.auras.find(scorpidSting) !is null)
                break;
        }
        auto sting = kobold.auras.find(scorpidSting);
        assert(sting !is null, format!"Scorpid Sting landed: %s"(results));
        auto stamina = kobold.auras.find(staminaReduced);
        if (!id)
        {
            assert(stamina is null);
            continue;
        }
        assert(stamina !is null && stamina.amount[0] == sting.amount[0] * cast(int)(10 * rank) / 100,
            format!"rank %s: %s of %s"(rank, stamina is null ? 0 : stamina.amount[0], sting.amount[0]));
        kobold.loseAura(sting);
        assert(kobold.auras.find(staminaReduced) is null, "gone with the sting");
    }
}

/// Two flagged enemies of `a`'s and `b`'s, as two players fighting are.
private void flagBoth(ref TestClient a, ref TestClient b)
{
    import dmangos.world.core.defines : UnitFlags;

    foreach (who; [a.session.character.state, b.session.character.state])
        who.values.addFlags!UNIT_FIELD_FLAGS(UnitFlags.pvp);
}

/// Seduction (6358, "humanoids only": its `TargetCreatureType` 64) is refused at a beast, as a player's cast would be
/// (audit 2026-12-01, R14).
unittest
{
    if (!haveRealData())
        return;
    enum uint seduction = 6358;
    auto w = RealWorld.make();
    auto warlock = w.character(11, "Gul'dan", classWarlock, 60, []);
    auto succubus = warlockWith(w, warlock, summonSuccubus);
    auto at = warlock.session.character.state.position;
    at.x += 3;
    auto boar = w.context.summonCreature(w.context.map(0), stonetuskBoar, at, TempSpawnType.manual, 0, 0);
    assert(boar !is null && boar.template_.creatureType == 1, "a beast");
    assert(!petCasts(w, succubus, seduction, boar.guid), "not at a beast");
    assert(boar.auras.find(seduction) is null);
}

/// A defensive pet joins in when a player (an enemy's) strikes its owner, as when a creature does (audit 2026-12-01,
/// R07).
unittest
{
    if (!haveRealData())
        return;
    import dmangos.world.combat.unit : Blow, dealDamage, UnitRef;

    auto w = RealWorld.make();
    auto hunter = w.character(12, "Brann", classHunter, 60, [], raceDwarf);
    auto pet = tamed(w, hunter);
    pet.ai.react = ReactState.defensive;
    auto orc = w.character(13, "Grunt", classWarlock, 60, [], raceOrc);
    flagBoth(hunter, orc);
    assert(pet.ai.currentVictim == 0);
    dealDamage(UnitRef.of(orc.session.character), UnitRef.of(hunter.session.character), 50, Blow.spell(0));
    assert(pet.ai.currentVictim == orc.session.character.state.guid, "the pet attacks who struck its owner");
}

/// A duelist's pet striking the last blow ends the duel as its owner's would: the loser lives (audit 2026-12-01, R11).
unittest
{
    if (!haveRealData())
        return;
    import dmangos.world.combat.duelhandlers : DuelState;
    import dmangos.world.combat.unit : Blow, dealDamage, UnitRef;

    auto w = RealWorld.make();
    auto warlock = w.character(14, "Gul'dan", classWarlock, 60, []);
    auto imp = warlockWith(w, warlock, summonImp);
    auto rival = w.character(15, "Medivh", classWarlock, 60, []);
    auto me = warlock.session.character, them = rival.session.character;
    foreach (pair; [[me, them], [them, me]]) // a duel under way, each the other's opponent
    {
        auto d = new DuelState;
        d.initiator = me.state.guid;
        d.opponent = pair[1].state.guid;
        d.startTime = 1;
        pair[0].dueling.duel = d;
    }
    them.state.values.setHealth(1u);
    dealDamage(w.context.map(0).unitOf(imp), UnitRef.of(them), 50, Blow.spell(0));
    assert(them.state.alive && them.state.values.health > 0, "lost the duel, and lives");
}

/// A hunter pet's area ability (Thunderstomp, 26090: "all enemies within 8 yards") strikes the creatures it may fight,
/// not only what players control (audit 2026-12-01, R06).
unittest
{
    if (!haveRealData())
        return;
    enum uint thunderstomp = 26090;
    auto w = RealWorld.make();
    auto hunter = w.character(16, "Brann", classHunter, 60, [], raceDwarf);
    auto pet = tamed(w, hunter);
    pet.ai.react = ReactState.passive; // (no melee of its own: the stomp alone)
    auto kobold = w.context.summonCreature(w.context.map(0), 6, pet.position, TempSpawnType.manual, 0, 0); // a kobold
    kobold.values.setMaxHealth(1_000_000u);
    kobold.values.setHealth(1_000_000u);
    const before = kobold.values.health;
    bool struck;
    foreach (_; 0 .. 20) // a miss, again
    {
        petCasts(w, pet, thunderstomp, kobold.guid);
        pass(w, hunter, 500.msecs);
        if (kobold.values.health < before)
        {
            struck = true;
            break;
        }
    }
    assert(struck, "the kobold took Thunderstomp's damage");
}

/// A pet's relations are its owner's: a flagged ally may not attack it nor it the ally; an enemy faction's flagged
/// player may; in a duel, its owner's opponent is its enemy (audit 2026-12-01, R12).
unittest
{
    if (!haveRealData())
        return;
    import dmangos.world.combat.duelhandlers : Dueling;
    import dmangos.world.combat.relations : canAttack;

    auto w = RealWorld.make();
    auto owner = w.character(21, "Gul'dan", classWarlock, 60, []);
    auto imp = warlockWith(w, owner, summonImp);
    auto ally = w.character(22, "Medivh", classWarlock, 60, []);
    auto orc = w.character(23, "Ner'zhul", classWarlock, 60, [], raceOrc);
    flagBoth(owner, ally);
    flagBoth(owner, orc);
    imp.values.addFlags!UNIT_FIELD_FLAGS(imported!"dmangos.world.core.defines".UnitFlags.pvp);
    const client = w.context.clientData;
    auto a = ally.session.character, o = orc.session.character, me = owner.session.character;
    assert(!canAttack(a.melee.relatingNow(), imp.ai.relatingOf(), client), "an ally may not attack the pet");
    assert(!canAttack(imp.ai.relatingOf(), a.melee.relatingNow(), client), "nor the pet the ally");
    assert(canAttack(o.melee.relatingNow(), imp.ai.relatingOf(), client), "an enemy may");
    // A duel between the two allies: the pet fights its owner's opponent.
    me.state.values.set!PLAYER_DUEL_ARBITER(77UL);
    a.state.values.set!PLAYER_DUEL_ARBITER(77UL);
    me.state.values.set!PLAYER_DUEL_TEAM(1u);
    a.state.values.set!PLAYER_DUEL_TEAM(2u);
    Dueling.duelToCreatures(me);
    assert(canAttack(imp.ai.relatingOf(), a.melee.relatingNow(), client), "in the duel, the opponent");
}

/// Chain Heal (1064) jumps to an injured pet beside its first target, as to a player (audit 2026-12-01, R08).
unittest
{
    if (!haveRealData())
        return;
    enum uint chainHeal = 1064;
    enum ubyte classShaman = 7;
    auto w = RealWorld.make();
    auto warlock = w.character(24, "Gul'dan", classWarlock, 60, [], raceOrc);
    auto imp = warlockWith(w, warlock, summonImp);
    auto shaman = w.character(25, "Thrall", classShaman, 60, [chainHeal], raceOrc);
    auto me = warlock.session.character;
    imp.values.setHealth(1u);
    me.state.values.setHealth(me.state.values.maxHealth - 100);
    shaman.session.character.state.values.setPower(0, 10_000u);
    w.now += 2.seconds;
    assert(w.castAt(shaman, chainHeal, me.state.guid) == SpellCastResult.ok);
    pass(w, shaman, 3.seconds);
    assert(imp.values.health > 1, "the imp healed by the jump");
}
