/**
 * An encounter's end, for the Classic rules that wait on one (`dmangos.world.core.classicchanges`: Anniversary's
 * Bloodlust and Heroism, Wrath Classic's long cooldowns): a boss killed, or a boss that was fought going back
 * (a wipe). A boss is a dungeon's or raid's creature of the boss rank, one that binds its copy when killed, or one
 * a boss script (`boss_...`) plays; the encounter's own script is not asked (each keeps its encounters' states to
 * itself, behind the frozen script API), so a boss's every death and reset counts.
 */
module dmangos.world.instances.encounterend;

import dmangos.world.character : Character;
import dmangos.world.core.map : Map;
import dmangos.world.creatures.creature : Creature, CreatureExtraFlag;
import dmangos.world.instances.bgqueue : battlegroundOfMap;

/**
 * Whether `creature`'s death or reset ends an encounter: a boss in a dungeon or raid (not a battleground). A
 * dungeon's bosses are mostly elites (Watchkeeper Gargolmar's rank is 1, without the bind flag): their scripts'
 * names (`boss_...`) tell them.
 */
bool endsEncounter(const Creature creature)
{
    import std.algorithm.searching : startsWith;

    enum uint bossRank = 3;
    if (!creature.instanceId || creature.template_ is null || battlegroundOfMap(creature.spawn.map))
        return false;
    return creature.template_.rank == bossRank || (creature.template_.extraFlags & CreatureExtraFlag.instanceBind)
        || (creature.ai !is null && creature.ai.behaviourName.startsWith("boss_"));
}

/// A boss's death or reset in `map`: the players there have their cooldowns reset as the realm's rules say.
void encounterEnded(Map map)
{
    if (map is null)
        return;
    foreach (who; map.playersNow())
        if (auto player = cast(Character) who)
            if (player.state !is null)
            {
                const rules = player.env.settings.classicChanges;
                if (rules.raidWideBloodlust || rules.encounterResetCooldownMinutes)
                    player.spells.cooldowns.encounterEnded(rules);
            }
}
