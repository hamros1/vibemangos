#!/bin/bash
# Runs the Wrath gameplay smoke tests against an in-memory realm.
set -euo pipefail
. "$(dirname "$0")/common.sh"
cd "$REPO"

output="$BUILD/wrath-smoke"
mkdir -p "$output"
with_build_lock make -s -C thirdparty
mapfile -t sources < <(find source -name '*.d' ! -name main.d ! -name testrunner.d ! -path '*/world/tests/*' | sort)
[ "${#sources[@]}" -gt 0 ] || { echo "no sources found" >&2; exit 1; }
flags=(-version=Have_dmangos -version=ClientWotlk -Isource)
smoke_modules=(wrathbasics wrathnaxxramas wrathicecrown wrathgunship wrathplagueworks wrathcrimsonhall wrathfrostwing
               wrathfrozenthrone wrathulduar wrathtrial wrathobsidian wratheye wrathvault wrathruby wrathonyxia
               wrathutgardekeep wrathutgardepinnacle wrathnexus wrathoculus wrathculling wrathhallsofstone
               wrathdraktharon wrathazjolnerub wrathhallsoflightning wrathgundrak wrathviolethold
               wrathahnkahet wrathforgeofsouls wrathtrialofchampion wrathpitofsaron wrathhallsofreflection
               wrathboreantundra wrathhowlingfjord wrathdragonblight wrathgrizzlyhills wrathgrizzly wrathzuldrak
               wrathsholazar wrathstormpeaks wrathacherus wrathwintergrasp wrathargenttournament wrathchildrenweek
               wrathquestspellsa wrathquestspellsb wrathitemspells wratholdworld wrathsieges wrathcalendar wrathholidays
               wrathworldspells wrathdungeonspells wrathdungeonfeats wrathraidmechanics wrathraiseally
               wratharenatests wrathsummons wrathrewards wrathseats wrathrules wrathspelllinks
               wrathgadgets wrathplaces wrathglyphs wrathpets wrathsetbonuses wrathserver wrathvalues wrathcombat
               wrathachievements wrathclassrules wrathclassextras wrathoutdoorquests wrathquestwalk wrathdungeonwalk
               realscripts_blackmorass realeventaisummons)
test_sources=(source/dmangos/world/tests/{realscriptkit_raids,realspelltests,testclient,testdata}.d
              source/dmangos/testrunner.d)
for module in "${smoke_modules[@]}"; do
    test_sources+=("source/dmangos/world/tests/$module.d")
done

# The older tests embedded in gameplay modules assume Vanilla or TBC packet layouts.
if ! with_build_lock dmd -c "${flags[@]}" -of="$output/core.o" "${sources[@]}" > "$output/build.log" 2>&1 ||
   ! with_build_lock dmd -c -unittest -main -allinst "${flags[@]}" -of="$output/tests.o" \
       "${test_sources[@]}" >> "$output/build.log" 2>&1 ||
   ! with_build_lock dmd -unittest -of="$output/test" "$output/core.o" "$output/tests.o" \
       thirdparty/build/libdmnav.a -L-lstdc++ >> "$output/build.log" 2>&1; then
    tail -n 40 "$output/build.log" >&2
    exit 1
fi

printf -v all_modules 'dmangos.world.tests.%s,' "${smoke_modules[@]}"
# (a test that never stops summoning took the machine's whole memory)
capped=()
if systemd-run --user --scope -q true 2> /dev/null; then
    capped=(systemd-run --user --scope -q -p "MemoryMax=${DMANGOS_TEST_MEMORY:-8G}" -p MemorySwapMax=0)
fi
DMANGOS_TEST_MODULES="${DMANGOS_TEST_MODULES:-${all_modules%,}}" "${capped[@]}" "$output/test"
