/**
 * What groups, channels and chat need to know about the players online, and
 * how they find each other.
 *
 * `Character` is an `OnlinePlayer`; `WorldContext` finds them.
 * Groups (`dmangos.world.social.group`) and channels (`dmangos.world.social.channel`) only
 * use these interfaces, so their unit tests run on small fakes.
 */
module dmangos.world.core.online;

import core.time : Duration;

import dmangos.auth.accounts : AccountLevel;
import dmangos.world.core.map : Inhabitant;
import dmangos.world.objects : UpdateValues;

/// What a party frame shows of a player's own pet (`OnlinePlayer.partyPet`); none: `values` null.
struct PartyPet
{
    ulong guid;
    string name;
    const(UpdateValues)* values; /// its health, power, model and auras
}

/// A player in the world, as other players' actions reach it.
interface OnlinePlayer : Inhabitant
{
    /// The account's security level.
    @property AccountLevel security() const;

    /// Whether the account's roles grant the named capability.
    bool allowsStaff(string capability) const;

    /// Whether the account has staff access.
    @property bool isStaff() const;

    /// Whether the player ignores `guid` (its ignore list).
    bool ignores(ulong guid) const;

    /// The dungeon instance the player is in (0: none, or its map is not instanced).
    @property uint instanceId() const;

    /// Whether the player is between the two halves of a far teleport.
    @property bool transferring() const;

    /**
     * The player's group, or its place in it, changed: its leader flag and
     * what the players around it see of its health may have to change.
     */
    void groupChanged();

    /// The player's own pet, as its party's frames show it; none: `PartyPet.init`.
    PartyPet partyPet();

    /// One tick of the world update for the player and its session: `elapsed` since the last.
    void update(Duration elapsed);
}
