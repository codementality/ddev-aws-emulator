#ddev-generated
# AWS Emulator (https://github.com/aws/aws-emulator), the local emulator of the
# AWS APIs, on Amazon Linux 2023 minimal, for both amd64 and arm64.
#
# AWS publishes no image of its own. This is its documented Docker recipe
# (https://docs.aws.amazon.com/emulator/latest/userguide/getting-started-docker.html),
# made architecture-aware and given the entrypoint that the add-on needs.
#
# The base is an ARG so DDEV can pull it before the build and start the project
# offline, and so the tag pattern stays the one DDEV expects.
ARG AWS_EMULATOR_BASE_IMAGE="public.ecr.aws/amazonlinux/amazonlinux:2023-minimal"
FROM ${AWS_EMULATOR_BASE_IMAGE}

# Packages are published per architecture under LTS/, with the version in the
# file name: <base>/aws-emulator-<version>-1-<arch>.rpm (versions.json lists
# them). Pin the release so a new emulator release cannot change test results;
# bump the number deliberately. Measured 2026-12-14: 1.0.1230-1 answers 200 on
# both arches and is byte-identical to LTS/latest/; the GitHub tag v1.0.1233
# exists, but its package is not published yet (403).
ARG TARGETARCH
ARG AWS_EMULATOR_VERSION="1.0.1230"
ARG AWS_EMULATOR_RPM_BASE="https://downloads.aws.com/aws-emulator/packages/aws-emulator/LTS"

RUN set -eu; \
    case "${TARGETARCH}" in \
      amd64) arch=x86_64 ;; \
      arm64) arch=aarch64 ;; \
      *) echo "aws-emulator: unsupported architecture '${TARGETARCH}'" >&2; exit 1 ;; \
    esac; \
    tmp="$(mktemp -d)"; \
    curl -fsSL -o "${tmp}/aws-emulator.rpm" \
      "${AWS_EMULATOR_RPM_BASE}/aws-emulator-${AWS_EMULATOR_VERSION}-1-${arch}.rpm"; \
    rpm -i "${tmp}/aws-emulator.rpm"; \
    rm -rf "${tmp}"

# The DDEV router talks HTTP to the containers of a project, and the emulator
# serves HTTPS only. socat is the one-process door between them: it listens on
# plain HTTP inside this container and forwards each connection over TLS to the
# emulator on loopback. It is in the Amazon Linux 2023 repositories.
RUN dnf install -y socat \
    && dnf clean all

COPY entrypoint.sh /usr/local/bin/aws-emulator-entrypoint

# The minimal image carries no useradd (measured: no shadow-utils), so the
# runtime user is a bare numeric uid with a hand-made home, exactly as in AWS's
# own recipe. Compose runs the container as the host user, and mounts the key
# directory from .ddev over /home/emulator/.aws/emulator.
RUN chmod 0755 /usr/local/bin/aws-emulator-entrypoint \
    && mkdir -p /home/emulator/.aws/emulator \
    && chown -R 1000:1000 /home/emulator

USER 1000

# EMULATOR_TELEMETRY: the emulator reports usage to AWS by default. This is a
# development tool, so telemetry is off unless the user turns it back on.
# EMULATOR_BIND_ADDRESS: loopback. Nothing outside this container talks to the
# emulator directly; the socat bridge does, and the DDEV router talks to socat.
ENV HOME=/home/emulator \
    EMULATOR_BIND_ADDRESS=127.0.0.1 \
    EMULATOR_TELEMETRY=off

ENTRYPOINT ["/usr/local/bin/aws-emulator-entrypoint"]
