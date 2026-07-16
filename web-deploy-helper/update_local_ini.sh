#!/usr/bin/env bash
set -euo pipefail

# Merges every "[section] key = value" pair from local.ini.template into the
# deployed couchdb_config/local.ini, preserving the [admins] section (so the
# PBKDF2 password hash CouchDB wrote on first start stays intact) and every
# admin-edited entry that isn't in the template.
#
# Why a dedicated script (run with sudo): after the couchdb container starts,
# local.ini is owned by the container's UID (5984) on the host, so editing
# requires root. start_containers.sh / update_image_and_restart.sh therefore
# only *check* for drift (read-only) and tell the operator to run this script.
#
# Usage on target (from bundle dir):
#   sudo ./update_local_ini.sh

cd "$(dirname "$0")"

TEMPLATE="local.ini.template"
ACTUAL="couchdb_config/local.ini"

if [[ ! -f "$TEMPLATE" ]]; then
  echo "ERROR: $TEMPLATE not found" >&2
  exit 1
fi
if [[ ! -f "$ACTUAL" ]]; then
  echo "ERROR: $ACTUAL not found — run ./start_containers.sh first to seed it" >&2
  exit 1
fi

if [[ ! -w "$ACTUAL" ]] && [[ $EUID -ne 0 ]]; then
  echo "ERROR: $ACTUAL is not writable by the current user." >&2
  echo "       It is typically owned by UID 5984 (couchdb) after first start." >&2
  echo "       Re-run with: sudo $0" >&2
  exit 1
fi

# Emit "section<TAB>key<TAB>value" rows, skipping comments / blank lines / [admins].
parse_template() {
  awk '
    /^[[:space:]]*$/      { next }
    /^[[:space:]]*[#;]/   { next }
    /^[[:space:]]*\[.*\]/ {
      sec = $0
      sub(/^[[:space:]]*\[/, "", sec); sub(/\][[:space:]]*$/, "", sec)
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

# Backup once before any modifications.
BACKUP="${ACTUAL}.bak.$(date +%Y%m%d-%H%M%S)"
cp -a "$ACTUAL" "$BACKUP"

changed=0
while IFS=$'\t' read -r sec key val; do
  tmp=$(mktemp)
  # Idempotent merge: replace the key inside the target section if present
  # with a different value; otherwise append it at the section's end; if the
  # section doesn't exist at all, append section + key at EOF.
  awk -v want_sec="$sec" -v want_key="$key" -v want_val="$val" '
    BEGIN { cur=""; done=0 }
    /^[[:space:]]*\[.*\]/ {
      if (cur == want_sec && !done) {
        print want_key " = " want_val
        done = 1
      }
      cur = $0
      sub(/^[[:space:]]*\[/, "", cur); sub(/\][[:space:]]*$/, "", cur)
      print
      next
    }
    {
      if (cur == want_sec && !done && match($0, /^[[:space:]]*[^#;[:space:]][^=]*=/)) {
        k = $0; sub(/=.*$/, "", k); gsub(/^[[:space:]]+|[[:space:]]+$/, "", k)
        if (k == want_key) {
          v = $0; sub(/^[^=]*=/, "", v); gsub(/^[[:space:]]+|[[:space:]]+$/, "", v)
          if (v == want_val) { print } else { print want_key " = " want_val }
          done = 1
          next
        }
      }
      print
    }
    END {
      if (!done) {
        if (cur == want_sec) {
          print want_key " = " want_val
        } else {
          print ""
          print "[" want_sec "]"
          print want_key " = " want_val
        }
      }
    }
  ' "$ACTUAL" > "$tmp"

  if ! cmp -s "$tmp" "$ACTUAL"; then
    # Truncate-in-place so the file keeps its existing inode / owner.
    cat "$tmp" > "$ACTUAL"
    changed=$((changed + 1))
    echo "  set [$sec] $key = $val"
  fi
  rm -f "$tmp"
done < <(parse_template "$TEMPLATE")

if [[ "$changed" -eq 0 ]]; then
  echo "Nothing to update — local.ini already matches the template."
  rm -f "$BACKUP"
else
  echo ""
  echo "Updated $changed entr$([[ $changed -eq 1 ]] && echo 'y' || echo 'ies')."
  echo "Backup: $BACKUP"
  echo "Restart the db container to pick up the changes:"
  echo "  docker compose restart db"
fi
