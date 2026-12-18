/**
 * Which spawns are up: pools (`pool_*`), each choosing some of its members, and spawn groups (`spawn_group*`),
 * selecting placements and their entries. `WorldData.loadSpawns` fills and runs them with one seed.
 */
module dmangos.world.data.spawnchoice;

import std.random : Random;

/// One member of a pool: a creature, a game object, or another pool.
struct PoolMember
{
    enum Kind { creature, gameObject, pool } ///

    Kind kind;
    uint id;
    float chance = 0; /// percent; 0 for "as likely as the others"
}

/**
 * Pools: at start-up each pool spawns at most its `max_limit` members, chosen at random
 * (those with a chance by their chance, the others evenly), and a pool inside another one only if
 * that one chose it. Spawns that are in no pool always spawn.
 *
 * Then, as on CMaNGOS (`PoolManager::UpdatePool`), whenever a member's respawn time is up the pool rolls
 * again (`reroll`): the member comes back, or another member not up stands in for it, after a respawn
 * time of its own. A rare spawn moves between its places so.
 */
final class PoolChooser
{
    uint[uint] limits;                 /// `pool_template.max_limit`, by pool
    private PoolMember[][uint] members; // by pool
    private bool[uint] childPools;
    private bool[uint][PoolMember.Kind] pooled, chosen;
    private uint[uint][PoolMember.Kind] poolOf; // the pool each member is in

    /// Adds a member to a pool, giving its first assignment precedence over duplicate rules.
    void add(uint pool, PoolMember member)
    {
        if (inPool(member.kind, member.id))
            return;
        members[pool] ~= member;
        pooled[member.kind][member.id] = true;
        poolOf[member.kind][member.id] = pool;
        if (member.kind == PoolMember.Kind.pool)
            childPools[member.id] = true;
    }

    /// Whether a spawn is in a pool at all.
    bool inPool(PoolMember.Kind kind, uint id) const
    {
        const byKind = kind in poolOf;
        return byKind !is null && (id in *byKind) !is null;
    }

    /// Top-level pools with exactly one slot and only creature placements.
    package(dmangos.world) uint[][uint] singleCreaturePools() const
    {
        import std.algorithm.searching : all;

        uint[][uint] selected;
        foreach (pool, group; members)
            if (pool && group.length > 1 && pool !in childPools && limits.get(pool, 1) == 1
                && group.all!(member => member.kind == PoolMember.Kind.creature))
                foreach (member; group)
                    selected[pool] ~= member.id;
        return selected;
    }

    /// A single-choice creature pool's durable slot is its only active member, so all placements may roll.
    package(dmangos.world) uint rollSingleCreature(uint pool, uint id, ref Random rng) const
    {
        return roll(pool, PoolMember.Kind.creature, id, rng, singleChoice: true);
    }

    /// A map copy manages its own selection in single-slot game object pools.
    package(dmangos.world) uint singleGameObjectPool(uint id) const
    {
        import std.algorithm.searching : all;

        const pool = poolOf.get(PoolMember.Kind.gameObject, null).get(id, 0);
        return pool && pool !in childPools && limits.get(pool, 1) == 1
            && members.get(pool, null).all!(m => m.kind == PoolMember.Kind.gameObject) ? pool : 0;
    }

    package(dmangos.world) uint rollSingleGameObject(uint pool, uint id, ref Random rng) const
    {
        return roll(pool, PoolMember.Kind.gameObject, id, rng, singleChoice: true);
    }

    package(dmangos.world) uint[][uint] gameObjectPools() const
    {
        import std.algorithm.searching : all;

        uint[][uint] result;
        foreach (pool, group; members)
            if (pool && group.all!(member => member.kind == PoolMember.Kind.gameObject))
                foreach (member; group)
                    result[pool] ~= member.id;
        return result;
    }

    package(dmangos.world) uint rollWorldGameObject(uint pool, uint id, const(uint)[] occupied, ref Random rng) const
    {
        import std.algorithm.searching : canFind;

        return roll(pool, PoolMember.Kind.gameObject, id, rng, singleChoice: false, (uint spawn) => occupied.canFind(spawn));
    }

    /**
     * Member `id`'s respawn time is up: its pool rolls again (CMaNGOS's `RollOne` with it as the trigger), among
     * itself and the members of its kind not up. Returns the one that spawns: `id` itself, or another that is up
     * from now (and `id` not); 0 if `id` is not up in its pool (it stays away) or not in one.
     */
    uint reroll(PoolMember.Kind kind, uint id, ref Random rng)
    {
        if (!inPool(kind, id) || !spawns(kind, id))
            return 0;
        const found = roll(poolOf[kind][id], kind, id, rng);
        if (found != id)
        {
            chosen[kind].remove(id);
            chosen[kind][found] = true;
        }
        return found;
    }

    private uint roll(uint pool, PoolMember.Kind kind, uint id, ref Random rng, bool singleChoice = false,
        scope bool delegate(uint) occupied = null) const
    {
        import std.random : randomShuffle, uniform01;

        auto candidates = members.get(pool, null).dup;
        randomShuffle(candidates, rng);
        bool eligible(const ref PoolMember m)
        {
            return m.kind == kind
                && (singleChoice || m.id == id || !(occupied is null ? spawns(kind, m.id) : occupied(m.id)));
        }
        uint found;
        uint fallback; // the first with a chance, if no roll hits one and none is without
        const roll = uniform01(rng) * 100;
        foreach (ref m; candidates)
            if (m.chance > 0 && eligible(m))
            {
                if (!fallback)
                    fallback = m.id;
                if (roll < m.chance)
                {
                    found = m.id;
                    break;
                }
            }
        if (!found)
            foreach (ref m; candidates)
                if (m.chance == 0 && eligible(m))
                {
                    found = m.id;
                    break;
                }
        return found ? found : (fallback ? fallback : id);
    }

    /// Chooses the members of every top-level pool, and of the pools those choose.
    void choose(ref Random rng)
    {
        foreach (pool, _; members)
            if (pool !in childPools)
                choosePool(pool, rng);
    }

    /// Whether a spawn is in the world: in no pool, or chosen.
    bool spawns(PoolMember.Kind kind, uint id) const
    {
        const inPool = kind in pooled;
        if (inPool is null || id !in *inPool)
            return true;
        const picked = kind in chosen;
        return picked !is null && (id in *picked) !is null;
    }

private:
    void choosePool(uint pool, ref Random rng)
    {
        import std.random : randomShuffle, uniform01;

        auto candidates = members.get(pool, null).dup;
        const limit = limits.get(pool, 1);
        size_t picked;
        // Members with a chance get one roll among them; the rest share what remains, evenly.
        float roll = uniform01(rng) * 100;
        foreach (ref member; candidates)
            if (member.chance > 0 && picked < limit)
            {
                if (roll < member.chance)
                {
                    pick(member, rng);
                    ++picked;
                    break;
                }
                roll -= member.chance;
            }
        randomShuffle(candidates, rng);
        foreach (ref member; candidates)
        {
            if (picked >= limit)
                break;
            if (member.chance > 0)
                continue;
            pick(member, rng);
            ++picked;
        }
    }

    void pick(const PoolMember member, ref Random rng)
    {
        chosen[member.kind][member.id] = true;
        if (member.kind == PoolMember.Kind.pool)
            choosePool(member.id, rng);
    }
}

/// A placement assigned by GUID keeps its membership when a creature-template pool also includes it.
unittest
{
    auto pools = new PoolChooser;
    pools.limits[2] = 0;
    enum creature = PoolMember.Kind.creature;
    pools.add(1, PoolMember(creature, 30));
    pools.add(2, PoolMember(creature, 30));
    pools.add(2, PoolMember(creature, 31));
    auto rng = Random(7);
    pools.choose(rng);
    assert(pools.spawns(creature, 30) && !pools.spawns(creature, 31));
    assert(pools.reroll(creature, 30, rng) == 30);
}

unittest
{
    auto pools = new PoolChooser;
    pools.limits[1] = 1;
    pools.limits[2] = 2;
    foreach (guid; [10u, 11, 12])
        pools.add(1, PoolMember(PoolMember.Kind.gameObject, guid));
    pools.add(3, PoolMember(PoolMember.Kind.pool, 2));
    pools.limits[3] = 0;
    foreach (guid; [20u, 21, 22])
        pools.add(2, PoolMember(PoolMember.Kind.creature, guid));
    auto rng = Random(7);
    pools.choose(rng);
    size_t spawned;
    foreach (guid; [10u, 11, 12])
        spawned += pools.spawns(PoolMember.Kind.gameObject, guid);
    assert(spawned == 1, "one of the three");
    assert(!pools.spawns(PoolMember.Kind.creature, 20) && !pools.spawns(PoolMember.Kind.creature, 21),
        "pool 3 may spawn no member, so pool 2 is not chosen");
    assert(pools.spawns(PoolMember.Kind.creature, 99), "not in a pool");

    // A rare spawn with three places: each time it comes back it may be at another, never at two at once.
    uint up;
    foreach (guid; [10u, 11, 12])
        if (pools.spawns(PoolMember.Kind.gameObject, guid))
            up = guid;
    assert(pools.reroll(PoolMember.Kind.gameObject, up == 10 ? 11 : 10, rng) == 0, "one not up stays away");
    bool[uint] seen;
    foreach (_; 0 .. 60)
    {
        const next = pools.reroll(PoolMember.Kind.gameObject, up, rng);
        assert(next != 0);
        seen[next] = true;
        size_t count;
        foreach (guid; [10u, 11, 12])
            count += pools.spawns(PoolMember.Kind.gameObject, guid);
        assert(count == 1 && pools.spawns(PoolMember.Kind.gameObject, next), "one up, the one rolled");
        up = next;
    }
    assert(seen.length == 3, "in time, at every place");
    assert(pools.reroll(PoolMember.Kind.creature, 99, rng) == 0, "not in a pool");
}

struct SpawnGroupCondition
{
    uint condition, expression;
    bool opCast(T : bool)() const { return condition || expression; }
}

/**
 * Spawn groups (`spawn_group`, `spawn_group_spawn`, `spawn_group_entry`): selected placements,
 * their conditions and entries for placements without their own.
 */
final class SpawnGroups
{
    private static struct Group
    {
        uint type;          // 0 creatures, 1 game objects
        int maxCount;       // 0: every member
        SpawnGroupCondition gate; // WorldState is a condition entry, not a state variable ID
        uint[] guids;
        uint[] entries;
        uint[] chances;
        uint[] minCounts, maxCounts; // per entry: at least, at most so many members (0: no limit)
    }

    private uint[uint] assigned; // spawn guid -> the entry its group gave it (`choose`)

    private Group[uint] groups;
    private uint[uint][2] groupOf;     // type -> spawn guid -> group
    private bool[uint][2] active;      // type -> spawn guids that are up

    ///
    void add(uint id, uint type, int maxCount, uint expression = 0, uint condition = 0)
    {
        groups[id] = Group(type, maxCount, SpawnGroupCondition(condition, expression));
    }

    ///
    void addSpawn(uint id, uint guid)
    {
        if (auto group = id in groups)
            if (group.type < 2)
            {
                group.guids ~= guid;
                groupOf[group.type][guid] = id;
            }
    }

    ///
    void addEntry(uint id, uint entry, uint chance, uint minCount = 0, uint maxCount = 0)
    {
        if (auto group = id in groups)
        {
            group.entries ~= entry;
            group.chances ~= chance;
            group.minCounts ~= minCount;
            group.maxCounts ~= maxCount;
        }
    }

    /// Chooses which members of each group are up.
    void choose(ref Random rng)
    {
        import std.random : randomShuffle;

        foreach (id, ref group; groups)
        {
            if (group.type >= 2)
                continue;
            auto members = group.guids.dup;
            // Each worker selects the same placements for a gate that can open in several regions.
            if (group.gate)
            {
                import std.algorithm.sorting : sort;
                members.sort();
                auto seeded = Random(id);
                randomShuffle(members, seeded);
                assignEntries(group, selected(group, members), seeded);
            }
            else
            {
                randomShuffle(members, rng);
                assignEntries(group, selected(group, members), rng);
            }
            foreach (guid; selected(group, members))
                active[group.type][guid] = true;
        }
    }

    private static uint[] selected(const ref Group group, uint[] members)
    {
        return group.maxCount > 0 && group.maxCount < members.length ? members[0 .. group.maxCount] : members;
    }

    /// The condition that selected placement checks when its map is loaded.
    SpawnGroupCondition condition(uint type, uint guid) const
    {
        if (const id = guid in groupOf[type])
            return groups[*id].gate;
        return SpawnGroupCondition.init;
    }

    /**
     * A group's entries for its members: each entry's `MinCount` first (one Lady Anacondra),
     * then the rest by chance among the entries not at their `MaxCount` (three Druids of the Fang).
     */
    private void assignEntries(const ref Group group, const(uint)[] members, ref Random rng)
    {
        import std.random : uniform;

        if (group.entries.length == 0)
            return;
        auto used = new uint[group.entries.length];
        size_t next;
        foreach (i, minimum; group.minCounts)
            foreach (_; 0 .. minimum)
                if (next < members.length)
                {
                    assigned[members[next++]] = group.entries[i];
                    ++used[i];
                }
        foreach (guid; members[next .. $])
        {
            uint total;
            size_t open, last;
            foreach (i; 0 .. group.entries.length)
                if (group.maxCounts[i] == 0 || used[i] < group.maxCounts[i])
                {
                    total += group.chances[i];
                    ++open;
                    last = i;
                }
            if (open == 0)
                break;
            size_t pick = last;
            if (total == 0)
            {
                auto n = uniform(0, open, rng);
                foreach (i; 0 .. group.entries.length)
                    if (group.maxCounts[i] == 0 || used[i] < group.maxCounts[i])
                        if (n-- == 0)
                        {
                            pick = i;
                            break;
                        }
            }
            else
            {
                auto roll = uniform(0, total, rng);
                foreach (i; 0 .. group.entries.length)
                    if (group.maxCounts[i] == 0 || used[i] < group.maxCounts[i])
                    {
                        if (roll < group.chances[i])
                        {
                            pick = i;
                            break;
                        }
                        roll -= group.chances[i];
                    }
            }
            assigned[guid] = group.entries[pick];
            ++used[pick];
        }
    }

    /// Whether a spawn is up: in no group, or chosen.
    bool spawns(uint type, uint guid) const
    {
        return guid !in groupOf[type] || (guid in active[type]) !is null;
    }

    /// An entry for a member without one: by the entries' chances, or evenly; 0 if the group has none.
    uint entryFor(uint guid, ref Random rng) const
    {
        import std.random : uniform;

        if (const entry = guid in assigned)
            return *entry;
        foreach (type; 0 .. 2)
            if (const id = guid in groupOf[type])
            {
                const group = groups[*id];
                if (group.entries.length == 0)
                    return 0;
                uint total;
                foreach (chance; group.chances)
                    total += chance;
                if (total == 0)
                    return group.entries[uniform(0, group.entries.length, rng)];
                auto roll = uniform(0, total, rng);
                foreach (i, chance; group.chances)
                {
                    if (roll < chance)
                        return group.entries[i];
                    roll -= chance;
                }
                return group.entries[$ - 1];
            }
        return 0;
    }
}

unittest
{
    auto groups = new SpawnGroups;
    groups.add(1, 0, 1);
    groups.add(2, 0, 0, 200);
    groups.add(3, 1, 0, 0, 100);
    groups.addSpawn(3, 27);
    foreach (guid; [5u, 6, 7])
        groups.addSpawn(1, guid);
    groups.addSpawn(2, 9);
    groups.addEntry(1, 100, 0);
    groups.addEntry(1, 101, 0);
    auto rng = Random(3);
    groups.choose(rng);
    assert(groups.spawns(0, 5) + groups.spawns(0, 6) + groups.spawns(0, 7) == 1, "MaxCount 1");
    assert(groups.spawns(0, 9) && groups.condition(0, 9).expression == 200);
    assert(groups.spawns(0, 42) && groups.spawns(1, 5));
    assert(groups.spawns(1, 27) && groups.condition(1, 27).condition == 100);
    const entry = groups.entryFor(5, rng);

    // `MinCount` and `MaxCount`: one Lady Anacondra and three Druids of the Fang among four spots.
    {
        auto fang = new SpawnGroups;
        fang.add(4300001, 0, 0);
        foreach (guid; [1u, 2, 3, 4])
            fang.addSpawn(4300001, guid);
        fang.addEntry(4300001, 3671, 0, 1, 1);
        fang.addEntry(4300001, 3840, 0, 3, 3);
        foreach (seed; 0 .. 20)
        {
            auto r = Random(seed);
            fang.choose(r);
            uint ladies;
            foreach (guid; [1u, 2, 3, 4])
                ladies += fang.entryFor(guid, r) == 3671;
            assert(ladies == 1, "one Anacondra");
        }
    }
    assert(entry == 100 || entry == 101);
}

// Every loot store exists from the start (the loader fills them; a missing one would crash it).
unittest
{
    import dmangos.world.character.loot : LootStore;

    auto data = new WorldData;
    static foreach (member; __traits(allMembers, typeof(data.loot)))
        static if (is(typeof(__traits(getMember, data.loot, member)) == LootStore))
            assert(__traits(getMember, data.loot, member) !is null, "the " ~ member ~ " loot store");
}

unittest
{
    import dmangos.world.data.clientdata : EnchantmentConditionEntry;

    static uint[4] gems(uint meta, uint red, uint yellow, uint blue) { return [meta, red, yellow, blue]; }
    // "Requires at least 2 Blue gems" (5: at least, 4: blue, 2)
    EnchantmentConditionEntry twoBlue;
    twoBlue.color[0] = 4;
    twoBlue.comparator[0] = 5;
    twoBlue.value[0] = 2;
    assert(WorldData.conditionMet(twoBlue, gems(1, 0, 0, 2)) && !WorldData.conditionMet(twoBlue, gems(1, 3, 3, 1)));
    // "Requires more Red gems than Blue gems" (3: more than, 2: red, compared with 4: blue)
    EnchantmentConditionEntry redOverBlue;
    redOverBlue.color[0] = 2;
    redOverBlue.comparator[0] = 3;
    redOverBlue.compareColor[0] = 4;
    assert(WorldData.conditionMet(redOverBlue, gems(0, 2, 0, 1)) && !WorldData.conditionMet(redOverBlue, gems(0, 1, 0, 1)));
    const EnchantmentConditionEntry none;
    assert(WorldData.conditionMet(none, gems(0, 0, 0, 0)), "no rules: always met");
}
