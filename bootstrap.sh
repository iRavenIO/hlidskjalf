#!/usr/bin/env bash
# Clone the eleven Odin repositories into this folder if they are missing.
set -euo pipefail
cd "$(dirname "$0")"

for repo in odin heimdall huginn saga muninn yggdrasil draupnir odin-js odin-python odin-swift asgard; do
  if [ -d "$repo/.git" ]; then
    echo "$repo: present"
  else
    git clone "git@github.com:iRavenIO/$repo.git" "$repo"
  fi
done
