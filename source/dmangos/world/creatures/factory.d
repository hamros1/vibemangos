/**
 * Creatures made from their spawns and templates: a model and level chosen, the spawn's own data and a game event's
 * shape applied, the class stats, addon, model data and equipment looked up, its movement and its AI or script
 * (CMaNGOS's `Creature::Create`, `LoadFromDB`, `UpdateEntry`); and an existing creature made another entry or level.
 */
module dmangos.world.creatures.factory;

import std.typecons : Flag, No, Yes;

import std.random : Random;
import dmangos.scripting.registry : ScriptRuntime;
import dmangos.world.core.terrain : Terrain;
import dmangos.world.creatures.creature : Creature, CreatureParts, CreatureSpawn, CreatureTemplate, Npc;
import dmangos.world.creatures.lore : CreatureLore;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.eventairules : eventAiAsRules, EventAiRules;
import dmangos.world.data.worlddata : EventCreature, SpawnDataTemplate, WorldData;
import dmangos.world.events.gameevents : EventCalendar;
import dmangos.clientversion : isTbc, isWotlk;

/// See the module documentation.
final class CreatureFactory
{
    private WorldData data;
    private ClientData client;
    private EventCalendar calendar;
    private ScriptRuntime scripts;
    private CreatureLore lore;                  // what its casts and texts need of the world (the world itself)
    private EventAiRules translatedAi;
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
        static if (eventAiAsRules)
            if (data.eventAi !is null)
                translatedAi = new EventAiRules(data.eventAi, data.creatureRules);
    }

    /**
     * A creature from its spawn: a level and model chosen, its addon, equipment
     * and model data looked up, and its movement generator; null if its template has no model.
     * (`difficulty`, its copy's: of that difficulty's template, if it has one: 2.4.3's heroic dungeon copy's
     * `HeroicEntry`; 3.3.5a's 25-player and heroic raids' too.)
     */
    Creature make(const(CreatureSpawn)* spawn, uint petNumber = 0, ubyte difficulty = 0)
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
        // In a heroic copy, its difficulty's template's level, health, damage, loot (its entry stays its own).
        const heroicEntry = difficultyEntry(data, spawn.entry, difficulty);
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
        const vehicleId = data.npcs is null ? 0 : data.npcs.vehicles.vehicleOf.get(template_.entry,
            data.npcs.vehicles.vehicleOf.get(spawn.entry, 0));
        auto creature = new Creature(*spawn, template_, display, level, parts, client, petNumber, vehicleId);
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
                    creature.setSwimming(swimming: true);
                    creature.values.clearChanges();
                }
            }
        creature.generator = selectMovement(creature, data.waypoints);
        creature.ai.setLore(lore);
        // A script (`ScriptName`) runs it if one serves its name; else its EventAI, if it has one: as rules where this
        // version says them so (`eventAiAsRules`) and they can. A script that keeps its database AI
        // (`@keepsDatabaseAi`: a gossip or quest script) runs beside its EventAI.
        if (const name = spawn.entry in data.creatureScriptNames)
            creature.ai.setBehaviour(scripts, *name);
        if (!creature.ai.scripted || scripts.keepsDatabaseAiOf(creature.ai.behaviourName))
            if (auto events = data.eventAi.eventsOf(spawn.entry, spawn.guid, difficulty != 0))
            {
                if (!creature.ai.scripted && translatedAi !is null)
                    if (auto book = translatedAi.forCreature(spawn.entry, spawn.guid, difficulty != 0))
                    {
                        creature.ai.setBehaviour(scripts, "rule_driven");
                        if (creature.ai.scripted)
                        {
                            creature.ai.eventRules = book;
                            return creature;
                        }
                    }
                creature.ai.setScript(events, data.eventAi);
            }
        return creature;
    }

    /**
     * At start-up: the creatures that have both a script (`ScriptName`, one served, not `@keepsDatabaseAi`) and
     * EventAI rows (`creature_ai_scripts`, of their entry or a spawn's), whose EventAI never runs (`make`: the script
     * does).
     * One line with their count; each entry at the verbose level.
     */
    void reportScriptedEventAi(scope const(CreatureSpawn)* delegate(uint guid) spawnOf)
    {
        import std.algorithm.sorting : sort;
        import dmangos.log : verbose, warning;
        import dmangos.scripting.registry : ScriptKind;

        if (data.eventAi is null || scripts is null)
            return;
        bool[uint] both;
        void check(uint entry)
        {
            if (const name = entry in data.creatureScriptNames)
                if (scripts.serves(ScriptKind.creature, *name) && !scripts.keepsDatabaseAiOf(*name))
                    both[entry] = true;
        }
        foreach (entry, _; data.eventAi.byCreature)
            check(entry);
        foreach (guid, _; data.eventAi.bySpawn)
            if (const spawn = spawnOf(guid))
                check(spawn.entry);
        foreach (entry; both.keys.sort)
            verbose!"creature %s: its script %s runs it, not its EventAI rows"(entry, data.creatureScriptNames[entry]);
        if (both.length)
            warning!"%s creatures have both a script and EventAI rows: their scripts run them (each at verbose)"(
                both.length);
        reportEventAiAsRules();
    }

    /// At start-up: how many creatures' EventAI rules could say (`dmangos.world.data.eventairules`), and what the
    /// rest want, most wanted first (at verbose).
    private void reportEventAiAsRules()
    {
        import std.algorithm.sorting : sort;
        import dmangos.log : info, verbose;

        size_t said, all;
        auto wants = (new EventAiRules(data.eventAi, null)).survey(said, all);
        info!"EventAI as rules: %s of %s creatures' rows can be said (%s)"(said, all,
            eventAiAsRules ? "and are" : "not switched on");
        foreach (want; wants.keys.sort!((a, b) => wants[a] > wants[b]))
            verbose!"EventAI as rules: %s creatures want %s"(wants[want], want);
    }

    /// What making a creature of template `t` (spawn `spawnGuid`, model `display`, at `level`) needs besides.
    private CreatureParts creatureParts(const ref CreatureTemplate t, uint spawnGuid, uint display, uint level,
        uint equipmentId)
    {
        import dmangos.world.creatures.creature : classStatsKey, virtualItemOf;

        CreatureParts parts;
        if (const stats = classStatsKey(level, t.unitClass) in data.creatureClassStats)
        {
            parts.classStats = *stats;
            parts.hasClassStats = true;
            // 2.4.3: the template's expansion's row (The Burning Crusade's, 1), or none (-1), and only one with health
            // and damage (CMaNGOS-tbc `ObjectMgr::GetCreatureClassLvlStats`).
            static if (isTbc)
            {
                if (t.expansion == 1)
                {
                    parts.classStats.baseHealth = stats.baseHealthExp1;
                    parts.classStats.baseDamage = stats.baseDamageExp1;
                }
                if (isWotlk && t.expansion == 2)
                {
                    parts.classStats.baseHealth = stats.baseHealthExp2;
                    parts.classStats.baseDamage = stats.baseDamageExp2;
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
                if (entry)
                    parts.equipment[slot] = virtualItemOf(entry, data.items, client);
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
        const level = creature.values.level;
        auto parts = creatureParts(*t, creature.spawn.guid, display, level, t.equipmentTemplateId);
        creature.changeEntry(t, display, parts, client);
        return true;
    }

    /// `creature` at `level`: its health, mana, armor and damage the class stats' for it (`InitStatsForLevel`).
    void setLevel(Creature creature, uint level)
    {
        import dmangos.protocol.updatefields : UNIT_FIELD_DISPLAYID;

        const t = creature.template_;
        const display = creature.values.get!UNIT_FIELD_DISPLAYID;
        creature.values.setLevel(level);
        auto parts = creatureParts(*t, creature.spawn.guid, display, level, t.equipmentTemplateId);
        creature.changeEntry(t, display, parts, client);
        static if (isWotlk)
            if (parts.hasClassStats && t.healthMultiplier < 0 && (level < t.minLevel || level > t.maxLevel))
                scaleTo(creature, parts, display, level < t.minLevel ? t.minLevel : t.maxLevel);
        creature.values.setHealth(creature.values.maxHealth);
    }

    /// 3.3.5a: a creature whose template has the numbers of its own level `from` alone (its multipliers unused), at
    /// another level: as much more as its class has there.
    private void scaleTo(Creature creature, const ref CreatureParts there, uint display, uint from)
    {
        const t = creature.template_;
        const here = creatureParts(*t, creature.spawn.guid, display, from, t.equipmentTemplateId);
        if (!here.hasClassStats)
            return;
        static float ratio(float of, float by) { return of > 0 && by > 0 ? of / by : 1; }
        auto v = &creature.values;
        const health = ratio(there.classStats.baseHealth, here.classStats.baseHealth),
            damage = ratio(there.classStats.baseDamage, here.classStats.baseDamage),
            power = ratio(there.classStats.baseMeleeAttackPower, here.classStats.baseMeleeAttackPower),
            mana = ratio(there.classStats.baseMana, here.classStats.baseMana),
            armor = ratio(there.classStats.baseArmor, here.classStats.baseArmor);
        v.setMaxHealth(cast(uint)(v.maxHealth * health + 0.5f));
        v.setMaxPower(0, cast(uint)(v.maxPower(0) * mana + 0.5f));
        v.setPower(0, v.maxPower(0));
        v.setArmor(cast(uint)(v.armor * armor));
        const blows = v.mainHandBlows;
        v.setMainHand(cast(int)(v.attackPower * power), [blows[0] * damage, blows[1] * damage]);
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
        import dmangos.protocol.updatefields : UNIT_FIELD_FLAGS, UNIT_NPC_FLAGS;

        if (d.faction)
            if (const entry = client.factionTemplates.lookup(d.faction))
            {
                creature.factionTemplate = entry;
                creature.values.setFactionTemplate(d.faction);
            }
        if (d.npcFlags != -1)
            creature.values.set!UNIT_NPC_FLAGS(cast(uint) d.npcFlags);
        if (d.unitFlags != -1)
            creature.values.set!UNIT_FIELD_FLAGS(cast(uint) d.unitFlags);
        if (d.curHealth)
        {
            const most = creature.values.maxHealth;
            creature.values.setHealth(d.curHealth < most ? d.curHealth : most);
        }
        if (d.curMana)
        {
            const most = creature.values.maxMana;
            creature.values.setMana(d.curMana < most ? d.curMana : most);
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
        import dmangos.protocol.updatefields : UNIT_FIELD_DISPLAYID, UNIT_FIELD_NATIVEDISPLAYID;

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
        creature.auras.apply(makeAura(spell, creature.guid, creature.values.level,
            -1, Yes.positive, amounts), creature.values, isNew);
        creature.values.clearChanges();
    }
}

/**
 * The entry the world data knows `npc` by (its quests, its talk, its kill): its template's, or the normal one its guid
 * holds when that template is a difficulty's copy (a heroic dungeon's, 3.3.5a's 25-player and heroic raids').
 */
uint commonEntry(const WorldData data, const Npc npc)
{
    const now = npc.npcTemplate.entry;
    const spawned = cast(uint)(npc.guid >> 24) & 0xFF_FFFF;
    foreach (copies; data.difficultyEntries)
        if (copies.get(spawned, 0) == now)
            return spawned;
    return now;
}

/**
 * The template a creature of `entry` has in a copy of `difficulty` (`Map.difficulty`), 0 if its own: that
 * difficulty's, else (3.3.5a: a heroic raid's with none, or no such template) the same size's normal one.
 */
uint difficultyEntry(const WorldData data, uint entry, ubyte difficulty)
{
    if (difficulty == 0 || difficulty > 3)
        return 0;
    if (const own = entry in data.difficultyEntries[difficulty - 1])
        if (*own in data.creatureTemplates)
            return *own;
    return difficulty == 3 ? data.difficultyEntries[0].get(entry, 0) : 0;
}

unittest
{
    auto data = new WorldData;
    foreach (entry; [100u, 101, 102, 103])
    {
        CreatureTemplate t;
        t.entry = entry;
        data.creatureTemplates[entry] = t;
    }
    data.difficultyEntries[0][100] = 101; // a 25-player raid's (2.4.3: a heroic dungeon's)
    data.difficultyEntries[1][100] = 102; // a 10-player heroic raid's
    assert(difficultyEntry(data, 100, 0) == 0 && difficultyEntry(data, 100, 1) == 101);
    assert(difficultyEntry(data, 100, 2) == 102);
    assert(difficultyEntry(data, 100, 3) == 101, "a 25-player heroic raid with none of its own: its 25-player normal's");
    data.difficultyEntries[2][100] = 103;
    assert(difficultyEntry(data, 100, 3) == 103);
    data.difficultyEntries[1][100] = 999; // (no such template)
    assert(difficultyEntry(data, 100, 2) == 0, "a 10-player heroic raid with none: its 10-player normal's, its own");
}
