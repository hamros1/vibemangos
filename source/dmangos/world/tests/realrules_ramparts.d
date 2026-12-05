/// Hellfire Ramparts encounters on the 2.4.3 Spell.dbc and imported world, with in-memory characters.
module dmangos.world.tests.realrules_ramparts;

version (ClientTbc):

import core.time : MonoTime, msecs;
import std.typecons : BlackHole;
import dmangos.bytes : ByteReader, ByteWriter;
import dmangos.mysql : ConnectionInfo, MySqlConnection;
import dmangos.world.character.player : CharacterData;
import dmangos.world.combat.unit : Blow, dealDamage;
import dmangos.world.core.config : WorldConfig;
import dmangos.world.core.context : PlayerRelay, WorldContext;
import dmangos.world.core.map : Map;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.database : MemoryWorldDatabase, WorldAccount;
import dmangos.world.data.worlddata : WorldData;
import dmangos.scripting.api : EncounterState, EntityRef;
import dmangos.world.objects.gameobject : GameObject;
import dmangos.world.objects.movement : Position;
import dmangos.world.objects.updatefields;
import dmangos.world.session : WorldSession;
import dmangos.world.session.opcodes : Opcode;

private class CombatLog : BlackHole!PlayerRelay
{
    ulong[2][] treacheryHits;
    uint[uint] damageEvents;
    override void toHome(ushort home, uint account, ushort opcode, const(ubyte)[] bytes)
    {
        if (account != 1 || opcode != Opcode.SMSG_SPELLNONMELEEDAMAGELOG) return;
        auto r = ByteReader(bytes);
        const victim = r.readPackedGuid(), caster = r.readPackedGuid();
        const spell = r.read!uint;
        if (!r.read!uint) return;
        ++damageEvents[spell];
        if (spell == 30697 || spell == 39298) treacheryHits ~= [caster, victim];
    }
}

private class Party
{
    WorldContext world;
    Map map;
    WorldSession[] players;
    MonoTime now;
    CombatLog log;

    this(WorldData data, ClientData client, Position at, bool heroic = false)
    {
        auto db = new MemoryWorldDatabase;
        world = new WorldContext(WorldConfig.init, db, data, client);
        log = new CombatLog;
        world.playerRelay = log;
        now = MonoTime.currTime;
        world.clock = () => now;
        foreach (i; 1u .. 4u)
        {
            WorldAccount account;
            account.id = i;
            CharacterData row;
            row.guid = row.account = i;
            row.name = ["First", "Second", "Third"][i-1];
            row.race = row.classId = 1;
            row.level = 70;
            row.cinematic = 1;
            row.position = Position(-8835, 615, 93);
            db.loadable[i] = row;
            db.saveDungeonDifficulty(i, heroic ? 1 : 0);
            auto session = new WorldSession(world, account, 1);
            ByteWriter request;
            request.put(ulong(i));
            session.fromHome(Opcode.CMSG_PLAYER_LOGIN, request.data);
            auto me = session.inWorld;
            assert(me !is null);
            auto pos = at;
            pos.y += i - 1;
            assert(me.travel.teleportTo(543, pos, null, map is null ? uint.max : map.instanceId, true));
            session.fromHome(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
            map = me.map;
            assert(map.id == 543);
            players ~= session;
            me.player.values.set!UNIT_FIELD_MAXHEALTH(1_000_000u);
            me.player.values.set!UNIT_FIELD_HEALTH(1_000_000u);
        }
        assert(map.heroic == heroic);
        auto group = world.groups.newGroup();
        group.addLeaderInvite(1, "First");
        group.create();
        group.addMember(2, "Second");
        group.addMember(3, "Third");
        map.random.seed(23819);
        world.spawnRandom.seed(23819);
    }

    Creature[] mobs(uint entry)
    {
        Creature[] result;
        foreach (c; map.creaturesNear(players[0].inWorld.player.position, 800))
            if (c.alive && c.spawn.entry == entry)
                result ~= c;
        return result;
    }

    bool hasObject(uint entry)
    {
        foreach (object; map.objectsNear(players[0].inWorld.player.position, 800))
            if (auto go = cast(GameObject) object)
                if (go.spawn.entry == entry) return true;
        return false;
    }

    void hit(Creature c, uint damage)
    {
        dealDamage(map.unit(players[0].inWorld.player.guid), map.unitOf(c), damage, Blow.spell());
    }

    void tick()
    {
        now += 100.msecs;
        world.update(now);
    }

    void waitUntil(bool delegate() ready, int seconds, string reason)
    {
        foreach (_; 0 .. seconds * 10)
        {
            if (ready()) return;
            tick();
        }
        if (!ready())
        {
            import std.format : format;
            assert(false, format("%s. Damage events by spell: %s", reason, log.damageEvents));
        }
    }
}

private void gargolmar(WorldData data, ClientData client, bool heroic)
{
    auto party = new Party(data, client, Position(-1181, 1453, 68), heroic);
    auto boss = party.mobs(17306)[0];
    assert(boss.ai.behaviourName == "boss_watchkeeper_gargolmar", "Gargolmar has his database script");
    party.hit(boss, 1);
    party.waitUntil(() => party.players[0].inWorld.player.auras.find(heroic ? 36814 : 30641) !is null, 20, "Mortal Wound");
    party.hit(boss, boss.values.get!UNIT_FIELD_HEALTH * 85 / 100);
    party.waitUntil(() => boss.auras.find(22857) !is null, 10, "Retaliation below 20%");
}

private void omor(WorldData data, ClientData client, bool heroic)
{
    auto party = new Party(data, client, Position(-1122, 1717, 89), heroic);
    auto boss = party.mobs(17308)[0];
    assert(boss.ai.behaviourName == "boss_omor_the_unscarred");
    party.hit(boss, 1);
    party.waitUntil(() => party.log.treacheryHits.length != 0, 45, "the aura damages another party member");
    assert(party.log.damageEvents.get(heroic ? 39298 : 30697, 0) > 0);
    foreach (hit; party.log.treacheryHits) assert(hit[0] != hit[1]);
    party.waitUntil(() => party.mobs(17540).length != 0, 40, "Fiendish Hound");
    const hound = EntityRef(party.mobs(17540)[0].guid);
    auto copy = party.world.instanceScript(party.map.instanceId);
    assert(copy.keepsCheckpoint(hound));
    boss.ai.evadeWithLinked(party.map);
    assert(!copy.keepsCheckpoint(hound) && copy.ask(EntityRef.init, 17308) == EncounterState.failed);
}

private void riderAndDragon(WorldData data, ClientData client, bool heroic)
{
    auto party = new Party(data, client, Position(-1381, 1718, 83), heroic);
    auto sentries = party.mobs(17517);
    assert(sentries.length == 2 && party.mobs(17537).length == 0);
    party.hit(sentries[0], sentries[0].values.get!UNIT_FIELD_HEALTH);
    party.tick();
    assert(party.mobs(17537).length == 0);
    party.hit(sentries[1], sentries[1].values.get!UNIT_FIELD_HEALTH);
    party.waitUntil(() => party.mobs(17537).length == 1, 40, "the Herald delivers Vazruden after both sentries die");
    auto rider = party.mobs(17537)[0], dragon = party.mobs(17307)[0];
    assert(rider.ai.behaviourName == "boss_vazruden" && dragon.template_.entry == (heroic ? 18432 : 17536));
    const airFire = heroic ? 32492 : 23972;
    party.waitUntil(() => party.log.damageEvents.get(airFire, 0) != 0, 55, "airborne Liquid Fire burns the group");
    if (heroic) party.hit(dragon, dragon.values.get!UNIT_FIELD_HEALTH * 81 / 100);
    else party.hit(rider, rider.values.get!UNIT_FIELD_HEALTH * 65 / 100);
    party.waitUntil(() => !dragon.scriptFlying, 15,
        heroic ? "Nazan lands at 20% while Vazruden is healthy" : "Vazruden calls Nazan down at 40%");
    party.waitUntil(() => party.log.damageEvents.get(heroic ? 36920 : 34653, 0) != 0, 40, "ground fireball");
    party.waitUntil(() => party.hasObject(heroic ? 182533 : 181890), 4, "ground fireball leaves Liquid Fire");
    const chest = heroic ? 185169 : 185168;
    auto first = heroic ? dragon : rider, last = heroic ? rider : dragon;
    party.hit(first, first.values.get!UNIT_FIELD_HEALTH);
    party.tick();
    assert(!party.hasObject(chest));
    party.hit(last, last.values.get!UNIT_FIELD_HEALTH);
    party.waitUntil(() => party.hasObject(chest), 5, "both deaths unlock the difficulty's chest");
    assert(party.world.askDungeon(party.map.instanceId, EntityRef.init, 17307) == EncounterState.done);
}

void checkRamparts(ClientData client, string library, string connection)
{
    auto sql = new MySqlConnection(ConnectionInfo.parse(connection), library);
    scope (exit) sql.close();
    auto data = WorldData.load(sql, client, 23819);
    gargolmar(data, client, false);
    gargolmar(data, client, true);
    omor(data, client, false);
    omor(data, client, true);
    riderAndDragon(data, client, false);
    riderAndDragon(data, client, true);
}
