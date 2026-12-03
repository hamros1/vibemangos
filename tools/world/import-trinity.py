#!/usr/bin/env python3
"""Adds to one of our world databases what TrinityCore's 3.3.5 one has and it lacks: Northrend and what stands there
(docs/WORLD-DB-PROPOSAL.md, step G).

    tools/world/import-trinity.py SOURCE TARGET -- MARIADB [CONNECTION OPTIONS ...]

SOURCE is a TrinityCore 3.3.5 world database, only read. TARGET is ours, made from TBC-DB (import.py); a row it has
already is left as it is. So far: the kinds of creatures and game objects TARGET lacks, and their placements on the
maps where TARGET has none, in the world's usual phase. Not yet: loot, gossip, vendors, trainers, quests, items, AI,
paths, equipment, and the placements of other phases. What would point to one of those is 0.

A creature's health, armor and damage come out as numbers, with `expansion` -1 (no class stats): TrinityCore's damage
multiplies the attack power's part too (StatSystem.cpp, Creature::CalculateMinMaxDamage), which our multipliers do not.
"""
import importlib
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

FIRST = 9200000  # the placements' numbers: past CMaNGOS's (9,000,000 and some), before a game master's (10,000,000)


def stat(which, side):
    """A class stat of a creature's lowest or highest level: by its expansion where there is one."""
    s = f's{side}'
    if which == 'health':
        return f'ELT(t.exp + 1, {s}.basehp0, {s}.basehp1, {s}.basehp2)'
    return f'ELT(t.exp + 1, {s}.damage_base, {s}.damage_exp1, {s}.damage_exp2)'


def damage(side, factor, power, variance, time):
    """What our `selectLevel` must be given for TrinityCore's hit: the rest it adds itself, power x time / 14."""
    s, seconds = f's{side}', f't.{time} / 1000'
    hit = f'({stat("damage", side)} * {factor} + {s}.{power} / 14 * t.{variance}) * t.DamageModifier * {seconds}'
    return f'GREATEST(0, ROUND({hit} - slow.{power} * {seconds} / 14))'


CREATURE = {
    'id': 't.entry', 'name': 't.name', 'subname': "IFNULL(t.subname, '')", 'min_level': 't.minlevel',
    'max_level': 't.maxlevel', 'display_id_1': 't.modelid1', 'display_id_2': 't.modelid2',
    'display_id_3': 't.modelid3', 'display_id_4': 't.modelid4', 'faction': 't.faction', 'scale': 't.scale',
    'family': 't.family', 'creature_type': 't.type',
    'inhabit_type': 'IF(IFNULL(m.Ground, 1) > 0, 1, 0) | IF(IFNULL(m.Swim, 1) > 0, 2, 0) | IF(IFNULL(m.Flight, 0) > 0, 4, 0)',
    'regenerate_stats': 'IF(t.RegenHealth, 14, 12)', 'racial_leader': 't.RacialLeader', 'npc_flags': 't.npcflag',
    'unit_flags': 't.unit_flags', 'dynamic_flags': 't.dynamicflags', 'creature_type_flags': 't.type_flags',
    'speed_walk': 't.speed_walk', 'speed_run': 't.speed_run', 'detection': '18', 'pursuit': '15000',
    'class': 't.unit_class', 'rank': 't.`rank`', 'expansion': '-1',
    'health_multiplier': '-1', 'power_multiplier': '-1', 'damage_multiplier': '1', 'armor_multiplier': '-1',
    'experience_multiplier': 't.ExperienceModifier',
    'min_level_health': f'GREATEST(1, ROUND({stat("health", "low")} * t.HealthModifier))',
    'max_level_health': f'GREATEST(1, ROUND({stat("health", "high")} * t.HealthModifier))',
    'min_level_mana': 'ROUND(slow.basemana * t.ManaModifier)', 'max_level_mana': 'ROUND(shigh.basemana * t.ManaModifier)',
    'min_melee_damage': damage('low', '1', 'attackpower', 'BaseVariance', 'BaseAttackTime'),
    'max_melee_damage': damage('high', '1.5', 'attackpower', 'BaseVariance', 'BaseAttackTime'),
    'min_ranged_damage': damage('low', '1', 'rangedattackpower', 'RangeVariance', 'RangeAttackTime'),
    'max_ranged_damage': damage('high', '1.5', 'rangedattackpower', 'RangeVariance', 'RangeAttackTime'),
    'armor': 'ROUND(shigh.basearmor * t.ArmorModifier)', 'melee_attack_power': 'slow.attackpower',
    'ranged_attack_power': 'slow.rangedattackpower', 'melee_attack_time_ms': 't.BaseAttackTime',
    'ranged_attack_time_ms': 't.RangeAttackTime', 'damage_school': 't.dmgschool', 'loot_min_copper': 't.mingold',
    'loot_max_copper': 't.maxgold', 'mechanic_immune_mask': 't.mechanic_immune_mask',
    'school_immune_mask': 't.spell_school_immune_mask', 'movement_type': 'IF(t.MovementType = 1, 1, 0)',
    **{f'resistance_{name}': f'IFNULL((SELECT r.Resistance FROM {{source}}.creature_template_resistance r '
       f'WHERE r.CreatureID = t.entry AND r.School = {school}), 0)'
       for school, name in enumerate(('holy', 'fire', 'nature', 'frost', 'shadow', 'arcane'), 1)},
}
OBJECT = {'id': 't.entry', 'type': 't.type', 'display_id': 't.displayId', 'name': 't.name',
          'faction': 'IFNULL(a.faction, 0)', 'flags': 'IFNULL(a.flags, 0)', 'size': 't.size',
          **{f'data_{i}': f't.Data{i}' for i in range(24)}}
PLACED = {'def_id': 't.id', 'map': 't.map', 'spawn_mask': 't.spawnMask', 'x': 't.position_x', 'y': 't.position_y',
          'z': 't.position_z', 'orientation': 't.orientation', 'respawn_min_seconds': 'ABS(t.spawntimesecs)',
          'respawn_max_seconds': 'ABS(t.spawntimesecs)'}


def add(db, source, target, table, columns, rows, where):
    values = ', '.join(columns.values()).replace('{source}', source)
    before = int(db.value(f'SELECT COUNT(*) FROM {target}.{table}'))
    db.run(f"INSERT INTO {target}.{table} ({', '.join(f'`{c}`' for c in columns)}) SELECT {values} FROM {rows} WHERE {where}")
    added = int(db.value(f'SELECT COUNT(*) FROM {target}.{table}')) - before
    print(f'{table}: {added} added')
    return added


def main():
    if len(sys.argv) < 5 or sys.argv[3] != '--':
        sys.exit(__doc__)
    source, target, client = sys.argv[1], sys.argv[2], sys.argv[4:]
    db = importlib.import_module('import').Db(client)
    if db.value(f'SELECT COUNT(*) FROM {target}.creature_spawn WHERE id BETWEEN {FIRST} AND 9999999') != '0':
        sys.exit(f'FAIL: {target} has TrinityCore\'s placements already')
    where = {}
    for kind, theirs in (('creature', 'creature'), ('gameobject', 'gameobject')):  # (the maps, before any are added)
        maps = db.run(f'SELECT DISTINCT map FROM {source}.{theirs} WHERE map NOT IN '
                      f'(SELECT map FROM {target}.{kind}_spawn)')
        where[kind] = ', '.join(m[0] for m in maps)
    lacking = int(db.value(f'SELECT COUNT(*) FROM {source}.creature_template t LEFT JOIN {target}.creature_def d '
                           'ON d.id = t.entry WHERE d.id IS NULL'))
    added = add(db, source, target, 'creature_def', CREATURE,
                   f'{source}.creature_template t '
                   f'JOIN {source}.creature_classlevelstats slow ON slow.level = t.minlevel AND slow.class = t.unit_class '
                   f'JOIN {source}.creature_classlevelstats shigh ON shigh.level = t.maxlevel AND shigh.class = t.unit_class '
                   f'LEFT JOIN {source}.creature_template_movement m ON m.CreatureId = t.entry '
                   f'LEFT JOIN {target}.creature_def d ON d.id = t.entry', 'd.id IS NULL')
    if added != lacking:
        sys.exit(f'FAIL: {lacking - added} creature kinds have no class stats of their level')
    add(db, source, target, 'gameobject_def', OBJECT,
        f'{source}.gameobject_template t LEFT JOIN {source}.gameobject_template_addon a ON a.entry = t.entry '
        f'LEFT JOIN {target}.gameobject_def d ON d.id = t.entry', 'd.id IS NULL')
    number = f'{FIRST} + ROW_NUMBER() OVER (ORDER BY t.guid)'
    usual = 't.phaseMask & 1 AND t.map IN ({}) AND t.id IN (SELECT id FROM {}.{}_def)'
    if where['creature']:
        add(db, source, target, 'creature_spawn',
            {'id': number, **PLACED, 'wander_distance': 't.wander_distance',
             'movement_type': 'IF(t.MovementType = 1 AND t.wander_distance > 0, 1, 0)'},
            f'{source}.creature t', usual.format(where['creature'], target, 'creature'))
    if where['gameobject']:
        add(db, source, target, 'gameobject_spawn',
            {'id': number, **PLACED, **{f'rotation_{i}': f't.rotation{i}' for i in range(4)}},
            f'{source}.gameobject t', usual.format(where['gameobject'], target, 'gameobject'))
    for kind in ('creature', 'gameobject'):
        other = db.value(f'SELECT COUNT(*) FROM {source}.{kind} WHERE NOT phaseMask & 1 AND map IN ({where[kind] or -1})')
        print(f'{kind}: {other} placements of other phases left out')


if __name__ == '__main__':
    main()
