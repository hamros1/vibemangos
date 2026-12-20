/**
 * Using game objects: what each type does when used, opening locks with spells, a chest's loot,
 * and gathering skill-ups. Mixed into `dmangos.world.character.Character`.
 *
 * A door or button opens (or closes) for its time; a chair seats the player in its nearest slot; a
 * goober is in use for its time, shows its page, counts for the quest that needs it (for the
 * player and its group near it) and casts its spell on the player; a camera plays its cinematic.
 * A lock (`Lock.dbc`) is opened by a spell: with its key item, or the lock type the spell opens
 * and the skill it needs (lockpicking, herbalism, mining). Opening a chest (herbs and veins
 * included) shows its loot (`gameobject_loot_template`), with the loot rights of a group as a
 * corpse has them and its quest items for those whose quests need them; the first opening until
 * it respawns may raise the gathering skill. A chest is gone once emptied (or 5 minutes after it
 * was opened) if consumable. Quest givers among game objects, traps and fishing come later.
 */
module dmangos.world.objects.gameobjecthandlers;

import std.typecons : Flag, No, Yes;

import std.typecons : Flag;

import dmangos.world.spells.ids;
import dmangos.world.core.context : WorldContext;
import dmangos.world.objects.gameobject : GameObject, goFlagNoInteract;
import dmangos.world.character.loot : Loot, Looter;
import dmangos.world.core.map : Map;
import dmangos.world.instances.titanrunes : titanRuneDeviceUsed;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.world.character.achievements : CriteriaType;
import dmangos.protocol.gameobject : ClientAlterAppearance, enableBarberShop, gameObjectPageText;
import dmangos.protocol.npc : capEntries;
import dmangos.protocol.packet : packet;
import dmangos.world.data.clientdata : BarberShopStyleEntry;

/// Bind the chest's loot to the map that owns it, including when it changed owners.
package(dmangos.world) void bindChestLoot(WorldContext context, Map map, GameObject chest, Loot loot)
{
    import dmangos.world.character : Character;
    import dmangos.world.objects.gameobject : GoLootState;

    loot.find = (ulong guid) {
        auto session = context.onlinePlayer(guid);
        return session is null || session.currentMap !is map ? null : cast(Looter) session;
    };
    loot.clock = () => context.unixTime;
    if (context.objectRespawns.canCheckpointChest(chest))
    {
        loot.storeReward = (Looter looter, imported!"dmangos.world.character.loot".LootItem item, Flag!"sendError" sendError) {
            auto player = cast(Character) looter;
            return player.looting.storeLootItem(item.itemId, item.count, item.randomPropertyId, sendError,
                () => context.objectRespawns.checkpointReward(map, chest, item, looter.looterGuid));
        };
        loot.checkpoint = () {
            if (chest.loot is loot)
                context.database.saveInstanceChest(context.objectRespawns.checkpointReward(map, chest));
            return context.settleWrites();
        };
    }
    loot.changed = () {
        if (loot.checkpoint !is null && chest.loot is loot)
            context.database.saveInstanceChest(context.objectRespawns.checkpointReward(map, chest));
        map.flushGameObject(chest);
    };
    loot.lootedForAll = () {
        if (refillVein(context, map, chest))
        {
            chest.loot = null;
            chest.lootState = GoLootState.ready;
            chest.despawnTimer = 0;
            context.objectRespawns.saveRefilledChest(map, chest);
            return;
        }
        chest.lootState = GoLootState.justDeactivated;
        map.wake(chest.guid);
    };
}

/// A vein refills until its minimum uses, then with a chance based on its uses and the opener's skill.
private bool refillVein(imported!"dmangos.world.core.worldenvironment".WorldEnvironment env, Map map, GameObject chest)
{
    import std.math : pow;
    import std.random : uniform;

    const least = chest.template_.chest.minRestock, most = chest.template_.chest.maxRestock;
    if (least == 0 || most <= least)
        return false;
    const uses = ++chest.gatherUses;
    if (uses >= most)
        return false;
    if (uses < least)
        return true;
    int required = 175;
    if (const lock = env.clientData.locks.lookup(chest.template_.chest.lock))
        required = lock.skill[0];
    const skill = float(chest.gatherSkill) / (required + 25);
    const chance = pow(0.8, 4.0 * uses / most);
    return uniform(0.0f, 100.0f, map.random) < 100 * chance + skill;
}

/// See the module documentation.
final class ObjectUse
{









    import dmangos.world.spells.auras : AuraInterrupt;
    import dmangos.protocol.unit : ServerStandStateUpdate;
    import dmangos.world.character.questhandlers : QuestGiver;
    import dmangos.world.creatures.npchandlers : GossipItem;




















    import dmangos.world.character : Character, PlayerDirectory;
    import dmangos.scripting.registry : ScriptRuntime;
    import dmangos.world.cluster.hooks : ClusterHooks;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.core.idsource : IdSource;
    import dmangos.world.core.scriptworld : ScriptWorld;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.bytes;

    private Character me;

    // What it uses of the world, handed at construction.
    private ClusterHooks cluster;
    private WorldContext context;
    private WorldEnvironment env;
    private IdSource ids;
    private PlayerDirectory players;
    private ScriptWorld scripting;
    private ScriptRuntime scripts;
    private void delegate(uint) triggerCinematic;

    ///
    this(Character me,
         ClusterHooks cluster,
         WorldContext context,
         WorldEnvironment env,
         IdSource ids,
         PlayerDirectory players,
         ScriptWorld scripting,
         ScriptRuntime scripts,
         void delegate(uint) triggerCinematic)
    {
        this.me = me;
        this.cluster = cluster;
        this.context = context;
        this.env = env;
        this.ids = ids;
        this.players = players;
        this.scripting = scripting;
        this.scripts = scripts;
        this.triggerCinematic = triggerCinematic;
    }

    import dmangos.world.spells.ids;
    import std.random : uniform;
    import dmangos.log : info;
    import dmangos.world.data.clientdata : LockEntry;
    import dmangos.world.objects.gameobject : GameObject, GameObjectType, goFlagLocked, goStateReady,
        GoLootState;
    import dmangos.world.character.loot : Loot, LootItem, Looter, questItems;
    import dmangos.protocol.opcodes;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.character.player : DeathState;
    import dmangos.world.character.quests : QuestState;
    import dmangos.world.spells.casting : SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.world.spells : SpellInfo;
    import dmangos.protocol.updatefields;

    /// How near (yards) a player must be to use most things.
    enum float interactionDistance = 5;

    /// A lock's key kinds, the lock types (`Lock.dbc`), and the skills of the lock types.
    enum uint lockKeyItem = 1, lockKeySkill = 2;
    enum uint lockPicklock = 1, lockHerbalism = 2, lockMining = 3, lockFishing = 19;
    enum uint skillLockpicking = 633, skillHerbalism = 182, skillMining = 186, skillFishing = 356;

    /// The skill that opens a lock type; 0 for none.
    static uint skillByLockType(uint lockType) pure nothrow @nogc @safe
    {
        switch (lockType)
        {
        case lockPicklock: return skillLockpicking;
        case lockHerbalism: return skillHerbalism;
        case lockMining: return skillMining;
        case lockFishing: return skillFishing;
        default: return 0;
        }
    }

    /// Within `interactionDistance` of the object (a little more for its size).
    bool withinInteraction(const GameObject go, float more = 0)
    {
        if (!me.map.questSpawnVisible(me.state, go.guid))
            return false;
        const a = me.state.position, b = go.position;
        // A chair from 3 yards of one of its seats (`MAX_SITCHAIRUSE_DISTANCE`, the 3.3.5a client's
        // `CGGameObject_C_Type_Chair::CanUseNow`, baaronz/decomp).
        if (go.type == GameObjectType.chair)
        {
            enum float chairReach = 3;
            const seat = nearestSeat(go);
            const dz = a.z - b.z;
            return (a.x - seat[0]) ^^ 2 + (a.y - seat[1]) ^^ 2 + dz * dz <= (chairReach + more) ^^ 2;
        }
        // 2.4.3: from the model's box, turned with the object and grown by the distance on every side (the client's
        // `CGGameObject_C_TypeBase::CheckRange`, 3.3.5a decomp; 2.4.3's GameObjectDisplayInfo.dbc has the box).
        if (go.type != GameObjectType.fishingNode)
            if (const display = env.clientData.gameObjectDisplays.lookup(go.template_.displayId))
            {
                import dmangos.world.objects.buildings : withinModel;

                return withinModel(*display, b, go.template_.size, a, interactionDistance + more);
            }
        // A fishing bobber may be used from a hundred yards (the client's `MAX_OBJ_INTEREST_RADIUS`).
        const base = go.type == GameObjectType.fishingNode ? 100.0f : interactionDistance;
        const reach = base + more + go.template_.size;
        return a.distanceSq(b) <= reach * reach;
    }

    /// The chair's seat nearest the player (x, y): its slots side by side across its width (its size).
    private float[2] nearestSeat(const GameObject go)
    {
        import std.math : cos, sin, PI;

        const t = go.template_;
        const slots = t.chair.slots > 0 ? t.chair.slots : 1;
        const at = go.position;
        const width = t.size;
        float[2] seat = [at.x, at.y];
        float best = float.max;
        foreach (i; 0 .. slots)
        {
            const offset = slots == 1 ? 0 : (i - (slots - 1) / 2.0f) * width / slots;
            const x = at.x + offset * cos(at.orientation + PI / 2), y = at.y + offset * sin(at.orientation + PI / 2);
            const d = (me.state.position.x - x) ^^ 2 + (me.state.position.y - y) ^^ 2;
            if (d < best)
            {
                best = d;
                seat = [x, y];
            }
        }
        return seat;
    }

    /**
     * Whether the client lets the player use `go` (the 3.3.5a client's `CGGameObject_C_TypeBase::CanUse`,
     * baaronz/decomp): not one hostile to the player, but a trap. (Its `GO_FLAG_INTERACT_COND` the client holds alone:
     * the data's objects with it, the Fathom Stone among them, are used without a quest's activation.)
     */
    private bool clientWouldUse(const GameObject go)
    {
        import dmangos.world.combat.relations : ReputationRank;

        if (go.type == GameObjectType.trap)
            return true;
        // One a unit made (a Lightwell, a portal) regards the player as its maker does, while its maker is here (the
        // client's `CGGameObject_C::ObjectReaction`); another, by its faction.
        if (const creator = go.values.get!OBJECT_FIELD_CREATED_BY)
        {
            import dmangos.world.combat.unit : UnitKind;

            if (creator == me.state.guid)
                return true;
            auto maker = me.map.unit(creator);
            if (maker.kind != UnitKind.none)
                return me.npcs.reactionsWith(maker.relating())[0] > ReputationRank.hostile;
        }
        const faction = go.values.get!GAMEOBJECT_FACTION;
        if (!faction)
            return true;
        return me.npcs.reactionsWith(faction)[0] > ReputationRank.hostile;
    }

    /// The client uses a game object: checked (near, usable), then used.
    @Handles(Opcode.CMSG_GAMEOBJ_USE, WorldState.inWorld)
    void handleGameObjectUse(const ClientGuid request)
    {
        if (me.state.deathState != DeathState.alive || me.transferring || me.crowdControl.charmed
            || !me.map.questSpawnVisible(me.state, request.guid))
            return;
        auto go = cast(GameObject) me.map.findObject(request.guid);
        if (go is null)
        {
            // Another node's object (its replica here): used there.
            import dmangos.world.session.inworld : ArrivalAction;

            ArrivalAction action;
            action.useObject = request.guid;
            me.actAtReplica(request.guid, action);
            return;
        }
        me.auras.interrupt(AuraInterrupt.interacting); // using it (CMaNGOS's `DoInteraction`)
        if (!withinInteraction(go, 2))
            return;
        // Never for these: generic objects are used by spells, and some may not be touched.
        const flags = go.values.get!GAMEOBJECT_FLAGS;
        if (go.type == GameObjectType.generic || (flags & goFlagNoInteract) || (go.doorOrButton && (flags & goFlagLocked)))
            return;
        if (!clientWouldUse(go))
            return;
        me.mounting.dismountToUse(go); // by hand, off the mount unless usable mounted (`dmangos.world.character.mounting`)
        import dmangos.world.instances.alterac : AlteracRules;
        if (auto copy = me.battlefield.current())
            if (auto valley = cast(AlteracRules) copy.rules)
                if (valley.beginBeaconUse(copy, me, go))
                    return;
        use(go);
    }

    /// 3.3.5a: the client tells of each object used, also of one it opens itself (a book: "Well Read").
    static if (isWotlk)
        @Handles(Opcode.CMSG_GAMEOBJ_REPORT_USE, WorldState.inWorld)
        void handleGameObjectReportUse(const ClientGuid request)
        {
            auto go = cast(GameObject) me.map.findObject(request.guid);
            if (go !is null && !me.crowdControl.charmed && withinInteraction(go, 2))
                me.state.countAchievement(CriteriaType.useGameObject, go.template_.entry);
        }

    static if (!isWotlk)
    {
        /// At a meeting stone: this player, or its party, waits for the stone's dungeon (`dmangos.world.social.meetingstone`).
        /// (3.3.5a's client has no meeting stone queue: its number is `CMSG_SET_SAVED_INSTANCE_EXTEND` there.)
        @Handles(Opcode.CMSG_MEETINGSTONE_JOIN, WorldState.inWorld)
        void handleMeetingStoneJoin(const ClientGuid request)
        {
            import dmangos.world.social.groupservice : GroupOp;

            auto go = cast(GameObject) me.map.findObject(request.guid);
            if (go is null || go.type != GameObjectType.meetingStone || !withinInteraction(go, 2))
                return;
            // Within the stone's levels (data 0 and 1: patch 1.5.0 raised them; docs/research/rules-verification.md, 612).
            const stone = go.template_.meetingStone;
            const minLevel = stone.minLevel, maxLevel = stone.maxLevel;
            if (me.state.level < minLevel || (maxLevel && me.state.level > maxLevel))
                return;
            me.grouping.groupCommand(GroupOp.meetingStoneJoin, 0, null, null, stone.area, me.state.classId);
        }

        /// The stone's window asks how this player stands in the queue.
        @Handles(Opcode.CMSG_MEETINGSTONE_INFO, WorldState.inWorld)
        void handleMeetingStoneInfo()
        {
            import dmangos.world.social.groupservice : GroupOp;

            me.grouping.groupCommand(GroupOp.meetingStoneInfo);
        }
    }

    /// Out of the meeting stone's queue.
    @Handles(Opcode.CMSG_MEETINGSTONE_LEAVE, WorldState.inWorld)
    void handleMeetingStoneLeave()
    {
        import dmangos.world.social.groupservice : GroupOp;

        me.grouping.groupCommand(GroupOp.meetingStoneLeave);
    }

    /// `go`'s script takes its use by this player, if it would (a school of fish's catch: the Strange Pool's Lurker
    /// Below).
    package(dmangos.world) bool scriptTakesUse(GameObject go)
    {
        return context.objectScripts.gameObjectUsed(go, me.map, me.state.guid);
    }

    /// This player uses a game object: what happens depends on its type.
    package(dmangos.world) void use(GameObject go, uint castItem = 0)
    {
        if (go.type == GameObjectType.fishingNode)
            return me.spells.fishing.useBobber(go);
        // A battleground's objective (a flag, a banner): its rules first.
        if (auto copy = me.battlefield.current())
        {
            if (copy.paused)
                return me.systemMessage("This battleground is paused.");
            if (copy.rules.objectUsed(copy, me.state.guid, go))
            {
                if (go.type != GameObjectType.spellCaster) // (a portal is no objective)
                    copy.pvpActive(me.state.guid);
                return;
            }
        }
        // World PvP's (Silithyst, Northpass's shrines).
        if (me.zonePvp.objectUsed(go))
            return;
        // Its script first: it may handle the use itself.
        if (context.objectScripts.gameObjectUsed(go, me.map, me.state.guid, castItem))
            return;
        import dmangos.world.creatures.dbscripts : DbScriptType;

        // Its scripts: the template's, and (doors, buttons, goobers) the spawn's; the user the source.
        scripting.startScript(DbScriptType.goTemplateUse, go.spawn.entry, me.map, me.state.guid, go.guid);
        if (go.type == GameObjectType.door || go.type == GameObjectType.button || go.type == GameObjectType.goober)
            scripting.startScript(DbScriptType.goUse, go.spawn.guid, me.map, me.state.guid, go.guid);
        springLinkedTrap(go);
        uint spellId;
        switch (go.type)
        {
        case GameObjectType.door, GameObjectType.button:
            go.useDoorOrButton(me.map);
            me.map.wake(go.guid);
            return;
        case GameObjectType.chest:
            // Its loot comes with the spell that opens it (`sendGameObjectLoot`); one without a lock is just done.
            if (!go.lockId && go.lootState == GoLootState.ready)
            {
                go.lootState = GoLootState.justDeactivated;
                me.map.wake(go.guid);
            }
            return;
        case GameObjectType.generic:
            go.lootState = GoLootState.justDeactivated;
            me.map.wake(go.guid);
            return;
        case GameObjectType.chair, GameObjectType.barberChair:
            return sitOnChair(go);
        case GameObjectType.summoningRitual: // `dmangos.world.objects.rituals`
            return me.rituals.joinRitual(go);
        case GameObjectType.meetingStone:
            // The client opens the stone's window and joins its queue (`handleMeetingStoneJoin`). A stone summoning a
            // group mate is patch 2.0.1's ("Meeting Stones now function similar to a Warlock Summon spell"), not 1.12's
            // (docs/research/rules-verification.md, 594): 2.4.3's summons the user's selected group mate, both of the
            // stone's levels, by Meeting Stone Summon's ritual (23598; CMaNGOS-tbc `GameObject::Use`).
            if (!meetingStoneSummons(go))
                return;
            spellId = 23598;
            break;
        case GameObjectType.questGiver:
        {
            // Its own gossip menu (`gossipID`, data 3) with its quests; without one, its quests alone.
            QuestGiver giver;
            const hasQuests = me.quests.giverNear(go.guid, 0, giver);
            if (const menu = go.template_.questGiver.gossip)
                return sendGameObjectGossip(go, menu, hasQuests ? &giver : null);
            if (hasQuests)
            {
                me.quests.prepareMenu(giver);
                me.quests.sendPreparedQuest(giver);
            }
            return;
        }
        case GameObjectType.goober:
        {
            const t = go.template_.goober;
            titanRuneDeviceUsed(me, go); // (3.3.5a's Mysterious Device)
            go.activateGoober(me.map);
            me.map.wake(go.guid);
            if (const event = t.event) // the dungeon's script, the event's database script
                scripting.scriptedEvent(event, me.map, me.state.guid, go.guid);
            if (t.page) // show the page
            {
                me.deliver(gameObjectPageText(go.guid));
            }
            // A quest objective: only while the quest it is for is under way.
            const questId = t.quest;
            if (questId > 0 && env.worldData.quests.quest(questId) !is null
                && me.quests.questState(questId) != QuestState.incomplete)
                return;
            rewardAtCast(go);
            spellId = t.spell;
            break;
        }
        case GameObjectType.spellCaster:
        {
            // A mage's portal, a Lightwell: its spell on its user, of its owner's party if it says (CMaNGOS's
            // `GAMEOBJECT_TYPE_SPELLCASTER` use); its charges spent, it is locked.
            const t = go.template_.spellCaster;
            if (go.values.hasAnyFlag!GAMEOBJECT_FLAGS(goFlagLocked))
                return;
            if (t.partyOnly && go.owner != me.state.guid && !groupedWith(go.owner))
                return;
            spellId = soulwellStone(go, t.spell);
            if (t.charges > 0 && ++go.casterUses >= t.charges)
            {
                go.values.addFlags!GAMEOBJECT_FLAGS(goFlagLocked);
                me.map.flushGameObject(go);
            }
            break;
        }
        case GameObjectType.camera:
            if (const cinematic = go.template_.camera.cinematic)
                triggerCinematic(cinematic);
            return;
        default:
            return;
        }
        // The spell it casts on its user.
        if (spellId)
            if (const spell = env.worldData.spells.spell(spellId))
                me.spells.castSpell(spell, SpellTargets(TargetFlags.unit, me.state.guid), Yes.triggered, 0);
    }

    /**
     * What `go`, a spell caster, casts for its `spell`: 2.4.3's Soulwell (34130), its warlock's Improved
     * Healthstone's stones (34149, 34150), as Create Healthstone's are.
     */
    private uint soulwellStone(GameObject go, uint spell)
    {
        import dmangos.world.combat.unit : UnitKind;

        enum uint soulwell = 34_130;
        static if (isTbc)
            if (spell == soulwell)
                if (auto owner = me.map.unit(go.owner))
                    if (owner.kind == UnitKind.player && owner.session.state !is null)
                        return owner.session.state.auras.find(18693) ? 34_150
                            : owner.session.state.auras.find(18692) ? 34_149 : spell;
        return spell;
    }

    /// 2.4.3: whether `go`, a meeting stone, summons the selected group mate: both within its levels (1.12's: never).
    private bool meetingStoneSummons(GameObject go)
    {
        static if (isTbc)
        {
            import dmangos.protocol.updatefields : UNIT_FIELD_TARGET;

            const stone = go.template_.meetingStone;
            const selected = me.state.values.get!UNIT_FIELD_TARGET;
            auto mate = players.onlinePlayer(selected);
            bool fits(uint level) { return level >= stone.minLevel && (!stone.maxLevel || level <= stone.maxLevel); }
            return mate !is null && selected != me.state.guid && groupedWith(selected) && fits(me.state.level)
                && fits(mate.state.level);
        }
        else
            return false;
    }

    /// Whether `guid` is in this player's group.
    private bool groupedWith(ulong guid)
    {
        return context.sameGroup(guid, me.state.guid);
    }

    /// A game object used counts for its quest objective, for the group near it too.
    void rewardAtCast(GameObject go)
    {
        me.quests.rewardPlayerAndGroupAtCast(go.guid, 0);
    }

    /// A chair (`GAMEOBJECT_TYPE_CHAIR`): to the nearest of its slots, sitting at its height. (3.3.5a's barber's chair:
    /// `sitInBarberChair`.)
    void sitOnChair(GameObject go)
    {
        if (go.type == GameObjectType.barberChair)
        {
            static if (isWotlk)
                sitInBarberChair(go);
            return;
        }
        enum ubyte standStateSitLowChair = 4;
        const t = go.template_;
        const at = go.position;
        const seat = nearestSeat(go);
        import dmangos.world.objects.movement : Position;

        me.travel.teleportTo(me.state.mapId, Position(seat[0], seat[1], at.z, at.orientation)); // a teleport on the same map
        const state = cast(ubyte)(standStateSitLowChair + t.chair.height);
        me.state.values.setByte!UNIT_FIELD_BYTES_1(0, state);
        me.deliver(packet(ServerStandStateUpdate(state)));
        me.flushPlayerChanges();
    }

    private ulong barberChair; // 3.3.5a: the barber's chair it sat in last

    /**
     * 3.3.5a's barber's chair (`GAMEOBJECT_TYPE_BARBER_CHAIR`, data0 its height): sat in, the barber shop opens.
     * The client refuses one while shapeshifted (baaronz/decomp `CGGameObject_C_Type_BarberChair::CanUseNow`).
     */
    void sitInBarberChair(GameObject go)
    {
        import dmangos.world.objects.movement : Position;

        enum ubyte standStateSitLowChair = 4;
        const at = go.position;
        me.travel.teleportTo(me.state.mapId, Position(at.x, at.y, at.z, at.orientation)); // a teleport on the same map
        const state = cast(ubyte)(standStateSitLowChair + go.template_.chair.slots); // (data0: the height)
        me.state.values.setByte!UNIT_FIELD_BYTES_1(0, state);
        me.deliver(packet(ServerStandStateUpdate(state)));
        me.flushPlayerChanges();
        barberChair = go.guid;
        me.deliver(enableBarberShop());
    }

    static if (isWotlk)
        /**
         * 3.3.5a's barber shop: the styles bought (`BarberShopStyle.dbc`, of the player's race and sex) at their price,
         * as the client works it out (baaronz/decomp `CGBarberShop::GetTotalCost`): the level's price
         * (`gtBarberShopCostBase`) times the hair style's share if it changed, else half for the hair colour alone;
         * the facial hair's and skin colour's shares beside. Bought in the chair it sat in, it stands up.
         */
        @Handles(Opcode.CMSG_ALTER_APPEARANCE, WorldState.inWorld)
        void handleAlterAppearance(const ClientAlterAppearance request)
        {
            import dmangos.protocol.gameobject : barberShopResult;
            import dmangos.world.core.money : Copper;

            enum uint hairType = 0, facialHairType = 2, skinColorType = 3, resultBought = 0, resultTooPoor = 1,
                resultNotSitting = 2;
            enum ubyte standStateStand = 0;
            const p = me.state;
            const(BarberShopStyleEntry)* style(uint id, uint type)
            {
                const s = env.clientData.barberShopStyles.lookup(id);
                return s !is null && s.type == type && s.race == p.data.race && s.sex == p.data.gender ? s : null;
            }
            const hair = style(request.hairStyle, hairType), facial = style(request.facialHair, facialHairType);
            const skin = request.skinColor ? style(request.skinColor, skinColorType) : null;
            if (hair is null || facial is null || (request.skinColor && skin is null) || request.hairColor > 0xFF)
                return;
            auto chair = cast(GameObject) me.map.findObject(barberChair);
            if (chair is null || p.values.getByte!UNIT_FIELD_BYTES_1(0) == standStateStand
                    || chair.position.distanceSq2d(p.position) > 3.0f * 3.0f)
                return me.deliver(barberShopResult(resultNotSitting));
            const bytes = p.values.get!PLAYER_BYTES, bytes2 = p.values.get!PLAYER_BYTES_2;
            const table = env.worldData.gameTables.barberShopCostBase;
            const base = p.data.level >= 1 && p.data.level <= table.length ? cast(int) table[p.data.level - 1] : 0;
            int cost;
            if (hair.data != ((bytes >> 16) & 0xFF))
                cost = cast(int)(base * hair.costModifier);
            else if (request.hairColor != bytes >> 24)
                cost = cast(int)(base * 0.5f);
            if (facial.data != (bytes2 & 0xFF))
                cost += cast(int)(base * facial.costModifier);
            if (skin !is null && skin.data != (bytes & 0xFF))
                cost += cast(int)(base * skin.costModifier);
            if (!me.state.canAfford(Copper(cost)))
                return me.deliver(barberShopResult(resultTooPoor));
            me.state.pay(Copper(cost));
            const newBytes = (skin !is null ? skin.data & 0xFF : bytes & 0xFF) | (bytes & 0xFF00)
                | (hair.data & 0xFF) << 16 | request.hairColor << 24;
            const newBytes2 = (bytes2 & ~0xFFu) | (facial.data & 0xFF);
            me.state.values.set!PLAYER_BYTES(newBytes);
            me.state.values.set!PLAYER_BYTES_2(newBytes2);
            me.state.data.playerBytes = newBytes;
            env.worldDatabase.saveAppearance(p.data.guid, newBytes, newBytes2);
            me.deliver(barberShopResult(resultBought));
            me.state.countAchievement(CriteriaType.visitBarber, 0);
            me.state.values.setByte!UNIT_FIELD_BYTES_1(0, standStateStand);
            me.deliver(packet(ServerStandStateUpdate(standStateStand)));
            barberChair = 0;
            me.flushPlayerChanges();
        }

    // -----------------------------------------------------------------------
    // Locks: whether a spell opens one, and opening it
    // -----------------------------------------------------------------------

    /**
     * Whether effect `i` of `spell` opens lock `lockId`: the key item it was cast with,
     * or the lock type the effect opens and enough of its skill (the effect's points at the skill's rank). Gives the
     * skill and the values the skill-up needs.
     */
    package(dmangos.world) SpellCastResult canOpenLock(const(SpellInfo)* spell, size_t i, uint lockId, uint castItem, out uint skillId,
        out int required, out int skillValue)
    {
        import dmangos.world.spells.casting : effectValue;
        import dmangos.world.vehicles.vehicle : canOpenFromVehicle, openFromVehicle;

        if (isWotlk && spell.id == openFromVehicle && (!lockId || !canOpenFromVehicle(me)))
            return SpellCastResult.badTargets;
        if (!lockId)
            return SpellCastResult.ok;
        const lock = env.clientData.locks.lookup(lockId);
        if (lock is null)
            return SpellCastResult.badTargets;
        bool needsKey;
        foreach (j; 0 .. 8)
            switch (lock.type[j])
            {
            case lockKeyItem:
                if (lock.index[j] && castItem == lock.index[j])
                    return SpellCastResult.ok;
                needsKey = true;
                break;
            case lockKeySkill:
                needsKey = true;
                if (cast(uint) spell.miscValue[i] != lock.index[j])
                    continue;
                skillId = skillByLockType(lock.index[j]);
                if (skillId)
                {
                    required = lock.skill[j];
                    // The effect's value at the player's rank in the skill, as five "levels" a point
                    // (`Player::GetSpellRank`): about the skill itself. Pick Lock (1804: 4 + 5 a level from 1) at
                    // lockpicking 150 is 150, Mining (2575: 0 + 5 a level) at mining 1 is 0, not the character's
                    // level's 300. A key (an item's cast) is its own value alone.
                    const rank = castItem ? 0 : me.state.skillValue(skillId)[0];
                    skillValue = effectValue(*spell, i, rank / 5, 0);
                    if (skillValue < required)
                        return SpellCastResult.lowCastLevel;
                }
                return SpellCastResult.ok;
            default:
                break;
            }
        return needsKey ? SpellCastResult.badTargets : SpellCastResult.ok;
    }

    /// Whether a spell may be cast at a game object: there, near, not in use, and its lock opened.
    package(dmangos.world) SpellCastResult checkTarget(const(SpellInfo)* spell, const ref SpellTargets targets,
        uint castItem)
    {
        enum uint openLock = 33, openLockItem = 59;
        if (!targets.gameObject)
            return SpellCastResult.ok;
        auto go = cast(GameObject) me.map.findObject(targets.gameObject);
        if (go is null)
            return SpellCastResult.badTargets;
        import dmangos.scripting.api : ObjectFlag;

        if (go.type == GameObjectType.trap && ((go.values.get!GAMEOBJECT_FLAGS & ObjectFlag.noInteract)
            || !me.map.seesTrap(me.state, go.guid, go.position)))
            return SpellCastResult.badTargets;
        if ((go.values.get!GAMEOBJECT_FLAGS & ObjectFlag.noInteract)
            && scripts.rule(spell.id).requiresUsableObject)
            return SpellCastResult.badTargets;
        if (!withinInteraction(go, 5))
            return SpellCastResult.outOfRange;
        foreach (i; 0 .. 3)
            if (spell.effect[i] == openLock || spell.effect[i] == openLockItem)
            {
                if (go.type == GameObjectType.chest && go.lootState != GoLootState.ready && go.loot is null)
                    return SpellCastResult.chestInUse;
                uint skill;
                int required, value;
                const result = canOpenLock(spell, i, go.lockId, castItem, skill, required, value);
                if (result != SpellCastResult.ok)
                    return result;
            }
        return SpellCastResult.ok;
    }

    /// A spell opens a game object's lock: a skill-up the first time, then `sendGameObjectLoot`.
    package(dmangos.world) void openLock(const(SpellInfo)* spell, size_t i, ulong target, uint castItem)
    {
        auto go = cast(GameObject) me.map.findObject(target);
        if (go is null || !me.map.questSpawnVisible(me.state, target))
            return;
        uint skillId;
        int required, value;
        if (canOpenLock(spell, i, go.lockId, castItem, skillId, required, value) != SpellCastResult.ok)
            return;
        if (skillId && go.loot is null && me.state.guid !in go.skilledUp)
            if (const pure_ = me.state.skillValue(skillId)[0])
            {
                updateGatherSkill(skillId, pure_, required);
                go.skilledUp[me.state.guid] = true;
            }
        enum disarmTrap = 4; // LockType from Lock.dbc
        if (go.type == GameObjectType.trap && spell.miscValue[i] == disarmTrap)
        {
            import dmangos.scripting.api : ObjectFlag;

            if ((go.values.get!GAMEOBJECT_FLAGS & ObjectFlag.noInteract) || !me.map.seesTrap(me.state, go.guid, go.position)
                || context.gameObjectTrapDisarmed(go, me.map, me.state.guid))
                return;
            if (go.owner)
                me.map.removeObject(go.guid);
            else
                me.map.gameObjectUsedUp(go);
            return;
        }
        sendGameObjectLoot(go, castItem);
    }

    /// A treasure chest (the "Treasure" faction, a lock of the treasure type) opened: the hostile creatures within 10 yards
    /// that see the player and are free to act attack it (vmangos 2ba8c25 and 033b4dc; no other source).
    private void alarmGuards(GameObject go)
    {
        import dmangos.world.combat.relations : canAttack, isEnemy;
        import dmangos.world.core.defines : UnitFlags;

        enum uint treasureFaction = 77, lockTreasure = 6;
        enum float earshot = 10;
        const lock = env.clientData.locks.lookup(go.lockId);
        if (go.template_.faction != treasureFaction || lock is null)
            return;
        bool treasure;
        foreach (j, kind; lock.type)
            treasure |= kind == lockKeySkill && lock.index[j] == lockTreasure;
        if (!treasure)
            return;
        enum uint helpless = UnitFlags.stunned | UnitFlags.confused | UnitFlags.fleeing | UnitFlags.pacified;
        auto thief = me.map.unit(me.state.guid);
        foreach (guard; me.map.creaturesNear(go.position, earshot))
        {
            if (!guard.alive || guard.ai is null || guard.ai.evading || guard.ai.inCombat || guard.petOwner
                    || (guard.values.unitFlags & helpless) || guard.position.distanceSq(go.position) > earshot ^^ 2)
                continue;
            const self = guard.ai.relatingOf, other = thief.relating;
            if (canAttack(self, other, env.clientData) && isEnemy(self, other, env.clientData)
                    && me.map.inLineOfSight(guard.position, me.state.position))
                guard.ai.attackedBy(thief);
        }
    }

    /// After its lock opened: doors, buttons and goobers are used; a chest's loot opens.
    void sendGameObjectLoot(GameObject go, uint castItem = 0)
    {
        switch (go.type)
        {
        case GameObjectType.door, GameObjectType.button, GameObjectType.questGiver, GameObjectType.spellFocus,
                GameObjectType.goober:
            return use(go, castItem);
        case GameObjectType.chest:
            use(go, castItem);
            break;
        default:
            return;
        }
        if (go.loot is null)
        {
            if (go.lootState != GoLootState.ready)
                return;
            go.loot = makeLoot(go);
            go.lootState = GoLootState.activated;
            alarmGuards(go);
            context.objectRespawns.saveOpenedChest(me.map, go);
            me.map.wake(go.guid);
            go.loot.beginQuestLootChecks(me.map.id, &ids.nextGameplaySequence, cluster.sendQuestLootCheck);
            if (go.loot is null)
                return;
        }
        if (me.looting.lootTarget && me.looting.lootTarget != go.guid)
            if (auto other = me.looting.lootOf(me.looting.lootTarget))
                other.release(me);
        me.looting.recheckQuestLoot(go.loot);
        me.looting.recheckRemoteMasterLoot(go.loot);
        go.loot.showContentTo(me);
    }

    /**
     * A game object's gossip menu `menuId` (a quest giver's `gossipID`): its text (by its conditions), the
     * options whose conditions are met (only talk and quest options serve a game object), and its quests.
     */
    private void sendGameObjectGossip(GameObject go, uint menuId, const(QuestGiver)* giver)
    {
        import dmangos.world.creatures.npcdata : GossipOption;
        import dmangos.world.session.packets : ServerGossipMessage;

        const npcs = env.worldData.npcs;
        me.npcs.gossipMenuId = menuId;
        me.npcs.gossipItems = null;
        me.npcs.scriptGossipShown = false;
        foreach (ref option; npcs.options.get(menuId, null))
        {
            if (option.optionId != GossipOption.gossip && option.optionId != GossipOption.questGiver)
                continue;
            if (option.conditionId && !me.npcs.conditionMet(option.conditionId, null))
                continue;
            string text = option.text, box = option.boxText;
            if (const broadcast = option.broadcastText in npcs.broadcastTexts)
                text = broadcast.text(false);
            if (const broadcast = option.boxBroadcastText in npcs.broadcastTexts)
                box = broadcast.text(false);
            me.npcs.gossipItems ~= GossipItem(option.icon, text, option.optionId, box, option.boxCoded, option.actionMenuId,
                option.actionPoiId, option.actionScriptId, option.boxMoney, option.id);
        }
        me.quests.questMenu = null;
        if (giver !is null)
            me.quests.prepareMenu(*giver);
        ServerGossipMessage message;
        message.guid = go.guid;
        message.textId = me.npcs.gossipTextId(menuId, null, go.guid);
        foreach (i, ref item; me.npcs.gossipItems)
            message.items ~= item.line(i);
        message.quests = me.quests.questMenu.dup;
        capEntries(message);
        me.send(message);
    }

    /// The player picked option `index` of a game object's menu: its script, its next menu or point of interest.
    package(dmangos.world) void onGossipSelect(GameObject go, uint index)
    {
        import dmangos.world.creatures.dbscripts : DbScriptType, ScriptUnique;
        import dmangos.world.creatures.npcdata : GossipOption;

        if (index >= me.npcs.gossipItems.length)
            return;
        if (me.npcs.scriptGossipShown) // its script's menu: the option's action is the script's
        {
            import dmangos.scripting.api : EntityRef, GossipSelect;

            if (me.npcs.scriptGossipFrom != go.guid || index >= me.npcs.scriptGossipActions.length)
                return; // (another menu may have been shown since, longer than the script's: as a creature's)
            const action = me.npcs.scriptGossipActions[index];
            me.npcs.closeGossip();
            context.objectScripts.raiseObject(go, me.map, GossipSelect(EntityRef(me.state.guid), 0, index, action));
            return;
        }
        const item = me.npcs.gossipItems[index];
        {
            // Its script hears of a choice in the database's menu too (the Archivum Console, an Ice Stone).
            import dmangos.scripting.api : EntityRef, GossipSelect;

            if (context.objectScripts.raiseObject(go, me.map,
                    GossipSelect(EntityRef(me.state.guid), me.npcs.gossipMenuId, item.id)))
                return;
        }
        // The player the source, the object the target (`Player::OnGossipSelect`).
        if (item.actionScript)
            scripting.startScript(DbScriptType.gossip, item.actionScript, me.map, me.state.guid, go.guid,
                ScriptUnique.byTarget);
        if (item.optionId == GossipOption.questGiver)
        {
            QuestGiver giver;
            if (me.quests.giverNear(go.guid, 0, giver))
            {
                me.quests.prepareMenu(giver);
                me.quests.sendPreparedQuest(giver);
            }
            return;
        }
        if (item.actionPoi)
            me.npcs.sendPointOfInterest(item.actionPoi);
        if (item.actionMenu > 0)
        {
            QuestGiver giver;
            const hasQuests = go.type == GameObjectType.questGiver && me.quests.giverNear(go.guid, 0, giver);
            sendGameObjectGossip(go, item.actionMenu, hasQuests ? &giver : null);
        }
        else if (item.actionMenu < 0)
        {
            me.npcs.closeGossip();
            me.quests.talkedToCreature(go.template_.entry, go.guid); // as CMaNGOS does for any gossip source
        }
    }

    /**
     * A button, chest, spell focus or goober with a linked trap (`linkedTrapId`): used, its trap springs on
     * the user, the trap of that entry standing at it (half a yard) if there is one, else its spell directly.
     */
    private void springLinkedTrap(GameObject go)
    {
        import dmangos.world.objects : HighGuid;

        uint trapEntry;
        switch (go.type)
        {
        case GameObjectType.button: trapEntry = go.template_.button.linkedTrap; break;
        case GameObjectType.chest: trapEntry = go.template_.chest.linkedTrap; break;
        case GameObjectType.spellFocus: trapEntry = go.template_.spellFocus.linkedTrap; break;
        case GameObjectType.goober: trapEntry = go.template_.goober.linkedTrap; break;
        default: return;
        }
        const trapTemplate = trapEntry ? trapEntry in env.worldData.gameObjectTemplates : null;
        if (trapTemplate is null || trapTemplate.type != GameObjectType.trap)
            return;
        GameObject trap;
        const at = go.position;
        foreach (o; me.map.objectsNear(at, 1))
            if (auto other = cast(GameObject) o)
                if (other !is go && other.spawn.entry == trapEntry)
                {
                    const p = other.position;
                    if (p.distanceSq(at) <= 0.25f)
                    {
                        trap = other;
                        break;
                    }
                }
        if (trap !is null)
            return context.trapSprung(me.map, me, trap);
        if (const spell = trapTemplate.trap.spell)
            me.spells.castTriggeredAt(spell, me.state.guid);
    }

    /// A chest's loot: its template's items, with the loot rights of a group as a corpse has them.
    Loot makeLoot(GameObject go)
    {
        import dmangos.world.character : Character;
        import dmangos.world.objects.gameobjecthandlers : bindChestLoot;

        auto loot = new Loot(go.guid, null);
        go.gatherSkill = me.state.skillValue(skillMining)[0];
        bindChestLoot(context, me.map, go, loot);
        me.looting.setLootRights(loot, go.position);
        if (const id = go.lootId)
            if (const template_ = env.worldData.loot.gameObject[id])
            {
                bool meets(uint condition)
                {
                    return me.npcs.conditionMet(condition);
                }

                bool allowed(ulong guid, const LootItem item)
                {
                    auto owner = players.onlinePlayer(guid);
                    if (item.quest)
                        return owner !is null && owner.quests.hasForItem(item.itemId);
                    return item.condition == 0 || (owner !is null && owner.npcs.conditionMet(item.condition));
                }

                loot.fill(template_, env.worldData.loot, env.worldData.items, me.map.random, &meets, &allowed);
            }
        go.despawnTimer = 5 * 60 * 1000; // gone 5 minutes after opening even if not emptied
        return loot;
    }

    /**
     * Herbalism, lockpicking and mining may rise by one, likelier the
     * nearer the skill is to the lock's (with the grey, green and yellow levels
     * 100, 50 and 25 above it).
     */
    package(dmangos.world) void updateGatherSkill(uint skill, uint value, int redLevel, int multiplier = 1)
    {
        enum uint skillSkinning = 393;
        if (skill != skillHerbalism && skill != skillLockpicking && skill != skillMining && skill != skillSkinning)
            return;
        if (redLevel == 1)
            redLevel = 5; // what starts at 1 stops at 105, not 101
        // The chance in percent: grey 0, green 25, yellow 75, orange 100.
        int chance;
        if (value >= redLevel + 100)
            chance = 0;
        else if (value >= redLevel + 50)
            chance = 250;
        else if (value >= redLevel + 25)
            chance = 750;
        else
            chance = 1000;
        updateSkillPro(skill, chance * multiplier, 1);
    }

    /// A skill-up: by `chance` in a thousand, `step` more up to its maximum (and saved).
    package(dmangos.world) bool updateSkillPro(uint skill, int chance, uint step)
    {
        if (chance <= 0)
            return false;
        const current = me.state.skillValue(skill);
        if (!current[1] || !current[0] || current[0] >= current[1])
            return false;
        if (uniform!"[]"(1, 1000, me.map.random) > chance)
            return false;
        const value = cast(ushort)(current[0] + step > current[1] ? current[1] : current[0] + step);
        me.gmActions.applySkill(skill, value, current[1]);
        return true;
    }

    // -----------------------------------------------------------------------
    // Quests
    // -----------------------------------------------------------------------

    /**
     * Whether a game object is active for this player's quests: a chest with loot one of them asks for, or a
     * goober whose quest is under way (or one that counts for a quest's objective).
     */
    package(dmangos.world) bool activatesForQuest(const GameObject go)
    {
        if (me.state is null)
            return false;
        const t = go.template_;
        switch (go.type)
        {
        case GameObjectType.chest:
            if (const id = go.lootId)
                if (const template_ = env.worldData.loot.gameObject[id])
                    foreach (item; questItems(template_))
                        if (me.quests.hasForItem(item))
                            return true;
            return false;
        case GameObjectType.goober:
            if (t.goober.quest > 0 && me.quests.questState(t.goober.quest) == QuestState.incomplete)
                return true;
            return me.quests.needsCreatureOrGo(-cast(int) t.entry);
        default:
            return false;
        }
    }
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

/**
 * A door used opens and closes again after its time. An herb (a consumable chest locked for
 * herbalism) opened by the herb gathering spell: the skill checked, raised the first time, the
 * loot shown and taken; emptied, it is gone, and comes back after its respawn time. A goober
 * counts for the quest that needs it.
 */
unittest
{
    import dmangos.world.objects.gameobject : autoCloseSecond;
    import core.time : MonoTime, msecs, seconds;
    import std.algorithm.searching : canFind;
    import dmangos.bytes : ByteWriter;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : lockFormat;
    import dmangos.world.objects.gameobject;
    import dmangos.world.character.loot : lootRow;
    import dmangos.world.objects.movement : Position;
    import dmangos.protocol.opcodes;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.character.quests : Quest, QuestState, QuestStatus, specialKillOrCast;
    import dmangos.world.spells.casting : SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.protocol.spell : castResultPacket;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.protocol.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    enum uint herbLock = 99, herbLoot = 500, gather = 2366, herbalism = 182, thoriumLock = 400, mine = 2575, mining = 186,
        blackwoodLock = 93, opening = 6477;
    // Lock: id, 8 types, 8 indexes, 8 skills, 8 skipped. Peacebloom's (Lock.dbc 29): herbalism (type 2) at 0; and
    // Small Thorium Vein's (400): mining (3) at 245.
    auto lockRow = new uint[lockFormat.length], thoriumRow = new uint[lockFormat.length], blackwoodRow = new uint[lockFormat.length];
    lockRow[0] = herbLock;
    lockRow[1] = 2;
    lockRow[9] = 2;
    lockRow[17] = 0;
    thoriumRow[0] = thoriumLock;
    thoriumRow[1] = 2;
    thoriumRow[9] = 3;
    thoriumRow[17] = 245;
    blackwoodRow[0] = blackwoodLock;
    blackwoodRow[2] = 2;
    blackwoodRow[10] = 12;
    context.editClientData.locks = typeof(context.editClientData.locks).parse(buildDbc(lockFormat, [lockRow, thoriumRow, blackwoodRow]), "Lock.dbc");
    // Herb Gathering and Mining as spell_template has them (2366, 2575: base points -1, dice 1, 5 points a level).
    foreach (id, lockType; [gather: 2, mine: 3])
    {
        context.worldData.spells.byId[id] = testSpell(id, 33, 26, 0);
        with (*context.worldData.spells.edit(id))
        {
            miscValue[0] = lockType;
            casting.realPointsPerLevel[0] = 5;
            casting.dmgClass = DamageClass.none;
        }
    }
    context.worldData.spells.byId[opening] = testSpell(opening, 33, 23, 0);
    context.worldData.spells.edit(opening).miscValue[0] = 12;
    context.worldData.loot.gameObject.add(herbLoot, lootRow(itemJerky, 100, 0, 1, 1, 0));

    GameObjectTemplate door = {entry: 9001, type: GameObjectType.door, displayId: 1, name: "Door"};
    door.data[2] = 2 * autoCloseSecond; // closes after 2 s
    GameObjectTemplate herb = {entry: 9002, type: GameObjectType.chest, displayId: 2, name: "Peacebloom"};
    herb.data[0] = herbLock;
    herb.data[1] = herbLoot;
    herb.data[3] = 1; // consumable
    GameObjectTemplate idol = {entry: 9003, type: GameObjectType.goober, displayId: 3, name: "Idol"};
    idol.data[3] = autoCloseSecond;
    context.worldData.gameObjectTemplates[9001] = door;
    context.worldData.gameObjectTemplates[9002] = herb;
    context.worldData.gameObjectTemplates[9003] = idol;
    context.worldData.gameObjectSpawns ~= [GameObjectSpawn(90001, 9001, 0, -8949, -131, 83.53f),
        GameObjectSpawn(90002, 9002, 0, -8950, -133, 83.53f, 0, [0, 0, 0, 0], 60),
        GameObjectSpawn(90003, 9003, 0, -8951, -131, 83.53f)];

    // At level 60: the skill counts, not the level.
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.player,
        raceHuman, 0, 60);
    anduin.read();
    auto me = cast(PlayerState) anduin.session.state;
    me.spells ~= [gather, mine, opening];
    auto map = context.map(0);
    GameObject[3] gos;
    foreach (i; 0 .. 3)
    {
        gos[i] = context.objectFactory.make(context.worldData.gameObjectSpawns[$ - 3 + i]);
        map.addObject(gos[i]);
    }
    anduin.read();
    void tick(int ms)
    {
        now += ms.msecs;
        anduin.session.update(ms.msecs);
        map.update(ms.msecs);
        context.update(now);
    }

    // The door: open, then closed after its 2 seconds.
    anduin.write(Opcode.CMSG_GAMEOBJ_USE, ClientGuid(gos[0].guid));
    assert(gos[0].goState == goStateActive && gos[0].lootState == GoLootState.activated);
    tick(1000);
    assert(gos[0].goState == goStateActive);
    tick(1500);
    assert(gos[0].goState == goStateReady && gos[0].lootState == GoLootState.ready, "closed again");

    // A script opens it by its spawn for 20 seconds (`ScriptCommand.openDoor`); opening it again does nothing.
    {
        import dmangos.world.creatures.dbscripts : DbScriptStep, DbScriptType, ScriptCommand;

        DbScriptStep open = {id: 600, command: ScriptCommand.openDoor, datalong: 90001, datalong2: 20};
        DbScriptStep again = {id: 600, delay: 100, command: ScriptCommand.openDoor, datalong: 90001, datalong2: 20};
        context.worldData.dbScripts.add(DbScriptType.relay, open);
        context.worldData.dbScripts.add(DbScriptType.relay, again);
        context.startScript(DbScriptType.relay, 600, map, me.guid, 0);
        context.dbScripts.updateScripts(0);
        assert(gos[0].goState == goStateActive);
        map.update(10.msecs); // ticking from the next update on
        context.dbScripts.updateScripts(100);
        map.update(19_000.msecs);
        assert(gos[0].goState == goStateActive, "open for its 20 seconds");
        map.update(1500.msecs);
        assert(gos[0].goState == goStateReady, "and closed after them");
    }

    // The herb: no herbalism, no picking.
    ubyte[] gatherAt(ulong go, uint spell = gather)
    {
        ByteWriter w;
        w.put(spell);
        SpellTargets t;
        t.mask = TargetFlags.gameObject;
        t.gameObject = go;
        t.write(w);
        return w.data.dup;
    }
    anduin.read();
    // A thorium vein (a chest with its lock stands in) at mining 1, level 60: "requires 245", the skill's 0 against it
    // (not the level's 300).
    {
        GameObjectTemplate vein = {entry: 9004, type: GameObjectType.chest, displayId: 4, name: "Small Thorium Vein"};
        vein.data[0] = thoriumLock;
        context.worldData.gameObjectTemplates[9004] = vein;
        context.worldData.gameObjectSpawns ~= GameObjectSpawn(90004, 9004, 0, -8950, -132, 83.53f);
        auto go = context.objectFactory.make(context.worldData.gameObjectSpawns[$ - 1]);
        map.addObject(go);
        anduin.read();
        me.setSkill(mining, 1, 75);
        anduin.write(Opcode.CMSG_CAST_SPELL, gatherAt(go.guid, mine));
        const refused = anduin.read();
        assert(!opcodesOf(refused).canFind(Opcode.SMSG_LOOT_RESPONSE)
            && bodyOf(refused, Opcode.SMSG_CAST_RESULT) == castResultPacket(mine, SpellCastResult.lowCastLevel).body_,
            "mining 1 against 245");
    }
    // With herbalism 1: the loot, and a skill-up (sure at that level).
    me.setSkill(herbalism, 1, 75);
    anduin.write(Opcode.CMSG_CAST_SPELL, gatherAt(gos[1].guid));
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_LOOT_RESPONSE));
    assert(me.skillValue(herbalism) == [2, 75], "a skill-up");
    ByteWriter slot;
    slot.put(ubyte(0));
    anduin.write(Opcode.CMSG_AUTOSTORE_LOOT_ITEM, slot.data);
    anduin.write(Opcode.CMSG_LOOT_RELEASE, ClientGuid(gos[1].guid));
    assert(me.inventory.count(itemJerky) >= 1);
    tick(100);
    assert(map.findObject(gos[1].guid) is null && context.objectRespawns.gameObjectAwaitingRespawn(90002), "picked: gone");
    now += 61.seconds;
    tick(1000);
    assert(map.findObject(gos[1].guid) !is null, "back after its minute");

    // A herb that may be gathered two or three times (its least and most opens): full again after the first.
    {
        auto again = cast(GameObject) map.findObject(gos[1].guid);
        GameObjectTemplate t = cast() *again.template_;
        t.data[4] = 2;
        t.data[5] = 3;
        context.worldData.gameObjectTemplates[9002] = t;
        again.template_ = 9002 in context.worldData.gameObjectTemplates;
        uint picks;
        while (map.findObject(gos[1].guid) !is null && picks < 5)
        {
            anduin.write(Opcode.CMSG_CAST_SPELL, gatherAt(gos[1].guid));
            assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_LOOT_RESPONSE), "full");
            anduin.write(Opcode.CMSG_AUTOSTORE_LOOT_ITEM, slot.data);
            anduin.write(Opcode.CMSG_LOOT_RELEASE, ClientGuid(gos[1].guid));
            tick(100);
            ++picks;
            if (picks == 1)
                assert(map.findObject(gos[1].guid) !is null && again.lootState == GoLootState.ready, "filled again");
        }
        assert(picks >= 2 && picks <= 3, "two or three times");
    }

    // Blackwood food stores use ordinary quest loot even with their old Classic-DB script name.
    {
        enum uint nutStores = 175329, quest = 4763, foodLoot = 12811;
        GameObjectTemplate chest = {entry: nutStores, type: GameObjectType.chest, displayId: 2};
        chest.data[0] = blackwoodLock;
        chest.data[1] = foodLoot;
        context.worldData.gameObjectTemplates[nutStores] = chest;
        context.worldData.gameObjectScriptNames[nutStores] = "go_furbolg_food";
        context.worldData.loot.gameObject.add(foodLoot, lootRow(itemJerky, -100, 0, 1, 1, 0));
        const spawn = GameObjectSpawn(90006, nutStores, 0, -8950, -133, 83.53f);
        auto food = context.objectFactory.make(spawn);
        map.addObject(food);
        assert(!food.behaviour, "food stores have no script to summon a warrior");

        const before = me.inventory.count(itemJerky);
        Quest needsFood = {id: quest, method: 2, reqItemId: [itemJerky, 0, 0, 0], reqItemCount: [before + 1, 0, 0, 0]};
        context.worldData.quests.quests[quest] = needsFood;
        anduin.session.character.quests.add(context.worldData.quests.quests[quest]);
        anduin.read();
        anduin.write(Opcode.CMSG_CAST_SPELL, gatherAt(food.guid, opening));
        assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_LOOT_RESPONSE));
        anduin.write(Opcode.CMSG_AUTOSTORE_LOOT_ITEM, slot.data);
        anduin.write(Opcode.CMSG_LOOT_RELEASE, ClientGuid(food.guid));
        assert(me.inventory.count(itemJerky) == before + 1);
    }

    // The idol: a quest asks for it to be used; its use counts, and it sparkles while it does.
    Quest q = {id: 9100, method: 2, specialFlags: specialKillOrCast};
    q.reqCreatureOrGoId[0] = -9003;
    q.reqCreatureOrGoCount[0] = 1;
    context.worldData.quests.quests[9100] = q;
    me.questStatus[9100] = QuestStatus(9100, QuestState.incomplete);
    me.values.set!PLAYER_QUEST_LOG_1_1(9100u);
    assert(anduin.session.character.objects.activatesForQuest(gos[2]));
    anduin.read();
    anduin.write(Opcode.CMSG_GAMEOBJ_USE, ClientGuid(gos[2].guid));
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_QUESTUPDATE_ADD_KILL));
    assert(me.questStatus[9100].mobCount[0] == 1 && !anduin.session.character.objects.activatesForQuest(gos[2]));

    // A wanted poster: it gives its quest, which is taken from it.
    GameObjectTemplate poster = {entry: 9004, type: GameObjectType.questGiver, displayId: 4, name: "Wanted!"};
    context.worldData.gameObjectTemplates[9004] = poster;
    context.worldData.gameObjectSpawns ~= GameObjectSpawn(90004, 9004, 0, -8950, -131, 83.53f);
    auto board = context.objectFactory.make(context.worldData.gameObjectSpawns[$ - 1]);
    map.addObject(board);
    Quest bounty = {id: 9200, method: 2, maxLevel: 60, title: "Bounty"};
    context.worldData.quests.quests[9200] = bounty;
    context.worldData.quests.gameObjectStarts[9004] = [9200];
    anduin.read();
    anduin.write(Opcode.CMSG_GAMEOBJ_USE, ClientGuid(board.guid));
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_QUESTGIVER_QUEST_DETAILS), "its quest offered");
    ByteWriter accept;
    accept.put(board.guid);
    accept.put(9200u);
    anduin.write(Opcode.CMSG_QUESTGIVER_ACCEPT_QUEST, accept.data);
    assert(9200 in me.questStatus && me.questStatus[9200].status != QuestState.none, "taken (and done: it asks nothing)");

    // A plaque with its own gossip: its text, an option to read on (another menu), and a vendor option it cannot serve.
    {
        import dmangos.world.creatures.npcdata : GossipMenuOption, GossipMenuText, GossipOption;
        import dmangos.world.session.packets : ClientGossipSelectOption, ServerGossipMessage;

        GossipMenuOption readOn = {menuId: 9300, id: 0, text: "Read on.", optionId: GossipOption.gossip, actionMenuId: 9301};
        GossipMenuOption sell = {menuId: 9300, id: 1, text: "Sell.", optionId: GossipOption.vendor};
        context.worldData.npcs.options[9300] = [readOn, sell];
        context.worldData.npcs.menus[9300] = [GossipMenuText(9300, 77001, 0, 0)];
        context.worldData.npcs.menus[9301] = [GossipMenuText(9301, 77002, 0, 0)];
        GameObjectTemplate plaque = {entry: 9005, type: GameObjectType.questGiver, displayId: 4, name: "Plaque"};
        plaque.data[3] = 9300;
        context.worldData.gameObjectTemplates[9005] = plaque;
        context.worldData.gameObjectSpawns ~= GameObjectSpawn(90005, 9005, 0, -8949, -133, 83.53f);
        auto stone = context.objectFactory.make(context.worldData.gameObjectSpawns[$ - 1]);
        map.addObject(stone);
        anduin.read();
        anduin.write(Opcode.CMSG_GAMEOBJ_USE, ClientGuid(stone.guid));
        ServerGossipMessage gossipOf(const(ServerPacketRead)[] got)
        {
            import dmangos.serialization : deserialize;

            auto r = ByteReader(bodyOf(got, Opcode.SMSG_GOSSIP_MESSAGE));
            return deserialize!ServerGossipMessage(r);
        }

        auto shown = gossipOf(anduin.read());
        assert(shown.guid == stone.guid && shown.textId == 77001 && shown.items.length == 1, "its text and one option");
        anduin.write(Opcode.CMSG_GOSSIP_SELECT_OPTION, ClientGossipSelectOption(stone.guid, 0));
        shown = gossipOf(anduin.read());
        assert(shown.textId == 77002 && shown.items.length == 0, "the next page");
    }
}

/// A trap: a player stepping within its radius springs it (its spell, at the player); with one charge it is used up.
unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.world.objects.gameobject : GameObject, GameObjectSpawn, GameObjectTemplate, GameObjectType;
    import dmangos.world.objects.movement : Position;
    import dmangos.protocol.opcodes;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    enum uint sting = 95300;
    context.worldData.spells.byId[sting] = testSpell(sting, 3, 1, 0); // a dummy, at the target
    context.worldData.spells.edit(sting).casting.dmgClass = DamageClass.none;
    GameObjectTemplate trap = {entry: 9020, type: GameObjectType.trap, displayId: 1, name: "Trap"};
    trap.data[2] = 4;      // diameter: 2 yards around it
    trap.data[3] = sting;
    trap.data[4] = 1;      // one charge
    context.worldData.gameObjectTemplates[9020] = trap;
    context.worldData.gameObjectSpawns ~= GameObjectSpawn(90020, 9020, 0, -8945, -132, 83.53f, 0, [0, 0, 0, 0], 60);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto map = context.map(0);
    auto go = context.objectFactory.make(context.worldData.gameObjectSpawns[$ - 1]);
    map.addObject(go);
    anduin.read();

    map.relocated(anduin.session.character);
    assert(!opcodesOf(anduin.read()).canFind(Opcode.SMSG_SPELL_GO), "five yards off: nothing");
    (cast(PlayerState) anduin.session.state).movement.position = Position(-8945.5f, -132, 83.53f);
    map.relocated(anduin.session.character);
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_SPELL_GO), "sprung");
    assert(map.findObject(go.guid) is null && context.objectRespawns.gameObjectAwaitingRespawn(90020), "its one charge used");

    // Linked traps: a button standing on its trap springs it when used; a goober with none casts the trap's spell.
    import dmangos.world.session.packets : ClientGuid;

    GameObjectTemplate hidden = {entry: 9023, type: GameObjectType.trap, displayId: 1, name: "Hidden trap"};
    hidden.data[3] = sting; // no radius: only its link springs it
    GameObjectTemplate lever = {entry: 9024, type: GameObjectType.button, displayId: 1, name: "Lever"};
    lever.data[3] = 9023;
    GameObjectTemplate urn = {entry: 9025, type: GameObjectType.goober, displayId: 1, name: "Urn"};
    urn.data[12] = 9023;
    context.worldData.gameObjectTemplates[9023] = hidden;
    context.worldData.gameObjectTemplates[9024] = lever;
    context.worldData.gameObjectTemplates[9025] = urn;
    context.worldData.gameObjectSpawns ~= [GameObjectSpawn(90023, 9023, 0, -8946, -130, 83.53f),
        GameObjectSpawn(90024, 9024, 0, -8946, -130, 83.53f), GameObjectSpawn(90025, 9025, 0, -8946, -134, 83.53f)];
    GameObject[3] linked;
    foreach (i; 0 .. 3)
    {
        linked[i] = context.objectFactory.make(context.worldData.gameObjectSpawns[$ - 3 + i]);
        map.addObject(linked[i]);
    }
    anduin.read();
    anduin.write(Opcode.CMSG_GAMEOBJ_USE, ClientGuid(linked[1].guid));
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_SPELL_GO) && linked[0].trapReadyAt > 0, "the lever's trap");
    anduin.write(Opcode.CMSG_GAMEOBJ_USE, ClientGuid(linked[2].guid));
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_SPELL_GO), "the urn's trap spell");
}
