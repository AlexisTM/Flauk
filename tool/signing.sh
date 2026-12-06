#!/usr/bin/env bash
# Usage: tool/signing.sh <project> <project-dir>
# Prints the signing properties file a release of <project> uses; fails if there is none.
# Same order as android/build-logic: $FLAUK_SIGNING, android/key.properties,
# signing/<project>.properties, signing/default.properties.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
name="${1:?usage: tool/signing.sh <project> <dir>}" dir="${2:?usage: tool/signing.sh <project> <dir>}"
for f in "${FLAUK_SIGNING:-}" "$dir/android/key.properties" "$root/signing/$name.properties" "$root/signing/default.properties"; do
	[[ -n "$f" && -f "$f" ]] && { echo "$f"; exit 0; }
done
echo "signing: no key for $name (make keystore, or make $name-keystore); Play rejects the debug key" >&2
exit 1
