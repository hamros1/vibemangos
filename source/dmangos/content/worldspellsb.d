/**
 * Spell scripts of items and old raids that the world DB names (`spell_script`), the second part: the Goblin Bomb
 * Dispenser's misfire, the Kodo Kombobulator's and the Rat Catcher's Flute's only targets, Princess Huhuran's Wyvern
 * Sting at its end and Loatheb's Corrupted Mind by the healer's class.
 *
 * Sources: CMaNGOS-tbc's `item_scripts.cpp`, `desolace.cpp`, `spell_scripts.cpp`, `boss_huhuran.cpp` and
 * `boss_loatheb.cpp` (what each script does), the world DB (`spell_script`; the creatures by entry) and 2.4.3's
 * Spell.dbc (each spell below is there). Differently: a refused Kodo Kombobulator says "Invalid target" also where
 * the cores say the kodo is already tamed. The creature halves of the kodo's taming and the rat's charm are their
 * creatures' scripts (`dmangos.content.desolace`, `dmangos.content.npcs`).
 */
module dmangos.content.worldspellsb;

import dmangos.scripting;

/**
 * The Goblin Bomb Dispenser (Goblin Bomb, 23134): one time in ten it blows up in its user's hands (Malfunction
 * Explosion, at the user), else it drops a Goblin Bomb (Summon Goblin Bomb). The odds are the cores' (CMaNGOS-tbc
 * `GoblinBomb`); the item's tooltip only warns of a malfunction.
 */
@spell("spell_goblin_bomb")
struct GoblinBomb
{
    enum uint malfunctionExplosion = 13_261, summonGoblinBomb = 13_258;
    enum uint misfireInHundred = 10;

    static bool misfires(uint roll) pure nothrow @nogc @safe
    {
        return roll < misfireInHundred;
    }

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect != 0 || !e.caster)
            return;
        if (misfires(it.random(100)))
            it.castSpell(e.caster, malfunctionExplosion, e.caster);
        else
            it.castSpell(e.caster, summonGoblinBomb, e.caster);
    }
}

unittest
{
    assert(GoblinBomb.misfires(0) && GoblinBomb.misfires(9) && !GoblinBomb.misfires(10) && !GoblinBomb.misfires(99));
}

/**
 * The Kodo Kombobulator (18153): only at an aged, dying or ancient kodo, not by a player who already leads a tamed
 * one (Kodo Kombobulator, 18172, on the player) nor at a kodo already going (18377 on it). The kodo's taming is its
 * own script's (`npc_aged_dying_ancient_kodo`).
 */
@spell("spell_kodo_kombobulator")
struct KodoKombobulator
{
    enum uint agedKodo = 4700, dyingKodo = 4701, ancientKodo = 4702;
    enum uint playerBuff = 18_172, despawnBuff = 18_377;

    void on(ref SpellContext it, const ref CastChecked e)
    {
        const entry = e.target.entry;
        if (!e.target.isCreature || (entry != agedKodo && entry != dyingKodo && entry != ancientKodo)
                || it.hasAura(e.caster, playerBuff) || it.hasAura(e.target, despawnBuff))
            it.refuse();
    }
}

/**
 * Melodious Rapture (21050, the Rat Catcher's Flute): only at a Deeprun Rat (13016). The rat's charm, its new shape
 * and the quest's credit are its own script's (`spell_dummy_npc`).
 */
@spell("spell_melodious_rapture")
struct MelodiousRapture
{
    enum uint deeprunRat = 13_016;

    void on(ref SpellContext it, const ref CastChecked e)
    {
        if (!e.target.isCreature || e.target.entry != deeprunRat)
            it.refuse();
    }
}

/**
 * Princess Huhuran's Wyvern Sting (26180, a sleep on up to ten players): at its end Huhuran's Wyvern Sting (26233)
 * hits the sleeper, for 3000 Nature damage if the sleep was taken away early (a dispel, a cure) and 500 if it ran out
 * (the cores' amounts: CMaNGOS-tbc `HuhuranWyvernSting`; 26233's own is 1).
 */
@spell("spell_huhuran_wyvern_string")
struct HuhuranWyvernSting
{
    enum uint sting = 26_233;
    enum int ranOut = 500, takenAway = 3000;

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect == 0 && e.caster && e.target)
            it.castCustom(e.caster, sting, e.target, [e.expired ? ranOut : takenAway, 0, 0]);
    }
}

/**
 * Loatheb's Corrupted Mind (29201, at every player in his room): each healer takes its class's Corrupted Mind, whose
 * aura makes its healing spells cast a harmless spell instead: a paladin's 29196, a priest's 29185, a shaman's 29198,
 * a druid's 29194 (by their triggers in Spell.dbc). Others are untouched.
 */
@spell("spell_loatheb_corrupted_mind")
struct LoathebCorruptedMind
{
    enum ubyte paladin = 2, priest = 5, shaman = 7, druid = 11;

    static uint mindFor(ubyte classId) pure nothrow @nogc @safe
    {
        switch (classId)
        {
        case paladin: return 29_196;
        case priest: return 29_185;
        case shaman: return 29_198;
        case druid: return 29_194;
        default: return 0;
        }
    }

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect != 0 || !e.target.isPlayer)
            return;
        if (const mind = mindFor(it.classOf(e.target)))
            it.castSpell(e.caster, mind, e.target);
    }
}

unittest
{
    assert(LoathebCorruptedMind.mindFor(LoathebCorruptedMind.priest) == 29_185);
    assert(LoathebCorruptedMind.mindFor(LoathebCorruptedMind.druid) == 29_194);
    assert(LoathebCorruptedMind.mindFor(1) == 0); // a warrior
}
