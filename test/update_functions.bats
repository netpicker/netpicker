#!/usr/bin/env bats
# Unit tests of the helper functions of update.sh, loaded with source.

load test_helper

setup() {
    common_setup
    source_update
    DIR="$BATS_TEST_TMPDIR/inst"
    DIR_P=$DIR
    mkdir -p "$DIR"
}

teardown() {
    rm -rf "$WORK"
}

# ---------------------------------------------------------------------------
# sourcing

@test "sourcing update.sh runs nothing" {
    [ "$SOURCED" -eq 1 ]
    [ ! -s "$STUB_LOG" ]
    [ -d "$WORK" ]
}

# ---------------------------------------------------------------------------
# ver_ge

@test "ver_ge: equal, greater and smaller versions" {
    ver_ge 2.24.0 2.24.0
    ver_ge 2.29.1 2.24.0
    ver_ge 3.0 2.24.6
    ! ver_ge 2.17.0 2.24.0
    ! ver_ge 2.9.0 2.17.0
}

@test "ver_ge: v prefix and suffixes like -desktop.1" {
    ver_ge v2.24.6-desktop.1 2.24.0
    ! ver_ge v2.23.3-desktop.2 2.24.0
    ver_ge 2.24 2.24.0
}

# ---------------------------------------------------------------------------
# human_kib

@test "human_kib" {
    [ "$(human_kib 512)" = 512K ]
    [ "$(human_kib 2048)" = 2.0M ]
    [ "$(human_kib 3145728)" = 3.0G ]
}

# ---------------------------------------------------------------------------
# image references

@test "image_repo strips tag and digest" {
    [ "$(image_repo netpicker/api:latest)" = netpicker/api ]
    [ "$(image_repo netpicker/api)" = netpicker/api ]
    [ "$(image_repo redis:7)" = redis ]
    [ "$(image_repo registry.example.com:5000/netpicker/api:2.8.3)" = registry.example.com:5000/netpicker/api ]
    [ "$(image_repo netpicker/api@sha256:abc)" = netpicker/api ]
}

@test "image_tag: tag, digest or latest" {
    [ "$(image_tag netpicker/api:2.8.3)" = 2.8.3 ]
    [ "$(image_tag netpicker/api)" = latest ]
    [ "$(image_tag registry.example.com:5000/netpicker/api)" = latest ]
    [ "$(image_tag netpicker/api@sha256:abc)" = sha256:abc ]
}

# ---------------------------------------------------------------------------
# .env

@test "env_get: last value, quotes and spaces removed" {
    printf 'A=1\n  DOCKER_GID = "998" \nCOMPOSE_FILE='"'"'a.yml:b.yml'"'"'\nA=2\n' >"$DIR/.env"
    [ "$(env_get A)" = 2 ]
    [ "$(env_get DOCKER_GID)" = 998 ]
    [ "$(env_get COMPOSE_FILE)" = a.yml:b.yml ]
    [ -z "$(env_get MISSING)" ]
}

@test "env_get: no .env" {
    run env_get A
    [ "$status" -eq 1 ]
}

@test "env_set: replaces a key, appends a new one after a missing newline" {
    printf 'A=1\nB=2' >"$DIR/.env"
    env_set A 9
    env_set C 3
    [ "$(cat "$DIR/.env")" = "$(printf 'A=9\nB=2\nC=3')" ]
}

@test "env_set: creates .env" {
    env_set DOCKER_GID 998
    [ "$(cat "$DIR/.env")" = DOCKER_GID=998 ]
}

@test "env_unset" {
    printf 'A=1\nCOMPOSE_FILE=x.yml\nB=2\n' >"$DIR/.env"
    env_unset COMPOSE_FILE
    [ "$(cat "$DIR/.env")" = "$(printf 'A=1\nB=2')" ]
}

# ---------------------------------------------------------------------------
# paths

@test "rel and rel_list" {
    DIR_P=/physical/inst
    [ "$(rel "$DIR/docker-compose.yml")" = docker-compose.yml ]
    [ "$(rel /physical/inst/options/x.yml)" = options/x.yml ]
    [ "$(rel /elsewhere/x.yml)" = /elsewhere/x.yml ]
    [ "$(rel_list "$DIR/a.yml:/elsewhere/b.yml")" = "a.yml, /elsewhere/b.yml" ]
}

@test "dc passes every file with -f" {
    PROJECT=np
    dc "/a/x.yml:/b/y.yml" ps -a
    grep -qx -- "docker compose --project-directory $DIR -p np -f /a/x.yml -f /b/y.yml ps -a" "$STUB_LOG"
}

# ---------------------------------------------------------------------------
# questions

@test "ask: dry run and --yes take the default" {
    DRY_RUN=1
    ask "Do it"
    ! ask "Do it" n
    DRY_RUN=0 ASSUME_YES=1
    ask "Do it"
    ! ask "Do it" n
}

@test "choose: dry run takes the default" {
    DRY_RUN=1
    run choose "Pick" m "m=move" "d=discard"
    [ "$status" -eq 0 ]
    [ "${lines[${#lines[@]} - 1]}" = m ]
}

@test "plan collects lines" {
    plan "first"
    plan "second"
    [ "$PLAN" = "first
second
" ]
}

@test "finish: exit status from failures and warnings" {
    run finish
    [ "$status" -eq 0 ]
    N_WARN=1
    run finish
    [ "$status" -eq 1 ]
    N_FAIL=1
    run finish
    [ "$status" -eq 2 ]
}

# ---------------------------------------------------------------------------
# with the fake docker

@test "frontend_version reads the version from the page" {
    echo '<footer>Netpicker version: 2.8.3-rc.1</footer>' >"$STUB_DIR/frontend.html"
    [ "$(frontend_version c1)" = 2.8.3-rc.1 ]
}

@test "frontend_version fails without a page" {
    run frontend_version c1
    [ "$status" -ne 0 ]
}

@test "volumes_kib adds up the named volumes" {
    cat >"$STUB_DIR/system-df" <<'EOF'
Images space usage:

REPOSITORY   TAG   IMAGE ID   CREATED   SIZE   SHARED SIZE   UNIQUE SIZE   CONTAINERS

Local Volumes space usage:

VOLUME NAME            LINKS     SIZE
np_policy-data         1         1.024MB
np_pg-data             1         2.048GB
other_data             0         5GB

Build cache usage: 0B
EOF
    # (1024 + 2048000) kB in KiB
    [ "$(volumes_kib np_policy-data np_pg-data)" = $(((1024 + 2048000) * 1000 / 1024)) ]
    [ "$(volumes_kib none)" = 0 ]
}

@test "check_tools: all good" {
    run check_tools
    [ "$status" -eq 0 ]
    [[ "$output" == *"Docker Compose 2.29.1"* ]]
}

@test "check_tools: no access to the docker daemon" {
    echo "permission denied while trying to connect to the Docker daemon socket" >"$STUB_DIR/info.err"
    run check_tools
    [ "$status" -eq 1 ]
    [[ "$output" == *"may not use the Docker daemon"* ]]
    [[ "$output" == *"usermod -aG docker"* ]]
}

@test "check_tools: docker daemon not running" {
    echo "Cannot connect to the Docker daemon at unix:///var/run/docker.sock" >"$STUB_DIR/info.err"
    run check_tools
    [ "$status" -eq 1 ]
    [[ "$output" == *"cannot reach the Docker daemon"* ]]
}

@test "check_tools: no compose plugin" {
    export FAKE_COMPOSE_VERSION=none
    run check_tools
    [ "$status" -eq 1 ]
    [[ "$output" == *"Docker Compose v2"*"is not installed"* ]]
}

@test "check_tools: compose too old" {
    export FAKE_COMPOSE_VERSION=2.12.2
    run check_tools
    [ "$status" -eq 1 ]
    [[ "$output" == *"2.12.2 is too old"* ]]
}

@test "check_tools: compose without !reset" {
    export FAKE_COMPOSE_VERSION=v2.20.3
    check_tools >/dev/null
    [ "$HAS_RESET" -eq 0 ]
    [ "$COMPOSE_VERSION" = 2.20.3 ]
}

# ---------------------------------------------------------------------------
# Docker Hub with the fake curl

@test "registry_digest: digest and rate limit from Docker Hub" {
    echo 'netpicker/api:latest|sha256:hub1' >"$STUB_DIR/hub"
    export FAKE_RATE_REMAINING=42
    registry_digest netpicker/api:latest >"$BATS_TEST_TMPDIR/out"
    [ "$(cat "$BATS_TEST_TMPDIR/out")" = sha256:hub1 ]
    [ "$RATE_REMAINING" = 42 ]
}

@test "registry_digest: official images are library/" {
    echo 'redis:7|sha256:r7' >"$STUB_DIR/hub"
    [ "$(registry_digest redis:7)" = sha256:r7 ]
    grep -q 'repository:library/redis:pull' "$STUB_LOG"
}

@test "registry_digest: other registries and digests are skipped (1)" {
    run registry_digest registry.example.com/netpicker/api:latest
    [ "$status" -eq 1 ]
    run registry_digest netpicker/api@sha256:abc
    [ "$status" -eq 1 ]
    [ ! -s "$STUB_LOG" ]
}

@test "registry_digest: Docker Hub unreachable (2)" {
    export FAKE_HUB=down
    run registry_digest netpicker/api:latest
    [ "$status" -eq 2 ]
}

# ---------------------------------------------------------------------------
# wait_healthy

@test "wait_healthy: a db_migration that failed stops the wait at once" {
    PROJECT=np TIMEOUT=600
    # a fake 'dc' for the states of the services
    dc() {
        case "$*" in
            *"config --services"*) printf 'api\ndb_migration\n' ;;
            *ps*) printf 'api|running|starting|0\ndb_migration|exited||1\n' ;;
        esac
    }
    run wait_healthy x.yml
    [ "$status" -eq 1 ]
    wait_healthy x.yml || true
    [ "$WAIT_BAD" = " db_migration(exited 1)" ]
}

@test "wait_healthy: healthy, one-shot db_migration exited 0" {
    dc() {
        case "$*" in
            *"config --services"*) printf 'api\ndb\ndb_migration\n' ;;
            *ps*) printf 'api|running|healthy|0\ndb|running||0\ndb_migration|exited||0\n' ;;
        esac
    }
    wait_healthy x.yml
}

@test "wait_healthy: gives up after the timeout" {
    TIMEOUT=0
    dc() {
        case "$*" in
            *"config --services"*) echo api ;;
            *ps*) echo 'api|restarting||1' ;;
        esac
    }
    ! wait_healthy x.yml
    [ "$WAIT_BAD" = " api(restarting)" ]
}

# ---------------------------------------------------------------------------
# PY_DIFF: the edits of the compose files that move to the override

py_diff() {
    printf '%s' "$1" >"$WORK/b.json"
    printf '%s' "$2" >"$WORK/c.json"
    py "$PY_DIFF" "$WORK/b.json" "$WORK/c.json" "" "${3:-1}" diff "$WORK/full.yml" "$WORK/clean.yml"
}

@test "PY_DIFF: a changed setting moves to the override" {
    require_pyyaml
    run py_diff '{"services":{"api":{"image":"netpicker/api:latest","environment":{"LOG_LEVEL":"INFO"}}}}' \
        '{"services":{"api":{"image":"netpicker/api:latest","environment":{"LOG_LEVEL":"DEBUG"}}}}'
    [ "$status" -eq 0 ]
    [[ "$output" == *"ADD	api: environment.LOG_LEVEL	INFO -> DEBUG"* ]]
    grep -q 'LOG_LEVEL: DEBUG' "$WORK/full.yml"
}

@test "PY_DIFF: a pinned netpicker image and alembic_version are not moved" {
    require_pyyaml
    run py_diff '{"services":{"api":{"image":"netpicker/api:latest","environment":{"alembic_version":"head"}}}}' \
        '{"services":{"api":{"image":"netpicker/api:2.8.2","environment":{"alembic_version":"abc"}}}}'
    [[ "$output" == *"SKIP	api: image"* ]]
    [[ "$output" == *"SKIP	api: environment.alembic_version"* ]]
    [[ "$output" != *ADD* ]]
}

@test "PY_DIFF: a removed setting needs !reset, or a newer compose" {
    require_pyyaml
    run py_diff '{"services":{"api":{"image":"a","restart":"always"}}}' '{"services":{"api":{"image":"a"}}}' 1
    [[ "$output" == *"ADD	api: restart	removed"* ]]
    grep -q 'restart: !reset' "$WORK/full.yml"
    run py_diff '{"services":{"api":{"image":"a","restart":"always"}}}' '{"services":{"api":{"image":"a"}}}' 0
    [[ "$output" == *"MANUAL	api: restart"* ]]
}

@test "PY_DIFF: a service of your own and a removed service" {
    require_pyyaml
    run py_diff '{"services":{"api":{"image":"a"},"swagger":{"image":"s"}}}' \
        '{"services":{"api":{"image":"a"},"mine":{"image":"m"}}}'
    [[ "$output" == *"ADD	mine	a service of your own"* ]]
    [[ "$output" == *"ADD	swagger	removed; the override disables it"* ]]
    grep -q 'disabled' "$WORK/full.yml"
}

@test "PY_FACTS: services, group_add, alembic_version and the socket" {
    require_pyyaml
    cat >"$WORK/c.json" <<'EOF'
{"services": {"api": {"image": "netpicker/api:latest", "group_add": ["999"],
  "environment": {"alembic_version": "head"},
  "volumes": [{"type": "bind", "source": "/var/run/docker.sock", "target": "/var/run/docker.sock"}]},
 "db": {"image": "netpicker/db:latest", "container_name": "db"}}}
EOF
    run py "$PY_FACTS" "$WORK/c.json"
    [ "$output" = "$(printf 'S|api|netpicker/api:latest|\nS|db|netpicker/db:latest|db\nG|999\nA|head\nK|/var/run/docker.sock')" ]
}
