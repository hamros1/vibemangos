/**
 * What scripts ask of the world context: traps, texts, the script runtime and its lookups, signals, spawns that come
 * back; and the guilds and arena teams across the node, as other nodes tell of them.
 * Mixed into `WorldContext` (`dmangos.world.core.context`), whose imports it uses.
 */
module dmangos.world.core.contextscripts;

mixin template ContextScripts()
{
    // -----------------------------------------------------------------------
    // Traps; scripts' texts, the script runtime and its lookups; signals to creatures
    // -----------------------------------------------------------------------

    /// The traps players step near (`dmangos.world.objects.traps`).
    Traps traps;

    void trapSprung(Map map, Inhabitant who, GameObject trap) { traps.sprung(map, who, trap); } /// See `Traps`.
    package(dmangos.world) Character trapTarget(GameObject trap, Inhabitant who) { return traps.target(trap, who); } /// ditto
    package(dmangos.world) bool gameObjectTrapDisarmed(GameObject go, Map map, ulong player) /// ditto
    {
        return traps.disarmed(go, map, player);
    }

    /// A `script_texts` row, else a `broadcast_text` one (positive); null if there is none. Its sound (0: none).
    const(BroadcastText)* scriptText(int entry)
    {
        return entry > 0 && entry !in worldData.scriptTexts ? broadcastText(entry) : entry in worldData.scriptTexts;
    }

    /// ditto
    uint scriptTextSound(int entry)
    {
        return worldData.scriptTextSounds.get(entry, 0);
    }

    /// What a creature holding item `entry` shows (nothing for 0 or an unknown item).
    VirtualItem virtualItem(uint entry)
    {
        return virtualItemOf(entry, worldData.items, clientData_);
    }

    /// The server's scripts, and the script of spell `id` (no handle if none serves it).
    @property ScriptRuntime scriptRuntime()
    {
        return scripts;
    }

    /// The scripts of spells, area triggers, scripted events and items (`dmangos.world.data.scriptlookup`).
    ScriptLookup scriptLookup;

    ScriptHandle spellScript(uint id) { return scriptLookup.spellScript(id); } /// See `ScriptLookup`.
    ScriptHandle areaTriggerScript(uint id) { return scriptLookup.areaTriggerScript(id); } /// ditto
    ScriptHandle eventScript(uint id) { return scriptLookup.eventScript(id); } /// ditto
    ScriptHandle itemScript(uint entry) { return scriptLookup.itemScript(entry); } /// ditto

    /**
     * A `Signal` for creature `to` on `map`: its script here, or
     * (a replica here: another node simulates it) a `ScriptSignal` to that node.
     */
    ActionResult signalCreature(Map map, EntityRef from, EntityRef to, uint id, int value)
    {
        import dmangos.scripting.api : ActionResult;
        import dmangos.world.cluster.replication : Replica;

        if (map is null)
            return ActionResult.notHere;
        if (auto creature = map.creatureAt(to.guid))
        {
            creature.ai.signalled(from, id, value);
            return ActionResult.ok;
        }
        auto replica = cast(Replica) map.findObject(to.guid);
        if (replica is null || cluster.signalElsewhere is null)
            return objectScripts.signalObject(map, from, to, id, value);
        ScriptSignal m;
        m.to = to.guid;
        m.from = from.guid;
        m.map = map.id;
        m.instance = map.instanceId;
        m.id = id;
        m.value = value;
        m.origin = nodeId;
        m.sequence = ++signalSequence;
        cluster.signalElsewhere(replica.owner, m);
        return ActionResult.ok;
    }

    // -----------------------------------------------------------------------
    // Guilds and arena teams across the node; script signals, and what creatures' scripts ask of the world
    // -----------------------------------------------------------------------

    import dmangos.world.social.guildmutation : GuildWriter;

    /// On a cluster member, guild changes made one at a time across the cluster (`GuildWriter`).
    GuildWriter guildWriter;
    /// 2.4.3: rated arena results applied to this realm's teams.
    ArenaResults arenaResults;

    /// A guild's packet for its members online here whose rank has `right` (0: all).
    void guildToMembersHere(uint guild, Opcode opcode, const(ubyte)[] body_, uint right)
    {
        auto g = guilds.find(guild);
        Character[] recipients;
        foreach (session; onlinePlayers)
            if (session.state !is null)
            {
                const low = cast(uint) session.state.guid;
                auto m = g is null ? null : g.member(low);
                if (m is null && opcode != Opcode.SMSG_GUILD_EVENT)
                    continue;
                if (m is null && guilds.of(low) !is null)
                    continue;
                if (m is null && session.guildOfField != guild)
                    continue; // a disbanded guild's last word: to those who were in it
                if (right && m !is null && !g.hasRight(m.rank, cast(GuildRight) right))
                    continue;
                if (guildWriter.active)
                    recipients ~= session;
                else
                    session.deliver(opcode, body_);
            }
        if (recipients.length)
            guildWriter.after({
                foreach (session; recipients)
                    session.deliver(opcode, body_);
            });
    }

    /// The guild fields of every player here, from their guilds now.
    void guildFieldsHere()
    {
        foreach (session; onlinePlayers)
            if (session.state !is null)
                session.guild.refreshGuildFields();
    }

    /// Another node changed guild `id`: read again (gone if it is gone), its members' fields here updated.
    void guildReloaded(uint id, bool arenaTeam = false)
    {
        if (arenaTeam)
            return arenaTeamReloaded(id);
        auto record = database.loadGuild(id);
        guilds.replace(id, record.isNull ? null : new Guild(record.get));
        guildFieldsHere();
    }

    /// 2.4.3: another node changed arena team `id`: read again (gone if it is gone), its members' fields here updated.
    private void arenaTeamReloaded(uint id)
    {
        import dmangos.world.social.arenateam : ArenaTeam;

        auto record = database.loadArenaTeam(id);
        guilds.arenaTeams.replace(id, record.isNull ? null : new ArenaTeam(record.get));
        guildFieldsHere();
    }

    /// An invitation from another node for a player here.
    void guildInvitationArrived(ulong target, uint guild, ulong inviter, string inviterName, string guildName,
        bool arenaTeam = false)
    {
        if (auto session = onlinePlayer(target))
            if (session.state !is null)
            {
                if (arenaTeam)
                    session.arenaTeams.invite(guild, inviter, inviterName, guildName);
                else
                    session.guild.invite(guild, inviter, inviterName, guildName);
            }
    }

    private ulong signalSequence; // set at start-up above anything an earlier run of this node sent
    private SignalsSeen[ushort] signalsSeen; // node -> the sequences applied from it

    /// A script's signal from another node (`ScriptSignal`): applied once (a resent one is dropped),
    /// passed on if its creature has moved on again.
    void scriptSignalArrived(const ref ScriptSignal m)
    {
        import dmangos.scripting.api : EntityRef;
        import dmangos.world.cluster.replication : Replica;

        if (!signalsSeen.require(m.origin, SignalsSeen.init).first(m.sequence))
            return;
        auto map = existingMap(m.map, m.instance);
        if (map is null)
            return;
        if (auto creature = map.creatureAt(m.to))
            return creature.ai.signalled(EntityRef(m.from), m.id, m.value);
        if (auto replica = cast(Replica) map.findObject(m.to))
            if (m.hops < 3 && cluster.signalElsewhere !is null && replica.owner != nodeId)
            {
                ScriptSignal next = m;
                ++next.hops;
                cluster.signalElsewhere(replica.owner, next);
            }
    }

    /// The escort path (`script_waypoint`) of creature `entry`; empty if it has none.
    const(Waypoint)[] escortPath(uint entry)
    {
        return worldData.escortPaths.get(entry, null);
    }

    /// Spell list `id`'s spells (`creature_spell_list`); empty if none.
    const(SpellListEntry)[] spellList(uint id)
    {
        return worldData.creatureSpellLists.get(id, null);
    }

    /// A model of creature `entry` (its template's first); 0 if none.
    uint displayOf(uint entry)
    {
        if (const t = entry in worldData.creatureTemplates)
            foreach (model; t.modelIds)
                if (model)
                    return model;
        return 0;
    }

    /// The game object of the first spawn of `entry` on `map` (one not there by default) put
    /// in the world for `seconds` (0: for good); false if the map has no spawn of it.
    private bool respawnObjectOfEntry(Map map, uint entry, uint seconds)
    {
        foreach (ref spawn; worldData.gameObjectSpawns)
            if (spawn.entry == entry && spawn.map == map.id)
            {
                dbScripts.scriptSpawnGameObject(map, spawn.guid, null, seconds);
                return true;
            }
        return false;
    }

    /// See `Summons.summonWildGameObject`.
    GameObject summonWildGameObject(Map map, uint entry, Position at, uint seconds)
    {
        return summons.summonWildGameObject(map, entry, at, seconds);
    }

    /// See `Summons.summonCreatureTrap`.
    GameObject summonCreatureTrap(Map map, Creature owner, uint entry, Position at, uint seconds)
    {
        return summons.summonCreatureTrap(map, owner, entry, at, seconds);
    }

    /// The answer of dungeon copy `instance`'s script to question `id` from `from` (0: none).
    int askDungeon(uint instance, EntityRef from, uint id) { return answerOf(instance in instanceScripts, from, id); }
    /// ditto, of continent `map`'s script (0: none here).
    int askWorld(uint map, EntityRef from, uint id) { return answerOf(map in worldScripts, from, id); }
    private static int answerOf(InstanceScript* script, EntityRef from, uint id)
    {
        return script is null ? 0 : (*script).ask(from, id);
    }

    /// `creature`, not fighting, goes back to its spawn point and then moves as it does by itself.
    void sendCreatureHome(Map map, Creature c)
    {
        import dmangos.vmap.math : Vector3;
        import dmangos.world.creatures.motion : PointMovement, selectMovement;

        // Back to its spawn point, walking, and then as it moves by itself (`MoveTargetedHome`).
        const home = c.spawn;
        c.generator = new PointMovement(Vector3(home.x, home.y, home.z), home.orientation, walk: true,
            selectMovement(c, worldData.waypoints));
        c.generator.initialize(c, map);
        map.wake(c.guid);
    }

    /// A `Signal` for the script of continent `map` (nothing if it has none here).
    void signalWorld(uint map, EntityRef from, uint id, int value)
    {
        import dmangos.scripting.api : Signal;

        if (auto script = map in worldScripts)
            script.raise(Signal(from, id, value));
    }

    /// A `Signal` from `from` for the script of the continent `map` is (nothing in a dungeon, or without one).
    void signalWorldMap(Map map, EntityRef from, uint id, int value)
    {
        if (map !is null)
            if (map.instanceId == 0)
                signalWorld(map.id, from, id, value);
    }

    /// The creature entries `spell_script_target` gives spell `spell` (type 1); empty if none.
    const(uint)[] spellScriptTargets(uint spell, size_t effect = size_t.max)
    {
        const entries = worldData.spellScriptTargets.get(spell, null);
        if (effect >= 3 || spell !in worldData.spellScriptTargetMasks)
            return entries;
        uint[] allowed;
        foreach (entry; entries)
            if (!(scriptTargetExclusions(spell, entry) & (1u << effect)))
                allowed ~= entry;
        return allowed;
    }

    uint scriptTargetExclusions(uint spell, uint entry) const
    {
        if (const mask = spell in worldData.spellScriptTargetMasks)
            return (*mask).get(entry, 0);
        return 0;
    }

    /// Whether the player `player` (a pet's owner for a pet) meets condition `id` (`conditions`); false if the
    /// player is not online here.
    bool conditionMet(uint id, ulong player)
    {
        auto c = onlinePlayer(player);
        if (c is null || c.state is null)
            return false;
        return c.npcs.conditionMet(id);
    }

    /// The zone and area at `at` on map `map`; zeros where the terrain is not known.
    uint[2] zoneAndAreaAt(uint map, Position at)
    {
        auto t = terrain(map);
        return t is null || !t.knows(at.x, at.y) ? [0u, 0u] : t.zoneAndArea(at.x, at.y, at.z);
    }

    /// A creature's base damage at `level` for its class (`creature_template_classlevelstats`); 0 if none.
    float creatureBaseDamage(uint level, uint unitClass)
    {
        import dmangos.world.creatures.creature : classStatsKey;

        const stats = classStatsKey(level, unitClass) in worldData.creatureClassStats;
        return stats is null ? 0 : stats.baseDamage;
    }

    /// The waypoint path a creature of `entry` (spawn `guid`) walks by default; none if it has none.
    const(imported!"dmangos.world.creatures.motion".WaypointNode)[] creaturePath(uint entry, uint guid, uint pathId = 0)
    {
        return worldData.waypoints is null ? null : worldData.waypoints.pathFor(entry, guid, pathId, fromTable: false);
    }

    /// `defender`'s zone is under attack by `attacker` (a player, or a pet): the players of the other side
    /// on this node are told (`SMSG_ZONE_UNDER_ATTACK`; the client writes it in its defense channel).
    void zoneUnderAttack(Map map, Creature defender, ulong attacker)
    {
        import dmangos.bytes : ByteWriter;
        import dmangos.world.combat.unit : UnitKind;

        if (map is null)
            return;
        auto unit = map.unit(attacker);
        Character session;
        if (unit.kind == UnitKind.player)
            session = unit.session;
        else if (unit.kind == UnitKind.creature && unit.creature.petOwner)
            session = onlinePlayer(unit.creature.petOwner);
        if (session is null || session.state is null)
            return;
        auto t = terrain(map.id);
        const p = defender.position;
        if (t is null || !t.knows(p.x, p.y))
            return;
        const zone = t.zoneAndArea(p.x, p.y, p.z)[0];
        const enemies = clientData_.teamForRace(session.state.race);
        const attacked = imported!"dmangos.protocol.battleground".zoneUnderAttack(zone);
        foreach (other; online)
            if (auto c = cast(Character) other)
                if (c.state !is null && clientData_.teamForRace(c.state.race) != enemies)
                    c.deliver(attacked);
    }

    /// A `Signal` for the script of dungeon copy `instance` (nothing if it has none).
    void signalDungeon(uint instance, EntityRef from, uint id, int value)
    {
        import dmangos.scripting.api : Signal;

        if (auto script = instance in instanceScripts)
            script.raise(Signal(from, id, value));
    }

    /// A creature of dungeon copy `instance` began fighting `enemy`, or (no enemy) gave its fight up:
    /// the copy's script hears of it (`CreatureEngaged`, `CreatureEvaded`).
    void dungeonFight(uint instance, EntityRef creature, EntityRef enemy)
    {
        import dmangos.scripting.api : CreatureEngaged, CreatureEvaded;

        if (auto script = instance in instanceScripts)
        {
            if (enemy)
                script.raise(CreatureEngaged(creature, enemy));
            else
                script.raise(CreatureEvaded(creature));
        }
    }

    /// Scripted event `event` (a spell's `SEND_EVENT`, a goober's event) happens on `map`, `source` using
    /// `target`: the dungeon copy's script hears of it, then (unless it consumed it) the event's database script runs.
    void scriptedEvent(uint event, Map map, ulong source, ulong target)
    {
        import dmangos.scripting.api : EntityRef, EventHappened;
        import dmangos.world.creatures.dbscripts : DbScriptType;

        if (map is null || event == 0)
            return;
        if (map.instanceId && battlegroundOfMap(map.id)) // a battleground's objective: its rules
            if (auto copy = battlegrounds.find(map.instanceId))
            {
                import dmangos.world.combat.unit : combatRelations;

                auto who = map.unit(source);
                const player = who.kind == UnitKind.none ? 0 : combatRelations(who, clientData).controller;
                if (copy.rules.eventHappened(copy, event, player ? player : source, target))
                    return;
            }
        // Its own script (`@scriptedEvent`), around the player who started it (or its creature's owner) or its target.
        if (const handle = eventScript(event))
        {
            auto player = onlinePlayer(map.creatureAt(source) ? map.creatureAt(source).summon.summoner : source);
            if (player is null)
                player = onlinePlayer(target);
            if (player !is null && player.scriptHooks.eventScript(handle, event, source, target))
                return; // the script did what the event does
        }
        if (map.instanceId)
            if (auto script = map.instanceId in instanceScripts)
                if (script.raise(EventHappened(event, EntityRef(source), EntityRef(target))))
                    return; // the script did what the event does
        startScript(DbScriptType.event, event, map, source, target);
    }

    /// See `AreaTriggerContext.respawnObjectsNear` (a used-up object, or one not there by default).
    uint respawnObjectsNear(Map map, uint entry, Location near, float range, uint seconds)
    {
        return spawnDungeonObjects(map, entry, seconds, near, range > 0 ? range : 1);
    }

    /// See `InstanceContext.spawnObjects`: the game objects of `entry` on `map` (near a place) not in the world come.
    private uint spawnDungeonObjects(Map map, uint entry, uint despawnSeconds, Location near, float range)
    {
        import dmangos.world.objects : makeGuid, HighGuid;

        uint count;
        foreach (ref spawn; worldData.gameObjectSpawns)
            if (spawn.entry == entry && spawn.map == map.id
                && (range <= 0 || (spawn.x - near.x) ^^ 2 + (spawn.y - near.y) ^^ 2 + (spawn.z - near.z) ^^ 2 <= range * range)
                && map.findObject(makeGuid(HighGuid.gameObject, spawn.entry, spawn.guid)) is null)
            {
                dbScripts.scriptSpawnGameObject(map, spawn.guid, null, despawnSeconds);
                count += map.findObject(makeGuid(HighGuid.gameObject, spawn.entry, spawn.guid)) !is null;
            }
        return count;
    }

    /// Starts relay script `id` (`DbScriptType.relay`) on `map` (negative `id`: one of the relay group -`id`).
    void startRelay(int id, Map map, ulong source, ulong target)
    {
        import dmangos.world.creatures.dbscripts : DbScriptType;

        const relay = id < 0 ? worldData.dbScripts.randomRelay(-id) : id;
        if (relay)
            startScript(DbScriptType.relay, relay, map, source, target);
    }

    /// `.respawn`: the corpse goes now, and the creature comes back in a second.
    void respawnSoon(Creature corpse, Map map)
    {
        if (corpse.instanceId)
        {
            // In an instance: it comes back now, there.
            if (auto state = corpse.instanceId in dungeons.instances)
                state.dead.remove(corpse.spawn.guid);
            map.corpseExpired(corpse);
            if (auto back = creatureFactory.make(&corpse.spawn, 0, map.difficulty))
            {
                back.instanceId = corpse.instanceId;
                map.addObject(back);
            }
            return;
        }
        if (creaturePools.manages(corpse.spawn.guid))
            creaturePools.dead(corpse.spawn.guid, unixTime + 1, earlier: true);
        else
        {
            deadCreatures.respawnAt[corpse.spawn.guid] = unixTime + 1;
            database.saveCreatureRespawn(corpse.spawn.guid, deadCreatures.respawnAt[corpse.spawn.guid]);
        }
        map.corpseExpired(corpse);
    }
}
