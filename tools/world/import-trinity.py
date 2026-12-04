#!/usr/bin/env python3
"""Adds to one of our world databases what TrinityCore's 3.3.5 one has and it lacks: Northrend and what stands there
(docs/WORLD-DB-PROPOSAL.md, step G).

    tools/world/import-trinity.py SOURCE TARGET -- MARIADB [CONNECTION OPTIONS ...]

SOURCE is a TrinityCore 3.3.5 world database, only read. TARGET is ours, made from TBC-DB (import.py); a row it has
already is left as it is. So far: the kinds of creatures, game objects and items TARGET lacks, what those drop, sell and
teach, and the placements on the maps where TARGET has none, in the world's usual phase. Not yet: gossip, quests, AI,
paths, equipment, and the placements of other phases. What would point to one of those is 0. Loot and wares that have a
condition are left out (they would be for everyone), as are the loot modes past the first, which scripts turn on.

A loot list's number is TrinityCore's plus LOOT: the two databases number different lists alike.

A creature's health, armor and damage come out as numbers, with `expansion` -1 (no class stats): TrinityCore's damage
multiplies the attack power's part too (StatSystem.cpp, Creature::CalculateMinMaxDamage), which our multipliers do not.
"""
import importlib
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import schema  # noqa: E402

LOOT = 1000000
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


# Our loot source: TrinityCore's table, and the kind of condition on its rows (ConditionMgr.h, CONDITION_SOURCE_TYPE).
LISTS = {'creature': ('creature', 1), 'gameobject': ('gameobject', 4), 'item': ('item', 5), 'disenchant': ('disenchant', 2),
         'pickpocketing': ('pickpocketing', 8), 'skinning': ('skinning', 11), 'reference': ('reference', 10)}


def plain(name):
    return name.lower().replace('_', '')


def item_columns(db, source):
    """Our item columns with TrinityCore's of the same name."""
    theirs = {plain(r[0]): r[0] for r in db.run("SELECT column_name FROM information_schema.columns WHERE table_schema = "
                                                f"'{source}' AND table_name = 'item_template'")}
    columns = {}
    for c in next(t for t in schema.TABLES if t['name'] == 'item_def')['columns']:
        match = [theirs[plain(s)] for s in c['src'] if plain(s) in theirs]
        if match and c['name'] not in ('script_name', 'extra_flags'):
            columns[c['name']] = f't.`{match[0]}`'
    for i in range(1, 6):
        columns[f'spell_{i}'] = f'GREATEST(0, t.spellid_{i})'  # (-1: none)
    columns['disenchant_id'] = f'IF(t.DisenchantID > 0, t.DisenchantID + {LOOT}, 0)'
    return columns


def loot(db, source, target):
    """The loot lists the added kinds use, and the lists those refer to."""
    used = {
        'creature': f'SELECT lootid FROM {source}.creature_template WHERE entry IN (SELECT id FROM {target}.added_creature)',
        'pickpocketing': f'SELECT pickpocketloot FROM {source}.creature_template WHERE entry IN (SELECT id FROM {target}.added_creature)',
        'skinning': f'SELECT skinloot FROM {source}.creature_template WHERE entry IN (SELECT id FROM {target}.added_creature)',
        'gameobject': f'SELECT Data1 FROM {source}.gameobject_template WHERE type IN (3, 25) AND entry IN (SELECT id FROM {target}.added_gameobject)',
        'item': f'SELECT id FROM {target}.added_item',
        'disenchant': f'SELECT DisenchantID FROM {source}.item_template WHERE entry IN (SELECT id FROM {target}.added_item)',
        'reference': f'SELECT Entry FROM {source}.reference_loot_template',
    }
    for ours, (theirs, condition) in LISTS.items():
        rows = f'{source}.{theirs}_loot_template t'
        free = (f'NOT EXISTS (SELECT 1 FROM {source}.conditions c WHERE c.SourceTypeOrReferenceId = {condition} '
                'AND c.SourceGroup = t.Entry AND c.SourceEntry = t.Item)')
        where = (f't.Entry IN ({used[ours]}) AND t.LootMode & 1 AND {free} '
                 f'AND (t.Reference > 0 OR t.Item IN (SELECT id FROM {target}.item_def))')
        add(db, source, target, 'loot', {
            'source': f"'{ours}'", 'loot_id': 't.Entry' if ours == 'item' else f't.Entry + {LOOT}', 'item_id': 't.Item',
            'chance_percent': 'IF(t.QuestRequired, -t.Chance, t.Chance)', 'group_id': 't.GroupId',
            'min_count_or_reference': f'IF(t.Reference > 0, -(t.Reference + {LOOT}), t.MinCount)',
            'max_count': 't.MaxCount'}, rows, where, f'loot of {ours}')
        left = db.value(f'SELECT COUNT(*) FROM {rows} WHERE t.Entry IN ({used[ours]}) AND NOT ({where})')
        print(f'loot of {ours}: {left} rows left out (a condition, another mode, or no such item)')
    # A kind with no list of its own here must not show another database's list of that number.
    for column, theirs, ours in (('loot_id', 'lootid', 'creature'), ('pickpocket_loot_id', 'pickpocketloot', 'pickpocketing'),
                                 ('skinning_loot_id', 'skinloot', 'skinning')):
        db.run(f'UPDATE {target}.creature_def d JOIN {source}.creature_template t ON t.entry = d.id '
               f'SET d.{column} = t.{theirs} + {LOOT} WHERE d.id IN (SELECT id FROM {target}.added_creature) '
               f"AND t.{theirs} > 0 AND t.{theirs} + {LOOT} IN (SELECT loot_id FROM {target}.loot WHERE source = '{ours}')")
    db.run(f"UPDATE {target}.gameobject_def d SET d.data_1 = IF(d.data_1 + {LOOT} IN (SELECT loot_id FROM {target}.loot "
           f"WHERE source = 'gameobject'), d.data_1 + {LOOT}, 0) WHERE d.type IN (3, 25) AND d.data_1 > 0 "
           f'AND d.id IN (SELECT id FROM {target}.added_gameobject)')
    db.run(f"UPDATE {target}.item_def SET disenchant_id = 0 WHERE id IN (SELECT id FROM {target}.added_item) AND disenchant_id "
           f"NOT IN (SELECT loot_id FROM {target}.loot WHERE source = 'disenchant')")
    broken = db.value(f"SELECT COUNT(*) FROM {target}.loot l WHERE l.min_count_or_reference < 0 AND l.loot_id >= {LOOT} AND "
                      f"-l.min_count_or_reference NOT IN (SELECT loot_id FROM {target}.loot WHERE source = 'reference')")
    print(f'{broken} loot rows refer to a list left out whole: dropped')
    db.run(f"DELETE l FROM {target}.loot l LEFT JOIN (SELECT DISTINCT loot_id FROM {target}.loot WHERE source = 'reference') r "
           f'ON r.loot_id = -l.min_count_or_reference WHERE l.min_count_or_reference < -{LOOT} AND r.loot_id IS NULL', target)


def trade(db, source, target):
    """What the added creatures sell and teach."""
    free = ('NOT EXISTS (SELECT 1 FROM {source}.conditions c WHERE c.SourceTypeOrReferenceId = 23 '
            'AND c.SourceGroup = t.entry AND c.SourceEntry = t.item)').format(source=source)
    sold = f't.entry IN (SELECT id FROM {target}.added_creature)'
    add(db, source, target, 'vendor_item', {
        'creature_def_id': 't.entry', 'item_id': 't.item', 'max_count': 't.maxcount', 'restock_seconds': 't.incrtime',
        'slot': 'ROW_NUMBER() OVER (PARTITION BY t.entry ORDER BY t.slot, t.item) - 1', 'extended_cost': 't.ExtendedCost'},
        f'(SELECT entry, MIN(slot) slot, item, MAX(maxcount) maxcount, MAX(incrtime) incrtime, MIN(ExtendedCost) ExtendedCost '
        f'FROM {source}.npc_vendor GROUP BY entry, item) t', f'{sold} AND {free} AND t.item IN (SELECT id FROM {target}.item_def)')
    left = db.value(f'SELECT COUNT(*) FROM {source}.npc_vendor t WHERE {sold}')
    have = db.value(f'SELECT COUNT(*) FROM {target}.vendor_item WHERE creature_def_id IN (SELECT id FROM {target}.added_creature)')
    print(f'vendor_item: {int(left) - int(have)} rows left out (a condition, a shared list, a second price, or no such item)')
    add(db, source, target, 'trainer_spell', {
        'creature_def_id': 'c.CreatureId', 'spell_id': 't.SpellId', 'cost_copper': 't.MoneyCost',
        'required_skill': 't.ReqSkillLine', 'required_skill_value': 't.ReqSkillRank', 'required_level': 't.ReqLevel',
        'required_ability_1': 't.ReqAbility1', 'required_ability_2': 't.ReqAbility2', 'required_ability_3': 't.ReqAbility3'},
        f'{source}.trainer_spell t JOIN {source}.creature_default_trainer c ON c.TrainerId = t.TrainerId',
        f'c.CreatureId IN (SELECT id FROM {target}.added_creature)')
    # TrinityCore's types (Trainer.h): 0 class, 1 mount, 2 tradeskill, 3 pet, as ours; a class or pet trainer's
    # requirement is a class, a mount's a race, a tradeskill's a spell.
    db.run(f'UPDATE {target}.creature_def d JOIN {source}.creature_default_trainer c ON c.CreatureId = d.id '
           f'JOIN {source}.trainer t ON t.Id = c.TrainerId SET d.trainer_type = t.Type, '
           'd.trainer_class = IF(t.Type IN (0, 3), t.Requirement, 0), d.trainer_race = IF(t.Type = 1, t.Requirement, 0), '
           'd.trainer_spell = IF(t.Type = 2, t.Requirement, 0) '
           f'WHERE d.id IN (SELECT id FROM {target}.added_creature)')


def add(db, source, target, table, columns, rows, where, label=None):
    values = ', '.join(columns.values()).replace('{source}', source)
    before = int(db.value(f'SELECT COUNT(*) FROM {target}.{table}'))
    db.run(f"INSERT INTO {target}.{table} ({', '.join(f'`{c}`' for c in columns)}) SELECT {values} FROM {rows} WHERE {where}")
    added = int(db.value(f'SELECT COUNT(*) FROM {target}.{table}')) - before
    print(f'{label or table}: {added} added')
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
    for kind, theirs, ours in (('creature', 'creature_template', 'creature_def'),
                               ('gameobject', 'gameobject_template', 'gameobject_def'), ('item', 'item_template', 'item_def')):
        db.run(f'DROP TABLE IF EXISTS {target}.added_{kind}')
        db.run(f'CREATE TABLE {target}.added_{kind} (id int unsigned PRIMARY KEY) SELECT t.entry AS id FROM {source}.{theirs} t '
               f'LEFT JOIN {target}.{ours} d ON d.id = t.entry WHERE d.id IS NULL')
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
    add(db, source, target, 'item_def', item_columns(db, source), f'{source}.item_template t',
        f't.entry IN (SELECT id FROM {target}.added_item)')
    loot(db, source, target)
    trade(db, source, target)
    for kind in ('creature', 'gameobject', 'item'):
        db.run(f'DROP TABLE {target}.added_{kind}')
    for kind in ('creature', 'gameobject'):
        other = db.value(f'SELECT COUNT(*) FROM {source}.{kind} WHERE NOT phaseMask & 1 AND map IN ({where[kind] or -1})')
        print(f'{kind}: {other} placements of other phases left out')


if __name__ == '__main__':
    main()
