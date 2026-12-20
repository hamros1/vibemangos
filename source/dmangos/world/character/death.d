/**
 * A player's death and return: dying, releasing the spirit, the graveyards, reclaiming the corpse,
 * the spirit healer, resurrection, the corpse query and durability loss: `Death`, a part of
 * `dmangos.world.character.Character` (`Character.death`), which owns the death timer, the corpse and an offered
 * resurrection.
 *
 * Dead, a player lies rooted where it fell; released (or after six minutes outside instances, or logging out), it
 * is a ghost at the nearest graveyard of its team, its corpse left behind. Back within 40 yards of the
 * corpse, after a delay (30 seconds, longer for deaths close together), it comes back to life there
 * with half its health and mana; or the spirit healer brings it back at once, at the price of a
 * quarter of its gear's durability. Dying costs a tenth of what it wears.
 *
 * The ghost aura (spell 8326) and the night elf's wisp (20584) are applied by hand until there are
 * auras: the ghost flag, the speed their spells give (and the wisp's look for night elves), and walking on
 * water. The spirit healer leaves resurrection sickness. Not yet: ghosts hidden from the living (players see each
 * other both ways or not at all).
 */
module dmangos.world.character.death;

import dmangos.world.vehicles.vehicle : dismissFromVehicle;
import std.typecons : Flag, No, Yes;

import dmangos.world.data.clientdata : ClientData, Team, WorldSafeLocsEntry;
import dmangos.world.objects.movement : Position;
import dmangos.world.data.worlddata : graveyardLinkKey, WorldData;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.world.character.achievements : AchievementMark;
import dmangos.world.character : tellDrunkenState;
import dmangos.protocol.death : corpseQuery, deathReleaseLocation, noCorpse, playerSkinned, resurrectRequest;
import dmangos.protocol.item : durabilityDamageDeath;
import dmangos.protocol.movement : MoveOrder;
import dmangos.world.creatures.npchandlers : NpcFlag;

/// Corpse reclaim delays: 30 s, then 60 and 120 for deaths close together; `deathExpireStep` apart.
enum uint[3] corpseReclaimDelays = [30, 60, 120];
enum long deathExpireStep = 5 * 60; /// ditto
enum uint maxDeathCount = 3;        /// ditto

/// A player not released after this is released anyway.
enum uint autoReleaseMs = 6 * 60 * 1000;

/// The team ids `game_graveyard_zone.faction` uses.
public import dmangos.world.data.clientdata : allianceTeamFaction, hordeTeamFaction;

/// The team of a graveyard a battleground has closed.
enum uint teamInvalid = 1;

/**
 * The nearest graveyard for `team` linked to the area, else
 * the zone, else the map; on another map than the death (an instance), the one nearest to its ghost
 * entrance; null if none.
 */
const(WorldSafeLocsEntry)* closestGraveyard(const WorldData data, const ClientData client, uint map, Position at,
    uint team, uint zone, uint area, const(uint[uint]) linkTeams = null)
{
    const(WorldSafeLocsEntry)* fromLinks(uint key)
    {
        const links = data.graveyards.get(key, null);
        const(WorldSafeLocsEntry)* near, entrance, far;
        float nearDist = float.max, entranceDist = float.max;
        const ghost = map in data.ghostEntrances;
        foreach (link; links)
        {
            const entry = client.worldSafeLocs.lookup(link.safeLoc);
            // A battleground's own say first: whose it is, or nobody's.
            uint linkTeam = link.team;
            if (auto own = link.safeLoc in linkTeams)
                linkTeam = *own;
            if (entry is null || linkTeam == teamInvalid || (linkTeam != 0 && linkTeam != team))
                continue;
            if (entry.map != map)
            {
                if (ghost is null || ghost.map < 0 || uint(ghost.map) != entry.map || (ghost.x == 0 && ghost.y == 0))
                {
                    far = entry;
                    continue;
                }
                const d = (entry.x - ghost.x) ^^ 2 + (entry.y - ghost.y) ^^ 2;
                if (d < entranceDist)
                {
                    entranceDist = d;
                    entrance = entry;
                }
            }
            else
            {
                const d = (entry.x - at.x) ^^ 2 + (entry.y - at.y) ^^ 2 + (entry.z - at.z) ^^ 2;
                if (d < nearDist)
                {
                    nearDist = d;
                    near = entry;
                }
            }
        }
        return near !is null ? near : entrance !is null ? entrance : far;
    }

    enum uint areaLink = 0, mapLink = 1;
    const(WorldSafeLocsEntry)* found;
    if (area)
        found = fromLinks(graveyardLinkKey(area, areaLink));
    if (found is null && zone)
        found = fromLinks(graveyardLinkKey(zone, areaLink));
    if (found is null)
        found = fromLinks(graveyardLinkKey(map, mapLink));
    return found;
}

/// Seconds a ghost waits by its corpse, by how many deaths are recent.
uint corpseReclaimDelay(long deathExpireTime, long now) pure nothrow @nogc @safe
{
    uint count;
    if (deathExpireTime > now)
    {
        count = cast(uint)((deathExpireTime - now) / deathExpireStep);
        if (count >= maxDeathCount)
            count = maxDeathCount - 1;
    }
    return corpseReclaimDelays[count];
}

/// One more death; the next corpse waits longer if it comes soon.
long nextDeathExpireTime(long deathExpireTime, long now) pure nothrow @nogc @safe
{
    if (now < deathExpireTime)
    {
        const count = cast(uint)((deathExpireTime - now) / deathExpireStep + 1);
        return now + (count < maxDeathCount ? count + 1 : maxDeathCount) * deathExpireStep;
    }
    return now + deathExpireStep;
}

unittest
{
    assert(corpseReclaimDelay(0, 1000) == 30);
    // A death at 1000, released a second later: 30 s (in the very second of the death, whole-number
    // division makes it 60).
    const once = nextDeathExpireTime(0, 1000);
    assert(once == 1300 && corpseReclaimDelay(once, 1001) == 30 && corpseReclaimDelay(once, 1000) == 60);
    const twice = nextDeathExpireTime(once, 1010);
    assert(corpseReclaimDelay(twice, 1011) == 60, "another within five minutes: 60 s");
    const thrice = nextDeathExpireTime(twice, 1020);
    assert(corpseReclaimDelay(thrice, 1021) == 120 && corpseReclaimDelay(thrice, 1020 + 900) == 30);
}

/// See the module documentation: a part of `Character` (design audit C1), its state its own.
final class Death
{
    import dmangos.world.spells.aurahandlers : PlayerAuras;
    import dmangos.world.instances.battlefield : Battlefield;
    import dmangos.world.character.durability : Durability;
    import dmangos.world.character.exploration : Explorer;
    import dmangos.world.gm.actions : GmActions;
    import dmangos.world.combat.combathandlers : Melee;
    import dmangos.world.character.moveorders : MoveOrders;
    import dmangos.world.creatures.npchandlers : NpcServices;
    import dmangos.world.creatures.pethandlers : Pets;
    import dmangos.world.character.questhandlers : QuestLog;
    import dmangos.world.spells.spellhandlers : Spells;
    import dmangos.world.social.tradehandlers : Trading;
    import dmangos.world.character.teleport : Travel;
    import dmangos.world.events.zonepvp : ZonePvp;
    import dmangos.world.character.roles : peer, ConnectedPlayer;
    import dmangos.world.character : Character;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.core.idsource : IdSource;
    import dmangos.world.core.map : MapDirectory;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.instances.dungeons : Dungeons;
    import dmangos.world.social.group : Groups;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.bytes;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.social.group : GroupUpdate;

    private ConnectedPlayer me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        PlayerAuras auras;
        Battlefield battlefield;
        Durability durability;
        Explorer explorer;
        GmActions gmActions;
        Melee melee;
        MoveOrders moveOrders;
        NpcServices npcs;
        Pets pets;
        QuestLog quests;
        Spells spells;
        Trading trading;
        Travel travel;
        ZonePvp zonePvp;
    }

    // What it uses of the world, handed at construction.
    private WorldContext context;
    private Dungeons dungeons;
    private WorldEnvironment env;
    private Groups groups;
    private IdSource ids;
    private MapDirectory maps;

    ///
    this(Character me,
         WorldContext context,
         Dungeons dungeons,
         WorldEnvironment env,
         Groups groups,
         IdSource ids,
         MapDirectory maps)
    {
        this.me = me;
        this.character = me;
        this.context = context;
        this.dungeons = dungeons;
        this.env = env;
        this.groups = groups;
        this.ids = ids;
        this.maps = maps;
    }

    import dmangos.protocol.death : ClientResurrectResponse;
    import core.time : Duration;
    import dmangos.log : info;
    import dmangos.world.data.clientdata : WorldSafeLocsEntry;
    import dmangos.world.character.corpse : Corpse, CorpseType, corpseReclaimRadius;
    import dmangos.world.data.database : CorpseRecord;
    import dmangos.world.character.death;
    import dmangos.world.core.defines : Power, UnitFlags;
    import dmangos.world.objects.movement : baseMoveSpeed, MoveType, Position;
    import dmangos.protocol.opcodes;
    import dmangos.world.session.packets;
    import dmangos.world.character.player : DeathState, PlayerFlags;
    import dmangos.protocol.updatefields;

package(dmangos.world):
    private int deathTimer;        // until a body not released is released anyway
    Corpse corpse;                 // the body, while there is one (`Character.ownCorpse`)
    private enum ubyte releaseTimer = 0x08; // PLAYER_FIELD_BYTE_RELEASE_TIMER

    void writeHandoff(ref ByteWriter writer)
    {
        writer.put(cast(ubyte) me.state.deathState);
        if (me.state.deathState == DeathState.corpse)
        {
            writer.put(deathTimer);
            writer.put(me.state.values.get!PLAYER_SELF_RES_SPELL);
        }
        else if (me.state.deathState == DeathState.ghost)
        {
            writer.put(corpse !is null);
            if (corpse !is null)
                corpse.writeHandoff(writer);
        }
    }

    void readHandoff(ref ByteReader reader)
    {
        me.state.deathState = cast(DeathState) reader.read!ubyte;
        if (me.state.deathState == DeathState.corpse)
        {
            deathTimer = reader.read!int;
            me.state.values.set!PLAYER_SELF_RES_SPELL(reader.read!uint);
            me.state.values.setHealth(0u);
            me.state.values.set!UNIT_DYNAMIC_FLAGS(0u);
            if (deathTimer > 0) // none in an instance (`playerDied`)
                me.state.values.setByte!PLAYER_FIELD_BYTES(0, me.state.values.getByte!PLAYER_FIELD_BYTES(0) | releaseTimer);
        }
        else if (me.state.deathState == DeathState.ghost)
        {
            if (reader.read!bool)
                corpse = new Corpse(me.state.lowGuid, reader);
            me.state.values.setHealth(1u);
            setGhostAppearance(on: true);
        }
    }

    /// Transfer the representation with its player while keeping the corpse's original location.
    void corpseLeaving()
    {
        if (corpse is null)
            return;
        if (auto there = maps.existingMap(corpse.map, corpse.instanceId))
            if (there.findObject(corpse.guid) is corpse)
                there.removeObject(corpse.guid);
        corpse = null;
    }

    void corpseArriving()
    {
        if (corpse !is null && (!corpse.instanceId || dungeons.hostsDungeon(corpse.map)))
            maps.map(corpse.map, corpse.instanceId).addObject(corpse);
    }

    /**
     * The player died: a tenth of what it wears is worn out (killed
     * by a creature), it stops fighting, and lies rooted where it fell until it releases its spirit.
     */
    /// On a dungeon, raid or battleground map.
    private bool inInstance()
    {
        const entry = env.clientData.maps.lookup(me.state.mapId);
        return entry !is null && (entry.isDungeon || entry.isBattleground);
    }

    /// What else hears of the player's death, once it is dead (`playerDied`): Hardcore's guild notice.
    package(dmangos.world) void delegate()[] died;

    package(dmangos.world) void playerDied(Flag!"byCreature" byCreature)
    {
        info!"%s: '%s' died"(me.remoteAddress, me.state.name);
        // A way back of its own (a Soulstone, Reincarnation): the client offers it while it lies dead.
        me.state.values.set!PLAYER_SELF_RES_SPELL(env.settings.hardcore ? 0 : selfResurrectionSpell());
        pets.onLeave(); // the pet goes with its owner's death, and comes back with its life
        spells.spellsOnLeave(leavingMap: false);
        zonePvp.died(); // Silithyst falls where its carrier does
        dismissFromVehicle(character); // 3.3.5a: out of its vehicle
        auras.removeOnDeath();
        const drunkenBefore = me.state.drunkenState;
        me.state.setDrunk(0); // death sobers (`SetDeathState`)
        tellDrunkenState(character, drunkenBefore);
        trading.cancelTrade(Yes.tellMe);
        melee.stop(No.clientInitiated);
        if (byCreature)
        {
            durability.lossAll(0.10, No.inventory);
            me.deliver(durabilityDamageDeath());
        }
        static if (isWotlk)
            me.state.markAchievement(AchievementMark.died);
        me.state.values.setHealth(0u);
        me.state.deathState = DeathState.corpse;
        import dmangos.world.creatures.pethandlers : classHunter;
        import dmangos.world.spells.huntermarks : tracksHunterLifetime;

        if (tracksHunterLifetime && me.state.classId == classHunter)
            me.map.world.hunterMarks.casterDied(me.state.lowGuid);
        gmActions.sendMovementOrder(MoveOrder.root);
        me.state.values.set!UNIT_DYNAMIC_FLAGS(0u);
        // Released anyway after six minutes, but in a dungeon, a raid or a battleground: patch 1.11 "removed" the
        // release timers "from instances"; the 1.12.1 client counts down only with the release-timer bit
        // (docs/research/rules-second-pass.md, 505).
        if (!inInstance())
        {
            me.state.values.setByte!PLAYER_FIELD_BYTES(0, me.state.values.getByte!PLAYER_FIELD_BYTES(0) | releaseTimer);
            deathTimer = autoReleaseMs;
        }
        else
            deathTimer = 0;
        me.state.data.deathExpireTime = nextDeathExpireTime(me.state.data.deathExpireTime, env.unixTime);
        me.flushPlayerChanges();
        foreach (listener; died)
            listener();
        if (auto group = groups.of(me.state.guid))
            group.updatePlayerOutOfRange(character, GroupUpdate.status | GroupUpdate.currentHealth);
    }

    /// The player releases its spirit.
    @Handles(Opcode.CMSG_REPOP_REQUEST, WorldState.inWorld)
    void handleRepopRequest()
    {
        if (me.state.deathState != DeathState.corpse)
            return;
        pets.leaveGhoul();
        buildPlayerRepop();
        repopAtGraveyard();
    }

    /**
     * The player becomes a ghost (the ghost aura), its corpse left where it lay (and saved), with one
     * health; it can move again, and is told how long its corpse makes it wait.
     */
    package void buildPlayerRepop()
    {
        deathTimer = 0;
        me.state.deathState = DeathState.ghost;
        setGhost(on: true);
        corpse = new Corpse(me.state, CorpseType.resurrectablePve, env.unixTime);
        corpse.instanceId = me.instanceId;
        // In a battleground the body's insignia may be taken (`removedInsignia`), from the corpse now.
        if (me.state.values.hasAnyFlag!UNIT_FIELD_FLAGS(UnitFlags.skinnable))
        {
            import dmangos.world.character.corpse : CorpseFlags;

            me.state.values.removeFlags!UNIT_FIELD_FLAGS(UnitFlags.skinnable);
            corpse.values.addFlags!CORPSE_FIELD_FLAGS(CorpseFlags.lootable);
            corpse.values.clearChanges();
        }
        me.map.addObject(corpse);
        auto record = CorpseRecord(me.state.lowGuid, corpse.at.x, corpse.at.y, corpse.at.z, corpse.at.orientation,
            corpse.map, corpse.ghostTime, cast(ubyte) corpse.type);
        env.worldDatabase.saveCorpse(record);
        me.state.values.setHealth(1u);
        gmActions.sendMovementOrder(MoveOrder.unroot);
        sendReclaimDelay();
        me.flushPlayerChanges();
        quests.failOnDeath(); // on release, as CMaNGOS confirms
    }

    /// Tells the client how long until the ghost may take its body back, in milliseconds.
    void sendReclaimDelay()
    {
        if (corpse is null)
            return;
        const now = env.unixTime;
        const ready = corpse.ghostTime + corpseReclaimDelay(me.state.data.deathExpireTime, corpse.ghostTime);
        if (now >= ready)
            return;
        me.deliver(imported!"dmangos.protocol.death".corpseReclaimDelay(cast(uint)((ready - now) * 1000)));
    }

    /// Where a ghost comes to graveyard `grave`, facing its spirit healer (patch 1.8: "all graveyards adjusted so that the
    /// spirit faces the Spirit Healer").
    private Position ghostArrival(const ref WorldSafeLocsEntry grave)
    {
        const place = grave.id in env.worldData.safeLocations;
        return Position(grave.x, grave.y, grave.z, place is null ? 0 : place.orientation);
    }

    /// The ghost goes to the nearest graveyard of the player's team; where it is if there is none.
    package(dmangos.world) void repopAtGraveyard()
    {
        const at = me.state.position;
        uint[2] zoneAndArea = [me.state.zone, me.state.area];
        explorer.serverZoneAndArea(zoneAndArea);
        auto grave = zonePvp.graveyard(zoneAndArea[1]);
        if (grave is null)
            grave = closestGraveyard(env.worldData, env.clientData, me.state.mapId, at, teamId,
                zoneAndArea[0], zoneAndArea[1], battlefield.battlegroundGraveyards());
        deathTimer = 0;
        if (grave !is null)
        {
            travel.commandTeleport(grave.map, ghostArrival(*grave));
            static if (isTbc)
                if (me.state.deathState != DeathState.alive)
                    me.deliver(deathReleaseLocation(grave.map, grave.x, grave.y,
                        grave.z));
        }
        else
            me.map.refreshVisibility(character); // the spirit healers here, now that it is dead
    }

    /// The player's team as `game_graveyard_zone` knows it.
    @property uint teamId()
    {
        return env.clientData.teamForRace(me.state.race) == imported!"dmangos.world.data.clientdata".Team.horde ? hordeTeamFaction : allianceTeamFaction;
    }

    /**
     * The ghost aura (8326), and the night elf's wisp (20584): the ghost flag, run and swim speeds
     * up by their spells (and the wisp's look), and walking on water; or all of it gone
     * (`dmangos.world.character.moveorders`: `refreshSpeeds`, `refreshMovementAuras`).
     */
    void setGhost(bool on)
    {
        setGhostAppearance(on);
        moveOrders.refreshSpeeds();
        moveOrders.refreshMovementAuras();
    }

    void setGhostAppearance(bool on)
    {
        enum uint wispDisplay = 1825; // creature 12861, the wisp of spell 20584's transform
        enum ubyte raceNightElf = 4;
        const wisp = me.state.race == raceNightElf;
        const flags = me.state.values.get!PLAYER_FLAGS;
        me.state.values.set!PLAYER_FLAGS(on ? flags | PlayerFlags.ghost : flags & ~PlayerFlags.ghost);
        if (on)
            moveOrders.ghostSpeeds = ghostSpeeds(env.worldData.spells.spell(wisp ? 20_584 : 8_326));
        if (wisp)
            me.state.values.set!UNIT_FIELD_DISPLAYID(on ? wispDisplay : me.state.values.get!UNIT_FIELD_NATIVEDISPLAYID);
    }

    /**
     * The ghost aura's run and swim factors: its spell's `MOD_INCREASE_SPEED` and `MOD_INCREASE_SWIM_SPEED` (8326:
     * 25% on 1.12, 50% on 3.3.5a; the wisp's 20584: 50%, 75%).
     */
    private static float[2] ghostSpeeds(const(SpellInfo)* spell)
    {
        import dmangos.world.spells.ids : AuraType, SpellEffect;

        float[2] factors = [1, 1];
        if (spell !is null)
            foreach (i; 0 .. 3)
                if (spell.effect[i] == SpellEffect.applyAura)
                {
                    if (spell.casting.applyAuraName[i] == AuraType.modIncreaseSpeed)
                        factors[0] = 1 + spell.simpleValue(i) / 100.0f;
                    else if (spell.casting.applyAuraName[i] == AuraType.modIncreaseSwimSpeed)
                        factors[1] = 1 + spell.simpleValue(i) / 100.0f;
                }
        return factors;
    }

    /// The ghost takes its body back, if near it and the delay is over.
    @Handles(Opcode.CMSG_RECLAIM_CORPSE, WorldState.inWorld)
    void handleReclaimCorpse(const ClientGuid request)
    {
        if (me.state.deathState != DeathState.ghost || corpse is null || env.settings.hardcore)
            return;
        const now = env.unixTime;
        if (corpse.ghostTime + corpseReclaimDelay(me.state.data.deathExpireTime, corpse.ghostTime) > now)
            return;
        if (corpse.map != me.state.mapId || corpse.instanceId != me.instanceId)
            return;
        const d = corpse.at, p = me.state.position;
        if (d.distanceSq(p) > corpseReclaimRadius ^^ 2)
            return;
        bringBack(0.5f);
        spawnCorpseBones();
    }

    /// The spirit healer: back to life at once, gear a quarter worn.
    @Handles(Opcode.CMSG_SPIRIT_HEALER_ACTIVATE, WorldState.inWorld)
    void handleSpiritHealerActivate(const ClientGuid request)
    {
        enum uint spiritHealer = NpcFlag.spiritHealer;
        if (me.state.deathState != DeathState.ghost || env.settings.hardcore)
            return;
        if (npcs.interactable(request.guid, spiritHealer) is null)
            return;
        bringBack(0.5f);
        durability.lossAll(0.25, Yes.inventory);
        applyResurrectionSickness();
        // To the graveyard nearest the corpse, if that is another than the one nearest the ghost.
        const(WorldSafeLocsEntry)* corpseGrave, ghostGrave;
        if (corpse !is null)
        {
            corpseGrave = closestGraveyard(env.worldData, env.clientData, corpse.map, corpse.at, teamId, 0, 0);
            ghostGrave = closestGraveyard(env.worldData, env.clientData, me.state.mapId, me.state.position, teamId, 0, 0,
                battlefield.battlegroundGraveyards());
        }
        spawnCorpseBones();
        if (corpseGrave !is null && corpseGrave !is ghostGrave)
            travel.commandTeleport(corpseGrave.map, ghostArrival(*corpseGrave));
    }

    /**
     * Resurrection sickness (spell 15007) after the spirit healer: none below `death_sickness_level`;
     * a minute for each level from it, up to the full ten minutes nine levels on.
     */
    void applyResurrectionSickness()
    {
        import core.time : minutes;
        import dmangos.world.spells.casting : SpellTargets, TargetFlags;

        enum uint resurrectionSickness = 15007;
        const start = cast(int) env.settings.deathSicknessLevel;
        const level = cast(int) me.state.level;
        if (level < start)
            return;
        const spell = env.worldData.spells.spell(resurrectionSickness);
        if (spell is null)
            return;
        spells.castSpell(spell, SpellTargets(TargetFlags.self, me.state.guid), Yes.triggered, 0);
        if (level < start + 9)
            if (auto aura = me.state.auras.find(resurrectionSickness))
            {
                aura.duration = aura.maxDuration = cast(int)((level - start + 1).minutes.total!"msecs");
                auras.sendDuration(aura);
            }
    }

    /// The client asks where the corpse is, for the map (its instance's entrance on another map).
    @Handles(Opcode.MSG_CORPSE_QUERY, WorldState.inWorld)
    void handleCorpseQuery()
    {
        if (corpse is null)
            return me.deliver(noCorpse());
        int mapId = corpse.map;
        float x = corpse.at.x, y = corpse.at.y, z = corpse.at.z;
        if (corpse.map != me.state.mapId)
            if (const entrance = corpse.map in env.worldData.ghostEntrances)
                if (entrance.map >= 0)
                {
                    mapId = entrance.map;
                    x = entrance.x;
                    y = entrance.y;
                    z = context.terrain(entrance.map) is null ? 0 : context.terrain(entrance.map).heightStatic(x, y,
                        1000);
                }
        me.deliver(corpseQuery(mapId, x, y, z, corpse.map));
    }

    /**
     * The spell that brings this player back by itself, as it dies: a Soulstone's (its Soulstone
     * Resurrection aura's rank), one time in ten the Twisting Nether's, or Reincarnation (known, ready,
     * with an Ankh); 0 if none.
     */
    private uint selfResurrectionSpell()
    {
        import std.random : uniform;
        import dmangos.world.spells.auras : AuraType;

        static immutable uint[2][7] soulstones = [[20707, 3026], [20762, 20758], [20763, 20759], [20764, 20760],
            [20765, 20761], [27239, 27240], [47_883, 47_882]];
        enum uint twistingNether = 23701, twistingNetherSpell = 23700;
        enum uint reincarnationPassive = 20608, reincarnation = 21169, ankh = 17030;
        uint spell;
        foreach (aura; me.state.auras.list)
        {
            bool dummy;
            foreach (i; 0 .. 3)
                dummy |= (aura.effects & (1 << i)) && aura.type(i) == AuraType.dummy;
            if (!dummy)
                continue;
            foreach (pair; soulstones)
                if (aura.spell.id == pair[0])
                    return pair[1];
            if (aura.spell.id == twistingNether && uniform(0, 100, me.map.random) < 10)
                spell = twistingNetherSpell;
        }
        if (spell)
            return spell;
        if (me.state.knowsSpell(reincarnationPassive) && spells.cooldowns.ready(reincarnation)
                && me.state.inventory.count(ankh) > 0)
            return reincarnation;
        return 0;
    }

    /// The client uses the way back the player has (`PLAYER_SELF_RES_SPELL`): its spell is cast, its reagents and cooldown taken.
    @Handles(Opcode.CMSG_SELF_RES, WorldState.inWorld)
    void handleSelfRes()
    {
        const id = me.state.values.get!PLAYER_SELF_RES_SPELL;
        if (!id || me.state.deathState == DeathState.alive || env.settings.hardcore)
            return;
        me.state.values.set!PLAYER_SELF_RES_SPELL(0u);
        const spell = env.worldData.spells.spell(id);
        if (spell is null)
            return;
        foreach (i, reagent; spell.reagents)
            if (reagent > 0 && spell.casting.reagentCount[i])
                me.state.inventory.destroyCount(reagent, spell.casting.reagentCount[i]);
        me.flushInventory();
        spells.cooldowns.start(spell);
        // Its effect at once: the dead cannot cast, and the spell is nothing but the way back.
        import std.random : uniform01;
        import dmangos.world.spells.casting : effectValue;

        enum uint selfResurrectEffect = 94;
        foreach (i; 0 .. 3)
            if (spell.effect[i] == selfResurrectEffect)
                selfResurrect(spell, i, spells.effectMod(spell, i, effectValue(*spell, i, me.state.level, uniform01(me.map.random)))); // (Improved Reincarnation)
    }

    /// Spell effect 94: the player comes back by itself, with the effect's share (or, negative, amount) of health and mana.
    package(dmangos.world) void selfResurrect(const(SpellInfo)* spell, size_t i, int value)
    {
        if (me.state.deathState == DeathState.alive || env.settings.hardcore)
            return;
        ref const v = me.state.values;
        const maxHealth = v.maxHealth, maxMana = v.maxPower(Power.mana);
        uint health, mana;
        if (value < 0)
        {
            health = cast(uint)(-value);
            mana = spell.miscValue[i] > 0 ? spell.miscValue[i] : 0;
        }
        else
        {
            health = cast(uint)(ulong(maxHealth) * value / 100);
            mana = cast(uint)(ulong(maxMana) * value / 100);
        }
        bringBack(0);
        me.state.values.setHealth(health == 0 ? 1 : health < maxHealth ? health : maxHealth);
        me.state.values.setPower(Power.mana, mana < maxMana ? mana : maxMana);
        me.state.values.setPower(Power.rage, 0u);
        me.state.values.setPower(Power.energy, me.state.values.maxPower(Power.energy));
        me.flushPlayerChanges();
        spawnCorpseBones();
    }

    private ulong resurrectBy;          /// who offered to bring this player back (0: nobody)
    private uint resurrectMap;
    private Position resurrectAt;       /// where the offer brings it: beside the one who made it
    private uint resurrectHealth, resurrectMana;
    private bool resurrectAsGhoul;      /// the offer is Raise Ally's: not life, but its ghoul to play

    /**
     * Another's resurrection spell would bring this dead player back (`SMSG_RESURRECT_REQUEST`): remembered
     * until the player answers. A second offer while one waits is not made.
     */
    package(dmangos.world) void resurrectRequested(ulong caster, uint mapId, Position at, uint health, uint mana, bool waitForTimer,
        string casterName = "")
    {
        import dmangos.bytes : ByteWriter;

        if (me.state is null || me.state.deathState == DeathState.alive || resurrectBy || env.settings.hardcore)
            return;
        resurrectBy = caster;
        resurrectMap = mapId;
        resurrectAt = at;
        resurrectHealth = health;
        resurrectMana = mana;
        resurrectAsGhoul = false;
        me.deliver(resurrectRequest(caster, casterName, waitForTimer));
    }

    /// 3.3.5a's Raise Ally of Death Knight `caster` at this player, dead where it fell: if it accepts, it plays a ghoul.
    package(dmangos.world) void ghoulOffered(ulong caster)
    {
        if (me.state is null || me.state.deathState != DeathState.corpse || resurrectBy || pets.playsGhoul)
            return;
        resurrectRequested(caster, me.state.mapId, me.state.position, 0, 0, false);
        resurrectAsGhoul = resurrectBy == caster;
    }

    /**
     * A creature's resurrection spell at this dead player (CMaNGOS's `EffectResurrect` of a creature's cast: Mandokir's
     * chained spirits' Revive): offered to come back beside creature `caster`, of `name`, with the effect's share of
     * health and mana (or, for `SPELL_EFFECT_RESURRECT_NEW`, its amounts).
     */
    package(dmangos.world) void resurrectedByCreature(const(SpellInfo)* spell, size_t i, int value, uint mapId, Position at,
        ulong caster)
    {
        import dmangos.world.spells.ids : SpellEffect;

        if (me.state is null || me.state.deathState == DeathState.alive)
            return;
        uint health, mana;
        if (spell.effect[i] == SpellEffect.resurrectNew)
        {
            health = value > 0 ? value : 0;
            mana = spell.miscValue[i] > 0 ? spell.miscValue[i] : 0;
        }
        else
        {
            const share = value > 0 ? value : 0;
            health = cast(uint)(ulong(me.state.values.maxHealth) * share / 100);
            mana = cast(uint)(ulong(me.state.values.maxPower(0)) * share / 100);
        }
        string name;
        if (auto creature = me.map is null ? null : me.map.creatureAt(caster))
            name = creature.template_.name;
        resurrectRequested(caster, mapId, at, health, mana, !spell.noResurrectTimer, name);
    }

    /**
     * The dead player answers an offer of resurrection: declined, it is forgotten; accepted (from the one
     * who made it), the player is taken to where the offer was made and comes back to life with the
     * spell's health and mana (no rage, full energy), its corpse gone.
     */
    @Handles(Opcode.CMSG_RESURRECT_RESPONSE, WorldState.inWorld)
    void handleResurrectResponse(const ClientResurrectResponse request)
    {
        const from = request.from;
        const accept = request.accept != 0;
        if (me.state.deathState == DeathState.alive)
            return;
        if (!accept)
        {
            resurrectBy = 0;
            return;
        }
        if (from != resurrectBy || from == 0)
            return;
        resurrectBy = 0;
        if (resurrectAsGhoul)
            return pets.playGhoulOf(from);
        const health = resurrectHealth, mana = resurrectMana;
        if (resurrectMap == me.state.mapId)
            travel.teleportTo(resurrectMap, Position(resurrectAt.x, resurrectAt.y, resurrectAt.z, me.state.position.orientation));
        bringBack(0);
        ref v = me.state.values;
        const maxHealth = v.maxHealth, maxMana = v.maxPower(Power.mana);
        v.setHealth(health == 0 ? 1 : health < maxHealth ? health : maxHealth);
        v.setPower(Power.mana, mana < maxMana ? mana : maxMana);
        v.setPower(Power.rage, 0u);
        v.setPower(Power.energy, v.maxPower(Power.energy));
        me.flushPlayerChanges();
        spawnCorpseBones();
    }

    /// Resurrects the player: alive, the ghost aura gone, with `restore` of its health, mana and energy (no rage).
    public void bringBack(float restore)
    {
        pets.leaveGhoul();
        me.state.deathState = DeathState.alive;
        me.state.values.set!PLAYER_SELF_RES_SPELL(0u);
        deathTimer = 0;
        setGhost(on: false);
        gmActions.sendMovementOrder(MoveOrder.unroot);
        enum ubyte releaseTimer = 0x08;
        me.state.values.setByte!PLAYER_FIELD_BYTES(0, me.state.values.getByte!PLAYER_FIELD_BYTES(0) & ~releaseTimer);
        ref v = me.state.values;
        if (restore > 0)
        {
            v.setHealth(cast(uint)(v.maxHealth * restore));
            v.setPower(Power.mana, cast(uint)(v.maxPower(Power.mana) * restore));
            v.setPower(Power.rage, 0u);
            v.setPower(Power.energy, cast(uint)(v.maxPower(Power.energy) * restore));
        }
        me.flushPlayerChanges();
        me.map.refreshVisibility(character); // the spirit healers go
        pets.onArrival();
        if (auto group = groups.of(me.state.guid))
            group.updatePlayerOutOfRange(character, GroupUpdate.status | GroupUpdate.currentHealth | GroupUpdate.currentPower);
        info!"%s: '%s' came back to life"(me.remoteAddress, me.state.name);
    }

    /**
     * The corpse is gone, and so is its row; bones lie where it was for an hour (CMaNGOS's
     * `ConvertCorpseForPlayer`, `Death.Bones.World` and `.BattleGround` on), if its map is here. Returns them.
     */
    package(dmangos.world) Corpse spawnCorpseBones()
    {
        import dmangos.world.objects : HighGuid, makeGuid;

        if (corpse is null)
            return null;
        Corpse bones;
        if (auto there = maps.existingMap(corpse.map, corpse.instanceId))
        {
            there.removeObject(corpse.guid);
            bones = new Corpse(corpse, makeGuid(HighGuid.corpse, ids.nextTemporaryCounter()), env.unixTime);
            there.addObject(bones);
            context.bonesLeft(there, bones);
        }
        env.worldDatabase.deleteCorpse(me.state.lowGuid);
        corpse = null;
        gmActions.savePlayer();
        return bones;
    }

    /// Dead in a battleground: its insignia may be taken (`UNIT_FLAG_SKINNABLE`, then the corpse's lootable flag).
    package(dmangos.world) void markInsignia()
    {
        me.state.values.addFlags!UNIT_FIELD_FLAGS(UnitFlags.skinnable);
        me.flushPlayerChanges();
    }

    /**
     * An enemy (`looter`) took this player's insignia in a battleground (`SPELL_EFFECT_SKIN_PLAYER_CORPSE`,
     * CMaNGOS's `Player::RemovedInsignia`): released if it was not, its corpse turned to bones the looter may
     * loot: a little money by its level, and the battleground's reference loot.
     */
    package(dmangos.world) void removedInsignia(Character looter)
    {
        import std.random : uniform;
        import dmangos.world.character.corpse : corpseDynLootable;
        import dmangos.world.character.loot : Loot, Looter;

        auto copy = battlefield.current();
        if (copy is null)
            return;
        bool repop;
        if (me.state.deathState == DeathState.corpse)
        {
            buildPlayerRepop();
            repopAtGraveyard();
            repop = true;
        }
        if (corpse is null)
            return;
        me.deliver(playerSkinned(repop));
        auto bones = spawnCorpseBones();
        if (bones is null || looter.map is null)
            return;
        bones.values.set!CORPSE_FIELD_DYNAMIC_FLAGS(corpseDynLootable);
        auto loot = new Loot(bones.guid, (ulong guid) => guid == looter.state.guid ? cast(Looter) looter : null);
        loot.clock = () => env.unixTime;
        loot.owners[looter.state.guid] = true;
        loot.currentLooter = looter.state.guid;
        if (const t = copy.type in env.worldData.battlegroundTemplates)
            if (t.skinLoot)
                if (const template_ = env.worldData.loot.reference[t.skinLoot])
                    loot.fill(template_, env.worldData.loot, env.worldData.items, looter.map.random, (uint) => true,
                        (ulong, item) => true);
        // "lvl10: ~6copper, lvl70: ~9silver"
        loot.gold = cast(uint)(uniform(50, 151) * 0.016f * ((cast(float) me.state.level) / 5.76f) ^^ 2.5f);
        auto there = looter.map;
        loot.changed = () => there.flushObjectChanges(bones);
        bones.loot = loot;
        there.flushObjectChanges(bones);
        loot.showContentTo(looter);
    }

    /// The death timer: a body not released in six minutes is released.
    void update(Duration elapsed)
    {
        if (me.state.deathState != DeathState.corpse || deathTimer <= 0)
            return;
        deathTimer -= cast(int) elapsed.total!"msecs";
        if (deathTimer > 0)
            return;
        buildPlayerRepop();
        repopAtGraveyard();
    }

    /**
     * Entering the world: a player saved as a ghost (`PLAYER_FLAGS_GHOST`) is one again, with its
     * corpse where it lay; one saved dead without being released (it never was: logging out releases)
     * comes back to life.
     */
    void onLogin()
    {
        if (!(me.state.data.playerFlags & PlayerFlags.ghost))
            return;
        const saved = env.worldDatabase.loadCorpse(me.state.lowGuid);
        if (saved.isNull)
        {
            // No corpse: nothing to come back to, so rather than a ghost without one, back to life.
            me.state.values.removeFlags!PLAYER_FLAGS(PlayerFlags.ghost);
            return;
        }
        me.state.deathState = DeathState.ghost;
        const c = saved.get;
        corpse = new Corpse(me.state, cast(CorpseType) c.type, c.time, c.map, Position(c.x, c.y, c.z, c.orientation));
        if (c.map == me.state.mapId)
            me.map.addObject(corpse);
        else
            maps.map(c.map).addObject(corpse);
        me.state.values.setHealth(1u);
        setGhost(on: true);
        sendReclaimDelay();
        me.flushPlayerChanges();
        me.map.refreshVisibility(character);
    }

    /// On logout: a body not released is released (and goes to its graveyard) before the save.
    void onLogout()
    {
        if (me.state.deathState != DeathState.corpse)
            return;
        buildPlayerRepop();
        const at = me.state.position;
        uint[2] zoneAndArea = [me.state.zone, me.state.area];
        explorer.serverZoneAndArea(zoneAndArea);
        if (const grave = closestGraveyard(env.worldData, env.clientData, me.state.mapId, at, teamId,
                zoneAndArea[0], zoneAndArea[1], battlefield.battlegroundGraveyards()))
        {
            // No teleport while leaving: the save puts the ghost at its graveyard.
            me.state.data.map = grave.map;
            character.instanceId_ = 0; // graveyards are outside
            me.state.movement.position = ghostArrival(*grave);
        }
    }
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

/// Both unreleased bodies and ghosts keep their death state through a player handoff.
unittest
{
    import core.time : MonoTime, seconds;
    import dmangos.grid : cellKeyAt;
    import dmangos.world.core.map : Map;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.character.player : DeathState, PlayerState;
    import dmangos.world.cluster.replication : Replicator;
    import dmangos.world.tests.testclient;
    import dmangos.protocol.updatefields : PLAYER_SELF_RES_SPELL, UNIT_FIELD_HEALTH;

    static final class CorpseReplicas : Replicator
    {
        Map observer;
        void create(ushort peer, uint map, ulong cell, ulong guid, const(ubyte)[] state, ulong ownership)
        {
            observer.replicaCreated(2, cell, guid, state);
        }
        void values(ushort peer, uint map, ulong guid, const(ubyte)[] slots) { observer.replicaValues(2, guid, slots); }
        void remove(ushort peer, uint map, ulong guid) { observer.replicaRemoved(2, guid); }
        void move(ushort, uint, ulong, ushort, const(ubyte)[], const(ubyte)[]) {}
        void inRange(ushort, uint, Position, float, ushort, const(ubyte)[]) {}
    }

    foreach (released; [false, true])
    {
        auto db = newDatabase();
        auto oldOwner = newCreationContext(db), newOwner = newCreationContext(db);
        auto relay = new TestPlayerRelay(oldOwner, newOwner);
        auto now = MonoTime.currTime;
        oldOwner.clock = newOwner.clock = () => now;
        const fell = Position(-8949.95f, -132.49f, 83.53f, 1.97f);
        auto client = loggedIn(oldOwner, db, 7, "Anduin", fell);
        client.session.character.death.playerDied(No.byCreature);
        (cast(PlayerState) client.session.state).values.set!PLAYER_SELF_RES_SPELL(2584u);
        const body = makeGuid(HighGuid.corpse, 7);
        if (released)
            client.write(Opcode.CMSG_REPOP_REQUEST, null);
        auto from = oldOwner.map(0), to = newOwner.map(0);
        assert((from.findObject(body) !is null) == released);
        auto wire = new CorpseReplicas;
        wire.observer = from;
        to.replicator = wire;
        to.peerInterest(1, [cellKeyAt(fell.x, fell.y)], null);

        oldOwner.cluster.regionOwnerAround = (uint, Position, float) => newOwner.nodeId;
        client.session.update(1.seconds);
        assert(relay.remote !is null && from.isReplica(body) == released);
        auto player = relay.remote.state;
        assert(player.deathState == (released ? DeathState.ghost : DeathState.corpse));
        assert(player.values.health == (released ? 1 : 0));
        if (!released)
        {
            assert(player.values.get!PLAYER_SELF_RES_SPELL == 2584);
            client.write(Opcode.CMSG_REPOP_REQUEST, null);
        }
        assert(to.findObject(body) !is null && !to.isReplica(body) && from.isReplica(body) && 7 in db.corpses);
        client.write(Opcode.CMSG_RECLAIM_CORPSE, ClientGuid(body));
        assert(player.deathState == DeathState.ghost, "handoff preserves the reclaim delay");
        now += 70.seconds;
        client.write(Opcode.CMSG_RECLAIM_CORPSE, ClientGuid(body));
        assert(player.deathState == DeathState.alive && to.findObject(body) is null
            && from.findObject(body) is null && 7 !in db.corpses);
    }
}

/**
 * A player killed lies rooted; released, it is a ghost at its graveyard with its corpse saved where
 * it fell; it can take its body back near it once the delay is over, or come back at once at a
 * spirit healer. A creature killed leaves a corpse for a while, then goes, and comes back when its
 * respawn time is up (saved, so a restart keeps it).
 */
unittest
{
    import core.time : MonoTime, msecs, seconds;
    import std.algorithm.searching : canFind;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : worldSafeLocsFormat;
    import dmangos.world.combat : MeleeDamage, MeleeHitOutcome;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.protocol.opcodes;
    import dmangos.world.session.packets : ClientGuid, ClientTeleportAck;
    import dmangos.world.character.player : DeathState, PlayerFlags;
    import dmangos.world.character.teleport : moveTo;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.protocol.updatefields;
    import dmangos.world.data.worlddata : GraveyardLink;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    // One graveyard for the whole map, 60 yards west of Goldshire's inn.
    import dmangos.bytes : bits = floatBits;
    context.editClientData.worldSafeLocs = typeof(context.editClientData.worldSafeLocs).parse(buildDbc(worldSafeLocsFormat,
        [dbcFixtureRow!worldSafeLocsFormat(7u, 0, bits(-9010), bits(-132), bits(83.5f))]), "WorldSafeLocs.dbc");
    context.worldData.graveyards[graveyardLinkKey(0, 1)] = [GraveyardLink(7, 0)];
    foreach (ref spawn; context.worldData.creatureSpawns)
        if (spawn.guid == innkeeperSpawn)
            spawn.respawnSeconds = spawn.respawnSecondsMax = 120;

    const fell = Position(-8949.95f, -132.49f, 83.53f, 1.97f);
    auto anduin = loggedIn(context, db, 7, "Anduin", fell);
    anduin.read();
    auto me = anduin.session.state;

    // Killed by a creature: no health, rooted, gear worn by a tenth.
    MeleeDamage blow;
    blow.damage = 10_000;
    blow.outcome = MeleeHitOutcome.normal;
    anduin.session.character.unit.meleeHitBy(0xF130_0000_0000_0001, blow);
    auto died = opcodesOf(anduin.read());
    assert(me.deathState == DeathState.corpse && me.values.health == 0);
    assert(died.canFind(Opcode.SMSG_FORCE_MOVE_ROOT) && died.canFind(Opcode.SMSG_DURABILITY_DAMAGE_DEATH));

    // Released: a ghost (25% faster, walking on water) at the graveyard, its corpse saved where it fell.
    anduin.write(Opcode.CMSG_REPOP_REQUEST, null);
    auto released = opcodesOf(anduin.read());
    assert(me.deathState == DeathState.ghost && (me.values.get!PLAYER_FLAGS & PlayerFlags.ghost));
    assert(released.canFind(Opcode.SMSG_CORPSE_RECLAIM_DELAY) && released.canFind(Opcode.SMSG_MOVE_WATER_WALK)
        && released.canFind(Opcode.MSG_MOVE_TELEPORT_ACK));
    assert(7 in db.corpses && db.corpses[7].x == fell.x && me.values.health == 1);
    assert(me.speeds[1] > 8.7f && me.speeds[1] < 8.8f);
    anduin.write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(me.guid, 0, 0));
    anduin.read();
    assert(me.position.x == -9010);

    // The corpse's place, for the map.
    anduin.write(Opcode.MSG_CORPSE_QUERY, null);
    auto query = anduin.read();
    assert(query[0].body_[0] == 1);

    // Taking the body back: not from the graveyard, and not before the delay is over (60 s: released in the
    // second it died).
    anduin.write(Opcode.CMSG_RECLAIM_CORPSE, ClientGuid(0));
    assert(me.deathState == DeathState.ghost);
    now += 70.seconds;
    anduin.write(Opcode.MSG_MOVE_HEARTBEAT, moveTo(Position(fell.x - 5, fell.y, fell.z)));
    anduin.read();
    anduin.write(Opcode.CMSG_RECLAIM_CORPSE, ClientGuid(0));
    assert(me.deathState == DeathState.alive && !(me.values.get!PLAYER_FLAGS & PlayerFlags.ghost));
    assert(me.values.health == me.values.maxHealth / 2 && 7 !in db.corpses);
    anduin.read();

    // Again, and this time the spirit healer (the innkeeper stands in for one).
    anduin.session.character.unit.meleeHitBy(0xF130_0000_0000_0001, blow);
    anduin.write(Opcode.CMSG_REPOP_REQUEST, null);
    anduin.write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(me.guid, 0, 0));
    anduin.read();
    const innkeeper = makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn);
    auto keeper = cast(Creature) context.map(0).findObject(innkeeper);
    keeper.values.set!UNIT_NPC_FLAGS(0x20u);
    keeper.movement.position = Position(-9011, -132, 83.5f);
    anduin.write(Opcode.CMSG_SPIRIT_HEALER_ACTIVATE, ClientGuid(innkeeper));
    assert(me.deathState == DeathState.alive && 7 !in db.corpses);
    anduin.read();

    // Killed by another player's pet: no durability lost (`Unit::DealDamage`: a responsible player).
    {
        import dmangos.world.core.defines : equipmentSlotMainhand, inventorySlotBag0;

        auto sword = me.inventory[inventorySlotBag0, equipmentSlotMainhand];
        const before = sword is null ? 0 : sword.durability;
        keeper.petOwner = 8; // a player's guid
        anduin.session.character.unit.meleeHitBy(innkeeper, blow);
        keeper.petOwner = 0;
        const petKill = opcodesOf(anduin.read());
        assert(me.deathState == DeathState.corpse, "killed");
        assert(!petKill.canFind(Opcode.SMSG_DURABILITY_DAMAGE_DEATH), "a pet's kill costs no durability");
        assert(sword is null || sword.durability == before);
        anduin.write(Opcode.CMSG_REPOP_REQUEST, null);
        anduin.write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(me.guid, 0, 0));
        anduin.read();
        anduin.write(Opcode.CMSG_SPIRIT_HEALER_ACTIVATE, ClientGuid(innkeeper));
        assert(me.deathState == DeathState.alive);
        anduin.read();
    }

    // A creature killed: its corpse lasts 60 s, then it goes; it comes back 120 s after its death.
    keeper.values.setHealth(0u);
    keeper.die(context.map(0), context.unixTime);
    context.deadCreatures.creatureDied(keeper);
    assert(innkeeperSpawn in db.creatureRespawns);
    foreach (_; 0 .. 70)
    {
        now += 1.seconds;
        context.update(now);
    }
    assert(context.map(0).findObject(innkeeper) is null, "its corpse is gone");
    assert(context.deadCreatures.awaitingRespawn(innkeeperSpawn));
    foreach (_; 0 .. 60)
    {
        now += 1.seconds;
        context.update(now);
    }
    auto back = cast(Creature) context.map(0).findObject(innkeeper);
    assert(back !is null && back.alive && back !is keeper, "made anew at its spawn");
    assert(innkeeperSpawn !in db.creatureRespawns);
}

/// A ghost logging in is one again, by its saved corpse; it takes its body back, and is saved alive.
unittest
{
    import core.time : MonoTime, seconds;
    import dmangos.world.data.database : CorpseRecord;
    import dmangos.protocol.opcodes;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.character.player : CharacterData, DeathState, PlayerFlags;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.protocol.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    const at = Position(-8949.95f, -132.49f, 83.53f, 1.97f);
    db.corpses[7] = CorpseRecord(7, at.x + 3, at.y, at.z, 0, 0, context.unixTime - 100, 1);
    auto anduin = loggedIn(context, db, 7, "Anduin", at, AccountLevel.player, raceHuman, 0, 1,
        (ref CharacterData c) { c.playerFlags = PlayerFlags.ghost; c.health = 60; });
    anduin.read();
    auto me = anduin.session.state;
    assert(me.deathState == DeathState.ghost && me.values.health == 1);
    now += 5.seconds;
    anduin.session.update(5.seconds);
    assert(me.values.health == 1, "a ghost does not heal");
    anduin.write(Opcode.CMSG_RECLAIM_CORPSE, ClientGuid(0));
    assert(me.deathState == DeathState.alive);
    const half = me.values.maxHealth / 2;
    assert(me.values.health == half);
    anduin.write(Opcode.CMSG_LOGOUT_REQUEST, null);
    now += 25.seconds;
    anduin.session.update(25.seconds);
    const saved = db.progressSaves[$ - 1];
    assert(saved.playerFlags == 0 && saved.health >= half, "saved alive");
}

/**
 * A ghost and the living (`Map`'s `playerSees`): the living stop seeing a player once it releases its spirit;
 * the ghost sees them only near its corpse; a group, or a game master's tag, sees it still; back to life, all
 * see it again. What each client has is read from its packets.
 */
unittest
{
    import core.time : MonoTime, seconds;
    import dmangos.world.combat : MeleeDamage, MeleeHitOutcome;
    import dmangos.protocol.opcodes;
    import dmangos.world.session.packets : ClientGroupName, ClientGuid;
    import dmangos.world.character.player : DeathState;
    import dmangos.world.character.teleport : moveTo;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    const fell = Position(-8949.95f, -132.49f, 83.53f, 1.97f);
    auto anduin = loggedIn(context, db, 7, "Anduin", fell);
    auto varian = loggedIn(context, db, 8, "Varian", Position(fell.x + 10, fell.y, fell.z));
    auto gm = loggedIn(context, db, 9, "Jaina", Position(fell.x - 10, fell.y, fell.z), AccountLevel.gameMaster);
    anduin.read();
    varian.read();
    gm.read();
    const a = anduin.session.state.guid, v = varian.session.state.guid;
    bool sees(ref TestClient viewer, ulong guid)
    {
        viewer.read();
        return (guid in viewer.view.fields) !is null;
    }
    assert(sees(varian, a) && sees(anduin, v));
    // Walks east to `x`, 5 yards a second (the movement check allows no more).
    void walk(ref TestClient who, float x)
    {
        auto p = who.session.state.position;
        while (p.x != x)
        {
            p.x = x > p.x ? (x - p.x > 5 ? p.x + 5 : x) : (p.x - x > 5 ? p.x - 5 : x);
            now += 1.seconds;
            who.write(Opcode.MSG_MOVE_HEARTBEAT, moveTo(Position(p.x, p.y, p.z)));
        }
    }

    // Killed, then released where it fell (no graveyard here).
    MeleeDamage blow;
    blow.damage = 10_000;
    blow.outcome = MeleeHitOutcome.normal;
    anduin.session.character.unit.meleeHitBy(0xF130_0000_0000_0001, blow);
    assert(sees(varian, a), "a body not yet released is seen");
    anduin.write(Opcode.CMSG_REPOP_REQUEST, null);
    assert(anduin.session.state.deathState == DeathState.ghost);
    assert(!sees(varian, a), "the living do not see a ghost");
    assert(sees(anduin, v), "the ghost sees the living near its corpse");
    assert(!sees(gm, a), "nor does a game master without the tag");
    gm.say(".gm on");
    assert(sees(gm, a), "with it, it does");

    // The living walk 70 yards off: still in sight, but too far from the corpse for the ghost.
    walk(varian, fell.x + 70);
    assert(!sees(anduin, v) && !sees(varian, a));
    walk(varian, fell.x + 20);
    assert(sees(anduin, v) && !sees(varian, a), "back near the corpse: one way only");

    // A group sees its ghost.
    anduin.write(Opcode.CMSG_GROUP_INVITE, ClientGroupName("Varian"));
    varian.write(Opcode.CMSG_GROUP_ACCEPT, null);
    assert(sees(varian, a));
    varian.write(Opcode.CMSG_GROUP_DISBAND, null);
    assert(!sees(varian, a), "and no longer once out of it");

    // Back to life at its body: seen by all.
    now += 70.seconds;
    walk(anduin, fell.x + 2);
    anduin.write(Opcode.CMSG_RECLAIM_CORPSE, ClientGuid(0));
    assert(anduin.session.state.deathState == DeathState.alive);
    assert(sees(varian, a) && sees(anduin, v));
}

/**
 * Hardcore: a death is for good. Released, the player is a ghost that takes no body back, past the delay or not, and
 * no spirit healer brings back; it is offered no way back of its own, and another's resurrection is refused.
 */
unittest
{
    import core.time : MonoTime, seconds;
    import dmangos.world.combat : MeleeDamage, MeleeHitOutcome;
    import dmangos.world.core.config : WorldConfig;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.protocol.opcodes;
    import dmangos.world.session.packets : ClientGuid, ClientTeleportAck;
    import dmangos.world.character.player : DeathState;
    import dmangos.world.character.teleport : moveTo;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.protocol.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db, (ref WorldConfig settings) { settings.hardcore = true; });
    auto now = MonoTime.currTime;
    context.clock = () => now;
    const fell = Position(-8949.95f, -132.49f, 83.53f, 1.97f);
    auto anduin = loggedIn(context, db, 7, "Anduin", fell);
    anduin.read();
    auto me = anduin.session.state;

    MeleeDamage blow;
    blow.damage = 10_000;
    blow.outcome = MeleeHitOutcome.normal;
    anduin.session.character.unit.meleeHitBy(0xF130_0000_0000_0001, blow);
    assert(me.deathState == DeathState.corpse && me.values.get!PLAYER_SELF_RES_SPELL == 0);
    anduin.session.character.death.resurrectRequested(8, 0, fell, 100, 100, false);
    anduin.write(Opcode.CMSG_REPOP_REQUEST, null);
    anduin.write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(me.guid, 0, 0));
    anduin.read();
    assert(me.deathState == DeathState.ghost && 7 in db.corpses);

    // At its body past the delay: still a ghost.
    now += 70.seconds;
    anduin.write(Opcode.MSG_MOVE_HEARTBEAT, moveTo(Position(fell.x - 5, fell.y, fell.z)));
    anduin.read();
    anduin.write(Opcode.CMSG_RECLAIM_CORPSE, ClientGuid(0));
    assert(me.deathState == DeathState.ghost);

    // A spirit healer (the innkeeper stands in for one): still a ghost.
    const innkeeper = makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn);
    auto keeper = cast(Creature) context.map(0).findObject(innkeeper);
    keeper.values.set!UNIT_NPC_FLAGS(0x20u);
    keeper.movement.position = Position(fell.x - 6, fell.y, fell.z);
    anduin.write(Opcode.CMSG_SPIRIT_HEALER_ACTIVATE, ClientGuid(innkeeper));
    assert(me.deathState == DeathState.ghost);
    anduin.write(Opcode.CMSG_SELF_RES, null);
    assert(me.deathState == DeathState.ghost && 7 in db.corpses);

    // A game master's revive still works (a death the server caused).
    anduin.session.character.death.bringBack(1);
    assert(me.deathState == DeathState.alive);
    import dmangos.world.instances.bgqueue : BattlegroundType;

    if (BattlegroundType.warsongGulch in context.worldData.battlegroundTemplates)
        assert(!anduin.session.character.battlefield.canTalkToBattlemaster(BattlegroundType.warsongGulch,
            tell: false), "no battlegrounds");
}

/// The ghost's speed factors from its spell: 8326 as 1.12 has it (run 24 + 1, swim 24 + 1), and none without one.
unittest
{
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.spells.ids : AuraType, SpellEffect;

    SpellInfo ghost;
    ghost.effect = [SpellEffect.applyAura, SpellEffect.applyAura, SpellEffect.applyAura];
    ghost.casting.applyAuraName = [AuraType.ghost, AuraType.modIncreaseSpeed, AuraType.modIncreaseSwimSpeed];
    ghost.basePoints = [-21, 24, 49];
    ghost.baseDice = [1, 1, 1];
    assert(Death.ghostSpeeds(&ghost) == [1.25f, 1.5f]);
    assert(Death.ghostSpeeds(null) == [1, 1]);
}
