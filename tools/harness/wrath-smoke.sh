#!/bin/bash
# Runs the Wrath gameplay smoke tests against an in-memory realm.
set -euo pipefail
. "$(dirname "$0")/common.sh"
cd "$REPO"

output="$BUILD/wrath-smoke"
mkdir -p "$output"
with_build_lock make -s -C thirdparty
mapfile -t sources < <(rg --files source -g '*.d' -g '!**/main.d' -g '!**/world/tests/**' -g '!**/testrunner.d' | sort)
flags=(-version=Have_dmangos -version=ClientWotlk -Isource)
test_sources=(source/dmangos/world/tests/{wrathbasics,wrathnaxxramas,wrathicecrown,wrathgunship}.d
              source/dmangos/world/tests/{realscriptkit_raids,realspelltests,testclient,testdata}.d
              source/dmangos/testrunner.d)

# The older tests embedded in gameplay modules assume Vanilla or TBC packet layouts.
if ! with_build_lock dmd -c "${flags[@]}" -of="$output/core.o" "${sources[@]}" > "$output/build.log" 2>&1 ||
   ! with_build_lock dmd -c -unittest -main -allinst "${flags[@]}" -of="$output/tests.o" \
       "${test_sources[@]}" >> "$output/build.log" 2>&1 ||
   ! with_build_lock dmd -unittest -of="$output/test" "$output/core.o" "$output/tests.o" \
       thirdparty/build/libdmnav.a -L-lstdc++ >> "$output/build.log" 2>&1; then
    tail -n 40 "$output/build.log" >&2
    exit 1
fi

DMANGOS_TEST_MODULES=dmangos.world.tests.wrathbasics,dmangos.world.tests.wrathnaxxramas,dmangos.world.tests.wrathicecrown,dmangos.world.tests.wrathgunship \
    "$output/test"
