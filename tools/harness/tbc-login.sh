#!/bin/sh
# Play one scripted client session on the 2.4.3 test realm. Pass wotlk to use 3.3.5a's data and server.
. "$(dirname "$0")/common.sh"
cd "$REPO" || exit 1
V=${1:-tbc}
case $V in
    tbc) WORLD_DB=tbcworld; VFLAG=ClientTbc; PORT=48085; NAME=2.4.3; DATA="$TBC_CLIENT_DATA" ;;
    wotlk) WORLD_DB="$WOTLK_TEST_WORLD"; VFLAG=ClientWotlk; PORT=48095; NAME=3.3.5a; DATA="$WOTLK_CLIENT_DATA" ;;
    *) echo "usage: tbc-login.sh [tbc|wotlk]"; exit 2 ;;
esac
T="$BUILD/$V"
mkdir -p "$T"
[ -d "$DATA/dbc" ] || { echo "SKIPPED: no $NAME data ($DATA)"; exit 0; }
db_start || exit 1
M() { LD_LIBRARY_PATH="$(dirname "$MYSQL_LIB")" "$MARIADB_ROOT/usr/bin/mariadb" -S "$SOCK" -u root "$@"; }
if [ "$V" = tbc ] && ! M -e "USE $WORLD_DB" 2>/dev/null && M -e 'USE tbcmangos' 2>/dev/null; then
    db_world tbcworld tbcmangos tbc || exit 1
fi
M -e "USE $WORLD_DB" 2>/dev/null || { echo "SKIPPED: no $WORLD_DB database"; exit 0; }

# Give each session its own empty login and character databases on the test socket.
login_db="scripted_${V}_$$_login"
character_db="scripted_${V}_$$_characters"
server= created_login= created_characters=
cleanup() {
    if [ -n "$server" ]; then
        kill "$server" 2>/dev/null
        wait "$server" 2>/dev/null
    fi
    [ -z "$created_characters" ] || M -e "DROP DATABASE $character_db"
    [ -z "$created_login" ] || M -e "DROP DATABASE $login_db"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
M -e "CREATE DATABASE $login_db DEFAULT CHARSET utf8mb3" || exit 1
created_login=1
M -e "CREATE DATABASE $character_db DEFAULT CHARSET utf8mb3" || exit 1
created_characters=1
cat sql/classicrealmd.sql sql/gm-rbac.sql sql/gm-role-upgrade.sql | M "$login_db" || exit 1
cat sql/classiccharacters.sql sql/character-innodb.sql sql/tbc-characters.sql | M "$character_db" || exit 1

files=$(find source -name '*.d' ! -path '*/auth/main.d' ! -path '*/extractor/*' ! -path '*/loadgen/main.d' | sort)
with_build_lock dmd -release -boundscheck=on -version=Have_dmangos -version=$VFLAG -Isource -of="$T/worldserver-$V" $files \
    thirdparty/build/libdmnav.a -L-lstdc++ > "$T/build.log" 2>&1 || { tail -20 "$T/build.log"; exit 1; }
with_build_lock dmd -release -boundscheck=on -i=dmangos -version=Have_dmangos -version=$VFLAG -Isource -of="$T/loadgen-$V" \
    source/dmangos/loadgen/main.d thirdparty/build/libdmnav.a -L-lstdc++ >> "$T/build.log" 2>&1 \
    || { tail -20 "$T/build.log"; exit 1; }
cat > "$T/world.json" <<JSON
{
  "realm_id": 1,
  "login_database": "$(db_info "$login_db")",
  "character_database": "$(db_info "$character_db")",
  "world_database": "$(db_info "$WORLD_DB")",
  "mysql_library": "$MYSQL_LIB",
  "data_dir": "$DATA",
  "bind_address": "127.0.0.1",
  "port": $PORT,
  "log_level": "info"
}
JSON
"$T/worldserver-$V" -c "$T/world.json" > "$T/server.log" 2>&1 &
server=$!
for i in $(seq 120); do grep -q "listening on" "$T/server.log" && break; kill -0 "$server" 2>/dev/null || break; sleep 0.5; done
grep -q "listening on" "$T/server.log" || { tail -20 "$T/server.log"; echo "FAIL: the $NAME world server did not start"; exit 1; }
"$T/loadgen-$V" --world 127.0.0.1:$PORT --login-db "$(db_info "$login_db")" --character-db "$(db_info "$character_db")" \
    --world-db "$(db_info "$WORLD_DB")" --mysql-library "$MYSQL_LIB" --bots 1 --scenario scripted \
    > "$T/loadgen.log" 2>&1 || { cat "$T/loadgen.log"; echo "FAIL: $NAME scripted session"; exit 1; }
cat "$T/loadgen.log"
