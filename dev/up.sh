#!/bin/sh
# Starts the development stack, prepares it, and checks it.
set -e
cd "$(dirname "$0")"
docker compose -f compose.yaml up -d rqlite1 rqlite2 rqlite3 keyservice cache nats rustfs clickhouse mailpit
docker compose -f compose.yaml up keyservice-init cache-init rustfs-init
./check.sh
