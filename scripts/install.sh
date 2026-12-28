#!/usr/bin/env bash

set -Eeuo pipefail

swift build -c release
./scripts/build-bundle.sh
rsync -av --delete ./Notif.app/ /Applications/Notif.app/
