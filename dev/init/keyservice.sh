#!/bin/sh
# Development only. Waits for the key service, turns on transit and makes one key per product and purpose.
set -e
n=0
until bao status >/dev/null 2>&1; do
  n=$((n + 1))
  if [ "$n" -gt 60 ]; then echo "key service did not answer"; exit 1; fi
  sleep 1
done
if ! bao secrets list | grep -q '^transit/'; then bao secrets enable transit; fi
for key in odin-odin-settings odin-heimdall-settings odin-huginn-settings odin-saga-settings odin-muninn-settings odin-heimdall-secrets odin-heimdall-signing odin-huginn-providers odin-muninn-spaces odin-mail-address
do
  if ! bao read "transit/keys/$key" >/dev/null 2>&1; then bao write -f "transit/keys/$key" >/dev/null; fi
done
echo "transit keys ready"
