/// A player's capture bar, world PvP rewards and use of outdoor objectives.
module dmangos.world.events.zonepvp;

import std.typecons : No, Yes;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.protocol.worldstate : updateWorldState;
import dmangos.world.data.clientdata : WorldSafeLocsEntry;
import dmangos.world.events.halaa;
import dmangos.world.events.outlandtowers;
import dmangos.world.events.wintergrasp;
import dmangos.world.events.worldpvp;
import dmangos.world.objects.gameobject : GameObject;
import dmangos.world.spells.auraapplication : applyAura;

/// World PvP on the player's side: `Character` mixes it in.
final class ZonePvp
{
    import dmangos.world.instances.battlefield : Battlefield;
    import dmangos.world.combat.honor : Honor;
    import dmangos.world.combat.pvp : PvP;
    import dmangos.world.character.questhandlers : QuestLog;
    import dmangos.world.character.roles : peer, PlayerInWorld;
    import dmangos.world.character.reputationhandlers : Reputations;
    import dmangos.world.character : Character;
    import dmangos.world.character.taxihandlers : Taxi;
    import dmangos.world.gm.actions : GmActions;
    import dmangos.cluster.services : ServiceHost;
    import dmangos.world.core.scriptworld : ScriptWorld;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.bytes;

    private PlayerInWorld me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        Battlefield battlefield;
        Honor honor;
        PvP pvp;
        QuestLog quests;
        Reputations reputations;
    }

    // What it uses of the world, handed at construction.
    private WorldEnvironment env;
    private ScriptWorld scripting;
    private ServiceHost services;
    private WorldPvpFollower worldPvp;
    private Taxi taxi;
    private GmActions items;

    ///
    this(Character me, WorldEnvironment env, ScriptWorld scripting, ServiceHost services, WorldPvpFollower worldPvp,
        Taxi taxi, GmActions items)
    {
        this.me = me;
        this.character = me;
        this.env = env;
        this.scripting = scripting;
        this.services = services;
        this.worldPvp = worldPvp;
        this.taxi = taxi;
        this.items = items;
    }

    /// The tower whose capture bar the player sees (in range of it), -1 for none; and whether it counts there (alive,
    /// flagged for PvP, seen: not stealthed or invisible).
    package(dmangos.world) int tower = -1;
    /// ditto
    package(dmangos.world) bool counted;
    // Whether it carried Silithyst at the last look, and where.
    private bool carriedSilithyst;

    /// The player's side.
    package(dmangos.world) @property PvpTeam team()
    {
        import dmangos.world.data.clientdata : Team;

        return env.clientData.teamForRace(me.state.race) == Team.horde ? PvpTeam.horde : PvpTeam.alliance;
    }

    /// World PvP's world states for this player in `zone` (`SMSG_INIT_WORLD_STATES`).
    package(dmangos.world) uint[2][] states(uint zone)
    {
        return worldPvp.state.worldStates(zone, tower >= 0 && towers[tower].zone == zone ? tower : -1);
    }

    package(dmangos.world) int conditionWorldState(uint id)
    {
        static if (isWotlk) // (who holds Wintergrasp: read all over Northrend)
        {
            uint value;
            if (worldPvp.state.wintergrasp.worldState(id, value))
                return cast(int) value;
        }
        foreach (field; states(me.state.zone))
            if (field[0] == id)
                return cast(int) field[1];
        return scripting.conditionMapWorldState(me.map, id);
    }

    /**
     * Each second (the zone check): the tower in range and the capture bar, the zones' buffs, and the Silithyst (the
     * PvP flag while it is carried; a mound where it was lost otherwise than at its camp).
     */
    package(dmangos.world) void check()
    {
        import dmangos.world.core.defines : UnitFlags;
        import dmangos.world.character.player : DeathState;
        import dmangos.world.spells.ids : AuraType;
        import dmangos.protocol.updatefields : UNIT_FIELD_FLAGS;

        static if (isWotlk) // Wintergrasp's ranks, Halaa and the quests that ask for players: told of the player's kills
            if (honor.honorableKilled is null)
                honor.honorableKilled = () { worldPvp.wintergraspKill(character); halaaHonorableKill(); quests.killedPlayer(); };
        static if (halaaEnabled && !isWotlk)
            if (honor.honorableKilled is null)
                honor.honorableKilled = &halaaHonorableKill;
        if (me.state is null)
            return;
        static if (isWotlk)
            worldPvp.wintergraspCheck(character);
        const p = me.state.position;
        const alive = me.state.deathState == DeathState.alive;
        const zone = me.state.zone;
        int near = towerInRange(me.state.mapId, p.x, p.y, p.z);
        if (near >= 0 && towers[near].zone != zone)
            near = -1;
        if (near != tower)
        {
            const before = states(zone);
            tower = near;
            sendWorldPvpChanges(before, states(zone));
        }
        const flying = me.state.values.hasAnyFlag!UNIT_FIELD_FLAGS(UnitFlags.taxiFlight);
        counted = near >= 0 && alive && pvp.isPvP && !flying && !me.state.auras.has(AuraType.modStealth)
            && !me.state.auras.has(AuraType.modInvisibility);
        buffs();

        const carrying = me.state.auras.find(spellSilithyst) !is null;
        if (carrying)
        {
            pvp.updatePvP(Yes.state);
            me.flushPlayerChanges();
        }
        else if (carriedSilithyst && me.state.zone == zoneSilithus)
            dropSilithyst(); // mounting (or stealth, an immunity) took it: it falls here
        carriedSilithyst = carrying;
    }

    /// The service's news: what changed in this player's zone, and its buffs.
    package void heard(const ref WorldPvp before)
    {
        const zone = me.state.zone;
        const tower = this.tower >= 0 && towers[this.tower].zone == zone ? this.tower : -1;
        sendWorldPvpChanges(before.worldStates(zone, tower), worldPvp.state.worldStates(zone, tower));
        buffs();
    }

    /// `SMSG_UPDATE_WORLD_STATE` for each state that differs.
    private void sendWorldPvpChanges(const(uint[2])[] before, const(uint[2])[] now)
    {
        import dmangos.world.core.map : packetBody;
        import dmangos.protocol.opcodes : Opcode;

        uint[uint] was;
        foreach (s; before)
            was[s[0]] = s[1];
        foreach (s; now)
            if (was.get(s[0], uint.max) != s[1])
                me.deliver(updateWorldState(s[0], s[1]));
    }

    /// Echoes of Lordaeron and Cenarion Favor as the state and the player's zone say: the rank it should have on (if
    /// alive), every other off.
    private void buffs()
    {
        import dmangos.world.character.player : DeathState;

        const state = &worldPvp.state;
        const team = this.team, zone = me.state.zone;
        const alive = me.state.deathState == DeathState.alive;
        const echoes = state.echoes(team, zone);
        foreach (ref ranks; echoesOfLordaeron)
            foreach (spell; ranks)
                if (spell != echoes && me.state.auras.find(spell) !is null)
                    battlefield.removeAuraHere(spell);
        if (echoes && alive && me.state.auras.find(echoes) is null)
            battlefield.castHere(echoes);
        const auchindoun = state.auchindoun(team, zone);
        const hasAuchindoun = me.state.auras.find(spellBlessingOfAuchindoun) !is null;
        if (hasAuchindoun && !auchindoun)
            battlefield.removeAuraHere(spellBlessingOfAuchindoun);
        else if (auchindoun && !hasAuchindoun && alive)
            battlefield.castHere(spellBlessingOfAuchindoun);
        const blessed = state.blessed(team, zone);
        const hasBlessing = me.state.auras.find(spellTwinSpireBlessing) !is null;
        if (hasBlessing && !blessed)
            battlefield.removeAuraHere(spellTwinSpireBlessing);
        else if (blessed && !hasBlessing && alive)
            battlefield.castHere(spellTwinSpireBlessing);
        const superiority = state.superiority(team, zone);
        foreach (spell; hellfireSuperiority)
            if (spell != superiority && me.state.auras.find(spell) !is null)
                battlefield.removeAuraHere(spell);
        if (superiority && alive && me.state.auras.find(superiority) is null)
            battlefield.castHere(superiority);
        static if (halaaEnabled)
        {
            const strength = zone == zoneNagrand && state.halaa.owner == holderOf(team);
            const hasStrength = me.state.auras.find(strengthOfHalaa) !is null;
            if (hasStrength && !strength)
                battlefield.removeAuraHere(strengthOfHalaa);
            else if (strength && alive && !hasStrength)
                battlefield.castHere(strengthOfHalaa);
        }
        const favor = state.favor(team, zone);
        const hasFavor = me.state.auras.find(spellCenarionFavor) !is null;
        if (hasFavor && !favor)
            battlefield.removeAuraHere(spellCenarionFavor);
        else if (favor && !hasFavor && alive)
            battlefield.castHere(spellCenarionFavor);
    }

    /// `team` took the tower the player was counted at: bonus honor and the quest credit.
    package void rewardCapture(uint questCredit, uint honor)
    {
        import dmangos.world.combat.honor : HonorType;

        if (honor)
            this.honor.addPoints(honor, HonorType.honorable);
        if (questCredit)
            quests.scriptKillCredit(questCredit, 0);
        me.flushPlayerChanges();
    }

    /**
     * A world PvP object used (before its usual use): a Silithyst geyser or mound gives the dust to a player in
     * Silithus without it (true: nothing happens otherwise); a Lordaeron Shrine serves its side only. Whether the use is
     * done with.
     */
    package(dmangos.world) bool objectUsed(GameObject go)
    {
        const entry = go.spawn.entry;
        static if (halaaEnabled)
        {
            const roost = halaaRoostObject(entry);
            if (roost.entry)
            {
                useHalaaRoost(roost);
                return true;
            }
        }
        static if (isWotlk)
            if (entry == titanRelic)
            {
                worldPvp.takeTitanRelic(character);
                return true;
            }
        if (entry == silithystGeyser || entry == silithystMound)
        {
            if (me.state.zone != zoneSilithus || me.state.auras.find(spellSilithyst) !is null)
                return true;
            battlefield.castHere(spellSilithyst);
            if (me.state.auras.find(spellSilithyst) is null)
                return true;
            carriedSilithyst = true;
            pvp.updatePvP(Yes.state);
            me.flushPlayerChanges();
            return false; // the goober's own use follows: it is used up
        }
        foreach (team, shrine; shrineEntries)
            if (entry == shrine)
                return team != this.team;
        static if (isTbc)
            foreach (banner; twinSpireBanners)
                if (entry == banner)
                {
                    plantStandard();
                    return true;
                }
        return false;
    }

    private void useHalaaRoost(RoostObject roost)
    {
        if (!worldPvp.state.halaa.objectUp(roost))
            return;
        if (roost.kind != RoostKind.repaired)
        {
            services.call!(WorldPvpHost.halaaRoostUse)(HalaaRoostUse(roost.entry, team, worldPvp.state.halaa.occupation));
            return;
        }
        immutable uint[4] bombingRoutes = [520, 522, 524, 523]; // TaxiPath.dbc, by roost's location.
        if (team != roost.attackers || !taxi.flyTaxiPath(bombingRoutes[roost.direction]))
            return;
        pvp.updatePvP(Yes.state);
        const bombs = me.state.inventory.count(halaaBomb);
        if (bombs < 10)
            items.giveItem(halaaBomb, 10 - bombs, Yes.received, No.created);
    }

    private void halaaHonorableKill()
    {
        if (me.state.zone == zoneNagrand && me.state.area == areaHalaa)
        {
            battlefield.castHere(team == PvpTeam.alliance ? 33005 : 33004);
            quests.scriptKillCredit(24867, 0);
        }
    }

    /// At Twin Spire Ruins' banner: a battle standard the player carries is planted (if its side's scout gives them).
    private void plantStandard()
    {
        const team = this.team;
        if (me.state.auras.find(battleStandards[team]) is null || !worldPvp.state.standardsGiven(team))
            return;
        battlefield.removeAuraHere(battleStandards[team]);
        services.call!(WorldPvpHost.plantStandard)(StandardPlanted(team));
    }

    /// `CONDITION_PVP_SCRIPT` (world PvP's own: in `zone`, side `team`, 0 the Alliance, 1 the Horde): Zangarmarsh's
    /// asks whether the side's field scout gives a battle standard; Wintergrasp's whether the side may build a vehicle,
    /// or (2, 3, 4: `WintergraspState.asked`) where its battle stands.
    package(dmangos.world) bool conditionPvpScript(uint zone, uint team)
    {
        static if (isWotlk) // Wintergrasp's: whether the side's engineers may build it a vehicle
            if (zone == zoneWintergrasp)
                return worldPvp.state.wintergrasp.asked(team);
        return zone == zoneZangarmarsh && team <= PvpTeam.max && worldPvp.state.standardsGiven(cast(PvpTeam) team);
    }

    /// The player walked into an area trigger: at its side's camp, its Silithyst is turned in. Whether it was a
    /// camp's.
    package(dmangos.world) bool areaTrigger(uint id)
    {
        import dmangos.world.combat.honor : HonorType;

        import std.math : round;
        import dmangos.world.combat.honor : rankOneHonorAt;
        import dmangos.world.character.player : DeathState;

        const team = this.team;
        if (id != turnInTriggers[0] && id != turnInTriggers[1])
            return false;
        if (id != turnInTriggers[team] || me.state.deathState != DeathState.alive
                || me.state.auras.find(spellSilithyst) is null)
            return true;
        carriedSilithyst = false;
        battlefield.removeAuraHere(spellSilithyst);
        battlefield.castHere(spellTracesOfSilithyst);
        reputations.modifyReputation(factionCenarionCircle, reputations.reputationGain(Reputations.ReputationSource.spell, silithystReputation,
            factionCenarionCircle, 0));
        honor.addPoints(silithystHonorUnits * round(rankOneHonorAt(me.state.level)), HonorType.honorable);
        quests.scriptKillCredit(turnInCredit[team], 0);
        me.flushPlayerChanges();
        services.call!(WorldPvpHost.silithyst)(SilithystTurnIn(team));
        return true;
    }

    /**
     * The player leaves the world (logging out, or its connection lost) carrying Silithyst: it falls where the player
     * was, a mound for anyone, and goes from the player (its aura ends on leaving the world: `AuraInterruptFlags`
     * 0x80000; a lost connection must not keep it either).
     */
    package(dmangos.world) void leaving()
    {
        if (me.state is null || me.state.auras.find(spellSilithyst) is null)
            return;
        dropSilithyst();
        battlefield.removeAuraHere(spellSilithyst);
    }

    /// The player dies (before its auras go): its Silithyst falls where it does.
    package(dmangos.world) void died()
    {
        if (me.state.auras.find(spellSilithyst) !is null)
            dropSilithyst();
    }

    /// A mound of Silithyst where the player is, for anyone to pick up (its drop spell's).
    private void dropSilithyst()
    {
        carriedSilithyst = false;
        battlefield.castHere(spellSilithystDrop);
    }

    /**
     * Fungal Vale (1.12.1: "Players who die in the Fungal Vale will now port to the Crown Guard Tower graveyard if
     * their faction controls that tower"): the graveyard for a player who died in `area`, if world PvP decides it.
     */
    package(dmangos.world) const(WorldSafeLocsEntry)* graveyard(uint area)
    {
        if (area != areaFungalVale || worldPvp.state.towers[Tower.crownGuard].holder != holderOf(team))
            return null;
        return env.clientData.worldSafeLocs.lookup(crownGuardGraveyard);
    }
}
