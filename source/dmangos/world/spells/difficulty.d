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
 * `spell` as a creature on `map` casts it: in 3.3.5a a heroic dungeon's, a 25-player raid's or a heroic raid's
 * creatures cast their difficulty's id where `SpellDifficulty.dbc` has one, else the same size's normal one (a heroic
 * raid's where its row has no heroic id); other versions, and normal copies, keep the spell.
 */
const(SpellInfo)* forDifficulty(WorldEnvironment env, Map map, const(SpellInfo)* spell)
{
    static if (isWotlk)
        if (spell !is null && env !is null && map !is null && map.heroic)
            if (const ids = idsOf(env.clientData, spell.id))
                foreach (d; [map.difficulty, map.difficulty & 1])
                    if (d && d < 4 && (*ids)[d])
                        if (const other = env.worldData.spells.spell((*ids)[d]))
                            return other;
    return spell;
}
