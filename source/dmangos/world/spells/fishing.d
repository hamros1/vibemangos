/**
 * Fishing: the bobber an angler casts on the water, the fish that bites, and the catch when the angler clicks the
 * bobber in time. Held by the player's casting part (`Spells.fishing`).
 */
module dmangos.world.spells.fishing;

import dmangos.bytes; // the readers and writers of the bobber's hand-off state
import std.typecons : No, Yes;
import dmangos.protocol.gameobject : fishEscaped, fishNotHooked;
import dmangos.world.character : Character;
import dmangos.world.character.achievements : CriteriaType;
import dmangos.world.character.loot : LootItem;
import dmangos.clientversion : isWotlk;
import dmangos.world.core.idsource : IdSource;
import dmangos.world.core.worldenvironment : WorldEnvironment;
import dmangos.world.objects.gameobject : GameObject, GameObjectType;
import dmangos.world.objects.ships : Ships;
import dmangos.protocol.updatefields;
import dmangos.world.spells : SpellInfo;
import dmangos.world.spells.casting : SpellCastResult;
import dmangos.world.spells.modifiers : SpellModOp;
import dmangos.world.spells.spellhandlers : Spells;

/// See the module documentation.
final class Fishing
{
    import dmangos.world.creatures.npchandlers : NpcServices;
    import dmangos.world.objects.gameobjecthandlers : ObjectUse;
    import dmangos.world.creatures.pethandlers : Pets;
    import dmangos.world.character.questhandlers : QuestLog;
    import dmangos.world.character.roles : peer, PlayerSelf;
    private PlayerSelf me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        NpcServices npcs;
        ObjectUse objects;
        Pets pets;
        QuestLog quests;
    }
    private Spells spells;
    private WorldEnvironment env;
    private IdSource ids;
    private Ships fleet;

    /// This angler's bobber, while it floats; 0: none.
    package(dmangos.world) ulong bobber;
    /// Milliseconds since the cast; when the fish bites; when the bobber goes.
    package(dmangos.world) int bobberAge, bobberBite, bobberGone;
    /// The catch is being looted: the bobber stays until then.
    package(dmangos.world) bool bobberLooted;

    ///
    this(Character me, Spells spells, WorldEnvironment env, IdSource ids, Ships fleet)
    {
        this.me = me;
        this.character = me;
        this.spells = spells;
        this.env = env;
        this.ids = ids;
        this.fleet = fleet;
    }

    /// Whether `t` is a fishing bobber's template.
    package(dmangos.world) static bool isBobber(const(imported!"dmangos.world.objects.gameobject".GameObjectTemplate)* t)
    {
        return t !is null && t.type == imported!"dmangos.world.objects.gameobject".GameObjectType.fishingNode;
    }

    /**
     * A fishing bobber cast: between the spell's least and greatest range in
     * front of the angler, a little to either side, on the water there (or the cast fails: not
     * fishable). The fish bites 3, 7, 13 or 17 seconds before the channel would end, and the bobber
     * waits 5 seconds more for the angler.
     */
    package(dmangos.world) void castBobber(const(SpellInfo)* spell, size_t i)
    {
        import std.math : cos, sin;
        import std.random : uniform, uniform01;
        import dmangos.world.objects.gameobject : GameObject, GameObjectSpawn, GameObjectType;
        import dmangos.world.objects : HighGuid, makeGuid;
        import dmangos.world.spells.casting : duration, range;

        const entry = cast(uint) spell.miscValue[i];
        const t = entry in env.worldData.gameObjectTemplates;
        if (t is null || t.type != GameObjectType.fishingNode)
            return;
        auto r = range(*spell, env.clientData);
        r[1] = spells.spellMod(SpellModOp.range, spell, r[1]);
        const distance = uniform01(me.map.random) * (r[1] - r[0]) + r[0];
        const maxAngle = (r[1] - r[0]) / (r[1] + 0.5f);
        const at = me.state.position;
        const angle = at.orientation + maxAngle * (uniform01(me.map.random) - 0.5f);
        const x = at.x + (distance + 0.5f) * cos(angle), y = at.y + (distance + 0.5f) * sin(angle);
        float level;
        if (!me.map.waterAt(x, y, at.z + 1, level))
        {
            spells.deliverCastResult(spell.id, SpellCastResult.notFishable);
            spells.channel.failed = true;
            return;
        }
        if (bobber)
            removeBobber();
        GameObjectSpawn spawn = {guid: ids.nextTemporaryCounter(), entry: entry, map: me.map.id, x: x, y: y, z: level,
            orientation: at.orientation, respawnSeconds: -1};
        auto go = new GameObject(spawn, t);
        go.owner = me.state.guid;
        go.instanceId = me.map.instanceId;
        go.values.set!OBJECT_FIELD_CREATED_BY(me.state.guid);
        go.values.set!GAMEOBJECT_LEVEL(me.state.level);
        me.map.addObject(go);
        bobber = go.guid;
        spells.channel.object = go.guid;
        bobberAge = 0;
        bobberLooted = false;
        static immutable int[4] lastSeconds = [3, 7, 13, 17];
        const ms = spells.modDuration(spell, duration(*spell, env.clientData, me.state.level));
        bobberBite = ms - lastSeconds[uniform(0, 4, me.map.random)] * 1000;
        bobberGone = bobberBite + 5000;
    }

    /// The bobber's time: the fish bites (the bobber splashes); later, it got away (`SMSG_FISH_NOT_HOOKED`).
    void updateBobber(int diff)
    {
        import dmangos.world.objects.gameobject : GameObject;

        auto go = cast(GameObject) me.map.findObject(bobber);
        if (go is null)
            return cast(void)(bobber = 0);
        const before = bobberAge;
        bobberAge += diff;
        if (before < bobberBite && bobberAge >= bobberBite)
        {
            bobberSplash(go);
        }
        if (!bobberLooted && bobberAge >= bobberGone)
        {
            me.deliver(fishNotHooked());
            spells.channel.end(No.cancelled);
        }
    }

    private void bobberSplash(GameObject go)
    {
        import dmangos.protocol.gameobject : gameObjectAnimation;

        go.values.set!GAMEOBJECT_STATE(0u); // GO_STATE_ACTIVE
        me.map.flushGameObject(go);
        me.map.sendToObservers(go.guid, gameObjectAnimation(go.guid, 0));
    }

    /// The bobber goes.
    void removeBobber(bool departing = false)
    {
        const removed = bobber;
        if (!removed)
            return;
        me.map.removeObject(removed);
        bobber = 0;
        bobberLooted = false;
        if (!departing)
            pets.checkpointSummons(Yes.immediate, removed);
    }

    /**
     * The angler uses its own bobber: before the bite nothing is hooked; in the bite's
     * 5 seconds the catch depends on the fishing skill against the area's (or zone's)
     * `skill_fishing_base_level` (5% at that skill, more above it; a pole's and a lure's bonus count), and a
     * catch may raise the skill (`professions.fishingSkillUpChance`; a fish that got away gives none, docs/FORMULAS.md
     * "Fishing"); a catch is looted from `fishing_loot_template`, else the fish escaped.
     */
    package(dmangos.world) void useBobber(GameObject go)
    {
        import std.random : uniform;
        import dmangos.world.character.professions : fishingSkillUpChance;

        enum uint skillFishing = 356;
        if (go.owner != me.state.guid || go.guid != bobber || bobberLooted)
            return;
        if (bobberAge < bobberBite)
        {
            me.deliver(fishNotHooked());
            return spells.channel.end(No.cancelled);
        }
        if (!pets.checkpointSummons(Yes.immediate, go.guid))
            return;
        bool allowsCatch(ulong guid, const LootItem item)
        {
            return (!item.quest || quests.hasForItem(item.itemId)) && (item.condition == 0 || npcs.conditionMet(item.condition));
        }
        const area = me.state.area, zone = me.state.zone;
        int zoneSkill = env.worldData.fishingBaseSkill.get(area, 0);
        if (!zoneSkill)
            zoneSkill = env.worldData.fishingBaseSkill.get(zone, 0);
        const skill = cast(int) me.state.skillWithBonus(skillFishing);
        const chance = skill - zoneSkill + 5;
        const success = skill >= zoneSkill && chance >= uniform!"[]"(1, 100, me.map.random);
        if (success)
            objects.updateSkillPro(skillFishing, fishingSkillUpChance(me.state.skillValue(skillFishing)[0]), 1);
        else
        {
            // Junk, if the server gives it (`fishing_loot_template` entry 0); else the fish escaped.
            auto junk = env.settings.skillFailLootFishing && env.worldData.loot.fishing !is null
                ? env.worldData.loot.fishing[0] : null;
            if (junk is null)
            {
                me.deliver(fishEscaped());
                return spells.channel.end(No.cancelled);
            }
            auto loot = objects.makeLoot(go);
            loot.fill(junk, env.worldData.loot, env.worldData.items, me.map.random, (uint c) => npcs.conditionMet(c),
                &allowsCatch);
            loot.lootedForAll = () { removeBobber(); };
            go.loot = loot;
            bobberLooted = true;
            spells.channel.end(No.cancelled);
            loot.showContentTo(character);
            return;
        }
        // A school of fish within 20 yards of the bobber gives the catch, from
        // its own loot; it is fished out after a few catches (its least to greatest, chosen once).
        GameObject hole;
        float nearest = 20.0f * 20.0f;
        foreach (o; me.map.objectsNear(go.position, 20))
            if (auto h = cast(GameObject) o)
                if (h.type == GameObjectType.fishingHole)
                {
                    const p = h.position, b = go.position;
                    const d = p.distanceSq(b);
                    if (d <= nearest)
                    {
                        nearest = d;
                        hole = h;
                    }
                }
        // (its script first, as CMaNGOS's `GameObject::Use` of a fishing hole: it may take the catch, the Strange
        // Pool's Lurker Below)
        if (hole !is null && objects.scriptTakesUse(hole))
        {
            removeBobber();
            return spells.channel.end(No.cancelled);
        }
        if (hole !is null)
        {
            if (hole.holeMaxCatches == 0)
            {
                const least = hole.template_.fishingHole.minOpens, most = hole.template_.fishingHole.maxOpens;
                hole.holeMaxCatches = most > least ? uniform!"[]"(least, most, me.map.random) : (least > 0 ? least : 1);
            }
            auto fromHole = objects.makeLoot(hole);
            fromHole.lootedForAll = () {
                hole.loot = null;
                if (++hole.holeCatches >= hole.holeMaxCatches)
                    me.map.gameObjectUsedUp(hole);
                removeBobber();
            };
            hole.loot = fromHole;
            static if (isWotlk) // ("Fish in a pool": TrinityCore's `FISH_IN_GAMEOBJECT`, as the pool's loot opens)
                me.state.countAchievement(CriteriaType.fishInGameObject, hole.template_.entry);
            bobberLooted = true;
            spells.channel.end(No.cancelled);
            fromHole.showContentTo(character);
            return;
        }
        auto template_ = env.worldData.loot.fishing is null ? null : env.worldData.loot.fishing[area];
        if (template_ is null && env.worldData.loot.fishing !is null)
            template_ = env.worldData.loot.fishing[zone];
        auto loot = objects.makeLoot(go);
        if (template_ !is null)
        {
            bool meets(uint condition)
            {
                return npcs.conditionMet(condition);
            }

            loot.fill(template_, env.worldData.loot, env.worldData.items, me.map.random, &meets, &allowsCatch);
        }
        loot.lootedForAll = () { removeBobber(); };
        go.loot = loot;
        bobberLooted = true;
        spells.channel.end(No.cancelled);
        loot.showContentTo(character);
    }

    /// The bobber and its times, for a player leaving for another node mid-cast; empty: no bobber to take along.
    private const(ubyte)[] handoffState()
    {
        import dmangos.serialization : serialize;

        auto go = me.map.gameObjectAt(bobber);
        if (go is null || go.owner != me.state.guid || bobberLooted || spells.channel.spell is null || spells.channel.target != bobber)
            return null;
        ByteWriter state;
        serialize(state, go.spawn);
        state.put(bobberAge);
        state.put(bobberBite);
        state.put(bobberGone);
        go.saveState(state, fleet.transportNow());
        return state.data;
    }

    /// The hand-off state (`handoffState`), and the bobber taken off this map.
    package(dmangos.world) const(ubyte)[] takeHandoff()
    {
        const state = handoffState();
        if (state.length)
            removeBobber(departing: true); // the destination sends the original bobber's create block
        return state;
    }

    /// The bobber handed over by the node the player came from, put back if the channel came along.
    package(dmangos.world) void restoreHandoff(ref ByteReader reader)
    {
        auto state = ByteReader(reader.readBytes(reader.read!uint));
        if (spells.channel.spell !is null)
            restoreState(state, spells.channel.target);
    }

    /// The bobber and its channel, saved for the player's recovery after this node is lost.
    package(dmangos.world) const(ubyte)[] recoveryState()
    {
        const bobberState = handoffState();
        if (!bobberState.length)
            return null;
        ByteWriter state;
        state.put(me.map.id);
        state.put(me.map.instanceId);
        state.put(fleet.transportNow());
        state.put(spells.channel.spell.id);
        state.put(spells.channel.target);
        state.put(spells.channel.timer);
        state.putBytes(bobberState);
        return state.data;
    }

    /// The bobber and its channel put back from `recoveryState`, if the player is still where it was cast.
    package(dmangos.world) void restoreRecovery(ref ByteReader state)
    {
        import std.algorithm.comparison : max;

        if (state.empty || state.read!uint != me.map.id || state.read!uint != me.map.instanceId)
            return;
        const elapsed = max(0, cast(int)(fleet.transportNow() - state.read!uint));
        const spell = env.spellInfo(state.read!uint);
        const target = state.read!ulong;
        const remaining = state.read!int - elapsed;
        if (spell is null || spells.channel.spell !is null || remaining <= 0 || !restoreState(state, target, elapsed))
            return;
        spells.channel.spell = spell;
        spells.channel.target = target;
        spells.channel.timer = remaining;
        spells.channel.costTimer = 1000;
        spells.channel.show();
    }

    private bool restoreState(ref ByteReader state, ulong target, int elapsed = 0)
    {
        import dmangos.serialization : deserialize;
        import dmangos.world.objects.gameobject : GameObjectSpawn, GameObjectType;
        import dmangos.world.objects : temporaryCounterStart;

        if (state.empty)
            return false;
        const spawn = deserialize!GameObjectSpawn(state);
        const proto = spawn.entry in env.worldData.gameObjectTemplates;
        if (proto is null || proto.type != GameObjectType.fishingNode || spawn.guid < temporaryCounterStart
            || spawn.guid > 0xFF_FFFF || spawn.map != me.map.id
            || !env.clientData.isValidMapCoord(spawn.map, spawn.x, spawn.y, spawn.z, spawn.orientation))
            return false;
        auto go = new GameObject(spawn, proto);
        const age = state.read!int, bite = state.read!int, gone = state.read!int;
        if (go.guid != target || age + elapsed >= gone)
            return false;
        bobberAge = age + elapsed;
        bobberBite = bite;
        bobberGone = gone;
        bobber = go.guid;
        go.owner = me.state.guid;
        go.instanceId = me.map.instanceId;
        go.loadState(state, fleet.transportNow());
        me.map.addObject(go);
        if (age < bite && bobberAge >= bite)
            bobberSplash(go);
        return true;
    }
}
