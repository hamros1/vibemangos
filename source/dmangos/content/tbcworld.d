/**
 * 2.4.3's world spells and objects that only a script can do: the Orbs of Translocation, whose spell (a script
 * effect, nothing else) sends its user on by a teleport of its own.
 */
module dmangos.content.tbcworld;

import dmangos.scripting;

/**
 * The Orbs of Translocation: each orb's spell, "Translocate" (a lone script effect), casts the teleport that goes
 * where the orb leads. Paired from the data: each orb's place (`gameobject_spawn`, its spell `data_10`) and each
 * teleport's destination (`spell_target_position`): the orb in the Undercity (35727) to Silvermoon (35730), the one
 * in Silvermoon (35376) to the Undercity (25649), and the four pairs of orbs that go up and down a tower, each to
 * the other's height. CMaNGOS-tbc's `EffectScriptEffect` pairs them alike.
 */
@spell("spell_orb_of_translocation") @spellIds(35727, 35376, 25650, 25652, 25140, 25143, 29128, 29129)
struct OrbOfTranslocation
{
    static uint teleportOf(uint orb) pure nothrow @nogc @safe
    {
        switch (orb)
        {
        case 35727: return 35730; // the Undercity to Silvermoon
        case 35376: return 25649; // Silvermoon to the Undercity
        case 25650: return 30140; // down
        case 25652: return 30141; // up
        case 25140: return 32568; // up
        case 29129: return 32569; // down
        case 29128: return 32571;
        case 25143: return 32572;
        default: return 0;
        }
    }

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect == 0 && e.target.isPlayer)
            if (const teleport = teleportOf(it.spellId))
                it.castSpell(e.target, teleport, e.target);
    }
}

unittest
{
    assert(OrbOfTranslocation.teleportOf(35727) == 35730 && OrbOfTranslocation.teleportOf(35376) == 25649);
    assert(OrbOfTranslocation.teleportOf(1) == 0);
}
