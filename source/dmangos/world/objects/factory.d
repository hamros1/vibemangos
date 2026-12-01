/**
 * Game objects made from their spawns: a door or button its addon has open or shut, an elevator's path, a world PvP
 * tower's banner, what a quest needs it to show, and its script.
 */
module dmangos.world.objects.factory;

import dmangos.scripting.registry : ScriptKind, ScriptRuntime;
import dmangos.world.character : PlayerDirectory;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.events.worldpvp : WorldPvpFollower;
import dmangos.world.objects.gameobject : GameObject, GameObjectSpawn, GameObjectType;
import dmangos.world.objects.ships : Ships;

/// See the module documentation.
final class GameObjectFactory
{
    private WorldData data;
    private Ships fleet;
    private PlayerDirectory players;
    private ScriptRuntime scripts;
    private WorldPvpFollower delegate() worldPvp; // the world PvP this node follows (none in some tests)

    ///
    this(WorldData data, Ships fleet, PlayerDirectory players, ScriptRuntime scripts, WorldPvpFollower delegate() worldPvp)
    {
        this.data = data;
        this.fleet = fleet;
        this.players = players;
        this.scripts = scripts;
        this.worldPvp = worldPvp;
    }

    /// A game object from its spawn, with what it needs to show players their quests' objects.
    GameObject make(scope const ref GameObjectSpawn spawn)
    {
        auto go = new GameObject(spawn, spawn.entry in data.gameObjectTemplates);
        // A door or button its spawn's addon has open or shut (`gameobject_addon.state`, -1 its template's way).
        if (const state = spawn.guid in data.gameObjectAddonStates)
            if (go.template_ !is null && (go.template_.type == GameObjectType.door || go.template_.type == GameObjectType.button))
            {
                import dmangos.world.objects.updatefields : GAMEOBJECT_STATE;

                go.values.set!GAMEOBJECT_STATE(*state);
                go.values.clearChanges();
            }
        go.setElevator(fleet.elevatorPathOf(go.guid, go.fields), &fleet.transportNow);
        auto towers = worldPvp();
        if (const kit = towers is null ? 0 : towers.artKitOf(spawn.entry, spawn.x, spawn.y, spawn.z))
        {
            import dmangos.world.objects.updatefields : GAMEOBJECT_ARTKIT;

            go.values.set!GAMEOBJECT_ARTKIT(kit); // a tower's banner in its holder's colours
        }
        if (isQuestObject(go))
            go.activatesFor = (ulong viewer) {
                auto session = players.onlinePlayer(viewer);
                return session !is null && session.objects.activatesForQuest(go);
            };
        if (const name = spawn.entry in data.gameObjectScriptNames)
            if (scripts !is null && scripts.serves(ScriptKind.gameObject, *name))
            {
                go.scripts = scripts;
                go.behaviour = scripts.create(ScriptKind.gameObject, *name);
            }
        return go;
    }

    /// Whether a quest may need the object: a goober with a quest, or one an objective names; a chest with quest loot.
    bool isQuestObject(const GameObject go)
    {
        import dmangos.world.objects.gameobject : GameObjectType;
        import dmangos.world.character.loot : questItems;

        const t = go.template_;
        if (go.type == GameObjectType.goober)
            return t.goober.quest > 0 || data.quests.namesGameObject(t.entry);
        if (go.type == GameObjectType.chest && go.lootId)
            if (const template_ = data.loot.gameObject[go.lootId])
                return questItems(template_).length > 0;
        return false;
    }
}
