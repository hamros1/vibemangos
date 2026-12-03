/**
 * Creatures made from their spawns and templates: a model and level chosen, the spawn's own data and a game event's
 * shape applied, the class stats, addon, model data and equipment looked up, its movement and its AI or script
 * (CMaNGOS's `Creature::Create`, `LoadFromDB`, `UpdateEntry`); and an existing creature made another entry or level.
 */
module dmangos.world.creatures.factory;

import std.random : Random;
import dmangos.scripting.registry : ScriptRuntime;
import dmangos.world.core.terrain : Terrain;
import dmangos.world.creatures.creature : Creature, CreatureParts, CreatureSpawn, CreatureTemplate;
import dmangos.world.creatures.lore : CreatureLore;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : EventCreature, SpawnDataTemplate, WorldData;
import dmangos.world.events.gameevents : EventCalendar;

/// See the module documentation.
final class CreatureFactory
{
    private WorldData data;
    private ClientData client;
    private EventCalendar calendar;
    private ScriptRuntime scripts;
    private CreatureLore lore;                  // what its casts and texts need of the world (the world itself)
    private Random* random;                     // the world's, which chooses models and levels (`spawnRandom`)
    private Terrain delegate(uint map) terrain; // a map's terrain, loaded on first use

    ///
    this(WorldData data, ClientData client, EventCalendar calendar, ScriptRuntime scripts, CreatureLore lore,
        Random* random, Terrain delegate(uint map) terrain)
    {
        this.data = data;
        this.client = client;
        this.calendar = calendar;
        this.scripts = scripts;
        this.lore = lore;
        this.random = random;
        this.terrain = terrain;
    }

    /**
     * A creature from its spawn: a level and model chosen, its addon, equipment
     * and model data looked up, and its movement generator; null if its template has no model.
     * (2.4.3: `heroic`, in a heroic dungeon copy: of its `HeroicEntry` template, if it has one.)
     */
    Creature make(const(CreatureSpawn)* spawn, uint petNumber = 0, bool heroic = false)
    {
        import dmangos.world.creatures.creature : chooseDisplay, chooseLevel;
        import dmangos.world.creatures.motion : selectMovement;

        // An event on now may make it another entry, model or equipment (`game_event_creature_data`).
        const(EventCreature)* shape;
        CreatureSpawn reshaped;
        if (!petNumber)
            if (auto list = spawn.guid in data.eventCreatures)
                foreach (ref e; *list)
                    if (calendar.gameEvents.isActive(e.event))
                    {
                        shape = &e;
                        if (e.entry && e.entry in data.creatureTemplates)
                        {
                            reshaped = *spawn;
                            reshaped.entry = e.entry;
                            spawn = &reshaped;
                        }
                        break;
                    }
        // 2.4.3: in a heroic copy, its heroic template's level, health, damage, loot (its entry stays its own).
        const heroicEntry = heroic ? data.heroicEntries.get(spawn.entry, 0) : 0;
        const template_ = heroicEntry && heroicEntry in data.creatureTemplates ? heroicEntry in data.creatureTemplates
            : spawn.entry in data.creatureTemplates;
        // Its spawn's data (`creature_spawn_data`): a model, equipment, faction, flags of its own.
        const spawnData = petNumber ? null : spawnDataFor(spawn.guid);
        const display = spawnData !is null && spawnData.modelId ? spawnData.modelId : chooseDisplay(*template_, *random);
        if (display == 0)
            return null;
        const level = chooseLevel(*template_, *random);
        const equipment = shape !is null && shape.equipment ? shape.equipment
            : spawnData !is null && spawnData.equipmentId != -1 ? cast(uint) spawnData.equipmentId : template_.equipmentTemplateId;
        auto parts = creatureParts(*template_, spawn.guid, display, level, equipment);
        auto creature = new Creature(*spawn, template_, display, level, parts, client, petNumber);
        if (const set = spawn.entry in data.creatureImmunities)
            creature.immunitySet = *set;
        if (spawnData !is null)
            applySpawnData(creature, *spawnData);
        if (shape !is null)
            applyEventShape(creature, *shape);
        // A creature of the water spawned where it can swim swims (unless made to walk in water: crabs).
        if (creature.canSwim && !petNumber)
            if (auto ground = terrain(spawn.map))
            {
                import dmangos.vmap.math : Vector3;
                import dmangos.world.core.terrain : LiquidData;

                LiquidData liquid;
                if (ground.swimmingVolume(Vector3(spawn.x, spawn.y, spawn.z), creature.collisionHeight, liquid))
                {
                    creature.setSwimming(true);
                    creature.values.clearChanges();
                }
            }
        creature.generator = selectMovement(creature, data.waypoints);
        creature.ai.setLore(lore);
        // A script (`ScriptName`) runs it if one serves its name; else its EventAI, if it has one.
        if (const name = spawn.entry in data.creatureScriptNames)
            creature.ai.setBehaviour(scripts, *name);
        if (!creature.ai.scripted)
            if (auto events = data.eventAi.eventsOf(spawn.entry, spawn.guid))
                creature.ai.setScript(events, data.eventAi);
        return creature;
    }

    /// What making a creature of template `t` (spawn `spawnGuid`, model `display`, at `level`) needs besides.
    private CreatureParts creatureParts(const ref CreatureTemplate t, uint spawnGuid, uint display, uint level,
        uint equipmentId)
    {
        import dmangos.world.creatures.creature : classStatsKey, VirtualItem;

        CreatureParts parts;
        if (const stats = classStatsKey(level, t.unitClass) in data.creatureClassStats)
        {
            parts.classStats = *stats;
            parts.hasClassStats = true;
            // 2.4.3: the template's expansion's row (The Burning Crusade's, 1), or none (-1), and only one with health
            // and damage (CMaNGOS-tbc `ObjectMgr::GetCreatureClassLvlStats`).
            static if (imported!"dmangos.clientversion".isTbc)
            {
                if (t.expansion == 1)
                {
                    parts.classStats.baseHealth = stats.baseHealthExp1;
                    parts.classStats.baseDamage = stats.baseDamageExp1;
                }
                parts.hasClassStats = t.expansion >= 0 && parts.classStats.baseHealth != 0
                    && parts.classStats.baseDamage > 0.1f;
            }
        }
        parts.addon = spawnGuid in data.creatureAddons;
        if (parts.addon is null)
            parts.addon = t.entry in data.creatureTemplateAddons;
        if (const model = display in data.models)
        {
            parts.boundingRadius = model.boundingRadius;
            parts.combatReach = model.combatReach;
            parts.gender = model.gender;
        }
        parts.collisionHeight = client.collisionHeight(display);
        if (const equipment = equipmentId in data.creatureEquipment)
            foreach (slot, entry; *equipment)
                if (const item = entry in data.items)
                    parts.equipment[slot] = VirtualItem(item.displayId, cast(ubyte) item.itemClass,
                        cast(ubyte) item.subClass, cast(ubyte) item.details.material, item.inventoryType,
                        cast(ubyte) item.details.sheath, entry);
        return parts;
    }

    /// `creature` becomes a creature of `entry` (`Creature.changeEntry`); false if there is no such entry.
    bool changeEntry(Creature creature, uint entry)
    {
        import dmangos.world.creatures.creature : chooseDisplay;

        const t = entry in data.creatureTemplates;
        if (t is null || creature.template_.entry == entry)
            return false;
        const display = chooseDisplay(*t, *random);
        if (display == 0)
            return false;
        const level = creature.values.get!(dmangos.world.objects.updatefields.UNIT_FIELD_LEVEL);
        auto parts = creatureParts(*t, creature.spawn.guid, display, level, t.equipmentTemplateId);
        creature.changeEntry(t, display, parts, client);
        return true;
    }

    /// `creature` at `level`: its health, mana, armor and damage the class stats' for it (`InitStatsForLevel`).
    void setLevel(Creature creature, uint level)
    {
        import dmangos.world.objects.updatefields : UNIT_FIELD_DISPLAYID, UNIT_FIELD_LEVEL;

        const t = creature.template_;
        const display = creature.values.get!UNIT_FIELD_DISPLAYID;
        creature.values.set!UNIT_FIELD_LEVEL(level);
        auto parts = creatureParts(*t, creature.spawn.guid, display, level, t.equipmentTemplateId);
        creature.changeEntry(t, display, parts, client);
        creature.values.set!(dmangos.world.objects.updatefields.UNIT_FIELD_HEALTH)(
            creature.values.get!(dmangos.world.objects.updatefields.UNIT_FIELD_MAXHEALTH));
    }

    /// The `creature_spawn_data_template` row spawn `guid` is bound to, if any.
    const(SpawnDataTemplate)* spawnDataFor(uint guid) const
    {
        if (const id = guid in data.spawnDataOf)
            return *id in data.spawnDataTemplates;
        return null;
    }

    /**
     * What a spawn's data gives it (CMaNGOS's `Creature::LoadFromDB` and `UpdateEntry` with its spawn template): a
     * faction, NPC and unit flags, health and mana of its own; running, hovering or floating as it comes (its
     * relay starts as its cell loads: `Map.loadCell`).
     */
    private void applySpawnData(Creature creature, const ref SpawnDataTemplate d)
    {
        import dmangos.world.objects.movement : MovementFlags;
        import dmangos.world.objects.updatefields : UNIT_FIELD_FACTIONTEMPLATE, UNIT_FIELD_FLAGS, UNIT_FIELD_HEALTH,
            UNIT_FIELD_MAXHEALTH, UNIT_FIELD_MAXPOWER1, UNIT_FIELD_POWER1, UNIT_NPC_FLAGS;

        if (d.faction)
            if (const entry = client.factionTemplates.lookup(d.faction))
            {
                creature.factionTemplate = entry;
                creature.values.set!UNIT_FIELD_FACTIONTEMPLATE(d.faction);
            }
        if (d.npcFlags != -1)
            creature.values.set!UNIT_NPC_FLAGS(cast(uint) d.npcFlags);
        if (d.unitFlags != -1)
            creature.values.set!UNIT_FIELD_FLAGS(cast(uint) d.unitFlags);
        if (d.curHealth)
        {
            const most = creature.values.get!UNIT_FIELD_MAXHEALTH;
            creature.values.set!UNIT_FIELD_HEALTH(d.curHealth < most ? d.curHealth : most);
        }
        if (d.curMana)
        {
            const most = creature.values.get!UNIT_FIELD_MAXPOWER1;
            creature.values.set!UNIT_FIELD_POWER1(d.curMana < most ? d.curMana : most);
        }
        enum uint runOnSpawn = 0x01, hover = 0x02, gravityOff = 0x04;
        if (d.spawnFlags & runOnSpawn)
            creature.movement.flags &= ~MovementFlags.walkMode;
        if (d.spawnFlags & hover)
        {
            creature.spawnHover = true;
            creature.movement.flags |= MovementFlags.hover;
        }
        if (d.spawnFlags & gravityOff)
        {
            creature.movement.flags |= MovementFlags.levitating;
            creature.scriptFlying = true;
        }
        creature.values.clearChanges();
    }

    /**
     * A creature made while event `shape.event` is on: its model, and its spell's auras (a transformation
     * takes the named creature's model). It is marked with the event, to be made again when it ends.
     */
    private void applyEventShape(Creature creature, const ref EventCreature shape)
    {
        import dmangos.world.spells.auras : AuraType, makeAura;
        import dmangos.world.creatures.creature : chooseDisplay;
        import dmangos.world.objects.updatefields : UNIT_FIELD_DISPLAYID, UNIT_FIELD_NATIVEDISPLAYID;

        creature.eventShape = shape.event;
        if (shape.model)
        {
            creature.values.set!UNIT_FIELD_DISPLAYID(shape.model);
            creature.values.set!UNIT_FIELD_NATIVEDISPLAYID(shape.model);
        }
        const spell = data.spells.spell(shape.spell);
        if (spell is null)
            return;
        enum uint applyAura = 6;
        int[3] amounts;
        bool any;
        foreach (i; 0 .. 3)
            if (spell.effect[i] == applyAura)
            {
                any = true;
                amounts[i] = spell.basePoints[i] + 1;
                if (spell.casting.applyAuraName[i] == AuraType.transform)
                    if (const t = cast(uint) spell.miscValue[i] in data.creatureTemplates)
                        if (const model = chooseDisplay(*t, *random))
                            creature.values.set!UNIT_FIELD_DISPLAYID(model);
            }
        if (!any)
            return;
        bool isNew;
        creature.auras.apply(makeAura(spell, creature.guid, creature.values.get!(dmangos.world.objects.updatefields.UNIT_FIELD_LEVEL),
            -1, true, amounts), creature.values, isNew);
        creature.values.clearChanges();
    }
}
