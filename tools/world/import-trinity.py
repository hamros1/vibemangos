#!/usr/bin/env python3
"""Adds to one of our world databases what TrinityCore's 3.3.5 one has and it lacks: Northrend and what stands there
(docs/WORLD-DB-PROPOSAL.md, step G).

    tools/world/import-trinity.py SOURCE TARGET [CMANGOS] -- MARIADB [CONNECTION OPTIONS ...]
    tools/world/import-trinity.py --behavior-only [--dry-run] TBCDB SOURCE TARGET -- MARIADB ...  (see behavior_only)
    tools/world/import-trinity.py --travel-only SOURCE TARGET -- MARIADB ...  (see travel)
    tools/world/import-trinity.py --fill-only SOURCE TARGET -- MARIADB ...  (see fill_only)

SOURCE is a TrinityCore 3.3.5 world database, only read. TARGET is ours, made from TBC-DB (import.py). CMANGOS is a
CMaNGOS 3.3.5a world database, only read: what of ours it has too stays where TrinityCore places none, which can be
because its code makes them (see match_spawns). Without it those go, and are listed. In a creature
kind, item or quest it has already, TrinityCore's values win but not what points elsewhere (KEPT); other rows it has
are left as they are. So far: the kinds of creatures, game objects and items TARGET lacks, what those drop, sell and
teach, the quests it lacks, and the placements on the maps where TARGET has none, in every phase (each with its phases),
the conversations and spells of the creatures it lacks, and the tables of
player levels (replaced whole: 3.3.5a's go to 80). Their paths and weapons too. Not yet: the rest of their AI, and the auras that put players in other phases. What would point to one of those is 0. Loot, wares and quests that have a
condition are left out (they would be for everyone), as are the loot modes past the first, which scripts turn on.

A loot list's number is TrinityCore's plus LOOT: the two databases number different lists alike.

A creature's health, armor and damage come out as numbers, with `expansion` -1 (no class stats): TrinityCore's damage
multiplies the attack power's part too (StatSystem.cpp, Creature::CalculateMinMaxDamage), which our multipliers do not.
"""
import glob
import importlib
import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import schema  # noqa: E402

LOOT = 1000000
POOL = 300000  # a take-turns group's number: TrinityCore's plus this (ours go to 49,707, TrinityCore's to 202,482)
EQUIPMENT = 3000000  # a creature kind's weapons: its id plus this (CMaNGOS's go to 2,325,701)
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


# The ExtraFlags column mostly uses CMaNGOS's layout. Trinity's 0x80000 is a different flag there.
TAUNT_DIMINISHES = 0x40000000

CREATURE = {
    'id': 't.entry', 'name': 't.name', 'subname': "IFNULL(t.subname, '')", 'min_level': 't.minlevel',
    'max_level': 't.maxlevel', 'display_id_1': 't.modelid1', 'display_id_2': 't.modelid2',
    'display_id_3': 't.modelid3', 'display_id_4': 't.modelid4', 'faction': 't.faction', 'scale': 't.scale',
    'family': 't.family', 'creature_type': 't.type',
    'inhabit_type': 'IF(IFNULL(m.Ground, 1) > 0, 1, 0) | IF(IFNULL(m.Swim, 1) > 0, 2, 0) | IF(IFNULL(m.Flight, 0) > 0, 4, 0)',
    'regenerate_stats': 'IF(t.RegenHealth, 14, 12)', 'racial_leader': 't.RacialLeader', 'npc_flags': 't.npcflag',
    'extra_flags': f'IF(t.flags_extra & 0x80000, {TAUNT_DIMINISHES}, 0)',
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
    'kill_credit_1': 't.KillCredit1', 'kill_credit_2': 't.KillCredit2', 'vehicle_id': 't.VehicleId',
    **{f'resistance_{name}': f'IFNULL((SELECT r.Resistance FROM {{source}}.creature_template_resistance r '
       f'WHERE r.CreatureID = t.entry AND r.School = {school}), 0)'
       for school, name in enumerate(('holy', 'fire', 'nature', 'frost', 'shadow', 'arcane'), 1)},
}
OBJECT = {'id': 't.entry', 'type': 't.type', 'display_id': 't.displayId', 'name': 't.name',
          'faction': 'IFNULL(a.faction, 0)', 'flags': 'IFNULL(a.flags, 0)', 'size': 't.size',
          **{f'data_{i}': f't.Data{i}' for i in range(24)}}
PLACED = {'def_id': 't.id', 'map': 't.map', 'spawn_mask': 't.spawnMask', 'x': 't.position_x', 'y': 't.position_y',
          'z': 't.position_z', 'orientation': 't.orientation', 'respawn_min_seconds': 'ABS(t.spawntimesecs)',
          'respawn_max_seconds': 'ABS(t.spawntimesecs)', 'phase_mask': 't.phaseMask'}


# Our loot source: TrinityCore's table, and the kind of condition on its rows (ConditionMgr.h, CONDITION_SOURCE_TYPE).
LISTS = {'creature': ('creature', 1), 'gameobject': ('gameobject', 4), 'item': ('item', 5), 'disenchant': ('disenchant', 2),
         'pickpocketing': ('pickpocketing', 8), 'skinning': ('skinning', 11), 'reference': ('reference', 10),
         'prospecting': ('prospecting', 9), 'milling': ('milling', 7), 'spell': ('spell', 12), 'fishing': ('fishing', 3)}
# The lists numbered by an item's (or a spell's, or a fishing zone's) own number, not past LOOT.
# TrinityCore's spell groups, numbered past ours (TBC-DB's are 1 to 24).
SPELL_GROUP = 10000
OWN_NUMBERS = ('item', 'prospecting', 'milling', 'spell', 'fishing')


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
    columns['random_property'] = 'GREATEST(0, t.RandomProperty)'  # (two items have -1: none)
    return columns


def old_items(db, source, target):
    """The items TARGET has already (TBC-DB's, of 2.4.3) as they are on 3.3.5a: TrinityCore's values for each (3.0's
    spell power and attack power as stats, where 2.4.3's gave them by equip spells; new levels, prices, flags). Our
    script and extra flags stay, and the disenchanting list: TBC-DB's lists are the ones TARGET has for them."""
    columns = {c: e for c, e in item_columns(db, source).items() if c not in ('id', 'disenchant_id')}
    sets = ', '.join(f'd.`{c}` = {e}' for c, e in columns.items())
    db.run(f'UPDATE {target}.item_def d JOIN {source}.item_template t ON t.entry = d.id SET {sets} '
           f'WHERE d.id NOT IN (SELECT id FROM {target}.added_item)')
    print(f'item_def: {db.value(f"SELECT COUNT(*) FROM {target}.item_def d JOIN {source}.item_template t ON t.entry = d.id")} '
          'items, those TBC-DB had too as TrinityCore has them')


def add_loot(db, source, target, ours, used, label=None):
    """TrinityCore's loot lists of kind `ours` (a key of LISTS) numbered in `used` (a query), as ours: numbered past
    LOOT (an item's, its own number), a row's condition ours (`conditions`); no row of a condition ours have no like
    of, of another mode, or of an item the database lacks."""
    theirs, condition = LISTS[ours]
    join, free = conditioned(condition, 'Entry', 'Item')
    rows = f'{source}.{theirs}_loot_template t' + join.format(target=target)
    where = (f't.Entry IN ({used}) AND t.LootMode & 1 AND {free} '
             f'AND (t.Reference > 0 OR t.Item IN (SELECT id FROM {target}.item_def))')
    add(db, source, target, 'loot', {
        'source': f"'{ours}'", 'loot_id': 't.Entry' if ours in OWN_NUMBERS else f't.Entry + {LOOT}', 'item_id': 't.Item',
        'condition_id': 'IFNULL(k.condition_id, 0)',
        'chance_percent': 'IF(t.QuestRequired, -t.Chance, t.Chance)', 'group_id': 't.GroupId',
        'min_count_or_reference': f'IF(t.Reference > 0, -(t.Reference + {LOOT}), t.MinCount)',
        'max_count': 't.MaxCount'}, rows, where, label or f'loot of {ours}')
    left = db.value(f'SELECT COUNT(*) FROM {rows} WHERE t.Entry IN ({used}) AND NOT ({where})')
    print(f'{label or "loot of " + ours}: {left} rows left out (a condition, another mode, or no such item)')


# A creature's loot, pickpocketing and skinning lists: our column, TrinityCore's, the kind (LISTS)
CREATURE_LOOT = (('loot_id', 'lootid', 'creature'), ('pickpocket_loot_id', 'pickpocketloot', 'pickpocketing'),
                 ('skinning_loot_id', 'skinloot', 'skinning'))


def use_creature_loot(db, source, target, creatures):
    """The `creatures` (a query) take TrinityCore's lists where TARGET has them; a kind with no list of its own here
    must not show another database's list of that number."""
    for column, theirs, ours in CREATURE_LOOT:
        db.run(f'UPDATE {target}.creature_def d JOIN {source}.creature_template t ON t.entry = d.id '
               f'SET d.{column} = t.{theirs} + {LOOT} WHERE d.id IN ({creatures}) '
               f"AND t.{theirs} > 0 AND t.{theirs} + {LOOT} IN (SELECT loot_id FROM {target}.loot WHERE source = '{ours}')")


def old_loot(db, source, target):
    """The creatures TARGET has already (TBC-DB's) drop, are pickpocketed and skinned as TrinityCore's are on 3.3.5a,
    and its chests, herbs and veins hold what TrinityCore's do: its lists for them (and the lists those refer to:
    `loot` brings every reference list) in place of TBC-DB's, where TrinityCore has one. TBC-DB's lists stay, unused
    by them."""
    old = (f'SELECT id FROM {target}.creature_def WHERE id IN (SELECT entry FROM {source}.creature_template) '
           f'AND id NOT IN (SELECT id FROM {target}.added_creature)')
    for _, theirs, ours in CREATURE_LOOT:
        used = (f'SELECT {theirs} FROM {source}.creature_template WHERE entry IN ({old}) AND {theirs} + {LOOT} NOT IN '
                f"(SELECT loot_id FROM {target}.loot WHERE source = '{ours}')")
        add_loot(db, source, target, ours, used, f'loot of {ours} (old creatures)')
    # Chests, herbs, veins (types 3 and 25): their list (Data1) where TrinityCore's kind has one.
    things = (f'SELECT id FROM {target}.gameobject_def WHERE type IN (3, 25) AND id IN (SELECT entry FROM '
              f'{source}.gameobject_template WHERE type IN (3, 25) AND Data1 > 0) AND id NOT IN (SELECT id FROM {target}.added_gameobject)')
    used = (f'SELECT Data1 FROM {source}.gameobject_template WHERE entry IN ({things}) AND Data1 + {LOOT} NOT IN '
            f"(SELECT loot_id FROM {target}.loot WHERE source = 'gameobject')")
    add_loot(db, source, target, 'gameobject', used, 'loot of gameobject (old ones)')
    drop_broken_references(db, target)
    use_creature_loot(db, source, target, old)
    db.run(f'UPDATE {target}.gameobject_def d JOIN {source}.gameobject_template t ON t.entry = d.id SET d.data_1 = t.Data1 + {LOOT} '
           f'WHERE d.id IN ({things}) AND t.Data1 + {LOOT} IN (SELECT loot_id FROM {target}.loot WHERE source = \'gameobject\')')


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
        # 3.3.5a's: Northrend's ores (TBC-DB's lists kept), every herb's milling, the spells' own lists
        'prospecting': f"SELECT Entry FROM {source}.prospecting_loot_template WHERE Entry NOT IN "
                       f"(SELECT loot_id FROM {target}.loot WHERE source = 'prospecting')",
        'milling': f'SELECT Entry FROM {source}.milling_loot_template',
        'spell': f'SELECT Entry FROM {source}.spell_loot_template',
        # Northrend's waters (TBC-DB's zones kept)
        'fishing': f"SELECT Entry FROM {source}.fishing_loot_template WHERE Entry NOT IN "
                   f"(SELECT loot_id FROM {target}.loot WHERE source = 'fishing')",
    }
    for ours in LISTS:
        add_loot(db, source, target, ours, used[ours])
    use_creature_loot(db, source, target, f'SELECT id FROM {target}.added_creature')
    fishing_zones(db, source, target)
    db.run(f"UPDATE {target}.gameobject_def d SET d.data_1 = IF(d.data_1 + {LOOT} IN (SELECT loot_id FROM {target}.loot "
           f"WHERE source = 'gameobject'), d.data_1 + {LOOT}, 0) WHERE d.type IN (3, 25) AND d.data_1 > 0 "
           f'AND d.id IN (SELECT id FROM {target}.added_gameobject)')
    db.run(f"UPDATE {target}.item_def SET disenchant_id = 0 WHERE id IN (SELECT id FROM {target}.added_item) AND disenchant_id "
           f"NOT IN (SELECT loot_id FROM {target}.loot WHERE source = 'disenchant')")
    drop_broken_references(db, target)


def spell_groups(db, source, target):
    """3.0.2's buff and debuff categories (\"similar effects no longer stack\"): TrinityCore's `spell_group`, numbered
    past SPELL_GROUP beside TBC-DB's (food, seals, blessings and their kin, which TrinityCore keeps in code), with
    their rules (`spell_group_stack_rules`: 1 one a unit, 2 one a caster, 3 only the highest of the same effect
    counts, 4 only the highest) and the groups they hold (a negative spell)."""
    db.run(f'DELETE FROM {target}.spell_group_spell WHERE spell_group_id >= {SPELL_GROUP}')
    db.run(f'DELETE FROM {target}.spell_group WHERE id >= {SPELL_GROUP}')
    add(db, source, target, 'spell_group',
        {'id': f'g.id + {SPELL_GROUP}', 'rule': 'IFNULL(r.stack_rule, 0)', 'name': f"CONCAT('TrinityCore 3.3.5 ', g.id)"},
        f'(SELECT DISTINCT id FROM {source}.spell_group) g LEFT JOIN {source}.spell_group_stack_rules r '
        f'ON r.group_id = g.id', '1', 'spell groups')
    add(db, source, target, 'spell_group_spell',
        {'spell_group_id': f'g.id + {SPELL_GROUP}',
         'spell_id': f'IF(g.spell_id < 0, g.spell_id - {SPELL_GROUP}, g.spell_id)'},
        f'{source}.spell_group g', '1', 'spell group members')


def spell_procs(db, source, target):
    """What sets off 3.3.5a's own procs (its trinkets', talents' and enchantments' chances, rates and cooldowns, which
    no client file holds): TrinityCore's `spell_proc` rows for the spells TARGET has none for (its TBC-DB rows, kept,
    end below 3.0's ids). TrinityCore's one 96-bit family mask is put on each effect (ours: CMaNGOS's mask an effect,
    64 bits); a row that asks the third word is left out (the client's own proc data holds for it). A spell type of
    "no damage or heal" (4) is our `PROC_EX_EX_TRIGGER_ON_NO_DAMAGE`; a phase without "hit" (2), its cast or its finish,
    our `PROC_EX_CAST_END`. A negative id (every rank) is its first rank, as ours are. Not carried: its attributes
    (experience or honor asked, triggered casts, mana cost), charges and disabled effects."""
    mask = '(t.SpellFamilyMask0 | (t.SpellFamilyMask1 << 32))'
    add(db, source, target, 'spell_proc',
        {'spell_id': 'ABS(t.SpellId)', 'school_mask': 't.SchoolMask', 'spell_family_name': 't.SpellFamilyName',
         'spell_family_mask_0': mask, 'spell_family_mask_1': mask, 'spell_family_mask_2': mask,
         'proc_flags': 't.ProcFlags',
         'proc_ex': '(t.HitMask & 4095) | IF(t.SpellTypeMask & 4, 65536, 0)'
                    ' | IF(t.SpellPhaseMask <> 0 AND (t.SpellPhaseMask & 2) = 0, 524288, 0)',
         'ppm_rate': 't.ProcsPerMinute', 'custom_chance': 't.Chance', 'cooldown_ms': 't.Cooldown'},
        f'{source}.spell_proc t',
        f'ABS(t.SpellId) NOT IN (SELECT spell_id FROM {target}.spell_proc) AND t.SpellFamilyMask2 = 0',
        'spell procs (3.3.5a\'s own)')


def encounters(db, source, target):
    """What credits each of TrinityCore's dungeon encounters (DungeonEncounter.dbc) that TARGET has no row for: a
    creature's death (0) or a spell's cast (1), as ours."""
    add(db, source, target, 'instance_encounter',
        {'id': 't.entry', 'credit_type': 't.creditType', 'credit_entry': 't.creditEntry'},
        f'{source}.instance_encounters t', f't.entry NOT IN (SELECT id FROM {target}.instance_encounter)',
        'encounter credits')
    db.run(f'UPDATE {target}.instance_encounter e JOIN {source}.instance_encounters t ON t.entry = e.id '
           f'SET e.last_of_dungeon = t.lastEncounterDungeon WHERE e.last_of_dungeon <> t.lastEncounterDungeon')
    last = db.value(f'SELECT COUNT(*) FROM {target}.instance_encounter WHERE last_of_dungeon <> 0')
    print(f'encounters: {last} the last of a Dungeon Finder dungeon')


def fishing_zones(db, source, target):
    """The fishing skill each of TrinityCore's zones asks that TARGET has none for (Northrend's)."""
    add(db, source, target, 'fishing_zone_skill', {'zone_id': 't.entry', 'required_skill': 't.skill'},
        f'{source}.skill_fishing_base_level t',
        f't.entry NOT IN (SELECT zone_id FROM {target}.fishing_zone_skill)', 'fishing zones')


def drop_broken_references(db, target):
    """Our rows of TrinityCore's lists that refer to a list left out whole go."""
    broken = db.value(f"SELECT COUNT(*) FROM {target}.loot l WHERE l.min_count_or_reference < 0 AND l.loot_id >= {LOOT} AND "
                      f"-l.min_count_or_reference NOT IN (SELECT loot_id FROM {target}.loot WHERE source = 'reference')")
    print(f'{broken} loot rows refer to a list left out whole: dropped')
    db.run(f"DELETE l FROM {target}.loot l LEFT JOIN (SELECT DISTINCT loot_id FROM {target}.loot WHERE source = 'reference') r "
           f'ON r.loot_id = -l.min_count_or_reference WHERE l.min_count_or_reference < -{LOOT} AND r.loot_id IS NULL', target)


def quest_columns():
    """Our quest columns from TrinityCore's quest tables: q, a (addon), o (offer), r (request), d (details)."""
    columns = {
        'required_condition': 'IFNULL((SELECT k.condition_id FROM {target}.trinity_condition k WHERE k.source_type = 19 '
                              'AND k.source_entry = q.ID), 0)',
        'id': 'q.ID', 'method': 'q.QuestType', 'zone_or_sort': 'q.QuestSortID', 'min_level': 'q.MinLevel',
        'max_level': 'IF(IFNULL(a.MaxLevel, 0) > 0, a.MaxLevel, 255)', 'quest_level': 'q.QuestLevel', 'type': 'q.QuestInfoID',
        'required_classes': 'IFNULL(a.AllowableClasses, 0)', 'required_races': 'q.AllowableRaces',
        'required_skill': 'IFNULL(a.RequiredSkillID, 0)', 'required_skill_value': 'IFNULL(a.RequiredSkillPoints, 0)',
        'reputation_objective_faction': 'q.RequiredFactionId1', 'reputation_objective_value': 'q.RequiredFactionValue1',
        'required_min_reputation_faction': 'IFNULL(a.RequiredMinRepFaction, 0)',
        'required_min_reputation_value': 'IFNULL(a.RequiredMinRepValue, 0)',
        'required_max_reputation_faction': 'IFNULL(a.RequiredMaxRepFaction, 0)',
        'required_max_reputation_value': 'IFNULL(a.RequiredMaxRepValue, 0)', 'time_limit_seconds': 'q.TimeAllowed',
        'quest_flags': 'q.Flags',
        # TrinityCore's special flags (QuestDef.h): 1 repeatable, 2 explore or event, as ours; the rest are its own.
        'special_flags': 'IFNULL(a.SpecialFlags, 0) & 3', 'prev_quest_id': 'IFNULL(a.PrevQuestID, 0)',
        'next_quest_id': 'IFNULL(a.NextQuestID, 0)', 'exclusive_group': 'IFNULL(a.ExclusiveGroup, 0)',
        'next_quest_in_chain': 'q.RewardNextQuest', 'source_item_id': 'q.StartItem',
        'source_item_count': 'IF(q.StartItem > 0, GREATEST(1, IFNULL(a.ProvidedItemCount, 1)), 0)',
        'source_spell': 'IFNULL(a.SourceSpellID, 0)', 'title': 'q.LogTitle', 'details': 'q.QuestDescription',
        'objectives': 'q.LogDescription', 'offer_reward_text': 'o.RewardText', 'request_items_text': 'r.CompletionText',
        'end_text': 'q.AreaDescription', 'reward_or_required_copper': 'q.RewardMoney',
        'reward_money_max_level': 'q.RewardBonusMoney', 'reward_xp_difficulty': 'q.RewardXPDifficulty',
        'reward_spell': 'q.RewardDisplaySpell', 'reward_spell_cast': 'GREATEST(0, q.RewardSpell)',
        'reward_mail_template_id': 'IFNULL(a.RewardMailTemplateID, 0)',
        'reward_mail_delay_seconds': 'IFNULL(a.RewardMailDelay, 0)', 'char_title_id': 'q.RewardTitle',
        'point_map_id': 'q.POIContinent', 'point_x': 'q.POIx', 'point_y': 'q.POIy', 'point_option': 'q.POIPriority',
        'incomplete_emote': 'IFNULL(r.EmoteOnIncomplete, 0)', 'incomplete_emote_delay': 'IFNULL(r.EmoteOnIncompleteDelay, 0)',
        'complete_emote': 'IFNULL(r.EmoteOnComplete, 0)', 'complete_emote_delay': 'IFNULL(r.EmoteOnCompleteDelay, 0)',
        # Honor as that many honorable kills' worth at the player's level (TrinityCore's `RewardKillHonor`); its
        # group size.
        'reward_honorable_kills': 'ROUND(q.RewardKillHonor)', 'suggested_players': 'q.SuggestedGroupNum',
        'reward_talents': 'q.RewardTalents',
    }
    for i in range(1, 5):
        columns.update({
            f'objective_text_{i}': f'q.ObjectiveText{i}', f'required_item_id_{i}': f'q.RequiredItemId{i}',
            f'required_item_count_{i}': f'q.RequiredItemCount{i}', f'required_source_id_{i}': f'q.ItemDrop{i}',
            f'required_source_count_{i}': f'q.ItemDropQuantity{i}', f'required_npc_or_gameobject_{i}': f'q.RequiredNpcOrGo{i}',
            f'required_npc_or_gameobject_count_{i}': f'q.RequiredNpcOrGoCount{i}', f'reward_item_id_{i}': f'q.RewardItem{i}',
            f'reward_item_count_{i}': f'q.RewardAmount{i}', f'details_emote_{i}': f'IFNULL(d.Emote{i}, 0)',
            f'details_emote_delay_{i}': f'IFNULL(d.EmoteDelay{i}, 0)', f'offer_reward_emote_{i}': f'IFNULL(o.Emote{i}, 0)',
            f'offer_reward_emote_delay_{i}': f'IFNULL(o.EmoteDelay{i}, 0)'})
    for i in range(1, 6):
        # A number of its own, in hundredths, or else QuestFactionReward.dbc's amount of that number (3.3.5a).
        value = f'q.RewardFactionValue{i}'
        columns[f'reward_reputation_faction_{i}'] = f'q.RewardFactionID{i}'
        columns[f'reward_reputation_value_{i}'] = (
            f'IF(q.RewardFactionOverride{i} <> 0, q.RewardFactionOverride{i} DIV 100, '
            f'IFNULL(ELT(ABS({value}) + 1, 0, 10, 25, 75, 150, 250, 350, 500, 1000, 5) * SIGN({value}), 0))')
    for i in range(1, 7):
        columns.update({f'reward_choice_item_id_{i}': f'q.RewardChoiceItemID{i}',
                        f'reward_choice_item_count_{i}': f'q.RewardChoiceItemQuantity{i}'})
    return columns


def quest_rows(source):
    return (f'{source}.quest_template q LEFT JOIN {source}.quest_template_addon a ON a.ID = q.ID '
            f'LEFT JOIN {source}.quest_offer_reward o ON o.ID = q.ID LEFT JOIN {source}.quest_request_items r ON r.ID = q.ID '
            f'LEFT JOIN {source}.quest_details d ON d.ID = q.ID')


def quest_where(source, target):
    """The quests TARGET lacks that its rules can hold: not one whose condition to take it (19) has no like of ours
    (`conditions`), or with a fifth required item. (Its condition to show its mark, 20, is the client's display
    only: our mark follows whether it can be taken.)"""
    return (f'q.ID NOT IN (SELECT id FROM {target}.quest) AND q.RequiredItemId5 = 0 AND q.RequiredItemId6 = 0 '
            f'AND q.RequiredPlayerKills = 0 AND q.ID NOT IN (SELECT source_entry FROM {target}.trinity_condition '
            'WHERE source_type = 19 AND condition_id IS NULL)')


def quests(db, source, target):
    """The quests TARGET lacks, and who gives and takes them."""
    db.run(f'CREATE TABLE {target}.added_quest (id int unsigned PRIMARY KEY) SELECT q.ID AS id FROM {quest_rows(source)} '
           f'WHERE {quest_where(source, target)}')
    add(db, source, target, 'quest', quest_columns(), quest_rows(source), f'q.ID IN (SELECT id FROM {target}.added_quest)')
    # A quest that must come first and is in neither database's share of the target would never be met.
    db.run(f'UPDATE {target}.quest SET next_quest_in_chain = 0 WHERE id IN (SELECT id FROM {target}.added_quest) '
           f'AND next_quest_in_chain NOT IN (SELECT id FROM (SELECT id FROM {target}.quest) x)')
    for kind in ('creature', 'gameobject'):
        for ours, theirs in (('starter', 'starter'), ('finisher', 'ender')):
            add(db, source, target, f'quest_{ours}_{kind}', {f'{kind}_def_id': 't.id', 'quest_id': 't.quest'},
                f'{source}.{kind}_quest{theirs} t', f't.quest IN (SELECT id FROM {target}.added_quest) '
                f'AND t.id IN (SELECT id FROM {target}.{kind}_def)')
    left = db.value(f'SELECT COUNT(*) FROM {source}.quest_template WHERE ID NOT IN (SELECT id FROM {target}.quest)')
    print(f'quest: {left} left out (a condition, a fifth item, or player kills)')
    blocked = db.value(f'SELECT COUNT(*) FROM {target}.quest q WHERE q.id IN (SELECT id FROM {target}.added_quest) AND '
                       f'q.prev_quest_id <> 0 AND ABS(q.prev_quest_id) NOT IN (SELECT id FROM {target}.quest)')
    print(f'quest: {blocked} cannot be taken yet (the quest before is left out)')
    db.run(f'DROP TABLE {target}.added_quest')


def vendors(db, source, target, sold, label=None):
    """TrinityCore's wares of the creatures `sold` (a condition on its rows, `t`) as our vendor lists: one row an item
    (its first slot, its greatest count and restock, its least extended cost), its condition ours (`conditions`); none
    of a condition ours have no like of, of no item here."""
    join, free = conditioned(23, 'entry', 'item')
    add(db, source, target, 'vendor_item', {
        'creature_def_id': 't.entry', 'item_id': 't.item', 'max_count': 't.maxcount', 'restock_seconds': 't.incrtime',
        'slot': 'ROW_NUMBER() OVER (PARTITION BY t.entry ORDER BY t.slot, t.item) - 1', 'extended_cost': 't.ExtendedCost',
        'condition_id': 'IFNULL(k.condition_id, 0)'},
        f'(SELECT entry, MIN(slot) slot, item, MAX(maxcount) maxcount, MAX(incrtime) incrtime, MIN(ExtendedCost) ExtendedCost '
        f'FROM {source}.npc_vendor GROUP BY entry, item) t' + join.format(target=target),
        f'{sold} AND {free} AND t.item IN (SELECT id FROM {target}.item_def)', label)


def old_vendors(db, source, target):
    """The vendors TARGET has already (TBC-DB's) sell as TrinityCore's do on 3.3.5a: its list for each, in place of theirs
    (their own rows and their shared list; 3.3.5a's extended costs, not 2.4.3's). One TrinityCore sells nothing at keeps
    its own."""
    old = (f'SELECT DISTINCT entry FROM {source}.npc_vendor WHERE entry IN (SELECT id FROM {target}.creature_def) '
           f'AND entry NOT IN (SELECT id FROM {target}.added_creature)')
    db.run(f'DELETE FROM {target}.vendor_item WHERE creature_def_id IN ({old})')
    db.run(f'UPDATE {target}.creature_def SET vendor_template_id = 0 WHERE id IN ({old})')
    vendors(db, source, target, f't.entry IN ({old})', 'vendor_item (old vendors)')


def trade(db, source, target):
    """What the added creatures sell and teach."""
    sold = f't.entry IN (SELECT id FROM {target}.added_creature)'
    vendors(db, source, target, sold)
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


TRAINER = 100000  # a trainer list of TrinityCore's as our template: this plus its number (TBC-DB's end near 2,100)


def old_trainers(db, source, target):
    """The trainers TARGET has already (TBC-DB's, of 2.4.3) teach as TrinityCore's do on 3.3.5a: its list (every class
    rank to 80, Grand Master professions, cold weather flying) as our template, numbered TRAINER plus its own, in place
    of theirs. A creature TrinityCore has no list for keeps its own."""
    used = (f'SELECT DISTINCT c.TrainerId FROM {source}.creature_default_trainer c '
            f'WHERE c.CreatureId IN (SELECT id FROM {target}.creature_def) '
            f'AND c.CreatureId NOT IN (SELECT id FROM {target}.added_creature)')
    db.run(f'DELETE FROM {target}.trainer_template_spell WHERE trainer_template_id > {TRAINER}')
    add(db, source, target, 'trainer_template_spell', {
        'trainer_template_id': f'{TRAINER} + t.TrainerId', 'spell_id': 't.SpellId', 'cost_copper': 't.MoneyCost',
        'required_skill': 't.ReqSkillLine', 'required_skill_value': 't.ReqSkillRank', 'required_level': 't.ReqLevel',
        'required_ability_1': 't.ReqAbility1', 'required_ability_2': 't.ReqAbility2', 'required_ability_3': 't.ReqAbility3'},
        f'{source}.trainer_spell t', f't.TrainerId IN ({used})', label='trainer_template_spell (old trainers)')
    old = (f'd.id NOT IN (SELECT id FROM {target}.added_creature)')
    db.run(f'DELETE FROM {target}.trainer_spell WHERE creature_def_id IN (SELECT CreatureId FROM {source}.creature_default_trainer) '
           f'AND creature_def_id NOT IN (SELECT id FROM {target}.added_creature)')
    db.run(f'UPDATE {target}.creature_def d JOIN {source}.creature_default_trainer c ON c.CreatureId = d.id '
           f'JOIN {source}.trainer t ON t.Id = c.TrainerId SET d.trainer_template_id = {TRAINER} + t.Id, '
           'd.trainer_type = t.Type, d.trainer_class = IF(t.Type IN (0, 3), t.Requirement, 0), '
           'd.trainer_race = IF(t.Type = 1, t.Requirement, 0), d.trainer_spell = IF(t.Type = 2, t.Requirement, 0) '
           f'WHERE {old}')
    print(f'creature_def: {db.value(f"SELECT COUNT(*) FROM {target}.creature_def WHERE trainer_template_id > {TRAINER}")} '
          f'trainers TBC-DB had teach as TrinityCore\'s')


def text_columns():
    """Our npc_text columns from TrinityCore's: t, with the words of its broadcast texts (b0 to b7) where it has none."""
    columns = {'id': 't.ID'}
    for i in range(8):
        for side, theirs in ((0, 'Text'), (1, 'Text1')):
            columns[f'text_{i}_{side}'] = f"COALESCE(NULLIF(t.text{i}_{side}, ''), b{i}.{theirs}, '')"
        columns[f'language_{i}'] = f't.lang{i}'
        columns[f'probability_{i}'] = f't.Probability{i}'
        for e in range(3):
            columns[f'emote_{i}_{2 * e}'] = f't.EmoteDelay{i}_{e}'
            columns[f'emote_{i}_{2 * e + 1}'] = f't.Emote{i}_{e}'
    return columns


def old_conditions(db, source, target):
    """TrinityCore's conditions on the quests and menus TARGET has already (TBC-DB's), which `preferred` and `gossip`
    leave: without them a quest whose quest before is a condition ("after either of two") is open to all, and a menu's
    options and texts are everyone's. An option is the same if it has the same words (the broadcast text), or the same
    number and service (a trainer's, a vendor's); texts it lacks come with their condition. Ours with one keep it.
    (sql/world/fixes/wotlk/0120 to 0122 say the same for a world made before this, and pair the options by their
    written words too.)"""
    db.run(f'UPDATE {target}.quest q JOIN {target}.trinity_condition k ON k.source_type = 19 AND k.source_entry = q.id '
           'SET q.required_condition = k.condition_id WHERE q.required_condition = 0 AND k.condition_id IS NOT NULL')
    db.run(f'UPDATE {target}.gossip_menu_option o JOIN {source}.gossip_menu_option t ON t.MenuID = o.menu_id '
           'AND (t.OptionBroadcastTextID <> 0 AND t.OptionBroadcastTextID = o.option_broadcast_text_id '
           'OR t.OptionID = o.id AND t.OptionType = o.option_id AND o.option_id <> 1) '
           f'JOIN {target}.trinity_condition k ON k.source_type = 15 AND k.source_group = t.MenuID '
           'AND k.source_entry = t.OptionID SET o.condition_id = k.condition_id '
           'WHERE o.condition_id = 0 AND k.condition_id IS NOT NULL')
    db.run(f'UPDATE {target}.gossip_menu g JOIN {target}.trinity_condition k ON k.source_type = 14 '
           'AND k.source_group = g.menu_id AND k.source_entry = g.npc_text_id SET g.condition_id = k.condition_id '
           'WHERE g.condition_id = 0 AND k.condition_id IS NOT NULL')
    menus = f'SELECT menu_id FROM (SELECT DISTINCT menu_id FROM {target}.gossip_menu) m'
    add(db, source, target, 'gossip_menu', {'menu_id': 't.MenuID', 'npc_text_id': 't.TextID', 'condition_id': 'k.condition_id'},
        f'{source}.gossip_menu t JOIN {target}.trinity_condition k ON k.source_type = 14 AND k.source_group = t.MenuID '
        'AND k.source_entry = t.TextID AND k.condition_id IS NOT NULL',
        f't.MenuID IN ({menus}) AND NOT EXISTS (SELECT 1 FROM {target}.gossip_menu g WHERE g.menu_id = t.MenuID '
        'AND g.npc_text_id = t.TextID)', 'gossip_menu (conditioned texts of old menus)')
    npc_texts(db, source, target, f'SELECT npc_text_id FROM {target}.gossip_menu')


def npc_texts(db, source, target, used):
    """The texts of `used` (a query) that TARGET lacks."""
    broadcast = ' '.join(f'LEFT JOIN {source}.broadcast_text b{i} ON b{i}.ID = t.BroadcastTextID{i}' for i in range(8))
    add(db, source, target, 'npc_text', text_columns(), f'{source}.npc_text t {broadcast}',
        f't.ID IN ({used}) AND t.ID NOT IN (SELECT id FROM {target}.npc_text) '
        f'AND t.ID NOT IN (SELECT id FROM {target}.npc_text_broadcast)')


def gossip(db, source, target):
    """The menus the added creatures open, and those that these lead to, where TARGET has none of that number (the two
    sources number them alike). Texts and options with a condition are left out, and options TARGET has no meaning for."""
    opens = {int(a): int(b) for a, b in db.run(f'SELECT entry, gossip_menu_id FROM {source}.creature_template '
             f'WHERE gossip_menu_id BETWEEN 1 AND 65535 AND entry IN (SELECT id FROM {target}.added_creature)')}
    leads = {}
    for a, b in db.run(f'SELECT MenuID, ActionMenuID FROM {source}.gossip_menu_option WHERE ActionMenuID BETWEEN 1 AND 65535'):
        leads.setdefault(int(a), set()).add(int(b))
    menus, todo = set(opens.values()), list(opens.values())
    while todo:
        for menu in leads.get(todo.pop(), ()):
            if menu not in menus:
                menus.add(menu)
                todo.append(menu)
    for table in ('gossip_menu', 'gossip_menu_option'):
        menus -= {int(r[0]) for r in db.run(f'SELECT DISTINCT menu_id FROM {target}.{table}')}
    new = ', '.join(map(str, sorted(menus))) or '0'

    # A text's or an option's condition is ours (`conditions`); one ours have no like of stays out.
    join, free = conditioned(14, 'MenuID', 'TextID')
    add(db, source, target, 'gossip_menu', {'menu_id': 't.MenuID', 'npc_text_id': 't.TextID',
        'condition_id': 'IFNULL(k.condition_id, 0)'},
        f'{source}.gossip_menu t' + join.format(target=target), f'MenuID IN ({new}) AND {free}')
    join, free = conditioned(15, 'MenuID', 'OptionID')
    add(db, source, target, 'gossip_menu_option', {
        'menu_id': 't.MenuID', 'id': 't.OptionID', 'option_icon': 't.OptionIcon', 'option_text': 't.OptionText',
        'option_id': 't.OptionType', 'npc_flag': 't.OptionNpcFlag', 'action_menu_id': 't.ActionMenuID',
        'action_point_of_interest_id': 't.ActionPoiID', 'box_coded': 't.BoxCoded', 'box_copper': 't.BoxMoney',
        'box_text': 't.BoxText', 'condition_id': 'IFNULL(k.condition_id, 0)'},
        f'{source}.gossip_menu_option t' + join.format(target=target),
        f'MenuID IN ({new}) AND OptionType BETWEEN 1 AND 17 AND ActionMenuID <= 65535 AND {free}')
    npc_texts(db, source, target, f'SELECT npc_text_id FROM {target}.gossip_menu WHERE menu_id IN ({new})')
    add(db, source, target, 'point_of_interest', {'id': 't.ID', 'x': 't.PositionX', 'y': 't.PositionY', 'icon': 't.Icon',
        'flags': 't.Flags', 'data': 't.Importance', 'icon_name': 't.Name'}, f'{source}.points_of_interest t',
        f't.ID IN (SELECT action_point_of_interest_id FROM {target}.gossip_menu_option WHERE menu_id IN ({new})) '
        f'AND t.ID NOT IN (SELECT id FROM {target}.point_of_interest)')
    db.run(f'UPDATE {target}.creature_def d JOIN {source}.creature_template t ON t.entry = d.id '
           f'SET d.gossip_menu_id = t.gossip_menu_id WHERE d.id IN (SELECT id FROM {target}.added_creature) '
           f'AND t.gossip_menu_id IN (SELECT menu_id FROM {target}.gossip_menu)')
    print('gossip:', db.value(f'SELECT COUNT(*) FROM {target}.creature_def WHERE gossip_menu_id > 0 AND id IN '
                              f'(SELECT id FROM {target}.added_creature)'), f'of {len(opens)} added creatures open their menu')


# Our event targets (`dmangos.world.creatures.eventai.EventTarget`) for TrinityCore's (SmartScriptMgr.h, SMART_TARGET_):
# none, self, victim, a random hostile, a random hostile not the top, the action invoker.
SMART_TARGET = {0: 15, 1: 0, 2: 1, 5: 4, 6: 5, 7: 6}
# The events with an invoker (aggro, kill, death, spell hit), and with a victim (all but out of combat, respawn,
# reset and summoned).
WITH_INVOKER = {4, 5, 6, 8}
WITHOUT_VICTIM = {1, 11, 25, 54}
TEXT_GROUP = 3000000  # a random text group's number: past CMaNGOS's (2,511,501)
AI_EVENT = 2000000000  # the number of an event made from a SmartAI rule: past CMaNGOS's (558,005,220), so a re-run
# (--behavior-only) can tell them apart


class Signals:
    """SmartAI's data a creature sets on another (action 45, set_data), as our AI events (`throwAiEvent`: to the friendly
    creatures near, not itself): each receiving kind, field and value an event type of its own, past ours (SIGNAL), that
    only that kind listens for (event 38, data_set, as our receiveAiEvent)."""
    SIGNAL = 0x10000

    def __init__(self):
        self.types = {}

    def type(self, entry, field, value):
        return self.types.setdefault((entry, field, value), self.SIGNAL + len(self.types))


class Texts:
    """The lines of every creature (`creature_text`, by kind and group): `get` gives its broadcast text, or (0, n) for a
    random one of a group, numbered as it is first asked for (`db_script_random`, TEXT_GROUP plus n)."""

    def __init__(self, lines):
        self.lines, self.numbers, self.groups = lines, {}, []

    def get(self, key):
        ids = self.lines.get(key)
        if not ids:
            return None
        if len(ids) == 1:
            return (ids[0],)
        if key not in self.numbers:
            self.groups.append((key, ids))
            self.numbers[key] = (0, len(self.groups))
        return self.numbers[key]


class Lists:
    """SmartAI's timed action lists (source type 9) as our relay scripts (`db_script` of kind relay, numbered from
    RELAY): a list's steps one after another, each its delay after the one before. A list comes only if every step
    does (`step`). One is made for each kind that calls it, and for whether the call has an invoker (the relay's
    target). Theirs: a new list stops the one running, and one may wait out a fight; ours run to the end side by
    side."""
    RELAY = 5000000

    def __init__(self, steps, texts, signals):
        self.steps, self.texts, self.signals = steps, texts, signals
        self.made, self.rows, self.walks = {}, [], Walks()

    def wrap(self, entry, rows, what):
        """A relay script of steps made for a rule's action (a walk), for our events to start."""
        key = (entry, what)
        if key not in self.made:
            self.rows.append((self.RELAY + len(self.rows) + 1, f'SmartAI {what} of {entry}', rows))
            self.made[key] = self.rows[-1][0]
        return self.made[key]

    def relay(self, entry, number, invoker):
        key = (entry, number, invoker)
        if key not in self.made:
            self.made[key] = self.convert(entry, number, invoker)
        return self.made[key]

    def convert(self, entry, number, invoker):
        rows, delay, walking = [], 0, False  # (a creature runs unless told to walk: TrinityCore's Unit::IsWalking)
        for s in self.steps.get(number, ()):
            low, high = s['event_params'][:2]
            if s['event'] != 0 or low != high:  # (a random wait: not yet)
                return None
            delay += low
            if s['action'] == 59 and s['target'] == 1:  # walk (0) or run (1) from now on: its moves below
                walking = not s['action_params'][0]
                continue
            made = list_step(dict(s, walking=walking), entry, invoker, self.texts, self.signals, self.walks)
            if made is None:
                return None
            rows += [dict(row, delay=delay) for row in (made if isinstance(made, list) else [made])]
        if not rows:
            return None
        relay = self.RELAY + len(self.rows) + 1
        self.rows.append((relay, f'SmartAI timed list {number} of {entry}', rows))
        return relay


class Walks:
    """SmartAI's walks along a path (action 53, wp_start: run, path, repeat; quest, despawn time) as our movement
    command along a `waypoint_path` (numbered PATH plus theirs, from `waypoint_data`). A walk that does not repeat stops
    at its last point: that point's script (`creature_movement`, from POINT_SCRIPT) makes it stand, and despawn if
    told to. A point's script also has the rules on reaching it (event 40) and on the walk's end (58). A run gets its
    own copy of the path (RUN_PATH plus theirs), its points run (gait 2); a walk's points are walked (1), but for those
    TrinityCore runs to (move_type 1). Left out: an escort quest."""
    PATH, RUN_PATH, POINT_SCRIPT = 100000000, 200000000, 16000000

    def __init__(self):
        self.ends, self.started, self.points = {}, {}, {}

    def start(self, entry, s):
        run, path, repeat = s['action_params']
        quest, despawn = s['more']
        if quest or not path:
            return None
        walk = (path, bool(run))
        self.ends.setdefault(walk, set()).add((bool(repeat), despawn))
        self.started.setdefault(entry, set()).add(walk)
        return dict(command=20, data_long_1=2, data_long_2=self.number(walk), data_long_3=2)

    def number(self, walk):
        return (self.RUN_PATH if walk[1] else self.PATH) + walk[0]

    def add(self, walk, point, steps):
        """Steps for a point of a walk (path, run; point None: its last)."""
        self.points.setdefault((walk, point), []).extend(steps)


def list_buddy(s):
    """A step's other creatures (closest of a kind, or all of a kind within a distance or range) as a buddy: kind,
    radius, flags; None for one of no kind or a dead one."""
    t, tp = s['target'], s['target_params']
    if t == 19 and tp[0] and not tp[2]:
        return tp[0], tp[1] or 100, 0
    if t == 11 and tp[0]:
        return tp[0], tp[1] or 100, 0x200  # all eligible buddies
    if t == 9 and tp[0]:
        return tp[0], tp[2] or 100, 0x200
    return None


def list_step(s, entry, invoker, texts, signals, walks=None):
    """A timed list's step (`s`), run by a creature of kind `entry`, as our relay steps: command, data and flags (a
    dict, or a list of them); None if ours have no like of it. Its target: itself (1), the relay's target (7: the
    invoker, if the call has one), or other creatures (`list_buddy`)."""
    kind, p, t = s['action'], s['action_params'], s['target']
    if t == 7 and not invoker or t not in (1, 7, 8) and list_buddy(s) is None:
        return None
    buddy, radius, flags = list_buddy(s) or (0, 0, 0)
    if kind == 45 and buddy:  # data set on others: our AI event, to the friendly creatures near
        return dict(command=35, data_long_1=signals.type(buddy, p[0], p[1]), data_long_2=radius)
    if kind == 1:  # a line: said by it (to the invoker), or by the others (each, if all)
        if p[2]:  # (useTalkTarget: it says its own line, the other only hears it: SmartScript's SMART_ACTION_TALK)
            buddy, radius, flags = 0, 0, 0
        line = texts.get((buddy or entry, p[0]))
        if line is None:
            return None
        said = dict(command=0, buddy=buddy, radius=radius, flags=flags)
        return dict(said, data_int_1=line[0]) if len(line) == 1 else dict(said, data_long_1=TEXT_GROUP + line[1])
    if kind in (11, 85) and p[1] & ~3 == 0 and (kind != 85 or t == 1):  # a cast (ours is triggered): at itself,
        if t == 1 or kind == 85:  # the invoker, or the others
            return dict(command=15, data_long_1=p[0], flags=8)
        return dict(command=15, data_long_1=p[0], buddy=buddy, radius=radius, flags=flags | 1 if buddy else 0)
    if t == 8 and kind == 66:  # turned to a facing: ours, a move to nowhere (it only turns)
        return dict(command=3, o=s['at'][3])
    if t == 8 and kind == 69 and not any(s['more']):  # walked or run to a place (`walking`: a step before said)
        x, y, z, _ = s['at']
        return dict(command=3, x=x, y=y, z=z, data_long_3=0 if s.get('walking') else 2)
    # A summon at a place: ours lasts its time out of combat, or (none) until dead. TrinityCore's types 1 and 4 (timed
    # or dead, timed out of combat) as the first, 5 and 7 (corpse, dead) as the second; not one set on its invoker.
    if t == 8 and kind == 12 and p[1] in (1, 4, 5, 7) and not s['more'][0]:
        x, y, z, o = s['at']
        return dict(command=10, data_long_1=p[0], data_long_2=p[2] if p[1] in (1, 4) else 0, x=x, y=y, z=z, o=o)
    if kind == 54 and t == 1:  # its path paused for p[0] ms, then on again (SmartAI's PausePath): ours, two steps
        return [dict(command=32, data_long_1=1), dict(command=32, data_long_1=0, after=p[0])]
    if kind == 65 and t == 1:  # its path on again
        return dict(command=32, data_long_1=0)
    if kind == 33 and t == 7:  # quest credit to the invoker, as for killing a creature of kind p[0]
        return dict(command=8, data_long_1=p[0])
    if kind == 66 and (t == 7 or buddy and not flags):  # turn to face the invoker or the other
        return dict(command=36, buddy=buddy, radius=radius, flags=1 if buddy else 0)
    if t != 1:
        return None
    if kind == 53 and walks is not None:  # a walk along a path
        return walks.start(entry, s)
    if kind == 66:  # face the way it was placed
        return dict(command=36, data_long_1=1, flags=4)
    if kind == 41:  # despawn, after p[0] milliseconds
        return dict(command=18, data_long_1=p[0], flags=4)
    if kind == 5:
        return dict(command=1, data_long_1=p[0])
    if kind == 2:  # a faction (0: its own)
        return dict(command=22, data_long_1=p[0])
    if kind == 28 and p[0]:  # an aura of a spell taken off it
        return dict(command=14, data_long_1=p[0])
    if kind in (90, 91) and p[1] == 0:  # its stand state set, or taken off (it stands)
        return dict(command=28, data_long_1=p[0] if kind == 90 else 0)
    if kind in (82, 83):  # NPC flags added or taken away
        return dict(command=29, data_long_1=p[0], data_long_2=1 if kind == 82 else 0)
    # Its AI phase set or moved (SET_EVENT_PHASE, INC_EVENT_PHASE): our steps 100 and 101, of the creature running
    # the list; its numbers as the rules' (theirs from 1, ours a phase of the same number)
    if kind == 22 and p[0] <= 31:
        return dict(command=100, data_long_1=p[0])
    if kind == 23 and p[0] >= p[1]:  # (a step back: none of TrinityCore's lists has one; our column is unsigned)
        return dict(command=101, data_long_1=p[0] - p[1])
    return None


GOSSIP = 6000000  # the number of a gossip script made from SmartAI rules: past CMaNGOS's (5,000,801); from
GOSSIP_CLOSING = 7000000  # this one if the option was made to close the menu too, so a re-run can put it back


def walk_rules(rules, conditioned, texts, signals, lists):
    """The rules on reaching a point of a walk (event 40: point, path; 0 for any) or its end (58), as steps of that
    point's script, on every path the creature's kind starts. A rule comes only if all its actions do, and it has no
    phase, chance or condition. The number of rules that came."""
    walks, came = lists.walks, 0
    for key, r in sorted(rules.items()):
        if r['event'] not in (40, 58) or key in conditioned or r['phases'] or r['chance'] != 100 or r['flags'] & ~1:
            continue
        steps, step = [], r
        while step is not None:
            action = list_step(step, r['entry'], False, texts, signals, walks)
            if action is None:
                steps = None
                break
            steps += action if isinstance(action, list) else [action]
            step = rules.get((r['entry'], step['link'])) if step['link'] else None
            if step is not None and (step['event'] != 61 or (r['entry'], step['id']) in conditioned):
                steps = None
                break
        point, path = r['event_params'][:2]
        paths = [w for w in walks.started.get(r['entry'], ()) if path in (0, w[0])]
        if not steps or not paths:
            continue
        came += 1
        for p in paths:
            walks.add(p, point if r['event'] == 40 and point else None, steps)
    return came


def write_walks(db, source, target, walks):
    """The paths walked (`Walks`) into `waypoint_path`, with their points' scripts."""
    scripts, rows = [], []
    for walk, ends in sorted(walks.ends.items()):
        path = walk[0]
        points = [int(x) for (x,) in db.run(f'SELECT point FROM {source}.waypoint_data WHERE id = {path} ORDER BY point')]
        if not points:
            continue
        repeat, despawn = sorted(ends)[0]
        for point in points:
            steps = list(walks.points.get((walk, point), []))
            if point == points[-1]:
                steps += walks.points.get((walk, None), [])
                if not repeat:  # the end: it stands (and despawns, if told to)
                    steps.append(dict(command=20, data_long_1=0))
                    if despawn:
                        steps.append(dict(command=18, data_long_1=despawn))
            number = walks.POINT_SCRIPT + len(scripts) + 1 if steps else 0
            if steps:
                scripts.append((number, f'SmartAI path {path} point {point}' + (' (run)' if walk[1] else ''), steps))
            rows.append(f'({walks.number(walk)}, {point}, {number}, {int(walk[1])})')
    if not rows:
        return
    db.run(f'CREATE TEMPORARY TABLE {target}.walk_script (path_id int unsigned, point int unsigned, script_id int unsigned, '
           f'run tinyint unsigned, PRIMARY KEY (path_id, point)); INSERT INTO {target}.walk_script VALUES ' + ', '.join(rows)
           + f'; INSERT INTO {target}.waypoint_path (path_id, point, x, y, z, orientation, wait_ms, script_id, comment, gait) '
           f'SELECT w.path_id, d.point, d.position_x, d.position_y, d.position_z, IFNULL(d.orientation, 100), d.delay, '
           f"w.script_id, 'TrinityCore waypoint_data', IF(w.run OR d.move_type = 1, 2, 1) "
           f'FROM {target}.walk_script w JOIN {source}.waypoint_data d '
           f'ON d.id = w.path_id - IF(w.run, {walks.RUN_PATH}, {walks.PATH}) AND d.point = w.point; '
           f'DROP TEMPORARY TABLE {target}.walk_script')
    write_scripts(db, target, 'creature_movement', scripts)
    print(f'waypoint_path: {len(walks.ends)} paths walked by SmartAI added; {len(scripts)} point scripts')


def gossip_step(s, entry, texts, signals, lists):
    """An action of a rule on a gossip option chosen (event 62) as our gossip script's steps (the creature the source,
    the player who chose it the target): a dict, a list of them, 'close' (the menu closes), or None."""
    kind, p, t = s['action'], s['action_params'], s['target']
    if kind == 72:
        return 'close'
    if kind == 85 and t == 7 and p[1] & ~3 == 0:  # the player casts it on itself
        return dict(command=15, data_long_1=p[0], flags=2 | 8)
    if kind == 134 and t in (1, 7) and p[1] & ~3 == 0:  # the player casts it at the creature, or at itself
        return dict(command=15, data_long_1=p[0], flags=2 if t == 1 else 2 | 8)
    if kind == 80 and t == 1 and not any(s['target_params']):  # a timed list: our relay script
        relay = lists.relay(entry, p[0], True)
        return None if relay is None else dict(command=45, data_long_1=relay)
    return list_step(s, entry, True, texts, signals, lists.walks)


def gossip_rules(rules, conditioned, texts, signals, lists):
    """The rules on a gossip option chosen (event 62: menu, option) as our gossip scripts: (menu, option, steps,
    closes) each. A rule comes only if all its actions do, and it has no phase, chance or condition."""
    made = []
    for key, r in sorted(rules.items()):
        if r['event'] != 62 or key in conditioned or r['phases'] or r['chance'] != 100 or r['flags'] & ~1:
            continue
        steps, closes, step = [], False, r
        while step is not None:
            action = gossip_step(step, r['entry'], texts, signals, lists)
            if action is None:
                break
            if action == 'close':
                closes = True
            else:
                steps += action if isinstance(action, list) else [action]
            step = rules.get((r['entry'], step['link'])) if step['link'] else None
            if step is not None and (step['event'] != 61 or (r['entry'], step['id']) in conditioned):
                break
        else:
            if steps or closes:
                made.append((r['event_params'][0], r['event_params'][1], steps, closes))
    return made


QUEST_SCRIPT = 8000000  # a quest's start or end script made from SmartAI rules: this plus the quest's number


def quest_rules(rules, conditioned, texts, signals, lists):
    """The rules on a quest accepted or rewarded (events 19 and 20, of one quest) as that quest's start or end script:
    (kind, quest, giver, steps) each. The creature is the source and the player the target, as in a gossip script. A
    rule comes only if all its actions do, and it has no phase, chance or condition."""
    made = []
    for key, r in sorted(rules.items()):
        if (r['event'] not in (19, 20) or not r['event_params'][0] or key in conditioned or r['phases']
                or r['chance'] != 100 or r['flags'] & ~1):
            continue
        steps, step = [], r
        while step is not None:
            action = gossip_step(step, r['entry'], texts, signals, lists)
            if action is None or action == 'close':
                break
            steps += action if isinstance(action, list) else [action]
            step = rules.get((r['entry'], step['link'])) if step['link'] else None
            if step is not None and (step['event'] != 61 or (r['entry'], step['id']) in conditioned):
                break
        else:
            made.append(('quest_start' if r['event'] == 19 else 'quest_end', r['event_params'][0], r['entry'], steps))
    return made


def write_quests(db, target, made):
    """The quest scripts (`quest_rules`), on quests TARGET has whose giver (or ender) the creature is, and that have
    no such script yet; the first rule of a quest only."""
    done = set()
    for kind, quest, giver, steps in made:
        column, relation = (('start_script', 'quest_starter_creature') if kind == 'quest_start'
                            else ('complete_script', 'quest_finisher_creature'))
        if (kind, quest) in done or not db.run(
                f'SELECT 1 FROM {target}.quest q JOIN {target}.{relation} r ON r.quest_id = q.id '
                f'WHERE q.id = {quest} AND q.{column} = 0 AND r.creature_def_id = {giver}'):
            continue
        done.add((kind, quest))
        write_scripts(db, target, kind, [(QUEST_SCRIPT + quest, f'SmartAI {kind} {quest} of {giver}', steps)])
        db.run(f'UPDATE {target}.quest SET {column} = {QUEST_SCRIPT + quest} WHERE id = {quest}')
    return len(done)


def write_gossip(db, source, target, made):
    """The gossip scripts (`gossip_rules`), on their options where TARGET has them and they have none yet. One that
    closes the menu, and led nowhere, gets -1 as the menu it leads to and a number from GOSSIP_CLOSING. A rule that
    only closes the menu is left out: with no script, a re-run could not tell its option from TBC-DB's."""
    done = 0
    for n, (menu, option, steps, closes) in enumerate(made, 1):
        where = f'menu_id = {menu} AND id = {option} AND action_script_id = 0'
        found = db.run(f'SELECT action_menu_id FROM {target}.gossip_menu_option WHERE {where}')
        if not steps or not found:
            continue
        done += 1
        closing = closes and int(found[0][0]) == 0
        number = (GOSSIP_CLOSING if closing else GOSSIP) + n
        write_scripts(db, target, 'gossip', [(number, f'SmartAI gossip {menu} option {option}', steps)])
        db.run(f'UPDATE {target}.gossip_menu_option SET action_script_id = {number}'
               + (', action_menu_id = -1' if closing else '') + f' WHERE {where}')
    print(f'gossip options with SmartAI scripts: {done} of {len(made)} rules made (their options here)')


def smart_event(r, signals=None):
    """Our event for a SmartAI rule's (`r`): type and four parameters, or None if ours have no like of it."""
    kind, p = r['event'], r['event_params']
    if kind == 38 and signals is not None:  # data set on it: the signal of its kind, field and value, from anyone
        return 30, (signals.type(r['entry'], p[0], p[1]), 0, 0, 0)
    if kind in (0, 1, 3, 9):  # timers in and out of combat, mana, range: alike
        return kind, p
    if kind == 2:  # health: theirs is lowest, highest; ours highest, lowest
        return kind, (p[1], p[0], p[2], p[3])
    if kind in (4, 6, 7):  # aggro, death, evade
        return kind, (0, 0, 0, 0)
    if kind == 8:  # spell hit: spell, school, cooldown
        return kind, p
    if kind == 5 and p[2] == 0 and p[3] == 0:  # a kill (not only of players, or of one kind)
        return kind, (p[0], p[1], 0, 0)
    if kind == 11 and p[0] == 0:  # respawn, anywhere
        return kind, (0, 0, 0, 0)
    if kind == 54:  # summoned: our spawned, at its first tick (a placed one of its kind gets it too)
        return 11, (0, 0, 0, 0)
    if kind == 25:  # reset: our reached home after a fight (TrinityCore's comes at spawn too; ours does not)
        return 21, (0, 0, 0, 0)
    if kind in (37, 63):  # its AI started, just created: our spawned
        return 11, (0, 0, 0, 0)
    if kind == 10 and p[0] in (0, 1):  # out of combat, a unit in sight (hostile, or not), in range: alike
        return kind, p
    if kind == 23:  # it has an aura (spell, stacks, repeat): alike
        return kind, p
    if kind == 21:  # reached home: alike
        return kind, (0, 0, 0, 0)
    if kind == 13 and p[2] == 0:  # its victim casting (repeat), any spell: alike
        return kind, (p[0], p[1], 0, 0)
    if kind == 22:  # an emote at it (its cooldown has no like)
        return kind, (p[0], 0, 0, 0)
    if kind == 60:  # a timer in and out of combat (first, then repeat): our generic timer
        return 29, p
    return None


def smart_action(r, event, texts, signals=None, lists=None):
    """Our action for a SmartAI rule's (`r`) under `event`: type and three parameters (or a list of such), or None."""
    kind, p, t = r['action'], r['action_params'], r['target']
    if kind == 53 and lists is not None and t == 1 and not any(r['target_params']):  # a walk: a relay script to start it
        walk = lists.walks.start(r['entry'], r)
        return None if walk is None else (53, lists.wrap(r['entry'], [walk], f'walk {r["action_params"][1]}'), 15, 0)
    if kind == 80 and lists is not None and t == 1 and not any(r['target_params']):  # a timed list, run by itself:
        relay = lists.relay(r['entry'], p[0], event in WITH_INVOKER)  # our relay script, at the invoker
        return None if relay is None else (53, relay, 6 if event in WITH_INVOKER else 15, 0)
    if kind == 45 and signals is not None:  # data set on creatures of a kind near (closest, by distance, in range)
        tp = r['target_params']
        if t in (19, 11) and tp[0]:
            return 45, signals.type(tp[0], p[0], p[1]), tp[1] or 100, 15
        if t == 9 and tp[0]:
            return 45, signals.type(tp[0], p[0], p[1]), tp[2] or 100, 15
        return None
    if any(r['target_params']) or t not in SMART_TARGET:
        return None
    if t == 7 and event not in WITH_INVOKER or t in (2, 5, 6) and event in WITHOUT_VICTIM:
        return None
    target = SMART_TARGET[t]
    if kind == 11 and p[1] & ~0x67 == 0 and p[2] == 0 and t:  # a cast: interrupt, triggered, if the aura is missing
        p = (p[0], p[1] & ~0x04, p[2])  # (0x04, "force cast", is commented out in TrinityCore 3.3.5: it does nothing)
        if p[1] & 0x40:  # and then no coming in to fight (SMARTCAST_COMBAT_MOVE): our ranged mode, which comes in
            return [(11, p[0], target, p[1] & ~0x40), (57, 1, 0, 0)]  # out of mana (it is set if the cast fails too)
        return 11, p[0], target, p[1]
    if kind == 85 and p[1] & ~0x23 == 0 and t == 1:  # a cast on itself
        return 11, p[0], 0, p[1]
    if kind == 1:  # a line of a group of the creature's (`creature_text`): one, or a random one
        group = texts.get((r['entry'], p[0]))
        if not group:
            return None
        return (54, group[0], target, 0) if len(group) == 1 else (54, 0, target, TEXT_GROUP + group[1])
    if kind == 25:
        return 25, 0, 0, 0
    if kind == 41 and t in (0, 1):
        return 41, p[0], 0, 0
    if kind == 22 and p[0] <= 31:
        return 22, p[0], 0, 0
    if kind == 23:
        return 23, p[0] - p[1], 0, 0
    if kind == 49 and t in (2, 5, 6, 7):
        return 55, target, 0, 0
    if kind == 5 and t in (0, 1):
        return 5, p[0], 0, 0
    if kind == 33 and t in (2, 7):
        return 33, p[0], target, 0
    if kind == 2 and t in (0, 1):  # its faction (0: its own again)
        return 2, p[0], 0, 0
    if kind == 3 and t in (0, 1):  # its looks: an entry's or a model (neither: its own)
        return 3, p[0], p[1], 0
    if kind == 4:  # a sound
        return 4, p[0], 0, 0
    if kind == 10 and not any(r['more']):  # one of three emotes (theirs may name six)
        return 10, p[0], p[1], p[2]
    if kind == 21 and t in (0, 1):  # it moves in to fight, or not
        return 21, p[0], 0, 0
    if kind == 28 and p[0]:  # an aura of a spell taken off the target (0, all of them, has no like)
        return 28, target, p[0], 0
    if kind == 39:  # it calls those near for help
        return 39, p[0], 0, 0
    if kind == 8 and t in (0, 1) and p[0] <= 2:  # passive, defensive, aggressive: our react state
        return 50, p[0], 0, 0
    return None


def behavior(db, source, target, write=True):
    """The added creatures' SmartAI rules (SmartScriptMgr.h), as our events (`creature_ai_event`).

    A rule becomes one of ours if ours have a like of its event and action (`smart_event`, `smart_action`); one it
    links to (event 61) adds its action to ours, up to three. A phase becomes ours: theirs counts from 1 and names
    where a rule runs, ours from 0 and where it does not. A line (`creature_text`) is its broadcast text, or a random
    one of a group (`db_script_random`, numbered TEXT_GROUP plus its own). A rule of a dungeon's normal or heroic mode
    keeps it (our event flags 2 and 4; ours counts the open world as normal, where TrinityCore runs such a rule only
    in a dungeon). Left out: a rule with a condition or of a heroic raid only, a link past three, and every event and
    action ours have no like of yet."""
    columns = ('s.entryorguid, s.id, s.link, s.event_type, s.event_phase_mask, s.event_chance, s.event_flags, '
               's.event_param1, s.event_param2, s.event_param3, s.event_param4, s.action_type, s.action_param1, '
               's.action_param2, s.action_param3, s.target_type, s.target_param1, s.target_param2, s.target_param3, '
               's.action_param4, s.action_param5, s.target_x, s.target_y, s.target_z, s.target_o')
    rows = db.run(f'SELECT {columns} FROM {source}.smart_scripts s JOIN {source}.creature_template t ON t.entry = s.entryorguid '
                  f'JOIN {target}.added_creature a ON a.id = t.entry '
                  "WHERE s.source_type = 0 AND t.AIName = 'SmartAI' AND t.ScriptName = ''")
    rules = {}
    for row in rows:
        v = [int(x) for x in row[:21]]
        rules[(v[0], v[1])] = dict(entry=v[0], id=v[1], link=v[2], event=v[3], phases=v[4], chance=v[5], flags=v[6],
                                   event_params=tuple(v[7:11]), action=v[11], action_params=tuple(v[12:15]),
                                   target=v[15], target_params=tuple(v[16:19]), more=tuple(v[19:21]),
                                   at=tuple(float(x) for x in row[21:25]))
    conditioned = {(int(e), int(g) - 1) for e, g in db.run(
        f'SELECT SourceEntry, SourceGroup FROM {source}.conditions WHERE SourceTypeOrReferenceId = 22 AND SourceId = 0')}
    lines = {}
    for entry, group, text in db.run(
            f'SELECT c.CreatureID, c.GroupID, c.BroadcastTextId FROM {source}.creature_text c '
            f'JOIN {target}.broadcast_text b ON b.id = c.BroadcastTextId ORDER BY c.CreatureID, c.GroupID, c.ID'):
        group_lines = lines.setdefault((int(entry), int(group)), [])
        if int(text) not in group_lines:  # (a line may come twice, with another sound or emote)
            group_lines.append(int(text))
    texts, signals = Texts(lines), Signals()
    lists = Lists(timed_lists(db, source), texts, signals)
    first = AI_EVENT
    events = []
    for key, r in sorted(rules.items()):
        # A difficulty (flags 2 to 16): TrinityCore runs it only in a dungeon of that mode (SmartScript::FillScript).
        # Its 2 and 4 (a dungeon's normal and heroic, a raid's 10 and 25) are our EventAI's normal and heroic bits;
        # a rule of its heroic raids only (8, 16) does not come.
        if r['event'] == 61 or key in conditioned or r['flags'] & ~0x1F or r['flags'] & 0x18 and not r['flags'] & 0x06:
            continue
        event = smart_event(r, signals)
        if event is None:
            continue
        actions, step = [], r
        while step is not None and len(actions) <= 3:
            action = smart_action(step, r['event'], texts, signals, lists)
            if action is None:
                actions = None
                break
            actions += action if isinstance(action, list) else [action]
            following = rules.get((r['entry'], step['link'])) if step['link'] else None
            if following is not None and (following['event'] != 61 or (r['entry'], following['id']) in conditioned):
                actions = None
                break
            step = following
        if not actions or len(actions) > 3:
            continue
        inverse = ~(r['phases'] << 1) & 0xFFFFFFFF if r['phases'] else 0
        inverse -= 1 << 32 if inverse >= 1 << 31 else 0  # (its column is signed; the server reads it as unsigned)
        number = first + len(events) + 1
        flags = (0 if r['flags'] & 1 else 1) | (r['flags'] & 0x06 if r['flags'] & 0x1E else 0)
        cells = [number, r['entry'], event[0], inverse, r['chance'], flags, *event[1], 0, 0]
        for i in range(3):
            cells += list(actions[i]) if i < len(actions) else [0, 0, 0, 0]
        events.append(cells + [len(events) + 1])
    made = gossip_rules(rules, conditioned, texts, signals, lists)
    quested = quest_rules(rules, conditioned, texts, signals, lists)
    walked = walk_rules(rules, conditioned, texts, signals, lists)
    whole, groups = sum(1 for r in rules.values() if r['event'] != 61), texts.groups
    print(f'creature_ai_event: {len(events)} {"added" if write else "would be added"}, of {whole} SmartAI rules of '
          f'added creatures (and {len(rules) - whole} linked to); {len(groups)} random text groups; '
          f'{len(lists.rows)} of {len(lists.made)} timed lists called as relay scripts; {len(made)} gossip option rules; '
          f'{len(quested)} quest accepted or rewarded rules; '
          f'{len(lists.walks.ends)} paths walked, {walked} rules on their points')
    if not write:
        return
    write_scripts(db, target, 'relay', lists.rows)
    write_gossip(db, source, target, made)
    print(f'quest: {write_quests(db, target, quested)} start and end scripts made of SmartAI rules')
    write_walks(db, source, target, lists.walks)
    names = ('id, creature_def_id, event_type, event_inverse_phase_mask, event_chance, event_flags, event_param_1, '
             'event_param_2, event_param_3, event_param_4, event_param_5, event_param_6, action_1_type, action_1_param_1, '
             'action_1_param_2, action_1_param_3, action_2_type, action_2_param_1, action_2_param_2, action_2_param_3, '
             'action_3_type, action_3_param_1, action_3_param_2, action_3_param_3, position')
    for i in range(0, len(events), 2000):
        db.run(f'INSERT INTO {target}.creature_ai_event ({names}) VALUES '
               + ', '.join('(' + ', '.join(str(c) for c in e) + ')' for e in events[i:i + 2000]))
    values = [f'({TEXT_GROUP + n}, 0, {text}, \'creature_text {key[0]} group {key[1]}\')'
              for n, ((key, ids)) in enumerate(groups, 1) for text in ids]
    for i in range(0, len(values), 2000):
        db.run(f'INSERT INTO {target}.db_script_random (id, type, target_id, comment) VALUES ' + ', '.join(values[i:i + 2000]))


def timed_lists(db, source):
    """TrinityCore's timed action lists: their steps by list, in order."""
    steps = {}
    for row in db.run(f'SELECT entryorguid, event_type, event_param1, event_param2, action_type, action_param1, '
                      f'action_param2, action_param3, target_type, target_param1, target_param2, target_param3, '
                      f'action_param4, action_param5, target_x, target_y, target_z, target_o '
                      f'FROM {source}.smart_scripts WHERE source_type = 9 ORDER BY entryorguid, id'):
        v = [int(x) for x in row[:14]]
        steps.setdefault(v[0], []).append(dict(event=v[1], event_params=(v[2], v[3]), action=v[4],
                                               action_params=tuple(v[5:8]), target=v[8], target_params=tuple(v[9:12]),
                                               more=tuple(v[12:14]),
                                               at=tuple(float(x) for x in row[14:18])))
    return steps


def write_scripts(db, target, kind, scripts):
    """Scripts made from SmartAI (`Lists`, `gossip_rules`): (number, comment, steps) each."""
    values = []
    for relay, comment, rows in scripts:
        for step, row in enumerate(rows):
            delay = row.get('delay', 0) + row.get('after', 0)  # ('after': a step some time after its row's moment)
            values.append(f"('{kind}', {relay}, {step}, {delay}, {row['command']}, {row.get('data_long_1', 0)}, "
                          f"{row.get('data_long_2', 0)}, {row.get('data_long_3', 0)}, {row.get('buddy', 0)}, "
                          f"{row.get('radius', 0)}, {row.get('flags', 0)}, {row.get('data_int_1', 0)}, {row.get('x', 0)}, "
                          f"{row.get('y', 0)}, {row.get('z', 0)}, {row.get('o', 0)}, '{comment}')")
    for i in range(0, len(values), 2000):
        db.run(f'INSERT INTO {target}.db_script (kind, id, step, delay, command, data_long_1, data_long_2, data_long_3, '
               f'buddy_creature_def_id, search_radius, data_flags, data_int_1, x, y, z, orientation, comment) VALUES '
               + ', '.join(values[i:i + 2000]))


def quest_states(column):
    """TrinityCore's quest status mask (bits 1 << QuestStatus: 0 none, 1 complete, 3 incomplete, 5 failed,
    6 rewarded) as our QuestPhaseState bits (1 not taken, 2 under way, 4 complete, 8 rewarded, 16 failed)."""
    return (f'(({column} & 1) | IF({column} & 2, 4, 0) | IF({column} & 8, 2, 0) | IF({column} & 32, 16, 0) '
            f'| IF({column} & 64, 8, 0))')


def area_spells(db, source, target):
    """TrinityCore's spells an area gives or allows (`spell_area`: Northrend's phases among them) for the spells TARGET
    has no such rows of."""
    add(db, source, target, 'area_spell', {
        'spell': 't.spell', 'area': 't.area', 'quest_start': 't.quest_start',
        'quest_start_states': quest_states('t.quest_start_status'), 'quest_end': 't.quest_end',
        'quest_end_states': quest_states('t.quest_end_status'), 'aura_spell': 't.aura_spell',
        'race_mask': 't.racemask', 'gender': 't.gender', 'automatic': 't.autocast'},
        f'{source}.spell_area t', f't.spell NOT IN (SELECT spell FROM {target}.area_spell)'
        # (not Wintergrasp's workshops' phases, both sides' at once: world PvP gives each workshop's its holder's)
        f' AND t.spell NOT IN ({WINTERGRASP_FACTORY_PHASES})')
    db.run(f'DELETE FROM {target}.area_spell WHERE spell IN ({WINTERGRASP_FACTORY_PHASES})')
    essence_of_wintergrasp(db, target)
    wintergrasp_buildings(db, target)
    wintergrasp_engineers(db, target)
    wintergrasp_cannons(db, target)
    titan_rune_devices(db, target)


# The Wrath dungeons' ways in (area_trigger_teleport) at whose arrival a Mysterious Device stands (Gundrak's south).
TITAN_RUNE_TRIGGERS = '4745, 4747, 4983, 4998, 5010, 5093, 5117, 5150, 5205, 5209, 5215, 5246, 5505, 5635, 5636, 5637'
TITAN_RUNE_DEVICE = 4197300
def titan_rune_devices(db, target):
    """Wrath Classic's Mysterious Device (our 4197300, the Archivum Console's look; source/dmangos/world/instances/
    titanrunes.d) four yards on from each Wrath dungeon's arrival, facing it, on heroic alone (spawn mask 2). It is a
    goober of nothing of its own: the server's Titan Rune rule does the rest."""
    db.run(f"REPLACE INTO {target}.gameobject_def (id, type, display_id, name, faction, flags, extra_flags, size) "
           f"VALUES ({TITAN_RUNE_DEVICE}, 10, 8504, 'Mysterious Device', 0, 0, 0, 1.2)")
    db.run(f'DELETE FROM {target}.gameobject_spawn WHERE def_id = {TITAN_RUNE_DEVICE}')
    rows = db.run(f'SELECT target_map, target_x, target_y, target_z, target_orientation FROM '
                  f'{target}.area_trigger_teleport WHERE area_trigger_id IN ({TITAN_RUNE_TRIGGERS})')
    for row in rows:
        m, x, y, z, o = int(row[0]), float(row[1]), float(row[2]), float(row[3]), float(row[4])
        x, y, facing = x + 4 * math.cos(o), y + 4 * math.sin(o), (o + math.pi) % (2 * math.pi)
        spawn = int(db.run(f'SELECT MAX(id) + 1 FROM {target}.gameobject_spawn')[0][0])
        db.run(f'INSERT INTO {target}.gameobject_spawn (id, def_id, map, spawn_mask, x, y, z, orientation, rotation_0, '
               f'rotation_1, rotation_2, rotation_3, respawn_min_seconds, respawn_max_seconds, phase_mask) VALUES '
               f'({spawn}, {TITAN_RUNE_DEVICE}, {m}, 2, {x:.3f}, {y:.3f}, {z:.3f}, {facing:.5f}, 0, 0, '
               f'{math.sin(facing / 2):.6f}, {math.cos(facing / 2):.6f}, 0, 0, 1)')
    print(f'Titan Runes: {len(rows)} Mysterious Devices placed')


# "Alliance/Horde Controls Factory Phase Shift": world PvP's to give (events/wintergrasp.d `factoryPhaseSpells`).
WINTERGRASP_FACTORY_PHASES = '56617, 56618'


# Wintergrasp's keep, its walls, gates and towers, the three southern towers, and the Titan Relic: where TrinityCore
# 3.3.5 places them (`WGGameObjectBuilding`, `WintergraspRelicPos`; its database has only the towers), each by the
# map's icon for it in the client's AreaPOI.dbc.
WINTERGRASP_BUILDINGS = [  # entry, x, y, z, orientation, rotation
    (190219, 5371.457, 3047.472, 407.571, 3.141593, (0.0, 0.0, -1.0, 0.0)),
    (190220, 5331.264, 3047.105, 407.9228, 0.05235888, (0.0, 0.0, 0.02617645, 0.9996573)),
    (191795, 5385.841, 2909.49, 409.7127, 0.00872424, (0.0, 0.0, 0.004362106, 0.9999905)),
    (191796, 5384.452, 2771.835, 410.2704, 3.141593, (0.0, 0.0, -1.0, 0.0)),
    (191799, 5371.436, 2630.61, 408.8163, 3.132858, (0.0, 0.0, 0.9999905, 0.00436732)),
    (191800, 5301.838, 2909.089, 409.8661, 0.00872424, (0.0, 0.0, 0.004362106, 0.9999905)),
    (191801, 5301.063, 2771.411, 409.9014, 3.141593, (0.0, 0.0, -1.0, 0.0)),
    (191802, 5280.197, 2995.583, 408.8249, 1.614428, (0.0, 0.0, 0.7223635, 0.6915136)),
    (191803, 5279.136, 2956.023, 408.6041, 1.570796, (0.0, 0.0, 0.7071066, 0.7071069)),
    (191804, 5278.685, 2882.513, 409.5388, 1.570796, (0.0, 0.0, 0.7071066, 0.7071069)),
    (191806, 5279.502, 2798.945, 409.9983, 1.570796, (0.0, 0.0, 0.7071066, 0.7071069)),
    (191807, 5279.937, 2724.766, 409.9452, 1.56207, (0.0, 0.0, 0.7040148, 0.7101853)),
    (191808, 5279.601, 2683.786, 409.8488, 1.553341, (0.0, 0.0, 0.7009087, 0.7132511)),
    (191809, 5330.955, 2630.777, 409.2826, 3.132858, (0.0, 0.0, 0.9999905, 0.00436732)),
    (190369, 5256.085, 2933.963, 409.3571, 3.132858, (0.0, 0.0, 0.9999905, 0.00436732)),
    (190370, 5257.463, 2747.327, 409.7427, -3.132858, (0.0, 0.0, -0.9999905, 0.00436732)),
    (190371, 5214.96, 2934.089, 409.1905, -0.00872424, (0.0, 0.0, -0.004362106, 0.9999905)),
    (190372, 5215.821, 2747.566, 409.1884, -3.132858, (0.0, 0.0, -0.9999905, 0.00436732)),
    (190374, 5162.273, 2883.043, 410.2556, 1.579522, (0.0, 0.0, 0.7101851, 0.704015)),
    (190376, 5163.724, 2799.838, 409.227, 1.579522, (0.0, 0.0, 0.7101851, 0.704015)),
    (190221, 5281.154, 3044.588, 407.8434, 3.115388, (0.0, 0.0, 0.9999142, 0.01310196)),
    (190373, 5163.757, 2932.228, 409.1904, 3.124123, (0.0, 0.0, 0.9999619, 0.008734641)),
    (190377, 5166.397, 2748.368, 409.1884, -1.570796, (0.0, 0.0, -0.7071066, 0.7071069)),
    (190378, 5281.192, 2632.479, 409.0985, -1.588246, (0.0, 0.0, -0.7132492, 0.7009105)),
    (191797, 5343.29, 2908.86, 409.5757, 0.00872424, (0.0, 0.0, 0.004362106, 0.9999905)),
    (191798, 5342.719, 2771.386, 409.6249, 3.141593, (0.0, 0.0, -1.0, 0.0)),
    (191805, 5279.126, 2840.797, 409.7826, 1.579522, (0.0, 0.0, 0.7101851, 0.704015)),
    (190356, 4557.173, 3623.943, 395.8828, 1.675516, (0.0, 0.0, 0.743145, 0.6691304)),
    (190357, 4398.172, 2822.497, 405.627, -3.124123, (0.0, 0.0, -0.9999619, 0.008734641)),
    (190358, 4459.105, 1944.326, 434.9912, -2.002762, (0.0, 0.0, -0.8422165, 0.5391395)),
    (190375, 5162.991, 2841.232, 410.1892, -3.132858, (0.0, 0.0, -0.9999905, 0.00436732)),
    (191810, 5397.108, 2841.54, 425.9014, 3.141593, (0.0, 0.0, -1.0, 0.0)),
    (192829, 5440.379, 2840.493, 430.2816, -1.832595, (0.0, 0.0, -0.7933531, 0.6087617)),
]


def wintergrasp_engineers(db, target):
    """Wintergrasp's engineers (the Gnomish Engineer, the Alliance's; the Goblin Mechanic, the Horde's) build a vehicle
    for one of rank in the battle while the side is under its cap: a Catapult for a Corporal or First Lieutenant, a
    Demolisher or a Siege Engine for a First Lieutenant (the ranks: 3.3.5a Spell.dbc). Their options show by our own
    conditions (the rank's aura; world PvP's `CONDITION_PVP_SCRIPT` on zone 4197, the side may build), and choosing
    one has the player cast the Build spell (the summon at the workshop's Control Arms)."""
    conditions = [
        (4197010, 38, 4197, 0, 'Wintergrasp: the Alliance may build a vehicle'),
        (4197011, 38, 4197, 1, 'Wintergrasp: the Horde may build a vehicle'),
        (4197012, 1, 55629, 0, 'Wintergrasp: a First Lieutenant'),
        (4197013, 1, 33280, 0, 'Wintergrasp: a Corporal'),
        (4197014, -2, 4197012, 4197013, 'Wintergrasp: a Corporal or First Lieutenant'),
        (4197015, -1, 4197014, 4197010, 'Wintergrasp: an Alliance Catapult'),
        (4197016, -1, 4197012, 4197010, 'Wintergrasp: an Alliance Demolisher or Siege Engine'),
        (4197017, -1, 4197014, 4197011, 'Wintergrasp: a Horde Catapult'),
        (4197018, -1, 4197012, 4197011, 'Wintergrasp: a Horde Demolisher or Siege Engine'),
    ]
    for id, type, v1, v2, comment in conditions:
        db.run(f'REPLACE INTO {target}.world_condition (id, type, value_1, value_2, value_3, value_4, flags, comment) '
               f"VALUES ({id}, {type}, {v1}, {v2}, 0, 0, 0, '{comment}')")
    # menu, option, condition, script, the Build spell
    options = [(9923, 0, 4197015, 4197101, 56663), (9923, 1, 4197016, 4197102, 56575),
               (9923, 2, 4197016, 4197103, 56661), (9904, 0, 4197017, 4197101, 56663),
               (9904, 1, 4197018, 4197102, 56575), (9904, 2, 4197018, 4197104, 61408)]
    for menu, option, condition, script, spell in options:
        db.run(f"REPLACE INTO {target}.db_script (kind, id, step, delay, priority, command, data_long_1, data_long_2, "
               f"data_long_3, buddy_creature_def_id, search_radius, data_flags, data_int_1, data_int_2, data_int_3, "
               f"data_int_4, x, y, z, orientation, condition_id, comment) VALUES ('gossip', {script}, 0, 0, 0, 15, "
               f"{spell}, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 'Wintergrasp: the player builds its vehicle')")
        db.run(f'UPDATE {target}.gossip_menu_option SET condition_id = {condition}, action_script_id = {script} '
               f'WHERE menu_id = {menu} AND id = {option}')


# Wintergrasp's cannons (Wintergrasp Tower Cannon 28366, a vehicle): the keep's fifteen on its walls and two on each
# of its four towers, and the southern towers' (TrinityCore 3.3.5 `WGTurret`, `TowerCannon`; its Shadowsight list
# repeats Flamewatch's top cannon, kept once here as Flamewatch's). Its tower (0: the keep's walls), x, y, z, o. A battle
# summons them (event script 4197200, started by world PvP) for its thirty minutes; world PvP gives each its side's
# faction and takes away a fallen tower's and all at the end.
WINTERGRASP_CANNONS = [
    (0, 5391.19, 3060.8, 419.616, 1.69557),
    (0, 5266.75, 2976.5, 421.067, 3.20354),
    (0, 5234.86, 2948.8, 420.88, 1.61311),
    (0, 5323.05, 2923.7, 421.645, 1.5817),
    (0, 5363.82, 2923.87, 421.709, 1.60527),
    (0, 5264.04, 2861.34, 421.587, 3.21142),
    (0, 5264.68, 2819.78, 421.656, 3.15645),
    (0, 5322.16, 2756.69, 421.646, 4.69978),
    (0, 5363.78, 2756.77, 421.629, 4.78226),
    (0, 5236.2, 2732.68, 421.649, 4.72336),
    (0, 5265.02, 2704.63, 421.7, 3.12507),
    (0, 5350.87, 2616.03, 421.243, 4.72729),
    (0, 5390.95, 2615.5, 421.126, 4.6409),
    (0, 5148.8, 2820.24, 421.621, 3.16043),
    (0, 5147.98, 2861.93, 421.63, 3.18792),
    (190221, 5255.88, 3047.63, 438.499, 3.13677),
    (190221, 5280.9, 3071.32, 438.499, 1.62879),
    (190373, 5138.59, 2935.16, 439.845, 3.11723),
    (190373, 5163.06, 2959.52, 439.846, 1.47258),
    (190377, 5163.84, 2723.74, 439.844, 1.3994),
    (190377, 5139.69, 2747.4, 439.844, 3.17221),
    (190378, 5278.21, 2607.23, 439.755, 4.71944),
    (190378, 5255.01, 2631.98, 439.755, 3.15257),
    (190356, 4537.380371, 3599.531738, 402.886993, 3.998462),
    (190356, 4581.497559, 3604.087158, 402.886963, 5.651723),
    (190356, 4581.895996, 3626.438477, 426.539062, 0.117806),
    (190357, 4421.640137, 2799.935791, 412.63092, 5.459298),
    (190357, 4420.263184, 2845.340332, 412.630951, 0.742197),
    (190357, 4423.430664, 2822.762939, 436.283142, 6.223487),
    (190357, 4397.825684, 2847.629639, 436.283325, 1.57943),
    (190357, 4398.814941, 2797.266357, 436.283051, 4.703747),
    (190358, 4448.138184, 1974.998779, 441.995911, 1.967238),
    (190358, 4448.713379, 1955.148682, 441.995178, 0.380733),
    (190358, 4469.448242, 1966.623779, 465.647217, 1.153573),
    (190358, 4481.996582, 1933.658325, 465.647186, 5.873029),
]
WINTERGRASP_CANNON_EVENT = 4197200


def wintergrasp_cannons(db, target):
    """Wintergrasp's cannons: the event script that summons them for a battle (`WINTERGRASP_CANNONS`)."""
    db.run(f"DELETE FROM {target}.db_script WHERE kind = 'event' AND id = {WINTERGRASP_CANNON_EVENT}")
    for step, (tower, x, y, z, o) in enumerate(WINTERGRASP_CANNONS):
        db.run(f"INSERT INTO {target}.db_script (kind, id, step, delay, priority, command, data_long_1, data_long_2, "
               f"data_long_3, buddy_creature_def_id, search_radius, data_flags, data_int_1, data_int_2, data_int_3, "
               f"data_int_4, x, y, z, orientation, condition_id, comment) VALUES ('event', {WINTERGRASP_CANNON_EVENT}, "
               f"{step}, 0, 0, 10, 28366, 1800000, 0, 0, 0, 0, 0, 0, 0, 0, {x}, {y}, {z}, {o}, 0, "
               f"'Wintergrasp: a cannon for the battle (tower {tower})')")


def wintergrasp_buildings(db, target):
    """Wintergrasp's buildings (`dmangos.world.events.wintergrasp`) where TARGET has none of that entry, and the Titan
    Relic: always there, taken only in battle once the vault's gate is down. A battle rebuilds them; they do not
    respawn."""
    added = 0
    for entry, x, y, z, o, (r0, r1, r2, r3) in WINTERGRASP_BUILDINGS:
        if db.run(f'SELECT 1 FROM {target}.gameobject_spawn WHERE def_id = {entry} AND map = 571'):
            continue
        spawn = int(db.run(f'SELECT MAX(id) + 1 FROM {target}.gameobject_spawn')[0][0])
        db.run(f'INSERT INTO {target}.gameobject_spawn (id, def_id, map, spawn_mask, x, y, z, orientation, rotation_0, '
               f'rotation_1, rotation_2, rotation_3, respawn_min_seconds, respawn_max_seconds, phase_mask) VALUES '
               f'({spawn}, {entry}, 571, 1, {x}, {y}, {z}, {o}, {r0}, {r1}, {r2}, {r3}, 0, 0, 1)')
        added += 1
    print(f'Wintergrasp: {added} of its buildings placed')


def essence_of_wintergrasp(db, target):
    """Essence of Wintergrasp (57940, all over Northrend; 58045) is the side's that holds Wintergrasp, and not while
    it is fought for (its text: the holders' reward; TrinityCore decides it in code). Here it is data: the world
    states that say who holds it, shown only between battles (3803 the Alliance, 3802 the Horde; WorldStateUI.dbc),
    and the player's side. Our own condition rows, 4197001 on. The Vault of Archavon's door takes the same."""
    rows = [
        (4197001, 42, 3803, 1, 1, 'Wintergrasp held by the Alliance, no battle'),
        (4197002, 42, 3802, 1, 1, 'Wintergrasp held by the Horde, no battle'),
        (4197003, -1, 4, 4197001, 0, 'Alliance Player AND Wintergrasp the Alliance\'\'s'),
        (4197004, -1, 3, 4197002, 0, 'Horde Player AND Wintergrasp the Horde\'\'s'),
        (4197005, -2, 4197003, 4197004, 0, 'Essence of Wintergrasp: the side that holds it'),
    ]
    for id, type, v1, v2, v3, comment in rows:
        db.run(f'REPLACE INTO {target}.world_condition (id, type, value_1, value_2, value_3, value_4, flags, comment) '
               f"VALUES ({id}, {type}, {v1}, {v2}, {v3}, 0, 0, '{comment}')")
    db.run(f'UPDATE {target}.area_spell SET condition_id = 4197005 WHERE spell IN (57940, 58045)')
    # The Vault of Archavon's way in (area trigger 5258) is the same side's, between battles (patch 3.0.2: "The
    # controlling faction will also have access to a raid instance").
    db.run(f'UPDATE {target}.area_trigger_teleport SET condition_id = 4197005 WHERE area_trigger_id = 5258')


def spell_clicks(db, source, target):
    """TrinityCore's spell clicks (`npc_spellclick_spells`) of the creatures TARGET has and has none of: the server
    leaves a vehicle's (it makes none yet)."""
    add(db, source, target, 'spell_click', {
        'creature_def_id': 't.npc_entry', 'spell_id': 't.spell_id', 'cast_flags': 't.cast_flags',
        'user_type': 't.user_type'},
        f'{source}.npc_spellclick_spells t', f't.npc_entry IN (SELECT id FROM {target}.creature_def) '
        f'AND t.npc_entry NOT IN (SELECT creature_def_id FROM {target}.spell_click)')


def discoveries(db, source, target):
    """TrinityCore's discoveries (`skill_discovery_template`) of the recipes TARGET has none of, with the skill value
    each needs (3.3.5a's Northrend research)."""
    add(db, source, target, 'skill_discovery', {
        'spell_id': 't.spellId', 'required_spell': 't.reqSpell', 'chance': 't.chance',
        'required_skill_value': 't.reqSkillValue'},
        f'{source}.skill_discovery_template t', f't.spellId NOT IN (SELECT spell_id FROM {target}.skill_discovery)')


def icon_names(db, source, target):
    """Every creature's and game object's cursor icon (`IconName`) and a game object's cast bar caption, TrinityCore's
    (migration 20): those of TBC-DB's kinds too."""
    db.run(f'UPDATE {target}.creature_def d JOIN {source}.creature_template t ON t.entry = d.id '
           f'SET d.icon_name = IFNULL(t.IconName, \'\')')
    db.run(f'UPDATE {target}.gameobject_def d JOIN {source}.gameobject_template t ON t.entry = d.id '
           f'SET d.icon_name = IFNULL(t.IconName, \'\'), d.cast_bar_caption = IFNULL(t.castBarCaption, \'\')')
    print('creature_def, gameobject_def: icon names and cast bar captions')


def difficulty_entries(db, source, target):
    """A creature's template in each other difficulty: a dungeon's heroic copy or a raid's 25-player one
    (TrinityCore's `difficulty_entry_1`, our `heroic_entry`), a raid's 10- and 25-player heroic copies (`_2`, `_3`:
    `heroic_10_entry`, `heroic_25_entry`)."""
    for theirs, ours in (('difficulty_entry_1', 'heroic_entry'), ('difficulty_entry_2', 'heroic_10_entry'),
                         ('difficulty_entry_3', 'heroic_25_entry')):
        db.run(f'UPDATE {target}.creature_def d JOIN {source}.creature_template t ON t.entry = d.id '
               f'SET d.{ours} = t.{theirs} WHERE t.{theirs} <> 0 AND d.{ours} = 0 '
               f'AND t.{theirs} IN (SELECT id FROM {target}.creature_def)')
    print('creature_def: heroic, 25-player and heroic raid templates')


def achievement_rewards(db, source, target):
    """TrinityCore's achievement rewards (`achievement_reward`): titles, and items or letters by mail, those TARGET
    has none of."""
    add(db, source, target, 'achievement_reward', {
        'achievement_id': 't.ID', 'title_alliance': 't.TitleA', 'title_horde': 't.TitleH', 'item_id': 't.ItemID',
        'sender': 't.Sender', 'subject': "IFNULL(t.Subject, '')", 'body': 't.Body',
        'mail_template_id': 't.MailTemplateID'},
        f'{source}.achievement_reward t', f't.ID NOT IN (SELECT achievement_id FROM {target}.achievement_reward)')



def achievement_conditions(db, source, target):
    """TrinityCore's achievement criteria conditions (`achievement_criteria_data`), those TARGET has none of."""
    add(db, source, target, 'achievement_criterion_condition', {
        'criterion_id': 't.criteria_id', 'type': 't.type', 'value_1': 't.value1', 'value_2': 't.value2',
        'script_name': 't.ScriptName'},
        f'{source}.achievement_criteria_data t', f't.criteria_id NOT IN '
        f'(SELECT criterion_id FROM {target}.achievement_criterion_condition)')



# TrinityCore's `TempSummonType` (ObjectDefines.h) as ours (`TempSpawnType`, creatures/creature.d): timed or dead,
# timed or corpse, timed, timed out of combat, corpse, corpse timed, dead, manual.
SUMMON_TYPE = ('CASE t.summontype WHEN 1 THEN 6 WHEN 2 THEN 7 WHEN 3 THEN 4 WHEN 4 THEN 5 WHEN 5 THEN 2 WHEN 6 THEN 3 '
               'WHEN 7 THEN 1 ELSE 0 END')


def vehicle_accessories(db, source, target):
    """TrinityCore's vehicles' accessories (`vehicle_template_accessory`) and the spells on their bars
    (`creature_template_spell`), of the creatures TARGET has, those it has none of."""
    add(db, source, target, 'vehicle_accessory', {
        'creature_def_id': 't.entry', 'seat': 't.seat_id', 'accessory_creature_def_id': 't.accessory_entry',
        'minion': 't.minion', 'summon_type': SUMMON_TYPE, 'summon_timer_ms': 't.summontimer',
        'description': 'LEFT(t.description, 255)'},
        f'{source}.vehicle_template_accessory t', f't.entry IN (SELECT id FROM {target}.creature_def) AND t.entry NOT IN '
        f'(SELECT creature_def_id FROM {target}.vehicle_accessory)')
    add(db, source, target, 'vehicle_spell', {'creature_def_id': 't.CreatureID', 'slot': 't.`Index`', 'spell_id': 't.Spell'},
        f'{source}.creature_template_spell t', f't.CreatureID IN (SELECT id FROM {target}.creature_def WHERE vehicle_id <> 0) '
        f'AND t.CreatureID NOT IN (SELECT creature_def_id FROM {target}.vehicle_spell)')



def totem_spells(db, source, target):
    """TrinityCore's totems' spells (`creature_template_spell`: a totem's first is the aura it stands with, Healing
    Stream Totem IX's 58765), of the totems TARGET has (creature type 11), those it has none of: 3.3.5a's own ranks
    (Healing Stream VII to IX, Searing VIII to X, Totem of Wrath II to IV, ...). Other creatures' are left alone."""
    slot = ('IFNULL((SELECT u.Spell FROM {source}.creature_template_spell u WHERE u.CreatureID = t.CreatureID '
            'AND u.`Index` = %d), 0)')
    add(db, source, target, 'creature_def_spells',
        {'creature_def_id': 't.CreatureID', 'set_id': '0', 'spell_1': 't.Spell', 'spell_2': slot % 1,
         'spell_3': slot % 2, 'spell_4': slot % 3},
        f'{source}.creature_template_spell t', f't.`Index` = 0 AND t.CreatureID IN '
        f'(SELECT id FROM {target}.creature_def WHERE creature_type = 11) AND t.CreatureID NOT IN '
        f'(SELECT creature_def_id FROM {target}.creature_def_spells)', label='totem spells')


def dungeon_finder_rewards(db, source, target):
    """TrinityCore's random dungeons' daily rewards (`lfg_dungeon_rewards`), those TARGET has none of, of quests it
    has."""
    add(db, source, target, 'dungeon_finder_reward',
        {'dungeon_id': 't.dungeonId', 'max_level': 't.maxLevel', 'first_quest_id': 't.firstQuestId',
         'other_quest_id': 't.otherQuestId'},
        f'{source}.lfg_dungeon_rewards t', f't.dungeonId NOT IN (SELECT dungeon_id FROM {target}.dungeon_finder_reward) '
        f'AND t.firstQuestId IN (SELECT id FROM {target}.quest)')

# 3.3.5a's Dalaran Sewers (BattlemasterList 10, map 617): its gates (event 254, closed until the start) and its Shadow
# Sight buffs (event 253), which TrinityCore spawns from its code (`BattlegroundDS::SetupBattleground`: the cores'
# estimate): template, x, y, z, orientation, rotation, event.
DALARAN_SEWERS = ((192642, 1350.95, 817.2, 20.8096, 3.15, (0, 0, 0.99627, 0.0862864), 254),
                  (192643, 1232.65, 764.913, 20.0729, 6.3, (0, 0, 0.0310211, -0.999519), 254),
                  (184663, 1291.7, 813.424, 7.11472, 4.64562, (0, 0, 0.730314, -0.683111), 253),
                  (184664, 1291.7, 768.911, 7.11472, 1.55194, (0, 0, 0.700409, 0.713742), 253))


def dalaran_sewers(db, source, target):
    """Dalaran Sewers as an arena: its template (our arenas' team sizes and levels to 80, TrinityCore's start points,
    `WorldSafeLocs.dbc` 1362 and 1363) and the objects of `DALARAN_SEWERS`, once."""
    if not db.run(f'SELECT 1 FROM {target}.battleground WHERE id = 10'):
        db.run(f'INSERT INTO {target}.battleground (id, min_players_per_team, max_players_per_team, min_level, '
               f'max_level, alliance_start_location, horde_start_location, start_max_distance, '
               f'player_skin_reference_loot_id) SELECT 10, min_players_per_team, max_players_per_team, min_level, 80, '
               f't.AllianceStartLoc, t.HordeStartLoc, 0, 0 FROM {target}.battleground b JOIN '
               f'{source}.battleground_template t ON t.ID = 10 WHERE b.id = 4')
    if db.run(f'SELECT 1 FROM {target}.gameobject_spawn WHERE map = 617'):
        return
    for entry, x, y, z, o, (r0, r1, r2, r3), event in DALARAN_SEWERS:
        spawn = int(db.run(f'SELECT MAX(id) + 1 FROM {target}.gameobject_spawn')[0][0])
        respawn = 86400 if event == 254 else 150
        db.run(f'INSERT INTO {target}.gameobject_spawn (id, def_id, map, spawn_mask, x, y, z, orientation, rotation_0, '
               f'rotation_1, rotation_2, rotation_3, respawn_min_seconds, respawn_max_seconds, phase_mask) VALUES '
               f'({spawn}, {entry}, 617, 1, {x}, {y}, {z}, {o}, {r0}, {r1}, {r2}, {r3}, {respawn}, {respawn}, 1)')
        db.run(f'INSERT INTO {target}.gameobject_spawn_battleground VALUES ({spawn}, {event}, 0)')
    print('battleground: Dalaran Sewers, its gates and buffs')


def dual_spec_option(db, source, target):
    """The class trainers' "Dual Talent Specialization": TrinityCore's option of type 20 on a trainer's menu, which
    leads to menu 10371, whose option of type 18 buys it. Ours: a gossip option (1) on each of our menus TrinityCore
    gives it to, and our option 18 (`GossipOption.learnDualSpec`, shown to a player of the trainer's class, from
    level 40, with one group) in 10371, its price box as TrinityCore's; ours charges at the option."""
    db.run(f'DELETE FROM {target}.gossip_menu_option WHERE action_menu_id = 10371 OR menu_id = 10371')
    rows = db.run(f'SELECT DISTINCT t.MenuID FROM {source}.gossip_menu_option t WHERE t.OptionType = 20 AND '
                  f't.ActionMenuID = 10371 AND t.MenuID IN (SELECT menu_id FROM {target}.gossip_menu_option)')
    for (menu,) in rows:
        free = int(db.run(f'SELECT MAX(id) + 1 FROM {target}.gossip_menu_option WHERE menu_id = {menu}')[0][0])
        db.run(f'INSERT INTO {target}.gossip_menu_option (menu_id, id, option_icon, option_text, option_broadcast_text_id, '
               f'option_id, npc_flag, action_menu_id) SELECT {menu}, {free}, OptionIcon, OptionText, '
               f'OptionBroadcastTextID, 1, 1, 10371 FROM {source}.gossip_menu_option WHERE MenuID = {menu} AND '
               f'OptionType = 20 AND ActionMenuID = 10371 LIMIT 1')
    db.run(f'INSERT INTO {target}.gossip_menu_option (menu_id, id, option_icon, option_text, option_broadcast_text_id, '
           f'option_id, npc_flag, box_copper, box_text) SELECT 0 + MenuID, OptionID, OptionIcon, OptionText, '
           f'OptionBroadcastTextID, 18, 16, BoxMoney, BoxText FROM {source}.gossip_menu_option '
           f'WHERE MenuID = 10371 AND OptionType = 18')
    print(f'gossip_menu_option: dual specialization on {len(rows)} trainer menus')


def quest_pois(db, source, target):
    """TrinityCore's quest map points of interest (`quest_poi`, `quest_poi_points`) of the quests TARGET has and has
    none of."""
    add(db, source, target, 'quest_poi', {
        'quest_id': 't.QuestID', 'id': 't.id', 'objective_index': 't.ObjectiveIndex', 'map_id': 't.MapID',
        'world_map_area_id': 't.WorldMapAreaId', 'floor': 't.Floor', 'priority': 't.Priority', 'flags': 't.Flags'},
        f'{source}.quest_poi t', f't.QuestID IN (SELECT id FROM {target}.quest) '
        f'AND t.QuestID NOT IN (SELECT quest_id FROM {target}.quest_poi)')
    add(db, source, target, 'quest_poi_point', {
        'quest_id': 't.QuestID', 'poi_id': 't.Idx1', 'idx': 't.Idx2', 'x': 't.X', 'y': 't.Y'},
        f'{source}.quest_poi_points t', f't.QuestID IN (SELECT id FROM {target}.quest) '
        f'AND t.QuestID NOT IN (SELECT quest_id FROM {target}.quest_poi_point)')


def death_knights(db, source, target):
    """3.3.5a's Death Knights (class 6), whom TBC-DB has no rows for: TrinityCore's start in Acherus by race, its
    skills of the class (a row of several classes, ours as the class's own), and its action bars. Their spells come
    from those skills (`SkillLineAbility`), their gear from `CharStartOutfit.dbc`; their talent points from their quests
    (`quest.reward_talents`)."""
    death_knight = 6
    add(db, source, target, 'player_create', {
        'race': 't.race', 'class': 't.class', 'map': 't.map', 'zone': 't.zone', 'x': 't.position_x',
        'y': 't.position_y', 'z': 't.position_z', 'orientation': 't.orientation'},
        f'{source}.playercreateinfo t', f't.class = {death_knight} AND (t.race, t.class) NOT IN '
        f'(SELECT race, class FROM {target}.player_create)', 'player_create (Death Knights)')
    add(db, source, target, 'player_create_skill', {
        'race_mask': 't.raceMask', 'class_mask': str(1 << (death_knight - 1)), 'skill': 't.skill', 'step': 't.rank',
        'note': "LEFT(IFNULL(t.comment, ''), 255)"},
        f'{source}.playercreateinfo_skills t', f't.classMask & {1 << (death_knight - 1)} AND t.skill NOT IN '
        f'(SELECT skill FROM {target}.player_create_skill WHERE class_mask & {1 << (death_knight - 1)})',
        'player_create_skill (Death Knights)')
    add(db, source, target, 'player_create_action', {
        'race': 't.race', 'class': 't.class', 'button': 't.button', 'action': 't.action', 'type': 't.type'},
        f'{source}.playercreateinfo_action t', f't.class = {death_knight} AND (t.race, t.class) NOT IN '
        f'(SELECT race, class FROM {target}.player_create_action)', 'player_create_action (Death Knights)')
    # The talent points their quests give, on the quests TARGET has already.
    db.run(f'UPDATE {target}.quest d JOIN {source}.quest_template q ON q.ID = d.id SET d.reward_talents = q.RewardTalents '
           'WHERE q.RewardTalents > 0')


# The tables of levels, replaced whole by TrinityCore's (3.3.5a's go to level 80, and its experience differs from
# 2.4.3's below 70 as well): ours, theirs, our columns from theirs.
LEVELS = (('player_xp_for_level', 'player_xp_for_level', {'level': 'Level', 'xp_for_next_level': 'Experience'}),
          ('player_level_stats', 'player_levelstats', {'race': 'race', 'class': 'class', 'level': 'level',
                                                       'strength': 'str', 'agility': 'agi', 'stamina': 'sta',
                                                       'intellect': 'inte', 'spirit': 'spi'}),
          ('player_class_level_stats', 'player_classlevelstats', {'class': 'class', 'level': 'level',
                                                                  'base_health': 'basehp', 'base_mana': 'basemana'}),
          ('exploration_xp', 'exploration_basexp', {'level': 'level', 'base_xp': 'basexp'}))


def levels(db, source, target):
    for ours, theirs, columns in LEVELS:
        db.run(f'DELETE FROM {target}.{ours}')
        add(db, source, target, ours, columns, f'{source}.{theirs}', '1', f'{ours} (replaced)')


def preferred(db, source, target):
    """The creature kinds, items and quests both have: TrinityCore's values (`prefer`). Before anything is added."""
    prefer(db, target, 'creature_def', {c: v.replace('{source}', source) for c, v in CREATURE.items()},
           f'{source}.creature_template t '
           f'JOIN {source}.creature_classlevelstats slow ON slow.level = t.minlevel AND slow.class = t.unit_class '
           f'JOIN {source}.creature_classlevelstats shigh ON shigh.level = t.maxlevel AND shigh.class = t.unit_class '
           f'LEFT JOIN {source}.creature_template_movement m ON m.CreatureId = t.entry',
           f't.entry IN (SELECT id FROM {target}.creature_def)', 't.entry')
    prefer(db, target, 'item_def', item_columns(db, source), f'{source}.item_template t',
           f't.entry IN (SELECT id FROM {target}.item_def)', 't.entry')
    columns = quest_columns()
    del columns['required_condition']  # (ours stays: TrinityCore's conditions are made later, see `old_conditions`)
    # Ours may have special flags of its own past TrinityCore's two (repeatable, explore or event).
    columns['special_flags'] = f"(SELECT y.special_flags & ~3 FROM {target}.quest y WHERE y.id = q.ID) | ({columns['special_flags']})"
    prefer(db, target, 'quest', columns, quest_rows(source),
           f'q.ID IN (SELECT id FROM {target}.quest) AND q.RequiredItemId5 = 0 AND q.RequiredItemId6 = 0 '
           'AND q.RequiredPlayerKills = 0', 'q.ID')


# For each kind of placement: what points to one by its number (a placement that goes takes its rows here with it),
# how near two must stand to be the same, which ones database scripts name by number, and what a pair takes from
# TrinityCore's.
SPAWNS = {
    'creature': dict(
        links=(('creature_spawn_addon', 'creature_spawn_id'), ('creature_spawn_battleground', 'creature_spawn_id'),
               ('creature_spawn_data', 'creature_spawn_id'), ('creature_spawn_entry', 'creature_spawn_id'),
               ('creature_spawn_gossip', 'creature_spawn_id'), ('creature_spawn_link', 'creature_spawn_id'),
               ('creature_spawn_link', 'master_creature_spawn_id'), ('creature_spawn_waypoint', 'creature_spawn_id'),
               ('game_event_creature', 'creature_spawn_id'), ('game_event_creature_data', 'creature_spawn_id'),
               ('pool_creature', 'creature_spawn_id')),
        near='5 + 2 * GREATEST(o.wander_distance, t.wander_distance)',
        same=12,
        # Not where one of TrinityCore's stands (it may number the same creature otherwise: Darkwater Crocolisk), nor
        # what is over on 3.3.5a: the Scourge Invasion's necropolises, the war effort's Qiraji, 2.4.3's daily images.
        stays='o.def_id NOT IN (16356, 16386, 16398, 16401, 16421, 15743, 15744, 24412) AND NOT EXISTS (SELECT 1 FROM {source}.creature x WHERE x.map = o.map AND x.phaseMask & 1 '
              'AND ABS(x.position_x - o.x) < 2 AND ABS(x.position_y - o.y) < 2)',
        # A buddy named by number (ScriptFlag.buddyByGuid).
        named='o.id IN (SELECT search_radius FROM {target}.db_script WHERE data_flags & 16)',
        sets='x.wander_distance = t.wander_distance, '
             'x.movement_type = IF(x.movement_type = 2, 2, IF(t.MovementType = 1 AND t.wander_distance > 0, 1, 0))'),
    'gameobject': dict(
        links=(('game_event_gameobject', 'gameobject_spawn_id'), ('gameobject_spawn_addon', 'gameobject_spawn_id'),
               ('gameobject_spawn_battleground', 'gameobject_spawn_id'), ('gameobject_spawn_entry', 'gameobject_spawn_id'),
               ('pool_gameobject', 'gameobject_spawn_id')),
        near='5',
        same=5, stays='o.def_id NOT IN (SELECT id FROM {target}.gameobject_def WHERE type IN (3, 25))',
        # A buddy named by number, or the object of a respawn, open door, close door or despawn step (9, 11, 12, 40).
        named='(o.id IN (SELECT search_radius FROM {target}.db_script WHERE data_flags & 16) '
              'OR o.id IN (SELECT data_long_1 FROM {target}.db_script WHERE command IN (9, 11, 12, 40)))',
        sets=', '.join(f'x.rotation_{i} = t.rotation{i}' for i in range(4))),
}


EVENT = 2000  # an event of TrinityCore's that ours have no like of: its number plus this (ours go to 1,003)
# 3.3.5a's last arena season, whose vendors stand all year; the earlier seasons' are gone (TrinityCore: one season's
# event is on at a time, by its configuration).
ARENA_SEASON = 'Arena Season 8'
# Ours by name, where the holiday (Holidays.dbc) does not say: TrinityCore's description, ours.
EVENT_NAMES = {
    'Nights': 'Night Time', 'Noblegarden': 'Noblegarden', 'Arena Tournament': 'Arena Tournament',
    'Edge of Madness, Gri\'lek': "Zul'Gurub - Edge of Madness (Gri'lek)",
    'Edge of Madness, Hazza\'rah': "Zul'Gurub - Edge of Madness (Hazza'rah)",
    'Edge of Madness, Renataki': "Zul'Gurub - Edge of Madness (Renataki)",
    'Edge of Madness, Wushoolay': "Zul'Gurub - Edge of Madness (Wushoolay)",
    'Stranglethorn Fishing Extravaganza Announce': 'Stranglethorn Fishing Extravaganza - Announce',
    'Stranglethorn Fishing Extravaganza Turn-ins': 'Stranglethorn Fishing Extravaganza - Turn-in',
    'Darkmoon Faire Building (Elwynn Forest)': 'Darkmoon Faire (Elwynn Forest) - Building Stage 1',
    'Darkmoon Faire Building (Mulgore)': 'Darkmoon Faire (Mulgore) - Building Stage 1',
    'Darkmoon Faire Building (Terokkar Forest)': 'Darkmoon Faire (Terokkar Forest) - Building Stage 1',
    **{f'Brew of the Month {m}': f'Brew of the Month - {m}' for m in (
        'January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November',
        'December')},
}


def events(db, source, target):
    """The added placements' events (`game_event_creature`, `game_event_gameobject`: a negative event, away while it
    is on). Each of TrinityCore's events is one of ours of its name (EVENT_NAMES), or of its holiday, or else comes as
    a new one (EVENT plus its number) with TrinityCore's dates; one TrinityCore turns on by hand or by a world state
    (no dates, or a world event's) never starts by itself here. Arena seasons: ARENA_SEASON's placements stand all
    year, and those away in it too; the other seasons' go, unless they were away in them."""
    ours = db.run(f'SELECT id, holiday, description FROM {target}.game_event')
    by_holiday = {}
    for i, h, _ in ours:
        if h != '0':
            by_holiday.setdefault(h, []).append(i)
    by_name = {d: i for i, _, d in ours}
    seasons, mapped, made = {}, {}, []
    for e, h, d, start, end, occurence, length, world in db.run(
            f'SELECT eventEntry, holiday, description, IFNULL(start_time, \'\'), IFNULL(end_time, \'\'), occurence, '
            f'length, world_event FROM {source}.game_event'):
        if d.startswith('Arena Season '):
            seasons[e] = d == ARENA_SEASON
        elif EVENT_NAMES.get(d.strip(), d.strip()) in by_name:  # (first: a Faire's building shares its holiday)
            mapped[e] = by_name[EVENT_NAMES.get(d.strip(), d.strip())]
        elif len(by_holiday.get(h, [])) == 1:
            mapped[e] = by_holiday[h][0]
        else:
            mapped[e] = str(EVENT + int(e))
            dated = start and end and world == '0' and occurence != '0' and length != '0'
            made.append((mapped[e], 1 if dated else 0, occurence, length, h, d.strip(), start, end, dated))
    for i, kind, occurence, length, h, d, start, end, dated in made:
        name = d.replace('\\', '\\\\').replace("'", "\\'")
        db.run(f'INSERT INTO {target}.game_event (id, schedule_type, occurrence, length, holiday, linked_to, description) '
               f"VALUES ({i}, {kind}, {occurence}, {length}, {h}, 0, '{name}')")
        if dated:
            db.run(f"INSERT INTO {target}.game_event_time VALUES ({i}, '{start}', '{end}')")
    print(f'game_event: {len(made)} of TrinityCore\'s added, {len(mapped) - len(made)} are ours already')
    for kind, table, spawns in (('creature', 'creature', 'added_spawn'), ('gameobject', 'gameobject', 'added_object')):
        links = f'{source}.game_event_{table} g JOIN {target}.{spawns} s ON s.guid = g.guid'
        # The seasons: placements of an ended one, or away in the last, go; the rest of theirs stand unlinked.
        gone = ' OR '.join(f'g.eventEntry = {e if not last else -int(e)}' for e, last in seasons.items()) or '0'
        removed = db.run(f'SELECT s.id FROM {links} WHERE {gone}')
        if removed:
            ids = ', '.join(r[0] for r in removed)
            for t, column in SPAWNS[kind]['links']:
                db.run(f'DELETE FROM {target}.{t} WHERE {column} IN ({ids})')
            db.run(f'DELETE FROM {target}.{kind}_spawn WHERE id IN ({ids})')
        case = ' '.join(f'WHEN {e} THEN {i}' for e, i in mapped.items())
        added = add(db, source, target, f'game_event_{kind}', {
            # (DISTINCT: two of TrinityCore's events may be one of ours)
            f'{kind}_spawn_id': 'DISTINCT s.id', 'game_event_id': f'SIGN(g.eventEntry) * (CASE ABS(g.eventEntry) {case} END)'},
            links, f'ABS(g.eventEntry) IN ({", ".join(mapped)})', f'game_event_{kind} (added placements)')
        print(f'{kind} placements of an arena season over: {len(removed)} gone')
    return mapped


CONDITION = 1000000  # a condition made from TrinityCore's: its number from here (ours go to 28,022)


class Conditions:
    """TrinityCore's conditions (`conditions`) on the player, as ours (`world_condition`): each of a source's else
    groups (`ElseGroup`) its terms all together (our -1), the groups any one (our -2), a negative term ours reversed
    (flags 1). Ours of a like row are made once. A source is None if one of its terms has no like here: an achievement,
    a map, a phase, drunkenness, a target other than the player (ConditionTarget), a reference; so is a quest's failed
    state alone. TrinityCore's ConditionMgr.h and its wiki's `conditions` page are the meanings."""

    def __init__(self, events):
        self.events, self.rows, self.made = events, [], {}

    def make(self, kind, v1=0, v2=0, v3=0, v4=0, flags=0):
        key = (kind, v1, v2, v3, v4, flags)
        if key not in self.made:
            self.made[key] = CONDITION + len(self.rows)
            self.rows.append((self.made[key], *key))
        return self.made[key]

    def joined(self, kind, ids):
        """`ids` all (-1) or any (-2) of them: ours joins up to four at once."""
        ids = sorted(set(ids))
        while len(ids) > 1:
            ids = [self.make(kind, *(ids[i:i + 4] + [0, 0])[:4]) if len(ids[i:i + 4]) > 1 else ids[i]
                   for i in range(0, len(ids), 4)]
        return ids[0]

    def quest_none(self, quest):  # (neither taken nor done)
        return self.joined(-1, [self.make(22, quest), self.make(9, quest, 0, flags=1)])

    def term(self, kind, v1, v2, v3, *, quest=False):
        if kind == 1:
            return self.make(1, v1, v2)
        if kind == 2:  # an item (in the bank too)
            return self.make(23 if v3 else 2, v1, max(v2, 1))
        if kind == 3:
            return self.make(3, v1)
        if kind in (4, 23):  # a zone, an area
            return self.make(4, v1, 0)
        if kind == 5:  # a reputation rank in a mask (0 hated to 7 exalted): ours a lowest and a highest
            ranks = [r for r in range(8) if v2 & (1 << r)]
            if not ranks or ranks != list(range(ranks[0], ranks[-1] + 1)):
                return None
            parts = ([self.make(5, v1, ranks[0])] if ranks[0] > 0 else []) + ([self.make(30, v1, ranks[-1])] if ranks[-1] < 7 else [])
            return self.joined(-1, parts) if parts else self.make(0)
        if kind == 6:  # a team, as a faction (469, 67)
            return self.make(6, v1)
        if kind == 7:
            return self.make(7, v1, v2)
        if kind == 8:
            return self.make(8, v1)
        if kind == 9:  # taken, not yet complete
            return self.make(9, v1, 1)
        if kind == 11:  # a world state of a value
            return self.make(42, v1, 1, v2)
        if kind == 12:
            return self.make(12, int(self.events[str(v1)])) if str(v1) in self.events else None
        if kind == 14:
            return self.quest_none(v1)
        if kind == 15:  # a class mask
            return self.make(14, 0, v1)
        if kind == 16:  # a race mask
            return self.make(14, v1, 0)
        if kind == 25:  # a spell known
            return self.make(17, v1, 0)
        if kind == 27:  # a level: equal, above, below, at least, at most (ours: equal, at least, at most)
            ours = {0: (v1, 0), 1: (v1 + 1, 1), 2: (v1 - 1, 2), 3: (v1, 1), 4: (v1, 2)}.get(v2)
            return self.make(15, *ours) if ours else None
        if kind == 28:  # complete, not yet rewarded
            return self.make(9, v1, 2)
        if kind == 29 and v3 == 0:  # a living creature of kind v1 within v2 yards
            return self.make(47 if quest else 37, v1, v2)
        if kind == 47:  # a quest's state in a mask: none 1, complete 2, taken 8, failed 32, rewarded 64
            parts = (([self.quest_none(v1)] if v2 & 1 else []) + ([self.make(9, v1, 2)] if v2 & 2 else [])
                     + ([self.make(9, v1, 1)] if v2 & 8 else []) + ([self.make(8, v1)] if v2 & 64 else []))
            return self.joined(-2, parts) if parts else None
        if quest:  # a quest's accept condition always has the player as its target
            if kind == 17:
                return self.make(44, v1)
            if kind == 19:
                return self.make(46, v1)
            if kind == 32:
                # The player's type mask includes object (1), unit (8) and player (16).
                always = self.make(0)
                return always if v1 & 0x19 else self.make(-3, always)
            if kind == 36:
                return self.make(-3, self.make(36))
            if kind == 43:
                return self.make(45, v1)
        return None

    def of(self, groups, *, quest=False):
        """Ours of a source's else groups ({group: [(kind, target, v1, v2, v3, negative)]}); None if one has no like."""
        anyof = []
        for _, terms in sorted(groups.items()):
            ids = []
            for kind, target, v1, v2, v3, negative in terms:
                one = None if target else self.term(kind, v1, v2, v3, quest=quest)
                if one is None:
                    return None
                ids.append(self.make(-3, one) if negative else one)
            anyof.append(self.joined(-1, ids))
        return self.joined(-2, anyof)


# The sources (TrinityCore's SourceTypeOrReferenceId) whose conditions come: the loot lists (LISTS), gossip menus'
# texts (14) and options (15), quests to take (19), and wares (23).
CONDITIONED = (1, 2, 3, 4, 5, 7, 8, 9, 10, 11, 12, 14, 15, 19, 23)


def conditions(db, source, target, events):
    """TrinityCore's conditions of CONDITIONED sources as ours (`Conditions`), and `trinity_condition`: each source
    (type, group, entry) with ours, or NULL where one of its terms has no like here (that row stays out). Ours are
    numbered in TrinityCore's order, so of a gossip menu's texts the last met wins, as in TrinityCore's."""
    sources = {}
    for src, group, entry, other, kind, target_, v1, v2, v3, negative in db.run(
            f'SELECT SourceTypeOrReferenceId, SourceGroup, SourceEntry, ElseGroup, ConditionTypeOrReference, '
            f'ConditionTarget, ConditionValue1, ConditionValue2, ConditionValue3, NegativeCondition FROM {source}.conditions '
            f'WHERE SourceTypeOrReferenceId IN ({", ".join(map(str, CONDITIONED))}) AND SourceId = 0'):
        key = (int(src), int(group), int(entry))
        sources.setdefault(key, {}).setdefault(int(other), []).append(
            (int(kind), int(target_), int(v1), int(v2), int(v3), negative != '0'))
    made = Conditions(events)
    ours = {key: made.of(groups) for key, groups in sorted(sources.items())}
    # Keep the generated IDs used by existing worlds and world fixes. Add newly supported quest rules after them.
    for key, groups in sorted(sources.items()):
        if key[0] == 19 and ours[key] is None:
            ours[key] = made.of(groups, quest=True)
    db.run(f'DROP TABLE IF EXISTS {target}.trinity_condition')
    db.run(f'CREATE TABLE {target}.trinity_condition (source_type int, source_group int, source_entry int, '
           f'condition_id int unsigned NULL, PRIMARY KEY (source_type, source_group, source_entry))')
    rows = [f'({k[0]}, {k[1]}, {k[2]}, {"NULL" if v is None else v})' for k, v in ours.items()]
    for i in range(0, len(rows), 5000):
        db.run(f'INSERT INTO {target}.trinity_condition VALUES ' + ', '.join(rows[i:i + 5000]))
    values = [f"({r[0]}, {r[1]}, {r[2]}, {r[3]}, {r[4]}, {r[5]}, {r[6]}, 'TrinityCore 3.3.5')" for r in made.rows]
    for i in range(0, len(values), 5000):
        db.run(f'INSERT INTO {target}.world_condition (id, type, value_1, value_2, value_3, value_4, flags, comment) '
               'VALUES ' + ', '.join(values[i:i + 5000]))
    kept = sum(v is not None for v in ours.values())
    print(f'world_condition: {len(made.rows)} made; {kept} of {len(ours)} conditioned sources (loot, gossip, wares) '
          f'have ours, {len(ours) - kept} stay out')


def conditioned(src, group, entry):
    """A join of TrinityCore's rows (`t`, `group` and `entry` its columns) to their conditions as ours (`k`), and the
    rule that keeps a row: none, or one of ours."""
    return (f' LEFT JOIN {{target}}.trinity_condition k ON k.source_type = {src} AND k.source_group = t.{group} '
            f'AND k.source_entry = t.{entry}', '(k.source_type IS NULL OR k.condition_id IS NOT NULL)')


def match_spawns(db, source, target, kind, maps, cmangos=None):
    """On the maps both have (`maps`), TrinityCore's placements of `kind` over ours (3.3.5a's sources before
    TBC-DB's).

    A placement of ours and one of TrinityCore's are the same if they are of the same kind (or one of the kinds ours
    picks from, `..._spawn_entry`) and stand near each other (SPAWNS' `near`). Each is paired once, nearest first. A
    pair keeps our number and what points to it, with TrinityCore's place and respawn (a creature: its wander too, but
    our path if it walks one). Ours left unpaired go, with what points to them; TrinityCore's left unpaired are added
    later, as on its new maps (`matched_{kind}` says which not to add). A game master's placements (FIRST and past)
    are not touched. One a database script names by its number is paired with one of its kind anywhere on the map, or
    else kept as it is, so the script still finds it.

    That TrinityCore lacks a placement does not mean that 3.3.5a does: it makes many in its code (a battleground's
    banners and gates, world PvP's capture points) and never had others. So a battleground's (`..._spawn_battleground`)
    always stay, and so do those of which `cmangos` has one of the kind as near (SPAWNS' `same`) if TrinityCore places
    none of the kind on the map (and no creature on that spot); not an event's (3.3.5a's holidays are TrinityCore's), nor a chest, herb or ore, nor old
    Naxxramas's. Kinds that a map loses altogether are listed: look whether the code here searches for them."""
    spec = SPAWNS[kind]
    named = spec['named'].format(target=target)

    def candidates(near, only):
        return db.run(
            f'SELECT o.id, t.guid, POW(t.position_x - o.x, 2) + POW(t.position_y - o.y, 2) AS d '
            f'FROM {target}.{kind}_spawn o '
            f'LEFT JOIN {target}.{kind}_spawn_entry e ON o.def_id = 0 AND e.{kind}_spawn_id = o.id '
            f'JOIN {source}.{kind} t ON t.map = o.map AND t.id = IF(o.def_id = 0, e.{kind}_def_id, o.def_id) '
            f'AND ABS(t.position_x - o.x) < {near} AND ABS(t.position_y - o.y) < {near} '
            f'WHERE o.map IN ({maps}) AND o.id < {FIRST} AND t.phaseMask & 1 AND {only}')

    ours, theirs, kept = set(), set(), []

    def pair(found):
        for sid, guid, _ in sorted(found, key=lambda p: float(p[2])):  # (nearest first: each once)
            if sid not in ours and guid not in theirs:
                ours.add(sid)
                theirs.add(guid)
                kept.append((sid, guid))

    pair(candidates(spec['near'], '1'))
    pair(candidates('100000', named))  # (a caravan's start can be far from TrinityCore's)
    matched = f'{target}.matched_{kind}'
    db.run(f'DROP TABLE IF EXISTS {matched}')
    db.run(f'CREATE TABLE {matched} (id int unsigned PRIMARY KEY, guid int unsigned UNIQUE)')
    for i in range(0, len(kept), 5000):
        db.run(f'INSERT INTO {matched} VALUES ' + ', '.join(f'({a}, {b})' for a, b in kept[i:i + 5000]))
    db.run(f'UPDATE {target}.{kind}_spawn x JOIN {matched} m ON m.id = x.id '
           f'JOIN {source}.{kind} t ON t.guid = m.guid SET x.x = t.position_x, x.y = t.position_y, '
           f'x.z = t.position_z, x.orientation = t.orientation, x.respawn_min_seconds = ABS(t.spawntimesecs), '
           f'x.respawn_max_seconds = ABS(t.spawntimesecs), {spec["sets"]}')
    db.run(f'DROP TABLE IF EXISTS {target}.gone_spawn')
    db.run(f'CREATE TABLE {target}.gone_spawn (id int unsigned PRIMARY KEY) SELECT id FROM {target}.{kind}_spawn o '
           f'WHERE map IN ({maps}) AND id < {FIRST} AND id NOT IN (SELECT id FROM {matched}) AND NOT {named} '
           f'AND id NOT IN (SELECT {kind}_spawn_id FROM {target}.{kind}_spawn_battleground)')
    absent = f'NOT EXISTS (SELECT 1 FROM {source}.{kind} t WHERE t.map = o.map AND t.id = o.def_id)'
    if cmangos:
        stay = db.value(
            f'DELETE FROM {target}.gone_spawn WHERE id IN (SELECT o.id FROM {target}.{kind}_spawn o '
            f'WHERE o.map IN ({maps}) AND o.id < {FIRST} AND o.def_id <> 0 AND o.map <> 533 AND {absent} AND {spec["stays"].format(source=source, target=target)} '
            f'AND o.id NOT IN (SELECT {kind}_spawn_id FROM {target}.game_event_{kind}) '
            f'AND EXISTS (SELECT 1 FROM {cmangos}.{kind} c WHERE c.map = o.map AND c.id = o.def_id '
            f'AND ABS(c.position_x - o.x) < {spec["same"]} AND ABS(c.position_y - o.y) < {spec["same"]})); '
            'SELECT ROW_COUNT()')
        print(f'{kind}_spawn: {stay} of ours that TrinityCore lacks kept, CMaNGOS having them')
    for at, entry, name, n in db.run(
            f'SELECT o.map, o.def_id, d.name, COUNT(*) FROM {target}.gone_spawn g JOIN {target}.{kind}_spawn o '
            f'ON o.id = g.id JOIN {target}.{kind}_def d ON d.id = o.def_id WHERE {absent} GROUP BY o.map, o.def_id'):
        print(f'{kind}_spawn: map {at} loses its {n} of {entry} ({name})')
    # The groups that lose members: one left with none goes too, and so on up (a group that picked it would show none).
    db.run(f'DROP TABLE IF EXISTS {target}.touched_pool')
    db.run(f'CREATE TABLE {target}.touched_pool (id int unsigned PRIMARY KEY) SELECT DISTINCT pool_id AS id '
           f'FROM {target}.pool_{kind} WHERE {kind}_spawn_id IN (SELECT id FROM {target}.gone_spawn)')
    for table, column in spec['links']:
        db.run(f'DELETE FROM {target}.{table} WHERE {column} IN (SELECT id FROM {target}.gone_spawn)')
    emptied = 0
    while True:
        empty = (f'SELECT id FROM {target}.touched_pool WHERE id NOT IN (SELECT pool_id FROM {target}.pool_creature) '
                 f'AND id NOT IN (SELECT pool_id FROM {target}.pool_gameobject) '
                 f'AND id NOT IN (SELECT parent_pool_id FROM {target}.pool_pool)')
        db.run(f'DROP TABLE IF EXISTS {target}.empty_pool')
        db.run(f'CREATE TABLE {target}.empty_pool (id int unsigned PRIMARY KEY) {empty}')
        n = int(db.value(f'SELECT COUNT(*) FROM {target}.empty_pool'))
        if not n:
            break
        emptied += n
        db.run(f'DELETE FROM {target}.touched_pool WHERE id IN (SELECT id FROM {target}.empty_pool); '
               f'INSERT IGNORE INTO {target}.touched_pool SELECT parent_pool_id FROM {target}.pool_pool '
               f'WHERE pool_id IN (SELECT id FROM {target}.empty_pool); '
               f'DELETE FROM {target}.pool_pool WHERE pool_id IN (SELECT id FROM {target}.empty_pool); '
               f'DELETE FROM {target}.pool WHERE id IN (SELECT id FROM {target}.empty_pool)')
    for table in ('touched_pool', 'empty_pool'):
        db.run(f'DROP TABLE IF EXISTS {target}.{table}')
    removed = db.value(f'DELETE FROM {target}.{kind}_spawn WHERE id IN (SELECT id FROM {target}.gone_spawn); '
                       'SELECT ROW_COUNT()')
    db.run(f'DROP TABLE {target}.gone_spawn')
    print(f'{kind}_spawn: {len(kept)} of ours paired with TrinityCore\'s, {removed} of ours left unpaired removed, '
          f'{emptied} take-turns groups left empty removed')


def pools(db, source, target):
    """TrinityCore's take-turns groups (`pool_template`, `pool_members`: only so many of a group show at once, as a
    zone's herbs and ore) for the placements it gave us, numbered POOL plus its own. A member is one added, or one paired
    with ours if ours is in no group of its own (a placement in two groups would show twice); a group comes if it has
    such a member or a group in it that does. Without them, every one of TrinityCore's herbs would show at once."""
    for kind in ('spawn', 'object'):
        db.run(f'CREATE TABLE IF NOT EXISTS {target}.added_{kind} (guid int unsigned PRIMARY KEY, id int unsigned)')
    for kind in ('creature', 'gameobject'):
        db.run(f'CREATE TABLE IF NOT EXISTS {target}.matched_{kind} (id int unsigned PRIMARY KEY, guid int unsigned)')
    db.run(f'DROP TABLE IF EXISTS {target}.pool_member_map')
    db.run(f'CREATE TABLE {target}.pool_member_map (type int, guid int unsigned, id int unsigned, PRIMARY KEY (type, guid)) '
           f'SELECT 0 AS type, guid, id FROM {target}.added_spawn UNION ALL SELECT 1, guid, id FROM {target}.added_object '
           f'UNION ALL SELECT 0, guid, id FROM {target}.matched_creature WHERE id NOT IN '
           f'(SELECT creature_spawn_id FROM {target}.pool_creature) '
           f'UNION ALL SELECT 1, guid, id FROM {target}.matched_gameobject WHERE id NOT IN '
           f'(SELECT gameobject_spawn_id FROM {target}.pool_gameobject)')
    db.run(f'DROP TABLE IF EXISTS {target}.pool_needed')
    db.run(f'CREATE TABLE {target}.pool_needed (entry int unsigned PRIMARY KEY) SELECT DISTINCT p.poolSpawnId AS entry '
           f'FROM {source}.pool_members p JOIN {target}.pool_member_map m ON m.type = p.type AND m.guid = p.spawnId')
    while db.value(f'INSERT IGNORE INTO {target}.pool_needed SELECT DISTINCT p.poolSpawnId FROM {source}.pool_members p '
                   f'WHERE p.type = 2 AND p.spawnId IN (SELECT entry FROM {target}.pool_needed); SELECT ROW_COUNT()') != '0':
        pass  # (the groups they are in, up to the top)
    add(db, source, target, 'pool', {'id': f'{POOL} + t.entry', 'max_active': 't.max_limit',
                                     'description': 't.description'},
        f'{source}.pool_template t', f't.entry IN (SELECT entry FROM {target}.pool_needed)', 'pool (take-turns groups)')
    for kind, number in (('creature', 0), ('gameobject', 1)):
        add(db, source, target, f'pool_{kind}', {f'{kind}_spawn_id': 'm.id', 'pool_id': f'{POOL} + p.poolSpawnId',
                                                 'chance_percent': 'p.chance', 'description': 'p.description'},
            f'{source}.pool_members p JOIN {target}.pool_member_map m ON m.type = p.type AND m.guid = p.spawnId',
            f'p.type = {number} AND p.poolSpawnId IN (SELECT entry FROM {target}.pool_needed)')
    add(db, source, target, 'pool_pool', {'pool_id': f'{POOL} + p.spawnId', 'parent_pool_id': f'{POOL} + p.poolSpawnId',
                                          'chance_percent': 'p.chance', 'description': 'p.description'},
        f'{source}.pool_members p', f'p.type = 2 AND p.spawnId IN (SELECT entry FROM {target}.pool_needed) '
        f'AND p.poolSpawnId IN (SELECT entry FROM {target}.pool_needed)')
    for table in ('pool_member_map', 'pool_needed'):
        db.run(f'DROP TABLE {target}.{table}')


def paths(db, source, target):
    """The paths of the placements added: TrinityCore's points of each (`creature_addon.path_id`, `waypoint_data`),
    the placement then walking them (movement type 2). A point with no facing (NULL) is ours with 100. Not yet: a
    point's run or fly (`move_type`) and its script (`action`), and the 27 paths a creature kind has for every
    placement (`creature_template_addon`)."""
    add(db, source, target, 'creature_spawn_waypoint',
        {'creature_spawn_id': 's.id', 'point': 'w.point', 'x': 'w.position_x', 'y': 'w.position_y', 'z': 'w.position_z',
         'orientation': 'IFNULL(w.orientation, 100)', 'wait_ms': 'w.delay'},
        f'{target}.added_spawn s JOIN {source}.creature_addon a ON a.guid = s.guid '
        f'JOIN {source}.waypoint_data w ON w.id = a.path_id', 'a.path_id <> 0', 'creature paths (points)')
    db.run(f'UPDATE {target}.creature_spawn c JOIN {target}.added_spawn s ON s.id = c.id SET c.movement_type = 2 '
           f'WHERE c.id IN (SELECT creature_spawn_id FROM {target}.creature_spawn_waypoint)')


def addons(db, source, target):
    """How the placements and creature kinds added stand (`creature_addon`, `creature_template_addon`): mounted,
    sitting or kneeling, weapons drawn, a lasting emote, and the auras they keep (quest states among them: feigned
    death, the unseen, "Cosmetic" effects). Not 3.3.5a's animation tier or visibility flags, which ours lack."""
    columns = {'mount': 'a.mount', 'stand_state': 'a.StandState', 'sheath_state': 'a.SheathState',
               'emote': 'a.emote', 'auras': "NULLIF(TRIM(a.auras), '')"}
    add(db, source, target, 'creature_spawn_addon', {'creature_spawn_id': 's.id', **columns},
        f'{source}.creature_addon a JOIN {target}.added_spawn s ON s.guid = a.guid',
        f's.id NOT IN (SELECT creature_spawn_id FROM {target}.creature_spawn_addon)', 'placement addons')
    add(db, source, target, 'creature_def_addon', {'creature_def_id': 'a.entry', **columns},
        f'{source}.creature_template_addon a',
        f'a.entry IN (SELECT id FROM {target}.added_creature) '
        f'AND a.entry NOT IN (SELECT creature_def_id FROM {target}.creature_def_addon)', 'creature kind addons')


def formations(db, source, target):
    """The patrol groups of the placements added (`creature_formations`): each member follows its leader where they
    stand to each other at spawn (our follow link, 0x200), and joins its fights as TrinityCore's group AI says: the
    members the leader's (its bit 1: our 0x1), the leader theirs (bit 2: our 0x2). The leader walks its own path."""
    add(db, source, target, 'creature_spawn_link',
        {'creature_spawn_id': 'm.id', 'master_creature_spawn_id': 'l.id',
         'flags': '512 | IF(f.groupAI & 1, 1, 0) | IF(f.groupAI & 2, 2, 0)'},
        f'{source}.creature_formations f JOIN {target}.added_spawn m ON m.guid = f.memberGUID '
        f'JOIN {target}.added_spawn l ON l.guid = f.leaderGUID',
        f'f.memberGUID <> f.leaderGUID AND m.id NOT IN (SELECT creature_spawn_id FROM {target}.creature_spawn_link)',
        'formation members')


def equipment(db, source, target):
    """The weapons of the creature kinds added: TrinityCore's first set of each (`creature_equip_template`, ID 1),
    as ours numbered EQUIPMENT plus the kind's id. Not yet: a placement's other set, or none
    (`creature.equipment_id`)."""
    add(db, source, target, 'creature_equipment',
        {'id': f'{EQUIPMENT} + e.CreatureID', 'item_1': 'e.ItemID1', 'item_2': 'e.ItemID2', 'item_3': 'e.ItemID3'},
        f'{source}.creature_equip_template e', f'e.ID = 1 AND e.CreatureID IN (SELECT id FROM {target}.added_creature)',
        'creature equipment')
    db.run(f'UPDATE {target}.creature_def d JOIN {target}.creature_equipment e ON e.id = {EQUIPMENT} + d.id '
           f'SET d.equipment_template_id = e.id WHERE d.id IN (SELECT id FROM {target}.added_creature)')


# The columns TrinityCore's values do not take over in a row both have: what points to other tables of ours
# (a vendor's or trainer's list behind the NPC flags, a creature kind's path, an item's disenchant loot), and the id.
KEPT = {'creature_def': ('id', 'npc_flags', 'movement_type'), 'item_def': ('id', 'disenchant_id'), 'quest': ('id',)}


def prefer(db, target, table, columns, rows, where, key):
    """TrinityCore's values over ours in the rows both have (3.3.5a's sources come before TBC-DB's: client data,
    the decompilation, TrinityCore). Only the values: not what KEPT names. Prints how many rows changed."""
    taken = {c: v for c, v in columns.items() if c not in KEPT[table]}
    values = ', '.join(f'{v} AS `{c}`' for c, v in taken.items())
    sets = ', '.join(f'x.`{c}` = ' + (f'(x.extra_flags & ~{TAUNT_DIMINISHES}) | n.extra_flags'
                     if table == 'creature_def' and c == 'extra_flags' else f'n.`{c}`') for c in taken)
    changed = db.value(f'UPDATE {target}.{table} x JOIN (SELECT {key} AS id, {values} FROM {rows} WHERE {where}) n '
                       f'ON n.id = x.id SET {sets}; SELECT ROW_COUNT()')
    print(f'{table}: {changed} rows both have changed to TrinityCore\'s')


def add(db, source, target, table, columns, rows, where, label=None):
    values = ', '.join(columns.values()).replace('{source}', source).replace('{target}', target)
    before = int(db.value(f'SELECT COUNT(*) FROM {target}.{table}'))
    db.run(f"INSERT INTO {target}.{table} ({', '.join(f'`{c}`' for c in columns)}) SELECT {values} FROM {rows} WHERE {where}")
    added = int(db.value(f'SELECT COUNT(*) FROM {target}.{table}')) - before
    print(f'{label or table}: {added} added')
    return added


def travel(db, source, target):
    """What takes a player to Northrend, into its dungeons, to its inns and back from death there: TrinityCore's
    rows that TARGET lacks (its ships, area trigger teleports with their access requirements, inns, explore
    objectives, graveyard links, instance templates). Ours are kept where both have one."""
    # Ships: their period is left to the server (0: the path's own round, as TrinityCore computes it).
    add(db, source, target, 'transport', {'gameobject_def_id': 't.entry', 'name': 'LEFT(t.name, 255)', 'period': '0'},
        f'{source}.transports t', f't.entry NOT IN (SELECT gameobject_def_id FROM {target}.transport) '
        f'AND t.entry IN (SELECT id FROM {target}.gameobject_def WHERE type = 15)')
    # Teleports, with the normal (0) and heroic (1) difficulty's requirements of their map.
    add(db, source, target, 'area_trigger_teleport',
        {'area_trigger_id': 't.ID', 'name': "IFNULL(t.Name, '')", 'required_level': 'IFNULL(n.level_min, 0)',
         'required_item': 'IFNULL(n.item, 0)', 'required_item_2': 'IFNULL(n.item2, 0)',
         'required_item_heroic': 'IFNULL(h.item, 0)', 'required_item_heroic_2': 'IFNULL(h.item2, 0)',
         'required_quest_id': 'IFNULL(IF(n.quest_done_A, n.quest_done_A, n.quest_done_H), 0)',
         'required_quest_id_heroic': 'IFNULL(IF(h.quest_done_A, h.quest_done_A, h.quest_done_H), 0)',
         'target_map': 't.target_map', 'target_x': 't.target_position_x', 'target_y': 't.target_position_y',
         'target_z': 't.target_position_z', 'target_orientation': 't.target_orientation', 'condition_id': '0',
         'failed_text': "IFNULL(n.quest_failed_text, '')"},
        f'{source}.areatrigger_teleport t '
        f'LEFT JOIN {source}.access_requirement n ON n.mapId = t.target_map AND n.difficulty = 0 '
        f'LEFT JOIN {source}.access_requirement h ON h.mapId = t.target_map AND h.difficulty = 1',
        f't.ID NOT IN (SELECT area_trigger_id FROM {target}.area_trigger_teleport)')
    # Dungeon Finder's gear locks belong to the map and difficulty, including those with no entrance trigger.
    add(db, source, target, 'dungeon_finder_gear',
        {'map_id': 't.mapId', 'difficulty': 't.difficulty', 'item_level': 't.item_level'},
        f'{source}.access_requirement t',
        f'NOT EXISTS (SELECT 1 FROM {target}.dungeon_finder_gear g '
        f'WHERE g.map_id = t.mapId AND g.difficulty = t.difficulty)')
    add(db, source, target, 'area_trigger_tavern', {'area_trigger_id': 't.id', 'name': "IFNULL(t.name, '')"},
        f'{source}.areatrigger_tavern t', f't.id NOT IN (SELECT area_trigger_id FROM {target}.area_trigger_tavern)')
    add(db, source, target, 'quest_area_trigger', {'area_trigger_id': 't.id', 'quest_id': 't.quest'},
        f'{source}.areatrigger_involvedrelation t',
        f't.id NOT IN (SELECT area_trigger_id FROM {target}.quest_area_trigger) '
        f'AND t.quest IN (SELECT id FROM {target}.quest)')
    # Graveyards by zone (link kind 0); TrinityCore's factions are ours (0 both, 469 Alliance, 67 Horde).
    add(db, source, target, 'graveyard_zone',
        {'safe_location_id': 't.ID', 'ghost_location': 't.GhostZone', 'link_kind': '0', 'faction': 't.Faction'},
        f'{source}.graveyard_zone t', f'(t.ID, t.GhostZone) NOT IN '
        f'(SELECT safe_location_id, ghost_location FROM {target}.graveyard_zone WHERE link_kind = 0)')
    # Where teleport spells send (TrinityCore's by spell and effect; ours by spell: its first effect's).
    add(db, source, target, 'spell_target_position',
        {'spell_id': 't.ID', 'target_map': 't.MapID', 'target_x': 't.PositionX', 'target_y': 't.PositionY',
         'target_z': 't.PositionZ', 'target_orientation': 't.Orientation'},
        f'{source}.spell_target_position t JOIN (SELECT ID, MIN(EffectIndex) AS first FROM {source}.spell_target_position '
        f'GROUP BY ID) f ON f.ID = t.ID AND f.first = t.EffectIndex',
        f't.ID NOT IN (SELECT spell_id FROM {target}.spell_target_position)')
    # Instances: the server takes their ghost entrances from Map.dbc; their caps and resets from the client too.
    add(db, source, target, 'instance_template',
        {'map': 't.map', 'max_players': '0', 'reset_delay': '0', 'ghost_entrance_map': '0', 'script_name': "''",
         'ghost_entrance_x': '0', 'mount_allowed': 't.allowMount', 'ghost_entrance_y': '0'},
        f'{source}.instance_template t', f't.map NOT IN (SELECT map FROM {target}.instance_template)')
    # Patch 3.0.2: "Mounting is now permitted in Ahn'Qiraj" (the Temple; TrinityCore's row still forbids it).
    db.run(f'UPDATE {target}.instance_template SET mount_allowed = 1 WHERE map = 531')


def spell_targets(db, source, target):
    """The creatures and objects a spell aims at (`spell_script_target`), for spells TARGET has none for: TrinityCore
    keeps them as conditions of source 13 (a spell's implicit target; its group the effects) on the object's entry
    (31: type 3 a creature, 5 a game object). Ours: type 1 a living creature, 2 a dead one (with a negated 36, alive),
    0 a game object; the effects a row leaves out (`inverse_effect_mask`) are those its groups do not name."""
    add(db, source, target, 'spell_script_target',
        {'spell_id': 'x.spell', 'type': 'x.kind', 'target_id': 'x.entry', 'inverse_effect_mask': '7 & ~x.effects'},
        f'(SELECT c.SourceEntry AS spell, c.ConditionValue2 AS entry, BIT_OR(c.SourceGroup) AS effects, '
        f'IF(c.ConditionValue1 = 5, 0, IF(MAX(d.SourceEntry) IS NULL, 1, 2)) AS kind '
        f'FROM {source}.conditions c LEFT JOIN {source}.conditions d ON d.SourceTypeOrReferenceId = 13 '
        f'AND d.SourceEntry = c.SourceEntry AND d.SourceGroup = c.SourceGroup AND d.ElseGroup = c.ElseGroup '
        f'AND d.ConditionTypeOrReference = 36 AND d.NegativeCondition = 1 '
        f'WHERE c.SourceTypeOrReferenceId = 13 AND c.ConditionTypeOrReference = 31 AND c.NegativeCondition = 0 '
        f'AND c.ConditionTarget = 0 AND c.ConditionValue1 IN (3, 5) AND c.ConditionValue2 > 0 AND c.ConditionValue3 = 0 '
        f'GROUP BY c.SourceEntry, c.ConditionValue1, c.ConditionValue2) x',
        f'x.spell NOT IN (SELECT spell_id FROM {target}.spell_script_target)',
        'spell_script_target (conditions of source 13)')


def travel_only(args):
    """`--travel-only SOURCE TARGET -- MARIADB ...`: only `travel`'s rows, into a TARGET made already."""
    if len(args) < 4 or args[2] != '--':
        sys.exit(__doc__)
    source, target, client = args[0], args[1], args[3:]
    travel(importlib.import_module('import').Db(client), source, target)


def fill_only(args):
    """`--fill-only SOURCE TARGET -- MARIADB ...`: into a TARGET made already (before migrations 14 to 17), what those
    added: the creatures' kill credits, the prospecting, milling and spell loot lists, the spell clicks, the
    discoveries; and the Death Knights' start. A loot row with a condition stays out (a full import makes the conditions)."""
    if len(args) < 4 or args[2] != '--':
        sys.exit(__doc__)
    source, target, client = args[0], args[1], args[3:]
    db = importlib.import_module('import').Db(client)
    db.run(f'UPDATE {target}.creature_def d JOIN {source}.creature_template t ON t.entry = d.id '
           'SET d.kill_credit_1 = t.KillCredit1, d.kill_credit_2 = t.KillCredit2, d.vehicle_id = t.VehicleId')
    db.run(f'DROP TABLE IF EXISTS {target}.trinity_condition')
    db.run(f'CREATE TABLE {target}.trinity_condition (source_type int, source_group int, source_entry int, '
           f'condition_id int unsigned NULL, PRIMARY KEY (source_type, source_group, source_entry)) '
           f'SELECT DISTINCT SourceTypeOrReferenceId AS source_type, SourceGroup AS source_group, '
           f'SourceEntry AS source_entry, NULL AS condition_id FROM {source}.conditions '
           f'WHERE SourceTypeOrReferenceId IN (3, 7, 9, 12) AND SourceId = 0')
    for ours, table in (('prospecting', 'prospecting'), ('milling', 'milling'), ('spell', 'spell'),
                        ('fishing', 'fishing')):
        add_loot(db, source, target, ours, f'SELECT Entry FROM {source}.{table}_loot_template WHERE Entry NOT IN '
                 f"(SELECT loot_id FROM {target}.loot WHERE source = '{ours}')")
    db.run(f'DROP TABLE {target}.trinity_condition')
    spell_clicks(db, source, target)
    discoveries(db, source, target)
    death_knights(db, source, target)
    quest_pois(db, source, target)
    dual_spec_option(db, source, target)
    icon_names(db, source, target)
    difficulty_entries(db, source, target)
    achievement_rewards(db, source, target)
    achievement_conditions(db, source, target)
    vehicle_accessories(db, source, target)
    totem_spells(db, source, target)
    dungeon_finder_rewards(db, source, target)
    dalaran_sewers(db, source, target)
    spell_targets(db, source, target)
    encounters(db, source, target)
    spell_groups(db, source, target)
    spell_procs(db, source, target)
    fishing_zones(db, source, target)
    titan_rune_devices(db, target)


def behavior_only(args):
    """`--behavior-only [--dry-run] TBCDB SOURCE TARGET -- MARIADB ...`: only the SmartAI rules again, in a TARGET
    made already: what an earlier run made of them (AI_EVENT and past, TEXT_GROUP and past) is replaced. The creatures
    added are TrinityCore's that TBCDB (the TBC-DB TARGET was made from) lacks. With --dry-run nothing is written: the
    counts only, in seconds."""
    write = args[0] != '--dry-run'
    if not write:
        args = args[1:]
    if len(args) < 5 or args[3] != '--':
        sys.exit(__doc__)
    tbc, source, target, client = args[0], args[1], args[2], args[4:]
    db = importlib.import_module('import').Db(client)
    db.run(f'DROP TABLE IF EXISTS {target}.added_creature')
    db.run(f'CREATE TABLE {target}.added_creature (id int unsigned PRIMARY KEY) SELECT t.entry AS id '
           f'FROM {source}.creature_template t WHERE t.entry NOT IN (SELECT entry FROM {tbc}.creature_template) '
           f'AND t.entry IN (SELECT id FROM {target}.creature_def)')
    if write:
        db.run(f'DELETE FROM {target}.creature_ai_event WHERE id >= {AI_EVENT}; '
               f'DELETE FROM {target}.db_script_random WHERE id >= {TEXT_GROUP} AND type = 0; '
               f"DELETE FROM {target}.db_script WHERE kind = 'relay' AND id > {Lists.RELAY}; "
               f"DELETE FROM {target}.db_script WHERE kind = 'gossip' AND id > {GOSSIP}; "
               f"DELETE FROM {target}.db_script WHERE kind = 'creature_movement' AND id > {Walks.POINT_SCRIPT}; "
               f'DELETE FROM {target}.waypoint_path WHERE path_id > {Walks.PATH}; '
               f"DELETE FROM {target}.db_script WHERE kind IN ('quest_start', 'quest_end') AND id > {QUEST_SCRIPT}; "
               f'UPDATE {target}.quest SET start_script = 0 WHERE start_script > {QUEST_SCRIPT}; '
               f'UPDATE {target}.quest SET complete_script = 0 WHERE complete_script > {QUEST_SCRIPT}; '
               f'UPDATE {target}.gossip_menu_option SET action_menu_id = 0 WHERE action_script_id > {GOSSIP_CLOSING}; '
               f'UPDATE {target}.gossip_menu_option SET action_script_id = 0 WHERE action_script_id > {GOSSIP}')
    behavior(db, source, target, write)
    db.run(f'DROP TABLE {target}.added_creature')


def fixes(db, target):
    """What neither database has right, applied last: sql/world/fixes/wotlk/*.sql, in order (each safe to run again,
    and each row with its source), and recorded (tools/world/fixes.py). A placement one brings back may have stayed
    (match_spawns): then it is left."""
    recorded = importlib.import_module('fixes').recorded
    repo = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    for path in sorted(glob.glob(os.path.join(repo, 'sql', 'world', 'fixes', 'wotlk', '*.sql'))):
        db.run(recorded('wotlk', path), target)


def main():
    if len(sys.argv) > 1 and sys.argv[1] == '--behavior-only':
        return behavior_only(sys.argv[2:])
    if len(sys.argv) > 1 and sys.argv[1] == '--fill-only':
        return fill_only(sys.argv[2:])
    if len(sys.argv) > 1 and sys.argv[1] == '--travel-only':
        return travel_only(sys.argv[2:])
    split = sys.argv.index('--') if '--' in sys.argv else 0
    if split not in (3, 4) or len(sys.argv) == split + 1:
        sys.exit(__doc__)
    source, target, client = sys.argv[1], sys.argv[2], sys.argv[split + 1:]
    cmangos = sys.argv[3] if split == 4 else None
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
    preferred(db, source, target)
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
    # Every phase's placements come, each with its phases (only a player sharing one sees it). Only those of the
    # normal world (phase 1) are paired with ours (match_spawns): ours are all of the normal world.
    usual = 't.phaseMask <> 0 AND t.map IN ({}) AND t.id IN (SELECT id FROM {}.{}_def)'
    only = {}
    for kind in ('creature', 'gameobject'):
        only[kind] = usual.format(where[kind], target, kind)
        old = ', '.join(m[0] for m in db.run(f'SELECT DISTINCT map FROM {source}.{kind} WHERE map IN '
                                             f'(SELECT map FROM {target}.{kind}_spawn)'))
        if old:
            match_spawns(db, source, target, kind, old, cmangos)
            where[kind] = ', '.join(m for m in (where[kind], old) if m)
            only[kind] = (usual.format(where[kind], target, kind)
                          + f' AND t.guid NOT IN (SELECT guid FROM {target}.matched_{kind})')
    if where['creature']:
        # Which of ours each of TrinityCore's placements is: its paths are found by it.
        db.run(f'DROP TABLE IF EXISTS {target}.added_spawn')
        db.run(f'CREATE TABLE {target}.added_spawn (guid int unsigned PRIMARY KEY, id int unsigned) '
               f'SELECT t.guid, {number} AS id FROM {source}.creature t WHERE {only["creature"]}')
        add(db, source, target, 'creature_spawn',
            {'id': 's.id', **PLACED, 'wander_distance': 't.wander_distance',
             'movement_type': 'IF(t.MovementType = 1 AND t.wander_distance > 0, 1, 0)'},
            f'{source}.creature t JOIN {target}.added_spawn s ON s.guid = t.guid', '1')
        paths(db, source, target)
        formations(db, source, target)
        addons(db, source, target)
    if where['gameobject']:
        db.run(f'DROP TABLE IF EXISTS {target}.added_object')
        db.run(f'CREATE TABLE {target}.added_object (guid int unsigned PRIMARY KEY, id int unsigned) '
               f'SELECT t.guid, {number} AS id FROM {source}.gameobject t WHERE {only["gameobject"]}')
        add(db, source, target, 'gameobject_spawn',
            {'id': 's.id', **PLACED, **{f'rotation_{i}': f't.rotation{i}' for i in range(4)}},
            f'{source}.gameobject t JOIN {target}.added_object s ON s.guid = t.guid', '1')
    conditions(db, source, target, events(db, source, target))
    pools(db, source, target)
    add(db, source, target, 'item_def', item_columns(db, source), f'{source}.item_template t',
        f't.entry IN (SELECT id FROM {target}.added_item)')
    old_items(db, source, target)
    loot(db, source, target)
    trade(db, source, target)
    old_vendors(db, source, target)
    old_loot(db, source, target)
    old_trainers(db, source, target)
    quests(db, source, target)
    old_conditions(db, source, target)
    gossip(db, source, target)
    area_spells(db, source, target)
    spell_clicks(db, source, target)
    discoveries(db, source, target)
    death_knights(db, source, target)
    quest_pois(db, source, target)
    dual_spec_option(db, source, target)
    icon_names(db, source, target)
    difficulty_entries(db, source, target)
    achievement_rewards(db, source, target)
    achievement_conditions(db, source, target)
    vehicle_accessories(db, source, target)
    totem_spells(db, source, target)
    dungeon_finder_rewards(db, source, target)
    dalaran_sewers(db, source, target)
    spell_targets(db, source, target)
    encounters(db, source, target)
    spell_groups(db, source, target)
    spell_procs(db, source, target)
    travel(db, source, target)
    behavior(db, source, target)
    levels(db, source, target)
    equipment(db, source, target)
    for kind in ('creature', 'gameobject', 'item'):
        db.run(f'DROP TABLE {target}.added_{kind}')
    fixes(db, target)
    for table in ('added_spawn', 'added_object', 'matched_creature', 'matched_gameobject', 'trinity_condition'):
        db.run(f'DROP TABLE IF EXISTS {target}.{table}')
    for kind in ('creature', 'gameobject'):
        other = db.value(f'SELECT COUNT(*) FROM {target}.{kind}_spawn WHERE phase_mask <> 1')
        print(f'{kind}: {other} placements in other phases (or more than the normal world)')


if __name__ == '__main__':
    main()
