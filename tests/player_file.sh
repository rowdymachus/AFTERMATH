#!/usr/bin/env bash
# Path of a test player's save file: tests/player_file.sh <world dir> [name]
# The test client's key is derived from its name (net_client_cli.gd), and the server names
# the file after a hash of the key (SplitSaveStore.id_from_key).
key=$(printf 'nettest:%s' "${2:-rowdy}" | sha256sum | cut -c1-32)
echo "$1/player_k$(printf 'aftermath-player:%s' "$key" | sha256sum | cut -c1-32).json"
