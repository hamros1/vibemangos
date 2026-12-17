/// What a spell's links are (`spell_link`; done by `dmangos.world.spells.spelllinks`).
module dmangos.world.spells.linktypes;

/// When a spell's link is done (`spell_link.happens`).
enum LinkWhen : ubyte
{
    casting = 1, /// as the spell is cast: by its caster, at its target
    hit,         /// on each unit it hits: by that unit, on itself; one aimed at an enemy by the spell's caster, at it
    aura,        /// with its aura: on who has it, for as long as it has it
    ended,       /// as its aura ends: by who had it, on itself, if alive
}

/// One link: `spell` is cast, or its aura taken away (`removes`).
struct SpellLink
{
    LinkWhen when;
    bool removes;
    uint spell;
}
