#!/usr/bin/env python3
"""A direct-cluster client can log the same character back in as soon as logout completes."""

import re
import time

from cluster_fixture import run_test, wait_for
from departure_retry import GOLD, STALLED, hold_row
from dungeon_recovery import start_cluster, wait
from lease_lapse_arrival import PLACES


def exercise(fixture):
    characters, names, guid, client, nodes, _ = start_cluster(
        fixture, new_party=True, members=1, gateway=False, cluster={"balance_interval_seconds": 600})
    name = names[0]
    arrival = f"'{name}' arrived from another node"

    def offsets():
        return {tag: len(fixture.log(tag)) for tag in nodes}

    def owner_since(before):
        return next((tag for tag in nodes if tag != home and arrival in fixture.log(tag)[before[tag]:]), "")

    def online():
        return fixture.query(f"SELECT online FROM characters WHERE guid={guid}", characters)

    # Find a home connection outside the character's region. The simulation moves without reconnecting.
    map_, x, y, z = PLACES[0]
    fixture.query(f"UPDATE characters SET map={map_},position_x={x},position_y={y},position_z={z},money=0 "
                  f"WHERE guid={guid}", characters)
    wait_for("the initial region grants", lambda: all(
        re.search(r"owns [1-9]\d* region\(s\), lease holds", fixture.log(tag)) for tag in nodes), 30)
    for home_node in (2, 3, 4, 1):
        home = f"node{home_node}"
        before = offsets()
        label = f"probe{home_node}"
        probe = client(label, 0, f"login:{name}", "cmd:.cheat god", "listen:4", "logout", node=home_node)
        if probe.wait(timeout=45):
            raise RuntimeError(fixture.log(label)[-2500:])
        wait_for("the probe to be marked offline", lambda: online() == "0", 10)
        if owner_since(before):
            break
    else:
        raise RuntimeError("no probe was simulated away from its home node")

    before = offsets()
    change = fixture.directory / "change"
    player = client("player", 0, f"login:{name}", wait(change), f"cmd:.modify gold {GOLD}",
                    "logout", f"login:{name}", "say:right after login", "logout", node=home_node)
    owner = wait_for("the character to move off its home node", lambda: owner_since(before), 20)
    # The owner claim is written first, so the stalled write is from the logout, not the arrival.
    wait_for("the owner to mark the character online", lambda: online() == "1", 10)

    release = hold_row(fixture, characters, guid)
    try:
        change.touch()
        wait_for("the owner to log the departure",
                 lambda: "left the world (logged out)" in fixture.log(owner)[before[owner]:], 24)
        wait_for("the owner to retry the stalled write", lambda: STALLED in fixture.log(owner)[before[owner]:], 8)
        time.sleep(2)
        tail = fixture.log("player")
        assert "added 0 gold, 7 silver, 77 copper" in tail, "the change before logout was rejected"
        assert not re.search(r"^logout: .*LOGOUT_COMPLETE", tail, re.M), "logout completed before the save"
        assert tail.count("login packets:") == 1, "the second login got ahead of the first owner's save"
        assert player.poll() is None, "the client exited while the save waited"
        assert fixture.query(f"SELECT money FROM characters WHERE guid={guid}", characters) == "0"
    finally:
        release()

    if player.wait(timeout=35):
        raise RuntimeError(fixture.log("player")[-2500:])
    tail = fixture.log("player")
    assert re.findall(r"next level xp \d+, money (\d+)", tail) == ["0", str(GOLD)], "relogin read stale money"
    assert "heard: 'right after login'" in tail, "the client could not play on the same connection"
    assert all(process.poll() is None for process in nodes.values()), "a node exited"
    print(f"PASS: {owner} saved the direct client's logout before {home} let that client log in again")


def run(fixture):
    previous = fixture.query("SELECT @@GLOBAL.innodb_lock_wait_timeout")
    fixture.query("SET GLOBAL innodb_lock_wait_timeout=1")
    try:
        exercise(fixture)
    finally:
        fixture.query(f"SET GLOBAL innodb_lock_wait_timeout={previous}")


if __name__ == "__main__":
    run_test("direct-logout", run)
