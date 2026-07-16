#!/usr/bin/env bash
set -euo pipefail

# Stops the Stundenplanner stack. Data volumes are kept (compose uses bind
# mounts under /volume1/docker/stundenplanner).
# Run from the deploy bundle directory.

cd "$(dirname "$0")"

docker compose down
