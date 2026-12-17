# Tests of update.sh

    bats test/

Needs [bats-core](https://github.com/bats-core/bats-core) (`brew install bats-core`,
`apt install bats`) and python3 with PyYAML (`apt install python3-yaml`, or a venv
first on PATH). Docker is not needed:

- `update_functions.bats` sources `update.sh` (which then does not run `main`)
  and tests its functions one by one.
- `update_dryrun.bats` runs `update.sh --dry-run` on a fake installation: a clone
  of a local "GitHub" repo with small compose files, see `test_helper.bash`.
- `stubs/` go first on PATH: a fake `docker` (containers, images, socket group
  and Docker Hub digests come from fixture files; `docker compose config` really
  merges the compose files), `curl` (plays Docker Hub) and `df`. Every call is
  logged to `$STUB_LOG`. git is the real one.

The real update (pull, backup, up, health check, rollback) is not covered: that
needs Docker.
