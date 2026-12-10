/**
 * The rules Blizzard's Classic re-releases changed (Burning Crusade Classic, its Anniversary realms, Wrath of the
 * Lich King Classic), each a realm's choice: off unless switched on, alone or by a preset. The client of 2.4.3 or
 * 3.3.5a is the same; what each rule does and where it comes from: docs/classic-changes/README.md.
 */
module dmangos.world.core.classicchanges;

import std.exception : enforce;

import dmangos.clientversion : isTbc, isWotlk;
import dmangos.json : JsonName;

/// The `classic_changes` object of the world configuration.
struct ClassicChanges
{
    /**
     * Switches on a release's rules (those for this server's client): "tbc-classic", "tbc-anniversary" (TBC
     * Classic's and its own) or "wrath-classic"; empty: none. A rule switched on below stays on either way.
     */
    string preset;

    /// The Services channel: every character joins it at login (Classic realms, 2022), for offers of services.
    @JsonName("services_channel") bool servicesChannel;
    /**
     * Days a guild's master may be away before the guild's highest-ranked member to log in takes over (the Classic
     * realms' guild master replacement; Blizzard's figure is 90). 0: never.
     */
    @JsonName("guild_dethrone_days") uint guildDethroneDays;
    /**
     * On a PvP realm, a faction with more than this share (percent) of the realm's characters of level 10 and up
     * takes no new characters from accounts without one of that faction there (the Classic realms' faction balance
     * restriction). 0: none.
     */
    @JsonName("faction_balance_percent") uint factionBalancePercent;
    /// 3.3.5a: an account's Death Knight on a realm needs no level 55 character there (Wrath Classic's launch).
    @JsonName("death_knight_without_level") bool deathKnightWithoutLevel;
    /// 3.3.5a: the mounts and companions any of an account's characters on the realm has, every one has (3.4.3).
    @JsonName("account_mounts") bool accountMounts;
    /// 3.3.5a: a mount runs and flies as fast as its rider's riding skill allows, and a flying mount runs where one
    /// may not fly but Dalaran and Wintergrasp (3.4.3).
    @JsonName("riding_skill_mount_speed") bool ridingSkillMountSpeed;

    /// 3.3.5a: whether a flying mount runs where one may not fly (`riding_skill_mount_speed`).
    @property bool flyingMountsRun() const
    {
        return isWotlk && ridingSkillMountSpeed;
    }

    /// The rules switched on by `preset`, added.
    void applyPreset()
    {
        switch (preset)
        {
        case "":
            return;
        case "tbc-anniversary":
            guildDethroneDays = guildDethroneDays ? guildDethroneDays : 90;
            goto case "tbc-classic";
        case "tbc-classic":
            servicesChannel = true;
            factionBalancePercent = factionBalancePercent ? factionBalancePercent : 60;
            return;
        case "wrath-classic":
            servicesChannel = true;
            factionBalancePercent = factionBalancePercent ? factionBalancePercent : 60;
            deathKnightWithoutLevel = accountMounts = ridingSkillMountSpeed = true;
            return;
        default:
            assert(0); // (validate's)
        }
    }

    /// Throws if a rule is not for this server's client.
    void validate() const
    {
        enforce(preset == "" || ((preset == "tbc-classic" || preset == "tbc-anniversary") && isTbc)
            || (preset == "wrath-classic" && isWotlk),
            "classic_changes.preset must be \"tbc-classic\" or \"tbc-anniversary\" on 2.4.3, \"wrath-classic\" on 3.3.5a");
        enforce(factionBalancePercent == 0 || (factionBalancePercent > 50 && factionBalancePercent < 100),
            "classic_changes.faction_balance_percent must be 0 or between 51 and 99");
        enforce(isWotlk || !(deathKnightWithoutLevel || accountMounts || ridingSkillMountSpeed),
            "classic_changes: death_knight_without_level, account_mounts and riding_skill_mount_speed are 3.3.5a's");
    }
}

unittest
{
    ClassicChanges none;
    none.validate();
    none.applyPreset();
    assert(!none.servicesChannel && !none.guildDethroneDays);
}
