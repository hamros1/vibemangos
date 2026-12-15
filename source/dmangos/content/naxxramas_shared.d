/// IDs, messages between scripts, and combat callbacks shared by the Naxxramas quarters.
module dmangos.content.naxxramas_shared;

import dmangos.clientversion : isWotlk;
import dmangos.scripting : CreatureContext, Location, tag, Tag;

/// The copy's encounters (CMaNGOS's `TYPE_*`).
enum NaxxEncounter : ubyte
{
    anubRekhan,
    faerlina,
    maexxna,
    noth,
    heigan,
    loatheb,
    razuvious,
    gothik,
    fourHorsemen,
    patchwerk,
    grobbulus,
    gluth,
    thaddius,
    sapphiron,
    kelthuzad,
}

/// Creatures and objects of the copy.
enum : uint
{
    npcAnubRekhan = 15_956,
    npcFaerlina = 15_953,
    npcFaerlinaFollower = 16_505,
    npcFaerlinaWorshipper = 16_506,
    npcDeathKnightUnderstudy = 16_803,
    npcGluth = 15_932,
    npcTeslaCoil = 16_218,
    npcThaddius = 15_928,
    npcStalagg = 15_929,
    npcFeugen = 15_930,
    npcMograine = 16_062,
    npcBaronRivendare = 30_549,
    npcZeliek = 16_063,
    npcThane = 16_064,
    npcBlaumeux = 16_065,
    npcSpiritOfMograine = 16_775,
    npcSpiritOfBlaumeux = 16_776,
    npcSpiritOfZeliek = 16_777,
    npcSpiritOfKorthazz = 16_778,
    npcSapphiron = 15_989,
    npcKelthuzad = 15_990,
    npcGothik = 16_060,
    npcSubBossTrigger = 16_137,
    npcWorldTrigger = 15_384,
    npcZombieChow = 16_360,
    npcCryptGuard = 16_573,
    npcSpiderling = 17_055,
    npcWebWrap = 16_486,
    npcPlaguedWarrior = 16_984,
    npcPlaguedChampion = 16_983,
    npcPlaguedGuardian = 16_981,
    npcSpore = 16_286,
    npcFalloutSlime = 16_290,
    npcGrobbulusCloud = 16_363,
    npcUnrelentingTrainee = 16_124,
    npcUnrelentingKnight = 16_125,
    npcUnrelentingRider = 16_126,
    npcSpectralTrainee = 16_127,
    npcSpectralKnight = 16_148,
    npcSpectralHorse = 16_149,
    npcSpectralRider = 16_150,
    goGothikCombatGate = 181_170,
    npcSoldierFrozen = 16_427,
    npcUnstoppableAbom = 16_428,
    npcSoulWeaver = 16_429,
    npcGuardianIcecrown = 16_441,
    npcBlizzard = 16_474, /// Sapphiron's: chases a player, chilling those it passes over
    npcShadowFissure = 16_129, /// Kel'Thuzad's: erupts (Void Blast) five seconds after it opens
    npcInvisibleMan = 17_286,

    goSapphironBirth = 181_356,
    goIceBlock = 181_247,
    goChestHorsemen = 181_366,
    goChestHorsemen25 = 193_426,
}

package(dmangos.content) enum uint fourthHorseman = isWotlk ? npcBaronRivendare : npcMograine;

/// What scripts of the copy say to each other, beyond the encounters' states (ids 0 .. 14).
struct NaxxSignal
{
    enum Tag webWrapped = tag!"naxxramas.web_wrapped"; /// Maexxna to a web wrap: it holds the player of guid `value`
    enum Tag addFell = tag!"naxxramas.add_fell"; /// Stalagg or Feugen to the other: I am down (fake death)
    enum Tag addsDone = tag!"naxxramas.adds_done"; /// the copy (or an add) to Thaddius: both are dead; awake
    enum Tag reviveAdd = tag!"naxxramas.revive_add"; /// the other's window passed: rise again
    enum Tag startKt = tag!"naxxramas.start_kt"; /// the copy to Kel'Thuzad: the fight begins
    enum Tag worshipperSacrifice = tag!"naxxramas.worshipper_sacrifice";
    enum Tag faerlinaIntro = tag!"naxxramas.faerlina_intro"; /// the copy to Faerlina: players came near
    /// Maexxna to an invisible man: the player of guid `value` is thrown to you; wrap them
    enum Tag webWrapPull = tag!"naxxramas.web_wrap_pull";
    /// the copy to Kel'Thuzad: too many of his guardians are shackled
    enum Tag clearShackles = tag!"naxxramas.clear_shackles";
    enum Tag freezePlayer = tag!"naxxramas.freeze_player", clearIceBlocks = tag!"naxxramas.clear_ice_blocks",
        chains = tag!"naxxramas.chains";
    /// the copy to an add: its victim was pulled away (`value`: incoming player's guid)
    enum Tag coilLink = tag!"naxxramas.coil_link", coilShock = tag!"naxxramas.coil_shock",
        coilWake = tag!"naxxramas.coil_wake";
    enum Tag magneticPull = tag!"naxxramas.magnetic_pull";
    enum Tag gothikWave = tag!"naxxramas.gothik_wave"; /// a scheduled wave of living adds (`value`: their entry)
    enum Tag saveGothik = tag!"naxxramas.save_gothik"; /// the boss moved to the floor or changed sides
    /// Sapphiron to the copy: a phase, a timer or a cast changed (checkpoint me)
    enum Tag saveSapphiron = tag!"naxxramas.save_sapphiron";
    /// Kel'Thuzad to the copy: a wave, a phase, a timer or his Chains changed (checkpoint me)
    enum Tag saveKelthuzad = tag!"naxxramas.save_kelthuzad";
    /// the copy to Kel'Thuzad: the player of guid `value` is back in his fight's copy
    enum Tag kelthuzadPlayerBack = tag!"naxxramas.kelthuzad_player_back";
    enum uint triggerBase = 1000; /// an area trigger: `triggerBase + id`
}

/// What every boss of the copy shares: its encounter under way, failed (home again), done; its aggro, slay
/// and death lines (`broadcast_text`, `aggroLines` one at random) if it has them.
package(dmangos.content) enum encounterOf(string which) = `
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.signalDungeon(` ~ which ~ `, EncounterState.inProgress);
        static if (__traits(hasMember, typeof(this), "aggroLines"))
            me.sayText(aggroLines[me.random(cast(uint) aggroLines.length)]);
        static if (__traits(hasMember, typeof(this), "engaged"))
            engaged(me, e);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        steps.clear();
        static if (__traits(hasMember, typeof(this), "deathLine"))
            me.sayText(deathLine);
        me.signalDungeon(` ~ which ~ `, EncounterState.done);
        static if (__traits(hasMember, typeof(this), "died"))
            died(me);
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        steps.clear();
        me.signalDungeon(` ~ which ~ `, EncounterState.failed);
        static if (__traits(hasMember, typeof(this), "reset"))
            reset(me);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        static if (__traits(hasMember, typeof(this), "slayLine"))
            if (e.victim.isPlayer)
                me.sayText(slayLine);
    }
`;

enum uint faerlinaIntroLine = 12_852, askThaddiusWakes = 101;

static immutable Location[2] gothikSides = [Location(2692f, -3399.27f, 267.686f, 4.70454f),
    Location(2692f, -3321.86f, 267.686f, 2.19126f)];

/// Wrath's raid spells with separate 25-player IDs outside the client's SpellDifficulty.dbc.
package(dmangos.content) uint naxxRaidSpell(ref CreatureContext creature, uint regular, uint large)
{
    return isWotlk && creature.heroic ? large : regular;
}
