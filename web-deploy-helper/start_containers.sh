#!/usr/bin/env bash
set -euo pipefail

# Starts the Stundenplanner stack (db + webserver) in detached mode.
# Run from the deploy bundle directory.

cd "$(dirname "$0")"

# Bind-mount targets. Docker would otherwise create them as root and the
# couchdb container couldn't write. ollama_data holds the downloaded LLM model
# (several GB) so it survives restarts and is only downloaded once.
mkdir -p couchdb_data couchdb_config ollama_data

# Seed couchdb_config/local.ini from the bundled template on first deploy.
# Never overwrite an existing local.ini — couchdb keeps state (hashed admin
# password, any UI-driven config changes) in that file after first start.
if [[ ! -f couchdb_config/local.ini && -f local.ini.template ]]; then
  echo ">> seeding couchdb_config/local.ini from local.ini.template"
  cp local.ini.template couchdb_config/local.ini
fi

# Warn (non-blocking) if the deployed local.ini drifts from the template.
./check_local_ini.sh || true

docker compose up -d
docker compose ps
