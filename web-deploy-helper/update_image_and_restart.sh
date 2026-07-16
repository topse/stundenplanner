#!/usr/bin/env bash
set -euo pipefail

# Loads the bundled image tarball and recreates the webserver container
# from the new image. The db container is left untouched.
# Run from the deploy bundle directory.

cd "$(dirname "$0")"

./load_image.sh

# Bind-mount targets (first deploy on a fresh target may not have run
# start_containers.sh yet). ollama_data holds the downloaded LLM model.
mkdir -p couchdb_data couchdb_config ollama_data

# Seed local.ini from template if missing — never overwrite an existing one.
if [[ ! -f couchdb_config/local.ini && -f local.ini.template ]]; then
  echo ">> seeding couchdb_config/local.ini from local.ini.template"
  cp local.ini.template couchdb_config/local.ini
fi

# Warn (non-blocking) if the deployed local.ini drifts from the template.
./check_local_ini.sh || true

echo ">> ensuring db + ollama are up"
docker compose up -d db ollama

echo ">> recreating stundenplanner container with the new image"
docker compose up -d --force-recreate --no-deps stundenplanner

docker compose ps
