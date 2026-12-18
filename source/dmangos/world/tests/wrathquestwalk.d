/**
 * Every quest given in Northrend and Acherus, walked through on the real data as a player would: a character goes to
 * where its giver stands, takes it as its client does, has each objective met, and hands it in where its ender stands;
 * then whatever that opened. What cannot be walked is a finding: a giver or an ender who is not there (or in another
 * phase), a quest refused, an objective nothing in the world or the scripts meets, a quest no chain ever opens.
 *
 * The objectives themselves are met in the test's name, once something is known to meet them: a kill's creature stands
 * somewhere, an item is in some loot, shop or spell, and any other credit's
 * number stands in a script, a database script or a spell. What a script then does is for that quest's own test.
 *
 * Findings not in tools/harness/quest-walk-known.txt fail. `DMANGOS_QUEST_WALK_REPORT` names a file that gets them all;
 * `DMANGOS_QUEST_WALK_ONLY` (ids, comma separated) walks those alone; `DMANGOS_QUEST_WALK_DETAIL` says why a giver refuses.
 */
module dmangos.world.tests.wrathquestwalk;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk):

import std.algorithm.searching : canFind, startsWith;
import std.format : format;
import dmangos.mysql : ConnectionInfo, MySqlConnection;
import dmangos.protocol.quest : ClientQuestgiverChooseReward, ClientQuestgiverQuest;
import dmangos.scripting : msecs, seconds;
import dmangos.world.character.quests : Quest, questObjectives, QuestState, QuestStatus, specialExplorationOrEvent;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.gameobject : GameObject;
import dmangos.world.objects.movement : Position;
import dmangos.protocol.opcodes : Opcode;
import dmangos.world.spells.ids : SpellEffect;
import dmangos.world.tests.realscriptkit_raids : classPaladin, Scene;
import dmangos.world.tests.realspelltests : haveRealData;

private enum uint northrend = 571, acherus = 609;
private enum notNow = "not now"; // who is asked for is in a dungeon, or comes with a season
private enum ubyte human = 1, orc = 2, classDeathKnight = 6;

/// Where a kind stands: on which map, and where.
private struct Place
{
    uint map;
    Position at;
    bool seasonal; /// only while a game event is on
}

/// What the world holds that can meet an objective.
private final class Sources
{
    Place[][uint] creatures, objects; /// by entry
    uint[][uint] creditedBy;          /// kill credit -> the kinds whose death gives it
    bool[uint] items;                 /// in some loot, shop, or made by a spell
    bool[uint] named;                 /// numbers of the scripts, the database scripts, the creatures' rules and the spells' effects
    uint[][uint] itemGivers;          /// quest -> the items that start it

    this(const WorldData data)
    {
        import std.array : split;
        import std.conv : to;
        import std.process : environment;

        foreach (ref s; data.creatureSpawns)
            creatures[s.entry] ~= Place(s.map, Position(s.x, s.y, s.z, s.orientation),
                data.creatureGameEvents.get(s.guid, 0) > 0);
        foreach (ref s; data.gameObjectSpawns)
            objects[s.entry] ~= Place(s.map, Position(s.x, s.y, s.z, s.orientation),
                data.gameObjectGameEvents.get(s.guid, 0) > 0);
        foreach (entry, credits; data.killCredits)
            foreach (credit; credits)
                if (credit)
                    creditedBy[credit] ~= entry;
        foreach (ref const spell; data.spells.byId)
            foreach (i; 0 .. 3)
            {
                const effect = spell.effect[i];
                if (effect == SpellEffect.createItem)
                    items[spell.itemType[i]] = true;
                if (effect == SpellEffect.questComplete || effect == SpellEffect.killCredit
                    || effect == SpellEffect.killCreditGroup || effect.to!string.startsWith("summon"))
                    named[spell.miscValue[i]] = true;
            }
        const parts = environment.get("DMANGOS_REAL_DATA").split("|");
        auto db = new MySqlConnection(ConnectionInfo.parse(parts[2]), parts[1]);
        scope (exit)
            db.close();
        foreach (row; db.query!"SELECT DISTINCT item_id FROM loot"())
            items[row.get!uint(0)] = true;
        foreach (row; db.query!"SELECT DISTINCT item_id FROM vendor_item UNION SELECT DISTINCT item_id FROM vendor_template_item"())
            items[row.get!uint(0)] = true;
        foreach (row; db.query!"SELECT s.map, e.creature_def_id, s.x, s.y, s.z FROM creature_spawn_entry e JOIN creature_spawn s ON s.id = e.creature_spawn_id"())
            creatures[row.get!uint(1)] ~= Place(row.get!uint(0), Position(row.get!float(2), row.get!float(3), row.get!float(4)));
        foreach (row; db.query!"SELECT id, start_quest FROM item_def WHERE start_quest <> 0"())
            itemGivers[row.get!uint(1)] ~= row.get!uint(0);
        static foreach (sql; ["SELECT data_long_1, data_long_2, data_long_3 FROM db_script",
                "SELECT action_1_param_1, action_2_param_1, action_3_param_1 FROM creature_ai_event",
                "SELECT what_1, what_2, what_3 FROM creature_rule", "SELECT what_4, what_5, what_6 FROM creature_rule",
                "SELECT accessory_creature_def_id, 0, 0 FROM vehicle_accessory"])
            foreach (row; db.query!sql())
                foreach (k; 0 .. 3)
                {
                    const value = row.get!long(k);
                    if (value > 0 && value <= uint.max)
                        named[cast(uint) value] = true;
                }
        numbersOfScripts();
    }

    /// The numbers written in the script modules.
    private void numbersOfScripts()
    {
        import std.ascii : isAlphaNum, isDigit;
        import std.conv : to;
        import std.file : dirEntries, readText, SpanMode;

        foreach (file; dirEntries("source/dmangos", "*.d", SpanMode.depth))
        {
            if (!file.name.startsWith("source/dmangos/content", "source/dmangos/world/events")) // (Wintergrasp's credits)
                continue;
            const text = readText(file.name);
            for (size_t i; i < text.length; ++i)
            {
                if (!text[i].isDigit || (i && (text[i - 1].isAlphaNum || text[i - 1] == '_')))
                    continue;
                ulong number;
                for (; i < text.length && (text[i].isDigit || text[i] == '_') && number < uint.max; ++i)
                    if (text[i] != '_')
                        number = number * 10 + (text[i] - '0');
                if (number > 99)
                    named[cast(uint) number] = true;
            }
        }
    }
}

/// One character's walk.
private final class Walk
{
    Scene scene;
    Sources sources;
    const WorldData data;
    string side;
    string[uint] findings; /// by quest
    uint walked;
    uint home;             /// the map whose quests it walks

    this(Sources sources, string side, uint map, Position at, ubyte classId, ubyte race, uint level)
    {
        scene = new Scene(map, at, [classId], level, withTerrain: true, race: race);
        home = map;
        data = scene.w.context.worldData;
        this.sources = sources;
        this.side = side;
        scene.w.context.worldData.questGameEvents.clear(); // (every holiday's and rotation's, on any day)
    }

    auto me() { return scene.heroes[0].session.character; }

    /// The quests `map` gives to this character's race and class, by id.
    uint[] questsOf(uint map, const(uint)[] only)
    {
        import std.algorithm.iteration : uniq;
        import std.algorithm.sorting : sort;
        import std.array : array;

        uint[] ids;
        void add(const uint[][uint] starts, const Place[][uint] places)
        {
            foreach (entry, quests; starts)
                if (places.get(entry, null).canFind!(p => p.map == map))
                    ids ~= quests;
        }
        add(data.quests.creatureStarts, sources.creatures);
        add(data.quests.gameObjectStarts, sources.objects);
        uint[] mine;
        foreach (id; ids.sort.uniq)
        {
            const quest = data.quests.quest(id);
            if (quest !is null && (!only.length || only.canFind(id)) && !quest.requiredSkill
                && me.quests.satisfyClassRaceLevel(*quest, levelToo: false))
                mine ~= id;
        }
        return mine;
    }

    /// Walks `quests`, each as soon as it may be taken, until none of them may.
    void go(uint[] quests)
    {
        import std.algorithm.iteration : filter;
        import std.array : array;

        bool[uint] left;
        foreach (id; quests)
            left[id] = true;
        foreach (id; quests)
            foreach (prev; data.quests.quest(id).prevQuests)
                if (prev > 0 && prev !in left)
                    doneElsewhere(prev);
        bool befriended;
        for (;;)
        {
            bool any;
            foreach (id; quests.filter!(id => id in left).array)
            {
                const quest = data.quests.quest(id);
                const under = quest.prevQuestId < 0 ? -quest.prevQuestId : 0; // (given only while that one is on)
                if (under && me.quests.questRewarded(under))
                    me.state.questStatus[under] = QuestStatus(under, QuestState.incomplete);
                if (me.quests.canTake(*quest))
                {
                    left.remove(id);
                    any = true;
                    ++walked;
                    if (const finding = walk(*quest))
                        findings[id] = finding;
                    leaveBehind(id);
                }
                if (under && me.state.questStatus.get(under, QuestStatus.init).status == QuestState.incomplete)
                    me.state.questStatus[under] = QuestStatus(under, QuestState.none, rewarded: true);
            }
            if (any)
                continue;
            if (befriended)
                break;
            befriended = true; // (the rest asks for standing: earned by dailies)
            foreach (id; left.keys)
            {
                const quest = data.quests.quest(id);
                if (quest.requiredMinRepFaction)
                    if (const faction = scene.w.context.clientData.factions.lookup(quest.requiredMinRepFaction))
                        me.state.reputation.change(faction, 42_999, incremental: false, null, noSpillover: true);
            }
        }
        foreach (id; left.byKey)
            if (const why = whyNot(*data.quests.quest(id)))
                findings[id] = "never offered: " ~ why;
        // Those whose giver or ender was in a phase not reached yet, once more at the end (King Jokkum comes after
        // Forging an Alliance; You Can't Miss Him may be taken before it).
        foreach (id, finding; findings.dup)
            if (finding.canFind("is not to be seen"))
            {
                me.state.questStatus.remove(id);
                findings.remove(id);
                if (const again = walk(*data.quests.quest(id)))
                    findings[id] = again;
                leaveBehind(id);
            }
    }

    /// A quest before one of these that is not among them: done, if anyone or anything gives it.
    private void doneElsewhere(uint id)
    {
        const quest = data.quests.quest(id);
        if (quest is null || me.quests.questRewarded(id))
            return;
        me.state.questStatus[id] = QuestStatus(id, QuestState.none, rewarded: true);
        bool given = id in sources.itemGivers || id in sources.named;
        foreach (entry, quests; data.quests.creatureStarts)
            given |= quests.canFind(id) && (entry in sources.creatures || entry in sources.named);
        foreach (entry, quests; data.quests.gameObjectStarts)
            given |= quests.canFind(id) && (entry in sources.objects || entry in sources.named);
        if (!given && me.quests.satisfyClassRaceLevel(*quest, levelToo: false))
            findings[id] = "nobody gives it, and others wait for it";
        foreach (prev; quest.prevQuests)
            if (prev > 0)
                doneElsewhere(prev);
    }

    private string whyNot(const ref Quest quest)
    {
        auto q = me.quests;
        if (q.questRewarded(quest.id))
            return null;
        if (!q.satisfyClassRaceLevel(quest, levelToo: true))
            return format!"level %s to %s"(quest.minLevel, quest.maxLevel);
        if (!q.satisfyPrevious(quest))
            return format!"waits for %s"(quest.prevQuests);
        if (!q.satisfyExclusiveGroup(quest))
            return null; // (another of its group was walked)
        if (!q.satisfyLeadIns(quest))
            return quest.leadsTo ? null : "its lead-in is on"; // (what it leads to was walked first)
        return format!"its state, or standing with %s and %s"(quest.requiredMinRepFaction, quest.requiredMaxRepFaction);
    }

    /// The quest counts as done, whatever became of it, so that what follows it is walked too; the bags are emptied.
    private void leaveBehind(uint id)
    {
        const slot = me.quests.questSlot(id);
        if (slot < 25)
            me.quests.setSlot(slot, 0);
        me.state.questStatus[id] = QuestStatus(id, QuestState.none, rewarded: true); // (a daily's day forgotten: 25 a day)
        foreach (item; me.state.inventory.all())
            if (!item.isEquipped && !item.isBag)
                me.state.inventory.destroy(item.bagSlot, item.slot);
        // What its scene left on the character goes; what its zone gives at this stage comes.
        foreach (aura; me.state.auras.list.dup)
            if (!aura.spell.isPassive) // (a disguise, a phase, a vehicle's: the quest is over)
                me.auras.removeAura(aura);
        me.explorer.updateAreaSpells();
        scene.heroes[0].read();
    }

    /// Takes the quest, has it met and hands it in; what stopped it, or null.
    private string walk(const ref Quest quest)
    {
        string problem;
        bool taken;
        foreach (giver; standing(data.quests.creatureStarts, data.quests.gameObjectStarts, quest.id, problem))
        {
            scene.heroes[0].write(Opcode.CMSG_QUESTGIVER_ACCEPT_QUEST, ClientQuestgiverQuest(giver, quest.id));
            scene.heroes[0].read();
            const state = scene.questState(quest.id);
            if (state == QuestState.incomplete || state == QuestState.complete)
                taken = true;
            if (taken || me.quests.questRewarded(quest.id))
                break;
            problem = format!"its giver refuses it%s%s"(me.quests.canTake(quest) ? "" : ", for it may not be taken there",
                whyRefused(giver));
        }
        if (me.quests.questRewarded(quest.id))
            return null;
        if (!taken)
            return problem == notNow ? null : problem is null ? "nobody gives it" : problem;
        if (const finding = unmet(quest))
            return finding;
        meet(quest);
        problem = null;
        foreach (ender; standing(data.quests.creatureEnds, data.quests.gameObjectEnds, quest.id, problem))
        {
            scene.heroes[0].write(Opcode.CMSG_QUESTGIVER_CHOOSE_REWARD, ClientQuestgiverChooseReward(ender, quest.id, 0));
            scene.heroes[0].read();
            if (me.quests.questRewarded(quest.id))
                return null;
            problem = format!"its ender does not take it back%s"(me.quests.canReward(quest) ? "" : ", for it is not done");
        }
        // An ender gone off for its quest's event (Overlord Agmar to Roanauk's oath): those near spoken to, as a player
        // would, and the event waited out, then the ender once more.
        if (problem.startsWith("its ender does not") && speakAround(quest.id))
            foreach (ender; standing(data.quests.creatureEnds, data.quests.gameObjectEnds, quest.id, problem))
            {
                scene.heroes[0].write(Opcode.CMSG_QUESTGIVER_CHOOSE_REWARD, ClientQuestgiverChooseReward(ender, quest.id, 0));
                scene.heroes[0].read();
                if (me.quests.questRewarded(quest.id))
                    return null;
            }
        return problem == notNow ? null : problem is null ? "nobody takes it back" : problem;
    }

    /// Where `quest`'s ender went, speaks to each creature near with something to say (its first choice); whether
    /// there was one.
    private bool speakAround(uint quest)
    {
        import dmangos.world.creatures.npchandlers : NpcFlag;

        foreach (entry, quests; data.quests.creatureEnds)
            if (quests.canFind(quest))
                if (auto ender = scene.find(entry))
                {
                    foreach (wait; 0 .. 12) // (until it stands where it went)
                    {
                        const was = ender.position;
                        scene.run(10.seconds);
                        if (Scene.distance(was, ender.position) < 1)
                            break;
                    }
                    scene.placeHero(0, ender.position);
                }
        bool any;
        foreach (c; scene.map.creaturesNear(scene.hero.position, 40))
            if (c.alive && (c.npcValues.npcFlags & NpcFlag.gossip))
            {
                scene.gossip(c, [0, 0, 0]); // (Roanauk's oath is a menu deeper)
                any = true;
            }
        if (!any)
            return false;
        foreach (wait; 0 .. 30) // (until the ender takes quests back again, after walking home: up to five minutes)
        {
            scene.run(10.seconds);
            bool back;
            foreach (entry, quests; data.quests.creatureEnds)
                if (quests.canFind(quest))
                    if (auto ender = scene.find(entry))
                    {
                        back |= (ender.npcValues.npcFlags & NpcFlag.questGiver) != 0;
                        { import std.stdio : stderr; stderr.writefln("PROBE %s at %s flags %s home %s %s", wait, ender.position, ender.npcValues.npcFlags, ender.spawn.x, ender.spawn.y); }
                    }
            if (back)
                break;
        }
        return true;
    }

    /// Those who give (or take back) `quest` and stand before the character, whom it goes to one after the other.
    private auto standing(const uint[][uint] creatures, const uint[][uint] objects, uint quest, ref string problem)
    {
        ulong[] found;
        string absent;
        bool elsewhere; // (in a dungeon, or not at this season: not a finding)
        void look(const uint[][uint] ofKind, const Place[][uint] places, bool object)
        {
            foreach (entry, quests; ofKind)
            {
                if (found.length || !quests.canFind(quest))
                    continue;
                const spots = places.get(entry, null);
                size_t tried;
                foreach (ref p; spots)
                {
                    if (!onContinent(p.map) || p.seasonal)
                    {
                        elsewhere = true;
                        continue;
                    }
                    if (tried++ == 4)
                        break;
                    goTo(p);
                    const guid = object ? objectNear(entry, p.at) : creatureNear(entry, p.at);
                    if (guid)
                    {
                        found ~= guid;
                        break;
                    }
                }
                if (!found.length)
                    absent = !spots.length ? format!"%s %s is placed nowhere"(object ? "object" : "creature", entry)
                        : elsewhere ? notNow
                        : format!"%s %s is not to be seen (phase %s in area %s%s)"(object ? "object" : "creature",
                            entry, me.state.phaseMask, me.state.area,
                            strayed(spots[0]) ? ", and the character is not there" : "");
            }
        }
        look(creatures, sources.creatures, object: false);
        look(objects, sources.objects, object: true);
        if (!found.length)
            problem = absent;
        return found;
    }

    /// Why the giver `guid` would not hear the character: its flags, its distance, its phase (with
    /// `DMANGOS_QUEST_WALK_DETAIL` set).
    private string whyRefused(ulong guid)
    {
        import std.process : environment;

        if (!environment.get("DMANGOS_QUEST_WALK_DETAIL").length)
            return "";
        import dmangos.world.creatures.creature : Creature;

        auto c = cast(Creature) scene.map.findObject(guid);
        if (c is null)
            return "";
        import dmangos.world.combat.relations : canAttack;

        const foe = c.ai.hostVictim.guid;
        const may = canAttack(c.ai.relatingOf, scene.heroUnit.relating, scene.w.context.clientData);
        auto against = foe ? cast(Creature) scene.map.findObject(foe) : null;
        return format!" (npc flags %x of its template %s's %x, %.1f yards, %s, unit flags %x, %s, fights %s; may attack the character: %s, its faction %s)"(
            c.npcValues.npcFlags, c.template_.entry, c.template_.npcFlags, Scene.distance(c.position, scene.hero.position),
            scene.map.questSpawnVisible(me.state, guid) ? "seen" : "not seen", c.values.unitFlags,
            c.alive ? "alive" : "dead", foe == me.state.guid ? "the character" : against is null ? format!"%x"(foe)
                : format!"%s %s"(against.spawn.entry, against.template_.name), may, me.state.values.factionTemplate);
    }

    private bool strayed(const ref Place p)
    {
        return me.state.mapId != p.map || Scene.distance(scene.hero.position, p.at) > 2_000;
    }

    private static bool onContinent(uint map)
    {
        return map <= 1 || map == 530 || map == northrend || map == acherus;
    }

    /// To a place, on another continent if need be.
    private void goTo(const ref Place p)
    {
        // Quest spells can send the character on a flight. Its next tick would otherwise undo this teleport.
        foreach (wait; 0 .. 60)
        {
            if (!me.taxi.flying)
                break;
            scene.run(10.seconds);
        }
        assert(!me.taxi.flying, "the quest flight did not land");
        if (scene.mapId != p.map || me.state.mapId != p.map) // (or a quest took it elsewhere)
        {
            me.travel.teleportTo(p.map, p.at);
            scene.heroes[0].write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
            scene.mapId = p.map;
            scene.instance = me.instanceId;
        }
        scene.placeHero(0, p.at);
        me.explorer.checkZone(); // (its area's phase at once: the server looks once a second)
        scene.run(400.msecs);
    }

    private ulong creatureNear(uint entry, Position at)
    {
        foreach (c; scene.map.creaturesNear(at, 60))
            if (c.alive && c.spawn.entry == entry && scene.map.questSpawnVisible(me.state, c.guid))
            {
                if (Scene.distance(c.position, scene.hero.position) > 4)
                    scene.placeHero(0, c.position);
                return c.guid;
            }
        return 0;
    }

    private ulong objectNear(uint entry, Position at)
    {
        foreach (o; scene.map.objectsNear(at, 10))
            if (auto go = cast(GameObject) o)
                if (go.spawn.entry == entry)
                    return go.guid;
        return 0;
    }

    /// The first objective nothing meets, or null.
    private string unmet(const ref Quest quest)
    {
        foreach (i; 0 .. questObjectives)
        {
            const target = quest.reqCreatureOrGoId[i];
            if (target > 0 && quest.reqCreatureOrGoCount[i] && !credited(target))
                return format!"nothing credits creature %s"(target);
            if (target < 0 && quest.reqCreatureOrGoCount[i] && -target !in sources.objects && -target !in sources.named)
                return format!"object %s is placed nowhere"(-target);
            const item = quest.reqItemId[i];
            if (item && quest.reqItemCount[i] && item !in sources.items && item !in sources.named && item != quest.srcItemId)
                return format!"nothing gives item %s"(item);
        }
        if ((quest.specialFlags & specialExplorationOrEvent) && quest.id !in sources.named)
        {
            foreach (trigger, id; data.quests.triggerQuests)
                if (id == quest.id)
                    return null;
            return "nothing completes its event";
        }
        return null;
    }

    private bool credited(uint target)
    {
        if (target in sources.creatures || target in sources.named)
            return true;
        foreach (entry; sources.creditedBy.get(target, null))
            if (entry in sources.creatures || entry in sources.named)
                return true;
        return false;
    }

    /// Every objective is met.
    private void meet(const ref Quest quest)
    {
        import std.typecons : No;

        auto status = &me.quests.statusOf(quest.id);
        foreach (i; 0 .. questObjectives)
        {
            status.mobCount[i] = quest.reqCreatureOrGoCount[i];
            const item = quest.reqItemId[i];
            if (item && me.state.inventory.count(item) < quest.reqItemCount[i])
                me.storeLoot(item, quest.reqItemCount[i] - me.state.inventory.count(item), 0, No.sendError);
        }
        status.explored = true;
        if (quest.rewOrReqMoney < 0)
        {
            import dmangos.world.core.money : Copper;

            me.state.receive(Copper(1_000_000_000 - me.state.money.amount));
        }
        status.status = QuestState.complete;
        scene.run(200.msecs);
    }
}

/// The file of findings that are known and wait, or are meant so.
private bool[string] knownFindings()
{
    import std.file : exists, readText;
    import std.string : lineSplitter;

    enum file = "tools/harness/quest-walk-known.txt";
    bool[string] known;
    if (file.exists)
        foreach (line; readText(file).lineSplitter)
            if (line.length && !line.startsWith("#"))
                known[line.idup] = true;
    return known;
}

/// The whole of it: Northrend as a human and as an orc, Acherus as a Death Knight of each side.
unittest
{
    import std.algorithm.iteration : map;
    import std.algorithm.sorting : sort;
    import std.array : array, join, split;
    import std.conv : to;
    import std.file : write;
    import std.process : environment;
    import std.stdio : stderr;

    if (!haveRealData())
        return;
    const only = environment.get("DMANGOS_QUEST_WALK_ONLY", "").split(",").map!(s => s.to!uint).array;
    Sources sources;
    string[] lines;
    uint walked;
    void walkAs(string side, uint where, Position at, ubyte classId, ubyte race, uint level)
    {
        if (sources is null)
            sources = new Sources(new Scene(where, at, [classId], level).w.context.worldData);
        auto walk = new Walk(sources, side, where, at, classId, race, level);
        walk.go(walk.questsOf(where, only));
        walked += walk.walked;
        foreach (id, finding; walk.findings)
            lines ~= format!"%s %s %s: %s"(side, id, walk.data.quests.quest(id).title, finding);
    }
    walkAs("alliance", northrend, Position(2277, 5237, 11.4), classPaladin, human, 80);
    walkAs("horde", northrend, Position(2741, 6096, 76.9), 1, orc, 80);
    walkAs("acherus-alliance", acherus, Position(2355, -5665, 426), classDeathKnight, human, 58);
    walkAs("acherus-horde", acherus, Position(2355, -5665, 426), classDeathKnight, orc, 58);
    lines.sort;
    if (const report = environment.get("DMANGOS_QUEST_WALK_REPORT"))
        write(report, lines.join("\n") ~ "\n");
    const known = knownFindings();
    size_t fresh;
    foreach (line; lines)
        if (line !in known)
        {
            if (fresh++ < 40)
                stderr.writeln(line);
        }
    // (a known finding the walk no longer makes: the list only shrinks; with DMANGOS_QUEST_WALK_ONLY, of those quests)
    string[] gone;
    foreach (line, _; known)
    {
        const parts = line.split(" ");
        if (!lines.canFind(line) && (!only.length || (parts.length > 1 && only.canFind(parts[1].to!uint))))
            gone ~= line;
    }
    gone.sort;
    foreach (line; gone)
        stderr.writeln("the quest walk: passes now, take it off tools/harness/quest-walk-known.txt: ", line);
    stderr.writefln("the quest walk: %s walked, %s findings, %s of them new, %s known ones gone", walked, lines.length,
        fresh, gone.length);
    assert(!fresh, "quests that cannot be walked (tools/harness/quest-walk-known.txt)");
    assert(!gone.length, "known findings that pass now (take them off tools/harness/quest-walk-known.txt)");
}
