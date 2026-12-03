#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "$0")/.." && pwd)
usage() {
    printf 'Usage: %s {install|export-world} WORLD.sql.gz [MariaDB connection options]\n' "$0" >&2
    printf '       %s apply-world-fixes [MariaDB connection options]\n' "$0" >&2
    printf '       %s migrate-world DATABASE [MariaDB connection options]\n' "$0" >&2
    exit 2
}
(( $# >= 1 )) || usage
operation=$1
shift

case "$operation" in
    install)
        (( $# >= 1 )) || usage
        world=$1
        shift
        # Check the compressed file before creating any databases.
        gzip -t -- "$world"
        {
            cat "$repo/sql/create-databases.sql"
            printf '\nUSE classicrealmd;\n'
            cat "$repo/sql/classicrealmd.sql"
            printf '\nUSE classiccharacters;\n'
            cat "$repo/sql/classiccharacters.sql"
        } | mariadb "$@" --batch --skip-force
        if [[ $(gzip -dc -- "$world" | grep -c 'CREATE TABLE `dmangos_schema_version`') -gt 0 ]]; then
            # Our own database, exported (export-world): as it is, then what it lacks of the schema.
            { printf 'CREATE DATABASE classicworld;\nUSE classicworld;\n'; gzip -dc -- "$world"; } \
                | mariadb "$@" --batch --skip-force
            "$0" migrate-world classicworld "$@"
        else
            # Classic-DB: into classicmangos as it is, and from there into classicworld, the one the server reads.
            python3 "$repo/tools/world/import.py" classicmangos classicworld --dump "$world" --fixes classic \
                -- mariadb "$@"
        fi
        ;;
    migrate-world)
        # Our world schema (docs/WORLD-DB-PROPOSAL.md): creates DATABASE if it is missing, then runs each migration of
        # sql/world/schema/ newer than the version it records, in order. Each migration only adds.
        (( $# >= 1 )) || usage
        database=$1
        shift
        [[ $database =~ ^[A-Za-z0-9_]+$ ]] || { echo "Not a database name: $database" >&2; exit 2; }
        mariadb "$@" --batch --skip-force -e "CREATE DATABASE IF NOT EXISTS \`$database\`"
        current=$(mariadb "$@" --batch --skip-column-names "$database" -e \
            "SELECT IFNULL(MAX(version), 0) FROM dmangos_schema_version" 2>/dev/null || echo 0)
        for migration in "$repo"/sql/world/schema/[0-9][0-9][0-9][0-9]-*.sql; do
            number=$(basename -- "$migration"); number=$((10#${number%%-*}))
            (( number > current )) || continue
            echo "$database: migration $(basename -- "$migration")"
            mariadb "$@" --batch --skip-force "$database" < "$migration"
        done
        ;;
    apply-world-fixes)
        for fix in "$repo"/sql/world/fixes/classic/*.sql; do
            { echo "SET @dmangos_importing = 1;"; cat "$fix"; } | mariadb "$@" --batch --skip-force classicworld
        done
        ;;
    export-world)
        (( $# >= 1 )) || usage
        world=$1
        shift
        # The game data is in classicworld, our own work in it (tools/world/schema.py).
        # The dump client takes read locks.
        mkdir -p -- "$(dirname -- "$world")"
        temporary=$(mktemp -- "${world}.XXXXXX")
        trap 'rm -f -- "$temporary"' EXIT
        mariadb-dump "$@" --quick --lock-tables --no-tablespaces --skip-add-locks \
            --skip-add-drop-table --skip-dump-date classicworld | gzip -n > "$temporary"
        mv -- "$temporary" "$world"
        ;;
    *)
        echo "Unknown database operation: $operation" >&2
        exit 2
        ;;
esac
