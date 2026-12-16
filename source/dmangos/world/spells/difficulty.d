/**
 * 3.3.5a: a spell as the copy's difficulty has it (`SpellDifficulty.dbc`, and the world database's `spell_difficulty`).
 */
module dmangos.world.spells.difficulty;

import std.typecons : Rebindable;
import dmangos.clientversion : isWotlk;
import dmangos.world.combat.unit : UnitRef;
import dmangos.world.core.map : Map;
import dmangos.world.core.worldenvironment : WorldEnvironment;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.spells : SpellInfo;

// Each spell's ids by difficulty, by each of them; built from the client data on first use, per thread.
private uint[4][uint] byId;
private Rebindable!(const ClientData) builtFrom;

private const(uint[4])* idsOf(const ClientData client, uint spell)
{
    if (builtFrom !is client)
    {
        byId = null;
        foreach (ref row; client.spellDifficulties.rows)
            foreach (id; row.spells)
                if (id)
                    byId[id] = row.spells;
        builtFrom = client;
    }
    return spell in byId;
}

/**
 * `spell` as a creature on `map` casts it: in 3.3.5a a heroic dungeon's, a 25-player raid's or a heroic raid's
 * creatures cast their difficulty's id where `SpellDifficulty.dbc` has one, else the same size's normal one (a heroic
 * raid's where its row has no heroic id). A spell the client does not pair may have its larger version in the world
 * database. Other versions, and normal copies, keep the spell.
 */
const(SpellInfo)* forDifficulty(WorldEnvironment env, Map map, const(SpellInfo)* spell)
{
    static if (isWotlk)
        if (spell !is null && env !is null && map !is null && map.heroic)
        {
            if (const ids = idsOf(env.clientData, spell.id))
            {
                foreach (d; [map.difficulty, map.difficulty & 1])
                    if (d && d < 4 && (*ids)[d])
                        if (const other = env.worldData.spells.spell((*ids)[d]))
                            return other;
            }
            else if (map.difficulty & 1)
                if (const larger = spell.id in env.worldData.largerSpells)
                    if (const other = env.worldData.spells.spell(*larger))
                        return other;
        }
    return spell;
}

/// The ids by which an aura of a script's `spell` may be on a unit of `map`: itself, and as the difficulty has it.
uint[2] auraIds(WorldEnvironment env, Map map, uint spell)
{
    uint[2] ids = [spell, spell];
    static if (isWotlk)
        if (env !is null && map !is null && map.heroic)
            if (const other = forDifficulty(env, map, env.spellInfo(spell)))
                ids[1] = other.id;
    return ids;
}

/// ditto, with the world `map` is part of.
uint[2] auraIds(Map map, uint spell)
{
    return auraIds(map is null ? null : map.world, map, spell);
}

/// Whether `unit` has the aura of a script's `spell`, by any of its ids.
bool hasScriptAura(UnitRef unit, uint spell)
{
    const ids = auraIds(unit.map, spell);
    return unit.hasAuraOf(ids[0]) || (ids[1] != ids[0] && unit.hasAuraOf(ids[1]));
}

/// Takes the aura of a script's `spell` off `unit`, by any of its ids.
void removeScriptAura(UnitRef unit, uint spell)
{
    const ids = auraIds(unit.map, spell);
    unit.auraRemovedBy(ids[0]);
    if (ids[1] != ids[0])
        unit.auraRemovedBy(ids[1]);
}

/// Every pair of a normal spell and its version for another difficulty: the client's and the world database's.
void eachLargerSpell(WorldEnvironment env, scope void delegate(uint spell, uint larger) to)
{
    foreach (ref row; env.clientData.spellDifficulties.rows)
        foreach (other; row.spells[1 .. $])
            if (other && row.spells[0] && other != row.spells[0])
                to(row.spells[0], other);
    foreach (spell, other; env.worldData.largerSpells)
        to(spell, other);
}
