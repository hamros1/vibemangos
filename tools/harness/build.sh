#!/bin/sh
# The builds of tools/harness/check.sh, each run under the machine's build lock (common.sh, `with_build_lock`):
#   build.sh units [VERSION]  every module but the mains compiled with -unittest into $BUILD/unittest/obj (1.12), or
#                             with -version=VERSION (ClientTbc, ClientWotlk) into $BUILD/unittest/obj-VERSION
#   build.sh servers full   release builds of the three servers into bin/ (dub, `release-fast`)
#   build.sh servers fast   unoptimized builds of them into $BUILD/fastbin, in seconds, for chaos cases
. "$(dirname "$0")/common.sh"
cd "$REPO" || exit 1
U="$BUILD/unittest"

case "$1" in
units)
    # The modules in groups of about 50, a compiler a group (-allinst: each emits the template instances it uses,
    # which separate compilation needs; -lowmem: each under 5 GB), as many at once as the free memory allows. One
    # dmd for all of them took ten minutes; one a module redid the shared imports' work 1,200 times (ten minutes at
    # two at once, 2026-12-18), where groups take one to two for each client version.
    obj="$U/obj" flag=
    [ "${2:-Classic}" = Classic ] || { obj="$U/obj-$2"; flag="-version=$2"; }
    rm -rf "$obj" && mkdir -p "$obj"
    find source -name '*.d' ! -name main.d | sort | split -n l/"${UNIT_GROUPS:-24}" - "$obj/group."
    ls "$obj"/group.?? | xargs -P "${CHECK_JOBS:-$(jobs_for 5)}" -I{} \
        sh -c 'dmd -c -lowmem -unittest -allinst $2 -Isource -of="$1.o" $(cat "$1") > "$1.log" 2>&1' _ {} "$flag"
    ;;
servers)
    if [ "$2" = fast ]; then
        # Unoptimized: the optimizer alone takes minutes over the world server's largest module (context.d).
        mkdir -p "$BUILD/fastbin"
        # Sorted, as dub gives them: the order decides how dmd meets an import cycle, and a cycle that compiles in
        # one order may not in another (a recursive alias), so the fast build must fail where the full one does.
        files=$(find source -name '*.d' ! -path '*/auth/main.d' ! -path '*/extractor/*' ! -path '*/loadgen/main.d' | sort)
        dmd -lowmem -release -boundscheck=on -version=Have_dmangos -Isource -of="$BUILD/fastbin/worldserver" $files thirdparty/build/libdmnav.a \
            -L-lstdc++ > "$U/fast-worldserver.log" 2>&1 || exit 1
        dmd -lowmem -release -boundscheck=on -i=dmangos -version=Have_dmangos -Isource -of="$BUILD/fastbin/authserver" \
            source/dmangos/auth/main.d > "$U/fast-authserver.log" 2>&1 || exit 1
        dmd -lowmem -release -boundscheck=on -i=dmangos -version=Have_dmangos -Isource -of="$BUILD/fastbin/loadgen" \
            source/dmangos/loadgen/main.d thirdparty/build/libdmnav.a -L-lstdc++ > "$U/fast-loadgen.log" 2>&1 || exit 1
        exit 0
    fi
    # `release-fast` optimizes without -inline. The world server is the only large build (about 3 minutes, 6 GB).
    for c in worldserver authserver loadgen; do
        dub build -q -c "$c" -b release-fast > "$U/dub-$c.log" 2>&1 || exit 1
    done
    for c in worldserver authserver loadgen; do
        [ -s "bin/$c" ] || { echo "bin/$c is missing after its build" >> "$U/dub-$c.log"; exit 1; }
        chmod +x "bin/$c"
    done
    ;;
*)
    echo "usage: build.sh units | servers full|fast" >&2; exit 2 ;;
esac
