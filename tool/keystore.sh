#!/usr/bin/env bash
# Usage: tool/keystore.sh [project]
# Creates an upload key in $KEYS (default ~/keys) and its signing/<project|default>.properties.
# PKCS12 keystores use one password for the store and the key.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
name="${1:-}"
keys="${KEYS:-$HOME/keys}"
ks="$keys/${name:-flauk}-upload.keystore"
props="$root/signing/${name:-default}.properties"
[[ ! -e "$ks" ]] || { echo "$ks already exists" >&2; exit 1; }
[[ ! -e "$props" ]] || { echo "$props already exists" >&2; exit 1; }
read -rsp "New keystore password (keep it in your password manager): " pw; echo
read -rsp "Again: " pw2; echo
[[ "$pw" == "$pw2" && ${#pw} -ge 6 ]] || { echo "passwords differ or are shorter than 6" >&2; exit 1; }
mkdir -p "$keys" "$root/signing"
export pw
keytool -genkeypair -v -keystore "$ks" -storetype PKCS12 -alias upload \
	-keyalg RSA -keysize 4096 -validity 10000 -storepass:env pw -dname "CN=Aukmind, O=Aukmind"
(umask 077; printf 'storeFile=%s\nkeyAlias=upload\nstorePassword=%s\nkeyPassword=%s\n' "$ks" "$pw" "$pw" > "$props")
echo "Back up $ks and its password: Play needs this key for every update."
