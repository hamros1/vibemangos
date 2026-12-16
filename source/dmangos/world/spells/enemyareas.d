/**
 * 3.3.5a's `SPELL_EFFECT_APPLY_AREA_AURA_ENEMY` (129): an aura its caster holds and its enemies within the effect's
 * radius have while they stay there (Totem of Wrath's 30708: "Increases the chance for enemies within $30708a1 yards
 * to be hit or critically hit by spells by $30708s1%", a boss's Frost Aura). A creature's (a totem's, a boss's): each
 * second, each enemy inside has it for two seconds more; one who left loses it when that runs out.
 */
module dmangos.world.spells.enemyareas;

import dmangos.world.spells.caster : Caster;
import dmangos.world.spells : SpellInfo;

/// The enemy area auras a creature holds, and when it gave them last.
struct EnemyAreas
{
    const(SpellInfo)*[] spells; ///
    int sinceMs;                ///

    /// It holds `spell`'s now (cast on it: `dmangos.world.spells.effects`).
    void hold(const(SpellInfo)* spell)
    {
        foreach (held; spells)
            if (held is spell)
                return;
        spells ~= spell;
    }

    /// Stop renewing the aura. Enemies lose their copies when the last renewal expires.
    void release(uint id)
    {
        import std.algorithm.mutation : remove;
        import std.algorithm.searching : countUntil;

        const index = spells.countUntil!(spell => spell.id == id);
        if (index >= 0)
            spells = spells.remove(index);
    }

    /// Each second: its enemies in reach have each aura (`dmangos.world.spells.persistentareas.refreshGroundAura`).
    void update(ref Caster caster, int diff)
    {
        import dmangos.world.combat.unit : UnitRef;
        import dmangos.world.spells.casting : radius;
        import dmangos.world.spells.ids : SpellEffect;
        import dmangos.world.spells.persistentareas : refreshGroundAura;

        enum everyMs = 1_000, heldMs = 2_000;
        sinceMs += diff;
        if (!spells.length || sinceMs < everyMs)
            return;
        sinceMs = 0;
        auto map = caster.map;
        foreach (spell; spells)
            foreach (i; 0 .. 3)
                if (spell.effect[i] == SpellEffect.applyAreaAuraEnemy)
                {
                    const reach = radius(*spell, i, caster.lore.clientData);
                    int[3] values;
                    foreach (j; 0 .. 3)
                        values[j] = spell.simpleValue(j);
                    void give(UnitRef unit)
                    {
                        if (unit && unit.alive && caster.hostileTo(unit)
                            && unit.position.distanceSq(caster.position) <= reach * reach)
                            refreshGroundAura(unit, spell, i, caster.guid, caster.level, heldMs, values);
                    }

                    foreach (creature; map.creaturesNear(caster.position, reach))
                        give(map.unitOf(creature));
                    foreach (unit; map.playersNear(caster.position, reach))
                        give(unit);
                }
    }
}
