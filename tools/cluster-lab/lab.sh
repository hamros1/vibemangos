#!/usr/bin/env bash
# A 3.3.5a cluster on one computer: every "machine" is a Docker container with its own address on a private network
# (docs/CLUSTER.md, "A cluster on one computer").
#
#   lab.sh build          compile the servers and make the machines' image
#   lab.sh create         make the databases, as copies, and the configs (refuses if they exist)
#   lab.sh up | down      start or stop every machine
#   lab.sh windows        a kitty window: one terminal a machine with its log, and a tab with a shell on each
#   lab.sh status         the machines, and each node's last word on the cluster
#   lab.sh kill N         node N dies at once (as by a power cut); `start N` brings it back
#   lab.sh stop N         node N stops cleanly, handing its part of the world over (the leading node cannot: as `kill`)
#   lab.sh unplug N | plug N        pull node N's network cable, and put it back
#   lab.sh lag N MS | lag N off     everything node N sends takes MS milliseconds longer
#   lab.sh logs N         follow node N's log
#   lab.sh destroy        remove the machines, their databases and configs
#
# Copies from the database server at LAB_SOCKET, only reading it: LAB_WORLD, LAB_CHARACTERS and LAB_LOGIN.
set -euo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
lab="${LAB_DIR:-$HOME/.cache/dmangos-cluster-lab}"
data="${LAB_DATA:-$HOME/dmangos-server/data-3.3.5a}"
socket="${LAB_SOCKET:-$HOME/.cache/dmangos-harness/run/mysql.sock}"
world="${LAB_WORLD:-wotlkworld}" characters="${LAB_CHARACTERS:-wotlkcharacters}" login="${LAB_LOGIN:-tbcrealmd}"
net=dmangos-lab image=dmangos-lab-machine volume=dmangos-lab-db
prefix=10.77.0
nodes="1 2 3"
realm=4 world_port=8085 cluster_port=9002

die() { echo "lab: $*" >&2; exit 1; }
node_ip() { echo "$prefix.2$1"; }
check_node() { case " $nodes " in *" ${1:-} "*) ;; *) die "which node? one of: $nodes";; esac; }
exists() { docker container inspect "$1" >/dev/null 2>&1; }
in_db() { docker exec -i lab-db mariadb -uroot "$@"; }

build() {
    local free # (the optimized world server takes about 20 GB to compile: short of that it freezes the computer)
    free=$(awk '/^MemAvailable/ {print int($2 / 1048576)}' /proc/meminfo)
    [ "$free" -ge 24 ] || die "compiling takes about 20 GB of memory and $free GB are free: lab.sh down, or close something"
    mkdir -p "$lab/bin"
    docker build -q -t "$image" "$repo/tools/cluster-lab" >/dev/null
    . "$repo/tools/harness/common.sh"
    cd "$repo"
    local flags="-O -release -boundscheck=on -version=Have_dmangos -version=ClientWotlk -Isource"
    # shellcheck disable=SC2046,SC2086
    with_build_lock dmd $flags -of="$lab/bin/worldserver.new" $(find source -name '*.d' ! -path '*/auth/main.d' \
        ! -path '*/extractor/*' ! -path '*/loadgen/main.d') thirdparty/build/libdmnav.a -L-lstdc++
    # shellcheck disable=SC2086
    with_build_lock dmd -i=dmangos $flags -of="$lab/bin/authserver.new" source/dmangos/auth/main.d \
        thirdparty/build/libdmnav.a -L-lstdc++
    mv "$lab/bin/worldserver.new" "$lab/bin/worldserver"; mv "$lab/bin/authserver.new" "$lab/bin/authserver"
    rm -f "$lab"/bin/*.o
    git -C "$repo" log -1 --format='built %h %s'
}

start_db() {
    if exists lab-db; then docker start lab-db >/dev/null; else
        docker run -d --name lab-db --hostname db --network "$net" --ip "$prefix.10" -v "$volume:/var/lib/mysql" \
            "$image" sh -c 'chown mysql:mysql /var/lib/mysql; [ -d /var/lib/mysql/mysql ] ||
                mariadb-install-db --user=mysql --datadir=/var/lib/mysql >/dev/null
                exec mariadbd --user=mysql --bind-address=0.0.0.0 --max-connections=500' >/dev/null
    fi
    for _ in $(seq 60); do in_db -e 'SELECT 1' >/dev/null 2>&1 && return; sleep 1; done
    die "the database did not start: docker logs lab-db"
}

create() {
    [ -x "$lab/bin/worldserver" ] || die "no servers yet: lab.sh build"
    [ -d "$data/dbc" ] || die "no client data in $data (LAB_DATA)"
    [ -S "$socket" ] || die "no database server at $socket (LAB_SOCKET)"
    ! docker volume inspect "$volume" >/dev/null 2>&1 || die "there is a lab already: lab.sh destroy removes it"
    umask 077
    docker network inspect "$net" >/dev/null 2>&1 || docker network create --subnet "$prefix.0/24" "$net" >/dev/null
    start_db
    local password key
    password="$(openssl rand -hex 16)" key="$(openssl rand -hex 32)"
    for copy in "$world labworld" "$characters labcharacters" "$login lablogin"; do
        set -- $copy
        echo "copying $1"
        in_db -e "CREATE DATABASE $2"
        docker run --rm --user "$(id -u)" -v "$(dirname "$socket"):/from" "$image" mariadb-dump \
            --socket="/from/$(basename "$socket")" -umangos --single-transaction --skip-lock-tables "$1" |
            LC_ALL=C sed 's/ DEFINER=`[^`]*`@`[^`]*`//; s/ DEFINER=``//; s,/\*!50017 \*/ ,,' | in_db "$2" # (triggers are ours)
    done
    in_db <<SQL
CREATE USER 'mangos'@'$prefix.%' IDENTIFIED BY '$password';
GRANT ALL PRIVILEGES ON labworld.* TO 'mangos'@'$prefix.%';
GRANT ALL PRIVILEGES ON labcharacters.* TO 'mangos'@'$prefix.%';
GRANT ALL PRIVILEGES ON lablogin.* TO 'mangos'@'$prefix.%';
DELETE FROM lablogin.realmlist WHERE id <> $realm;
UPDATE lablogin.realmlist SET name = 'dmangos cluster lab', address = '$(node_ip 1)', port = $world_port WHERE id = $realm;
SQL
    PASSWORD="$password" KEY="$key" python3 - "$repo" "$lab" "$prefix" "$realm" "$world_port" "$cluster_port" $nodes <<'PY'
import json, os, sys
repo, lab, prefix, realm, port, cluster_port, *nodes = sys.argv[1:]
def db(name): return f"{prefix}.10;3306;mangos;{os.environ['PASSWORD']};{name}"
library = "/usr/lib/x86_64-linux-gnu/libmariadb.so.3"
address = lambda n: f"{prefix}.2{n}:{cluster_port}"
for n in nodes:
    c = json.load(open(f"{repo}/config/worldserver-wotlk.example.json"))
    c.update(realm_id=int(realm), port=int(port), data_dir="/data", mysql_library=library, login_database=db("lablogin"),
        world_database=db("labworld"), character_database=db("labcharacters"), write_log="/state/writes.log",
        gm_command_log="/state/gmcommand.log", motd=f"Cluster lab")
    c["cluster"].update(node_id=int(n), name="lab", key=os.environ["KEY"], listen_address="0.0.0.0",
        listen_port=int(cluster_port), advertise_address=f"{prefix}.2{n}", client_address=f"{prefix}.2{n}:{port}",
        coordinator=address(nodes[0]), voters=[{"node_id": int(v), "address": address(v)} for v in nodes], vote_file="/state/vote")
    os.makedirs(f"{lab}/node{n}", exist_ok=True)
    json.dump(c, open(f"{lab}/node{n}/worldserver.json", "w"), indent=2)
c = json.load(open(f"{repo}/config/authserver.example.json"))
c.update(login_database=db("lablogin"), mysql_library=library)
os.makedirs(f"{lab}/login", exist_ok=True)
json.dump(c, open(f"{lab}/login/authserver.json", "w"), indent=2)
PY
    echo "ready: lab.sh up, then lab.sh windows"
}

# machine NAME IP STATE-DIRECTORY PROGRAM... (with a terminal, -t: the servers colour their log only on one)
machine() {
    local name=$1 ip=$2 state=$3; shift 3
    if exists "lab-$name"; then docker start "lab-$name" >/dev/null; else
        docker run -dt --init --name "lab-$name" --hostname "$name" --network "$net" --ip "$ip" --cap-add NET_ADMIN \
            --user "$(id -u):$(id -g)" -v "$lab/bin:/server:ro" -v "$data:/data:ro" -v "$state:/state" -v /etc/localtime:/etc/localtime:ro -w /state \
            --stop-timeout 60 --memory 3g --memory-swap 3g "$image" "$@" >/dev/null
    fi
}
start_node() { machine "node$1" "$(node_ip "$1")" "$lab/node$1" /server/worldserver -c /state/worldserver.json; }

up() {
    [ -f "$lab/login/authserver.json" ] || die "no lab yet: lab.sh create"
    start_db
    machine login "$prefix.11" "$lab/login" /server/authserver --config /state/authserver.json
    for n in $nodes; do start_node "$n"; done
    echo "started. In the client's realmlist.wtf: set realmlist $prefix.11"
}

down() { for n in $nodes; do docker stop "lab-node$n" & done 2>/dev/null >&2; wait; docker stop lab-login lab-db >/dev/null 2>&1 || true; }

windows() {
    command -v kitty >/dev/null || die "kitty is not installed; lab.sh logs N in terminals of your own does the same"
    local session="$lab/windows.session" m
    {
        echo "new_tab logs"; echo "layout grid"
        for m in node1 node2 node3 login db; do
            echo "launch --title $m sh -c 'while :; do docker logs -f --tail 30 lab-$m; echo \"-- $m is down --\"; sleep 2; done'"
        done
        echo "launch --title control bash -c 'cd \"$repo\"; alias lab=tools/cluster-lab/lab.sh; tools/cluster-lab/lab.sh help; exec bash'"
        echo "new_tab shells"; echo "layout grid"
        for m in node1 node2 node3 login db; do
            echo "launch --title $m sh -c 'while :; do docker exec -it lab-$m bash; sleep 2; done'"
        done
    } > "$session"
    setsid kitty --title "dmangos cluster lab" --start-as maximized --session "$session" >/dev/null 2>&1 < /dev/null &
}

status() {
    docker ps -a --filter name=^lab- --format 'table {{.Names}}\t{{.Status}}'
    for n in $nodes; do
        echo "node$n: $(docker logs --tail 4000 "lab-node$n" 2>&1 | grep -E 'cluster' | tail -1 | cut -c1-220)"
    done
}

command="${1:-help}"; shift || true
case "$command" in
build|create|up|down|windows|status) "$command";;
kill) check_node "${1:-}"; docker kill "lab-node$1" >/dev/null; echo "node $1 is dead";;
stop) check_node "${1:-}"; docker stop "lab-node$1" >/dev/null; echo "node $1 has stopped";;
start) check_node "${1:-}"; start_node "$1"; echo "node $1 starts";;
unplug) check_node "${1:-}"; docker network disconnect "$net" "lab-node$1"; echo "node $1 is cut off";;
plug) check_node "${1:-}"; docker network connect --ip "$(node_ip "$1")" "$net" "lab-node$1"; echo "node $1 is back";;
lag) check_node "${1:-}"
    if [ "${2:-}" = off ]; then docker exec -u 0 "lab-node$1" tc qdisc del dev eth0 root
    else docker exec -u 0 "lab-node$1" tc qdisc replace dev eth0 root netem delay "${2:?how many milliseconds}ms"; fi;;
logs) check_node "${1:-}"; exec docker logs -f --tail 50 "lab-node$1";;
destroy)
    docker rm -f lab-login lab-db $(for n in $nodes; do echo "lab-node$n"; done) >/dev/null 2>&1 || true
    docker volume rm "$volume" >/dev/null 2>&1 || true; docker network rm "$net" >/dev/null 2>&1 || true
    rm -rf "$lab"/node[0-9] "$lab/login" "$lab/windows.session"; echo "removed (the built servers stay in $lab/bin)";;
*) sed -n '2,/^set /p' "$0" | grep '^#' | sed 's/^# \{0,1\}//';;
esac
