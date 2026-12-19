/**
 * Talking to NPCs: gossip menus with their conditions, the texts they show (and the `npc_text`
 * queries for them), trainers' lists and lessons, innkeepers' hearthstone binding, bankers, and
 * vendors' lists. Mixed into `dmangos.world.session.Character`.
 *
 * A gossip menu is prepared from `gossip_menu_option` (`prepareGossipMenu`), shown with its
 * `npc_text` (`sendPreparedGossip`), and its options run when selected (`onGossipSelect`). Options
 * for services this server does not offer yet (flight masters, auctioneers, stable masters, guild
 * petitions and tabards, battlemasters, talent resets, spirit healers and guides) are left out of
 * the menu rather than shown and doing nothing. Quests do not exist yet, so no quest is listed.
 *
 * A trainer's lesson goes through `CharacterBuilder.learnInWorld`, the same spell learning that
 * character creation uses, so a lesson teaches the spell, the ranks and spells that come with it,
 * and the skill of a profession.
 */
module dmangos.world.creatures.npchandlers;

/// Bits of `UNIT_NPC_FLAGS`: the services an NPC offers (2.4.3 moved 12 of them: CMaNGOS-tbc and OregonCore `NPCFlags`).
import dmangos.clientversion : byVersion, isTbc;
import dmangos.clientversion : isWotlk;
import dmangos.protocol.npc : capEntries, GossipMessageItem, spiritHealerConfirm;
import dmangos.scripting.api : NpcWindow;
import dmangos.world.character.player : PlayerFlags;
import dmangos.world.combat.relations : Relating;
import dmangos.world.data.clientdata : Team;
/// ditto
enum NpcFlag : uint
{
    gossip = 0x1,
    questGiver = 0x2,
    vendor = byVersion!(0x4, 0x80, 0x80),
    flightMaster = byVersion!(0x8, 0x2000, 0x2000),
    trainer = 0x10,
    spiritHealer = byVersion!(0x20, 0x4000, 0x4000),
    spiritGuide = byVersion!(0x40, 0x8000, 0x8000),
    innkeeper = byVersion!(0x80, 0x10000, 0x10000),
    banker = byVersion!(0x100, 0x20000, 0x20000),
    petitioner = byVersion!(0x200, 0x40000, 0x40000),
    tabardDesigner = byVersion!(0x400, 0x80000, 0x80000),
    battlemaster = byVersion!(0x800, 0x100000, 0x100000),
    auctioneer = byVersion!(0x1000, 0x200000, 0x200000),
    stableMaster = byVersion!(0x2000, 0x400000, 0x400000),
    repair = byVersion!(0x4000, 0x1000, 0x1000),
}

/// What a trainer teaches.
enum TrainerType : uint
{
    classes = 0,
    mounts = 1,
    tradeskills = 2,
    pets = 3,
}

/// How a trainer's spell shows for the player; `greenDisabled` is sent as green.
enum TrainerSpellState : ubyte
{
    green = 0,
    red = 1,
    gray = 2,
    greenDisabled = 10,
}

/// One line of the prepared gossip menu, with what selecting it does.
struct GossipItem
{
    uint icon;
    string message;
    uint optionId;
    string boxMessage;
    bool coded;
    int actionMenu;
    uint actionPoi;
    uint actionScript;
    uint boxMoney; /// 2.4.3: what it costs
    uint id;       /// its row's `gossip_menu_option.id`

    /// The option as the client gets it, line `index` of its menu; its box and price since 2.4.3.
    GossipMessageItem line(size_t index) const
    {
        GossipMessageItem message = { index: cast(uint) index, icon: cast(ubyte) icon, coded: coded, message: this.message };
        static if (isTbc)
        {
            message.boxMoney = boxMoney;
            message.boxMessage = boxMessage;
        }
        return message;
    }
}

/// See the module documentation.
final class NpcServices
{
    import dmangos.world.social.auctionhandlers : Auctioneer;
    import dmangos.world.spells.aurahandlers : PlayerAuras;
    import dmangos.world.instances.battlefield : Battlefield;
    import dmangos.world.social.guildhandlers : Guilding;
    import dmangos.world.objects.gameobjecthandlers : ObjectUse;
    import dmangos.world.creatures.pethandlers : Pets;
    import dmangos.world.character.questhandlers : QuestLog;
    import dmangos.world.character.reputationhandlers : Reputations;
    import dmangos.world.character.spellbook : Spellbook;
    import dmangos.world.character.talenthandlers : Talents;
    import dmangos.world.character.taxihandlers : Taxi;
    import dmangos.world.events.zonepvp : ZonePvp;
    import dmangos.world.character.roles : peer, PlayerInWorld;
    import dmangos.world.spells.auras : AuraInterrupt;
    import dmangos.world.character : Character;
    import dmangos.world.cluster.hooks : ClusterHooks;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.core.idsource : IdSource;
    import dmangos.world.core.scriptworld : ScriptWorld;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.events.worldpvp : WorldPvpFollower;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.bytes;

    private PlayerInWorld me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        Auctioneer auctioneer;
        PlayerAuras auras;
        Battlefield battlefield;
        Guilding guild;
        ObjectUse objects;
        Pets pets;
        QuestLog quests;
        Reputations reputations;
        Spellbook spellbook;
        Talents talents;
        Taxi taxi;
        ZonePvp zonePvp;
    }

    // What it uses of the world, handed at construction.
    private ClusterHooks cluster;
    private WorldContext context;
    private WorldEnvironment env;
    private IdSource ids;
    private ScriptWorld scripting;
    private WorldPvpFollower worldPvp;
    import dmangos.cluster.protocol : GroupOp;
    /// A group command run where the groups change (`Grouping.groupCommand`): the Group Finder board's.
    private void delegate(GroupOp, ulong, string, string, uint, uint, const(uint)[]) sendGroupCommand;
    private bool delegate(uint id) achievementEarned;

    ///
    this(Character me,
         ClusterHooks cluster,
         WorldContext context,
         WorldEnvironment env,
         IdSource ids,
         ScriptWorld scripting,
         WorldPvpFollower worldPvp,
         void delegate(GroupOp, ulong, string, string, uint, uint, const(uint)[]) groupCommand,
         bool delegate(uint id) achievementEarned)
    {
        this.me = me;
        this.character = me;
        this.cluster = cluster;
        this.context = context;
        this.env = env;
        this.ids = ids;
        this.scripting = scripting;
        this.worldPvp = worldPvp;
        this.sendGroupCommand = groupCommand;
        this.achievementEarned = achievementEarned;
    }

    private void groupCommand(GroupOp op, ulong target = 0, string text = null, uint number = 0, uint number2 = 0)
    {
        sendGroupCommand(op, target, text, null, number, number2, null);
    }

    import dmangos.world.creatures.npchandlers : GossipItem;
    import dmangos.world.instances.bgqueue : BattlegroundType;
    import dmangos.world.events.wintergrasp : wintergraspLevel;
    import dmangos.world.character.player : DeathState;
    import std.algorithm.comparison : max;
    import std.algorithm.searching : any, canFind;
    import std.math : floor, sqrt;
    import dmangos.log;
    import dmangos.world.data.conditions : ConditionSubject;
    import dmangos.world.creatures.creature : Creature, Npc;
    import dmangos.world.core.defines : PlayerClass, SkillCategory;
    import dmangos.world.creatures.npcdata;
    import dmangos.world.creatures.npchandlers : NpcFlag, TrainerSpellState, TrainerType;
    import dmangos.protocol.opcodes;
    import dmangos.world.session.packets;
    import dmangos.world.character.player : HomeBind;
    import dmangos.world.character.playercreate : CharacterBuilder, isPrimaryProfessionFirstRank, KnownAbilities, LearnEvent,
        NewSkill;
    import dmangos.world.spells : SpellEffect;
    import dmangos.protocol.updatefields;
    import dmangos.world.data.worlddata : ItemTemplate;

package(dmangos.world):
    /// The interaction distance, in yards, to which both units' combat reach is added.
    enum float interactionDistance = 5;

    /// The text id of the client's own "Greetings" text.
    enum uint defaultGossipMessage = 0xFF_FFFF;

    /// The spell an innkeeper casts to bind the hearthstone (`Bind`).
    enum uint bindSpell = 3286;


    // The menu last sent.
    package(dmangos.world) uint gossipMenuId;
    package(dmangos.world) GossipItem[] gossipItems;
    uint[] scriptGossipActions; // the menu shown is a script's: its options' actions
    package(dmangos.world) bool scriptGossipShown;
    package(dmangos.world) ulong scriptGossipFrom; // whose menu it is: a choice sent to another one is dropped
    ulong assaultGossipSource;
    enum uint assaultGossipBase = 0x10000;
    /// 1.12's and 2.4.3's dual specialization options (`dual_spec_level`): buy it, switch to the other group.
    enum uint buyDualSpecGossip = 0x20000, switchSpecGossip = 0x20001;
    /// A transmogrifier's options (`dmangos.world.character.transmog`): its menu, on or off, a slot
    /// (+ `slotsAt` the slot), the item's own look, a look (+ `looksAt` its place in `transmogChoices`).
    enum uint transmogGossip = 0x30000, transmogSwitch = 1, slotsAt = 0x100, ownLook = 0x200, looksAt = 0x1000;
    /// A Forever realm's Group Finder board's options (`dmangos.world.social.groupfinder`): list me, take my listing
    /// down, browse; a category to list in or browse (+ `listCategory`/`browseCategory`); an activity to list for or
    /// browse (+ `listActivity`/`browseActivity` its `LFGDungeons.dbc` id).
    enum uint boardGossip = 0x50000, listCategory = 0x10, browseCategory = 0x20, listActivity = 0x1000,
        browseActivity = 0x2000;
    private bool boardRowsShown;   /// the group service's listings shown: an option picked is one of them
    private ubyte transmogSlot;    /// the slot whose looks were listed
    private uint[] transmogChoices; /// ditto: the looks, in the menu's order

    // -----------------------------------------------------------------------
    // Finding the NPC the player may interact with
    // -----------------------------------------------------------------------

    /// How a unit or object of `factionTemplate` and the player regard each other (`Reputations.reactionsWith`).
    package(dmangos.world) auto reactionsWith(uint factionTemplate, uint unitFlags = 0)
    {
        return reputations.reactionsWith(factionTemplate, unitFlags);
    }

    /// ditto, for a unit as the relations see it.
    package(dmangos.world) auto reactionsWith(const Relating other)
    {
        return reputations.reactionsWith(other);
    }

    /// The creature `guid` on the player's map, if it has one of `npcFlags` (0: any) and is close enough.
    package(dmangos.world) Npc interactable(ulong guid, uint npcFlags)
    {
        if (me.transferring || !me.map.questSpawnVisible(me.state, guid))
            return null;
        auto creature = context.npcFor(me.map.findObject(guid)); // a creature, or another node's
        if (creature is null)
            return null;
        auras.interrupt(AuraInterrupt.interacting); // talking to it (CMaNGOS's `DoInteraction`), even if it fails
        if (npcFlags && !(creature.npcValues.get!UNIT_NPC_FLAGS & npcFlags))
            return null;
        // The dead talk only to spirit healers and guides.
        enum uint spiritServices = NpcFlag.spiritHealer | NpcFlag.spiritGuide;
        if (me.state.deathState != DeathState.alive && !(creature.npcValues.get!UNIT_NPC_FLAGS & spiritServices))
            return null;
        // Not one that cannot be selected (the 3.3.5a client's `CGPlayer_C::CanInteract`, baaronz/decomp; the same flag
        // in 1.12 and 2.4.3). (Its reactions rule, none hostile either way, is the client's alone: the data's Taelan
        // Fordring gives "In Dreams" from a faction hostile to players, docs/RULES-AUDIT.md.)
        enum uint notSelectable = 0x02000000; // UNIT_FLAG_NOT_SELECTABLE
        if (creature.npcValues.hasAnyFlag!UNIT_FIELD_FLAGS(notSelectable))
            return null;
        // Close enough: the interaction distance plus both combat reaches.
        const a = me.state.position, b = creature.position;
        const reach = interactionDistance + me.state.values.get!UNIT_FIELD_COMBATREACH
            + creature.npcValues.get!UNIT_FIELD_COMBATREACH;
        if (a.distanceSq(b) >= reach ^^ 2)
            return null;
        return creature;
    }

    /// What conditions are checked for: this player, next to `source`.
    private ConditionSubject conditionSubject(Npc source)
    {
        bool creatureInRange(uint entry, float range)
        {
            foreach (object; me.map.objectsNear(source.position, range))
                if (auto other = context.npcFor(object))
                    if (other.npcTemplate.entry == entry && other.guid != source.guid)
                        return true;
            return false;
        }

        import dmangos.world.creatures.motion : WaypointMovement;

        ConditionSubject subject = { player: me.state };
        subject.worldCondition = &scripting.conditionWorldScript;
        subject.achievementEarned = achievementEarned;
        subject.dailyQuestDone = &quests.doneToday;
        if (source !is null)
        {
            subject.creatureInRange = &creatureInRange;
            if (auto creature = cast(Creature) source)
                if (auto path = cast(WaypointMovement) creature.generator)
                    subject.waypoint = path.lastWaypoint;
        }
        if (auto where = me.map)
        {
            subject.difficulty = where.difficulty;
            subject.creatureNearPlayer = &livingCreatureNearPlayer;
            subject.worldState = &zonePvp.conditionWorldState;
            subject.pvpScript = &zonePvp.conditionPvpScript;
            subject.completedEncounter = (uint encounter) => scripting.conditionEncounterCompleted(where, encounter);
            if (auto copy = scripting.instanceScript(where.instanceId))
                subject.instanceCondition = &copy.condition;
            else if (auto continent = where.instanceId ? null : scripting.worldScript(where.id))
            {
                const player = me.state.guid; // a continent's script asks where the player is (the Shade's villages)
                subject.instanceCondition = (uint id) => continent.conditionFor(id, player);
            }
        }
        return subject;
    }

    private bool livingCreatureNearPlayer(uint entry, float range)
    {
        foreach (object; me.map.objectsNear(me.state.position, range))
            if (auto npc = context.npcFor(object))
                if (npc.npcTemplate.entry == entry && npc.npcValues.health && me.map.questSpawnVisible(me.state, npc.guid))
                    return true;
        return false;
    }

    /// Whether the condition `condition` holds for this player (no source).
    package(dmangos.world) bool conditionMet(uint condition)
    {
        const subject = conditionSubject(null);
        return env.worldData.npcs.conditions.satisfied(condition, subject, env.clientData);
    }

    package(dmangos.world) bool conditionMet(uint conditionId, Npc source)
    {
        const subject = conditionSubject(source);
        return env.worldData.npcs.conditions.satisfied(conditionId, subject, env.clientData);
    }

    static bool isFemale(Npc creature)
    {
        return creature.npcValues.getByte!UNIT_FIELD_BYTES_0(2) == 1;
    }

    // -----------------------------------------------------------------------
    // Gossip: preparing a menu, showing it, running the option selected
    // -----------------------------------------------------------------------

    @Handles(Opcode.CMSG_GOSSIP_HELLO, WorldState.inWorld)
    void handleGossipHello(const ClientNpcGuid request)
    {
        auto creature = interactable(request.guid, 0);
        if (creature is null)
            return;
        // A battleground's spirit guide (`npc_spirit_guide`): the dead queue at it, and see its time.
        if ((creature.npcValues.get!UNIT_NPC_FLAGS & NpcFlag.spiritGuide) && battlefield.current() !is null)
            return battlefield.queueAtSpiritGuide(request.guid);
        scriptGossipShown = false;
        assaultGossipSource = 0;
        // Its script first (`GossipHello`): it may show its own menu.
        if (auto scripted = cast(Creature) me.map.findObject(request.guid))
        {
            import dmangos.scripting.api : EntityRef, GossipHello;

            if (scripted.ai.raiseFrom(GossipHello(EntityRef(me.state.guid))))
                return;
        }
        prepareGossipMenu(creature, creature.gossipMenu);
        if (auto copy = battlefield.current())
        {
            import dmangos.world.instances.alterac : AlteracRules;
            if (auto rules = cast(AlteracRules) copy.rules)
                if (auto npc = cast(Creature) me.map.findObject(request.guid))
                    foreach (choice; rules.orderChoices(copy, character, npc))
                    {
                        assaultGossipSource = npc.guid;
                        gossipItems ~= GossipItem(0, choice.text, assaultGossipBase + choice.order);
                    }
        }
        static if (!isWotlk)
            addDualSpecOptions(creature);
        addTransmogOptions(creature);
        addBoardOptions(creature);
        // The menu's quests; without gossip of its own a quest giver shows them alone.
        enum uint gossipFlag = 0x1;
        quests.questMenu = null;
        const flags = creature.npcValues.get!UNIT_NPC_FLAGS;
        if (flags & NpcFlag.questGiver)
            quests.prepareMenu(quests.giverOf(creature));
        if (!(flags & gossipFlag) && quests.questMenu.length && !assaultGossipSource)
            return quests.sendPreparedQuest(quests.giverOf(creature));
        sendPreparedGossip(creature);
    }

    @Handles(Opcode.CMSG_GOSSIP_SELECT_OPTION, WorldState.inWorld)
    void handleGossipSelectOption(const ClientGossipSelectOption request)
    {
        if (!me.map.questSpawnVisible(me.state, request.guid))
            return;
        if (!payBox(request.option))
            return;
        // A game object's menu (one within reach).
        {
            import dmangos.world.objects.gameobject : GameObject;

            if (auto go = cast(GameObject) me.map.findObject(request.guid))
            {
                const p = go.position, here = me.state.position;
                if (p.distanceSq(here) <= 10.0f * 10.0f)
                    objects.onGossipSelect(go, request.option);
                return;
            }
        }
        if (auto creature = interactable(request.guid, 0))
        {
            if (auto scripted = cast(Creature) me.map.findObject(request.guid))
            {
                import dmangos.scripting.api : EntityRef, GossipSelect;

                // A menu the script built: the option's action is the script's to act on.
                if (scriptGossipShown)
                {
                    if (scriptGossipFrom != request.guid)
                        return;
                    if (request.option < scriptGossipActions.length)
                        scripted.ai.raiseFrom(GossipSelect(EntityRef(me.state.guid), 0, request.option,
                            scriptGossipActions[request.option]));
                    return;
                }
                // Its row's id: options before it whose conditions fail are not in the menu shown. (Past the menu's end: the
                // Group Finder board's own rows, if anything.)
                if (request.option < gossipItems.length && scripted.ai.raiseFrom(GossipSelect(EntityRef(me.state.guid),
                        gossipMenuId, gossipItems[request.option].id)))
                    return;
            }
            onGossipSelect(creature, request.option, codeText(request.code));
        }
    }

    /// 2.4.3: takes the price option `index` asks in its box; false if the player cannot pay it.
    private bool payBox(uint index)
    {
        static if (isTbc)
        {
            import dmangos.world.core.money : Copper;

            if (scriptGossipShown || index >= gossipItems.length)
                return true;
            const item = gossipItems[index];
            if (!item.boxMoney || item.optionId == GossipOption.learnDualSpec) // (that one takes its own)
                return true;
            if (!me.state.canAfford(Copper(item.boxMoney)))
                return false;
            me.state.pay(Copper(item.boxMoney));
        }
        return true;
    }

    /// The text typed in a gossip option's box, without the client's terminating zero.
    private static string codeText(const(ubyte)[] code)
    {
        import std.string : fromStringz;

        return code.length ? (cast(const(char)[]) code).fromStringz.idup : null;
    }

    /// A class trainer of the player's class: dual specialization bought, or the other group put in use.
    private void addDualSpecOptions(Npc creature)
    {
        import std.format : format;

        if (creature.npcTemplate.trainerType != TrainerType.classes
            || creature.npcTemplate.trainerClass != me.state.classId)
            return;
        enum uint trainerIcon = 3;
        if (talents.mayBuyDualSpec())
            gossipItems ~= GossipItem(trainerIcon, "I wish to purchase a Dual Talent Specialization.",
                buyDualSpecGossip,
                format!"Purchase a second talent specialization for %s gold?"(talents.dualSpecCost() / 10_000));
        else if (talents.hasDualSpec())
            gossipItems ~= GossipItem(trainerIcon, talents.activeTalentGroup() == 0
                ? "Activate my secondary talent specialization." : "Activate my primary talent specialization.",
                switchSpecGossip);
    }

    /// A transmogrifier, on a realm with transmog: its two options.
    private void addTransmogOptions(Npc creature)
    {
        import std.algorithm.searching : canFind;
        import dmangos.world.character.transmog : transmogOn, transmogRealm, transmogrifiers;

        if (!transmogrifiers[].canFind(creature.npcTemplate.entry) || !transmogRealm(env))
            return;
        if (transmogOn(character))
            gossipItems ~= GossipItem(0, "I want to change how my equipment looks.", transmogGossip);
        gossipItems ~= GossipItem(0, transmogOn(character) ? "Show my equipment as it is (transmogrification off)."
            : "Show my chosen looks again (transmogrification on).", transmogGossip + transmogSwitch);
    }

    /// ditto: option `option` (less `transmogGossip`) picked: the slots, a slot's looks, a look given.
    private void selectTransmog(Npc creature, uint option)
    {
        import std.algorithm.sorting : sort;
        import dmangos.world.character.transmog : giveLook, hasLook, mayShow, switchTransmog, transmogOn;
        import dmangos.world.core.defines : equipmentSlotEnd;

        enum maxLooks = 30; // (the gossip window's buttons)
        if (option == transmogSwitch)
        {
            closeGossip();
            return switchTransmog(character, on: !transmogOn(character));
        }
        const level = me.state.level, maxLevel = env.settings.maxPlayerLevel;
        gossipItems = null;
        if (option == 0)
            foreach (ubyte slot; 0 .. equipmentSlotEnd)
                if (auto worn = me.state.inventory.equipped(slot))
                    if (hasLook(worn.proto))
                        gossipItems ~= GossipItem(0, worn.proto.details.name, transmogGossip + slotsAt + slot);
        if (option >= slotsAt && option < ownLook)
        {
            transmogSlot = cast(ubyte)(option - slotsAt);
            transmogChoices = null;
            if (auto worn = me.state.inventory.equipped(transmogSlot))
            {
                foreach (entry, _; me.state.appearances)
                    if (mayShow(worn.proto, entry in env.worldData.items, level, maxLevel))
                        transmogChoices ~= entry;
                sort(transmogChoices);
                if (transmogChoices.length > maxLooks)
                    transmogChoices = transmogChoices[0 .. maxLooks];
                gossipItems ~= GossipItem(0, "Its own look", transmogGossip + ownLook);
                foreach (i, entry; transmogChoices)
                    gossipItems ~= GossipItem(0, env.worldData.items[entry].details.name,
                        transmogGossip + looksAt + cast(uint) i);
            }
        }
        if (option == ownLook || option >= looksAt)
        {
            closeGossip();
            auto worn = me.state.inventory.equipped(transmogSlot);
            const pick = option - looksAt;
            if (worn is null || (option >= looksAt && (pick >= transmogChoices.length
                || !mayShow(worn.proto, transmogChoices[pick] in env.worldData.items, level, maxLevel))))
                return;
            return giveLook(character, worn, option == ownLook ? 0 : transmogChoices[pick]);
        }
        sendPreparedGossip(creature);
    }

    /// Our own menus' options: the board's rows (the group service's menu, not `gossipItems`), dual specialization's,
    /// transmog's, the board's. Whether `index` was one, and done.
    private bool selectedOwnOption(Npc creature, uint index, string code)
    {
        if (boardRowsShown && isBoard(creature))
        {
            boardRowsShown = false;
            groupCommand(GroupOp.boardPick, 0, null, index);
            return true;
        }
        if (index >= gossipItems.length)
            return false;
        const id = gossipItems[index].optionId;
        if (id == buyDualSpecGossip || id == switchSpecGossip)
            selectDualSpec(id);
        else if (id >= transmogGossip && id < transmogGossip + 0x10000)
            selectTransmog(creature, id - transmogGossip);
        else if (id >= boardGossip && id < boardGossip + 0x10000)
            selectBoard(creature, id - boardGossip, code);
        else
            return false;
        return true;
    }

    /// Whether `creature` is a Group Finder board on a Forever realm.
    private bool isBoard(Npc creature)
    {
        import std.algorithm.searching : canFind;
        import dmangos.world.social.groupfinder : boards;
        import dmangos.world.spells.foreverrules : isForever;

        return boards[].canFind(creature.npcTemplate.entry) && isForever(env.clientData);
    }

    /// A Group Finder board, on a Forever realm: its three options.
    private void addBoardOptions(Npc creature)
    {
        boardRowsShown = false;
        if (!isBoard(creature))
            return;
        gossipItems ~= GossipItem(0, "List me in the Group Finder.", boardGossip + 1);
        gossipItems ~= GossipItem(0, "Take my Group Finder listing down.", boardGossip + 2);
        gossipItems ~= GossipItem(0, "Browse the Group Finder.", boardGossip + 3);
    }

    /// ditto: option `option` (less `boardGossip`) picked, `code` the box's text.
    private void selectBoard(Npc creature, uint option, string code)
    {
        import dmangos.world.data.clientdata : Team;
        import dmangos.world.social.groupfinder : activities, activityText, categoryNames;

        const team = env.clientData.teamForRace(me.state.race) == Team.alliance ? 1 : 0;
        gossipItems = null;
        if (option == 2)
        {
            closeGossip();
            return groupCommand(GroupOp.lfgClearWishes);
        }
        if (option == 1 || option == 3)
            foreach (i, name; categoryNames)
                gossipItems ~= GossipItem(0, name,
                    boardGossip + (option == 1 ? listCategory : browseCategory) + cast(uint) i);
        else if (option >= listCategory && option < listActivity)
        {
            const listing = option < browseCategory;
            const category = option - (listing ? listCategory : browseCategory);
            if (category < categoryNames.length)
                foreach (row; activities(env.clientData, category, me.state.level, team, eligibleOnly: listing))
                    gossipItems ~= GossipItem(0, activityText(row),
                        boardGossip + (listing ? listActivity : browseActivity) + row.id, coded: listing);
        }
        else if (option >= listActivity)
        {
            const listing = option < browseActivity;
            const row = env.clientData.classicLfg.lookup(option - (listing ? listActivity : browseActivity));
            closeGossip();
            if (row is null)
                return;
            if (!listing)
            {
                boardRowsShown = true; // (the group service sends its menu)
                return groupCommand(GroupOp.boardBrowse, creature.guid, null, row.type, row.id);
            }
            groupCommand(GroupOp.lfgComment, 0, code); // (the wish in slot 0 replaces the last)
            return groupCommand(GroupOp.lfgWish, 0, null, 0, (row.id & 0xFFFF) | row.type << 24);
        }
        sendPreparedGossip(creature);
    }

    /// Dual specialization's option picked (`addDualSpecOptions`).
    private void selectDualSpec(uint option)
    {
        import dmangos.world.social.chatstyle : redSystemLine;

        closeGossip();
        if (option == buyDualSpecGossip)
            return talents.buyDualSpec();
        // Out of combat and outside battlegrounds, as 3.1.0's switch (its cast refused there).
        if (me.state.inCombat || battlefield.current() !is null)
            return me.deliver(redSystemLine("You cannot change talent specialization now."));
        talents.activateTalentGroup(1 - talents.activeTalentGroup());
    }

    /// Prepares menu `menuId` of `creature`: the options whose conditions are met and whose services exist.
    void prepareGossipMenu(Npc creature, uint menuId)
    {
        const npcs = env.worldData.npcs;
        gossipMenuId = menuId;
        gossipItems = null;
        scriptGossipShown = false; // (a script's menu shown before is gone: its actions are not this menu's)
        scriptGossipActions = null;
        const(GossipMenuOption)[] options = npcs.options.get(menuId, null);
        // The NPC's top menu without options of its own uses the default ones (menu 0).
        if (options.length == 0 && menuId == creature.gossipMenu)
            options = npcs.options.get(0, null);

        const female = isFemale(creature);
        const npcFlags = creature.npcValues.get!UNIT_NPC_FLAGS;
        foreach (ref option; options)
        {
            if (option.conditionId && !conditionMet(option.conditionId, creature))
                continue;
            if (!(option.npcFlag & npcFlags) || !offersOption(creature, option.optionId, option.actionMenuId))
                continue;
            string text = option.text, box = option.boxText;
            if (option.broadcastText || option.boxBroadcastText)
            {
                if (const broadcast = option.broadcastText in npcs.broadcastTexts)
                    text = broadcast.text(female);
                if (const broadcast = option.boxBroadcastText in npcs.broadcastTexts)
                    box = broadcast.text(female);
            }
            gossipItems ~= GossipItem(option.icon, text, option.optionId, box, option.boxCoded, option.actionMenuId,
                option.actionPoiId, option.actionScriptId, option.boxMoney, option.id);
        }
    }

    /// Whether the menu offers an option: its checks, and the services this server has.
    bool offersOption(Npc creature, uint optionId, int actionMenu = 0)
    {
        switch (optionId)
        {
        case GossipOption.taxiVendor, GossipOption.auctioneer, GossipOption.spiritGuide:
            return true;
        case GossipOption.spiritHealer:
            return me.state.deathState != DeathState.alive; // only the dead are brought back
        case GossipOption.gossip, GossipOption.innkeeper, GossipOption.banker:
            return true;
        case GossipOption.vendor:
            return vendorItems(creature).length > 0;
        case GossipOption.trainer:
            return isTrainerOf(creature, tell: false);
        case GossipOption.petitioner:
            return creature.npcValues.hasAnyFlag!UNIT_NPC_FLAGS(NpcFlag.petitioner);
        case GossipOption.tabardDesigner:
            return creature.npcValues.hasAnyFlag!UNIT_NPC_FLAGS(NpcFlag.tabardDesigner);
        case GossipOption.battlefield:
            // Whether the battlemaster would talk to the player, without telling why not.
        {
            const type = battlefield.battlemasterType(creature);
            return type != BattlegroundType.none && battlefield.canTalkToBattlemaster(type, tell: false);
        }
        case GossipOption.stablePet:
            // The stable master's option: for hunters.
            return me.state.classId == 3;
        case GossipOption.unlearnPetSkills:
            // A hunters' pet trainer, for a hunter whose pet knows more than one spell.
            enum uint trainerTypePets = 3, hunter = 3;
            return creature.npcTemplate.trainerType == trainerTypePets && creature.npcTemplate.trainerClass == hunter
                && pets.mayUntrain();
        case GossipOption.unlearnTalents:
            // A class trainer of the player's own class, from the level talents begin.
            return creature.npcTemplate.trainerType == TrainerType.classes
                && creature.npcTemplate.trainerClass == me.state.classId && me.state.level >= 10;
        case GossipOption.learnDualSpec: // 3.3.5a: and a second talent group, not had yet
            static if (isWotlk)
                return creature.npcTemplate.trainerType == TrainerType.classes
                    && creature.npcTemplate.trainerClass == me.state.classId && talents.mayBuyDualSpec();
            else
                return false;
        case GossipOption.wintergraspQueue:
            return isWotlk && me.state.level >= wintergraspLevel && worldPvp.state.wintergrasp.queueing;
        case GossipOption.wintergraspGraveyard:
            return isWotlk && worldPvp.canGuideToWintergraspGraveyard(character, cast(uint) actionMenu);
        default:
            return false; // quests, flight masters, auctions, stables, ... come later
        }
    }

    /// Shows the prepared menu with its text (or the NPC's own gossip text when there is no menu).
    void sendPreparedGossip(Npc creature)
    {
        ServerGossipMessage message;
        message.guid = creature.guid;
        message.textId = gossipMenuId ? gossipTextId(gossipMenuId, creature)
            : env.worldData.npcs.npcGossip.get(creature.spawnId, defaultGossipMessage);
        foreach (i, ref item; gossipItems)
            message.items ~= item.line(i);
        message.quests = quests.questMenu.dup;
        capEntries(message);
        me.send(message);
    }

    import dmangos.scripting.api : MenuOption;

    /// A menu a creature's (or a game object's) script built from its options, under `npc_text` `textId`.
    package(dmangos.world) void sendScriptGossip(ulong npc, uint textId, const(MenuOption)[] options, bool withQuests)
    {
        import dmangos.world.objects.gameobject : GameObject;

        auto creature = context.npcFor(me.map.findObject(npc));
        auto go = creature is null ? cast(GameObject) me.map.findObject(npc) : null;
        if (creature is null && go is null)
            return;
        gossipMenuId = 0;
        gossipItems = null;
        scriptGossipActions = null;
        foreach (ref o; options)
        {
            GossipItem item;
            item.icon = o.icon;
            item.message = o.text;
            gossipItems ~= item;
            scriptGossipActions ~= o.action;
        }
        scriptGossipShown = true;
        scriptGossipFrom = go !is null ? go.guid : creature.guid;
        quests.questMenu = null;
        ServerGossipMessage message;
        if (go !is null) // a game object's: its text, no quests (`go_manaforge_control_console`)
        {
            message.guid = go.guid;
            message.textId = textId ? textId : defaultGossipMessage;
            foreach (i, ref item; gossipItems)
                message.items ~= GossipMessageItem(index: cast(uint) i, icon: cast(ubyte) item.icon, message: item.message);
            return me.send(message);
        }
        if (withQuests && (creature.npcValues.get!UNIT_NPC_FLAGS & NpcFlag.questGiver))
            quests.prepareMenu(quests.giverOf(creature));
        message.guid = creature.guid;
        message.textId = textId ? textId : creature.gossipMenu
            ? gossipTextId(creature.gossipMenu, creature)
            : env.worldData.npcs.npcGossip.get(creature.spawnId, defaultGossipMessage);
        foreach (i, ref item; gossipItems)
            message.items ~= item.line(i);
        message.quests = quests.questMenu.dup;
        capEntries(message);
        me.send(message);
    }

    /**
     * The text of menu `menuId`: the one whose condition is the highest one met. Its `script_id` starts with the
     * player as the source and the creature or game object (`source`) as the target, once while it runs for
     * that target (`Player::GetGossipTextId`).
     */
    package(dmangos.world) uint gossipTextId(uint menuId, Npc creature, ulong source = 0)
    {
        import dmangos.world.creatures.dbscripts : DbScriptType, ScriptUnique;

        uint textId = defaultGossipMessage, lastCondition, scriptId;
        foreach (ref text; env.worldData.npcs.menus.get(menuId, null))
            if ((!text.conditionId && !lastCondition)
                || (text.conditionId > lastCondition && conditionMet(text.conditionId, creature)))
            {
                lastCondition = text.conditionId;
                textId = text.textId;
                scriptId = text.scriptId;
            }
        if (scriptId)
            scripting.startScript(DbScriptType.gossip, scriptId, me.map, me.state.guid,
                creature !is null ? creature.guid : source, ScriptUnique.byTarget);
        return textId;
    }

    /// The player picked option `index` of the prepared menu: runs its service.
    void onGossipSelect(Npc creature, uint index, string code = null)
    {
        if (selectedOwnOption(creature, index, code))
            return;
        if (index >= gossipItems.length)
            return;
        const item = gossipItems[index];
        if (item.optionId >= assaultGossipBase)
        {
            import dmangos.world.instances.alterac : AlteracRules;
            import dmangos.world.instances.alteracassaults : ValleyOrder;
            if (creature.guid == assaultGossipSource)
                if (auto copy = battlefield.current())
                    if (auto rules = cast(AlteracRules) copy.rules)
                        if (auto npc = cast(Creature) me.map.findObject(creature.guid))
                            rules.order(copy, character, npc, cast(ValleyOrder)(item.optionId - assaultGossipBase));
            assaultGossipSource = 0;
            return closeGossip();
        }
        // The option's script, the NPC the source and the player the target.
        if (item.actionScript)
        {
            import dmangos.world.creatures.dbscripts : DbScriptType, ScriptUnique;

            scripting.startScript(DbScriptType.gossip, item.actionScript, me.map, creature.guid, me.state.guid,
                ScriptUnique.bySource);
        }
        switch (item.optionId)
        {
        case GossipOption.gossip:
            if (item.actionPoi)
                sendPointOfInterest(item.actionPoi);
            if (item.actionMenu > 0)
            {
                prepareGossipMenu(creature, item.actionMenu);
                sendPreparedGossip(creature);
            }
            else if (item.actionMenu < 0)
            {
                closeGossip();
                import dmangos.world.creatures.factory : commonEntry;

                // a "speak to" objective (`TalkedToCreature`)
                quests.talkedToCreature(commonEntry(env.worldData, creature), creature.guid);
            }
            break;
        case GossipOption.vendor:
            sendListInventory(creature.guid);
            break;
        case GossipOption.trainer:
            sendTrainerList(creature.guid);
            break;
        case GossipOption.unlearnTalents:
            closeGossip();
            talents.offerTalentWipe(creature.guid);
            break;
        case GossipOption.unlearnPetSkills:
            closeGossip();
            pets.offerUntrain();
            break;
        case GossipOption.learnDualSpec:
            closeGossip();
            static if (isWotlk)
                talents.buyDualSpec();
            break;
        case GossipOption.petitioner:
            closeGossip();
            guild.handlePetitionShowList(ClientGuid(creature.guid));
            break;
        case GossipOption.stablePet:
            closeGossip();
            pets.sendStableList(creature.guid);
            break;
        case GossipOption.battlefield:
        {
            const type = battlefield.battlemasterType(creature);
            if (type == BattlegroundType.none || !battlefield.canTalkToBattlemaster(type, tell: true))
            {
                closeGossip();
                break;
            }
            battlefield.sendList(creature.guid, type);
            break;
        }
        case GossipOption.wintergraspQueue, GossipOption.wintergraspGraveyard:
            selectWintergrasp(creature, item);
            break;
        case GossipOption.tabardDesigner:
            closeGossip();
            guild.handleTabardVendorActivate(ClientGuid(creature.guid));
            break;
        case GossipOption.innkeeper:
            closeGossip();
            me.send(ServerBinderConfirm(creature.guid)); // the client asks the player to be sure
            break;
        case GossipOption.taxiVendor:
            closeGossip();
            taxi.handleTaxiQueryAvailableNodes(ClientGuid(creature.guid)); // a new node learned, or the map
            break;
        case GossipOption.auctioneer:
            closeGossip();
            auctioneer.sendAuctionHello(creature.guid);
            break;
        case GossipOption.spiritHealer:
        {
            closeGossip();
            if (me.state.deathState == DeathState.alive)
                break;
            me.deliver(spiritHealerConfirm(creature.guid)); // the client asks
            break;
        }
        case GossipOption.spiritGuide:
            closeGossip();
            battlefield.queueAtSpiritGuide(creature.guid);
            break;
        case GossipOption.banker:
            me.send(ServerShowBank(creature.guid));
            break;
        default:
            break;
        }
    }

    private void selectWintergrasp(Npc creature, GossipItem item)
    {
        if (!isWotlk || creature.gossipMenu != gossipMenuId || !offersOption(creature, item.optionId, item.actionMenu))
            return;
        closeGossip();
        if (item.optionId == GossipOption.wintergraspQueue)
            worldPvp.queueForWintergrasp(character);
        else
            worldPvp.guideToWintergraspGraveyard(character, cast(uint) item.actionMenu);
    }

    /// Closes the gossip window (also `UnitRef`'s, for scripts).
    public void closeGossip()
    {
        if (me.state !is null)
            me.send(ServerGossipComplete());
    }

    /// Marks point of interest `id` (`points_of_interest`) on the player's map.
    package(dmangos.world) void sendPointOfInterest(uint id)
    {
        const poi = id in env.worldData.npcs.pointsOfInterest;
        if (poi is null)
        {
            warning!"points_of_interest %s does not exist"(id);
            return;
        }
        me.send(ServerGossipPoi(poi.flags, poi.x, poi.y, poi.icon, poi.data, poi.name));
    }

    /// The client asks for a text: the eight options of an `npc_text`, or the client's default.
    @Handles(Opcode.CMSG_NPC_TEXT_QUERY, WorldState.inWorld)
    void handleNpcTextQuery(const ClientNpcTextQuery request)
    {
        ServerNpcTextUpdate update;
        update.textId = request.textId;
        const npcs = env.worldData.npcs;
        if (const text = request.textId in npcs.texts)
            foreach (i, ref option; text.options)
            {
                string male = option.text0, female = option.text1;
                if (const broadcast = option.broadcastText in npcs.broadcastTexts)
                {
                    male = broadcast.text(false);
                    female = broadcast.text(true);
                }
                auto sent = &update.options[i];
                sent.probability = option.probability;
                sent.text0 = male.length ? male : female;
                sent.text1 = female.length ? female : male;
                sent.language = option.language;
                foreach (j, emote; option.emotes)
                    sent.emotes[j] = NpcTextEmote(emote.delay, emote.emote);
            }
        else
            foreach (ref option; update.options)
            {
                option.text0 = "Greetings $N";
                option.text1 = "Greetings $N";
            }
        me.send(update);
    }

    // -----------------------------------------------------------------------
    // Innkeepers and bankers
    // -----------------------------------------------------------------------

    /// The player confirmed binding at an innkeeper: the hearthstone is bound here.
    @Handles(Opcode.CMSG_BINDER_ACTIVATE, WorldState.inWorld)
    void handleBinderActivate(const ClientNpcGuid request)
    {
        auto innkeeper = interactable(request.guid, NpcFlag.innkeeper);
        if (innkeeper is null)
            return;
        const mapEntry = env.clientData.maps.lookup(me.state.mapId);
        if (mapEntry is null || mapEntry.isDungeon || mapEntry.isBattleground)
            return;
        // What the Bind spell's effect does. Without map data, the zone stands for the area.
        const at = me.state.position;
        const bind = HomeBind(me.state.mapId, me.state.zone, at.x, at.y, at.z);
        me.state.data.homeBind = bind;
        env.worldDatabase.updateHomeBind(me.state.lowGuid, bind);
        me.send(ServerBindPointUpdate(bind.x, bind.y, bind.z, bind.map, bind.zone));
        me.send(ServerPlayerBound(innkeeper.guid, bind.zone));
        me.send(ServerTrainerBuySucceeded(innkeeper.guid, bindSpell));
        closeGossip();
    }

    @Handles(Opcode.CMSG_BANKER_ACTIVATE, WorldState.inWorld)
    void handleBankerActivate(const ClientNpcGuid request)
    {
        if (interactable(request.guid, NpcFlag.banker) !is null)
            me.send(ServerShowBank(request.guid));
    }

    // -----------------------------------------------------------------------
    // Trainers: who they teach, their lists, and lessons
    // -----------------------------------------------------------------------

    @Handles(Opcode.CMSG_TRAINER_LIST, WorldState.inWorld)
    void handleTrainerList(const ClientNpcGuid request)
    {
        sendTrainerList(request.guid);
    }

    /// A trainer's spells: its own (`npc_trainer`), then its template's.
    package(dmangos.world) const(TrainerSpell)[] trainerSpells(Npc trainer)
    {
        const npcs = env.worldData.npcs;
        return npcs.trainers.get(trainer.npcTemplate.entry, null)
            ~ npcs.trainerTemplates.get(trainer.npcTemplate.trainerTemplateId, null);
    }

    /**
     * Whether this trainer teaches the player. With `tell`, the trainer says why not, with the
     * `npc_text` for that kind of trainer.
     */
    package(dmangos.world) bool isTrainerOf(Npc trainer, bool tell)
    {
        if (!(trainer.npcValues.get!UNIT_NPC_FLAGS & NpcFlag.trainer) || trainerSpells(trainer).length == 0)
            return false;
        const t = trainer.npcTemplate;
        uint refusal;
        switch (t.trainerType)
        {
        case TrainerType.classes:
            if (me.state.classId != t.trainerClass)
            {
                static immutable uint[12] texts = [0, 4985, 1635, 10090, 4797, 4436, 0, 5003, 328, 5836, 0, 4913];
                refusal = t.trainerClass < texts.length ? texts[t.trainerClass] : 0;
                if (refusal == 0)
                    return false;
            }
            break;
        case TrainerType.pets:
            if (me.state.classId != PlayerClass.hunter)
                refusal = 3620;
            break;
        case TrainerType.mounts:
            if (t.trainerRace && me.state.race != t.trainerRace)
            {
                // The text is picked by `trainerClass` here, which holds the race for these trainers.
                // (2.4.3's Blood Elf and Draenei trainers: CMaNGOS-tbc `Creature::IsTrainerOf`)
                static immutable uint[12] texts = [0, 5861, 5863, 5865, 5862, 624, 5864, 4881, 5816, 0, 5862, 5864];
                refusal = t.trainerClass < texts.length ? texts[t.trainerClass] : 0;
                if (refusal == 0)
                    return false;
            }
            break;
        case TrainerType.tradeskills:
            if (t.trainerSpell && !me.state.hasSpell(t.trainerSpell))
                refusal = 11031;
            break;
        default:
            return false; // any other trainer type is invalid data
        }
        if (refusal == 0)
            return true;
        if (tell)
        {
            gossipMenuId = 0;
            gossipItems = null;
            me.send(ServerGossipMessage(guid: trainer.guid, textId: refusal));
        }
        return false;
    }

    /// Whether the player's race and class may learn the spell, and from what level.
    bool spellFitsClassAndRace(uint spell, out uint requiredLevel)
    {
        const raceMask = 1u << (me.state.race - 1), classMask = 1u << (me.state.classId - 1);
        const abilities = env.clientData.abilitiesForSpell(spell);
        if (abilities.length == 0)
            return true;
        foreach (ability; abilities)
        {
            if ((ability.raceMask && !(ability.raceMask & raceMask))
                || (ability.classMask && !(ability.classMask & classMask)))
                continue;
            foreach (entry; env.clientData.raceClassInfo(ability.skillId))
                if ((entry.raceMask & raceMask) && (entry.classMask & classMask))
                {
                    enum uint skillFlagNotTrainable = 0x100;
                    if (entry.flags & skillFlagNotTrainable)
                        return false;
                    if (entry.reqLevel)
                    {
                        requiredLevel = entry.reqLevel;
                        return true;
                    }
                }
            return true;
        }
        return false;
    }

    /// Whether the spell's second effect teaches a profession (with `primaryOnly`, a primary one).
    bool isProfessionSpell(uint id, bool primaryOnly)
    {
        enum uint skillFishing = 356, skillCooking = 185, skillFirstAid = 129;
        const spell = env.worldData.spells.spell(id);
        if (spell is null || spell.effect[1] != SpellEffect.skill)
            return false;
        const skill = cast(uint) spell.miscValue[1];
        const line = env.clientData.skillLines.lookup(skill);
        const primary = line !is null && line.categoryId == SkillCategory.profession;
        return primary || (!primaryOnly && (skill == skillFishing || skill == skillCooking || skill == skillFirstAid));
    }

    /// How a trainer's spell shows for the player: known (gray), learnable (green), or not yet (red).
    TrainerSpellState trainerSpellState(const ref TrainerSpell trainerSpell, uint requiredLevel)
    {
        const learned = trainerSpell.learnedSpell;
        if (!learned)
            return TrainerSpellState.red;
        if (me.state.hasSpell(learned))
            return TrainerSpellState.gray;
        uint ignored;
        if (!spellFitsClassAndRace(learned, ignored) || me.state.level < requiredLevel)
            return TrainerSpellState.red;
        if (const chain = learned in env.worldData.spells.chains)
            if ((chain.prev && !me.state.hasSpell(chain.prev)) || (chain.req && !me.state.hasSpell(chain.req)))
                return TrainerSpellState.red;
        if (trainerSpell.reqSkill && me.state.skillValue(trainerSpell.reqSkill)[0] < trainerSpell.reqSkillValue)
            return TrainerSpellState.red;
        foreach (required; trainerSpell.reqAbility)
            if (required && !me.state.hasSpell(required))
                return TrainerSpellState.red;
        if (!isProfessionSpell(learned, primaryOnly: true))
            return TrainerSpellState.green;
        if (isPrimaryProfessionFirstRank(env.worldData, env.clientData, learned) && me.state.values.get!PLAYER_CHARACTER_POINTS2 == 0)
            return TrainerSpellState.greenDisabled;
        return TrainerSpellState.green;
    }

    /// The level a trainer asks for a spell: the row's, or the higher of the spell's and the race and class's.
    uint trainerRequiredLevel(const ref TrainerSpell trainerSpell, uint fitLevel)
    {
        return trainerSpell.providedReqLevel ? trainerSpell.reqLevel : max(fitLevel, trainerSpell.reqLevel);
    }

    /// Sends the trainer's list: each spell with its cost, level, requirements and state.
    void sendTrainerList(ulong guid)
    {
        auto trainer = interactable(guid, NpcFlag.trainer);
        if (trainer is null || !isTrainerOf(trainer, tell: true))
            return;
        ServerTrainerList list;
        list.trainer = guid;
        const discount = reputations.reputationPriceDiscount(trainer.npcValues.factionTemplate);
        const spellData = env.worldData.spells;
        foreach (ref trainerSpell; trainerSpells(trainer))
        {
            uint fitLevel;
            if (!spellFitsClassAndRace(trainerSpell.learnedSpell, fitLevel))
                continue;
            if (trainerSpell.conditionId && !conditionMet(trainerSpell.conditionId, trainer))
                continue;
            const requiredLevel = trainerRequiredLevel(trainerSpell, fitLevel);
            const state = trainerSpellState(trainerSpell, requiredLevel);
            // 2.4.3's lists name the spell learned (`trainerLesson`); 1.12's the teaching spell, whose trigger it is.
            static if (isTbc)
                const triggerSpell = trainerSpell.learnedSpell;
            else
                const triggerSpell = spellData.spell(trainerSpell.spell).triggerSpell[0];
            const chain = triggerSpell in spellData.chains;
            // SendTrainerSpellHelper
            TrainerListSpell sent;
            sent.spell = trainerSpell.spell;
            sent.state = state == TrainerSpellState.greenDisabled ? TrainerSpellState.green : state;
            sent.cost = cast(uint) floor(trainerSpell.cost * discount); // the reputation's discount
            sent.primaryProfessionFirstRank = isPrimaryProfessionFirstRank(env.worldData, env.clientData, triggerSpell) ? 1 : 0;
            sent.requiredLevel = cast(ubyte) requiredLevel;
            sent.requiredSkill = trainerSpell.reqSkill;
            sent.requiredSkillValue = trainerSpell.reqSkillValue;
            // The chain's previous rank and the spell it requires: 1.12 names the required first, 2.4.3 the rank
            // (CMaNGOS-tbc `SendTrainerSpellHelper`; a profession's rank, learned by a cast, names neither there).
            static if (isTbc)
            {
                const byChain = chain !is null && trainerSpell.learnedSpell == trainerSpell.spell;
                sent.requiredSpells[0] = trainerSpell.reqAbility[0] ? trainerSpell.reqAbility[0]
                    : !byChain ? 0 : chain.prev ? chain.prev : chain.req;
                sent.requiredSpells[1] = trainerSpell.reqAbility[1] ? trainerSpell.reqAbility[1]
                    : byChain && chain.prev ? chain.req : 0;
            }
            else
            {
                sent.requiredSpells[0] = trainerSpell.reqAbility[0] ? trainerSpell.reqAbility[0]
                    : chain is null ? 0 : chain.req ? chain.req : chain.prev;
                sent.requiredSpells[1] = trainerSpell.reqAbility[1] ? trainerSpell.reqAbility[1]
                    : chain !is null && chain.req ? chain.prev : 0;
            }
            sent.requiredSpells[2] = trainerSpell.reqAbility[2];
            list.spells ~= sent;
            if (isProfessionSpell(trainerSpell.learnedSpell, primaryOnly: false))
                list.trainerType = TrainerType.tradeskills; // a list teaching professions shows as one
        }
        list.greeting = env.worldData.npcs.trainerGreetings.get(trainer.npcTemplate.entry,
            "Hello! Ready for some training?");
        me.send(list);
    }

    /// The player buys a lesson: checked, paid for, and the spell learned.
    @Handles(Opcode.CMSG_TRAINER_BUY_SPELL, WorldState.inWorld)
    void handleTrainerBuySpell(const ClientTrainerBuySpell request)
    {
        auto trainer = interactable(request.trainer, NpcFlag.trainer);
        if (trainer is null || !isTrainerOf(trainer, tell: true))
            return;
        const(TrainerSpell)* found;
        foreach (ref trainerSpell; trainerSpells(trainer))
            if (trainerSpell.spell == request.spell)
            {
                found = &trainerSpell;
                break;
            }
        uint fitLevel;
        if (found is null || !spellFitsClassAndRace(found.learnedSpell, fitLevel))
            return;
        if (trainerSpellState(*found, trainerRequiredLevel(*found, fitLevel)) != TrainerSpellState.green)
            return;
        import dmangos.world.core.money : Copper;

        const cost = Copper(cast(uint) floor(found.cost * reputations.reputationPriceDiscount(trainer.npcValues.factionTemplate)));
        if (!me.state.canAfford(cost))
            return;
        me.state.pay(cost);
        me.send(ServerPlaySpellVisual(trainer.guid, 0xB3));      // on the trainer
        me.send(ServerPlaySpellImpact(me.state.guid, 0x016A));     // on the player
        me.send(ServerTrainerBuySucceeded(trainer.guid, request.spell));
        // The trainer casts its spell on the player, whose effect teaches the spell.
        spellbook.learnInWorld(found.learnedSpell);
    }

    // -----------------------------------------------------------------------
    // Vendors
    // -----------------------------------------------------------------------

    /// A vendor's items: its own (`npc_vendor`), then its template's, as the slots number them.
    const(VendorItem)[] vendorItems(Npc vendor)
    {
        const npcs = env.worldData.npcs;
        return npcs.vendors.get(vendor.npcTemplate.entry, null)
            ~ npcs.vendorTemplates.get(vendor.npcTemplate.vendorTemplateId, null);
    }

    @Handles(Opcode.CMSG_LIST_INVENTORY, WorldState.inWorld)
    void handleListInventory(const ClientNpcGuid request)
    {
        sendListInventory(request.guid);
    }

    /// Whether the player sees a vendor's item: class, race, reputation and condition allow it.
    bool canSeeVendorItem(Npc vendor, const ref VendorItem vendorItem, const ref ItemTemplate proto)
    {
        enum uint bindWhenPickedUp = 1;
        enum uint rankNeutral = 3; // no reputation yet: every faction is neutral
        const classMask = 1u << (me.state.classId - 1), raceMask = 1u << (me.state.race - 1);
        if (!(proto.allowableClass & classMask) && proto.bonding == bindWhenPickedUp)
            return false;
        if (!(proto.allowableRace & raceMask))
            return false;
        if (!proto.sideAllows(env.clientData.teamForRace(me.state.race) == Team.alliance)
                && !me.state.hasFlag(PlayerFlags.gm))
            return false;
        if (!proto.requiredReputationFaction && proto.requiredReputationRank > rankNeutral)
            return false;
        return !vendorItem.conditionId || conditionMet(vendorItem.conditionId, vendor);
    }

    private ulong vendorListRequest;

    /// Opens a window of `npc`'s as its script asks: its goods, its training, the bank or (3.3.5a) the letters.
    void openWindow(ulong npc, NpcWindow window)
    {
        import dmangos.protocol.npc : ServerShowBank;

        static if (isWotlk)
            import dmangos.protocol.mail : ServerShowMailbox;

        final switch (window) with (typeof(window))
        {
        case vendor:
            return sendListInventory(npc);
        case trainer:
            return sendTrainerList(npc);
        case bank:
            return me.send(ServerShowBank(npc));
        case mailbox:
            static if (isWotlk)
                me.send(ServerShowMailbox(npc));
            return;
        }
    }

    /// Sends the vendor's list of items, with limited stock read from its current owner.
    void sendListInventory(ulong guid, bool retry = true)
    {
        import dmangos.world.creatures.creature : NpcStandIn;

        enum maxVendorItems = byVersion!(128, 150, 150); // the most items a vendor list holds
        const request = ++vendorListRequest;
        auto vendor = interactable(guid, NpcFlag.vendor);
        if (vendor is null)
            return;
        const standIn = cast(NpcStandIn) vendor;
        const owner = standIn is null || cluster.reserveStock is null ? ushort(0) : standIn.owner;
        struct StockRead
        {
            size_t row;
            uint maxCount, incrTime;
        }
        StockRead[] reads;
        ServerListInventory list;
        list.vendor = guid;
        const discount = reputations.reputationPriceDiscount(vendor.npcValues.factionTemplate);
        foreach (i, ref vendorItem; vendorItems(vendor))
        {
            const proto = vendorItem.item in env.worldData.items;
            if (proto is null || !canSeeVendorItem(vendor, vendorItem, *proto))
                continue;
            uint available = uint.max;
            if (vendorItem.maxCount)
            {
                if (owner)
                {
                    available = 0;
                    reads ~= StockRead(list.items.length, vendorItem.maxCount, vendorItem.incrTime);
                }
                else
                    available = vendor.vendorItemCount(vendorItem.item, vendorItem.maxCount, vendorItem.incrTime,
                        proto.buyCount, env.unixTime);
            }
            list.items ~= VendorListItem(cast(uint) i + 1, vendorItem.item, proto.displayId, available,
                cast(uint) floor(proto.details.buyPrice * discount), proto.maxDurability, proto.buyCount);
            static if (isTbc)
                list.items[$ - 1].extendedCost = vendorItem.extendedCost;
            if (list.items.length >= maxVendorItems)
                break;
        }
        if (list.items.length == 0)
            list.error = [0]; // "Vendor has no inventory"
        if (!reads.length)
            return me.send(list);

        auto remaining = reads.length;
        void readStock(StockRead read)
        {
            const item = list.items[read.row];
            cluster.reserveStock(owner, me.map.id, guid, item.item, read.maxCount, read.incrTime, item.buyCount,
                0, (bool found, uint count) {
                    if (found)
                        list.items[read.row].available = count;
                    if (--remaining || me.state is null || me.transferring || request != vendorListRequest)
                        return;
                    auto current = interactable(guid, NpcFlag.vendor);
                    if (current is null)
                        return;
                    const replica = cast(NpcStandIn) current;
                    if (retry && (replica is null || replica.owner != owner))
                        return sendListInventory(guid, retry: false);
                    me.send(list);
                });
        }
        foreach (read; reads)
            readStock(read);
    }
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

version (unittest)
{
    import std.algorithm.searching : canFind;
    import dmangos.bytes : ByteReader;
    import dmangos.serialization : deserialize;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.protocol.opcodes;
    import dmangos.world.session.packets;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.protocol.updatefields;

    T packet(T)(const(ServerPacketRead)[] packets)
    {
        auto reader = ByteReader(bodyOf(packets, T.opcode));
        return deserialize!T(reader);
    }
}

/// Gossip: the menu with its conditions, a submenu with a map flag, and the texts.
unittest
{
    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    anduin.read();
    const trainer = makeGuid(HighGuid.unit, creatureTrainer, trainerSpawn);

    anduin.write(Opcode.CMSG_GOSSIP_HELLO, ClientNpcGuid(trainer));
    const menu = packet!ServerGossipMessage(anduin.read());
    assert(menu.guid == trainer && menu.textId == 1001, "the level 10 text's condition is not met");
    assert(menu.items.length == 2 && menu.items[0].message == "I require training." && menu.items[0].icon == 3,
        "the orcs' option is left out");

    anduin.write(Opcode.CMSG_GOSSIP_SELECT_OPTION, ClientGossipSelectOption(guid: trainer, option: 1));
    const more = anduin.read();
    assert(opcodesOf(more) == [Opcode.SMSG_GOSSIP_POI, Opcode.SMSG_GOSSIP_MESSAGE]);
    assert(packet!ServerGossipPoi(more).name == "Northshire Abbey" && packet!ServerGossipMessage(more).textId == 1003);

    anduin.write(Opcode.CMSG_NPC_TEXT_QUERY, ClientNpcTextQuery(1001, trainer));
    const text = packet!ServerNpcTextUpdate(anduin.read());
    assert(text.options[0].text0 == "Hail, $c." && text.options[0].text1 == "Hail, $c.");
    assert(text.options[1].text0 == "Make this inn your home.", "an option from broadcast_text");
    anduin.write(Opcode.CMSG_NPC_TEXT_QUERY, ClientNpcTextQuery(5, trainer));
    assert(packet!ServerNpcTextUpdate(anduin.read()).options[7].text1 == "Greetings $N", "the default");

    // Deputy Willem is 17 yards away: too far to talk to.
    anduin.write(Opcode.CMSG_GOSSIP_HELLO, ClientNpcGuid(makeGuid(HighGuid.unit, creatureWillem, 79942)));
    assert(anduin.read().length == 0);

    // The text chosen starts its `script_id` (the player its source, the trainer its target), once while it runs.
    {
        import dmangos.world.creatures.dbscripts : DbScriptStep, DbScriptType, ScriptCommand;
        import dmangos.world.creatures.npcdata : GossipMenuText;

        context.worldData.npcs.menus[100][0] = GossipMenuText(100, 1001, 7001, 0);
        DbScriptStep emote = {id: 7001, delay: 5000, command: ScriptCommand.emote, dataint: [1, 0, 0, 0]};
        context.worldData.dbScripts.add(DbScriptType.gossip, emote);
        const before = context.dbScripts.runningScripts;
        anduin.write(Opcode.CMSG_GOSSIP_HELLO, ClientNpcGuid(trainer));
        assert(packet!ServerGossipMessage(anduin.read()).textId == 1001);
        assert(context.dbScripts.runningScripts == before + 1, "the menu's script runs");
        anduin.write(Opcode.CMSG_GOSSIP_HELLO, ClientNpcGuid(trainer));
        anduin.read();
        assert(context.dbScripts.runningScripts == before + 1, "not again while it runs for the trainer");
    }
}

/// Trainers: the list with each spell's state, a lesson bought, and what it teaches.
unittest
{
    import dmangos.auth.accounts : AccountLevel;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    // A game master, to give itself money; a trainer treats it like anyone.
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.gameMaster);
    anduin.read();
    const trainer = makeGuid(HighGuid.unit, creatureTrainer, trainerSpawn);

    anduin.write(Opcode.CMSG_TRAINER_LIST, ClientNpcGuid(trainer));
    auto list = packet!ServerTrainerList(anduin.read());
    assert(list.greeting == "Hello! Ready for some training?" && list.spells.length == 2);
    assert(list.spells[0].spell == spellTeachHeroicStrike && list.spells[0].state == TrainerSpellState.green);
    assert(list.spells[0].cost == 10 && list.spells[0].requiredLevel == 0);
    assert(list.spells[1].state == TrainerSpellState.red && list.spells[1].requiredLevel == 8
        && list.spells[1].requiredSpells[0] == spellHeroicStrike, "rank 2 needs level 8 and rank 1");

    // Too poor, then paid for.
    anduin.write(Opcode.CMSG_TRAINER_BUY_SPELL, ClientTrainerBuySpell(trainer, spellTeachHeroicStrike));
    assert(anduin.read().length == 0);
    const me = anduin.session.state;
    anduin.say(".modify gold 25");
    anduin.read();
    anduin.write(Opcode.CMSG_TRAINER_BUY_SPELL, ClientTrainerBuySpell(trainer, spellTeachHeroicStrike));
    const bought = anduin.read();
    assert(opcodesOf(bought)[0 .. 4] == [Opcode.SMSG_PLAY_SPELL_VISUAL, Opcode.SMSG_PLAY_SPELL_IMPACT,
        Opcode.SMSG_TRAINER_BUY_SUCCEEDED, Opcode.SMSG_LEARNED_SPELL]);
    assert(packet!ServerLearnedSpell(bought).spell == spellHeroicStrike);
    assert(me.knowsSpell(spellHeroicStrike) && me.values.get!PLAYER_FIELD_COINAGE == 15);
    assert(spellHeroicStrike in db.spellRows[7], "saved");

    anduin.write(Opcode.CMSG_TRAINER_LIST, ClientNpcGuid(trainer));
    list = packet!ServerTrainerList(anduin.read());
    assert(list.spells[0].state == TrainerSpellState.gray && list.spells[1].state == TrainerSpellState.red);

    // A hunter is turned away with the warrior trainer's text.
    auto thrall = loggedIn(context, db, 8, "Garrosh", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.player,
        raceOrc);
    thrall.read();
    thrall.write(Opcode.CMSG_TRAINER_LIST, ClientNpcGuid(trainer));
    const refusal = packet!ServerGossipMessage(thrall.read());
    assert(refusal.textId == 4985 && refusal.items.length == 0);
}

/// The innkeeper binds the hearthstone and sells; the banker shows the bank.
unittest
{
    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    anduin.read();
    const innkeeper = makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn);

    // No menu of its own: the default options for its flags, in their order.
    anduin.write(Opcode.CMSG_GOSSIP_HELLO, ClientNpcGuid(innkeeper));
    const menu = packet!ServerGossipMessage(anduin.read());
    assert(menu.items.length == 2 && menu.items[0].icon == 1 && menu.items[1].message == "Make this inn your home.");
    assert(menu.textId == 0xFF_FFFF);

    anduin.write(Opcode.CMSG_GOSSIP_SELECT_OPTION, ClientGossipSelectOption(guid: innkeeper, option: 1));
    assert(opcodesOf(anduin.read()) == [Opcode.SMSG_GOSSIP_COMPLETE, Opcode.SMSG_BINDER_CONFIRM]);
    anduin.write(Opcode.CMSG_BINDER_ACTIVATE, ClientNpcGuid(innkeeper));
    const bound = anduin.read();
    assert(opcodesOf(bound) == [Opcode.SMSG_BINDPOINTUPDATE, Opcode.SMSG_PLAYERBOUND,
        Opcode.SMSG_TRAINER_BUY_SUCCEEDED, Opcode.SMSG_GOSSIP_COMPLETE]);
    assert(db.homeBinds[7].x == -8949.95f && anduin.session.state.data.homeBind.x == -8949.95f);

    // The jerky, not the sword, whose condition is for orcs.
    anduin.write(Opcode.CMSG_GOSSIP_SELECT_OPTION, ClientGossipSelectOption(guid: innkeeper, option: 0));
    const wares = packet!ServerListInventory(anduin.read());
    assert(wares.items.length == 1 && wares.items[0].item == itemJerky && wares.items[0].slot == 1);
    assert(wares.items[0].available == uint.max && wares.error.length == 0);

    anduin.write(Opcode.CMSG_BANKER_ACTIVATE, ClientNpcGuid(makeGuid(HighGuid.unit, creatureBanker, bankerSpawn)));
    assert(opcodesOf(anduin.read()) == [Opcode.SMSG_SHOW_BANK]);
    anduin.write(Opcode.CMSG_BANKER_ACTIVATE, ClientNpcGuid(innkeeper));
    assert(anduin.read().length == 0, "not a banker");
}

/// A flight master's option shows for an NPC that is one, and a spirit healer's only to the dead.
unittest
{
    import dmangos.world.creatures.npcdata : GossipMenuOption, GossipOption;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    context.worldData.npcs.options[0] ~= GossipMenuOption(0, 2, 2, "GOSSIP_OPTION_TAXIVENDOR", 0, GossipOption.taxiVendor,
        NpcFlag.flightMaster);
    context.worldData.npcs.options[0] ~= GossipMenuOption(0, 4, 4, "GOSSIP_OPTION_SPIRITHEALER", 0,
        GossipOption.spiritHealer, NpcFlag.innkeeper);
    context.worldData.creatureTemplates.edit(creatureInnkeeper).npcFlags |= NpcFlag.flightMaster;
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    anduin.read();
    const innkeeper = makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn);
    anduin.write(Opcode.CMSG_GOSSIP_HELLO, ClientNpcGuid(innkeeper));
    const menu = packet!ServerGossipMessage(anduin.read());
    import std.algorithm.searching : canFind;

    assert(menu.items.canFind!(i => i.message == "GOSSIP_OPTION_TAXIVENDOR"), "the flight option");
    assert(!menu.items.canFind!(i => i.message == "GOSSIP_OPTION_SPIRITHEALER"), "no resurrection for the living");
    foreach (i, item; menu.items)
        if (item.message == "GOSSIP_OPTION_TAXIVENDOR")
            anduin.write(Opcode.CMSG_GOSSIP_SELECT_OPTION, ClientGossipSelectOption(innkeeper, cast(uint) i));
    assert(opcodesOf(anduin.read())[0] == Opcode.SMSG_GOSSIP_COMPLETE, "the menu closes for the flight map");
}

/**
 * 1.12's dual specialization (`dual_spec_level`) at the warrior's trainer: bought for its gold; the other group put in
 * use, its talents and buttons traded; back again; saved.
 */
static if (!isWotlk)
unittest
{
    import dmangos.bytes : ByteWriter;
    import dmangos.dbc : buildDbc;
    import dmangos.world.core.config : WorldConfig;
    import dmangos.world.core.money : Copper;
    import dmangos.world.data.clientdata : tabRow, talentFormat, talentTabFormat;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.character.player : PlayerState;

    auto db = newDatabase();
    auto context = newCreationContext(db, (ref WorldConfig settings) { settings.classicChanges.dualSpecLevel = 40; });
    enum uint arms = 161, talentSpell = 92001;
    context.editClientData.talentTabs = typeof(context.editClientData.talentTabs).parse(buildDbc(talentTabFormat,
        [tabRow(arms)]), "TalentTab.dbc");
    context.editClientData.talents = typeof(context.editClientData.talents).parse(buildDbc(talentFormat,
        [[1u, arms, 0, 0, talentSpell, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]]), "Talent.dbc");
    context.worldData.spells.byId[talentSpell] = testSpell(talentSpell, 6, 1, 1);
    auto garrosh = loggedIn(context, db, 7, "Garrosh", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.player,
        raceHuman, 0, 40);
    garrosh.read();
    auto me = cast(PlayerState) garrosh.session.state;
    me.values.set!PLAYER_FIELD_COINAGE(600_000u);
    const trainer = makeGuid(HighGuid.unit, creatureTrainer, trainerSpawn);
    void pick(string text)
    {
        garrosh.write(Opcode.CMSG_GOSSIP_HELLO, ClientNpcGuid(trainer));
        const menu = packet!ServerGossipMessage(garrosh.read());
        foreach (i, item; menu.items)
            if (item.message.canFind(text))
                return garrosh.write(Opcode.CMSG_GOSSIP_SELECT_OPTION, ClientGossipSelectOption(trainer, cast(uint) i));
        assert(false, "no option " ~ text);
    }

    pick("purchase a Dual Talent Specialization");
    assert(me.money == Copper(100_000) && garrosh.session.character.talents.hasDualSpec(), "50 gold");
    ByteWriter learn;
    learn.put(1u);
    learn.put(0u);
    garrosh.write(Opcode.CMSG_LEARN_TALENT, learn.data);
    assert(me.knowsSpell(talentSpell));
    const points = me.values.get!PLAYER_CHARACTER_POINTS1, button = me.actionButtons[0];
    garrosh.read();

    pick("Activate my secondary");
    assert(!me.knowsSpell(talentSpell) && me.values.get!PLAYER_CHARACTER_POINTS1 == points + 1, "the second's");
    me.actionButtons[0] = 12_345; // (its own buttons)
    garrosh.read();
    pick("Activate my primary");
    assert(me.knowsSpell(talentSpell) && me.values.get!PLAYER_CHARACTER_POINTS1 == points, "the first's again");
    assert(me.actionButtons[0] == button, "its buttons");
    assert(db.talentGroups.get(7, null).length, "saved");
}
