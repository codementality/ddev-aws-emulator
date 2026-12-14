#!/usr/bin/env bats

# Bats is a testing framework for Bash
# Documentation https://bats-core.readthedocs.io/en/stable/

# For local tests, install bats-core, bats-assert, bats-file, bats-support
# And run this in the add-on root directory:
#   bats ./tests/test.bats
# To exclude release tests:
#   bats ./tests/test.bats --filter-tags '!release'

setup() {
  set -eu -o pipefail

  export GITHUB_REPO=codementality/ddev-aws-emulator

  TEST_BREW_PREFIX="$(brew --prefix 2>/dev/null || true)"
  export BATS_LIB_PATH="${BATS_LIB_PATH}:${TEST_BREW_PREFIX}/lib:/usr/lib/bats"
  bats_load_library bats-assert
  bats_load_library bats-file
  bats_load_library bats-support

  export DIR="$(cd "$(dirname "${BATS_TEST_FILENAME}")/.." >/dev/null 2>&1 && pwd)"
  export PROJNAME="test-$(basename "${GITHUB_REPO}")"
  mkdir -p "${HOME}/tmp"
  export TESTDIR="$(mktemp -d "${HOME}/tmp/${PROJNAME}.XXXXXX")"
  export DDEV_NONINTERACTIVE=true
  export DDEV_NO_INSTRUMENTATION=true
  export CI=true
  ddev delete -Oy "${PROJNAME}" >/dev/null 2>&1 || true
  cd "${TESTDIR}"
  run ddev config --project-name="${PROJNAME}" --project-tld=ddev.site
  assert_success
  run ddev start -y
  assert_success
}

health_checks() {
  # The emulator's own readiness signal, asked from inside its container so the
  # certificate is checked against the one this run generated.
  run ddev exec -s aws-emulator sh -c \
    'curl -sf --cacert "$HOME/.aws/emulator/9297/ca.pem" https://127.0.0.1:9297/__admin/health'
  assert_success
  assert_output "ok"

  # The run's credentials and certificate exist, and are readable by the
  # container's own user.
  run ddev exec -s aws-emulator sh -c \
    'test -r "$HOME/.aws/emulator/9297/ca.pem" && test -r "$HOME/.aws/emulator/9297/emulator_credentials" && test -r "$HOME/.aws/emulator/9297/config"'
  assert_success

  # The same files are in the project tree, where the web container already
  # sees them without web being modified.
  run ddev exec sh -c 'test -r /mnt/ddev_config/.aws/9297/emulator_credentials'
  assert_success

  # The AWS CLI is in the web image and finds the emulator with no env vars.
  run ddev exec aws sts get-caller-identity --query Account --output text
  assert_success
  assert_output "000000000000"

  # The default buckets exist: public is anonymously readable, private is not.
  run ddev exec sh -c \
    'echo hello | aws s3 cp - s3://public/probe.txt --quiet && curl -sf "$AWS_ENDPOINT_URL/public/probe.txt"'
  assert_success
  assert_output "hello"
  run ddev exec sh -c \
    'echo secret | aws s3 cp - s3://private/probe.txt --quiet && ! curl -sf "$AWS_ENDPOINT_URL/private/probe.txt" >/dev/null 2>&1'
  assert_success

  # The service is described with its endpoint.
  run ddev describe
  assert_success
  assert_output --partial "https://s3.${PROJNAME}.ddev.site"

  # The endpoint is reachable from the web container through the DDEV router,
  # which is the way the add-on is meant to be used.
  run ddev exec curl -sf "https://s3.${PROJNAME}.ddev.site/__admin/health"
  assert_success
  assert_output "ok"
}

teardown() {
  set -eu -o pipefail
  ddev delete -Oy "${PROJNAME}" >/dev/null 2>&1
  if [ -n "${GITHUB_ENV:-}" ]; then
    [ -e "${GITHUB_ENV:-}" ] && echo "TESTDIR=${HOME}/tmp/${PROJNAME}" >> "${GITHUB_ENV}"
  else
    [ "${TESTDIR}" != "" ] && rm -rf "${TESTDIR}"
  fi
}

@test "install from directory" {
  set -eu -o pipefail
  echo "# ddev add-on get ${DIR} with project ${PROJNAME} in $(pwd)" >&3
  run ddev add-on get "${DIR}"
  assert_success
  run ddev restart -y
  assert_success
  health_checks
}

# bats test_tags=release
@test "install from release" {
  set -eu -o pipefail
  echo "# ddev add-on get ${GITHUB_REPO} with project ${PROJNAME} in $(pwd)" >&3
  run ddev add-on get "${GITHUB_REPO}"
  assert_success
  run ddev restart -y
  assert_success
  health_checks
}
