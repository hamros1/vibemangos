/**
 * Spells the engine (not a script, not a class's rules module) treats by their id in more than one place: named once
 * here. Ids of `Spell.dbc` of the version that has them.
 */
module dmangos.world.spells.namedspells;

/// Earth Shield (the shaman's): 974 and 2.4.3's 32593 and 32594; 3.3.5a's 49283 and 49284 besides. Its heals go by
/// its shaman's healing power (`dmangos.world.spells.auraapplication`, `dmangos.world.spells.casting`).
enum EarthShield : uint { rank1 = 974, rank2 = 32_593, rank3 = 32_594, rank4 = 49_283, rank5 = 49_284 }

/// Curse of Doom (the warlock's): 603, and 2.4.3's second rank, 30910 (`spell_curse_of_doom`).
enum CurseOfDoom : uint { rank1 = 603, rank2 = 30_910 }
