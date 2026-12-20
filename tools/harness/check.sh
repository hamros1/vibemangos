#!/bin/sh
# What every change goes through before it is pushed:
#   1. the unit tests (every module but the mains, built with -unittest; fails on any compile error), of 1.12 and of the
#      2.4.3 and 3.3.5a builds,
#   2. release builds of the world server, the login server and the load generator,
#   3. the spell audit and the real-data tests (the unit tests again, on the client data and world database),
#   4. the cluster regression (tools/harness/regression.sh), the 2.4.3 and 3.3.5a logins and the 3.3.5a smoke tests
#      (wrath-smoke.sh), unless --quick or --fast.
# The release builds run while the tests run; the real-data run is split across processes. What each tier runs and
# how long it takes: docs/DEVELOPING.md, "Test tiers".
#
#   tools/harness/check.sh            the whole gate, once a merged wave of work
#   tools/harness/check.sh --quick    without the regression, the logins and the smoke tests
#   tools/harness/check.sh --fast [MODULE ...]
#       before each push: every module compiled for each version, the unit tests and real-data tests of the
#       modules named (all of them if none: dmangos.world.tests.realscripts_raids, or a prefix such as dmangos.cluster.),
#       and unoptimized servers in $BUILD/fastbin for a chaos case:
#       WORLDSERVER=$BUILD/fastbin/worldserver AUTHSERVER=$BUILD/fastbin/authserver python3 tools/harness/chaos.py CASE
#
# Needs dmd and dub on the PATH (see docs/DEVELOPING.md, "Toolchain"). Compilers run as many at once as the free
# memory allows (CHECK_JOBS overrides), and one check at a time on the machine builds (flock on $BUILD_LOCK).
. "$(dirname "$0")/common.sh"
cd "$REPO" || exit 1
# One check at a time on the machine, whole: its test runs, imports and servers take as much memory as its builds,
# and two checks at once (two agents, or a gate beside a fast check) ran the machine out of memory (2026-12-05).
# A second check waits here. DMANGOS_CHECK_LOCK names the lock; the gate's chaos run takes it too.
CHECK_LOCK="${DMANGOS_CHECK_LOCK:-${XDG_RUNTIME_DIR:-/tmp}/dmangos-check.lock}"
exec 8> "$CHECK_LOCK"
if ! flock -n 8; then
    echo "waiting for another check to finish (the lock $CHECK_LOCK)"
    flock 8
fi
mode=full
case "$1" in
    --quick) mode=quick; shift ;;
    --fast) mode=fast; shift ;;
esac
modules=$(echo "$*" | tr ' ' ',')
U="$BUILD/unittest"
mkdir -p "$U"
started=$(date +%s)
stage() { echo "== $1 ($(( $(date +%s) - started )) s)"; }

# Run source checks before building every module or starting any background compiler.
stage "engine modules that import a script module"
# The world's own code knows no boss: what it must know of a script's spell or quest the script module declares
# (`SpellRule`, `QuestRule`, a `@spell` script), and only the tests name scripts.
if grep -nE 'import dmangos\.(scripts|content)\.' $(find "$REPO"/source/dmangos/world -name '*.d' ! -path '*/world/tests/*'); then
    echo "FAIL: an engine module imports a script module"; exit 1
fi
stage "encounter summons kept across a crash, or listed as not"
python3 "$REPO/tools/harness/checkpoint-lint.py" || { echo "FAIL: a summon neither checkpointed nor listed in tools/harness/checkpoint-transient.txt"; exit 1; }
stage "the dependency ratchets read their cases right (tools/harness/test_deps.py)"
(cd "$REPO/tools/harness" && python3 -m unittest -q test_deps 2>/dev/null) || { echo "FAIL: tools/harness/test_deps.py"; exit 1; }
stage "the world context's members each module reaches, against tools/harness/context-uses.txt"
python3 "$REPO/tools/harness/context-lint.py" || { echo "FAIL: the world context's uses changed (docs/ARCHITECTURE.md, \"Dependencies\")"; exit 1; }
stage "Character's members each part reaches, against tools/harness/reach-uses.txt"
python3 "$REPO/tools/harness/reach-lint.py" || { echo "FAIL: the members of Character its parts reach changed (docs/DESIGN-AUDIT.md, C1)"; exit 1; }
stage "reaches into a player's database row, against tools/harness/state-uses.txt"
python3 "$REPO/tools/harness/state-lint.py" || { echo "FAIL: player.data reaches grew (docs/ROADMAP.md, the refactor's step 6)"; exit 1; }
stage "GM commands in the old form (Character gm), against tools/harness/gmcall-uses.txt"
python3 "$REPO/tools/harness/gmcall-lint.py" || { echo "FAIL: GM commands in the old form changed (docs/ROADMAP.md, the refactor's step 6)"; exit 1; }
stage "Update fields read raw by their constant, against tools/harness/fields-uses.txt"
python3 "$REPO/tools/harness/fields-lint.py" || { echo "FAIL: raw update-field uses changed (docs/ROADMAP.md, \"Names that say what they are\")"; exit 1; }
stage "Bare true/false arguments, against tools/harness/bools-uses.txt"
python3 "$REPO/tools/harness/bools-lint.py" || { echo "FAIL: bare bool arguments changed (docs/ROADMAP.md, readability step 4)"; exit 1; }
stage "Gameplay handling other nodes' objects by their class, against tools/harness/replica-uses.txt"
python3 "$REPO/tools/harness/replica-lint.py" || { echo "FAIL: uses of Replica in gameplay changed (docs/CLUSTER.md, \"Receiving\")"; exit 1; }
stage "Inline imports (imported!), against tools/harness/imported-uses.txt"
python3 "$REPO/tools/harness/imported-lint.py" || { echo "FAIL: inline imports changed (docs/ROADMAP.md, \"Names that say what they are\")"; exit 1; }
stage "no server opcode sent outside dmangos.protocol; its writers against tools/harness/protocol-uses.txt"
python3 "$REPO/tools/harness/protocol-lint.py" || { echo "FAIL: the packets built outside dmangos.protocol changed (docs/PROTOCOL.md, \"The packet rule\")"; exit 1; }
stage "functions over 120 lines, against tools/harness/length-uses.txt"
python3 "$REPO/tools/harness/length-lint.py" || { echo "FAIL: a function grew past its recorded length (docs/DESIGN-AUDIT.md, C5)"; exit 1; }
python3 "$REPO/tools/harness/config-lint.py" || { echo "FAIL: a setting is missing from config/*.example.json (docs/CONFIGURATION.md)"; exit 1; }
stage "old script forms (numbered signals, hand timers, sight distances), against tools/harness/script-style-uses.txt"
python3 "$REPO/tools/harness/script-style-lint.py" || { echo "FAIL: a script uses an old form more (docs/SCRIPTING.md, \"Writing a boss\")"; exit 1; }
stage "the documents name only files and modules that exist (tools/harness/doc-lint.py)"
python3 "$REPO/tools/harness/doc-lint.py" || { echo "FAIL: a document names a file or module that does not exist"; exit 1; }
stage "the world schema version the server needs is the newest migration (tools/harness/schema-lint.py)"
python3 "$REPO/tools/harness/schema-lint.py" || { echo "FAIL: the world schema version the server needs is not the newest migration"; exit 1; }
stage "database columns read by number, against tools/harness/rows-uses.txt"
python3 "$REPO/tools/harness/rows-lint.py" || { echo "FAIL: columns read by number grew (read a struct: select!, @Column)"; exit 1; }
stage "imports go down the layers, against tools/harness/layers-uses.txt"
python3 "$REPO/tools/harness/layers-lint.py" || { echo "FAIL: an import goes up a layer (docs/ARCHITECTURE.md, \"Layers\")"; exit 1; }
stage "tests of the client version outside the rules tables only go down (tools/harness/versions-lint.py)"
python3 "$REPO/tools/harness/versions-lint.py" || { echo "FAIL: tests of the client version grew (docs/VERSIONS.md, \"The rules seam\")"; exit 1; }
stage "spell ids in engine code, against tools/harness/spellids-uses.txt"
python3 "$REPO/tools/harness/spellids-lint.py" || { echo "FAIL: spell-id literals in engine code grew (docs/SCRIPTING.md, \"Where a spell's special case goes\")"; exit 1; }
stage "the script API, against tools/harness/script-api.txt"
with_build_lock python3 "$REPO/tools/harness/api-lint.py" || { echo "FAIL: the script API changed (docs/SCRIPTING.md, \"The API is frozen\")"; exit 1; }

with_build_lock make -s -C thirdparty || { echo "FAIL: the native navigation library did not build"; exit 1; }

# The unit tests of each client version: 1.12's in $U/test, 2.4.3's and 3.3.5a's (-version=ClientTbc, ClientWotlk:
# the tests their `static if` keeps, and the version branches of the rest) in $U/test-ClientTbc and -ClientWotlk.
for version in Classic ClientTbc ClientWotlk; do
    stage "unit tests: the $version build"
    obj="$U/obj" test="$U/test"
    [ $version = Classic ] || { obj="$U/obj-$version" test="$U/test-$version"; }
    rm -f "$test"
    : > "$U/build-$version.log"
    if ! with_build_lock sh "$REPO/tools/harness/build.sh" units $version; then
        cat "$obj"/*.log >> "$U/build-$version.log"
        grep -m 20 Error "$U/build-$version.log"; echo "FAIL: the $version tests do not compile"; exit 1
    fi
    if ! with_build_lock dmd -unittest -main -of="$test" "$obj"/*.o thirdparty/build/libdmnav.a \
            -L-lstdc++ >> "$U/build-$version.log" 2>&1; then
        grep -m 20 -i error "$U/build-$version.log"; echo "FAIL: the $version tests do not link"; exit 1
    fi
done

# The servers, while the tests run (fast: unoptimized ones, in $BUILD/fastbin).
server_mode=full; [ $mode = fast ] && server_mode=fast
with_build_lock sh "$REPO/tools/harness/build.sh" servers $server_mode > "$U/servers.log" 2>&1 &
servers_pid=$!

# The unit tests, the spell audit and the real-data tests at once: the real-data run split across processes (about
# 1 GB each; the longest module takes 11 s, and each process first loads the data).
DMANGOS_TEST_MODULES="$modules" "$U/test" > "$U/run.log" 2>&1 &
unit_pid=$!
# 2.4.3's and 3.3.5a's, one after the other (without the real data: their tests of it return at once; about ten
# seconds each), but for the modules whose tests still assume 1.12 (tools/harness/version-tests-known.txt). Each of
# those is then run alone: one that passes now is to be taken off the list.
VERSION_KNOWN="$REPO/tools/harness/version-tests-known.txt"
version_tests() {
    skip=$(awk -v v="$1" '$1 == v {print $2}' "$VERSION_KNOWN" | paste -sd, -)
    DMANGOS_TEST_MODULES="$modules" DMANGOS_TEST_ANY_OF=1 DMANGOS_TEST_SKIP="$skip" "$U/test-$1" > "$U/run-$1.log" 2>&1
    echo $? > "$U/run-$1.exit"
    : > "$U/run-$1.stale"
    [ -n "$modules" ] && return
    for m in $(echo "$skip" | tr , ' '); do
        DMANGOS_TEST_MODULES="$m" DMANGOS_TEST_ANY_OF=1 timeout 300 "$U/test-$1" > /dev/null 2>&1 && echo "$m" >> "$U/run-$1.stale"
    done
}
(version_tests ClientTbc; version_tests ClientWotlk) &
versions_pid=$!
FOREVER_DB2="${FOREVER_DB2:-$HOME/dmangos-server/data-forever/db2}"
ONE_TWELVE_DBC="${ONE_TWELVE_DBC:-$HOME/dmangos-server/data/dbc}"
if [ -d "$FOREVER_DB2/1.60.1.71346" ] && [ -d "$ONE_TWELVE_DBC" ]; then
    stage "the Forever client patch, against what 1.12 and the server read (tools/forever/validate.py; known findings in tools/forever/validate-known.txt)"
    rm -rf "$H/forever-patch" && mkdir -p "$H/forever-patch"
    python3 "$REPO/tools/forever/patch.py" "$FOREVER_DB2/1.60.1.71346" "$FOREVER_DB2/era-1.15.9.71313" "$ONE_TWELVE_DBC" \
        "$H/forever-patch" > "$H/forever-patch.log" 2>&1 \
        && python3 "$REPO/tools/forever/validate.py" "$H/forever-patch" "$ONE_TWELVE_DBC" --forever "$FOREVER_DB2/1.60.1.71346" >> "$H/forever-patch.log" 2>&1 \
        || { tail -30 "$H/forever-patch.log"; echo "FAIL: the Forever patch has fields 1.12 or the server cannot read (docs/forever/client-patch.md)"; kill $servers_pid $unit_pid $versions_pid 2>/dev/null; exit 1; }
    tail -1 "$H/forever-patch.log"
else
    stage "the Forever client patch: skipped (no Forever exports at $FOREVER_DB2)"
fi
stage "the 2.4.3 world server compiles (dub configuration worldserver-tbc: version ClientTbc; docs/VERSIONS.md)"
(cd "$REPO" && with_build_lock dmd -o- -verrors=0 -version=Have_dmangos -version=ClientTbc -Isource -i=dmangos source/dmangos/world/main.d) \
    > "$H/tbc-compile.log" 2>&1 || { grep -v Deprecation "$H/tbc-compile.log" | head -20; echo "FAIL: the 2.4.3 world server does not compile"; kill $servers_pid $unit_pid $versions_pid 2>/dev/null; exit 1; }
stage "the 3.3.5a world server compiles (dub configuration worldserver-wotlk: version ClientWotlk; groundwork)"
(cd "$REPO" && with_build_lock dmd -o- -verrors=0 -version=Have_dmangos -version=ClientWotlk -Isource -i=dmangos source/dmangos/world/main.d) \
    > "$H/wotlk-compile.log" 2>&1 || { grep -v Deprecation "$H/wotlk-compile.log" | head -20; echo "FAIL: the 3.3.5a world server does not compile"; kill $servers_pid $unit_pid $versions_pid 2>/dev/null; exit 1; }
if [ -d "$TBC_CLIENT_DATA/dbc" ]; then
    # The data loaders' compiles (12 to 15 GB each) take the build lock: beside the servers' builds and the test
    # shards they ran the machine out of memory (2026-12-09: swap full, the gate killed twice).
    stage "the 2.4.3 client data loads with the 2.4.3 build's formats ($TBC_CLIENT_DATA)"
    (cd "$REPO" && with_build_lock dmd -version=Have_dmangos -version=ClientTbc -Isource -i=dmangos tools/tbcdata.d thirdparty/build/libdmnav.a -L-lstdc++ -of="$H/tbcdata") \
        > "$H/tbcdata.log" 2>&1 && "$H/tbcdata" "$TBC_CLIENT_DATA" >> "$H/tbcdata.log" 2>&1 \
        || { grep -v Deprecation "$H/tbcdata.log" | tail -20; echo "FAIL: the 2.4.3 data does not load"; kill $servers_pid $unit_pid $versions_pid 2>/dev/null; exit 1; }
fi
if [ -d "$WOTLK_CLIENT_DATA/dbc" ]; then
    stage "the 3.3.5a client data loads with the 3.3.5a build's formats ($WOTLK_CLIENT_DATA)"
    (cd "$REPO" && with_build_lock dmd -version=Have_dmangos -version=ClientWotlk -Isource -i=dmangos tools/tbcdata.d thirdparty/build/libdmnav.a -L-lstdc++ -of="$H/wotlkdata") \
        > "$H/wotlkdata.log" 2>&1 && "$H/wotlkdata" "$WOTLK_CLIENT_DATA" >> "$H/wotlkdata.log" 2>&1 \
        || { grep -v Deprecation "$H/wotlkdata.log" | tail -20; echo "FAIL: the 3.3.5a data does not load"; kill $servers_pid $unit_pid $versions_pid 2>/dev/null; exit 1; }
fi
stage "names defined twice in Character"
python3 "$REPO/tools/harness/mixin-names.py" || { echo "FAIL: a name is defined twice in Character"; kill $servers_pid $unit_pid $versions_pid 2>/dev/null; exit 1; }
db_start || exit 1
stage "our world schema: its migrations build a database, as tools/world/schema.py says (docs/WORLD-DB-PROPOSAL.md)"
python3 -B "$REPO/tools/world/schema-sql.py" --check \
    && "$MARIADB_ROOT/usr/bin/mariadb" -S "$SOCK" -u root -e "DROP DATABASE IF EXISTS dmangos_schema_check" \
    && PATH="$MARIADB_ROOT/usr/bin:$PATH" "$REPO/tools/database.sh" migrate-world dmangos_schema_check -S "$SOCK" -u root \
        > "$H/world-schema.log" 2>&1 \
    && python3 -B "$REPO/tools/world/schema-check.py" "$MARIADB_ROOT/usr/bin/mariadb" -S "$SOCK" -u root dmangos_schema_check \
    || { cat "$H/world-schema.log" 2>/dev/null | tail -5; echo "FAIL: our world schema does not build as schema.py says"; kill $servers_pid $unit_pid $versions_pid 2>/dev/null; exit 1; }
if [ -d "$H/mariadb-data/wotlkworld" ] && [ -d "$H/mariadb-data/tdb335" ] && [ -d "$H/mariadb-data/cmwotlk" ]; then
    stage "the 3.3.5a world against TrinityCore's and CMaNGOS's, and its scripts (tools/world/wrath-audit.py; known findings in tools/world/wrath-audit-known.txt)"
    python3 -B "$REPO/tools/world/wrath-audit.py" wotlkworld tdb335 cmwotlk -- "$MARIADB_ROOT/usr/bin/mariadb" -S "$SOCK" -u root \
        || { echo "FAIL: the 3.3.5a world lost something, or has a script's name without its script"; kill $servers_pid $unit_pid $versions_pid 2>/dev/null; exit 1; }
fi
stage "every world statement the server can make, accepted by our database (tools/world/sql-check.py)"
# Keep the gameplay fixtures on this revision's fixes, including when a separate scratch world is selected.
real_test_world=${REAL_TEST_WORLD:-$WORLD_DB_NAME}
db_world "$real_test_world" "$UPSTREAM_DB_NAME" "$WORLD_FIXES" || exit 1
[ -d "$H/mariadb-data/tbcmangos" ] && { db_world tbcworld tbcmangos tbc || exit 1; }
tbc_test_world=${TBC_TEST_WORLD:-tbcworld}
if [ -d "$TBC_CLIENT_DATA/dbc" ] && [ -d "$H/mariadb-data/$tbc_test_world" ]; then
    # A process a dungeon, three at a time: each loads the 2.4.3 world, and beside the full check's release builds six
    # at once took the machine to 30.4 of its 31.8 GB.
    stage "2.4.3 encounters on the real spells and world (a process a dungeon, three at once)"
    dungeons=$("$H/tbcdata" "$TBC_CLIENT_DATA" --list-rules 2>/dev/null)
    [ -n "$dungeons" ] || { echo "FAIL: no 2.4.3 encounter checks listed"; kill $servers_pid $unit_pid $versions_pid 2>/dev/null; exit 1; }
    rules_failed=
    set -- $dungeons
    while [ $# -gt 0 ]; do
        rules_pids=
        for dungeon in $1 $2 $3; do
            "$H/tbcdata" "$TBC_CLIENT_DATA" --rules "$MYSQL_LIB" "$(db_info "$tbc_test_world")" $dungeon \
                > "$H/tbc-rules-$dungeon.log" 2>&1 &
            rules_pids="$rules_pids $!:$dungeon"
        done
        for p in $rules_pids; do
            wait "${p%%:*}" || { rules_failed=1; echo "FAIL: 2.4.3 encounters of ${p#*:}"; tail -25 "$H/tbc-rules-${p#*:}.log"; }
        done
        shift $(( $# < 3 ? $# : 3 ))
    done
    [ -z "$rules_failed" ] || { kill $servers_pid $unit_pid $versions_pid 2>/dev/null; exit 1; }
fi
for version in "ClientTbc tbcworld" "Client1121 $real_test_world"; do
    set -- $version
    "$MARIADB_ROOT/usr/bin/mariadb" -S "$SOCK" -u root -e "USE $2" 2>/dev/null || continue
    (cd "$REPO" && with_build_lock dmd -o- -verrors=0 -version=DumpSql -version=Have_dmangos -version=$1 -Isource -i=dmangos \
        source/dmangos/world/main.d) 2>&1 | grep '^SQL|' > "$H/statements-$1.txt"
    python3 -B "$REPO/tools/world/sql-check.py" "$H/statements-$1.txt" $2 -- "$MARIADB_ROOT/usr/bin/mariadb" -S "$SOCK" -u root \
        || { echo "FAIL: our world database refuses a statement of the server's"; kill $servers_pid $unit_pid $versions_pid 2>/dev/null; exit 1; }
done
stage "our world database imported from $UPSTREAM_DB_NAME, every table's rows counted (tools/world/import.py)"
python3 -B "$REPO/tools/world/import.py" "$UPSTREAM_DB_NAME" dmangos_import_check --replace --forget-edits --fixes "$WORLD_FIXES" -- "$MARIADB_ROOT/usr/bin/mariadb" \
    -S "$SOCK" -u root > "$H/world-import.log" 2>&1 \
    || { tail -10 "$H/world-import.log"; echo "FAIL: the world database does not import into our schema"; kill $servers_pid $unit_pid $versions_pid 2>/dev/null; exit 1; }
if [ $mode != fast ]; then
    stage "a game master's edits outlive a re-import (tools/world/edits-check.py)"
    python3 -B "$REPO/tools/world/edits-check.py" "$UPSTREAM_DB_NAME" dmangos_import_check "$WORLD_FIXES" -- "$MARIADB_ROOT/usr/bin/mariadb" \
        -S "$SOCK" -u root || { echo "FAIL: a re-import loses a game master's edits"; kill $servers_pid $unit_pid $versions_pid 2>/dev/null; exit 1; }
fi
stage "every world fix runs twice without harm (tools/world/fixes.py rerun-check; 2.4.3 and 3.3.5a in the full check)"
python3 -B "$REPO/tools/world/fixes.py" rerun-check dmangos_import_check "$WORLD_FIXES" --in-place -- "$MARIADB_ROOT/usr/bin/mariadb" \
    -S "$SOCK" -u root || { echo "FAIL: a world fix cannot be run again"; kill $servers_pid $unit_pid $versions_pid 2>/dev/null; exit 1; }
if [ $mode != fast ]; then
    for f in "tbc tbcworld" "wotlk $WOTLK_TEST_WORLD"; do
        set -- $f
        "$MARIADB_ROOT/usr/bin/mariadb" -S "$SOCK" -u root -e "USE $2" 2>/dev/null || continue
        python3 -B "$REPO/tools/world/fixes.py" rerun-check "$2" "$1" -- "$MARIADB_ROOT/usr/bin/mariadb" -S "$SOCK" -u root \
            || { echo "FAIL: a $1 world fix cannot be run again"; kill $servers_pid $unit_pid $versions_pid 2>/dev/null; exit 1; }
    done
fi
if [ $mode != fast ]; then
    stage "spells a player can learn, against what the server does"
    python3 "$REPO/tools/harness/spell-audit.py" env LD_LIBRARY_PATH="$(dirname "$MYSQL_LIB")" "$MARIADB_ROOT/usr/bin/mariadb" \
        -S "$SOCK" -u root "$real_test_world" -- "$CLIENT_DATA/dbc" || { echo "FAIL: a learnable spell does what the server does not"; kill $servers_pid $unit_pid $versions_pid 2>/dev/null; exit 1; }
fi
stage "the tests on the real data (dmangos.world.tests.realspelltests, the sweeps of every learnable spell and every"
echo "   spell a creature casts, their known failures in tools/harness/realspell-known.txt and realnpc-known.txt)"
shards=${CHECK_REAL_SHARDS:-$(jobs_for 2)}
[ "$shards" -gt 12 ] && shards=12
[ -n "$modules" ] && shards=1
pids=""
for i in $(seq 0 $((shards - 1))); do
    DMANGOS_TEST_MODULES="$modules" DMANGOS_TEST_SHARD="$i/$shards" \
        DMANGOS_REAL_DATA="$CLIENT_DATA|$MYSQL_LIB|$(db_info "$real_test_world")" "$U/test" > "$U/real-$i.log" 2>&1 &
    pids="$pids $!"
done
failed=0
for pid in $pids; do wait "$pid" || failed=1; done
cat "$U"/real-[0-9]*.log > "$U/real.log"
rm -f "$U"/real-[0-9]*.log
if ! wait $unit_pid; then
    tail -20 "$U/run.log"; echo "FAIL: unit tests"; kill $servers_pid 2>/dev/null; exit 1
fi
grep "modules passed unittests" "$U/run.log"
wait $versions_pid
for version in ClientTbc ClientWotlk; do
    if [ "$(cat "$U/run-$version.exit")" != 0 ]; then
        grep -m 20 -E "Error@|Exception@|FAILED" "$U/run-$version.log"; tail -5 "$U/run-$version.log"
        echo "FAIL: the $version unit tests (all of it in $U/run-$version.log)"; kill $servers_pid 2>/dev/null; exit 1
    fi
    echo "$version: $(grep "modules passed unittests" "$U/run-$version.log")"
    if [ -s "$U/run-$version.stale" ]; then
        sed "s/^/passes now on $version, take it off version-tests-known.txt: /" "$U/run-$version.stale"
        echo "FAIL: a module's $version tests pass now (tools/harness/version-tests-known.txt only shrinks)"
        kill $servers_pid 2>/dev/null; exit 1
    fi
done
if [ $failed = 1 ]; then
    grep -m 10 -E "Error@|Exception@|realspellsweep: FAILS|realnpcsweep: FAILS" "$U/real.log"
    echo "FAIL: a test on the real data (all of it in $U/real.log)"; kill $servers_pid 2>/dev/null; exit 1
fi
grep "^realspellsweep:" "$U/real.log"
grep -E "^realnpcsweep: ([0-9]|passes now)" "$U/real.log"

stage "server builds"
if ! wait $servers_pid; then
    cat "$U/servers.log"
    for log in "$U"/dub-*.log "$U"/fast-*.log; do [ -f "$log" ] && grep -m 10 -E "Error|error" "$log"; done
    echo "FAIL: a server build failed"; exit 1
fi
echo "built"
if [ $mode = fast ]; then echo "PASS (fast; servers in $BUILD/fastbin) in $(( $(date +%s) - started )) s"; exit 0; fi
if [ $mode = quick ]; then echo "PASS (quick: no regression) in $(( $(date +%s) - started )) s"; exit 0; fi
stage "cluster regression"
sh "$REPO/tools/harness/regression.sh" || exit 1
stage "a scripted 2.4.3 client session (tools/harness/tbc-login.sh; skipped without the 2.4.3 data)"
sh "$REPO/tools/harness/tbc-login.sh" || exit 1
stage "a scripted 3.3.5a client session (tools/harness/tbc-login.sh wotlk; skipped without the 3.3.5a data)"
sh "$REPO/tools/harness/tbc-login.sh" wotlk || exit 1
stage "the 3.3.5a encounters and quests play through (tools/harness/wrath-smoke.sh; skipped without the 3.3.5a data)"
if [ -d "$WOTLK_CLIENT_DATA/dbc" ]; then
    # (without the real data its tests return at once)
    DMANGOS_REAL_DATA="$WOTLK_CLIENT_DATA|$MYSQL_LIB|$(db_info "$WOTLK_TEST_WORLD")" \
        bash "$REPO/tools/harness/wrath-smoke.sh" > "$H/wrath-smoke.log" 2>&1 \
        || { tail -n 40 "$H/wrath-smoke.log"; echo "FAIL: a 3.3.5a test"; exit 1; }
    grep "modules passed unittests" "$H/wrath-smoke.log"
else
    echo "SKIPPED: no 3.3.5a data at $WOTLK_CLIENT_DATA"
fi
echo "PASS in $(( $(date +%s) - started )) s"
