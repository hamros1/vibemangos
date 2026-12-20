/// A live dungeon copy with in-memory characters for expansion encounter tests.
module dmangos.world.tests.encountertestparty;

import std.typecons : Flag, No, Yes;
import dmangos.clientversion : byVersion;

static if (byVersion!(0, 1, 1)):

import core.time : MonoTime, msecs;
import std.typecons : BlackHole;
import dmangos.bytes : ByteReader, ByteWriter;
import dmangos.world.character.player : CharacterData;
import dmangos.world.combat.unit : Blow, dealDamage;
import dmangos.world.core.config : WorldConfig;
import dmangos.world.core.context : PlayerRelay, WorldContext;
import dmangos.world.core.map : Map;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.database : MemoryWorldDatabase, WorldAccount;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.spells : SpellInfo;
import dmangos.scripting.api : EncounterState, EntityRef;
import dmangos.world.objects.gameobject : GameObject;
import dmangos.world.objects.movement : Position;
import std.conv : to;
import dmangos.protocol.updatefields;
import dmangos.world.session : WorldSession;
import dmangos.protocol.opcodes : Opcode;
import dmangos.protocol.spell : SpellMissInfo, TargetResult;

private class CombatLog : BlackHole!PlayerRelay
{
    struct SpellDamage
    {
        long beforeMitigation;
        bool critical;
    }

    struct WatchedCast
    {
        ulong caster;
        TargetResult[] targets;
    }

    ulong[2][][uint] damageTargets;
    SpellDamage[][uint] spellDamage;
    uint watchedSpell;
    WatchedCast[] watchedCasts;
    ulong[2][][uint] healTargets;
    uint[uint] damageEvents, casts;
    const(ubyte)[][] chat; /// the chat packets the first player received
    override void toHome(ushort home, uint account, ushort opcode, const(ubyte)[] bytes)
    {
        if (account != 1) return;
        if (opcode == Opcode.SMSG_MESSAGECHAT)
        {
            chat ~= bytes.idup;
            return;
        }
        auto r = ByteReader(bytes);
        if (opcode == Opcode.SMSG_SPELL_GO)
        {
            r.readPackedGuid();
            const caster = r.readPackedGuid();
            static if (byVersion!(0, 0, 1))
                r.read!ubyte(); // the cast's number precedes its spell ID on build 12340
            const spell = r.read!uint;
            ++casts[spell];
            if (spell == watchedSpell)
            {
                r.skip(byVersion!(2, 6, 8)); // cast flags and, since 2.4.3, the timestamp
                WatchedCast completed;
                completed.caster = caster;
                foreach (_; 0 .. r.read!ubyte())
                    completed.targets ~= TargetResult(r.read!ulong(), SpellMissInfo.none);
                foreach (_; 0 .. r.read!ubyte())
                {
                    const target = r.read!ulong();
                    const miss = cast(SpellMissInfo) r.read!ubyte();
                    completed.targets ~= TargetResult(target, miss);
                    if (miss == SpellMissInfo.reflect)
                        r.skip(1);
                }
                watchedCasts ~= completed;
            }
            return;
        }
        if (opcode == Opcode.SMSG_SPELLHEALLOG)
        {
            const target = r.readPackedGuid(), caster = r.readPackedGuid();
            healTargets[r.read!uint] ~= [caster, target];
            return;
        }
        if (opcode != Opcode.SMSG_SPELLNONMELEEDAMAGELOG) return;
        const victim = r.readPackedGuid(), caster = r.readPackedGuid();
        const spell = r.read!uint;
        const damage = r.read!uint;
        if (!damage) return;
        ++damageEvents[spell];
        damageTargets[spell] ~= [caster, victim];
        static if (byVersion!(0, 0, 1))
            r.read!uint(); // overkill
        r.read!ubyte(); // school
        const absorbed = r.read!uint();
        const resisted = r.read!int();
        r.skip(2); // periodic and reserved bytes
        const blocked = r.read!uint();
        enum uint criticalHit = 0x02;
        const critical = (r.read!uint() & criticalHit) != 0;
        spellDamage[spell] ~= SpellDamage(cast(long) damage + absorbed + resisted + blocked, critical);
    }
}

class Party
{
    WorldContext world;
    Map map;
    WorldSession[] players;
    MonoTime now;
    CombatLog log;
    bool keepAtFullHealth;
    /// With `keepAtFullHealth`, a lasting aura of a million more health on each player too (Fel Rage's, 40604, made
    /// larger): kept when the player's stats are worked out again (as any aura lands), so no blow in that update can
    /// kill. (Not by default: the checks before it hold on the random numbers drawn without it.)
    bool lastingHealth;
    private SpellInfo toughness;

    this(WorldData data, ClientData client, uint mapId, Position at, bool heroic = false, ubyte level = 70,
        ubyte thirdClass = 1,
        ubyte thirdRace = 1, ubyte thirdLevel = 0, uint memberCount = 3)
    {
        auto db = new MemoryWorldDatabase;
        if (const health = data.spells.spell(40604))
        {
            toughness = *health;
            toughness.basePoints = [1_000_000, 0, 0];
            toughness.baseDice = [0, 0, 0];
            toughness.casting.durationIndex = 21; // until cancelled (Fel Rage's 30 seconds out between two ticks)
        }
        world = new WorldContext(WorldConfig.init, db, data, client);
        log = new CombatLog;
        world.playerRelay = log;
        now = MonoTime.currTime;
        world.clock = () => now;
        static immutable names = ["First", "Second", "Third", "Fourth", "Fifth"];
        assert(memberCount <= names.length);
        foreach (i; 1u .. memberCount + 1)
        {
            WorldAccount account;
            account.id = i;
            CharacterData row;
            row.guid = row.account = i;
            row.name = names[i - 1];
            row.race = i == 3 ? thirdRace : 1;
            row.classId = i == 3 ? thirdClass : 1;
            row.level = i == 3 && thirdLevel ? thirdLevel : level;
            row.cinematic = 1;
            row.position = Position(-8835, 615, 93);
            db.loadable[i] = row;
            db.saveDungeonDifficulty(i, heroic ? 1 : 0);
            auto session = new WorldSession(world, account, 1);
            ByteWriter request;
            request.put(ulong(i));
            session.fromHome(Opcode.CMSG_PLAYER_LOGIN, request.data);
            auto me = session.character;
            assert(me !is null);
            auto pos = at;
            pos.y += i - 1;
            assert(me.travel.teleportTo(mapId, pos, null, map is null ? uint.max : map.instanceId, Yes.checked));
            session.fromHome(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
            map = me.map;
            assert(map.id == mapId);
            players ~= session;
            fillHealth(session);
        }
        assert(map.heroic == heroic);
        auto group = world.groups.newGroup();
        group.addLeaderInvite(1, "First");
        group.create();
        foreach (i; 2u .. memberCount + 1)
            group.addMember(i, names[i - 1]);
        map.random.seed(23819);
        world.spawnRandom.seed(23819);
    }

    Creature[] mobs(uint entry)
    {
        Creature[] result;
        foreach (c; map.creaturesNear(players[0].character.state.position, 800))
            if (c.alive && c.spawn.entry == entry)
                result ~= c;
        return result;
    }

    bool hasObject(uint entry)
    {
        foreach (object; map.objectsNear(players[0].character.state.position, 800))
            if (auto go = cast(GameObject) object)
                if (go.spawn.entry == entry) return true;
        return false;
    }

    void hit(Creature c, uint damage)
    {
        dealDamage(map.unit(players[0].character.state.guid), map.unitOf(c), damage, Blow.spell());
    }

    private void fillHealth(WorldSession session)
    {
        import dmangos.world.spells.auraapplication : applyAura;
        import dmangos.world.spells.caster : Caster;

        auto player = session.character.state;
        if (lastingHealth && toughness.id != 0 && player.auras.find(toughness.id) is null)
        {
            auto caster = Caster.of(session.character);
            applyAura(caster, &toughness, 0, map.unit(player.guid), 0);
        }
        if (!lastingHealth || player.values.maxHealth < 1_000_000u)
            player.values.setMaxHealth(1_000_000u);
        player.values.setHealth(player.values.maxHealth);
    }

    void move(size_t index, Position at)
    {
        import dmangos.serialization : serialize;
        import dmangos.world.session.packets : ClientTeleportAck;
        auto session = players[index];
        assert(session.character.travel.teleportTo(map.id, at, null, map.instanceId, Yes.checked));
        ByteWriter ack;
        serialize(ack, ClientTeleportAck(session.character.state.guid, 0, 0));
        session.fromHome(Opcode.MSG_MOVE_TELEPORT_ACK, ack.data);
    }

    void tick()
    {
        if (keepAtFullHealth)
            foreach (p; players)
                if (p.character.state.values.health) fillHealth(p);
        now += 100.msecs;
        world.update(now);
    }

    /// Whether the first player saw a cast of `spell` finish (`SMSG_SPELL_GO`) since the party came.
    bool sawCast(uint spell) const
    {
        return log.casts.get(spell, 0) > 0;
    }

    /// Whether the first player heard broadcast text `id` (either gender's words) said, yelled or emoted.
    bool heard(uint id)
    {
        const text = world.broadcastText(id);
        assert(text !is null, "no broadcast text " ~ id.to!string);
        return heardWords(text.maleText) || heardWords(text.femaleText);
    }

    /// Whether the first player heard `words` in a chat message (as the packet holds them: terminated).
    bool heardWords(string words)
    {
        import std.algorithm.searching : canFind;

        if (!words.length)
            return false;
        const wanted = cast(const(ubyte)[]) (words ~ "\0");
        foreach (bytes; log.chat)
            if (bytes.canFind(wanted))
                return true;
        return false;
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

/// Each boss and difficulty has an independent copy. Print all failing encounter checks in a run.
void checkBosses(WorldData data, ClientData client, void function(WorldData, ClientData, bool)[] bosses...)
{
    import core.exception : AssertError;
    import std.stdio : stderr;
    bool passed = true;
    foreach (boss; bosses)
        foreach (heroic; [false, true])
            try { boss(data, client, heroic); }
            catch (AssertError e)
            {
                stderr.writeln(heroic ? "Heroic " : "Normal ", e);
                passed = false;
            }
    assert(passed, "Encounter assertions failed");
}
