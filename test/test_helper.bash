# Shared setup of the update.sh tests.
#
# The fake docker, curl and df in test/stubs go first on PATH; git is the real
# one. A test that runs update.sh gets an installation in $INSTALL: a clone of
# a local "GitHub" repo in $ORIGIN, with a copy of update.sh, and a running
# stack as the fake docker reports it. Change the fixture files in $STUB_DIR
# (see test/stubs/docker) or the FAKE_* variables to make a scenario.

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$TEST_DIR/.." && pwd)"

common_setup() {
    export STUB_DIR="$BATS_TEST_TMPDIR/stub"
    export STUB_LOG="$STUB_DIR/calls.log"
    mkdir -p "$STUB_DIR"
    : >"$STUB_LOG"
    export PATH="$TEST_DIR/stubs:$PATH"
    export NO_COLOR=1
    # git: no user config, a fixed identity
    export HOME="$BATS_TEST_TMPDIR/home"
    mkdir -p "$HOME"
    printf '[user]\n\tname = Test\n\temail = test@example.com\n[init]\n\tdefaultBranch = main\n[advice]\n\tdetachedHead = false\n' >"$HOME/.gitconfig"
    export GIT_CONFIG_NOSYSTEM=1
    unset COMPOSE_FILE COMPOSE_PROJECT_NAME DOCKER_GID NETPICKER_BRANCH
}

# update.sh runs python3 with PyYAML on the host (or else in the api image,
# which the fake docker cannot do)
require_pyyaml() {
    python3 -c 'import yaml' 2>/dev/null || skip "needs python3 with PyYAML"
}

# load the functions of update.sh into the test, without running it
source_update() {
    # bats runs with set -e; update.sh does not (read -d '' of the python
    # helpers returns 1, for one)
    set +e
    # shellcheck disable=SC1091
    source "$REPO_DIR/update.sh"
    set -e
}

# ---------------------------------------------------------------------------
# a fake installation

compose_v1() {
    cat <<'EOF'
x-api: &api
  image: netpicker/api:latest
  environment:
    alembic_version: head
    LOG_LEVEL: INFO
  group_add:
    - "${DOCKER_GID:-999}"
  volumes:
    - policy-data:/data
    - /var/run/docker.sock:/var/run/docker.sock

services:
  api:
    <<: *api
  db:
    image: netpicker/db:latest
  frontend:
    image: netpicker/tester-frontend:latest

volumes:
  policy-data:
EOF
}

pinned_v1() {
    compose_v1 | sed 's/:latest/:2.8.2/; s/alembic_version: head/alembic_version: 1a2b3c4d5e6f/'
}

# the next version on the "GitHub" repo: the api gets a new setting
compose_v2() {
    compose_v1 | awk '{ print } /^    LOG_LEVEL: INFO$/ { print "    WORKERS: \"4\"" }'
}

pinned_v2() {
    compose_v2 | sed 's/:latest/:2.8.3/; s/alembic_version: head/alembic_version: 9f8e7d6c5b4a/'
}

# make_install: $ORIGIN with v1, $INSTALL a clone of it, then v2 on $ORIGIN
make_install() {
    export ORIGIN="$BATS_TEST_TMPDIR/origin"
    export INSTALL="$BATS_TEST_TMPDIR/netpicker"
    git init -q "$ORIGIN"
    compose_v1 >"$ORIGIN/docker-compose.yml"
    pinned_v1 >"$ORIGIN/docker-compose.pinned.yml"
    cp "$REPO_DIR/update.sh" "$ORIGIN/update.sh"
    echo "# Netpicker" >"$ORIGIN/README.md"
    git -C "$ORIGIN" add -A
    git -C "$ORIGIN" commit -q -m "netpicker release v2.8.2"
    git clone -q "$ORIGIN" "$INSTALL"
    compose_v2 >"$ORIGIN/docker-compose.yml"
    pinned_v2 >"$ORIGIN/docker-compose.pinned.yml"
    git -C "$ORIGIN" commit -q -am "netpicker release v2.8.3"
    export NETPICKER_REPO_URL="$ORIGIN"
    INSTALL_P="$(cd "$INSTALL" && pwd -P)"
    export INSTALL_P
}

# stack_running [COMPOSE_FILE]: the containers of project netpicker, started
# in $INSTALL with COMPOSE_FILE (default docker-compose.yml). Docker labels
# have the physical path.
stack_running() {
    local f="$INSTALL_P/${1:-docker-compose.yml}" tag=latest
    case "$1" in *pinned*) tag=2.8.2 ;; esac
    cat >"$STUB_DIR/containers" <<EOF
c-api|netpicker|$INSTALL_P|$f|api|running|netpicker/api:$tag|sha256:api-$tag|netpicker-api-1
c-db|netpicker|$INSTALL_P|$f|db|running|netpicker/db:$tag|sha256:db-$tag|netpicker-db-1
c-fe|netpicker|$INSTALL_P|$f|frontend|running|netpicker/tester-frontend:$tag|sha256:fe-$tag|netpicker-frontend-1
EOF
    cat >"$STUB_DIR/images" <<EOF
netpicker/api:$tag|sha256:api-$tag|500000000|sha256:hub-api-$tag
netpicker/db:$tag|sha256:db-$tag|200000000|sha256:hub-db-$tag
netpicker/tester-frontend:$tag|sha256:fe-$tag|100000000|sha256:hub-fe-$tag
EOF
    # Docker Hub has the same images
    cat >"$STUB_DIR/hub" <<EOF
netpicker/api:$tag|sha256:hub-api-$tag
netpicker/db:$tag|sha256:hub-db-$tag
netpicker/tester-frontend:$tag|sha256:hub-fe-$tag
EOF
    echo '<html><span class="version">Version 2.8.2</span></html>' >"$STUB_DIR/frontend.html"
    echo netpicker_policy-data >"$STUB_DIR/volumes"
    export FAKE_SOCKET_GID=999
}

# run_update ARGS...: run update.sh of $INSTALL
run_update() {
    run "$INSTALL/update.sh" --no-color "$@"
}

# called_docker PATTERN: the fake docker was called with args matching PATTERN
called_docker() {
    grep -E -- "^docker .*$1" "$STUB_LOG" >/dev/null
}
