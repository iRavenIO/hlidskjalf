#!/bin/sh
# Stops the development stack. With -v the data is deleted too.
cd "$(dirname "$0")"
docker compose -f compose.yaml down "$@"
