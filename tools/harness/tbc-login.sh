#!/bin/sh
# A headless 2.4.3 client logs into the 2.4.3 world server (docs/VERSIONS.md): builds worldserver-tbc and
# loadgen-tbc (unoptimized, as the fast build), starts the server on the 2.4.3 data ($TBC_CLIENT_DATA) and databases
# (tbcrealmd, tbccharacters, tbcworld), and sends one load-generator bot in: authenticated, a character made, in the
# world. Skips (exit 0) when the 2.4.3 data or its world database is not there.
# `tbc-login.sh wotlk`: the same with the 3.3.5a builds on the 3.3.5a data ($WOTLK_CLIENT_DATA: its DBC files; its
# terrain 2.4.3's until 3.3.5a's is extracted) and the 2.4.3 databases.
. "$(dirname "$0")/common.sh"
cd "$REPO" || exit 1
V=${1:-tbc}
case $V in
    tbc) VFLAG=ClientTbc; PORT=48085; NAME=2.4.3; SCENARIO=idle; DATA="$TBC_CLIENT_DATA" ;;
    wotlk) VFLAG=ClientWotlk; PORT=48095; NAME=3.3.5a; SCENARIO=crowd; DATA="$WOTLK_CLIENT_DATA" ;; # it moves: 3.3.5a's layout
    *) echo "usage: tbc-login.sh [tbc|wotlk]"; exit 2 ;;
esac
T="$BUILD/$V"
mkdir -p "$T"
[ -d "$DATA/dbc" ] || { echo "no $NAME data ($DATA): skipped"; exit 0; }
db_start || exit 1
M() { LD_LIBRARY_PATH="$(dirname "$MYSQL_LIB")" "$MARIADB_ROOT/usr/bin/mariadb" -S "$SOCK" -u root "$@"; }
[ -d "$H/mariadb-data/tbcmangos" ] && { db_world tbcworld tbcmangos tbc || exit 1; }
M -e "USE tbcworld" 2>/dev/null || { echo "no tbcworld database (tools/world/import.py tbcmangos tbcworld): skipped"; exit 0; }
# Its login and character databases, from the same schemas as 1.12's.
for db in tbcrealmd tbccharacters; do
    M -e "USE $db" 2>/dev/null && continue
    M -e "CREATE DATABASE $db DEFAULT CHARSET utf8mb3" || exit 1
done
M tbcrealmd -e "SELECT 1 FROM realmlist LIMIT 1" >/dev/null 2>&1 || {
    M tbcrealmd < sql/classicrealmd.sql && M tbcrealmd < sql/gm-rbac.sql && M tbcrealmd < sql/gm-role-upgrade.sql; } || exit 1
M tbccharacters -e "SELECT 1 FROM characters LIMIT 1" >/dev/null 2>&1 || {
    M tbccharacters < sql/classiccharacters.sql && M tbccharacters < sql/character-innodb.sql; } || exit 1
files=$(find source -name '*.d' ! -path '*/auth/main.d' ! -path '*/extractor/*' ! -path '*/loadgen/main.d' | sort)
dmd -release -boundscheck=on -version=Have_dmangos -version=$VFLAG -Isource -of="$T/worldserver-$V" $files \
    thirdparty/build/libdmnav.a -L-lstdc++ > "$T/build.log" 2>&1 || { tail -20 "$T/build.log"; exit 1; }
dmd -release -boundscheck=on -i=dmangos -version=Have_dmangos -version=$VFLAG -Isource -of="$T/loadgen-$V" \
    source/dmangos/loadgen/main.d thirdparty/build/libdmnav.a -L-lstdc++ >> "$T/build.log" 2>&1 \
    || { tail -20 "$T/build.log"; exit 1; }
cat > "$T/world.json" <<JSON
{
  "realm_id": 1,
  "login_database": "$(db_info tbcrealmd)",
  "character_database": "$(db_info tbccharacters)",
  "world_database": "$(db_info tbcworld)",
  "mysql_library": "$MYSQL_LIB",
  "data_dir": "$DATA",
  "bind_address": "127.0.0.1",
  "port": $PORT,
  "log_level": "info",
  "write_log": "$T/writes.log"
}
JSON
rm -f "$T/writes.log"
# 2.4.3's character columns beside 1.12's schema (sql/tbc-characters.sql: safe to apply again).
LD_LIBRARY_PATH="$(dirname "$MYSQL_LIB")" "$MARIADB_ROOT/usr/bin/mariadb" -S "$SOCK" -u root tbccharacters \
    < "$REPO/sql/tbc-characters.sql" || { echo "FAIL: sql/tbc-characters.sql"; exit 1; }
# The bot's character back to life (one that died in an earlier run is a ghost, whose cast is refused); only the
# load generator's: other characters may share this database.
LD_LIBRARY_PATH="$(dirname "$MYSQL_LIB")" "$MARIADB_ROOT/usr/bin/mariadb" -S "$SOCK" -u root tbccharacters -e "
    DELETE corpse FROM corpse JOIN characters c ON c.guid = corpse.player JOIN tbcrealmd.account a ON a.id = c.account
        WHERE a.username LIKE 'LOADBOT%';
    UPDATE characters c JOIN tbcrealmd.account a ON a.id = c.account SET c.playerFlags = c.playerFlags & ~16
        WHERE a.username LIKE 'LOADBOT%';" || { echo "FAIL: the 2.4.3 bot's character could not be revived"; exit 1; }
"$T/worldserver-$V" -c "$T/world.json" > "$T/server.log" 2>&1 &
server=$!
trap 'kill $server 2>/dev/null; wait $server 2>/dev/null' EXIT
for i in $(seq 120); do grep -q "listening on" "$T/server.log" && break; kill -0 $server 2>/dev/null || break; sleep 0.5; done
grep -q "listening on" "$T/server.log" || { tail -20 "$T/server.log"; echo "FAIL: the $NAME world server did not start"; exit 1; }
"$T/loadgen-$V" --world 127.0.0.1:$PORT --login-db "$(db_info tbcrealmd)" --character-db "$(db_info tbccharacters)" \
    --world-db "$(db_info tbcworld)" --mysql-library "$MYSQL_LIB" --bots 1 --scenario $SCENARIO --duration 3 --warmup 2 \
    > "$T/loadgen.log" 2>&1 || { tail -20 "$T/loadgen.log"; echo "FAIL: the $NAME bot did not run"; exit 1; }
grep -q "bots in the world at the end: 1; failed: 0" "$T/loadgen.log" \
    || { tail -20 "$T/loadgen.log"; echo "FAIL: the $NAME bot is not in the world"; exit 1; }
echo "a $NAME client logged in and entered the world"
