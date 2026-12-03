#!/usr/bin/env python3
"""Checks docs/visual: every plate's files, linked plates and boxes exist, and index.html loads every plate file.

    tools/harness/atlas-check.py [--uncovered]    also list the source files no plate names
"""
import glob, os, re, sys

REPO = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..')
VISUAL = os.path.join(REPO, 'docs', 'visual')
index = open(os.path.join(VISUAL, 'index.html')).read()
problems, plates, sources, links, figures = [], set(), set(), [], 0
for path in sorted(glob.glob(os.path.join(VISUAL, 'plates', '*.js'))):
    name, text = os.path.basename(path), open(path).read()
    if f'plates/{name}' not in index:
        problems.append(f'index.html does not load {name}')
    for m in re.finditer(r"plate\('([^']+)', '([^']+)', (?:'([^']+)'|\"([^\"]+)\"), \{(.*?)\}\)", text):
        if m.group(2) in plates:
            problems.append(f'two plates are called {m.group(2)}')
        plates.add(m.group(2))
        meta = dict(re.findall(r"(\w+): '([^']*)'", m.group(5)))
        sources |= set(meta.get('src', '').split())
        links += [(m.group(2), s) for s in meta.get('see', '').split()]
        if 'doc' in meta and not os.path.exists(os.path.join(REPO, 'docs', meta['doc'])):
            problems.append(f'{m.group(2)}: no docs/{meta["doc"]}')
    for title, body in re.findall(r"\.flow\((?:'([^']*)'|\"[^\"]*\"), `(.*?)`\)", text, re.S):
        figures += 1
        lines = [l.strip() for l in body.split('\n') if l.strip()]
        boxes = [l.split()[0] for l in lines if re.match(r'\w+ -?[\d.]+,-?[\d.]+ ', l)]
        for b in {b for b in boxes if boxes.count(b) > 1}:
            problems.append(f'{name}, {title}: box {b} twice')
        for l in lines:
            if re.match(r'\w+ -?[\d.]+,-?[\d.]+ ', l):
                m = re.search(r' >([\w-]+)$', l)
                if m:
                    links.append((f'{name}, {title}', m.group(1)))
                continue
            m = re.match(r'(\w+) ~?> (\w+)(?: : .*)?$', l)
            if not m:
                problems.append(f'{name}, {title}: cannot read "{l}"')
            elif not {m.group(1), m.group(2)} <= set(boxes):
                problems.append(f'{name}, {title}: no such box in "{l}"')
    if text.count('plate(') != len(re.findall(r"plate\('[^']+', '[^']+', (?:'[^']+'|\"[^\"]+\"), \{.*?\}\)", text)):
        problems.append(f'{name}: a plate( line is not in the usual form')
problems += [f'{who}: no plate {to}' for who, to in links if to not in plates]
problems += [f'no source/dmangos/{s}' for s in sorted(sources) if not os.path.exists(os.path.join(REPO, 'source', 'dmangos', s))]
if '--uncovered' in sys.argv:
    root = os.path.join(REPO, 'source', 'dmangos')
    for f in sorted(glob.glob(os.path.join(root, '**', '*.d'), recursive=True)):
        rel = os.path.relpath(f, root)
        if rel not in sources and not re.search(r'(^|/)tests/|^content/|^protocol/|/real|^loadgen/', rel):
            print(rel)
for p in problems:
    print(p)
print(f'{len(plates)} plates, {len(sources)} source files named')
sys.exit(1 if problems else 0)
