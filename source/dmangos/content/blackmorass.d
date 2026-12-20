/// The Black Morass (map 269): Opening the Dark Portal. Medivh's shield against eighteen time rifts, and Aeonus.
///
/// Facts from CMaNGOS's expansion scripts and both clients' Spell.dbc:
/// - A player at Medivh (area trigger 4288) starts it: he begins his channel, and the event's frame shows his shield
///   (world state 2540, from 100) and the rifts opened (2784, of 18).
/// - A rift opens at one of four places (never the last one's), 3 seconds after the start, and then every two
///   minutes (90 seconds after the twelfth); killing its keeper opens the next in 3 seconds. A rift's keeper is a
///   Rift Lord or Rift Keeper; the sixth's is Chrono Lord Deja, the twelfth's Temporus (on heroic, once they died
///   in the copy: an Infinite Chrono-Lord, an Infinite Timereaver); after those two, the next waits two minutes
///   and five seconds. The eighteenth brings Aeonus, who goes for Medivh himself.
/// - Each rift sends a creature every 15 seconds (Time Rift Periodic), from a cycle that grows harsher after the
///   sixth and the twelfth rift; Infinite Whelps come three at a time.
/// - They walk to Medivh and corrupt him (Corrupt Medivh: a point of shield every 3 seconds each, Aeonus's every
///   second) unless they are fighting. At 75, 50 and 25 he calls for help; at none he dies, and the event is lost.
/// - Aeonus's death wins: Medivh opens the Dark Portal, the two quests of the event are done, and he takes
///   "The Master's Touch".
///
/// - The three bosses (their spells their database lists, 1787901, 1788001, 1788101 and the heroic ones): Chrono Lord
///   Deja's, Temporus's and Aeonus's words as they fight, kill and die (broadcast_text; CMaNGOS-tbc's
///   `boss_chrono_lord_deja`, `boss_temporus`, `boss_aeonus`), Aeonus's Thrash (on heroic Double Attack) and his
///   frenzy's emote. The Time Rift is the dungeon's: its script only keeps it still.
///
/// Approximations: the creatures walk straight to Medivh (CMaNGOS: waypoint paths), Sa'at stays a quest giver
/// during the event, the moving portal beams are left out, and
/// Medivh is back 30 seconds after a loss (CMaNGOS: his respawn time). The bosses banish Time Keepers.
module dmangos.content.blackmorass;

import dmangos.clientversion : byVersion;
import dmangos.scripting;

private enum : uint
{
    medivh = 15_608, saat = 20_201, timeRift = 17_838, aeonus = 17_881, deja = 17_879, temporus = 17_880,
    infiniteChronoLord = 21_697, infiniteTimereaver = 21_698, whelp = 21_818, timeKeeper = 17_918,
    darkPortal = 185_103, enforcer = 17_023, portalDummy = 18_625, portalCrystal = 18_553,
    openingTheDarkPortal = 10_297, theMastersTouch = 9836,
    eventShown = 2541, shieldState = 2540, riftState = 2784, // the event's frame (world states)
}
private enum : uint
{
    medivhChannel = 31_556, riftChannel = 31_387, corrupt = 31_326, corruptAeonus = 37_853, demonicRunes = 32_570,
    banishTimeKeeper = 31_550, summonCrystal = 32_564, shatterCrystals = 32_589, crystalBurst = 32_614,
}
private enum Tag atMedivh = tag!"blackmorass.at_medivh", atEntrance = tag!"blackmorass.at_entrance",
    credit = tag!"blackmorass.credit", questGiver = tag!"blackmorass.quest_giver", slain = tag!"blackmorass.slain";
private enum Tag openGate = tag!"blackmorass.open_gate", orcsRetreat = tag!"blackmorass.retreat";
private enum recordsDungeonEncounters = byVersion!(0, 0, 1);

/// Where the rifts open (CMaNGOS-tbc `afPortalLocation`).
private immutable Location[4] riftPlaces = [Location(-2030.832, 7024.944, 23.07182, 3.141593),
    Location(-1961.734, 7029.528, 21.8114, 2.129302), Location(-1887.695, 7106.557, 22.0495, 4.956735),
    Location(-1930.911, 7183.597, 23.00764, 3.595378)];

/// What a rift sends, in turn: before the sixth rift, until the twelfth, after it (0: the cycle is three long).
private immutable uint[4][3] waveCycles = [[17_835, whelp, 17_892, 0], [18_994, 17_892, whelp, 17_835],
    [18_994, 18_995, 17_892, 17_835]];

/// An open rift: its keeper, which rift it was (1-18), and its next creature.
private struct OpenRift
{
    EntityRef rift, keeper;
    ubyte number, sent;
    @clock int nextMs;
}

/// A creature on its way to Medivh, or corrupting him.
private struct Corrupter
{
    EntityRef creature;
    bool corrupting, walking;
}

@instance("instance_dark_portal")
struct BlackMorass
{
    enum Step : ubyte { tick, nextRift, win, questGiver, medivhBack, reopen }
    enum MarchStep : ubyte { enter, retreat }
    Schedule!(Step, 6) steps;
    EncounterState portal;
    bool dejaDied, temporusDied;
    @transient EntityRef keeperOfMedivh, sentinel, sceneryCaster, finalRift;
    @transient uint shield, rifts, lastPlace, drainThirds, weakCalls;
    @transient OpenRift[] open;
    @transient Corrupter[] corrupters;
    @transient bool welcomed;
    @transient EntityRef[] crystals;
    @transient uint scenerySeconds;
    @transient Schedule!MarchStep march;
    @transient ubyte formation;

    void on(ref InstanceContext copy, const ref Restored e)
    {
        if (copy.entryKilled(aeonus))
            portal = EncounterState.done;
        else if (portal == EncounterState.inProgress)
            portal = EncounterState.notStarted;
        steps.clear();
        if (portal == EncounterState.done)
            steps.after(Step.reopen, 1.msecs);
        else
            copy.respawnKilled(medivh); // (lost, he was to come back by a step that knew him)
    }

    void on(ref InstanceContext copy, const ref CreatureLoaded e)
    {
        if (e.creature.entry == medivh)
        {
            keeperOfMedivh = e.creature;
            if (portal == EncounterState.done)
                copy.signal(keeperOfMedivh, questGiver);
        }
        else if (e.creature.entry == saat)
            sentinel = e.creature;
        else if (e.creature.entry == portalDummy)
        {
            sceneryCaster = e.creature;
            copy.unitFlags(e.creature, UnitFlag.untargetable);
        }
        else if (e.creature.entry == portalCrystal && e.summoned && portal == EncounterState.inProgress)
        {
            crystals ~= e.creature;
            copy.unitFlags(e.creature, UnitFlag.untargetable);
        }
    }

    void on(ref InstanceContext copy, const ref Signal e)
    {
        if (e.id == atEntrance && !welcomed && sentinel)
        {
            welcomed = true;
            copy.say(sentinel, -1_269_019); // "Stop! Do not go any further, mortal."
        }
        else if (e.id == atMedivh && (portal == EncounterState.notStarted || portal == EncounterState.failed)
                && keeperOfMedivh && copy.alive(keeperOfMedivh))
            begin(copy);
    }

    private void begin(ref InstanceContext copy)
    {
        portal = EncounterState.inProgress;
        shield = 100;
        rifts = drainThirds = weakCalls = 0;
        lastPlace = uint.max;
        scenerySeconds = 0;
        finalRift = EntityRef.init;
        open = null;
        corrupters = null;
        copy.say(keeperOfMedivh, -1_269_020); // "The time has come! Gul'dan, order your warlocks..."
        copy.castSpell(keeperOfMedivh, medivhChannel);
        copy.worldState(eventShown, 1);
        copy.worldState(shieldState, shield);
        copy.worldState(riftState, 0);
        steps.after(Step.nextRift, 3.seconds);
        steps.every(Step.tick, 1.seconds);
    }

    void on(ref InstanceContext copy, Step step)
    {
        final switch (step)
        {
        case Step.tick:
            if (portal == EncounterState.inProgress)
                tick(copy);
            break;
        case Step.nextRift:
            if (portal == EncounterState.inProgress)
                openRift(copy);
            break;
        case Step.win:
            copy.say(keeperOfMedivh, -1_269_026); // "I am grateful for your aid, champions."
            copy.respawnObject(darkPortal, 7 * 24 * 3600);
            copy.setFacing(keeperOfMedivh, 6.266f);
            copy.signal(keeperOfMedivh, openGate);
            formation = 0;
            march.after(MarchStep.enter, 17_500.msecs);
            steps.after(Step.questGiver, 16_700.msecs);
            break;
        case Step.questGiver:
            copy.signal(keeperOfMedivh, questGiver);
            break;
        case Step.medivhBack:
            copy.respawnCreature(keeperOfMedivh);
            break;
        case Step.reopen:
            copy.respawnObject(darkPortal, 7 * 24 * 3600);
            break;
        }
    }

    /// The imported paths lead each squad through the opened portal, wait for the herald and lead them back.
    void on(ref InstanceContext copy, MarchStep step)
    {
        if (step == MarchStep.retreat)
        {
            copy.signal(keeperOfMedivh, orcsRetreat);
            return;
        }

        enum uint squadSize = 6;
        foreach (path; 1 + formation * squadSize .. 1 + (formation + 1) * squadSize)
            if (auto orc = copy.summonOnPath(enforcer, path, 80_000, run: true))
            {
                copy.setFaction(orc, Faction.friendly);
                copy.unitFlags(orc, UnitFlag.notAttackable | UnitFlag.untargetable);
            }
        if (++formation < 4)
            march.after(MarchStep.enter, (formation == 1 ? 2_000 : 2_400).msecs);
        else
            march.after(MarchStep.retreat, 18.seconds);
    }

    /// The next rift, at a place other than the last one's, with its keeper.
    private void openRift(ref InstanceContext copy)
    {
        if (rifts >= 18)
            return;
        copy.worldState(riftState, ++rifts);
        uint place = copy.random(3);
        if (lastPlace != uint.max && place >= lastPlace)
            ++place;
        lastPlace = place;
        const at = riftPlaces[place];
        auto rift = copy.summon(timeRift, at);
        if (!rift)
            return;
        copy.unitFlags(rift, UnitFlag.notAttackable | UnitFlag.untargetable);
        const keeperEntry = keeperOf(copy);
        auto keeper = copy.summon(keeperEntry, ahead(at, 5));
        if (keeperEntry == aeonus)
        {
            finalRift = rift;
            copy.say(keeper, -1_269_012); // "The time has come to shatter this clockwork universe forever!"
            corrupters ~= Corrupter(keeper);
            return; // Aeonus's rift sends nothing; no rift after his
        }
        if (keeperEntry == deja)
            copy.say(keeper, -1_269_006);
        else if (keeperEntry == temporus)
            copy.say(keeper, -1_269_000);
        copy.castSpell(rift, riftChannel, keeper);
        open ~= OpenRift(rift, keeper, cast(ubyte) rifts, 0, 15_000);
        if (rifts != 6 && rifts != 12) // a boss's rift waits for its death
            steps.after(Step.nextRift, rifts > 12 ? 90.seconds : 120.seconds);
    }

    private uint keeperOf(ref InstanceContext copy)
    {
        switch (rifts)
        {
        case 6: return copy.heroic && dejaDied ? infiniteChronoLord : deja;
        case 12: return copy.heroic && temporusDied ? infiniteTimereaver : temporus;
        case 18: return aeonus;
        default:
            static immutable uint[4] keepers = [17_839, 21_140, 21_104, 21_148]; // Rift Lords and Rift Keepers
            return keepers[copy.random(4)];
        }
    }

    /// Each second: what the open rifts send, the creatures on their way, and what corrupting costs the shield.
    private void tick(ref InstanceContext copy)
    {
        if (sceneryCaster && scenerySeconds < 11 && scenerySeconds++ % 5 == 0)
            copy.castSpell(sceneryCaster, summonCrystal);

        foreach (ref r; open)
            if ((r.nextMs -= 1000) <= 0)
            {
                r.nextMs = 15_000;
                send(copy, r);
            }
        Location centre;
        if (!copy.locationOf(keeperOfMedivh, centre))
            return;
        uint thirds;
        size_t kept;
        foreach (c; corrupters)
        {
            if (!copy.alive(c.creature))
                continue;
            thirds += corrupting(copy, c, centre);
            corrupters[kept++] = c;
        }
        corrupters.length = kept;
        drainThirds += thirds;
        if (drainThirds < 3)
            return;
        const lost = drainThirds / 3;
        drainThirds %= 3;
        shield = lost >= shield ? 0 : shield - lost;
        copy.worldState(shieldState, shield);
        while (weakCalls < 3 && shield < 100 - 25 * (weakCalls + 1))
        {
            // 75, 50, 25: "Champions! My shield grows weak!"
            copy.say(keeperOfMedivh, -1_269_022 - cast(int) weakCalls++);
            shatter(copy);
        }
        if (shield == 0)
        {
            copy.say(keeperOfMedivh, -1_269_025); // "No! Damn this feeble, mortal coil!"
            copy.signal(keeperOfMedivh, slain);
        }
    }

    private void shatter(ref InstanceContext copy)
    {
        if (!crystals.length)
            return;
        copy.castSpell(sceneryCaster, shatterCrystals);
        const crystal = crystals[$ - 1];
        crystals.length--;
        copy.castSpell(crystal, crystalBurst);
        copy.despawn(crystal, 700);
    }

    private void clearCrystals(ref InstanceContext copy)
    {
        foreach (crystal; crystals)
            copy.despawn(crystal);
        crystals = null;
    }

    /// A rift's next creature (three whelps at once), on its way to Medivh.
    private void send(ref InstanceContext copy, ref OpenRift r)
    {
        const cycle = r.number < 6 ? 0 : r.number > 12 ? 2 : 1;
        if (r.sent > 3 || waveCycles[cycle][r.sent] == 0)
            r.sent = 0;
        uint entry = waveCycles[cycle][r.sent++];
        // Each but the whelp has a second kind of the same (CMaNGOS: two summoning spells, at random).
        if (entry != whelp && copy.random(2))
            entry = entry == 17_835 ? 21_137 : entry == 17_892 ? 21_136 : entry == 18_994 ? 21_138 : 21_139;
        Location at;
        if (!copy.locationOf(r.rift, at))
            return;
        foreach (i; 0 .. entry == whelp ? 3 : 1)
        {
            const angle = copy.random(628) / 100.0f;
            auto spawned = copy.summon(entry,
                Location(at.x + 4 * cos(angle), at.y + 4 * sin(angle), at.z, at.orientation));
            if (spawned)
                corrupters ~= Corrupter(spawned);
        }
    }

    /// The thirds of a shield point `c` costs this second: none while it fights or walks.
    private uint corrupting(ref InstanceContext copy, ref Corrupter c, Location centre)
    {
        if (copy.victimOf(c.creature))
        {
            c.corrupting = c.walking = false;
            return 0;
        }
        Location at;
        if (!copy.locationOf(c.creature, at))
            return 0;
        const isAeonus = c.creature.entry == aeonus;
        if (at.distanceSq(centre) > 22 * 22)
        {
            if (!c.walking)
            {
                c.walking = true;
                copy.moveTo(c.creature, towards(centre, at, 18), 1, run: isAeonus);
            }
            return 0;
        }
        if (!c.corrupting)
        {
            c.corrupting = true;
            copy.castSpell(c.creature, isAeonus ? corruptAeonus : corrupt, keeperOfMedivh);
        }
        return isAeonus ? 3 : 1;
    }

    void on(ref InstanceContext copy, const ref CreatureDied e)
    {
        if (e.creature == keeperOfMedivh && portal == EncounterState.inProgress)
            return lose(copy);
        if (portal != EncounterState.inProgress)
            return;
        if (e.creature.entry == deja || e.creature.entry == infiniteChronoLord)
        {
            dejaDied = true;
            static if (recordsDungeonEncounters) copy.completeEncounter(0);
        }
        else if (e.creature.entry == temporus || e.creature.entry == infiniteTimereaver)
        {
            temporusDied = true;
            static if (recordsDungeonEncounters) copy.completeEncounter(1);
        }
        if (e.creature.entry == aeonus)
            return win(copy);
        foreach (i, r; open)
            if (r.keeper == e.creature)
            {
                copy.despawn(r.rift, 3000);
                open = open[0 .. i] ~ open[i + 1 .. $];
                // The newest rift's keeper: the next comes in 3 seconds, or after a boss's in 2 minutes 5.
                if (r.number == rifts)
                    steps.after(Step.nextRift, rifts == 6 || rifts == 12 ? 125.seconds : 3.seconds);
                return;
            }
    }

    private void win(ref InstanceContext copy)
    {
        portal = EncounterState.done;
        steps.clear();
        static if (recordsDungeonEncounters) copy.completeEncounter(2);
        copy.worldState(eventShown, 0);
        foreach (r; open)
            copy.despawn(r.rift);
        if (finalRift)
            copy.despawn(finalRift);
        open = null;
        clearCrystals(copy);
        copy.removeAura(keeperOfMedivh, medivhChannel);
        copy.signal(keeperOfMedivh, credit);
        steps.after(Step.win, 10.seconds);
        copy.checkpoint();
    }

    private void lose(ref InstanceContext copy)
    {
        portal = EncounterState.failed;
        steps.clear();
        copy.worldState(eventShown, 0);
        foreach (r; open)
        {
            copy.despawn(r.rift);
            copy.despawn(r.keeper);
        }
        foreach (c; corrupters)
            copy.despawn(c.creature);
        if (finalRift)
            copy.despawn(finalRift);
        clearCrystals(copy);
        open = null;
        corrupters = null;
        steps.after(Step.medivhBack, 30.seconds);
    }
}

/// `at` moved `yards` ahead, along its facing.
private Location ahead(Location at, float yards)
{
    return Location(at.x + yards * cos(at.orientation), at.y + yards * sin(at.orientation), at.z, at.orientation);
}

/// The point `yards` from `centre` towards `from`.
private Location towards(Location centre, Location from, float yards)
{
    import std.math : sqrt;

    const dx = from.x - centre.x, dy = from.y - centre.y;
    const d = sqrt(dx * dx + dy * dy);
    if (d < 1)
        return from;
    return Location(centre.x + dx / d * yards, centre.y + dy / d * yards, centre.z);
}

private float cos(float a) { import std.math : c = cos; return c(a); }
private float sin(float a) { import std.math : s = sin; return s(a); }

/// Medivh: his runes, the quests and his quest giving once the portal is open, and his death when the shield is gone.
@creature("npc_medivh_black_morass")
struct Medivh
{
    void on(ref CreatureContext me, const ref Spawned e) { me.castSelf(demonicRunes, triggered: true); }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == slain)
            me.die();
        else if (e.id == openGate)
            me.emoteState(378);
        else if (e.id == questGiver)
        {
            me.npcFlags(NpcFlags.questGiver); // "The Master's Touch" ends with him
            me.emoteState(0);
            me.faceAngle(3.002f);
        }
        else if (e.id == orcsRetreat)
        {
            EntityRef[24] orcs;
            foreach (orc; orcs[0 .. me.creaturesNearby(enforcer, 90, orcs[])])
                me.pausePathOf(orc, paused: false);
        }
        else if (e.id == credit)
        {
            EntityRef[40] found;
            foreach (player; found[0 .. me.playersNear(200, found[])])
            {
                me.questEvent(player, openingTheDarkPortal);
                me.questEvent(player, theMastersTouch);
            }
        }
    }
}

/// What a boss of the rifts says as it fights, kills a player, dies (its spells are its database list's).
private struct RiftWords
{
    uint aggro, slay1, slay2, death;

    void slain(ref CreatureContext me, const ref KilledUnit e) const
    {
        if (e.victim.isPlayer)
            me.sayText(me.random(2) ? slay2 : slay1);
    }
}

/// A boss banishes a Chrono-beacon's Time Keeper within 20 yards, as in CMaNGOS.
private enum BanishStep : ubyte { check }

private void banishNearbyKeeper(ref CreatureContext me, uint text)
{
    if (!me.casting && me.creatureNearby(timeKeeper, 20) && me.castSelf(banishTimeKeeper) == ActionResult.ok)
        me.sayText(text);
}

/// Chrono Lord Deja, the sixth rift's keeper.
@creature("boss_chrono_lord_deja")
struct ChronoLordDeja
{
    // "If you will not cease this foolish quest, then you will die!", "I told you it was a fool's quest!", "Leaving so
    // soon?", "Time... is on our side."
    static immutable words = RiftWords(16_815, 16_818, 16_819, 16_816);
    Schedule!BanishStep banishSteps;
    void on(ref CreatureContext me, const ref Spawned e) { banishSteps.every(BanishStep.check, 500.msecs); }
    void on(ref CreatureContext me, const ref Reset e) { banishSteps.every(BanishStep.check, 500.msecs); }
    void on(ref CreatureContext me, BanishStep step) { banishNearbyKeeper(me, 16_817); }
    void on(ref CreatureContext me, const ref EnteredCombat e) { me.sayText(words.aggro); }
    void on(ref CreatureContext me, const ref KilledUnit e) { words.slain(me, e); }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(words.death); }
}

/// Temporus, the twelfth rift's keeper.
@creature("boss_temporus")
struct Temporus
{
    // "So be it... you have been warned.", "You should have left when you had the chance.", "Your days are done.",
    // "My death means... little."
    static immutable words = RiftWords(16_822, 16_825, 16_826, 16_823);
    Schedule!BanishStep banishSteps;
    void on(ref CreatureContext me, const ref Spawned e) { banishSteps.every(BanishStep.check, 500.msecs); }
    void on(ref CreatureContext me, const ref Reset e) { banishSteps.every(BanishStep.check, 500.msecs); }
    void on(ref CreatureContext me, BanishStep step) { banishNearbyKeeper(me, 16_824); }
    void on(ref CreatureContext me, const ref EnteredCombat e) { me.sayText(words.aggro); }
    void on(ref CreatureContext me, const ref KilledUnit e) { words.slain(me, e); }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(words.death); }
}

/// Aeonus, the eighteenth rift's: Thrash (Double Attack on heroic) about him, his frenzy's emote.
@creature("boss_aeonus")
struct Aeonus
{
    // own timers: check for nearby Time Keepers even before combat. Thrash is applied on spawn and reset.
    // "Let us see what fate has in store....", "One less obstacle in our way!", "No one will stop us!", "We will
    // triumph. It is only a matter... of time."
    static immutable words = RiftWords(16_828, 16_831, 16_832, 16_830);
    Schedule!BanishStep banishSteps;
    void on(ref CreatureContext me, BanishStep step) { banishNearbyKeeper(me, 16_829); }
    void on(ref CreatureContext me, const ref EnteredCombat e) { me.sayText(words.aggro); }
    void on(ref CreatureContext me, const ref KilledUnit e) { words.slain(me, e); }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(words.death); }

    void on(ref CreatureContext me, const ref Spawned e)
    {
        arm(me);
        banishSteps.every(BanishStep.check, 500.msecs);
    }
    void on(ref CreatureContext me, const ref Reset e)
    {
        arm(me);
        banishSteps.every(BanishStep.check, 500.msecs);
    }

    private void arm(ref CreatureContext me)
    {
        const aura = me.heroic ? 19_818 : 8876; // Double Attack, Thrash
        if (!me.hasAura(me.self, aura))
            me.castSelf(aura, triggered: true);
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 37_605) // Frenzy
            me.sayText(1191); // "%s goes into a frenzy!"
    }
}

/// The Time Rift: the dungeon's script opens it, sends its creatures and closes it; it stays where it opened.
@creature("npc_time_rift")
struct TimeRift
{
    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.combatMovement(on: false);
    }
}

/// Area triggers 4485 (the entrance: Sa'at's warning) and 4288 (at Medivh: the event).
@areaTrigger("at_dark_portal")
struct AtDarkPortal
{
    void on(ref AreaTriggerContext at, const ref TriggerEntered e)
    {
        if (e.trigger == 4288)
            at.signalDungeon(atMedivh);
        else if (e.trigger == 4485)
            at.signalDungeon(atEntrance);
    }
}

unittest
{
    import dmangos.content.testing;

    alias self = dmangos.content.blackmorass;
    auto copy = runInstance!self("instance_dark_portal");
    copy.raise(CreatureLoaded(creatureRef(medivh)));
    copy.raise(Signal(playerRef, atMedivh));
    assert(copy.host.did("say 15608 -1269020") && copy.host.did("cast 15608 31556"), "Medivh begins");
    assert(copy.host.did("world state 2541 1") && copy.host.did("world state 2540 100")
        && copy.host.did("world state 2784 0"));

    // Everything stands at the origin, beside Medivh, and fights nobody: what comes corrupts at once.
    copy.host.fought = EntityRef.init;
    copy.run(3000);
    assert(copy.host.did("world state 2784 1") && copy.host.did("summon 17838") && copy.host.did("summon 17839"),
        "the first rift, with a Rift Lord");
    copy.run(15_000);
    assert(copy.host.times("summon 17835") == 1 && copy.host.did("cast 17835 31326"), "an assassin, corrupting");
    copy.run(3000);
    assert(copy.host.did("world state 2540 99"), "a point of shield in 3 seconds");

    copy.raise(CreatureDied(creatureRef(17_839, 1002)));
    assert(copy.host.did("despawn 17838"));
    copy.run(3000);
    assert(copy.host.did("world state 2784 2"), "the keeper dead: the next rift in 3 seconds");

    copy.raise(CreatureDied(creatureRef(medivh)));
    assert(copy.host.did("world state 2541 0") && copy.state!BlackMorass.portal == EncounterState.failed);

    auto won = runInstance!self("instance_dark_portal");
    won.raise(CreatureLoaded(creatureRef(medivh)));
    won.raise(Signal(playerRef, atMedivh));
    won.raise(CreatureDied(creatureRef(aeonus, 1050)));
    assert(won.state!BlackMorass.portal == EncounterState.done && won.host.did("world state 2541 0"));
    assert(won.host.did("signal 15608 blackmorass.credit 0"), "the quests");
    won.run(10_000);
    assert(won.host.did("say 15608 -1269026"));
    won.run(17_000);
    assert(won.host.did("signal 15608 blackmorass.quest_giver 0"), "and he gives The Master's Touch");

    auto boss = runCreature!self("boss_aeonus", aeonus);
    boss.raise(Spawned());
    boss.raise(EnteredCombat(playerRef));
    boss.raise(KilledUnit(playerRef));
    boss.raise(CreatureCastFinished(37_605));
    boss.raise(Died());
    foreach (line; ["cast 8876", "text 16828", "text 16831", "text 1191", "text 16830"])
        assert(boss.host.did(line), line);
}
