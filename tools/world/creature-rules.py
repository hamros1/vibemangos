#!/usr/bin/env python3
"""Writes the rules 3.3.5a's creatures live by (`creature_rule` and its conditions and texts) as a world fix: TrinityCore's
`smart_scripts`, for the creatures named and all they exchange signals, lists and menus with, and for Northrend's
game objects and area triggers.

    tools/world/creature-rules.py SOURCE TARGET TBCDB CREATURES -- MARIADB [OPTIONS ...] > FIX.sql

SOURCE: TrinityCore's world; TARGET: ours; TBCDB: the 2.4.3 world TARGET was made from (its creatures keep what they
have); CREATURES: a file of creature numbers (those of whose rules some have no like among `creature_ai_event`).
"""
import collections
import importlib
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

PATH = 140000000  # a path of TrinityCore's as ours: its number plus this
RULE = ('entryorguid', 'source_type', 'id', 'link', 'event_type', 'event_phase_mask', 'event_chance', 'event_flags',
        *(f'event_param{i}' for i in range(1, 6)), 'action_type', *(f'action_param{i}' for i in range(1, 7)),
        'target_type', *(f'target_param{i}' for i in range(1, 5)), 'target_x', 'target_y', 'target_z', 'target_o')
COLUMNS = ('kind', 'owner', 'id', 'link', 'event', 'phases', 'chance', 'flags', *(f'when_{i}' for i in range(1, 6)),
           'action', *(f'what_{i}' for i in range(1, 7)), 'target', *(f'whom_{i}' for i in range(1, 5)),
           'x', 'y', 'z', 'orientation')
NORTHREND_TRIGGER = 4762  # the first area trigger 3.3.5a added that has rules
# Creatures whose scene a script of ours plays, though they have none of their own: the mechagnome the quest items of
# Borean Tundra change, what comes out of Zul'Drak's cocoons, Helice's bomber, the bunny Drakuru's skull falls on.
PLAYED = {25814, 28414, 28415, 28789, 28960}
LISTS = {80: 1, 87: 6}  # the actions that start lists, and how many they name
SIGNALS = {45, 80, 87, 88, 100}


def numbers(ids):
    return ', '.join(map(str, sorted(ids))) or '0'


class Maker:
    def __init__(self, db, source, target, tbc, seeds):
        self.db, self.source, self.target, self.out = db, source, target, []
        self.taken = set()  # our placements given rules
        self.ours = {int(i): s for i, s in db.run(f'SELECT id, script_name FROM {target}.creature_def')}
        old = {int(i) for i, in db.run(f'SELECT entry FROM {tbc}.creature_template')}
        smart = {int(i) for i, in db.run(f"SELECT entry FROM {source}.creature_template WHERE AIName = 'SmartAI'")}
        self.may = {e for e in smart if self.ours.get(e) in ('', 'rule_driven') and e not in old and e not in PLAYED}
        self.spawns = {int(g): int(e) for g, e in db.run(f'SELECT guid, id FROM {source}.creature')}
        self.objects = {int(g): int(e) for g, e in db.run(f'SELECT guid, id FROM {source}.gameobject')}
        self.by = collections.defaultdict(lambda: collections.defaultdict(list))
        self.rules, self.lists = self.by[0], self.by[9]
        for row in db.run(f"SELECT {', '.join(RULE)} FROM {source}.smart_scripts WHERE source_type IN (0, 1, 2, 9) "
                          'ORDER BY source_type, entryorguid, id'):
            r = dict(zip(RULE, [float(v) if k.startswith('target_') and k[-1] in 'xyzo' else int(v)
                                for k, v in zip(RULE, row)]))
            self.by[r['source_type']][r['entryorguid']].append(r)
        self.spawned = collections.defaultdict(list)  # a creature's spawns with rules of their own
        for owner in self.rules:
            if owner < 0 and -owner in self.spawns:
                self.spawned[self.spawns[-owner]].append(owner)
        self.others = self.objectsAndTriggers(tbc)
        told = {self.named(r) for _, _, owned in self.others for r in self.withLists(owned)}
        self.chosen = self.closure({e for e in seeds | set(self.spawned) | told if e in self.may})

    def objectsAndTriggers(self, tbc):
        """Northrend's game objects and area triggers with rules and no script: kind, number, rules."""
        objects = {int(i) for i, in self.db.run(
            f"SELECT id FROM {self.target}.gameobject_def WHERE script_name IN ('', 'rule_driven') "
            f'AND id NOT IN (SELECT entry FROM {tbc}.gameobject_template)')}
        scripted = {int(i) for i, in self.db.run(
            f"SELECT area_trigger_id FROM {self.target}.area_trigger_script WHERE script_name <> 'rule_driven'")}
        return [('object', i, rows) for i, rows in sorted(self.by[1].items()) if i in objects] + [
            ('trigger', i, rows) for i, rows in sorted(self.by[2].items()) if i >= NORTHREND_TRIGGER and i not in scripted]

    def whole(self, creature):
        """Every rule of a creature: its kind's, its spawns', and the lists they start."""
        rows = []
        for owner in (creature, *self.spawned.get(creature, ())):
            rows += self.rules.get(owner, ())
        return self.withLists(rows)

    def withLists(self, rows):
        """Rules, and the steps of the lists they start."""
        rows, todo, seen = list(rows), list(rows), set()
        while todo:
            for number in self.started(todo.pop()):
                if number not in seen:
                    seen.add(number)
                    rows += self.lists[number]
                    todo += self.lists[number]
        return rows

    @staticmethod
    def started(r):
        if r['action_type'] == 88:
            return range(r['action_param1'], r['action_param2'] + 1)
        return [r[f'action_param{i}'] for i in range(1, LISTS.get(r['action_type'], 0) + 1) if r[f'action_param{i}']]

    def named(self, r):
        """The creature kind a rule's target names."""
        kind = r['target_type']
        if kind == 10:
            return r['target_param2'] or self.spawns.get(r['target_param1'], 0)
        return r['target_param1'] if kind in (9, 11, 19) else 0

    def closure(self, chosen):
        """Those that set data on each other, start each other's lists or summon each other and answer by signals live
        by the same kind of rules; so do those of one menu."""
        near, speaks, menus = collections.defaultdict(set), set(), collections.defaultdict(set)
        summons = []
        for e in self.may:
            for r in self.whole(e):
                if r['action_type'] in SIGNALS and r['target_type'] != 1:
                    speaks.add(e)
                    other = self.named(r)
                    if other in self.may:
                        near[e].add(other)
                        near[other].add(e)
                if r['event_type'] == 38:
                    speaks.add(e)
                if r['event_type'] == 62:
                    menus[r['event_param1']].add(e)
                if r['action_type'] == 12 and r['action_param1'] in self.may:
                    summons.append((e, r['action_param1']))
        for a, b in summons:
            if a in speaks and b in speaks:
                near[a].add(b)
                near[b].add(a)
        for same in menus.values():
            for e in same:
                near[e] |= same
        todo = list(chosen)
        while todo:
            for other in near[todo.pop()]:
                if other not in chosen:
                    chosen.add(other)
                    todo.append(other)
        return chosen

    def insert(self, table, columns, rows):
        for n in range(0, len(rows), 1000):
            self.out.append(f"INSERT INTO `{table}` ({', '.join(f'`{c}`' for c in columns)}) VALUES\n    "
                            + ',\n    '.join('(' + ', '.join(
                                f"'{v}'" if isinstance(v, str) else format(v, 'g') if isinstance(v, float) else str(v)
                                for v in row) + ')' for row in rows[n:n + 1000]) + ';')

    def place(self, spawn):
        """The number of our placement where TrinityCore's `spawn` stands."""
        for number, in self.db.run(
                f'SELECT c.id FROM {self.target}.creature_spawn c JOIN {self.source}.creature t ON t.map = c.map '
                f'AND c.def_id = t.id AND ABS(t.position_x - c.x) < 0.5 AND ABS(t.position_y - c.y) < 0.5 '
                f'AND ABS(t.position_z - c.z) < 3 WHERE t.guid = {spawn} '
                f'ORDER BY POW(t.position_x - c.x, 2) + POW(t.position_y - c.y, 2) + POW(t.position_z - c.z, 2), c.id'):
            if int(number) not in self.taken:
                self.taken.add(int(number))
                return int(number)
        return 0

    def make(self):
        rules, paths, lines, lists, conditions = [], set(), set(self.chosen), set(), []
        terms = self.conditions()
        lost, numbered = 0, set()
        points = collections.defaultdict(dict)
        for path, point in self.db.run(f'SELECT id, point FROM {self.source}.waypoint_data ORDER BY id, point'):
            points[int(path)][int(point)] = len(points[int(path)]) + 1

        def add(kind, owner, r, key):
            walk = {53: 'action_param2'}.get(r['action_type'])
            if walk and r[walk]:
                paths.add(r[walk])
                r = dict(r, **{walk: PATH + r[walk]})
            if r['event_type'] in (40, 55, 56, 57, 58) and r['event_param2']:
                order = points.get(r['event_param2'], {})
                r = dict(r, event_param1=order.get(r['event_param1'], r['event_param1']),
                         event_param2=PATH + r['event_param2'])
            if r['target_type'] in (10, 14) and not r['target_param2']:
                of = self.spawns if r['target_type'] == 10 else self.objects
                r = dict(r, target_param2=of.get(r['target_param1'], 0))
            if r['event_type'] in (75, 76) and r['event_param1'] and not r['event_param2']:
                of = self.spawns if r['event_type'] == 75 else self.objects
                r = dict(r, event_param2=of.get(r['event_param1'], 0))
            if r['action_type'] in (1, 84) and self.named(r):
                lines.add(self.named(r))
            if (kind, owner, r['id']) in numbered:  # (one number twice, linked to two others)
                r = dict(r, id=max(n for k, o, n in numbered if (k, o) == (kind, owner)) + 1)
            numbered.add((kind, owner, r['id']))
            rules.append((kind, owner, *(r[c] for c in RULE[2:])))
            for n, term in enumerate(terms.get(key, ())):
                conditions.append((kind, owner, r['id'], n, *term))
            lists.update(self.started(r))

        for creature in sorted(self.chosen):
            for r in self.rules.get(creature, ()):
                add('creature', creature, r, (0, creature, r['id']))
            for owner in self.spawned.get(creature, ()):
                place = self.place(-owner)
                if not place:
                    lost += 1
                    continue
                for r in self.rules[owner]:
                    add('spawn', place, r, (0, owner, r['id']))
        for kind, number, rows in self.others:
            for r in rows:
                add(kind, number, r, (1 if kind == 'object' else 2, number, r['id']))
        done = set()
        while lists - done:
            number = min(lists - done)
            done.add(number)
            for r in self.lists.get(number, ()):
                add('list', number, r, (9, number, r['id']))
        self.groups(rules)
        ids = numbers(self.chosen)
        self.out.append("DELETE FROM area_trigger_script WHERE script_name = 'rule_driven';\n"
                        'DELETE FROM creature_rule;\nDELETE FROM creature_rule_condition;\nDELETE FROM creature_rule_text;\n'
                        f'DELETE FROM waypoint_path WHERE path_id BETWEEN {PATH} AND {PATH + 59999999};')
        self.insert('creature_rule', COLUMNS, rules)
        self.insert('creature_rule_condition', ('kind', 'owner', 'rule', 'position', 'alternative', 'type', 'of_self',
                                                'negative', 'value_1', 'value_2', 'value_3'), conditions)
        self.texts(lines)
        self.paths(paths)
        self.handOver(ids)
        print(f'{len(self.chosen)} creatures, {len(rules)} rules, {len(conditions)} conditions, {len(paths)} paths, '
              f'{lost} placements not found', file=sys.stderr)

    def conditions(self):
        """The terms of each rule (type 22), by source type, owner and rule; a reference's in its place."""
        columns = ('ElseGroup, ConditionTypeOrReference, ConditionTarget, NegativeCondition, ConditionValue1, '
                   'ConditionValue2, ConditionValue3')
        references = collections.defaultdict(list)
        for row in self.db.run(f'SELECT SourceTypeOrReferenceId, {columns} FROM {self.source}.conditions '
                               'WHERE SourceTypeOrReferenceId < 0 ORDER BY SourceTypeOrReferenceId, ElseGroup'):
            references[int(row[0])].append([int(v) for v in row[1:]])
        terms = collections.defaultdict(list)
        for row in self.db.run(f'SELECT SourceId, SourceEntry, SourceGroup - 1, {columns} FROM {self.source}.conditions '
                               'WHERE SourceTypeOrReferenceId = 22 ORDER BY SourceId, SourceEntry, SourceGroup, ElseGroup'):
            v = [int(x) for x in row]
            for t in (references[v[4]] if v[4] < 0 else [v[3:]]):
                terms[tuple(v[:3])].append((v[3], t[1], t[2], *t[3:]))
        return terms

    def groups(self, rules):
        """The groups a creature summons at once (action 107): a `summon` each, linked to their group's number."""
        count = collections.Counter()
        for row in self.db.run(
                f'SELECT summonerId, groupId, entry, summonType, summonTime, position_x, position_y, position_z, '
                f'orientation FROM {self.source}.creature_summon_groups WHERE summonerType = 0 '
                f'AND summonerId IN ({numbers(self.chosen)}) ORDER BY summonerId, groupId, entry'):
            owner, group, entry, stay, ms = (int(v) for v in row[:5])
            rules.append(('group', owner, count[owner], group, 0, 0, 100, 0, 0, 0, 0, 0, 0, 12, entry, stay, ms, 0, 0, 0,
                          8, 0, 0, 0, 0, *(float(v) for v in row[5:])))
            count[owner] += 1

    def texts(self, creatures):
        rows, count = [], collections.Counter()
        for creature, group, text in self.db.run(
                f'SELECT c.CreatureID, c.GroupID, c.BroadcastTextId FROM {self.source}.creature_text c '
                f'JOIN {self.target}.broadcast_text b ON b.id = c.BroadcastTextId '
                f'WHERE c.CreatureID IN ({numbers(creatures)}) ORDER BY c.CreatureID, c.GroupID, c.ID'):
            rows.append((int(creature), int(group), count[creature, group], int(text)))
            count[creature, group] += 1
        self.insert('creature_rule_text', ('creature_def_id', 'text_group', 'position', 'broadcast_text_id'), rows)

    def paths(self, paths):
        rows, count = [], collections.Counter()
        for path, x, y, z, o, delay, gait in self.db.run(
                f'SELECT id, position_x, position_y, position_z, IFNULL(orientation, 100), delay, move_type '
                f'FROM {self.source}.waypoint_data WHERE id IN ({numbers(paths)}) ORDER BY id, point'):
            count[path] += 1
            rows.append((PATH + int(path), count[path], float(x), float(y), float(z), float(o), int(delay),
                         2 if gait == '1' else 0))
        self.insert('waypoint_path', ('path_id', 'point', 'x', 'y', 'z', 'orientation', 'wait_ms', 'gait'), rows)

    def handOver(self, ids):
        """What `import-trinity.py` made of these creatures' rules goes: they live by the rules themselves."""
        self.out.append(
            f"UPDATE creature_def SET script_name = 'rule_driven' WHERE script_name = '' AND id IN ({ids});\n"
            f"DELETE FROM creature_ai_event WHERE id >= 2000000000 AND creature_def_id IN ({ids});")
        objects, triggers = ([i for kind, i, _ in self.others if kind == k] for k in ('object', 'trigger'))
        self.out.append(f"UPDATE gameobject_def SET script_name = 'rule_driven' WHERE script_name = '' "
                        f'AND id IN ({numbers(objects)});')
        self.insert('area_trigger_script', ('area_trigger_id', 'script_name'), [(i, 'rule_driven') for i in triggers])
        menus = sorted({r['event_param1'] for e in self.chosen for r in self.whole(e) if r['event_type'] == 62})
        self.out.append('UPDATE gossip_menu_option SET action_script_id = 0, '
                        'action_menu_id = IF(action_script_id BETWEEN 7000000 AND 7999999, 0, action_menu_id) '
                        f'WHERE action_script_id BETWEEN 6000000 AND 7999999 AND menu_id IN ({numbers(menus)});')
        for event, column in ((19, 'start_script'), (20, 'complete_script')):
            quests = {r['event_param1'] for e in self.chosen for r in self.whole(e) if r['event_type'] == event}
            self.out.append(f'UPDATE quest SET {column} = 0 WHERE {column} BETWEEN 8000000 AND 8999999 '
                            f'AND id IN ({numbers(quests)});')


def main():
    if len(sys.argv) < 7 or sys.argv[5] != '--':
        sys.exit(__doc__)
    source, target, tbc, seeds = sys.argv[1:5]
    db = importlib.import_module('import').Db(sys.argv[6:])
    maker = Maker(db, source, target, tbc, {int(line) for line in open(seeds).read().split()})
    maker.make()
    print("""-- 3.3.5a: the rules Northrend's creatures live by (TrinityCore 3.3.5's `smart_scripts`, `conditions`, `creature_text`,
-- `creature_summon_groups` and `waypoint_data`), where `creature_ai_event` has no like of some of them, and those of all
-- they exchange signals with. Made by tools/world/creature-rules.py; their paths are numbered from 140,000,000.
START TRANSACTION;""")
    print('\n'.join(maker.out))
    print('COMMIT;')


if __name__ == '__main__':
    main()
