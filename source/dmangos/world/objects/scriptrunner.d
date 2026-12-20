/**
 * What runs game objects' scripts (`WorldContext.objectScripts`): a use, a signal, or a quest taken or turned in at
 * one; its arrival in the world (`Spawned`); the scripts still busy, ticked each update; and `GoHost`, through which
 * a script acts on its object and the world.
 */
module dmangos.world.objects.scriptrunner;

import std.typecons : Flag, No, Yes;

import dmangos.world.objects.gameobject : GameObject, GameObjectSpawn, GameObjectTemplate, GameObjectType, GoLootState;
import dmangos.world.objects.movement : Position;
import dmangos.world.events.wareffort : WarEffort, WarEffortHost;
import dmangos.protocol.opcodes : ChatType, Language, Opcode;
import dmangos.world.core.map : Map;
import dmangos.world.spells.difficulty : hasScriptAura;
import dmangos.world.creatures.npcdata : BroadcastText;
import dmangos.scripting.api : ActionResult, EntityRef, GameObjectHost, Location, MenuOption, QuestProgress, Waypoint;
import dmangos.scripting.rulebook : RuleBook;
import dmangos.world.core.context : WorldContext;
import dmangos.world.core.map : GameObjectOnMap;
import dmangos.world.core.scriptworld : ScriptWorld;

/// See the module documentation.
final class ObjectScripts
{
    private ScriptWorld scripting; /// the world context's role (docs/ARCHITECTURE.md, "Dependencies")
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    private WorldEnvironment env; /// what it runs on (docs/ARCHITECTURE.md, "Dependencies")

    import dmangos.world.character : PlayerDirectory;
    private PlayerDirectory players; /// the players, here and on other nodes
    private WorldContext context;
    import dmangos.cluster.services : ServiceHost;
    private ServiceHost services; /// the services this node hosts and calls

    /// Places a temporary object for a game object's script. The world supplies its summon service.
    GameObject delegate(Map, uint, Location, uint) summonObjectAt;

    /// The stage of the elemental invasion that owns the object's spawn.
    ubyte delegate(uint) eventStage;

    this(WorldContext world, ServiceHost services)
    {
        this.scripting = world;
        this.env = world;
        this.context = world;
        this.services = services;
        this.players = world;
    }

    /// A game object's use, for its script: the object's script hears of `player` using it; true if
    /// it handled the use (the usual use does not follow).
    bool gameObjectUsed(GameObject go, Map map, ulong player, uint castItem = 0, uint spell = 0)
    {
        import dmangos.scripting.api : GameObjectContext, ObjectUsed;

        if (go.instanceId) // the copy's script hears of it first
            if (auto script = go.instanceId in context.instanceScripts)
            {
                import dmangos.scripting.api : ObjectUsedHere;

                if (script.raise(ObjectUsedHere(EntityRef(go.guid), EntityRef(player))))
                    return true;
            }
        if (!go.behaviour)
            return false;
        goHost.go = go;
        goHost.map = map;
        auto script = GameObjectContext(goHost);
        context.scripts.raise(go.behaviour, script, ObjectUsed(EntityRef(player), castItem, spell));
        goHost.go = null;
        goHost.map = null;
        noteTickingObject(go, map);
        return script.consumed;
    }

    /// A `Signal` for the script of the game object `to`, if it is on `map` and has one.
    ActionResult signalObject(Map map, EntityRef from, EntityRef to, uint id, int value)
    {
        auto go = cast(GameObject) map.findObject(to.guid);
        return go !is null && gameObjectSignalled(go, map, from, id, value) ? ActionResult.ok : ActionResult.notHere;
    }

    /// A `Signal` for game object `go`'s script (from its dungeon's script); false if it has none.
    bool gameObjectSignalled(GameObject go, Map map, EntityRef from, uint id, int value)
    {
        import dmangos.scripting.api : GameObjectContext, Signal;

        if (!go.behaviour)
            return false;
        // A signal may come while another object's script runs (it signalled its dungeon): theirs is kept.
        auto before = goHost.go, beforeMap = goHost.map;
        goHost.go = go;
        goHost.map = map;
        auto script = GameObjectContext(goHost);
        context.scripts.raise(go.behaviour, script, Signal(from, id, value));
        goHost.go = before;
        goHost.map = beforeMap;
        noteTickingObject(go, map);
        return true;
    }


    package(dmangos.world) bool[GameObjectOnMap] tickingObjects;
    package(dmangos.world) GameObjectArrival[] objectArrivals; // scripted game objects put in the world, for `Spawned`

    package(dmangos.world) static struct GameObjectArrival
    {
        GameObject go;
        Map map;
    }

    /// Raises `event` for game object `go`'s script on `map`; whether the script consumed it.
    package bool raiseObject(E)(GameObject go, Map map, const E event)
    {
        import dmangos.scripting.api : GameObjectContext;

        if (!go.behaviour || !context.scripts.handles!E(go.behaviour))
            return false;
        // Another object's script may be running (it signalled, it summoned): theirs is kept.
        auto before = goHost.go, beforeMap = goHost.map;
        goHost.go = go;
        goHost.map = map;
        auto script = GameObjectContext(goHost);
        context.scripts.raise(go.behaviour, script, event);
        goHost.go = before;
        goHost.map = beforeMap;
        noteTickingObject(go, map);
        return script.consumed;
    }

    /// A game object's script with steps pending ticks from now on.
    package(dmangos.world) void noteTickingObject(GameObject go, Map map)
    {
        if (go.behaviour && context.scripts.busy(go.behaviour))
            tickingObjects[GameObjectOnMap(map, go.guid)] = true;
    }

    /// A player accepted quest `quest` from game object `go`: its script hears of it.
    void gameObjectQuestAccepted(GameObject go, Map map, EntityRef player, uint quest)
    {
        import dmangos.scripting.api : QuestAccepted;

        raiseObject(go, map, QuestAccepted(player, quest));
    }

    /// A player was rewarded for quest `quest` by game object `go` (the Scarab Gong): its script hears of it.
    void gameObjectQuestRewarded(GameObject go, Map map, EntityRef player, uint quest)
    {
        import dmangos.scripting.api : QuestRewarded;

        raiseObject(go, map, QuestRewarded(player, quest));
    }

    /// The scripted game objects put in the world since the last tick hear `Spawned` (once their cell has
    /// loaded: what is near them is there), and those with steps pending tick `ms` on.
    package(dmangos.world) void gameObjectScriptsTick(int ms)
    {
        import dmangos.scripting.api : GameObjectContext, Spawned;

        if (objectArrivals.length)
        {
            auto arrived = objectArrivals;
            objectArrivals = null;
            foreach (a; arrived)
                if (a.map.findObject(a.go.guid) is a.go)
                    raiseObject(a.go, a.map, Spawned());
        }
        if (!tickingObjects.length)
            return;
        foreach (key, _; tickingObjects.dup)
        {
            auto map = key.map;
            auto go = cast(GameObject) map.findObject(key.guid);
            if (go is null || !go.behaviour || !context.scripts.busy(go.behaviour))
            {
                tickingObjects.remove(key);
                continue;
            }
            auto before = goHost.go, beforeMap = goHost.map;
            goHost.go = go;
            goHost.map = map;
            auto script = GameObjectContext(goHost);
            context.scripts.tick(go.behaviour, script, ms);
            goHost.go = before;
            goHost.map = beforeMap;
            if (!context.scripts.busy(go.behaviour))
                tickingObjects.remove(key);
        }
    }

    package final class GoHost : GameObjectHost
    {
        GameObject go;
        Map map;

        EntityRef hostSelf()
        {
            return EntityRef(go.guid);
        }

        void hostPulseTrap()
        {
            hostAuraAround(go.template_.trap.spell);
        }

        void hostAuraAround(uint spellId)
        {
            import dmangos.world.spells.auras : makeAura;
            import dmangos.world.spells.casting : duration, effectValue, radius;
            import dmangos.world.spells.ids : SpellEffect;

            const spell = env.worldData.spells.spell(spellId);
            if (spell is null)
                return;
            // Suppression Aura targets enemies around its caster's location. The device is the
            // source of the debuff, so players must not cast the area effect on one another.
            const level = spell.spellLevel;
            const lasts = duration(*spell, env.clientData, level);
            int[3] amounts;
            float range = 0;
            foreach (i; 0 .. spell.effect.length)
                if (spell.effect[i] == SpellEffect.applyAura)
                {
                    amounts[i] = effectValue(*spell, i, level, 0);
                    const effectRadius = radius(*spell, i, env.clientData);
                    if (range < effectRadius)
                        range = effectRadius;
                }
            if (range <= 0)
                return;
            foreach (who; map.near(go.position, range))
                if (auto session = context.trapTarget(go, who))
                    session.auras.add(makeAura(spell, go.guid, level, lasts, No.positive, amounts));
        }

        void hostMaintainAuraAround(bool active)
        {
            import dmangos.world.objects.gameobject : GameObjectType;
            import dmangos.world.spells.auras : makeAura;
            import dmangos.world.spells.casting : effectValue;

            if (go.type != GameObjectType.auraGenerator)
                return;
            const data = go.template_.data;
            const spell = env.worldData.spells.spell(cast(uint) data[2]);
            if (spell is null || data[1] <= 0)
                return;
            const rangeSquared = cast(float) data[1] ^^ 2;
            int[3] amounts;
            foreach (i; 0 .. amounts.length)
                amounts[i] = effectValue(*spell, i, spell.spellLevel, 0);

            // A lease covers a missed pulse or a player leaving the instance. Its displayed duration is indefinite.
            enum lease = 2_500;
            foreach (who; map.playersNow())
            {
                if (who.state is null)
                    continue;
                auto player = map.unit(who.state.guid).session;
                if (player is null)
                    continue;
                auto held = player.state.auras.find(spell.id, go.guid);
                const inRange = active && player.state.alive && player.state.position.distanceSq(go.position) < rangeSquared;
                if (!inRange)
                {
                    if (held !is null)
                        player.auras.removeAura(held);
                }
                else if (held !is null)
                    held.duration = lease;
                else
                {
                    auto aura = makeAura(spell, go.guid, spell.spellLevel, -1, Yes.positive, amounts);
                    aura.duration = lease;
                    player.auras.add(aura);
                }
            }
        }

        void hostDoor(bool open)
        {
            go.setDoorOpen(open);
            map.flushGameObject(go);
        }

        void hostSignalDungeon(uint id, int value)
        {
            if (go.instanceId)
                scripting.signalDungeon(go.instanceId, EntityRef(go.guid), id, value);
            else // its continent's script
                scripting.signalWorld(map.id, EntityRef(go.guid), id, value);
        }

        void hostLog(string text)
        {
            import dmangos.log : info;

            info!"script %s (%s %s): %s"(context.scripts.nameOf(go.behaviour), go.template_.name, go.spawn.guid, text);
        }


        int hostAskDungeon(uint id)
        {
            return go.instanceId ? scripting.askDungeon(go.instanceId, EntityRef(go.guid), id)
                : scripting.askWorld(map.id, EntityRef(go.guid), id); // its continent's
        }


        void hostCustomAnim()
        {
            import dmangos.protocol.gameobject : gameObjectAnimation;
            import dmangos.protocol.opcodes : Opcode;

            map.sendToObservers(go.guid, gameObjectAnimation(go.guid, 0));
        }

        void hostPlaySound(uint sound, bool music)
        {
            import dmangos.bytes : ByteWriter;
            import dmangos.protocol.opcodes : Opcode;

            import dmangos.protocol.worldstate : playMusic, playSound;

            map.sendToObservers(go.guid, music ? playMusic(sound) : playSound(sound));
        }

        ActionResult hostMoveCreature(EntityRef creature, Location at, uint point, bool run)
        {
            auto c = map.creatureAt(creature.guid);
            if (c is null || c.ai is null || !c.alive)
                return ActionResult.notHere;
            if (c.ai.inCombat)
                return ActionResult.notAllowed;
            c.ai.hostMoveTo(at, point, run);
            map.wake(c.guid);
            return ActionResult.ok;
        }

        ActionResult hostObjectAttack(EntityRef creature, EntityRef victim)
        {
            auto c = map.creatureAt(creature.guid);
            auto target = map.unit(victim.guid);
            if (c is null || c.ai is null || !c.alive || !target || !target.alive)
                return ActionResult.notHere;
            if (c.ai.inCombat)
                return ActionResult.notAllowed;
            c.ai.attackedBy(target);
            map.wake(c.guid);
            return ActionResult.ok;
        }

        ActionResult hostObjectEmote(EntityRef creature, uint emote)
        {
            auto c = map.creatureAt(creature.guid);
            if (c is null || c.ai is null || !c.alive)
                return ActionResult.notHere;
            c.ai.scriptEmote(emote);
            return ActionResult.ok;
        }

        ActionResult hostSendHome(EntityRef creature)
        {
            auto c = map.creatureAt(creature.guid);
            if (c is null || c.ai is null || !c.alive)
                return ActionResult.notHere;
            if (c.ai.inCombat)
                return ActionResult.notAllowed;
            context.sendCreatureHome(map, c);
            return ActionResult.ok;
        }

        bool hostHasItem(EntityRef player, uint item)
        {
            auto session = players.onlinePlayer(player.guid);
            return session !is null && session.state !is null && session.state.inventory.count(item, false) > 0;
        }

        bool hostHasAura(EntityRef who, uint spell)
        {
            return map.unit(who.guid).hasScriptAura(spell);
        }

        uint hostRandom(uint below)
        {
            import std.random : uniform;

            return below == 0 ? 0 : uniform(0, below);
        }

        uint hostMinuteOfDay() { return hostSecondOfDay() / 60; }

        uint hostSecondOfDay()
        {
            import std.datetime.systime : SysTime;
            import std.datetime.timezone : LocalTime;

            const now = SysTime.fromUnixTime(env.unixTime, LocalTime());
            return now.hour * 3600 + now.minute * 60 + now.second;
        }

        uint hostAreaId()
        {
            auto t = context.terrain(map.id);
            const p = go.position;
            return t is null || !t.knows(p.x, p.y) ? 0 : t.zoneAndArea(p.x, p.y, p.z)[1];
        }

        // The war effort:

        uint hostWarEffortPhase()
        {
            return context.warEffortHere.warEffort.phase;
        }

        void hostWarEffortGong(EntityRef player)
        {
            import dmangos.log : info;
            import dmangos.world.events.wareffort : WarEffortGong, WarEffortGongReply;

            const who = player.guid;
            services.call!(WarEffortHost.gong)(WarEffortGong(who), (WarEffortGongReply r) {
                if (r.warBegan)
                    info!"the war effort: player %s rang the Scarab Gong; the ten-hour war begins"(who & 0xFFFF_FFFF);
            });
        }

        void hostArtKit(uint kit)
        {
            import dmangos.protocol.updatefields : GAMEOBJECT_ARTKIT;

            go.values.set!GAMEOBJECT_ARTKIT(kit);
            map.flushGameObject(go);
        }

        bool hostGameEventActive(uint id, bool holiday)
        {
            if (env.worldData.npcs is null)
                return false;
            const conditions = env.worldData.npcs.conditions;
            auto active = holiday ? conditions.holidayActive : conditions.eventActive;
            return active !is null && active(id);
        }

        RuleBook hostObjectRules() { return env.worldData.creatureRules; }

        void hostPlayMusicBySide(uint alliance, uint horde)
        {
            import dmangos.protocol.worldstate : playMusic;

            enum float hearing = 100; // (as far as players see it)
            const p = go.position;
            foreach (who; map.playersNow())
            {
                if (who.state is null || who.state.position.distanceSq(p) > hearing * hearing)
                    continue;
                bool hordeRace;
                switch (who.state.race) // orc, undead, tauren, troll, blood elf
                {
                case 2, 5, 6, 8, 10: hordeRace = true; break;
                default: break;
                }
                who.deliver(playMusic(hordeRace ? horde : alliance));
            }
        }

        void hostUsedUp()
        {
            if (map.gameObjectAt(go.guid) is go)
                map.gameObjectUsedUp(go);
        }

        ActionResult hostZoneNotice(uint text)
        {
            import dmangos.protocol.chat : chatPacket;

            const said = env.worldData.npcs.broadcastTexts.get(text, BroadcastText.init);
            auto t = context.terrain(map.id);
            const p = go.position;
            if (said.maleText.length == 0 && said.femaleText.length == 0)
                return ActionResult.failed;
            if (t is null || !t.knows(p.x, p.y))
                return ActionResult.notHere;
            const zone = t.zoneAndArea(p.x, p.y, p.z)[0];
            const message = chatPacket(ChatType.CHAT_MSG_BG_SYSTEM_NEUTRAL, Language.LANG_UNIVERSAL, 0, said.text(false));
            foreach (player; players.onlinePlayers) // those this node simulates (a zone across nodes: each node's own)
                if (player.state !is null && player.state.mapId == map.id
                        && player.state.zone == zone)
                    player.deliver(message);
            return ActionResult.ok;
        }


        QuestProgress hostQuestStatus(EntityRef player, uint quest)
        {
            if (auto who = map.unit(player.guid))
                return who.questStatusOf(quest);
            return QuestProgress.none;
        }

        void hostQuestEvent(EntityRef player, uint quest)
        {
            if (auto who = map.unit(player.guid))
                who.questEventHappened(quest);
        }

        EntityRef hostObjectNearby(uint entry, float range)
        {
            return EntityRef(nearestGameObject(map, go.position, entry, range, go.guid));
        }

        ActionResult hostObjectOpen(EntityRef object, bool open)
        {
            auto other = cast(GameObject) map.findObject(object.guid);
            if (other is null)
                return ActionResult.notHere;
            other.setDoorOpen(open);
            map.flushGameObject(other);
            return ActionResult.ok;
        }

        ActionResult hostObjectFlags(EntityRef object, uint flags, bool set)
        {
            import dmangos.protocol.updatefields : GAMEOBJECT_FLAGS;

            auto other = cast(GameObject) map.findObject(object.guid);
            if (other is null)
                return ActionResult.notHere;
            const now = other.values.get!GAMEOBJECT_FLAGS;
            other.values.set!GAMEOBJECT_FLAGS(set ? now | flags : now & ~flags);
            map.flushGameObject(other);
            return ActionResult.ok;
        }

        EntityRef hostCreatureNearby(uint entry, float range)
        {
            foreach (c; map.creaturesNear(go.position, range))
                if (c.spawn.entry == entry && c.alive)
                    return EntityRef(c.guid);
            return EntityRef.init;
        }

        EntityRef hostSummon(uint entry, Location at, uint despawnMs, EntityRef attack)
        {
            import dmangos.world.creatures.creature : TempSpawnType;

            auto summoned = context.summonCreature(map, entry, Position(at.x, at.y, at.z, at.orientation),
                despawnMs ? TempSpawnType.timedOutOfCombatOrDead : TempSpawnType.dead, despawnMs, go.guid);
            if (summoned is null)
                return EntityRef.init;
            if (attack)
                if (auto victim = map.unit(attack.guid))
                    summoned.ai.attackedBy(victim);
            return EntityRef(summoned.guid);
        }

        EntityRef hostSummonObject(uint entry, Location at, uint despawnSeconds)
        {
            if (summonObjectAt !is null)
                if (auto summoned = summonObjectAt(map, entry, at, despawnSeconds))
                    return EntityRef(summoned.guid);
            return EntityRef.init;
        }

        ActionResult hostSayAs(EntityRef speaker, uint text, EntityRef target)
        {
            if (context.broadcastText(text) is null)
                return ActionResult.failed;
            auto c = map.creatureAt(speaker.guid);
            if (c is null || c.ai is null)
                return ActionResult.notHere;
            c.ai.sayFor(text, target.guid);
            return ActionResult.ok;
        }

        void hostSendGossip(EntityRef player, uint textId, const(MenuOption)[] options)
        {
            if (auto who = map.unit(player.guid))
                who.showScriptGossip(go.guid, textId, options, withQuests: false);
        }

        void hostKillCredit(EntityRef player, uint entry)
        {
            if (auto who = map.unit(player.guid))
                who.killCreditFrom(entry, go.guid);
        }


        Location hostObjectLocation()
        {
            const p = go.position;
            return Location(p.x, p.y, p.z, p.orientation);
        }

        ActionResult hostObjectSignal(EntityRef to, uint id, int value)
        {
            return scripting.signalCreature(map, EntityRef(go.guid), to, id, value);
        }

        size_t hostObjectCreaturesNear(uint entry, float range, EntityRef[] found)
        {
            return nearbyCreatures(entry, range, found, ownSummons: false);
        }

        size_t hostObjectSummonsNear(uint entry, float range, EntityRef[] found)
        {
            return nearbyCreatures(entry, range, found, ownSummons: true);
        }

        private size_t nearbyCreatures(uint entry, float range, EntityRef[] found, bool ownSummons)
        {
            size_t n;
            foreach (c; map.creaturesNear(go.position, range))
                if (n < found.length && c.spawn.entry == entry && c.alive && (!ownSummons || c.summon.summoner == go.guid))
                    found[n++] = EntityRef(c.guid);
            return n;
        }

        ubyte hostGameEventStage()
        {
            return eventStage is null ? 0 : eventStage(go.spawn.guid);
        }

        ActionResult hostObjectCast(EntityRef caster, uint spell, EntityRef target)
        {
            return hostObjectCastAs(caster, spell, target, triggered: true);
        }

        ActionResult hostObjectCastAs(EntityRef caster, uint spell, EntityRef target, bool triggered)
        {
            import dmangos.world.spells.casting : SpellCastResult, SpellTargets, TargetFlags;

            if (auto creature = map.creatureAt(caster.guid))
                return creature.ai.castFor(spell, target.guid, triggered ? Yes.triggered : No.triggered);
            auto session = players.onlinePlayer(caster.guid);
            if (session is null || session.state is null || session.currentMap !is map)
                return ActionResult.notHere;
            const info = env.worldData.spells.spell(spell);
            if (info is null)
                return ActionResult.failed;
            const self = !target || target.guid == caster.guid;
            const result = session.spells.castSpell(info, SpellTargets(self ? TargetFlags.self : TargetFlags.unit,
                self ? caster.guid : target.guid), triggered ? Yes.triggered : No.triggered, 0);
            return result == SpellCastResult.ok ? ActionResult.ok : ActionResult.notAllowed;
        }
    }

    /// The guid of the nearest game object of `entry` within `range` yards of `center` (not `except`); 0 if none.
    package(dmangos.world) static ulong nearestGameObject(Map map, Position center, uint entry, float range, ulong except = 0)
    {
        ulong best;
        float bestDistance = float.max;
        foreach (o; map.objectsNear(center, range))
            if (auto g = cast(GameObject) o)
                if (g.template_.entry == entry && g.guid != except)
                {
                    const p = g.position;
                    const d = p.distanceSq(center);
                    if (d <= range * range && d < bestDistance)
                    {
                        bestDistance = d;
                        best = g.guid;
                    }
                }
        return best;
    }

    /// The guid of the nearest game object of `entry` within `range` yards of `center` on `map`; 0 if none.
    ulong gameObjectNear(Map map, Position center, uint entry, float range)
    {
        return map is null ? 0 : nearestGameObject(map, center, entry, range);
    }

    /// Uses game object `guid` on `map` as a door or button is used: open for its time.
    ActionResult useGameObject(Map map, ulong guid)
    {
        auto g = map is null ? null : cast(GameObject) map.findObject(guid);
        if (g is null)
            return ActionResult.notHere;
        g.useDoorOrButton(map);
        return ActionResult.ok;
    }

    package GoHost goHost_;
    package @property GoHost goHost()
    {
        if (goHost_ is null)
            goHost_ = new GoHost;
        return goHost_;
    }
}
