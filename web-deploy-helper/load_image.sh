#!/usr/bin/env bash
set -euo pipefail

# Loads the Stundenplanner docker image tarball into the local docker daemon.
# Run from the deploy bundle directory.

cd "$(dirname "$0")"

TARBALL="$(ls -1 stundenplanner-*.tar.gz 2>/dev/null | head -n1 || true)"
if [[ -z "${TARBALL}" ]]; then
  echo "ERROR: no stundenplanner-*.tar.gz found in $(pwd)" >&2
  exit 1
fi

echo ">> loading ${TARBALL}"
gunzip -c "${TARBALL}" | docker load
