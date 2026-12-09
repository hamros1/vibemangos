/**
 * 3.3.5a: a spell as the copy's difficulty has it (`SpellDifficulty.dbc`).
 */
module dmangos.world.spells.difficulty;

import std.typecons : Rebindable;
import dmangos.clientversion : isWotlk;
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
 * `spell` as a creature on `map` casts it: in 3.3.5a a heroic dungeon's or a 25-player raid's creatures cast their
 * difficulty's id where `SpellDifficulty.dbc` has one (TrinityCore 3.3.5 `GetSpellForDifficultyFromSpell`). Heroic
 * raids are not told apart yet (audit W4); other versions, and normal copies, keep the spell.
 */
const(SpellInfo)* forDifficulty(WorldEnvironment env, Map map, const(SpellInfo)* spell)
{
    static if (isWotlk)
        if (spell !is null && env !is null && map !is null && map.heroic)
            if (const ids = idsOf(env.clientData, spell.id))
                if (const other = (*ids)[1] ? env.worldData.spells.spell((*ids)[1]) : null)
                    return other;
    return spell;
}
