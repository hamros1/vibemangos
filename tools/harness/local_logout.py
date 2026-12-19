#!/usr/bin/env python3
"""A local character can log in again as soon as its logout completes."""

import json
import os
import re
import subprocess
import sys
import time

from cluster_fixture import AUTH, REPO, available_ports, run_test, wait_for
from departure_retry import GOLD, STALLED, hold_row
from dungeon_recovery import wait


def exercise(fixture):
    login = fixture.fresh_schema("login", "login")
    characters = fixture.fresh_schema("chars", "characters")
    world_port, auth_port = available_ports(2)
    auth = fixture.directory / "auth.json"
    auth.write_text(json.dumps(dict(login_database=login, mysql_library=fixture.base["mysql_library"],
                                    bind_address="127.0.0.1", port=auth_port, realms_state_update_delay=1)))
    name, password = "Localwalker", "TESTLOCALLOGOUT"
    subprocess.run([AUTH, "-c", auth, "account", "create", name.upper(), password], cwd=fixture.directory,
                   check=True, timeout=15, stdout=subprocess.DEVNULL)
    fixture.grant_admins(login)
    fixture.start("auth", [AUTH, "-c", auth])
    world = fixture.start_world("world", dict(fixture.base, realm_id=1, bind_address="127.0.0.1", port=world_port,
                                              login_database=login, character_database=characters,
                                              write_log="world.writes"))
    wait_for("the local world and auth servers", lambda: all("listening on" in fixture.log(label)
                                                           for label in ("world", "auth")), 40)

    def client(label, *actions):
        env = dict(os.environ, WORLD=f"127.0.0.1:{world_port}", DMANGOS_TEST_ENUM_SECONDS="15")
        return fixture.start(label, [sys.executable, "-u", REPO / "tools/testclient.py", str(auth_port),
                                     name.upper(), password, *actions], env=env)

    def finish(label, process):
        if process.wait(timeout=25):
            raise RuntimeError(fixture.log(label)[-2500:])
        return fixture.log(label)

    created = finish("create", client("create", f"create:{name}:1:1", "drop"))
    assert "(success)" in created, created[-1500:]
    guid = wait_for("the local character", lambda: fixture.query(
        f"SELECT guid FROM characters WHERE name='{name}'", characters), 10)

    def character(column):
        return fixture.query(f"SELECT {column} FROM characters WHERE guid={guid}", characters)

    change = fixture.directory / "change"
    player = client("player", f"login:{name}", wait(change), f"cmd:.modify gold {GOLD}",
                    "logout", f"login:{name}", "say:right after login", "logout")
    wait_for("the character to be marked online", lambda: character("online") == "1", 10)
    release = hold_row(fixture, characters, guid)
    before = len(fixture.log("world"))
    try:
        change.touch()
        wait_for("the local logout save to stall", lambda: STALLED in fixture.log("world")[before:], 10)
        time.sleep(2)
        tail = fixture.log("player")
        assert "added 0 gold, 7 silver, 77 copper" in tail, "the change before logout was rejected"
        assert not re.search(r"^logout: .*LOGOUT_COMPLETE", tail, re.M), "logout completed before the save"
        assert tail.count("login packets:") == 1, "the second login got ahead of the save"
        assert player.poll() is None and character("money") == "0"
    finally:
        release()

    tail = finish("player", player)
    assert re.findall(r"next level xp \d+, money (\d+)", tail) == ["0", str(GOLD)], "relogin read stale money"
    assert "heard: 'right after login'" in tail and world.poll() is None
    print("PASS: local logout finished once its save was written and the same client logged in again")


def run(fixture):
    previous = fixture.query("SELECT @@GLOBAL.innodb_lock_wait_timeout")
    fixture.query("SET GLOBAL innodb_lock_wait_timeout=1")
    try:
        exercise(fixture)
    finally:
        fixture.query(f"SET GLOBAL innodb_lock_wait_timeout={previous}")


if __name__ == "__main__":
    run_test("local-logout", run)
