/**
 * 3.3.5a's spells that come with another (`spell_link`; TrinityCore 3.3.5's `spell_linked_spell`): the tanks' stances
 * with their passive threat, Shadowflame with its burn, Jeeves's farewell. Each spell has its own
 * (`SpellInfo.links`), done as it is cast, as it hits, and as its aura comes and goes.
 */
module dmangos.world.spells.spelllinks;

import dmangos.log;
import dmangos.mysql : DatabaseException, MySqlConnection;
import dmangos.world.character : Character;
import dmangos.world.combat.unit : UnitKind, UnitRef;
import dmangos.world.spells : SpellData, SpellInfo;
import dmangos.world.spells.auras : Aura;

/// When a spell's link is done (`spell_link.happens`).
enum LinkWhen : ubyte
{
    casting = 1, /// as the spell is cast: by its caster, at its target
    hit,         /// on each unit it hits: by that unit, on itself; one aimed at an enemy by the spell's caster, at it
    aura,        /// with its aura: on who has it, for as long as it has it
    ended,       /// as its aura ends: by who had it, on itself, if alive
}

/// One link: `spell` is cast, or its aura taken away (`removes`).
struct SpellLink
{
    LinkWhen when;
    bool removes;
    uint spell;
}

/// The world database's links, each to its spell.
package(dmangos.world) void loadLinks(SpellData data, MySqlConnection world)
{
    enum noSuchTable = 1146; // (a world database from before it)
    uint count;
    try
        foreach (row; world.query!"SELECT spell_id, happens, removes, linked_spell_id FROM spell_link"())
        {
            const when = row.get!uint(1), linked = row.get!uint(3);
            auto spell = data.byId.edit(row.get!uint(0));
            if (spell is null || data.spell(linked) is null || when < LinkWhen.min || when > LinkWhen.max)
            {
                warning!"spell %s's link to %s: no such spell"(row.get!uint(0), linked);
                continue;
            }
            spell.links ~= SpellLink(cast(LinkWhen) when, row.get!uint(2) != 0, linked);
            ++count;
        }
    catch (DatabaseException e)
        if (e.code != noSuchTable)
            throw e;
    info!"loaded %s spell links"(count);
}

/// `caster` cast `spell` at `target` (a unit's guid, or 0).
void linkedCasts(UnitRef caster, const(SpellInfo)* spell, ulong target)
{
    foreach (ref link; spell.links)
        if (link.when == LinkWhen.casting)
        {
            if (link.removes)
                caster.auraRemovedBy(link.spell);
            else
                castFrom(caster, link.spell, target);
        }
}

/// `caster`'s `spell`, cast at `target` (or 0), hit those of `hit`.
void linkedLandings(Character caster, const(SpellInfo)* spell, const(ulong)[] hit, ulong target)
{
    foreach (guid; hit)
        if (auto unit = caster.map.unit(guid))
            linkedHits(caster.env.worldData.spells, caster.unit, unit, spell);
    linkedCasts(caster.unit, spell, target);
}

/// `caster`'s `spell` hit `unit`.
void linkedHits(SpellData spells, UnitRef caster, UnitRef unit, const(SpellInfo)* spell)
{
    import dmangos.world.spells.ids : ImplicitTarget;

    foreach (ref link; spell.links)
        if (link.when == LinkWhen.hit)
        {
            const linked = spells.spell(link.spell);
            if (!link.removes && linked !is null && linked.implicitTargetA[0] == ImplicitTarget.enemy)
                castFrom(caster, link.spell, unit.combatGuid);
            else
                onItself(unit, link);
        }
}

/// `aura` came on `holder`, or grew by a stack.
void linkedAuras(UnitRef holder, const Aura aura)
{
    foreach (ref link; aura.spell.links)
        if (link.when == LinkWhen.aura && holder.alive)
            castFrom(holder, link.spell, 0);
}

/// `aura` went from `holder`.
void linkedEnds(UnitRef holder, const Aura aura)
{
    foreach (ref link; aura.spell.links)
        if (link.when == LinkWhen.aura)
            holder.auraRemovedBy(link.spell, holder.combatGuid);
        else if (link.when == LinkWhen.ended)
            onItself(holder, link);
}

private void onItself(UnitRef unit, const ref SpellLink link)
{
    if (link.removes)
        unit.auraRemovedBy(link.spell);
    else if (unit.alive)
        castFrom(unit, link.spell, 0);
}

/// `caster` casts `spell` at `target`, or on itself (0: a harmful one too), triggered.
private void castFrom(UnitRef caster, uint spell, ulong target)
{
    import std.typecons : Yes;

    const self = !target || target == caster.combatGuid;
    final switch (caster.kind)
    {
    case UnitKind.none:
        return;
    case UnitKind.player:
        if (!inFormFor(caster, spell))
            return;
        if (self)
            caster.session.spells.castForcedOnSelf(spell);
        else
            caster.session.spells.castTriggeredAt(spell, target);
        return;
    case UnitKind.creature:
        if (caster.creature.ai !is null)
            caster.creature.ai.castFor(spell, self ? caster.combatGuid : target, Yes.triggered);
        return;
    }
}

/// Whether player `who` is in a form `spell` asks (Faerie Fire's blow: a bear's), if it asks one.
private bool inFormFor(UnitRef who, uint spell)
{
    import dmangos.world.objects.updatefields : shapeshiftFormByte, shapeshiftFormField;

    const info = who.session.env.worldData.spells.spell(spell);
    if (info is null || !info.stances)
        return info !is null;
    const form = who.fields.getByte!(shapeshiftFormField)(shapeshiftFormByte);
    return form && (info.stances & 1u << (form - 1));
}
