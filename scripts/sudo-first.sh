#!/usr/bin/env bash
# Ask for the sudo password now, then run the command. The approval stays alive
# while the command runs, so a later privileged step does not stop to ask.
# usage: sudo-first.sh COMMAND [ARG]...
set -euo pipefail

sudo -v
while sleep 60; do sudo -n -v; done 2>/dev/null &
keepalive=$!
trap 'kill "$keepalive"' EXIT

"$@"
