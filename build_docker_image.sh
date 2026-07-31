#!/usr/bin/env bash
set -euo pipefail

# Builds the Stundenplanner web image and bundles everything a target
# machine needs into ./web_deploy_files/.
#
# Usage: ./build_docker_image.sh

cd "$(dirname "$0")"

IMAGE_NAME="stonesoft/stundenplanner"
OUT_DIR="web_deploy_files"
HELPER_DIR="web-deploy-helper"

# --- version from pubspec.yaml ---------------------------------------------
RAW_VERSION="$(grep -E '^version:' pubspec.yaml | head -n1 | awk '{print $2}')"
if [[ -z "$RAW_VERSION" ]]; then
  echo "ERROR: could not read version from pubspec.yaml" >&2
  exit 1
fi
# Docker tags don't allow '+'; replace with '-' (0.1.0+1 -> 0.1.0-1)
VERSION="${RAW_VERSION//+/-}"
echo ">> version: $VERSION (pubspec: $RAW_VERSION)"

# --- flutter web build -----------------------------------------------------
echo ">> flutter pub get"
flutter pub get

# Must run BEFORE `flutter build web`: it writes web/solver_worker.* (gitignored
# build output, absent on a clean checkout), which `flutter build web` then
# copies into build/web/ along with the rest of web/. Skipping this step is
# silent — the app just falls back to the single-threaded cooperative solve
# (see lib/planner/solver_worker_host_web.dart) — so it's built unconditionally
# here rather than left to whoever remembers to run it by hand.
echo ">> tool/build_solver_worker.sh"
tool/build_solver_worker.sh

echo ">> flutter build web --release --wasm"
flutter build web --release --wasm

# --- docker image ----------------------------------------------------------
echo ">> docker build -> ${IMAGE_NAME}:${VERSION} (+ :latest)"
docker build \
  -t "${IMAGE_NAME}:${VERSION}" \
  -t "${IMAGE_NAME}:latest" \
  .

# --- assemble deploy bundle ------------------------------------------------
echo ">> resetting ${OUT_DIR}/"
rm -rf "${OUT_DIR}"
mkdir -p "${OUT_DIR}"

TARBALL="${OUT_DIR}/stundenplanner-${VERSION}.tar.gz"
echo ">> saving image -> ${TARBALL}"
docker save "${IMAGE_NAME}:${VERSION}" "${IMAGE_NAME}:latest" | gzip > "${TARBALL}"

echo ">> copying compose + helper scripts + template"
cp docker-compose.yml "${OUT_DIR}/"
cp "${HELPER_DIR}/load_image.sh" "${OUT_DIR}/"
cp "${HELPER_DIR}/start_containers.sh" "${OUT_DIR}/"
cp "${HELPER_DIR}/stop_containers.sh" "${OUT_DIR}/"
cp "${HELPER_DIR}/update_image_and_restart.sh" "${OUT_DIR}/"
cp "${HELPER_DIR}/check_local_ini.sh" "${OUT_DIR}/"
cp "${HELPER_DIR}/update_local_ini.sh" "${OUT_DIR}/"
# Bind-mounted into the ollama container by docker-compose.yml (pulls + warms
# the LLM model on every start).
cp "${HELPER_DIR}/ollama_entrypoint.sh" "${OUT_DIR}/"
chmod +x "${OUT_DIR}"/*.sh

# Ship only the template at the bundle root. The runtime couchdb_config/
# directory is created on target by start_containers.sh / update_image_and_
# _restart.sh, which also seed couchdb_config/local.ini from this template
# on first run. local.ini is stateful on target (hashed admin password,
# UI-driven config edits) — we never overwrite it.
cp "${HELPER_DIR}/couchdb_config/local.ini.template" "${OUT_DIR}/"

echo "${VERSION}" > "${OUT_DIR}/VERSION"

echo ""
echo "Done. Bundle: ${OUT_DIR}/"
ls -lh "${OUT_DIR}"
echo ""
echo "Copy ${OUT_DIR}/ to the target machine, then run:"
echo "  ./update_image_and_restart.sh"
