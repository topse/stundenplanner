#!/usr/bin/env bash

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

mkdir /tmp/couchdb-test-data

docker run \
  -e COUCHDB_USER=admin \
  -e COUCHDB_PASSWORD=admin \
  -d \
  -p 5984:5984 \
  --mount type=bind,src="$SCRIPT_DIR/couchdb-test-config",dst=/opt/couchdb/etc/local.d/ \
  --mount type=bind,src="/tmp/couchdb-test-data",dst=/opt/couchdb/data \
  couchdb:latest

echo "Waiting for CouchDB to be ready..."
until curl -sf http://admin:admin@localhost:5984/_up > /dev/null 2>&1; do
  sleep 1
done
echo "CouchDB is up."

echo "Creating user 'stundenplanner'..."
curl -sf -X PUT http://admin:admin@localhost:5984/_users/org.couchdb.user:stundenplanner \
  -H "Content-Type: application/json" \
  -d '{"name":"stundenplanner","password":"stundenplanner","roles":[],"type":"user"}' \
  && echo "User created." || echo "User creation failed (may already exist)."
