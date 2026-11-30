#!/usr/bin/env python3
"""A cluster of one node: the cluster's code path on a single server.

One world node that is its own coordinator (the coordinator address its own) and serves its clients. A character is
created, enters the world, speaks and hears itself, logs out, and logs in again; the node claims it for its write
stream in the database (`dmangos_character_owner`, docs/CLUSTER.md "Characters fenced in the database"), so its
saves are written. The server the operator runs alone takes the same paths, cluster or not, as far as one node
can: this case keeps the clustered ones working with no other node to lean on.
"""

import json
import os
import subprocess
import sys

from cluster_fixture import AUTH, REPO, available_ports, run_test, wait_for


NAME = "Solonode"
ACCOUNT = "SOLONODE"
PASSWORD = "TESTSOLONODE"
REALM = 1
NODE = 1


def run(fixture):
    login = fixture.fresh_schema("login", "classicrealmd.sql")
    characters = fixture.fresh_schema("chars", "classiccharacters.sql")
    world_port, cluster_port, auth_port = available_ports(3)
    config = dict(fixture.base, realm_id=REALM, login_database=login, character_database=characters,
                  bind_address="127.0.0.1", idle_timeout=240, port=world_port, write_log="node1.writes")
    # Its own coordinator: the coordinator's address is its own (a quorum needs three voters).
    config["cluster"] = dict(name="single-node", node_id=NODE, listen_address="127.0.0.1", listen_port=cluster_port,
                             advertise_address="127.0.0.1", coordinator=f"127.0.0.1:{cluster_port}")
    node = fixture.start_world("node1", config)
    wait_for("the node listening", lambda: "listening on" in fixture.log("node1"), 30)

    auth = fixture.directory / "auth.json"
    auth.write_text(json.dumps(dict(login_database=login, mysql_library=fixture.base["mysql_library"],
                                    bind_address="127.0.0.1", port=auth_port, realms_state_update_delay=1)))
    subprocess.run([AUTH, "-c", auth, "account", "create", ACCOUNT, PASSWORD], cwd=fixture.directory, check=True,
                   timeout=15, stdout=subprocess.DEVNULL)
    fixture.start("auth", [AUTH, "-c", auth])
    wait_for("auth listening", lambda: "listening on" in fixture.log("auth"), 15)

    def client(label, *actions):
        env = dict(os.environ, WORLD=f"127.0.0.1:{world_port}")
        process = fixture.start(label, [sys.executable, "-u", REPO / "tools/testclient.py", str(auth_port), ACCOUNT,
                                        PASSWORD, *actions], env=env)
        if process.wait(timeout=60):
            raise RuntimeError(f"{label} failed:\n" + fixture.log(label)[-2500:])
        return fixture.log(label)

    created = client("create", "enum", f"create:{NAME}:1:1", "drop")
    if "(success)" not in created:
        raise RuntimeError(created[-2500:])
    first = client("first", f"login:{NAME}", "say:alone in the cluster", "logout")
    assert "heard: 'alone in the cluster'" in first, "the character could not play"
    guid = fixture.query(f"SELECT guid FROM characters WHERE name='{NAME}'", characters)
    stream = fixture.query(f"SELECT stream FROM dmangos_character_owner WHERE guid={guid}", characters)
    assert stream == str(REALM << 16 | NODE), f"the character is claimed for stream {stream!r}, not this node's"
    second = client("second", f"login:{NAME}", "say:back again", "logout")
    assert "heard: 'back again'" in second, "the character could not play a second time"
    assert node.poll() is None, "the node exited"
    print(f"PASS: one node coordinated itself; '{NAME}' played twice, claimed for its stream {stream}")


if __name__ == "__main__":
    run_test("single-node-cluster", run)
