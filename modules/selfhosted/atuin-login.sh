#!/usr/bin/env bash
# Log this host in to the atuin sync server with the shared account and key.
# usage: atuin-login.sh <username> <password-file> <key-file>
set -euo pipefail

username=$1
ATUIN_PASSWORD=$(<"$2")
ATUIN_ENCRYPTION_KEY=$(<"$3")
export ATUIN_PASSWORD ATUIN_ENCRYPTION_KEY

# A logged-in host returns at once. A login with a new key re-encrypts the
# local records with the shared key before it uploads them.
if ! atuin login --username "$username"; then
  # The account does not exist yet. `register` keeps the key this host already
  # has, so log in again to install the shared key before the first upload.
  atuin register --username "$username" --email "$username@$(hostname)"
  atuin logout
  atuin login --username "$username"
fi

# The shell syncs again later, so a failed first sync is not an error.
atuin sync || echo "atuin-login: the first sync failed, the shell retries it" >&2
