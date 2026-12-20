/**
 * What the raids' and the world's script tests on the real data share (`dmangos.world.tests.realscripts_raids`,
 * `dmangos.world.tests.realscripts_world`): a copy of a raid (or a place on a continent) with characters of the right
 * level in it, its creatures as the world database spawns them, a clock the test turns, and what the first
 * character's client was told: the spells creatures began and cast (`SMSG_SPELL_START`, `SMSG_SPELL_GO`), what they
 * said, yelled and emoted (`SMSG_MESSAGECHAT`), so a test asserts what a player would have seen.
 *
 * The characters may be made god-like (`godlike`): their health is filled at every tick, so a fight runs as long as
 * the test needs. Runs only with the real data (`DMANGOS_REAL_DATA`).
 *
 * A scene made with `cluster: true` runs its world as a cluster member: native fights and the encounters'
 * checkpoints are written as on a worker, and `restartAfterCrash` brings the copy back from them.
 */
module dmangos.world.tests.realscriptkit_raids;

import std.typecons : Flag, No, Yes;

version (unittest):

import core.time : Duration, msecs, seconds;
import std.algorithm.searching : canFind, count;
import std.format : format;
import std.typecons : Rebindable;
import dmangos.clientversion : byVersion, isTbc, isWotlk;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects : HighGuid, isPlayerGuid;
import dmangos.bytes : ByteReader;
import dmangos.world.creatures.creature : Creature, TempSpawnType;
import dmangos.world.objects.gameobject : GameObject;
import dmangos.world.core.map : Map;
import dmangos.world.objects.movement : Position;
import dmangos.protocol.opcodes : ChatType, Opcode;
import dmangos.world.character.player : PlayerState;
import dmangos.world.tests.realspelltests : RealWorld;
import dmangos.world.tests.testclient : TestClient;
import dmangos.world.tests.testdata : raceHuman;
import dmangos.world.combat.unit : Blow, dealDamage, UnitRef;
import dmangos.protocol.updatefields;

enum ubyte classWarrior = 1, classPaladin = 2, classPriest = 5, classMage = 8;

/// A spell a creature (or a player) began or cast, as the client saw it.
struct SeenCast
{
    ulong caster;
    uint spell;
    bool started; /// `SMSG_SPELL_START` (a cast time), else `SMSG_SPELL_GO`
    long atMs;    /// the test's time
    const(ubyte)[] goBody; /// the spell-go bytes after the spell ID

    /// The targets selected for this cast, including those it missed.
    ulong[] selectedTargets() const
    {
        import dmangos.protocol.spell : SpellMissInfo;

        assert(!started);
        auto r = ByteReader(goBody);
        r.skip(byVersion!(2, 6, 8)); // cast flags and, since 2.4.3, the timestamp
        ulong[] targets;
        foreach (i; 0 .. r.read!ubyte)
            targets ~= r.read!ulong;
        foreach (i; 0 .. r.read!ubyte)
        {
            targets ~= r.read!ulong;
            if (r.read!ubyte == SpellMissInfo.reflect)
                r.skip(1);
        }
        return targets;
    }
}

/// Direct damage a spell dealt, as the client saw it.
struct SpellHit
{
    ulong victim;
    uint spell;
}

/// A line a creature said, yelled, emoted or whispered.
struct SeenText
{
    ChatType type;
    string speaker;
    string text;
    long atMs;
}

/// A copy of a raid (or a place on a continent), its characters and what they saw.
final class Scene
{
    RealWorld w;
    uint mapId, instance;
    TestClient[] heroes;
    SeenCast[] casts;
    SpellHit[] spellHits;
    SeenText[] texts;
    uint[] emotes; /// `SMSG_EMOTE`s of creatures
    long elapsedMs;
    size_t[ushort] opcodes; /// how many of each the first character was sent
    long[2][] deaths; /// the characters who died (a god-like one should not): its guid, when
    private bool godlike_ = true;

    /// Whether no blow hurts the characters; from where it is taken from them, at once.
    @property bool godlike() const
    {
        return godlike_;
    }

    /// ditto
    @property void godlike(bool on)
    {
        godlike_ = on;
        foreach (ref h; heroes)
            h.session.character.gmSession.godModeCheat = on;
    }

    uint seed;

    /// The copy's 3.3.5a DungeonEncounter.dbc completion mask.
    uint completedEncounters() { return w.context.dungeons.encountersDone(instance); }

    /**
     * `count` characters of `classId` and `level` at `at` on `mapId`: in a new copy of it if it is a dungeon (all in
     * the same one), on the continent if not. Its creatures load as the characters' sight reaches them.
     */
    this(uint mapId, Position at, size_t count = 1, ubyte classId = classWarrior, uint level = 60, uint seed = 20_261_120,
        bool cluster = false)
    {
        ubyte[] classes;
        foreach (k; 0 .. count)
            classes ~= classId;
        this(mapId, at, classes, level, seed, cluster: cluster);
    }

    /// ditto, a character of each of `classes` (the first a warrior, say, the second a mage: one with mana).
    this(uint mapId, Position at, const(ubyte)[] classes, uint level = 60, uint seed = 20_261_120, bool withTerrain = false,
        bool cluster = false, ubyte raidDifficulty = 0, ubyte dungeonDifficulty = 0, ubyte race = raceHuman)
    {
        import dmangos.world.session.packets : ClientTeleportAck;

        w = RealWorld.make(seed, withTerrain);
        if (cluster)
            w.context.config.cluster.nodeId = 1; // a cluster member (the next worlds keep its configuration)
        this.mapId = mapId;
        this.seed = seed;
        foreach (k, classId; classes)
        {
            auto hero = w.character(cast(uint)(900 + k), format!"Hero%s"(cast(char)('a' + k)), classId, level, [],
                race);
            auto me = hero.session.character;
            auto to = at;
            to.y += k; // a yard apart
            static if (isWotlk)
            {
                w.db.saveRaidDifficulty(cast(uint) me.state.guid, raidDifficulty);
                if (dungeonDifficulty)
                    w.db.saveDungeonDifficulty(cast(uint) me.state.guid, dungeonDifficulty);
            }
            const ok = me.travel.teleportTo(mapId, to, null, k == 0 || instance == 0 ? uint.max : instance, Yes.checked);
            assert(ok, format!"hero %s not let into map %s"(k, mapId));
            if (mapId == 0)
                hero.write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(me.state.guid, 0, 0));
            else
                hero.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
            if (k == 0)
            {
                instance = me.instanceId;
                map.random.seed(seed); // the copy's rolls the same at every run
            }
            assert(me.state.mapId == mapId && me.instanceId == instance, "not there");
            note(hero.read(), k == 0); // what met it as it came (a boss that saw it: its aggro line)
            heroes ~= hero;
        }
        fill();
    }

    Map map()
    {
        return w.context.map(mapId, instance);
    }

    /// Drop the worker and its sessions, then rejoin the same copy using its saved records.
    void restartAfterCrash()
    {
        import dmangos.world.core.context : WorldContext;

        auto old = w.context;
        w.context = new WorldContext(old.config, w.db, old.worldData, old.editClientData);
        stayWith = null;
        foreach (ref session; heroes)
        {
            auto previous = session.session.character.state;
            const ref data = previous.data;
            session = w.character(data.guid, data.name, data.classId, data.level, [], data.race);
            auto next = session.session.character;
            assert(next.travel.teleportTo(mapId, previous.position, null, instance, Yes.checked));
            session.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
            assert(next.instanceId == instance, "back in the same raid copy");
        }
        map.random.seed(seed);
        run(500.msecs);
    }

    PlayerState hero(size_t k = 0)
    {
        return heroes[k].session.character.state;
    }

    UnitRef heroUnit(size_t k = 0)
    {
        return map.unit(hero(k).guid);
    }

    /// Every character at full health (a god-like one's very large).
    void fill()
    {
        foreach (ref h; heroes)
        {
            auto p = h.session.character.state;
            if (!p.alive)
            {
                if (!deaths.canFind!(d => d[0] == p.guid))
                    deaths ~= [p.guid, elapsedMs];
                continue;
            }
            h.session.character.gmSession.godModeCheat = godlike; // no blow hurts it (a pack's swings in one tick could)
            if (godlike && p.values.maxHealth < 1_000_000)
                p.values.setMaxHealth(1_000_000);
            p.values.setHealth(p.values.maxHealth);
        }
    }

    /// The world goes on for `span`, in steps of `step`; what the first character was told is noted.
    void run(Duration span, Duration step = 200.msecs)
    {
        for (Duration done; done < span; done += step)
        {
            w.now += step;
            elapsedMs += step.total!"msecs";
            w.context.update(w.now);
            if (godlike)
                fill();
            listen();
            if (stayWith !is null && stayWith.alive && elapsedMs % 1000 == 0)
                foreach (k; 0 .. heroes.length < following ? heroes.length : following)
                {
                    if (distance(hero(k).position, stayWith.position) > stayWithin)
                        moveHero(k, stayWith.position);
                    // The raid's blows go on (a point each: what a script checks as it is hurt it checks again).
                    if (pressing && stayWith.ai.inCombat && hero(k).alive
                            && !(stayWith.values.unitFlags & 0x0200_0000)) // not one none can touch
                        dealDamage(heroUnit(k), map.unitOf(stayWith), 1, Blow.spell());
                }
        }
    }

    /// The creature the characters keep close to (players come back to their boss after a fear, a knock back, a
    /// teleport): each moved beside it when it is more than `stayWithin` yards off, every second. null: none.
    Creature stayWith;
    float stayWithin = 10;
    bool pressing = true; /// the characters strike it (a point a second each) while it fights
    size_t following = size_t.max; /// only the first this many keep close (the others are elsewhere)

    /// The distance between two places.
    static float distance(Position a, Position b)
    {
        return (a.distanceSq(b)) ^^ 0.5f;
    }

    /// Character `k` moved (a teleport on the map) to two yards off `at`.
    void moveHero(size_t k, Position at)
    {
        import dmangos.world.session.packets : ClientTeleportAck;

        auto me = heroes[k].session.character;
        auto to = at;
        to.x += 2;
        to.y += k;
        me.travel.teleportTo(mapId, to, null, instance, Yes.checked);
        heroes[k].write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(me.state.guid, 0, 0));
    }

    /// Character `k` moved (a teleport on the map) to `at` itself.
    void placeHero(size_t k, Position at)
    {
        moveHero(k, Position(at.x - 2, at.y - k, at.z, at.orientation));
    }

    /// Give a player the item and equip it using the ordinary inventory swap packet.
    void equipLoot(size_t member, uint entry, ubyte slot)
    {
        import std.format : format;
        import std.typecons : No;
        import dmangos.protocol.item : ClientSwapInvItem;
        import dmangos.world.core.defines : inventorySlotBag0, inventorySlotItemEnd, inventorySlotItemStart;

        auto player = heroes[member].session.character;
        player.storeLoot(entry, 1, 0, No.sendError);
        foreach (ubyte bagSlot; inventorySlotItemStart .. inventorySlotItemEnd)
            if (auto item = player.state.inventory[inventorySlotBag0, bagSlot])
                if (item.entry == entry)
                {
                    heroes[member].write(Opcode.CMSG_SWAP_INV_ITEM, ClientSwapInvItem(bagSlot, slot));
                    listen();
                    const worn = player.state.inventory.equipped(slot);
                    assert(worn !is null && worn.entry == entry, format!"could not equip %s in %s"(entry, slot));
                    return;
                }
        assert(0, format!"item %s is missing from the backpack"(entry));
    }

    /// The dead characters resurrected where they lie, at full health.
    void revive()
    {
        import dmangos.bytes : ByteWriter;

        foreach (k, ref h; heroes)
        {
            if (hero(k).alive)
                continue;
            h.session.character.death.resurrectRequested(1, mapId, hero(k).position,
                hero(k).values.maxHealth, 0, false);
            ByteWriter b;
            b.put(ulong(1));
            b.put(ubyte(1));
            h.write(Opcode.CMSG_RESURRECT_RESPONSE, b.data.dup);
        }
        listen();
    }

    /// Runs until `done` holds or `limit` is over; whether it held.
    bool runUntil(scope bool delegate() done, Duration limit, Duration step = 200.msecs)
    {
        for (Duration spent; spent < limit; spent += step)
        {
            if (done())
                return true;
            run(step, step);
        }
        return done();
    }

    /// What the characters' clients were sent since the last time: the first one's noted.
    void listen()
    {
        foreach (k, ref h; heroes)
        {
            auto packets = h.read();
            note(packets, k == 0);
        }
    }

    private enum size_t longestLine = 1024; // broadcast_text has lines of more than 255 characters

    /// What a character was sent: noted (of the others than the first, only the lines none heard yet).
    void note(const(imported!"dmangos.world.tests.testclient".ServerPacketRead)[] packets, bool first = true)
    {
        {
            foreach (p; packets)
            {
                if (!first && p.opcode != Opcode.SMSG_MESSAGECHAT)
                    continue;
                if (first)
                    opcodes[p.opcode]++;
                auto r = ByteReader(p.body_);
                switch (p.opcode)
                {
                case Opcode.SMSG_SPELL_START, Opcode.SMSG_SPELL_GO:
                    r.readPackedGuid();
                    const caster = r.readPackedGuid();
                    static if (isWotlk)
                        r.skip(1); // cast count
                    const spell = r.read!uint;
                    const started = p.opcode == Opcode.SMSG_SPELL_START;
                    casts ~= SeenCast(caster, spell, started, elapsedMs, started ? null : p.body_[r.position .. $]);
                    break;
                case Opcode.SMSG_SPELLNONMELEEDAMAGELOG:
                    const victim = r.readPackedGuid();
                    r.readPackedGuid();
                    spellHits ~= SpellHit(victim, r.read!uint);
                    break;
                case Opcode.SMSG_MESSAGECHAT:
                    const type = cast(ChatType) r.read!ubyte;
                    if (!isMonsterChat(type))
                        break;
                    r.read!uint; // language
                    static if (isTbc)
                        r.skip(12); // sender and chat flags
                    else if (type == ChatType.CHAT_MSG_MONSTER_SAY || type == ChatType.CHAT_MSG_MONSTER_YELL)
                        r.read!ulong;
                    r.read!uint;
                    const name = r.readCString();
                    const target = r.read!ulong;
                    static if (isTbc)
                        if (target && !isPlayerGuid(target) && (target >> 48) != HighGuid.pet)
                        {
                            r.skip(4); // target name length
                            r.readCString();
                        }
                    r.read!uint;
                    const line = SeenText(type, name.idup, r.readCString(longestLine).idup, elapsedMs);
                    if (first || !texts.canFind!(t => t.text == line.text && t.atMs == line.atMs))
                        texts ~= line;
                    break;
                case Opcode.SMSG_EMOTE:
                    emotes ~= r.read!uint;
                    break;
                default:
                    break;
                }
            }
        }
    }

    private static bool isMonsterChat(ChatType t)
    {
        with (ChatType)
            return t == CHAT_MSG_MONSTER_SAY || t == CHAT_MSG_MONSTER_YELL || t == CHAT_MSG_MONSTER_EMOTE
                || t == CHAT_MSG_MONSTER_WHISPER || t == CHAT_MSG_RAID_BOSS_EMOTE || t == CHAT_MSG_RAID_BOSS_WHISPER;
    }

    /// Forgets what was seen so far.
    void forget()
    {
        casts = null;
        spellHits = null;
        texts = null;
        emotes = null;
    }

    // -----------------------------------------------------------------------------------------------------------
    // The creatures
    // -----------------------------------------------------------------------------------------------------------

    /// The creatures of `entry` on the map (in loaded cells), alive ones only unless `dead`.
    Creature[] all(uint entry, bool dead = false)
    {
        Creature[] found;
        foreach (c; map.creaturesNear(hero.position, 100_000))
            if (c.spawn.entry == entry && (dead || c.alive))
                found ~= c;
        return found;
    }

    /// The nearest living creature of `entry` (null: none loaded).
    Creature find(uint entry)
    {
        Creature best;
        float bestDistance = float.max;
        foreach (c; all(entry))
        {
            const d = c.position.distanceSq2d(hero.position);
            if (d < bestDistance)
            {
                best = c;
                bestDistance = d;
            }
        }
        return best;
    }

    /// ditto, which must be there.
    Creature the(uint entry, string file = __FILE__, size_t line = __LINE__)
    {
        auto c = find(entry);
        if (c is null)
            throw new Exception(format!"no creature %s on map %s"(entry, mapId), file, line);
        return c;
    }

    /// The game objects of `entry` on the map (in loaded cells).
    GameObject[] objects(uint entry)
    {
        GameObject[] found;
        foreach (o; map.objectsNear(hero.position, 100_000))
            if (auto go = cast(GameObject) o)
                if (go.spawn.entry == entry)
                    found ~= go;
        return found;
    }

    /// A creature of `entry` summoned at `at` (as a script would summon it).
    Creature summon(uint entry, Position at)
    {
        auto c = w.context.summonCreature(map, entry, at, TempSpawnType.manual, 0, 0);
        assert(c !is null, format!"creature %s not summoned"(entry));
        listen();
        return c;
    }

    /// Every character moves to `at` (a teleport on the map), the others a yard apart.
    void moveHeroes(Position at)
    {
        import dmangos.world.session.packets : ClientTeleportAck;

        foreach (k, ref h; heroes)
        {
            auto me = h.session.character;
            auto to = at;
            to.y += k;
            me.travel.teleportTo(mapId, to, null, instance, Yes.checked);
            h.write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(me.state.guid, 0, 0));
        }
        listen();
    }

    /// Each character strikes `c` (a little): it fights them.
    void engage(Creature c)
    {
        const peaceful = !c.ai.inCombat;
        foreach (k; 0 .. heroes.length)
            dealDamage(heroUnit(k), map.unitOf(c), 1, Blow.spell());
        listen();
        if (const voice = peaceful && c.ai.inCombat ? voiceOf(c) : null)
            assert(saidOneOf(voice.aggro), format!"%s began the fight in silence. %s"(c.template_.name, seen()));
    }

    /// `c` hurt by the first character down to `percent` of its health (no lower than 1 point).
    void hurtTo(Creature c, double percent)
    {
        const top = c.values.maxHealth, now = c.values.health;
        const goal = cast(uint)(top * percent / 100);
        if (now > goal)
            dealDamage(heroUnit, map.unitOf(c), now - (goal ? goal : 1), Blow.spell());
        listen();
    }

    /// `c` killed by a character (the first by default).
    void kill(Creature c, size_t by = 0)
    {
        dealDamage(heroUnit(by), map.unitOf(c), c.values.health + 1, Blow.spell());
        listen();
        if (const voice = c.alive ? null : voiceOf(c))
            assert(saidOneOf(voice.death), format!"%s died in silence. %s"(c.template_.name, seen()));
    }

    /// Character `k` killed by `by`, who has a word for it (one of `lines`, else of its voice rule's), and brought
    /// back to life where it fell.
    void fallTo(Creature by, size_t k, const(int)[] lines = null)
    {
        import dmangos.protocol.death : ClientResurrectResponse;

        auto me = heroes[k].session.character;
        me.gmSession.godModeCheat = false;
        dealDamage(map.unitOf(by), heroUnit(k), me.state.values.health + 1, Blow.spell());
        listen();
        assert(!me.state.alive, "the blow did not kill");
        by.ai.killedBySpell(me.state.guid); // (its script hears of its swing's or its spell's kill)
        listen();
        if (!lines.length)
            if (const voice = voiceOf(by))
                lines = voice.kill;
        assert(lines.length && saidOneOf(lines),
            format!"%s killed in silence. %s"(by.template_.name, seen()));
        me.death.resurrectRequested(me.state.guid, mapId, me.state.position, me.state.values.maxHealth, 0,
            waitForTimer: false);
        heroes[k].write(Opcode.CMSG_RESURRECT_RESPONSE, ClientResurrectResponse(me.state.guid, 1));
        listen();
        assert(me.state.alive, "the fallen did not come back");
    }

    /// What a creature near enough to be heard says at its pull, its kills and its death; null: nothing of its own.
    private auto voiceOf(Creature c)
    {
        enum float earshot = 20; // (a line whose kind of chat the world's data does not give is said, not yelled)
        return distance(hero.position, c.position) > earshot ? null : w.context.scripts.voice(c.spawn.entry);
    }

    /// `c`'s health in percent.
    double healthOf(Creature c)
    {
        return 100.0 * c.values.health / c.values.maxHealth;
    }

    // -----------------------------------------------------------------------------------------------------------
    // What was seen
    // -----------------------------------------------------------------------------------------------------------

    /// Whether `caster` (any caster: 0) began or cast `spell`, or what it is in this difficulty (3.3.5a).
    bool cast_(uint spell, ulong caster = 0)
    {
        import dmangos.world.spells.difficulty : auraIds;

        const ids = auraIds(w.context, map, spell);
        return casts.canFind!(c => (c.spell == ids[0] || c.spell == ids[1]) && (caster == 0 || c.caster == caster));
    }

    /// Whether `spell` dealt direct damage to hero `k`, as the first one's client saw it.
    bool spellHurt(size_t k, uint spell)
    {
        return spellHits.canFind(SpellHit(hero(k).guid, spell));
    }

    /// Whether `who` has `spell`'s aura, by what it is in this difficulty too.
    bool wears(Creature who, uint spell)
    {
        import dmangos.world.spells.difficulty : auraIds;

        const ids = auraIds(w.context, map, spell);
        return who.auras.find(ids[0]) !is null || who.auras.find(ids[1]) !is null;
    }

    /// How many times `spell` was cast (gone off) by `caster` (any: 0).
    size_t castCount(uint spell, ulong caster = 0)
    {
        return casts.count!(c => c.spell == spell && !c.started && (caster == 0 || c.caster == caster));
    }

    /// Whether a creature of `entry` (on the map, alive or dead) cast `spell`.
    bool castBy(uint entry, uint spell)
    {
        foreach (c; casts)
            if (c.spell == spell)
                if (auto who = map.creatureAt(c.caster))
                    if (who.spawn.entry == entry)
                        return true;
        return false;
    }

    /// The text of `script_texts` entry `id`, else of `broadcast_text`'s.
    string textOf(int id)
    {
        auto t = id in w.context.worldData.scriptTexts;
        if (t is null)
            if (const broadcast = id in w.context.worldData.npcs.broadcastTexts)
                return broadcast.text(female: false);
        assert(t !is null, format!"no script text %s"(id));
        return t.text(false);
    }

    /// Whether the `script_texts` line `id` was said, yelled or emoted.
    bool said(int id)
    {
        import std.algorithm.searching : startsWith;
        import std.string : indexOf;

        const t = textOf(id);
        const dollar = t.indexOf('$'); // a name put in ($n): the text up to it
        return dollar < 0 ? texts.canFind!(s => s.text == t) : texts.canFind!(s => s.text.startsWith(t[0 .. dollar]));
    }

    /// Whether one of `lines` was said, or there is none to say: no line, or a `script_text` row of
    /// sql/world/fixes/wotlk/0100 the world being read does not have yet.
    bool saidOneOf(const(int)[] lines)
    {
        const texts = w.context.worldData.scriptTexts;
        return !lines.length || lines.canFind!(line => (line < 0 && line !in texts) || said(line));
    }

    /// When the line `id` was first said (the test's milliseconds), -1 if it was not.
    long saidAt(int id)
    {
        foreach (s; texts)
            if (s.text == textOf(id))
                return s.atMs;
        return -1;
    }

    /// A summary of what was seen (for a failing assertion's message).
    string seen()
    {
        import std.array : appender;

        auto o = appender!string;
        o ~= "casts:";
        foreach (c; casts)
            if (!c.started)
            {
                const who = map.creatureAt(c.caster);
                o ~= format!" %s@%s(%s)"(c.spell, c.atMs / 1000, who is null ? 0 : who.spawn.entry);
            }
        o ~= "\ntexts:";
        foreach (t; texts)
            o ~= format!" [%s@%s] %s;"(t.speaker, t.atMs / 1000, t.text.length > 40 ? t.text[0 .. 40] : t.text);
        return o.data;
    }

    /**
     * Every creature within `radius` of `center` that one could fight, but those of `keep`, taken off the map (the
     * trash cleared); the unselectable and unattackable (triggers, the scenery's creatures) stay.
     */
    void clear(Position center, float radius, const(uint)[] keep)
    {
        enum uint nonAttackable = 0x2, notSelectable = 0x0200_0000;
        foreach (c; map.creaturesNear(center, radius))
            if (!keep.canFind(c.spawn.entry) && !c.petOwner
                    && !(c.values.unitFlags & (nonAttackable | notSelectable)))
                map.removeObject(c.guid);
        listen();
    }

    /// The copy's script told `id` = `value` (as a creature's or an object's script would tell it).
    void signalCopy(uint id, int value)
    {
        import dmangos.scripting.api : EntityRef, Signal;

        auto s = w.context.instanceScript(instance);
        assert(s !is null, "the copy has no script");
        s.raise(Signal(EntityRef.init, id, value));
        listen();
    }

    /// The first character speaks to `c` and picks, in turn, the options at `options` of its menus.
    void gossip(Creature c, const(uint)[] options)
    {
        import dmangos.world.session.packets : ClientGossipSelectOption, ClientNpcGuid;

        heroes[0].write(Opcode.CMSG_GOSSIP_HELLO, ClientNpcGuid(c.guid));
        listen();
        foreach (o; options)
        {
            heroes[0].write(Opcode.CMSG_GOSSIP_SELECT_OPTION, ClientGossipSelectOption(guid: c.guid, option: o));
            listen();
        }
    }

    /**
     * The copy unloaded and loaded again (its state read back from what it saved): every character goes out to
     * Stormwind, the copy shuts down, and they come back into it where the first stood.
     */
    void reload()
    {
        auto at = hero.position;
        foreach (ref h; heroes)
        {
            h.session.character.travel.teleportTo(0, Position(-8835, 615, 93), null, uint.max, Yes.checked);
            h.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
        }
        run(200.msecs);
        assert(w.context.dungeons.shutdownInstance(instance), "the copy did not shut down");
        assert(w.context.existingMap(mapId, instance) is null, "the copy is still loaded");
        foreach (k, ref h; heroes)
        {
            auto to = at;
            to.y += k;
            h.session.character.travel.teleportTo(mapId, to, null, instance, Yes.checked);
            h.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
        }
        assert(hero.data.map == mapId && heroes[0].session.character.instanceId == instance, "not back in the copy");
        run(400.msecs);
    }

    /// The first character walks into area trigger `id` (`AreaTrigger.dbc`): moved to its middle, its client says so.
    void enterTrigger(uint id)
    {
        import dmangos.world.session.packets : ClientTeleportAck;

        const entry = w.context.clientData.areaTriggers.lookup(id);
        assert(entry !is null && entry.mapId == mapId, format!"no area trigger %s on map %s"(id, mapId));
        auto me = heroes[0].session.character;
        me.travel.teleportTo(mapId, Position(entry.x, entry.y, entry.z), null, instance, Yes.checked);
        heroes[0].write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(me.state.guid, 0, 0));
        listen();
        import dmangos.bytes : ByteWriter;

        ByteWriter w;
        w.put(id);
        heroes[0].write(Opcode.CMSG_AREATRIGGER, w.data);
        listen();
    }

    /// Character `k` casts `spell` at `target` at once (triggered: no cast time, no cost), as a stand-in for its
    /// many casts in a fight (a raid's frost on Viscidus).
    void castTriggered(size_t k, uint spell, ulong target)
    {
        heroes[k].session.character.spells.castTriggeredAt(spell, target);
        listen();
    }

    /// Whether the (first) door of `entry` on the map stands open; asserts there is one.
    bool doorOpen(uint entry)
    {
        import dmangos.world.objects.gameobject : goStateActive;

        auto found = objects(entry);
        assert(found.length, format!"no door %s on the map"(entry));
        return found[0].goState == goStateActive;
    }

    /// The first character uses the game object `go` (it must be within reach).
    void use(GameObject go)
    {
        import dmangos.world.session.packets : ClientGuid;

        heroes[0].write(Opcode.CMSG_GAMEOBJ_USE, ClientGuid(go.guid));
        listen();
    }

    /**
     * The first character is given an item of `entry` and uses it at `go` (as a player clicks the item, then the
     * object); the cast's result (`SpellCastResult`, 0: it went), 255 if none came.
     */
    ubyte useItemOn(uint entry, GameObject go, uint spell = 0)
    {
        import dmangos.world.spells.casting : SpellTargets, TargetFlags;

        heroes[0].session.character.storeLoot(entry, 1, 0, No.sendError);
        listen();
        auto targets = SpellTargets(TargetFlags.gameObject);
        targets.gameObject = go.guid;
        return useCarriedItem(entry, targets, spell);
    }

    /// Uses a carried item through the world client's item-use packet.
    ubyte useCarriedItem(uint entry, const imported!"dmangos.world.spells.casting".SpellTargets targets, uint spell = 0)
    {
        import dmangos.bytes : ByteWriter;
        import dmangos.world.character.inventory : Item, isInventoryPos;

        auto me = heroes[0].session.character;
        Item carried;
        foreach (item; me.state.inventory.all())
            if (item.entry == entry && isInventoryPos(item.bagSlot, item.slot))
            {
                carried = item;
                break;
            }
        assert(carried !is null, format!"item %s not carried"(entry));
        static if (isWotlk)
        {
            import dmangos.protocol.spell : ClientUseItem;

            const request = ClientUseItem(carried.bagSlot, carried.slot, 1, spell, carried.fullGuid, 0, 0,
                targets).encode();
            heroes[0].write(request.opcode, request.body_);
        }
        else
        {
            ByteWriter w;
            w.put(carried.bagSlot);
            w.put(carried.slot);
            w.put(ubyte(1));
            static if (byVersion!(0, 1, 0))
            {
                w.put(ubyte(1));
                w.put(carried.fullGuid);
            }
            targets.write(w);
            heroes[0].write(Opcode.CMSG_USE_ITEM, w.data);
        }
        ubyte result = 255;
        const packets = heroes[0].read();
        foreach (p; packets)
            if (p.opcode == Opcode.SMSG_CAST_RESULT)
            {
                auto r = ByteReader(p.body_);
                static if (isWotlk)
                {
                    r.read!ubyte;
                    r.read!uint;
                    result = r.read!ubyte;
                }
                else
                {
                    r.read!uint;
                    result = r.read!ubyte == 0 ? 0 : r.read!ubyte;
                }
            }
        const before = casts.length;
        note(packets);
        if (result == 255 && casts[before .. $].canFind!(c => c.caster == me.state.guid))
            result = 0; // it began (or went): no result is sent for a cast that goes
        return result;
    }

    /// Every character killed by `by` (the god-like no longer): a wipe.
    void wipe(Creature by)
    {
        godlike = false;
        foreach (k; 0 .. heroes.length)
            dealDamage(map.unitOf(by), heroUnit(k), hero(k).values.health + 1, Blow.spell());
        listen();
    }

    static if (isWotlk)
    {
        /// Whether character `k` has earned an achievement.
        bool earned(uint achievement, size_t k = 0)
        {
            return heroes[k].session.character.achievements.has(achievement);
        }
    }

    /// What the copy's script answers when asked `id` (its `GetData`); int.min without a script.
    int ask(uint id)
    {
        import dmangos.scripting.api : EntityRef;

        auto s = w.context.instanceScript(instance);
        return s is null ? int.min : s.ask(EntityRef.init, id);
    }

    /// Whether the instance script accepts `criterion` for the first character.
    bool achievementCondition(uint criterion)
    {
        return w.context.instanceScript(instance).conditionFor(criterion, hero.guid);
    }

    /// How far hero `k` has come with an achievement's criterion (3.3.5a).
    static if (isWotlk)
    ulong criterion(size_t k, uint id)
    {
        import dmangos.protocol.achievement : CriterionProgress, EarnedAchievement;

        EarnedAchievement[] earned;
        CriterionProgress[] progress;
        heroes[k].session.character.achievements.lists(earned, progress);
        foreach (row; progress)
            if (row.id == id)
                return row.counter;
        return 0;
    }

    /// The copy's saved state (`instance.data`).
    string savedData()
    {
        const st = w.context.instanceState(instance);
        return st is null ? null : st.data;
    }

    /// Runs until the copy saves its state again (a worker's crash just after loses nothing); whether it did in `limit`.
    bool runUntilSaved(Duration limit = 3.seconds)
    {
        const before = savedData();
        return runUntil(() => savedData() != before, limit, 50.msecs);
    }

    // -----------------------------------------------------------------------------------------------------------
    // The world's scripts: characters of a race, quests, escorts (dmangos.world.tests.realscripts_world)
    // -----------------------------------------------------------------------------------------------------------

    /// One character of the given race, class and level at `at`, in a new copy for a dungeon.
    this(uint mapId, Position at, Race race, ubyte classId = classWarrior, uint level = 60, uint seed = 20_261_120)
    {
        import dmangos.world.session.packets : ClientTeleportAck;

        w = RealWorld.make(seed);
        this.mapId = mapId;
        this.seed = seed;
        auto hero = w.character(900, "Heroa", classId, level, [], race.id);
        auto me = hero.session.character;
        assert(me.travel.teleportTo(mapId, at, null, uint.max, Yes.checked), format!"hero not let onto map %s"(mapId));
        if (mapId == 0)
            hero.write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(me.state.guid, 0, 0));
        else
            hero.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
        assert(me.state.mapId == mapId, "not there");
        instance = me.instanceId;
        map.random.seed(seed);
        hero.read();
        heroes ~= hero;
        fill();
    }

    /// The first character's state in `quest` (`QuestState.none` if it has none).
    imported!"dmangos.world.character.quests".QuestState questState(uint quest)
    {
        if (auto q = quest in heroes[0].session.character.state.questStatus)
            return q.status;
        return imported!"dmangos.world.character.quests".QuestState.none;
    }

    /// A quest of a daily or weekly rotation, or of a holiday, is given whatever the day.
    private void offerToday(uint quest)
    {
        w.context.worldData.questGameEvents.remove(quest);
    }

    /**
     * The first character takes `quest` from `giver` (`CMSG_QUESTGIVER_ACCEPT_QUEST`, as its client does), the quests
     * before it in its chain counted as rewarded first (`PrevQuestId` and those its `prevQuests` name); whether it
     * has it now.
     */
    bool takeQuest(Creature giver, uint quest, bool seedQuestItems = true)
    {
        import dmangos.bytes : ByteWriter;
        import dmangos.world.character.quests : QuestState, QuestStatus;

        auto me = heroes[0].session.character;
        const q = w.context.worldData.quests.quest(quest);
        assert(q !is null, format!"no quest %s"(quest));
        offerToday(quest);
        void rewarded(int prev, int depth)
        {
            if (prev == 0 || depth > 20)
                return;
            const id = prev < 0 ? -prev : prev;
            offerToday(id);
            if (prev > 0)
                me.state.questStatus[id] = QuestStatus(id, QuestState.none, true);
            if (const p = w.context.worldData.quests.quest(id))
            {
                rewarded(p.prevQuestId, depth + 1);
                foreach (pp; p.prevQuests)
                    if (pp > 0)
                        rewarded(pp, depth + 1);
            }
        }
        rewarded(q.prevQuestId, 0);
        foreach (pp; q.prevQuests)
            if (pp > 0)
                rewarded(pp, 0);
        // What the quest asks to be handed over (Grark's Thorium Shackles), as the chain before it gave.
        if (seedQuestItems)
            foreach (k, item; q.reqItemId)
                if (item && q.reqItemCount[k])
                    me.storeLoot(item, q.reqItemCount[k], 0, No.sendError);
        ByteWriter accept;
        accept.put(giver.guid);
        accept.put(quest);
        heroes[0].write(Opcode.CMSG_QUESTGIVER_ACCEPT_QUEST, accept.data);
        listen();
        return questState(quest) == QuestState.incomplete || questState(quest) == QuestState.complete;
    }

    /// The first character on `quest` (as if taken from its giver), and with it `complete` if asked (its objectives done).
    void giveQuest(uint quest, bool complete = false)
    {
        import dmangos.world.character.quests : QuestState;

        auto me = heroes[0].session.character;
        const q = w.context.worldData.quests.quest(quest);
        assert(q !is null, format!"no quest %s"(quest));
        me.quests.add(*q);
        if (complete)
            me.state.questStatus[quest].status = QuestState.complete;
        listen();
    }

    /// Kills every creature within `range` of the first character fighting it or `ward` (an escort's ambushers).
    size_t killAttackers(Creature ward, float range = 60, uint spareEntry = 0)
    {
        size_t n;
        import dmangos.world.combat.relations : canAttack;

        // Who the character stands by: itself, the ward, and the ward's summons friendly to it (Tirion come to help).
        bool[ulong] friends = [hero.guid: true];
        if (ward !is null)
        {
            friends[ward.guid] = true;
            foreach (c; map.creaturesNear(hero.position, range))
                if (c.summon.summoner == ward.guid && !canAttack(c.ai.relatingOf, heroUnit.relating, w.context.clientData))
                    friends[c.guid] = true;
        }
        foreach (c; map.creaturesNear(hero.position, range))
            if (c !is ward && c.alive && c.guid !in friends && c.spawn.entry != spareEntry)
            {
                auto v = c.ai.inCombat ? c.ai.hostVictim().guid : 0;
                if (v in friends)
                    v = hero.guid; // (one fighting any of them is fought)
                else
                    v = 0;
                // The ward's own summons that are the character's enemies are its ambush, in a fight or not yet
                // (one that cannot reach it from the water still counts for its script).
                const ambusher = ward !is null && c.summon.summoner == ward.guid
                    && canAttack(c.ai.relatingOf, heroUnit.relating, w.context.clientData);
                if (ambusher || (v && (v == hero.guid || (ward !is null && v == ward.guid))))
                {
                    // One of a scripted scene (Isillien, Lexlort's executioner) is fought, a twentieth of its health
                    // a second, so its script plays out; the rest are slain at once.
                    if ((c.spawn.entry in w.context.worldData.creatureScriptNames) !is null)
                    {
                        // (fought once it fights: before, it may have lines to say; a fiftieth a second, and not
                        // below a twentieth by the character alone: its scene may want another to finish it, Tirion
                        // Isillien)
                        const top = c.values.maxHealth;
                        if (v && elapsedMs % 1000 == 0 && c.values.health > top / 20 + top / 50)
                            dealDamage(heroUnit, map.unitOf(c), top / 50 + 1, Blow.spell());
                        continue;
                    }
                    kill(c);
                    ++n;
                }
            }
        return n;
    }
}

/// A race, for `Scene`'s constructor of one character.
struct Race
{
    ubyte id;
}

/// Where the world database spawns `entry` on `map` (the first spawn).
Position spawnOf(uint map, uint entry)
{
    foreach (const ref s; realData.creatureSpawns)
        if (s.entry == entry && s.map == map)
            return Position(s.x, s.y, s.z, s.orientation);
    return Position.init;
}

/// The world data the real-data tests run on.
const(WorldData) realData()
{
    static Rebindable!(const(WorldData)) cached;
    if (cached is null)
        cached = RealWorld.make().context.worldData;
    return cached;
}
