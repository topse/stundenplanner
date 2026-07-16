#!/usr/bin/env bash
set -euo pipefail

# Warns if couchdb_config/local.ini on target drifts from the bundled
# local.ini.template. Compares every "[section] key = value" pair in the
# template against the deployed file, skipping comments, blank lines, and
# the [admins] section (which legitimately differs — template carries the
# initial plain-text password, target carries the PBKDF2 hash CouchDB
# writes after first start).
#
# Non-blocking: exits 0 even on drift. The caller decides whether to abort.
# Returns nothing on success, a multi-line warning on stdout otherwise.

cd "$(dirname "$0")"

TEMPLATE="local.ini.template"
ACTUAL="couchdb_config/local.ini"

if [[ ! -f "$TEMPLATE" ]]; then
  echo "WARN: $TEMPLATE not found — skipping local.ini consistency check" >&2
  exit 0
fi

if [[ ! -f "$ACTUAL" ]]; then
  # First-deploy case: caller will seed local.ini from the template. Nothing
  # to compare yet.
  exit 0
fi

# Parse an ini file into tab-separated "section<TAB>key<TAB>value" rows,
# skipping comments, blank lines, and the [admins] section. Trims surrounding
# whitespace on key and value.
parse_ini() {
  awk '
    /^[[:space:]]*$/      { next }
    /^[[:space:]]*[#;]/   { next }
    /^[[:space:]]*\[.*\]/ {
      sec = $0
      sub(/^[[:space:]]*\[/, "", sec)
      sub(/\][[:space:]]*$/, "", sec)
      next
    }
    /=/ {
      key = $0; sub(/=.*$/, "", key)
      val = $0; sub(/^[^=]*=/, "", val)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", key)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", val)
      if (sec == "admins") next
      print sec "\t" key "\t" val
    }
  ' "$1"
}

tmp_t=$(mktemp)
tmp_a=$(mktemp)
trap 'rm -f "$tmp_t" "$tmp_a"' EXIT

parse_ini "$TEMPLATE" | LC_ALL=C sort -u > "$tmp_t"
parse_ini "$ACTUAL"   | LC_ALL=C sort -u > "$tmp_a"

# Template entries that are NOT present-identically in the deployed file.
drift=$(LC_ALL=C comm -23 "$tmp_t" "$tmp_a" || true)

if [[ -n "$drift" ]]; then
  echo ""
  echo "WARN: couchdb_config/local.ini drifts from local.ini.template."
  echo "      The bundled template has values that aren't present (or have"
  echo "      changed) in the deployed local.ini. [admins] is ignored."
  echo ""
  echo "      Missing or changed (template -> deployed):"
  while IFS=$'\t' read -r sec key val; do
    deployed=$(awk -v s="$sec" -v k="$key" '
      /^[[:space:]]*\[.*\]/ {
        cur = $0
        sub(/^[[:space:]]*\[/, "", cur); sub(/\][[:space:]]*$/, "", cur)
        next
      }
      cur == s && /=/ {
        key = $0; sub(/=.*$/, "", key)
        val = $0; sub(/^[^=]*=/, "", val)
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", key)
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", val)
        if (key == k) { print val; exit }
      }
    ' "$ACTUAL")
    if [[ -z "$deployed" ]]; then
      echo "        [$sec] $key  (template: $val ; not set in deployed)"
    else
      echo "        [$sec] $key  (template: $val ; deployed: $deployed)"
    fi
  done <<<"$drift"
  echo ""
  echo "      To merge the template values into the deployed local.ini:"
  echo "        sudo ./update_local_ini.sh"
  echo "      (sudo is needed because local.ini is owned by the couchdb"
  echo "       container UID after first start. [admins] is preserved.)"
  echo ""
fi

exit 0
