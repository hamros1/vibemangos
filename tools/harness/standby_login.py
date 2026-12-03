#!/usr/bin/env python3
"""Kill the coordinator while an account plays on one worker and logs in on another: never in the world twice.

Single-standby mode. The account's character plays from worker node 3, its client connected there (simulated
there, or on node 4 if node 4 owns its ground). The coordinator is killed, and at once the same account logs in
on node 4. The standby takes over knowing no session; node 3 claims its session again as already granted, node
4's login is a new one and waits one lease. The new login evicts node 3's session, whose character is saved and
leaves the world where it is simulated, and only then enters the world on node 4. The harness watches the logs
every 50 ms and fails if node 4 lets the character in while it is still in the world.
"""

import asyncio
import os
import re
import signal
import time

from cluster_fixture import available_ports, run_test, wait_for
from cluster_proxy import ClusterProxy
from standby_cluster import COORDINATOR, FOURTH, NODES, STANDBY, TAKEOVER, WORKER, StandbyCluster


NAME = "Standwalker"
CELL = 533.3333 / 8


def stand_on_a_survivor(cluster):
    """Puts the character, not logged in, on ground of node 3 or 4: the killed coordinator must not simulate it."""
    def places():
        owned = set()
        for node in (WORKER, FOURTH):
            lists = re.findall(r"this node owns \[([^\]]*)\]", cluster.log(node))
            if not lists or not lists[-1]:
                return None
            # A short list says where each region is, in brackets.
            owned |= {int(r) for r in re.sub(r" \([^)]*\)", "", lists[-1]).split(",")}
        found = []
        for region, *cells in re.findall(r"region (\d+): map 0, cells x (-?\d+)\.\.(-?\d+), y (-?\d+)\.\.(-?\d+)",
                                         cluster.log(COORDINATOR)):  # (only it writes the regions down)
            x0, x1, y0, y1 = map(int, cells)
            if int(region) in owned and x1 - x0 > 6 and y1 - y0 > 6:
                # As near the human start (cell -135, -2) as the region reaches, three cells inside it.
                cell = [min(max(at, low + 3), high - 3) for at, low, high in ((-135, x0, x1), (-2, y0, y1))]
                found.append((abs(cell[0] + 135) + abs(cell[1] + 2), *((c + 0.5) * CELL for c in cell)))
        return min(found)[1:] if found else None
    x, y = wait_for("ground of node 3 or 4", places, 30)
    cluster.fixture.query(f"UPDATE characters SET map=0,position_x={x},position_y={y},position_z=200 WHERE name='{NAME}'",
                          cluster.chars)


def exercise(fixture, proxy, world_ports, auth_port):
    cluster = StandbyCluster(fixture, proxy, world_ports, auth_port, "standby-login", gateway=False,
                             account="STANDBYLOGIN", password="TESTSTANDBYLOGIN")
    cluster.create(NAME, WORKER)
    stand_on_a_survivor(cluster)
    entered = f"entered the world as '{NAME}'"
    left = f"left the world (disconnected); '{NAME}' saved at"  # the evicted session's, not the new one's logout
    alive = (STANDBY, WORKER, FOURTH)

    held = fixture.directory / "held"
    first = cluster.client("first", WORKER, f"login:{NAME}", f"waitfile:{held}", "logout")
    wait_for("the character in the world on node 3", lambda: entered in cluster.log(WORKER, alive), 30)
    offsets = {node: len(cluster.log(node)) for node in NODES}

    os.kill(cluster.processes[COORDINATOR].pid, signal.SIGKILL)
    second = cluster.client("second", FOURTH, f"login:{NAME}", "say:after the takeover", "logout")

    left_at = entered_at = None
    deadline = time.monotonic() + 60
    while entered_at is None and time.monotonic() < deadline:
        now = time.monotonic()
        # Saved and gone where it was simulated: node 3, or node 4 for node 3's client.
        if left_at is None and any(left in cluster.log(node, alive)[offsets[node]:] for node in (WORKER, FOURTH)):
            left_at = now
        if entered in cluster.log(FOURTH, alive)[offsets[FOURTH]:]:
            entered_at = now
            assert left_at is not None, "node 4 let the character in while it was still in the world"
        time.sleep(0.05)
    if entered_at is None:
        raise RuntimeError("the second login never entered the world:\n" + fixture.log("second")[-2500:])
    # Within one poll both can show; where both are node 4's, its log orders them.
    fourth = cluster.log(FOURTH)[offsets[FOURTH]:]
    assert left not in fourth or fourth.index(left) < fourth.index(entered), \
        "node 4 let the character in before its first session had left the world there"
    held.touch()
    if second.wait(timeout=40):
        raise RuntimeError(fixture.log("second")[-2500:])
    first.wait(timeout=30)
    standby = cluster.log(STANDBY)[offsets[STANDBY]:]
    assert TAKEOVER in standby, "the standby did not take over"
    assert "logged in again; its session on node 3 is ended" in standby, "node 3's session was never evicted"
    assert "heard: 'after the takeover'" in fixture.log("second"), "the second login could not play"
    print(f"PASS: after the takeover the second login entered the world {entered_at - left_at:.2f} s after the "
          "first had left it, never alongside it", flush=True)


def run(fixture):
    async def with_proxy():
        ports = available_ports(2 * len(NODES) + 1)
        peer_ports = dict(zip(NODES, ports))
        world_ports = dict(zip(NODES, ports[len(NODES):]))
        async with ClusterProxy(peer_ports) as proxy:
            await asyncio.to_thread(exercise, fixture, proxy, world_ports, ports[-1])

    asyncio.run(with_proxy())


if __name__ == "__main__":
    run_test("standby-login", run)
