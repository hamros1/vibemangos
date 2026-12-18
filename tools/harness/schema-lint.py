#!/usr/bin/env python3
"""The world schema version the server needs (`worldSchemaVersion` in dmangos.world.data.database.schema) is the
newest of sql/world/schema/NNNN-*.sql; those are numbered from 1 with none skipped, and each records its own number.
"""
import glob
import os
import re
import sys

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


def main():
    problems = []
    numbers = []
    for path in sorted(glob.glob(os.path.join(REPO, 'sql', 'world', 'schema', '*.sql'))):
        name = os.path.basename(path)
        match = re.match(r'(\d{4})-', name)
        if not match:
            problems.append(f'{name}: not NNNN-name.sql')
            continue
        number = int(match.group(1))
        numbers.append(number)
        if f'VALUES ({number});' not in open(path).read():
            problems.append(f'{name}: does not record version {number} in dmangos_schema_version')
    if numbers != list(range(1, len(numbers) + 1)):
        problems.append(f'sql/world/schema: numbered {numbers[:3]}...{numbers[-3:]}, not 1 to {len(numbers)} in order')
    source = open(os.path.join(REPO, 'source', 'dmangos', 'world', 'data', 'database', 'schema.d')).read()
    declared = re.search(r'enum uint worldSchemaVersion = (\d+);', source)
    if not declared:
        problems.append('schema.d: no `enum uint worldSchemaVersion = N;`')
    elif numbers and int(declared.group(1)) != max(numbers):
        problems.append(f'worldSchemaVersion is {declared.group(1)}, the newest migration {max(numbers):04d}: '
                        'change it with the migration')
    for p in problems:
        print(p)
    if problems:
        sys.exit(1)
    print(f'the server needs world schema version {max(numbers)}, the newest migration')


if __name__ == '__main__':
    main()
