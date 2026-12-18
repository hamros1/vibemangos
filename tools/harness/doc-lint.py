#!/usr/bin/env python3
"""The documents name files and modules that exist (docs/DEVELOPING.md, "Test tiers").

Reads the living documents (README.md, docs/*.md and the folders of docs/ that describe this server, not the surveys
and research notes, which quote other cores) for what they name in backticks or as a path:
- a file of this repository (`gmactions.d`, `world/gm/actions.d`, tools/harness/check.sh): some tracked file must
  have that name, or end in that path;
- a module (`dmangos.world.gm.call`): a module or package of source/, or a name its parent module declares
  (`dmangos.protocol.packet.Packet`).
Fails on any that does not. A document that must name a file that is gone (history, a plan) says so on the line:
`(gone)`, `(was ...)`, `(planned)`, `(removed)` or `(renamed)`.

    tools/harness/doc-lint.py
"""
import os, re, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, '..', '..'))
# Folders of docs/ that quote other projects' files (surveys, research, upstream issue lists): not checked.
SKIP = ('docs/research/', 'docs/tbc-survey/', 'docs/wotlk-survey/', 'docs/visual/', 'docs/upstream-')
FILE = re.compile(r'(?<![\w/.$~-])((?:[\w.-]+/)*[\w-]+(?:\.[\w-]+)*\.(?:d|py|sh))(?![\w-])')
PATH = re.compile(r'(?<![\w/.$~-])((?:source|tools|docs|config|thirdparty)/[\w./-]*[\w-])')
MODULE = re.compile(r'(?<![\w.])(dmangos(?:\.\w+)+)')
EXCUSED = re.compile(r'\((?:gone|was\b|planned|removed|renamed)', re.I)


def tracked():
    out = subprocess.run(['git', 'ls-files'], cwd=REPO, capture_output=True, text=True, check=True).stdout
    files = [f for f in out.split('\n') if f]
    names = set(os.path.basename(f) for f in files)
    dirs = set()
    for f in files:
        d = os.path.dirname(f)
        while d:
            dirs.add(d)
            d = os.path.dirname(d)
    return files, names, dirs


def file_exists(token, files, names, dirs):
    if '.d/' in token:  # `petai.d/pethandlers.d`: either
        return all(file_exists(t + ('' if t.endswith('.d') else '.d'), files, names, dirs) for t in token.split('.d/'))
    token = token.rstrip('/.')
    while token.startswith('../'):
        token = token[3:]
    if '/' not in token and token in names or token in dirs or os.path.exists(os.path.join(REPO, token)):
        return True
    suffix = '/' + token
    if '/' in token and (any(f.endswith(suffix) for f in files) or any(d.endswith(suffix) for d in dirs)):
        return True
    # (a local file, sql/local/..., is not in the repository)
    return subprocess.run(['git', 'check-ignore', '-q', token], cwd=REPO).returncode == 0


def module_exists(name):
    parts = name.split('.')
    path = os.path.join(REPO, 'source', *parts)
    if os.path.exists(path + '.d') or os.path.isdir(path):
        return True
    parent = os.path.join(REPO, 'source', *parts[:-1])
    for f in (parent + '.d', os.path.join(parent, 'package.d')):
        if os.path.exists(f) and re.search(r'\b%s\b' % re.escape(parts[-1]), open(f, errors='replace').read()):
            return True
    return False


def documents():
    found = [os.path.join(REPO, 'README.md')]
    for root, _, fs in os.walk(os.path.join(REPO, 'docs')):
        found += [os.path.join(root, f) for f in fs if f.endswith('.md')]
    return sorted(f for f in found if not os.path.relpath(f, REPO).startswith(SKIP))


def main():
    files, names, dirs = tracked()
    bad = []
    for doc in documents():
        rel = os.path.relpath(doc, REPO)
        for n, line in enumerate(open(doc, errors='replace'), 1):
            if EXCUSED.search(line):
                continue
            for token in set(FILE.findall(line)) | set(PATH.findall(line)):
                if '*' not in token and not file_exists(token, files, names, dirs):
                    bad.append('%s:%d: no file %s' % (rel, n, token))
            for name in set(MODULE.findall(line)):
                if not module_exists(name.rstrip('.')):
                    bad.append('%s:%d: no module %s' % (rel, n, name))
    for line in bad:
        print(line)
    print('doc-lint: %d documents, %d names of files or modules that do not exist' % (len(documents()), len(bad)))
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
