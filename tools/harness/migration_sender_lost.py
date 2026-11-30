#!/usr/bin/env python3
"""A worker lost while the next one waits for its writes: the arrival goes on once its lease has run out.

A gateway player teleports to a place another worker simulates (`migrateTo`), while a second MariaDB session
holds the character's row, so the old worker's save before the move cannot be written. The next worker holds the
arrival for those writes (docs/CLUSTER.md, "A move waits at the next node"). The old worker is then killed: its
writes are never written. The next worker sees it gone from the cluster's view, waits for its lease and the
margin to run out (no write of it can land after), and loads the player from what the database holds, as after a
crash of that worker. The player plays on there.
"""

import time

from cluster_fixture import run_test, wait_for
from departure_retry import hold_row
from dungeon_recovery import wait
from migration_stall import VOTERS, arrived, choose_move


def exercise(fixture):
    (characters, names, guid, client, nodes), (to_map, tx, ty, tz), host, there = choose_move(fixture)
    name = names[0]
    moving, after = fixture.directory / "moving", fixture.directory / "after"
    player = client("player", 0, f"login:{name}", "cmd:.cheat god", wait(moving),
                    f"cmd:.go coords {to_map} {tx} {ty} {tz}", wait(after), "listen:4", "say:after the loss",
                    "logout")
    offsets = {tag: len(fixture.log(tag)) for tag in VOTERS}
    wait_for("the player on its first worker", lambda: arrived(fixture, name, offsets) == host, 30)
    offsets = {tag: len(fixture.log(tag)) for tag in VOTERS}

    release = hold_row(fixture, characters, guid)
    try:
        moving.touch()
        wait_for("the player to leave its first worker",
                 lambda: f"'{name}' moves to node" in fixture.log(host)[offsets[host]:], 20)
        time.sleep(1)  # the move reaches the next worker (through the gateway), which holds it
        assert not arrived(fixture, name, offsets, besides=host), "the player arrived before its save was written"
        nodes[host].kill()
        nodes[host].wait(timeout=10)
        print(f"killed {host} while {there} waited for its writes", flush=True)
    finally:
        release()

    wait_for(f"{there} to see the old worker gone",
             lambda: "whose writes an arrival waits for, is gone" in fixture.log(there)[offsets[there]:], 30)
    wait_for("the player to arrive once the old worker's lease has run out",
             lambda: arrived(fixture, name, offsets, besides=host) == there, 40)
    after.touch()
    if player.wait(timeout=60):
        raise RuntimeError(fixture.log("player")[-2500:])
    assert "heard: 'after the loss'" in fixture.log("player"), "the player could not play on after the loss"
    assert all(process.poll() is None for tag, process in nodes.items() if tag != host), "another node exited"
    print(f"PASS: {host} was lost while {there} waited for its writes; the player arrived once its lease ran out")


def run(fixture):
    previous = fixture.query("SELECT @@GLOBAL.innodb_lock_wait_timeout")
    fixture.query("SET GLOBAL innodb_lock_wait_timeout=1")
    try:
        exercise(fixture)
    finally:
        fixture.query(f"SET GLOBAL innodb_lock_wait_timeout={previous}")


if __name__ == "__main__":
    run_test("migration-sender-lost", run)
