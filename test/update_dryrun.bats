#!/usr/bin/env bats
# Scenario tests: update.sh --dry-run on a fake installation (see
# test_helper.bash). The dry run must find the problem, plan the fix, and
# change nothing.

load test_helper

setup() {
    common_setup
    require_pyyaml
    make_install
    stack_running
}

# the files of the installation are as they were
unchanged() {
    [ -z "$(git -C "$INSTALL" status --porcelain)" ] || { git -C "$INSTALL" status --porcelain; return 1; }
    [ "$(git -C "$INSTALL" rev-parse HEAD)" = "$(git -C "$ORIGIN" rev-parse HEAD~1)" ]
    [ ! -e "$INSTALL/.update" ]
}

# ---------------------------------------------------------------------------
# options

@test "--help" {
    run_update --help
    [ "$status" -eq 0 ]
    [[ "$output" == Usage:* ]]
}

@test "an unknown option exits 3" {
    run_update --frobnicate
    [ "$status" -eq 3 ]
    [[ "$output" == *"Unknown option: --frobnicate"* ]]
}

@test "--timeout needs a number" {
    run_update --timeout soon
    [ "$status" -eq 3 ]
}

@test "without a terminal it needs --yes or --dry-run" {
    run_update </dev/null
    [ "$status" -eq 3 ]
    [[ "$output" == *"run it in a terminal"* ]]
}

@test "--rollback without an update to roll back" {
    run_update --rollback --yes
    [ "$status" -eq 3 ]
    [[ "$output" == *"no update to roll back"* ]]
}

@test "--cleanup with nothing to clean" {
    run_update --cleanup --yes
    [ "$status" -eq 0 ]
    [[ "$output" == *"nothing to clean up"* ]]
}

# ---------------------------------------------------------------------------
# dry runs

@test "dry run of a clean installation: ready to update" {
    run_update --dry-run
    echo "$output"
    [ "$status" -eq 0 ]
    [[ "$output" == *"project 'netpicker': 3 of 3 containers running"* ]]
    [[ "$output" == *"1 new commit(s) on origin/main"* ]]
    [[ "$output" == *"no local edits of the files of the repo"* ]]
    [[ "$output" == *"its group 999 is in group_add"* ]]
    [[ "$output" == *"Netpicker 2.8.2 runs now"* ]]
    [[ "$output" == *"up to date with Docker Hub"* ]]
    [[ "$output" == *"dry run: ready to update; nothing was changed"* ]]
    unchanged
    # the dry run only reads: no pull, up, down or tag
    ! called_docker 'compose .* (pull|up|down)'
    ! called_docker '^docker tag '
}

@test "local edit of docker-compose.yml: moved to the override" {
    sed -i.bak 's/LOG_LEVEL: INFO/LOG_LEVEL: DEBUG/' "$INSTALL/docker-compose.yml" && rm "$INSTALL/docker-compose.yml.bak"
    run_update --dry-run
    echo "$output"
    [ "$status" -eq 1 ]
    [[ "$output" == *"the compose files of the stack are edited locally"* ]]
    [[ "$output" == *"+ api: environment.LOG_LEVEL: INFO -> DEBUG"* ]]
    [[ "$output" == *"|       LOG_LEVEL: DEBUG"* ]]
    [[ "$output" == *"docker-compose.override.yml reproduces the edited compose files"* ]]
    [[ "$output" == *"- move your edits of the compose files to docker-compose.override.yml"* ]]
    [ ! -e "$INSTALL/docker-compose.override.yml" ]
    grep -q 'LOG_LEVEL: DEBUG' "$INSTALL/docker-compose.yml"
}

@test "stack on the pinned compose file: switch to latest" {
    stack_running docker-compose.pinned.yml
    run_update --dry-run
    echo "$output"
    [ "$status" -eq 1 ]
    [[ "$output" == *"the stack runs docker-compose.pinned.yml"* ]]
    [[ "$output" == *"- switch the stack from docker-compose.pinned.yml to docker-compose.yml"* ]]
    unchanged
}

@test "docker socket of another group: set DOCKER_GID" {
    export FAKE_SOCKET_GID=998
    run_update --dry-run
    echo "$output"
    [ "$status" -eq 1 ]
    [[ "$output" == *"the docker socket belongs to group 998, but group_add of the api is 999"* ]]
    [[ "$output" == *"- set DOCKER_GID=998 in .env"* ]]
    [ ! -e "$INSTALL/.env" ]
}

@test "DOCKER_GID in .env already right" {
    export FAKE_SOCKET_GID=998
    echo DOCKER_GID=998 >"$INSTALL/.env"
    run_update --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *"its group 998 is in group_add"* ]]
}

@test "images that are not pulled together" {
    # Docker Hub has a newer api, the other images are current
    sed -i.bak 's/sha256:hub-api-latest/sha256:hub-api-new/' "$STUB_DIR/hub" && rm "$STUB_DIR/hub.bak"
    run_update --dry-run
    echo "$output"
    [ "$status" -eq 1 ]
    [[ "$output" == *"the update pulls newer images: netpicker/api:latest"* ]]
    [[ "$output" == *"some Netpicker images are up to date and others not"* ]]
}

@test "a container that runs an older image than the one pulled" {
    sed -i.bak 's/|sha256:api-latest|netpicker-api-1/|sha256:api-old|netpicker-api-1/' "$STUB_DIR/containers" && rm "$STUB_DIR/containers.bak"
    run_update --dry-run
    echo "$output"
    [ "$status" -eq 1 ]
    [[ "$output" == *"containers that run an older image than the one pulled: api"* ]]
}

@test "Docker Hub unreachable" {
    export FAKE_HUB=down
    run_update --dry-run
    [ "$status" -eq 1 ]
    [[ "$output" == *"cannot reach Docker Hub"* ]]
}

@test "Docker Hub rate limit almost used up" {
    export FAKE_RATE_REMAINING=1
    run_update --dry-run
    [ "$status" -eq 1 ]
    [[ "$output" == *"only 1 pulls left in the Docker Hub rate limit"* ]]
}

@test "not enough disk space for the new images" {
    export FAKE_DOCKER_ROOT="$BATS_TEST_TMPDIR" FAKE_DF_AVAIL=1024
    run_update --dry-run
    echo "$output"
    [ "$status" -eq 2 ]
    [[ "$output" == *"only 1.0M free for Docker"* ]]
    [[ "$output" == *"problem(s) above need a fix first; nothing was changed"* ]]
}

@test "Netpicker runs from another directory" {
    sed -i.bak "s#|$INSTALL_P|#|/opt/netpicker|#" "$STUB_DIR/containers" && rm "$STUB_DIR/containers.bak"
    run_update --dry-run
    echo "$output"
    [ "$status" -eq 2 ]
    [[ "$output" == *"Netpicker (project netpicker) runs from /opt/netpicker, not from $INSTALL"* ]]
}

@test "no containers yet" {
    : >"$STUB_DIR/containers"
    run_update --dry-run
    echo "$output"
    [ "$status" -eq 1 ]
    [[ "$output" == *"no containers of Netpicker found; the update starts it as project 'netpicker'"* ]]
}

@test "docker daemon not reachable" {
    echo "Cannot connect to the Docker daemon" >"$STUB_DIR/info.err"
    run_update --dry-run
    [ "$status" -eq 2 ]
    [[ "$output" == *"cannot reach the Docker daemon"* ]]
}

@test "a git merge in progress" {
    touch "$INSTALL/.git/MERGE_HEAD"
    run_update --dry-run
    [ "$status" -eq 2 ]
    [[ "$output" == *"a git merge, rebase or cherry-pick is in progress"* ]]
}

@test "a local commit is kept on a backup branch" {
    echo "my notes" >>"$INSTALL/README.md"
    git -C "$INSTALL" commit -q -am "my notes"
    run_update --dry-run
    echo "$output"
    [ "$status" -eq 1 ]
    [[ "$output" == *"1 local commit(s) that are not on origin/main"* ]]
    [[ "$output" == *"README.md: edited locally; the update does not change it, so your version stays"* ]]
}

@test "an untracked file where the update adds one" {
    git -C "$ORIGIN" rm -q --cached README.md >/dev/null
    echo "new" >"$ORIGIN/CHANGELOG.md"
    git -C "$ORIGIN" add CHANGELOG.md README.md
    git -C "$ORIGIN" commit -q -m "add a changelog"
    echo "mine" >"$INSTALL/CHANGELOG.md"
    run_update --dry-run
    echo "$output"
    [ "$status" -eq 1 ]
    [[ "$output" == *"CHANGELOG.md is not in git, but the update adds a file with that name"* ]]
    [ "$(cat "$INSTALL/CHANGELOG.md")" = mine ]
}

@test "a directory that is not a git clone" {
    rm -rf "$INSTALL/.git"
    run_update --dry-run
    echo "$output"
    [ "$status" -eq 1 ]
    [[ "$output" == *"is not a git clone of the Netpicker repo"* ]]
    [[ "$output" == *"your files are the ones of commit"*"netpicker release v2.8.2"* ]]
    [[ "$output" == *"- turn $INSTALL into a git clone"* ]]
    [ ! -e "$INSTALL/.git" ]
}

@test "COMPOSE_FILE in .env with a file of your own" {
    printf 'services:\n  mine:\n    image: example/mine:1\n' >"$INSTALL/mine.yml"
    echo "COMPOSE_FILE=docker-compose.yml:mine.yml" >"$INSTALL/.env"
    sed -i.bak "s#|$INSTALL_P/docker-compose.yml|#|$INSTALL_P/docker-compose.yml,$INSTALL_P/mine.yml|#" "$STUB_DIR/containers" && rm "$STUB_DIR/containers.bak"
    echo 'example/mine:1|sha256:hub-mine' >>"$STUB_DIR/hub"
    echo 'example/mine:1|sha256:mine|1000|sha256:hub-mine' >>"$STUB_DIR/images"
    run_update --dry-run
    echo "$output"
    [ "$status" -eq 0 ]
    [[ "$output" == *"started with docker-compose.yml, mine.yml"* ]]
    [[ "$output" == *"the compose config after the update is valid (docker-compose.yml, mine.yml)"* ]]
}
