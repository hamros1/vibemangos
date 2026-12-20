# Shared settings of the test harness (sourced by the other scripts). Override with environment variables:
#   DMANGOS_HARNESS  where the harness keeps its database, configurations and logs (~/.cache/dmangos-harness)
#   MARIADB_ROOT     an unpacked MariaDB: usr/sbin/mariadbd and usr/lib/.../libmariadb.so.3 under it
#   CLIENT_DATA      the extracted client data (dbc/, maps/, vmaps/, mmaps/), used read-only
#   WORLDSERVER      the server binary to test (bin/worldserver)
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
H="${DMANGOS_HARNESS:-$HOME/.cache/dmangos-harness}"
MARIADB_ROOT="${MARIADB_ROOT:-$HOME/dmangos-server/mariadb}"
#   DMANGOS_CLIENT_VERSION  the client version tested (docs/VERSIONS.md): its databases and data: 1.12 (default), or
#                    2.4.3. The world database (classicworld, tbcworld) is built from CMaNGOS's (classicmangos,
#                    tbcmangos, imported by hand) whenever our schema or importer changes: db_world
# TBC_CLIENT_DATA   a 2.4.3 client's extracted data (the extractor's output), checked to load if it is there
TBC_CLIENT_DATA="${TBC_CLIENT_DATA:-$HOME/dmangos-server/data-2.4.3}"
# WOTLK_CLIENT_DATA a 3.3.5a client's extracted data (its DBC files), checked to load if it is there
WOTLK_CLIENT_DATA="${WOTLK_CLIENT_DATA:-$HOME/dmangos-server/data-3.3.5a}"
# WOTLK_TEST_WORLD can name a migrated scratch copy for the Wrath login, fix reruns and gameplay tests.
WOTLK_TEST_WORLD="${WOTLK_TEST_WORLD:-wotlkworld}"
CLIENT_VERSION="${DMANGOS_CLIENT_VERSION:-1.12}"
case "$CLIENT_VERSION" in
    1.12) LOGIN_DB_NAME=classicrealmd CHARACTER_DB_NAME=classiccharacters WORLD_DB_NAME=classicworld
          UPSTREAM_DB_NAME=classicmangos WORLD_FIXES=classic
          DEFAULT_CLIENT_DATA="$HOME/dmangos-server/data" ;;
    2.4.3) LOGIN_DB_NAME=tbcrealmd CHARACTER_DB_NAME=tbccharacters WORLD_DB_NAME=tbcworld
          UPSTREAM_DB_NAME=tbcmangos WORLD_FIXES=tbc
          DEFAULT_CLIENT_DATA="$TBC_CLIENT_DATA" ;;
    *) echo "the harness knows no client version $CLIENT_VERSION (DMANGOS_CLIENT_VERSION)" >&2; exit 2 ;;
esac
CLIENT_DATA="${CLIENT_DATA:-$DEFAULT_CLIENT_DATA}"
WORLDSERVER="${WORLDSERVER:-$REPO/bin/worldserver}"
LOADGEN="${LOADGEN:-$REPO/bin/loadgen}"
MYSQL_LIB="$(find "$MARIADB_ROOT/usr/lib" -name 'libmariadb.so.3' 2>/dev/null | head -1)"
SOCK="$H/run/mysql.sock"
# Where check.sh builds and keeps its test binary and fast servers: by default in the harness, but one per
# worktree when several sessions check at once (they share the harness's database).
BUILD="${DMANGOS_BUILD_DIR:-$H}"
# The harness's MariaDB runs without grant tables, on a private socket only: any password works.
db_info() { echo ".;$SOCK;mangos;harness;$1"; }

# How many processes of about $1 GB fit in the memory free now, at most the cores, at least one. The compilers of
# the unit tests take up to 4 GB each: as many as the cores would run this machine out of memory.
jobs_for() {
    free_kb=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo 2>/dev/null)
    jobs=$(( ${free_kb:-0} / ($1 * 1024 * 1024) ))
    cores=$(nproc)
    [ "$jobs" -gt "$cores" ] && jobs=$cores
    [ "$jobs" -lt 1 ] && jobs=1
    echo "$jobs"
}

# Runs "$@" holding the machine's one build lock: the compilers of two checks at once (two agents, two
# worktrees) do not add up past the memory, whatever harness directory each uses.
BUILD_LOCK="${DMANGOS_BUILD_LOCK:-${XDG_RUNTIME_DIR:-/tmp}/dmangos-build.lock}"
# A dmd run here compiles the whole program at once: -lowmem, its collector on, takes a quarter off its peak (the 3.3.5a
# data loader 15 GB, not 20, which took the desktop down on 2026-12-18) for about ten seconds more.
with_build_lock() {
    if [ "$1" = dmd ]; then
        shift
        flock "$BUILD_LOCK" dmd -lowmem "$@"
    else
        flock "$BUILD_LOCK" "$@"
    fi
}

db_running() { [ -f "$H/run/mariadb.pid" ] && kill -0 "$(cat "$H/run/mariadb.pid")" 2>/dev/null; }

# 500 connections: chaos's parallel clusters reach the default 151 when other servers share this database.
# The server outlives the script, so it is started without the script's lock descriptors (check.sh's lock on 8, a
# world build's on 9): holding them, it would keep every later check and chaos run waiting.
db_start() {
    db_running && { db_migrate; return; }
    mkdir -p "$H/run" "$H/logs"
    LD_LIBRARY_PATH="$(dirname "$MYSQL_LIB")" setsid "$MARIADB_ROOT/usr/sbin/mariadbd" --no-defaults \
        --basedir="$MARIADB_ROOT/usr" --datadir="$H/mariadb-data" --socket="$SOCK" \
        --pid-file="$H/run/mariadb.pid" --skip-networking --skip-grant-tables --max-connections=500 \
        --lc-messages-dir="$MARIADB_ROOT/usr/share/mysql" >> "$H/logs/mariadb.log" 2>&1 < /dev/null 8>&- 9>&- &
    for i in $(seq 120); do [ -S "$SOCK" ] && db_running && { db_migrate; return; }; sleep 0.25; done
    echo "the harness's MariaDB did not start; see $H/logs/mariadb.log" >&2
    return 1
}

# Brings the copied login database up to the schema the servers refuse to start without. Each script is
# safe to apply again, so this runs at every start.
db_migrate() {
    for script in gm-rbac.sql gm-role-upgrade.sql; do
        LD_LIBRARY_PATH="$(dirname "$MYSQL_LIB")" "$MARIADB_ROOT/usr/bin/mariadb" -S "$SOCK" -u root "$LOGIN_DB_NAME" \
            < "$REPO/sql/$script" || { echo "the harness could not apply sql/$script" >&2; return 1; }
    done
    LD_LIBRARY_PATH="$(dirname "$MYSQL_LIB")" "$MARIADB_ROOT/usr/bin/mariadb" -S "$SOCK" -u root "$CHARACTER_DB_NAME" \
        < "$REPO/sql/character-innodb.sql" || { echo "the harness could not apply sql/character-innodb.sql" >&2; return 1; }
    db_world
}

# Builds the world database (tools/world/import.py) when it is missing or was built by another schema or importer.
# One at a time: several checks share this MariaDB.
db_world() {  # [WORLD UPSTREAM FIXES]
    local WORLD_DB_NAME="${1:-$WORLD_DB_NAME}" UPSTREAM_DB_NAME="${2:-$UPSTREAM_DB_NAME}" WORLD_FIXES="${3:-$WORLD_FIXES}"
    stamp="$H/run/$WORLD_DB_NAME.built"
    now="$(cat "$REPO"/tools/world/*.py "$REPO"/sql/world/schema/*.sql "$REPO"/sql/world/fixes/"$WORLD_FIXES"/*.sql 2>/dev/null | sha256sum | cut -d' ' -f1)"
    (
        flock 9
        [ "$(cat "$stamp" 2>/dev/null)" = "$now" ] && exit 0
        LD_LIBRARY_PATH="$(dirname "$MYSQL_LIB")" python3 -B "$REPO/tools/world/import.py" "$UPSTREAM_DB_NAME" "$WORLD_DB_NAME" \
            --replace --forget-edits --fixes "$WORLD_FIXES" -- "$MARIADB_ROOT/usr/bin/mariadb" -S "$SOCK" -u root \
            > "$H/logs/$WORLD_DB_NAME.log" 2>&1 && echo "$now" > "$stamp" && exit 0
        tail -5 "$H/logs/$WORLD_DB_NAME.log" >&2
        echo "the harness could not build $WORLD_DB_NAME from $UPSTREAM_DB_NAME" >&2
        exit 1
    ) 9> "$H/run/$WORLD_DB_NAME.lock"
}

db_stop() {
    db_running || return 0
    pid="$(cat "$H/run/mariadb.pid")"
    kill "$pid"
    while kill -0 "$pid" 2>/dev/null; do sleep 0.25; done
}

# Brings the harness's characters back to life (bots that died in a run log out dead and come back as ghosts,
# and a crowd of ghosts is not what a benchmark means to measure): their corpses go, the ghost flag goes.
revive_bots() {
    LD_LIBRARY_PATH="$(dirname "$MYSQL_LIB")" "$MARIADB_ROOT/usr/bin/mariadb" -S "$SOCK" -u root "$CHARACTER_DB_NAME" \
        -e "DELETE FROM corpse; UPDATE characters SET playerFlags = playerFlags & ~16 WHERE playerFlags & 16;"
}

# Waits until every log given has said it listens (twice: client port and, in a cluster, the node port).
wait_listening() {
    want=$1; shift
    for i in $(seq 180); do
        ok=1
        for log in "$@"; do [ "$(grep -c 'listening on' "$log" 2>/dev/null)" -ge "$want" ] || ok=0; done
        [ $ok = 1 ] && return 0
        sleep 1
    done
    return 1
}
