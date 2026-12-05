#!/usr/bin/env python3
"""Writes sql/world/schema/0001-initial.sql from tools/world/schema.py (docs/WORLD-DB-PROPOSAL.md, step A).

    tools/world/schema-sql.py          write it
    tools/world/schema-sql.py --check  fail if it is not what schema.py says

Only the first migration is written from schema.py. Later ones are written by hand, and schema.py is kept in step with
them (the check stage builds a database from every migration and compares it with schema.py).
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import schema  # noqa: E402

OUT = os.path.join(HERE, '..', '..', 'sql', 'world', 'schema', '0001-initial.sql')


def column(c, table):
    # (`first`, `first_name`: its type and name before a later migration)
    sql = f"  `{c.get('first_name', c['name'])}` {c.get('first', c['sql'])}"
    if not c['null']:
        sql += ' NOT NULL'
    if c['default'] is not None:
        sql += f" DEFAULT {c['default']}"
    elif c['null']:
        sql += ' DEFAULT NULL'
    if (table, c['name']) in schema.AUTO:
        sql += ' AUTO_INCREMENT'
    return sql


def table(t):
    lines = [column(c, t['name']) for c in t['columns'] if 'since' not in c]  # (`since`: a later migration's)
    keys = [c['name'] for c in t['columns'] if c['key']]
    if keys:
        lines.append('  PRIMARY KEY (' + ', '.join(f'`{k}`' for k in keys) + ')')
    lines += [f"  KEY `{i}` (`{i}`)" for i in schema.INDEXES.get(t['name'], [])]
    src = t['upstream']
    first = f" AUTO_INCREMENT={schema.FIRST_OWN[t['name']]}" if t['name'] in schema.FIRST_OWN else ''
    return (f"-- From CMaNGOS's `{src}`.\n"
            f"CREATE TABLE `{t['name']}` (\n" + ',\n'.join(lines) + f'\n) ENGINE=InnoDB{first} DEFAULT CHARSET=utf8mb4;\n')


def triggers(t):
    """The triggers that write an edit of `t` in `dmangos_edit`. The importer sets @dmangos_importing: no edits then."""
    name, keys = t['name'], schema.EDITABLE[t['name']]
    row = {side: "CONCAT_WS(':', " + ', '.join(f'{side}.`{k}`' for k in keys) + ')' for side in ('OLD', 'NEW')}
    note = "INSERT IGNORE INTO `dmangos_edit` VALUES ('" + name + "', {}, '{}');"
    primary = [c['name'] for c in t['columns'] if c['key']]
    body = {'INSERT': ['    ' + note.format(row['NEW'], '')], 'DELETE': ['    ' + note.format(row['OLD'], '')]}
    # A row whose key changes, or one of a group: the whole of it.
    whole = ['1'] if primary != keys else [f'NOT (OLD.`{k}` <=> NEW.`{k}`)' for k in keys]
    body['UPDATE'] = [f"    IF {' OR '.join(whole)} THEN", '      ' + note.format(row['OLD'], ''),
                      '      ' + note.format(row['NEW'], ''), '    END IF;']
    if primary == keys:
        for c in t['columns']:
            if not c['key'] and 'since' not in c:  # (a later migration's column: not in this file's table yet)
                n = c['name']
                body['UPDATE'].append(f'    IF NOT (OLD.`{n}` <=> NEW.`{n}`) THEN {note.format(row["NEW"], n)} END IF;')
    return ''.join(f'CREATE TRIGGER `{name}_{event.lower()}_edit` AFTER {event} ON `{name}` FOR EACH ROW\n'
                   '  IF @dmangos_importing IS NULL THEN\n' + '\n'.join(lines) + '\n  END IF//\n'
                   for event, lines in body.items())


def render():
    parts = ['-- Our world database, version 1 (docs/WORLD-DB-PROPOSAL.md). Written by tools/world/schema-sql.py from\n'
             '-- tools/world/schema.py: change that, not this.\n\n'
             'CREATE TABLE `dmangos_schema_version` (\n'
             '  `version` int(10) unsigned NOT NULL,\n'
             '  `applied` timestamp NOT NULL DEFAULT current_timestamp(),\n'
             '  PRIMARY KEY (`version`)\n'
             ') ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;\n']
    parts += [table(t) for t in schema.TABLES if 'since' not in t]  # (a table a later migration makes)
    parts += list(schema.OWN.values())
    parts.append('-- What game masters edit is noted, so that the edits outlive an import (tools/world/edits.py).\n'
                 + schema.EDIT_TABLE + '\nDELIMITER //\n'
                 + ''.join(triggers(t) for t in schema.TABLES if t['name'] in schema.EDITABLE) + 'DELIMITER ;\n')
    parts.append('INSERT INTO `dmangos_schema_version` (`version`) VALUES (1);\n')
    return '\n'.join(parts)


def main():
    text = render()
    if sys.argv[1:] == ['--check']:
        have = open(OUT).read() if os.path.exists(OUT) else ''
        if have != text:
            print('FAIL: sql/world/schema/0001-initial.sql is not what tools/world/schema.py says '
                  '(run tools/world/schema-sql.py)')
            sys.exit(1)
        print(f'{len(schema.TABLES)} tables, {sum(len(t["columns"]) for t in schema.TABLES)} columns')
        return
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, 'w') as f:
        f.write(text)
    print('wrote', os.path.relpath(OUT))


if __name__ == '__main__':
    main()
