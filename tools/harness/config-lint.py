#!/usr/bin/env python3
"""Every setting the servers read is in their example configuration files (config/*.example.json).

A setting is a field of the configuration structs, by its JSON key: `@JsonName("key")`, else the field's name
(`dmangos.json`). The examples are where an operator learns what can be set, so each names every key, at its default
or the example's own value; a struct's field (`cluster`, `classic_changes`, `auction_bot`) names every key of that
struct. Exits 1 and lists what is missing."""
import json
import os
import re
import sys

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SOURCE = os.path.join(REPO, "source", "dmangos")
# The structs a configuration is made of: name, module.
STRUCTS = {
    "WorldConfig": "world/core/config.d",
    "AuctionBotConfig": "world/core/config.d",
    "ClassicChanges": "world/core/classicchanges.d",
    "ClusterConfig": "cluster/config.d",
    "AuthConfig": "auth/config.d",
}
EXAMPLES = {
    "config/worldserver.example.json": "WorldConfig",
    "config/worldserver-tbc.example.json": "WorldConfig",
    "config/worldserver-wotlk.example.json": "WorldConfig",
    "config/authserver.example.json": "AuthConfig",
}
NOT_FIELDS = {"return", "import", "enum", "static", "alias", "if", "else", "foreach", "assert", "auto"}


def struct_body(source, name):
    """The text at the top level of struct `name`'s body (its functions' bodies left out), comments removed."""
    match = re.search(r"\nstruct %s\b[^{]*\{" % name, source)
    if match is None:
        sys.exit("config-lint: struct %s not found" % name)
    i, depth, top = match.end(), 1, []
    while depth:
        c = source[i]
        i += 1
        if c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if depth == 1:
                top.append(";")  # (a function's body ends a declaration)
        elif depth == 1:
            top.append(c)
    return re.sub(r"//[^\n]*|/\*.*?\*/|/\+.*?\+/", "", "".join(top), flags=re.S)


def fields(name):
    """The (key, type) of each data field of struct `name`, in order."""
    source = open(os.path.join(SOURCE, STRUCTS[name])).read()
    found = []
    for declaration in struct_body(source, name).split(";"):
        text = " ".join(declaration.split())
        match = re.match(r'(?:@JsonName\("([^"]+)"\)\s+)?(?:const\s+)?([\w\[\]]+)\s+(\w+)(\s*=.*)?$', text)
        if match and match.group(2) not in NOT_FIELDS:
            found.append((match.group(1) or match.group(3), match.group(2)))
    return found


def missing(example, name, prefix=""):
    """The keys of struct `name` that the JSON object `example` lacks, its struct fields' within."""
    absent = []
    for key, kind in fields(name):
        if key not in example:
            absent.append(prefix + key)
        elif kind in STRUCTS and isinstance(example[key], dict):
            absent += missing(example[key], kind, prefix + key + ".")
    return absent


def main():
    failed = False
    for path, name in EXAMPLES.items():
        absent = missing(json.load(open(os.path.join(REPO, path))), name)
        if absent:
            failed = True
            print("%s lacks %d setting(s): %s" % (path, len(absent), ", ".join(absent)))
    if failed:
        print("config-lint: add each at its default (the field's initializer)")
        return 1
    print("config-lint: every setting is in the examples")
    return 0


if __name__ == "__main__":
    sys.exit(main())
