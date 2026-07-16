#!/usr/bin/env bash

CONTAINERS=$(docker ps -q --filter "ancestor=couchdb")

if [[ -z "$CONTAINERS" ]]; then
    echo "No CouchDB containers running."
else
    echo "Stopping and removing CouchDB containers:"
    docker ps --filter "ancestor=couchdb"
    docker rm -f $CONTAINERS
fi

docker container prune
docker volume prune
sudo rm -Rf /tmp/couchdb-test-data

