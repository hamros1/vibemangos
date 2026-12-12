/**
 * Where a Forever realm's class rules (`foreverdruid`, `forevershaman`: the rules themselves) meet the game: a dummy
 * that strikes (Lacerate), a volley (Penance), a Vigil put on and a Holy Shock at it (Light's Vigil), a totem put
 * down (Earthbound), an aura landed (Improved Stormstrike), a swing defended (Improved Stormstrike's reset), a heal
 * over time's end (Bloom). Each does nothing off a Forever realm.
 */
module dmangos.world.spells.foreverhooks;

import std.random : uniform;
import dmangos.world.character : Character;
import dmangos.world.combat : AttackType, MeleeHitOutcome, weaponDamage;
import dmangos.world.combat.unit : UnitKind, UnitRef;
import dmangos.world.core.map : Map;
import dmangos.world.spells : SpellInfo;
import dmangos.world.spells.auras : Aura;
import dmangos.world.spells.caster : Caster;

/// Player `p`'s dummy effect `i` of `spell` at `target`, of `value`: Lacerate's blow, Light's Vigil put on, a Holy
/// Shock at a Vigil (which goes on to Holy Shock's own). Whether it was one of the first two.
bool foreverDummy(Character p, const(SpellInfo)* spell, size_t i, ulong target, int value)
{
    import dmangos.world.spells.foreverdruid : isLacerate, lacerateBlow;
    import dmangos.world.spells.foreverpaladin : isHolyShock, vigilAura;

    if (p is null || !p.env.settings.forever)
        return false;
    if (const vigil = vigilAura(p.env.clientData, spell.id))
    {
        if (i == 0)
            p.classRules.castCustom(vigil, target);
        return true;
    }
    if (i == 0 && isHolyShock(*spell))
        vigilShocked(p, spell, target);
    if (penance(p, spell, target))
        return true;
    import dmangos.world.spells.foreverpriest : isPrayerOfMending;
    if (isPrayerOfMending(p.env.clientData, spell.id))
    {
        if (i == 0)
            placeMending(p, target, value, spell.simpleValue(1));
        return true;
    }
    if (!isLacerate(*spell))
        return false;
    auto creature = p.map.creatureAt(target);
    if (creature is null || !creature.alive)
        return true;
    uint stacks;
    foreach (aura; creature.auras.list)
        if (aura.spell.id == spell.id && aura.caster == p.state.guid)
            stacks = aura.stacks;
    const weapon = weaponDamage(p.state.fighter, AttackType.mainHand, p.map.random);
    if (const blow = lacerateBlow(p.env.clientData, *spell, value, stacks, weapon))
        p.spells.spellDamage(spell, creature, blow, spell.casting.school, withBonus: false);
    return true;
}

/// Player `p`'s Holy Shock `shock` at `target`: the caster's Light's Vigil on it goes, Holy Shock's cooldown with it,
/// and its heal heals the target and its party (its subgroup's members near it this node simulates).
private void vigilShocked(Character p, const(SpellInfo)* shock, ulong target)
{
    import dmangos.world.spells.auraapplication : loseAuraOf;
    import dmangos.world.spells.casting : radius;
    import dmangos.world.spells.damage : spellHeal;
    import dmangos.world.spells.foreverpaladin : vigilHeal;

    auto unit = p.map.unit(target);
    auto set = unit.auraSet;
    if (set is null)
        return;
    foreach (aura; set.list.dup)
    {
        const healId = aura.caster == p.state.guid ? vigilHeal(p.env.clientData, aura.spell.id) : 0;
        const heal = healId ? p.env.worldData.spells.spell(healId) : null;
        if (heal is null)
            continue;
        loseAuraOf(p.map, unit, aura);
        p.spells.cooldowns.clear(shock.id);
        auto caster = Caster.of(p);
        const reach = radius(*heal, 0, p.env.clientData), center = unit.position;
        ulong[] healed = [target];
        if (auto group = p.spells.groups.of(target))
        {
            const subGroup = group.subGroupOf(target);
            foreach (ref member; group.members)
                if (member.subGroup == subGroup && member.guid != target)
                    healed ~= member.guid;
        }
        foreach (guid; healed)
        {
            auto other = p.map.unit(guid);
            const at = other.position;
            if (other.alive && (at.x - center.x) ^^ 2 + (at.y - center.y) ^^ 2 + (at.z - center.z) ^^ 2 <= reach ^^ 2)
                spellHeal(caster, heal, other, heal.simpleValue(0));
        }
        return;
    }
}

/// Player `p`'s Penance `spell` at `target`: its channel, damage at an enemy or healing at a friend, and a bolt at
/// once. Whether `spell` was a Penance.
private bool penance(Character p, const(SpellInfo)* spell, ulong target)
{
    import dmangos.world.spells.foreverpriest : foreverPenance;

    if (foreverPenance(p.env.clientData, spell.id, hostile: false)[0] == 0)
        return false;
    auto creature = p.map.creatureAt(target);
    const hostile = creature !is null ? p.spells.spellEnemy(creature) : p.spells.enemyPlayer(target) !is null;
    const casts = foreverPenance(p.env.clientData, spell.id, hostile);
    p.classRules.castCustom(casts[0], target);
    // (a triggered cast starts no channel of its own: its ticks go at what the channel is at, the target)
    if (const channel = p.env.worldData.spells.spell(casts[0]))
        p.spells.channel.start(channel, target);
    p.classRules.castCustom(casts[1], target);
    return true;
}

/// Priest `p`'s Prayer of Mending on `target`: its aura, healing `heal`, with `jumps` left (its charges).
private void placeMending(Character p, ulong target, int heal, int jumps)
{
    import dmangos.world.spells.classspells : CustomValues;
    import dmangos.world.spells.foreverpriest : mendingAura;

    const aura = p.env.clientData.foreverSpell(mendingAura);
    p.classRules.castCustom(aura, target, CustomValues.first(heal));
    if (auto set = p.map.unit(target).auraSet)
        foreach (placed; set.list)
            if (placed.spell.id == aura && placed.caster == p.state.guid)
                placed.charges = jumps > 0 ? jumps : 0;
}

/**
 * `holder`'s Prayer of Mending (`aura`) struck (its damage taken, or a heal): it goes, its priest's heal heals the
 * holder (its own, the priest away), and with jumps left it goes on to another of the holder's party near (its
 * subgroup's members this node simulates). Whether `aura` was one; its charge stays (the jumps are the charges).
 */
bool mendingStruck(Character holder, Aura aura)
{
    import dmangos.world.spells.auraapplication : loseAuraOf;
    import dmangos.world.spells.casting : radius;
    import dmangos.world.spells.damage : spellHeal;
    import dmangos.world.spells.foreverpriest : mendingAura, mendingJump;

    const client = holder.env.clientData;
    if (!holder.env.settings.forever || aura.spell.id != client.foreverSpell(mendingAura))
        return false;
    auto self = holder.map.unit(holder.state.guid);
    loseAuraOf(holder.map, self, aura);
    auto by = holder.map.unit(aura.caster);
    auto priest = by.kind == UnitKind.player ? by.session : null;
    auto caster = Caster.of(priest !is null ? priest : holder); // (the priest away: its heal still, no jump)
    spellHeal(caster, aura.spell, self, aura.amount[0]);
    if (priest is null || aura.charges == 0)
        return true;
    const jump = holder.env.worldData.spells.spell(client.foreverSpell(mendingJump));
    const reach = jump is null ? 20 : radius(*jump, 0, client), center = self.position;
    ulong[] near;
    if (auto group = priest.spells.groups.of(holder.state.guid))
    {
        const subGroup = group.subGroupOf(holder.state.guid);
        foreach (ref member; group.members)
        {
            auto other = holder.map.unit(member.guid);
            const at = other.position;
            if (member.subGroup == subGroup && member.guid != holder.state.guid && other.alive
                && (at.x - center.x) ^^ 2 + (at.y - center.y) ^^ 2 + (at.z - center.z) ^^ 2 <= reach ^^ 2)
                near ~= member.guid;
        }
    }
    if (near.length)
        placeMending(priest, near[uniform(0, near.length, holder.map.random)], aura.amount[0], aura.charges - 1);
    return true;
}

/// `holder`'s Contingency Plan ward (`aura`, effect `i`) struck: under its health it goes, and its shield and heal
/// over time are cast on the holder by its priest (the holder's own if the priest is away). Whether `aura` was one.
bool contingencyStruck(Character holder, Aura aura, size_t i)
{
    import dmangos.world.spells.auraapplication : loseAuraOf;
    import dmangos.world.spells.foreverpriest : contingencyAt, isContingency;

    const client = holder.env.clientData;
    if (!holder.env.settings.forever || !isContingency(client, aura.spell.id))
        return false;
    const gives = contingencyAt(client, aura.spell.id, holder.state.values.health, holder.state.values.maxHealth,
        aura.amount[0]);
    if (i != 0 || gives[0] == 0)
        return true;
    loseAuraOf(holder.map, holder.map.unit(holder.state.guid), aura);
    auto by = holder.map.unit(aura.caster);
    auto from = by.kind == UnitKind.player && by.session !is null ? by.session : holder;
    from.classRules.castCustom(gives[0], holder.state.guid);
    from.classRules.castCustom(gives[1], holder.state.guid);
    return true;
}

/// Player `p` put down `spell`'s totem: Earthbound's root at the enemies near.
void foreverTotemDown(Character p, const(SpellInfo)* spell)
{
    import dmangos.world.spells.forevershaman : earthbound, earthboundRoot;

    if (p !is null && p.env.settings.forever && earthbound(p.env.clientData, p.state.auras.list, *spell))
        p.classRules.castCustom(p.env.clientData.foreverSpell(earthboundRoot), p.state.guid);
}

/// Player `p`'s `aura` landed: Improved Stormstrike's buff as Stormstrike does; a class mount's riding skill.
void foreverLanded(Character p, const Aura aura)
{
    import dmangos.world.spells.forevershaman : improvedStormstrikeBuff, stormstrikeBuffs;
    import dmangos.world.spells.foreverworld : ridingWithMount;

    foreach (riding; ridingWithMount(p.env.clientData, aura.spell.id))
        if (!p.state.knowsSpell(riding))
            p.spellbook.learnInWorld(riding);
    if (p.env.settings.forever && stormstrikeBuffs(p.env.clientData, p.state.auras.list, aura.spell.id,
            uniform(0, 100, p.map.random)))
        p.classRules.castCustom(p.env.clientData.foreverSpell(improvedStormstrikeBuff), p.state.guid);
}

/// A swing at player `p` had `outcome`: Improved Stormstrike's reset on a dodge or a parry.
void foreverDefended(Character p, MeleeHitOutcome outcome)
{
    import dmangos.world.spells.forevershaman : stormstrike, stormstrikeResets;

    if ((outcome == MeleeHitOutcome.dodge || outcome == MeleeHitOutcome.parry) && p.env.settings.forever
        && stormstrikeResets(p.env.clientData, p.state.auras.list, uniform(0, 100, p.map.random)))
        p.spells.cooldowns.clear(stormstrike);
}

/// `aura` on `target` ended, `dispelled` or run out: Bloom's heal by its druid, of a share of the druid's Spirit.
void foreverAuraEnded(Map map, UnitRef target, const Aura aura, bool dispelled)
{
    import dmangos.world.character.stats : Stat;
    import dmangos.world.spells.damage : spellHeal, SpellHeal;
    import dmangos.world.spells.foreverdruid : bloomPercent;

    if (map is null || !target || !target.alive)
        return;
    auto druid = cast(Character) map.find(aura.caster);
    if (druid is null || druid.state is null || !druid.state.alive || !druid.env.settings.forever)
        return;
    const percent = bloomPercent(druid.env.clientData, druid.state.auras.list, *aura.spell, dispelled);
    const heal = cast(int)(druid.state.stats.stats[Stat.spirit] * percent / 100);
    auto caster = Caster.of(druid);
    if (heal > 0)
        spellHeal(caster, aura.spell, target, heal, SpellHeal(plain: true));
}
