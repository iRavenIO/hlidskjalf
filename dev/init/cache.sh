#!/bin/sh
# Development only. Gives the one cache node every slot of the cluster.
set -e
n=0
until valkey-cli -h cache ping >/dev/null 2>&1; do
  n=$((n + 1))
  if [ "$n" -gt 60 ]; then echo "cache did not answer"; exit 1; fi
  sleep 1
done
if valkey-cli -h cache cluster info | grep -q 'cluster_slots_assigned:16384'; then
  echo "slots already assigned"
else
  valkey-cli -h cache cluster addslotsrange 0 16383
fi
n=0
until valkey-cli -h cache cluster info | grep -q 'cluster_state:ok'; do
  n=$((n + 1))
  if [ "$n" -gt 30 ]; then echo "cluster state is not ok"; exit 1; fi
  sleep 1
done
echo "cache cluster ready"
