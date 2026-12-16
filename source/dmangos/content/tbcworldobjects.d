/**
 * 2.4.3's world: its area triggers, objects and special creatures found all over Outland (ScriptDevAI's
 * `areatrigger_scripts`, `go_scripts`, `npcs_special` and `quest_scripts`). Area 52's neuralyzer, the waterfall of
 * Coilfang Reservoir, Haramad's teleporter to Shattrath ("Special Delivery to Shattrath City", 10280), the Legion
 * teleporter to the Invasion Point: Cataclysm ("Gaining Access", 10589, 10604); the Ethereum's prisons and stasis
 * chambers and their prisoners, the Jump-a-tron 4000, the Fel Cannonball Stacks' targets, the Imp in a Ball; the
 * commoners of the holidays; Mojo; the
 * creatures' Fire Nova Totems, the shamans' greater elementals, the hunters' snakes; the titles of the attunements
 * (Champion of the Naaru, Hand of A'dal).
 *
 * Facts from CMaNGOS-tbc's `areatrigger_scripts.cpp`, `go_scripts.cpp`, `npcs_special.cpp` and `quest_scripts.cpp`
 * (their timers, places and choices), the world DB (the prisoners' and commoners' entries, `script_text` and
 * `broadcast_text` lines, `gossip_menu` rows, `spell_target_position` for the teleports) and 2.4.3's Spell.dbc,
 * CreatureDisplayInfo.dbc, Holidays.dbc and CharTitles.dbc (each spell cast below is there; 53 the Champion of the
 * Naaru, 64 the Hand of A'dal).
 *
 * Done otherwise: a Fel Cannonball Stack has its target bunny itself (a world fix names its script): CMaNGOS has its
 * linked trap (185862, whose Bombing Run: Summon Bombing Run Target Dummy, 40181, is not in 2.4.3) do it, and this
 * server does not set a goober's linked trap beside it; the bunny stays when the stack goes. The imp in the ball comes
 * with its ball's spell (Imp in a Bottle (object), 40527) rather than from
 * the ball's spawner, and whispers its fortune (CMaNGOS speaks it in its summoner's party when there is one); a
 * commoner's fidgets and talk are timers of its own, not its periodic auras (33207's trigger 33228 is not in
 * 2.4.3); a commoner keeps its Dark Portal look at Midsummer (the festival's looks, 46248 to 46259, came after 2.4.3)
 * and takes Brewfest's, the Spirit of Competition's and Pirates' Day's by its model (their auras name none); the
 * hunters' snakes' poisons are two timers of their own (CMaNGOS rolls one in three every three seconds).
 * Not done: the Greater Fire Elemental's Fire Shield (13377, not in 2.4.3); the snakes' Random Aggro (34701, not in
 * 2.4.3).
 */
module dmangos.content.tbcworldobjects;

import dmangos.scripting;

/// A player's guid is its low part only (`EntityRef.isPlayer`): it fits a signal's value.
private int carry(EntityRef player) { return cast(int) cast(uint) player.guid; }
/// ditto
private EntityRef carried(int value) { return EntityRef(cast(uint) value); }

/// What opened an Ethereum prisoner's cell: a prison, the alpha stasis chamber, or a group's stasis chamber.
enum Tag freedFromPrison = tag!"tbcworld.freed_from_prison", freedFromAlpha = tag!"tbcworld.freed_from_alpha",
    freedFromStasis = tag!"tbcworld.freed_from_stasis";

// ---------------------------------------------------------------------------
// Area triggers
// ---------------------------------------------------------------------------

/// Area 52's gates: a player who walks in unneuralyzed is neuralyzed (A-52 Neuralyzer, its spotlight on them).
@areaTrigger("at_area_52")
struct Area52
{
    enum uint neuralyzer = 34_400;

    void on(ref AreaTriggerContext gate, const ref TriggerEntered e)
    {
        if (!gate.hasAura(e.player, neuralyzer))
            gate.castSpell(e.player, neuralyzer, e.player, triggered: true); // (a mounted player too)
    }
}

/// The lake before Coilfang Reservoir: the waterfall over its entrance parts as a player comes.
@areaTrigger("at_coilfang_waterfall")
struct CoilfangWaterfall
{
    enum uint waterfall = 184_212;

    void on(ref AreaTriggerContext lake, const ref TriggerEntered e)
    {
        lake.useObjectNear(waterfall, e.at, 35);
    }
}

/// Haramad's teleporter: a player on "Special Delivery to Shattrath City" is sent to Shattrath's Consortium.
@areaTrigger("at_haramad_teleport")
struct HaramadTeleport
{
    enum uint specialDelivery = 10_280;

    void on(ref AreaTriggerContext pad, const ref TriggerEntered e)
    {
        const status = pad.questStatus(e.player, specialDelivery);
        if (status == QuestProgress.incomplete || status == QuestProgress.complete)
            pad.teleport(e.player, Location(-1810.465f, 5323.083f, -12.428f, 2.040f));
    }
}

/// The Legion teleporter to the Invasion Point: Cataclysm: a player alive, not fighting, who has gained access
/// ("Gaining Access", the Alliance's or the Horde's) uses it.
@areaTrigger("at_legion_teleporter")
struct LegionTeleporter
{
    enum uint gainingAccessAlliance = 10_589, gainingAccessHorde = 10_604;
    enum uint teleportAlliance = 37_389, teleportHorde = 37_387;

    void on(ref AreaTriggerContext pad, const ref TriggerEntered e)
    {
        const health = pad.healthPercentOf(e.player);
        if (health == 0 || health == uint.max || pad.inCombat(e.player))
            return;
        uint teleport;
        if (pad.questStatus(e.player, gainingAccessAlliance) == QuestProgress.rewarded)
            teleport = teleportAlliance;
        else if (pad.questStatus(e.player, gainingAccessHorde) == QuestProgress.rewarded)
            teleport = teleportHorde;
        if (teleport && pad.castSpell(e.player, teleport, e.player, triggered: false) == ActionResult.ok)
            pad.consume();
    }
}

// ---------------------------------------------------------------------------
// Objects
// ---------------------------------------------------------------------------

/**
 * An Ethereum prison or stasis chamber (Netherstorm, the Ethereum's camps): opened, the prisoner within (at its
 * heart, a yard of it) is freed: from a prison one of thirteen (the six rescued of the factions, the seven demons
 * and ogres the Ethereum caught), from the alpha chamber Thuk the Defiant, from a group's chamber one of five.
 */
@gameObject("go_ethereum_prison", "go_ethereum_stasis", "go_stasis_chamber_alpha")
struct EthereumPrison
{
    enum uint prisoner = 20_520, groupPrisoner = 20_889, alphaChamber = 185_512;

    void on(ref GameObjectContext it, const ref ObjectUsed e)
    {
        const entry = it.self.entry;
        const prison = entry >= 184_418 && entry <= 184_431;
        const inside = it.creatureNearby(prison ? prisoner : groupPrisoner, 1);
        if (inside)
            it.signal(inside, prison ? freedFromPrison : entry == alphaChamber ? freedFromAlpha : freedFromStasis,
                carry(e.player));
    }
}

/// The Jump-a-tron 4000 (Area 52): used, its operator casts its jump at the player.
@gameObject("go_jump_a_tron")
struct JumpATron
{
    enum uint jumpATron = 33_382, operator = 19_041;

    void on(ref GameObjectContext it, const ref ObjectUsed e)
    {
        if (const npc = it.creatureNearby(operator, 5))
            it.castSpell(npc, jumpATron, e.player, triggered: false);
    }
}

/**
 * A Fel Cannonball Stack of the Legion's (Ogri'la's "Bombing Run", 11010, 11102, 11023): it has its Bombing Run Target
 * Bunny (23118: hidden, marked, by its EventAI) for the bombs to strike, one, at its own place.
 */
@gameObject("go_fel_cannonball_stack", "go_fel_cannonball_stack_trap")
struct FelCannonballStack
{
    enum uint targetBunny = 23_118;

    void on(ref GameObjectContext it, const ref Spawned e)
    {
        if (!it.creatureNearby(targetBunny, 1))
            it.summon(targetBunny);
    }
}

/// The Imp in a Ball's ball: it flashes two seconds after it is set down.
@gameObject("go_imp_in_a_ball")
struct ImpInABallObject
{
    enum Step : ubyte { flash }
    Schedule!Step steps;

    void on(ref GameObjectContext it, const ref Spawned e) { steps.after(Step.flash, 2.seconds); }
    void on(ref GameObjectContext it, Step step) { it.customAnim(); }
}

/// Imp in a Bottle (object): with the ball set down, its user calls the imp within (Imp in a Bottle (creature)).
@spell("spell_imp_in_a_bottle_object") @spellIds(40_527)
struct ImpInABottleObject
{
    enum uint callImp = 40_528;

    void on(ref SpellContext it, const ref SpellCast e)
    {
        if (e.caster.isPlayer)
            it.castSpell(e.caster, callImp, e.caster);
    }
}

// ---------------------------------------------------------------------------
// Creatures
// ---------------------------------------------------------------------------

/**
 * An Ethereum prisoner, held in its cell (banished, purple). Freed, it becomes who the cell held: one of the
 * factions' rescued thanks the player (its words, then its faction's favour, +500) and goes; any other turns on the
 * player a second after (Forgosh in his shadowform, Trelopades with a war cry).
 */
@creature("npc_ethereum_prisoner")
struct EthereumPrisoner
{
    enum uint ccd = 35_465, purpleBanish = 32_566, thuk = 22_920, forgosh = 20_788, trelopades = 22_828;
    static immutable uint[13] prisonHeld = [22_810, 22_811, 22_812, 22_813, 22_814, 22_815, // the rescued
        20_783, 20_784, 20_785, 20_786, 20_788, 20_789, 20_790];
    static immutable uint[5] stasisHeld = [22_825, 20_888, 22_827, 22_826, 22_828];

    // own timers: the freed one's turn, its words and its thanks after them.
    enum Step : ubyte { attack, speak, thank }
    Schedule!Step steps;
    EntityRef player;
    uint held; /// who it became
    bool freed;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        freed = false;
        me.castSelf(ccd, triggered: true);
        me.castSelf(purpleBanish, triggered: true);
        static foreach (cell; [184_418, 184_419, 184_420, 184_421, 184_422, 184_423, 184_424, 184_425, 184_426,
            184_427, 184_428, 184_429, 184_430, 184_431, 184_595, 185_461, 185_462, 185_463, 185_464, 185_465,
            185_466, 185_467, 185_512])
            if (const go = me.objectNearby(cell, 2)) // its cell closed again
                me.resetObject(go);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (freed || (e.id != freedFromPrison && e.id != freedFromAlpha && e.id != freedFromStasis))
            return;
        freed = true;
        player = carried(e.value);
        me.removeAura(me.self, ccd);
        me.removeAura(me.self, purpleBanish);
        const entry = e.id == freedFromAlpha ? thuk : e.id == freedFromPrison
            ? prisonHeld[me.random(prisonHeld.length)] : stasisHeld[me.random(stasisHeld.length)];
        held = entry;
        me.changeEntry(entry);
        me.setHealthPercent(100);
        if (entry == forgosh)
        {
            me.castSelf(39_579, triggered: true); // Shadowform
            me.castSelf(37_816, triggered: true); // Shadowform
        }
        if (thanksOf(entry).text)
            steps.after(Step.speak, 3500.msecs);
        else
            steps.after(Step.attack, 1.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        const entry = held;
        final switch (step)
        {
        case Step.attack:
            me.setFaction(Faction.monster);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
            if (entry == trelopades)
                me.say(me.random(2) ? -1_015_029 : -1_015_030, player); // "For the Deceiver! ..." / "Only flesh ..."
            me.attack(player);
            break;
        case Step.speak:
            me.say(thanksOf(entry).text, player);
            steps.after(Step.thank, 6.seconds);
            break;
        case Step.thank:
            me.castSpell(thanksOf(entry).favour, player);
            me.despawn(2000);
            break;
        }
    }

    /// A rescued prisoner's words and its faction's favour.
    struct Thanks { int text; uint favour; }

    /// ditto, of `entry`; none for one who fights.
    static Thanks thanksOf(uint entry) pure nothrow @nogc @safe
    {
        switch (entry)
        {
        case 22_810: return Thanks(-1_000_178, 39_460); // "At last I am released! ..." (Cenarion Expedition)
        case 22_811: return Thanks(-1_000_176, 39_456); // "What is this? Where am I? ..." (Lower City)
        case 22_812: return Thanks(-1_000_177, 39_457); // "Blessed Light! Free of my confines at last..." (Sha'tar)
        case 22_813: return Thanks(-1_000_179, 39_474); // "I will tell the tale of your heroics to Haramad ..."
        case 22_814: return Thanks(-1_000_181, 39_476); // "$R save me! Thank you! My people thank you too!"
        case 22_815: return Thanks(-1_000_180, 39_475); // "The Keepers of Time thank you for your assistance. ..."
        default: return Thanks.init;
        }
    }
}

/// The Imp in a Ball: it squeals as it comes, and two seconds after tells its summoner's fortune.
@creature("npc_imp_in_a_ball")
struct ImpInABall
{
    enum uint squeal = 766, giggle = 770;

    enum Step : ubyte { fortune }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.playSound(squeal);
        steps.after(Step.fortune, 2.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        me.playSound(giggle);
        if (me.owner.isPlayer)
            me.whisperText(fortune(me.random(81)), me.owner);
    }

    /// The `n`th of its 81 fortunes (`broadcast_text` 21157 "Yes, unless I have anything to do with it." to 21247
    /// "Survey says: BZZZT!", but for those of no fortune).
    static uint fortune(uint n) pure nothrow @nogc @safe
    {
        if (n < 9)
            return 21_157 + n;  // 21157 .. 21165
        if (n < 39)
            return 21_160 + n;  // 21169 .. 21198
        if (n == 39)
            return 21_200;
        if (n == 40)
            return 21_205;
        return 21_167 + n;      // 21208 .. 21247
    }
}

/**
 * Mojo, the frog (Zul'Aman): kissed by one of its owner's side, it hearts the kisser (who feels froggy), follows
 * and whispers sweet nothings to them, and fifteen seconds after goes back to its owner.
 */
@creature("npc_mojo")
struct Mojo
{
    enum uint feelingFroggy = 43_906, hearts = 20_372, textKiss = 58, factionOrgrimmar = 76;
    static immutable uint[8] whispers = [23_478, 23_483, 23_479, 23_477, 23_480, 23_484, 23_482, 23_481];

    // own timers: its fifteen seconds of love.
    enum Step : ubyte { over }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e) { followOwner(me); }

    void on(ref CreatureContext me, const ref EmoteReceived e)
    {
        const owner = me.owner;
        if (e.textEmote != textKiss || !owner.isPlayer || me.hasAura(me.self, hearts))
            return;
        const ownersHorde = me.standingOf(owner, factionOrgrimmar) >= Standing.neutral;
        if ((me.standingOf(e.player, factionOrgrimmar) >= Standing.neutral) != ownersHorde)
            return; // the other side's kiss
        me.castAs(e.player, feelingFroggy, e.player, triggered: true);
        me.castSelf(hearts);
        me.face(e.player);
        me.follow(e.player, 1, 0);
        me.whisperText(whispers[me.random(whispers.length)], e.player);
        steps.after(Step.over, 15.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        me.removeAura(me.self, hearts);
        followOwner(me);
    }

    private void followOwner(ref CreatureContext me)
    {
        if (me.owner)
            me.follow(me.owner, 2, 1.5708f);
    }
}

/**
 * A Fire Nova Totem of a creature's (Fire Nova Totem 32062 of the Outland's shamans, 44257 of Apoko's, 43436 of
 * the Hex Lord's stolen magic): its one nova four seconds after it is set down (six for the Hex Lord's), and it is
 * gone. A player's (Fire Nova Totem VII) is a totem as the server's rules have it, and is left alone.
 */
@creature("npc_fire_nova_totem")
struct FireNovaTotem
{
    enum uint hexLordsTotem = 24_320, apoko = 24_553, playersNova = 25_539;

    // own timers: its one nova, by the spell that set it down.
    enum Step : ubyte { nova }
    Schedule!Step steps;
    uint nova;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        const owner = me.owner;
        if (owner.isPlayer)
            return;
        me.removeAura(me.self, playersNova); // (the player's rank's aura, not this totem's)
        me.reactState(Reaction.passive);
        me.combatMovement(on: false);
        me.melee(on: false);
        if (me.entryOf(me.self) == hexLordsTotem)
        {
            nova = 43_464;
            steps.after(Step.nova, 6.seconds);
        }
        else
        {
            nova = me.entryOf(owner) == apoko ? 46_551 : 32_167;
            steps.after(Step.nova, 4.seconds);
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        me.castSelf(nova);
        me.despawn(1000);
    }
}

/// A shaman's Greater Fire Elemental: Fire Nova when its enemies are within ten yards, Fire Blast at its victim.
@creature("npc_shaman_fire_elemental")
struct ShamanFireElemental
{
    static immutable Ability[] abilities = [
        { label: "fireNova", spell: 12_470, aim: Aim.self, first: span(0), every: span(15_000),
            when: enemiesWithin(10) },
        { label: "fireBlast", spell: 13_339, first: span(3000), every: span(15_000) },
    ];
    Abilities!abilities casts;

    void on(ref CreatureContext me, const ref Spawned e) { me.spellList(uint.max); }
}

/// A shaman's Greater Earth Elemental: Angered Earth (its enemies within fifteen yards taunted) every fifteen seconds.
@creature("npc_shaman_earth_elemental")
struct ShamanEarthElemental
{
    static immutable Ability[] abilities = [
        { label: "angeredEarth", spell: 36_213, aim: Aim.self, first: span(0), every: span(15_000),
          when: enemiesWithin(15) },
    ];
    Abilities!abilities casts;

    void on(ref CreatureContext me, const ref Spawned e) { me.spellList(uint.max); }
}

/// A hunter's snake (Snake Trap's Venomous Snake or Viper): its Deadly Poison always, and now and then
/// Mind-numbing or Crippling Poison at its victim.
@creature("npc_snakes")
struct HuntersSnake
{
    enum uint deadlyPoison = 34_657;
    static immutable Ability[] abilities = [
        { label: "mindNumbing", spell: 25_810, first: span(3000, 12_000), every: span(9000, 27_000) },
        { label: "crippling", spell: 25_809, first: span(3000, 12_000), every: span(9000, 27_000) },
    ];
    Abilities!abilities casts;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.spellList(uint.max);
        me.castSelf(deadlyPoison, triggered: true);
    }
}

/**
 * Xi'ri, Soridormi and Skar'this the Heretic, at the ends of the attunements: the Champion of the Naaru for "The
 * Cudgel of Kar'desh" (10901) with the trial of Magtheridon (10888) done; the Hand of A'dal for "A Distraction for
 * Akama" (10985) and "Vials of Eternity" (10445), whichever is done second.
 */
@creature("npc_quest_attunement")
struct AttunementTitles
{
    enum uint trialOfMagtheridon = 10_888, cudgelOfKardesh = 10_901, distractionForAkama = 10_985;
    enum uint vialsOfEternity = 10_445, championOfTheNaaru = 53, handOfAdal = 64;

    void on(ref CreatureContext me, const ref QuestRewarded e)
    {
        uint other, title;
        switch (e.quest)
        {
        case cudgelOfKardesh: other = trialOfMagtheridon; title = championOfTheNaaru; break;
        case distractionForAkama: other = vialsOfEternity; title = handOfAdal; break;
        case vialsOfEternity: other = distractionForAkama; title = handOfAdal; break;
        default: return;
        }
        const status = me.questStatus(e.player, other);
        if (status == QuestProgress.complete || status == QuestProgress.rewarded)
            me.learnTitle(e.player, title);
    }
}

/**
 * A commoner of the holidays (the Human, Dwarf, ... Goblin Commoners of the cities): spawned, it keeps one of the
 * holidays now on (Winter Veil, the Lunar Festival, Hallow's End, Brewfest, Pirates' Day, Midsummer, the Spirit of
 * Competition; the Dark Portal's when none is), dresses for it, fidgets, and every five minutes says a word of it
 * to a commoner like it beside it; spoken to, it answers of it.
 */
@creature("npc_gossip_npc")
struct HolidayCommoner
{
    enum Holiday : ubyte { darkPortal, winterVeil, lunarFestival, hallowsEnd, brewfest, piratesDay, midsummer,
        competition }
    static immutable uint[8] holidayIds = [0, 141, 327, 324, 372, 398, 341, 0];
    enum uint spiritOfCompetition = 85; // (a game event of no holiday)

    // own timers: its fidgets and its words, as its periodic auras would (their periods are not in the data).
    enum Step : ubyte { fidget, talk }
    Schedule!Step steps;
    Holiday holiday;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        Holiday[8] on;
        size_t n;
        foreach (h; Holiday.winterVeil .. Holiday.competition)
            if (me.holidayActive(holidayIds[h]))
                on[n++] = h;
        if (me.gameEventActive(spiritOfCompetition))
            on[n++] = Holiday.competition;
        holiday = n ? on[me.random(cast(uint) n)] : Holiday.darkPortal;
        dress(me);
        steps.after(Step.fidget, (10_000 + me.random(20_001)).msecs);
        steps.after(Step.talk, (me.random(300_001)).msecs);
    }

    void on(ref CreatureContext me, const ref GossipHello e)
    {
        const race = raceOf(me.entryOf(me.self));
        uint menu;
        final switch (holiday)
        {
        case Holiday.winterVeil: menu = race == goblin ? 0 : allianceRace(race) ? 7907 : 7911; break;
        case Holiday.hallowsEnd: menu = 8939; break;
        case Holiday.brewfest: menu = 8988; break;
        case Holiday.midsummer: menu = 9148; break;
        case Holiday.darkPortal, Holiday.lunarFestival, Holiday.piratesDay, Holiday.competition: break;
        }
        if (!menu)
            return;
        me.consume();
        me.gossipMenu(e.player, menu);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.fidget:
            me.emote(1); // talk
            steps.after(Step.fidget, (10_000 + me.random(20_001)).msecs);
            break;
        case Step.talk:
            steps.after(Step.talk, 300.seconds);
            const self = me.self;
            EntityRef[4] near;
            foreach (other; near[0 .. me.creaturesNearby(self.entry, 10, near[])])
                if (other != self)
                {
                    if (const text = wordOf(holiday, raceOf(self.entry), me.random(16)))
                        me.sayText(text, other);
                    break;
                }
            break;
        }
    }

    /// Its holiday's look: an appearance aura of its race and sex, or (Brewfest, the Spirit of Competition,
    /// Pirates' Day) a model of its own.
    private void dress(ref CreatureContext me)
    {
        const race = raceOf(me.entryOf(me.self));
        const female = me.gender == 1;
        final switch (holiday)
        {
        case Holiday.winterVeil: me.castSelf((female ? winterVeilF : winterVeilM)[race], triggered: true); break;
        case Holiday.lunarFestival: me.castSelf((female ? lunarF : lunarM)[race], triggered: true); break;
        case Holiday.hallowsEnd: me.castSelf((female ? hallowsF : hallowsM)[race], triggered: true); break;
        case Holiday.darkPortal, Holiday.midsummer:
            me.castSelf((female ? darkPortalF : darkPortalM)[race], triggered: true);
            break;
        case Holiday.brewfest: me.display(brewfestLook[race][female]); break;
        case Holiday.competition: me.display(competitionLook[race][me.random(2)]); break;
        case Holiday.piratesDay: me.display(pirateLook[race][me.random(2)]); break;
        }
    }

    // The commoners' races, in the order of the tables below.
    enum ubyte human = 0, dwarf = 1, bloodElf = 2, draenei = 3, gnome = 4, nightElf = 5, orc = 6, tauren = 7,
        troll = 8, forsaken = 9, goblin = 10;

    /// The race of a commoner of `entry`.
    static ubyte raceOf(uint entry) pure nothrow @nogc @safe
    {
        switch (entry)
        {
        case 19_148: return dwarf;
        case 19_169: return bloodElf;
        case 19_171: return draenei;
        case 19_172: return gnome;
        case 19_173: return nightElf;
        case 19_175: return orc;
        case 19_176: return tauren;
        case 19_177: return troll;
        case 19_178: return forsaken;
        case 20_102: return goblin;
        default: return human; // 18927
        }
    }

    static bool allianceRace(ubyte race) pure nothrow @nogc @safe
    {
        return race == human || race == dwarf || race == draenei || race == gnome || race == nightElf;
    }

    // Gossip NPC Appearance: <race> <sex>, <holiday> (an aura turning it into a creature of its holiday's dress).
    static immutable uint[11] winterVeilM = [33_403, 33_436, 33_415, 33_430, 33_448, 33_442, 33_455, 33_465, 33_471,
        33_477, 34_849];
    static immutable uint[11] winterVeilF = [33_402, 33_433, 33_412, 33_427, 33_445, 33_439, 33_451, 33_458, 33_468,
        33_474, 34_845];
    static immutable uint[11] lunarM = [33_398, 33_437, 33_416, 33_431, 33_449, 33_443, 33_456, 33_466, 33_472,
        33_478, 34_851];
    static immutable uint[11] lunarF = [33_397, 33_434, 33_413, 33_428, 33_446, 33_440, 33_453, 33_459, 33_469,
        33_475, 34_848];
    static immutable uint[11] hallowsM = [43_633, 43_627, 43_406, 43_625, 43_629, 43_635, 43_637, 43_639, 43_641,
        43_643, 43_631];
    static immutable uint[11] hallowsF = [43_632, 43_626, 43_405, 43_623, 43_628, 43_634, 43_636, 43_638, 43_640,
        43_642, 43_630];
    static immutable uint[11] darkPortalM = [33_235, 33_435, 33_414, 33_429, 33_447, 33_441, 33_454, 33_464, 33_470,
        33_476, 34_850];
    static immutable uint[11] darkPortalF = [33_234, 33_432, 33_411, 33_426, 33_444, 33_438, 33_450, 33_457, 33_467,
        33_473, 34_847];
    // The models: Brewfest's revelers' (male, female: the [PH] Brewfest Reveler of each race), the Spirit of
    // Competition's and Pirates' Day's (two of each race).
    static immutable uint[2][11] brewfestLook = [[21_858, 21_859], [21_846, 21_848], [21_838, 21_839],
        [21_842, 21_844], [21_850, 21_851], [21_862, 21_863], [21_866, 21_867], [21_870, 21_871], [21_874, 21_875],
        [21_878, 21_879], [21_854, 21_856]];
    static immutable uint[2][11] competitionLook = [[24_513, 24_524], [24_510, 24_521], [24_508, 24_519],
        [24_509, 24_520], [24_511, 24_522], [24_514, 24_525], [24_515, 24_526], [24_516, 24_527], [24_517, 24_528],
        [24_518, 24_529], [24_512, 24_523]];
    static immutable uint[2][11] pirateLook = [[25_037, 25_048], [25_034, 25_045], [25_032, 25_043],
        [25_033, 25_044], [25_035, 25_046], [25_038, 25_049], [25_039, 25_050], [25_040, 25_051], [25_041, 25_052],
        [25_042, 25_053], [25_036, 25_047]];

    /**
     * A word of `holiday` from a commoner of `race`, the `roll`th (below 16) of its holiday's (`broadcast_text`); 0
     * for none (the Dark Portal, Pirates' Day, the Spirit of Competition have none).
     */
    static uint wordOf(Holiday holiday, ubyte race, uint roll) pure nothrow @nogc @safe
    {
        static immutable uint[4] winterA = [16_422, 24_341, 16_032, 24_342]; // "Greatfather Winter will leave ..."
        static immutable uint[3] winterH = [16_464, 24_324, 24_325];
        static immutable uint[2] winterGoblin = [16_423, 16_463]; // "I hope I have a chance to visit with ..."
        // "The Alliance fires .."
        static immutable uint[2] midsummerA = [24_532, 24_531], midsummerH = [24_533, 24_534];
        static immutable uint[2] brewfestA = [23_629, 23_630], brewfestH = [23_627, 23_628]; // "Here's to the ...!"
        static immutable uint[8] hallowsA = [24_346, 24_348, 24_338, 24_339, 23_287, 23_293, 24_347, 23_357];
        static immutable uint[8] hallowsH = [23_295, 24_331, 23_298, 24_329, 24_336, 23_351, 24_337, 24_330];
        // Hallow's End's lines of a mask: "Brains... braaaiiins!", "Zug zug! ...", "Gaze upon my crazy tentacle-face
        // and despair, Azerothian!", ...; the goblins' none.
        static immutable uint[11] hallowsOwn = [23_358, 23_359, 23_356, 23_362, 23_361, 23_362, 23_352, 23_355,
            23_354, 23_353, 0];
        static immutable uint[2] lunarA = [24_349, 24_350], lunarH = [24_332, 24_333]; // "Legend says that ..."

        static uint pick(const(uint)[] lines, uint roll) { return lines[roll % lines.length]; }
        const alliance = allianceRace(race);
        final switch (holiday)
        {
        case Holiday.winterVeil:
            return race == goblin ? pick(winterGoblin, roll) : pick(alliance ? winterA : winterH, roll);
        case Holiday.midsummer: return pick(alliance ? midsummerA : midsummerH, roll);
        case Holiday.brewfest: return race == goblin ? 23_631 : pick(alliance ? brewfestA : brewfestH, roll); // gold
        case Holiday.lunarFestival: return pick(alliance ? lunarA : lunarH, roll);
        case Holiday.hallowsEnd:
            if (roll % 9 == 8 && hallowsOwn[race])
                return hallowsOwn[race];
            return pick(alliance ? hallowsA : hallowsH, roll);
        case Holiday.darkPortal, Holiday.piratesDay, Holiday.competition: return 0;
        }
    }
}

unittest
{
    import dmangos.content.kalimdortesting : DrivenObject;
    import dmangos.content.testhost : Driven, creatureRef;

    alias self = dmangos.content.tbcworldobjects;

    // A prison's prisoner freed: one of the rescued thanks the player and gives its faction's favour.
    auto prisoner = Driven!self.make("npc_ethereum_prisoner");
    prisoner.raise(Spawned());
    assert(prisoner.host.did("cast 35465") && prisoner.host.did("cast 32566"));
    prisoner.raise(Signal(EntityRef.init, freedFromPrison, carry(prisoner.host.player)));
    assert(prisoner.host.did("entry 22810"), "the first of the prison's (random 0)");
    prisoner.tick(3500);
    assert(prisoner.host.did("say -1000178"));
    prisoner.tick(6000);
    assert(prisoner.host.did("cast 39460") && prisoner.host.did("despawn"));

    // Thuk the Defiant turns on the player.
    auto thuk = Driven!self.make("npc_ethereum_prisoner");
    thuk.raise(Spawned());
    thuk.raise(Signal(EntityRef.init, freedFromAlpha, carry(thuk.host.player)));
    thuk.tick(1000);
    assert(thuk.host.did("entry 22920") && thuk.host.did("faction 14") && thuk.host.did("attack 0 0"));

    // A cannonball stack's target, once.
    auto stack = DrivenObject!self("go_fel_cannonball_stack", 185_861);
    stack.raise(Spawned());
    assert(stack.host.has("summon 23118"));

    // The fortunes: 81 of them, from 21157 to 21247.
    assert(ImpInABall.fortune(0) == 21_157 && ImpInABall.fortune(9) == 21_169 && ImpInABall.fortune(38) == 21_198);
    assert(ImpInABall.fortune(39) == 21_200 && ImpInABall.fortune(41) == 21_208 && ImpInABall.fortune(80) == 21_247);

    // A commoner at Hallow's End dresses for it.
    auto commoner = Driven!self.make("npc_gossip_npc");
    commoner.host.holidays[324] = true;
    commoner.raise(Spawned());
    assert(commoner.host.did("cast 43633"), "a human male's Hallow's End");
    assert(HolidayCommoner.wordOf(HolidayCommoner.Holiday.brewfest, HolidayCommoner.goblin, 3) == 23_631);
    assert(HolidayCommoner.wordOf(HolidayCommoner.Holiday.hallowsEnd, HolidayCommoner.orc, 8) == 23_352);
}
