#!/bin/sh
#ddev-generated
# Starts the emulator, then does the three things the add-on needs on top of it:
#
# 1. It puts a plain-HTTP door in front of the emulator. The DDEV router talks
#    HTTP to the containers of a project and the emulator serves HTTPS only, so
#    socat listens on 8080 and forwards each connection over TLS to the
#    emulator on 127.0.0.1:9297. Clients reach the router; they never dial 8080.
# 2. It waits for the API to answer before the container reports healthy. The
#    emulator writes its startup line to stdout, but the documented readiness
#    signal is the health route, so the health check is a file this script
#    touches only once that route answers.
# 3. It makes this run's credentials and certificate readable. The emulator
#    writes them mode 0600 under its own uid, which nothing else in the project
#    can read; after the health route answers they are chmodded 0644 and their
#    directory 0755.
#
# Every start writes a new key pair and a new certificate, so the paths stay
# the same and their contents change. Read them by path, never copy them.

set -eu

port="${EMULATOR_PORT:-9297}"
bridge_port="${EMULATOR_BRIDGE_PORT:-8080}"
config_dir="${HOME}/.aws/emulator/${port}"
ready_marker=/tmp/aws-emulator-ready

rm -f "${ready_marker}"

# Both processes are stopped together, and the emulator first: it deletes its
# files on a clean stop (Ctrl+C, SIGTERM), so the signal is forwarded rather
# than left to Docker's timeout.
emulator_pid=""
bridge_pid=""
term() {
  if [ -n "${emulator_pid}" ]; then
    kill -TERM "${emulator_pid}" 2>/dev/null || true
  fi
  if [ -n "${bridge_pid}" ]; then
    kill -TERM "${bridge_pid}" 2>/dev/null || true
  fi
}
trap term TERM INT

# Started first, so the router has something to connect to as soon as the
# container is up. verify=0 because the emulator's certificate is generated
# per run and signed by a CA it discards.
socat "TCP-LISTEN:${bridge_port},fork,reuseaddr" "OPENSSL:127.0.0.1:${port},verify=0" &
bridge_pid=$!

aws-emulator -b "${EMULATOR_BIND_ADDRESS:-127.0.0.1}" -p "${port}" "$@" &
emulator_pid=$!

i=0
ready=0
while [ "${i}" -lt 60 ]; do
  if curl -sf --max-time 2 --cacert "${config_dir}/ca.pem" \
      "https://127.0.0.1:${port}/__admin/health" >/dev/null 2>&1; then
    ready=1
    break
  fi
  # A port already in use, or any other startup failure, exits the emulator:
  # report its status instead of waiting the full minute.
  if ! kill -0 "${emulator_pid}" 2>/dev/null; then
    wait "${emulator_pid}"
  fi
  sleep 1
  i=$((i + 1))
done

# No marker without a healthy API: a container that reported ready while the
# health route never answered would fail every caller, not at start but later.
if [ "${ready}" -ne 1 ]; then
  echo "aws-emulator: the health route did not answer within 60 seconds" >&2
  exit 1
fi

chmod 0755 "$(dirname "${config_dir}")" "${config_dir}" 2>/dev/null || true
chmod 0644 "${config_dir}"/* 2>/dev/null || true

# The marker is what `ddev start` waits on, so it is only touched when both
# halves of the endpoint exist: the API answered and the bridge is listening.
if ! kill -0 "${bridge_pid}" 2>/dev/null; then
  echo "aws-emulator: the HTTP bridge did not start (socat on ${bridge_port})" >&2
  exit 1
fi

# A stable name for the port directory, for consumers that link to the
# credentials: the port can change, this name does not.
ln -sfn "${port}" "${HOME}/.aws/emulator/current"

touch "${ready_marker}"

wait "${emulator_pid}"
