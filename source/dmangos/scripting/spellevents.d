/// The events a spell script answers (`@spell`, bound by `spell_scripts.ScriptName`; split from
/// `dmangos.scripting.api`, which brings them in): what its spell did, and what it is about to do.
module dmangos.scripting.spellevents;

import dmangos.clientversion : isTbc, isWotlk;
import dmangos.scripting.api : EntityRef, Location;

/// A dummy or script effect of the spell (`effect`, its index; `value`, its amount) hit `target`.
/// `SpellContext.consume` keeps the spell's database script from running too.
struct EffectHit
{
    EntityRef caster;
    EntityRef target;
    ubyte effect;
    int value;
    EntityRef killer; /// The unit that just killed a creature casting at its death.
    bool triggered; /// a triggered copy of the spell (a script's, an aura's), not its caster's own cast
    bool aimed; /// Whether this cast was aimed at a point in the world.
    Location aim; /// The point, for an aimed cast.
}

/// A direct damage effect of a creature's or a player's spell (`effect`; `value`, its amount before the target's
/// defences) is about to strike `target`. `SpellContext.setAmount` changes the amount (Thundercrash: half the target's
/// health).
struct EffectDamage
{
    EntityRef caster;
    EntityRef target;
    ubyte effect;
    int value;
    uint targets; /// how many the effect strikes (Meteor Slash's share); 0 if not known
}

/// The player bearing this aura dealt damage or restored health while it was active.
struct AuraCombatOutput
{
    EntityRef caster; /// Who applied the aura.
    EntityRef bearer;
    EntityRef recipient;
    uint amount;
    bool healing;
}

/// An aura of the spell (its effect `effect`, of `amount`) went onto `target`.
struct AuraApplied
{
    EntityRef caster;
    EntityRef target;
    ubyte effect;
    int amount;
}

/// The aura of the spell `caster` put on `target` took one more stack: `stacks` now (CMaNGOS's `OnApply`, which
/// runs at each stack). Raised for a creature's aura on a player, in the creature's own script context, and for a
/// player's aura on itself (Gronn Lord's Grasp, which its Ground Slam gives it), in the player's.
struct AuraStacked
{
    EntityRef caster;
    EntityRef target;
    uint stacks;
}

/// A periodic effect of the spell's aura on `target` ticks: the `tick`th of `ticks`, of `amount`.
/// `SpellContext.setAmount` changes what this tick does.
struct AuraTicked
{
    EntityRef caster;
    EntityRef target;
    ubyte effect;
    uint tick;
    uint ticks;
    int amount;
}

// Spell scripts of items, quests and the world:

/// The spell is about to be cast at `target` (its unit target; nothing if none): `SpellContext.refuse`
/// makes the cast fail (CMaNGOS's `OnCheckCast`), as the spell's own rules would.
struct CastChecked
{
    EntityRef caster;
    EntityRef target;
}

/// The cast began (CMaNGOS's `OnSuccessfulStart`): its time runs, nothing of it happened yet.
struct CastStarted
{
    EntityRef caster;
    EntityRef target;
}

/// The spell's aura (its effect `effect`) is on `target`, five seconds more (CMaNGOS's `OnHeartbeat`: the
/// unit's heartbeat).
struct AuraHeartbeat
{
    EntityRef caster;
    EntityRef target;
    ubyte effect;
}

/// The spell's aura (its effect `effect`) went from `target`: its time ran out (`expired`), or it was cancelled, dispelled or
/// taken away (CMaNGOS's `OnApply` with `apply` false; its `AURA_REMOVE_BY_EXPIRE`).
struct AuraEnded
{
    EntityRef caster;
    EntityRef target;
    ubyte effect;
    bool expired;
    int value; /// what the script kept on the aura (`SpellContext.setAuraValue`); 0 if nothing
    bool spent; /// its effect was an absorb, and took all it could
}

/// The spell's effect `effect` is about to reach `target` (CMaNGOS's `OnCheckTarget`): `SpellContext.exclude` passes
/// it over. Asked of a creature's spells, and of a player's that reach an area.
struct TargetChecked
{
    EntityRef caster;
    EntityRef target;
    ubyte effect;
}

/// A periodic effect of the spell's aura on `target` ticked, its work done (CMaNGOS's `OnPeriodicTickEnd`).
struct AuraTickEnded
{
    EntityRef caster;
    EntityRef target;
    ubyte effect;
}

/// The player `target` clicks the spell's aura off (`CMSG_CANCEL_AURA`): `SpellContext.refuse` keeps it on (Sentry
/// Totem's "Right-Click on buff to switch back and forth between totem sight and shaman sight").
struct AuraCancelling
{
    EntityRef caster;
    EntityRef target;
}

/// The spell's summon effect made `summon` (CMaNGOS's `OnSummon`): a player's or a creature's.
struct SummonMade
{
    EntityRef caster;
    EntityRef summon;
}

/// The spell's destination is `at` (CMaNGOS's `OnDestTarget`): where it falls, what it summons comes. Asked of a cast
/// aimed at a place about its caster (`TARGET_LOCATION_CASTER_DEST`, `_CASTER_RANDOM_SIDE`); `SpellContext.moveDestination`
/// puts it elsewhere (a flare's burst high in the sky).
struct DestinationChosen
{
    EntityRef caster;
    Location at;
}

/// A creature's cast of the spell at `target` went off, its effects done (CMaNGOS's `OnSuccessfulFinish`).
struct SpellFinished
{
    EntityRef caster;
    EntityRef target;
}

/// Why a script refuses a cast (`SpellCastResult`, as the client shows it).
enum CastRefusal : ubyte
{
    /// SPELL_FAILED_BAD_TARGETS: "Invalid target" (`SpellCastResult.badTargets`, 2.4.3's 0x0B)
    badTargets = isTbc ? 0x0B : 0x0A, // (as `SpellCastResult.badTargets`, which
                                                                         // this module may not import)
    /// SPELL_FAILED_REAGENTS: "Missing reagent" (`SpellCastResult.reagents`)
    reagents = isWotlk ? 0x64 : isTbc ? 0x5F : 0x5C,
}

/// The spell was cast at `target` (before its hits are rolled: CMaNGOS's `OnCast`).
struct SpellCast
{
    EntityRef caster;
    EntityRef target;
}

/// The spell reached `target`: hit, or not (`missed`: it missed, was dodged, parried, resisted...; `OnHit`).
struct SpellLanded
{
    EntityRef caster;
    EntityRef target;
    bool missed;
}

/**
 * The spell's aura on `target` procced: what its proc flags name happened and its chance came up (CMaNGOS's `OnProc`).
 * On a creature, a blow of `by` struck it (Illusion Passive's illusion gone); the other fields are empty.
 *
 * On a player, for each effect of the aura that procs, before its own working: `SpellContext.consume` does in its
 * place (a charge and the cooldown are spent), `SpellContext.refuse` keeps it from proccing (a trinket for those below
 * 35% health), and with neither the effect does what its data says. What it casts it casts by `SpellContext.castProc`:
 * once every aura's proc is decided and its charge spent, as the data's procs, and at a target another node simulates too.
 */
struct AuraProcced
{
    EntityRef caster;
    EntityRef target;
    EntityRef by; /// the other side of the blow, or the one healed; nobody at a kill
    ubyte effect;
    int amount; /// the effect's
    uint damage; /// dealt, taken or healed by what set it off
    bool healing; /// a heal set it off
    uint spell; /// the spell that did; 0: a swing or a shot
    ubyte hand; /// whose: 0 the main hand, 1 the off hand, 2 ranged
    uint schoolMask; /// the schools of `spell` (`SpellSchoolMask`: 1 physical, 2 holy, 4 fire, ...); 0 without one
    uint charges; /// the procs the aura had left, this one too; 0: no end of them
    bool critical; /// a critical hit or heal set it off
    uint family; /// `spell`'s `SpellFamilyName` (3 mage, 4 warrior, ... 15 death knight); 0 without one
    ulong familyFlags; /// `spell`'s `SpellFamilyFlags`, its first two words
    ulong familyFlags3; /// ditto, the words past those (3.3.5a's third)
    bool avoided; /// a block, a parry or a dodge set it off
    bool byAlive; /// whether `by` is alive
    bool trap; /// a trap of the player's going off set it off
    bool hit; /// the spell or swing landed
}

/// What a spell's data says it is (`SpellContext.spellIs`).
enum SpellTrait : ubyte
{
    direct,     /// it deals damage or heals at once, beside any ticks
    atOneEnemy, /// it is aimed at one enemy
    costs,      /// it costs some power
    costsMana,  /// the power it is cast with is mana
    silences,   /// it silences or interrupts
    slows,      /// it slows its target
    roots,      /// it holds its target where it is
    seal,       /// an active paladin seal
}

/// Effect `effect` of the cast failed its chance (`SpellRule.effectChances`) and does nothing (Goblin Jumper Cables
/// failing to revive).
struct EffectFailed
{
    EntityRef caster;
    ubyte effect;
}
