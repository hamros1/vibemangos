/**
 * Burning Crusade Classic's same-faction battlegrounds (`classic_changes.same_faction_battleground_seconds`). From
 * Blizzard's forum posts (us.forums.blizzard.com, topics 1016325 and 1081435, 2021): a battleground still matches
 * the two factions first, but "if no team turns up in a timely fashion", players of one faction fill the other's
 * side and play out of the enemy faction's base; never Alterac Valley, whose creatures fight for each faction.
 *
 * The queue (`dmangos.world.instances.bgqueue`) moves groups that waited past the realm's seconds to the short side.
 * In the copy, a side of the other faction's players makes everyone there free-for-all, as the arenas do: each
 * team's raid stays friendly, everyone else is an enemy. The copy's own rules (flags, bases, graveyards, scores)
 * already go by each member's side, not its race.
 */
module dmangos.world.instances.samefaction;

import dmangos.world.character : Character;
import dmangos.world.data.clientdata : ClientData, Team;
import dmangos.world.instances.battleground : Battleground, Side;

/// Whether a member of `copy` plays for the side its race's faction does not.
bool mixedSides(const Battleground copy, const ClientData client)
{
    foreach (ref member; copy.members)
        if ((client.teamForRace(member.identity.race) == Team.horde ? Side.horde : Side.alliance) != member.team)
            return true;
    return false;
}

/// A player came into `copy`: if its sides are now mixed, each of its players here looks at its free-for-all flag.
void sidesChanged(Battleground copy, const ClientData client)
{
    if (!mixedSides(copy, client))
        return;
    foreach (guid, ref member; copy.members)
        if (auto who = cast(Character) copy.memberSession(guid))
            who.pvp.pvpAreaChanged(who.state.area);
}
