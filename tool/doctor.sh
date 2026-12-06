#!/usr/bin/env bash
# Usage: tool/doctor.sh <app>:<dir>...   (make doctor passes every app)
set -uo pipefail
cd "$(dirname "$0")/.."
bad=0
ok() { printf '  ok    %s\n' "$*"; }
no() { printf '  FAIL  %s\n' "$*"; bad=1; }
warn() { printf '  warn  %s\n' "$*"; }

echo "tools"
for t in flutter adb java keytool jq openssl curl python3 git; do
	command -v "$t" >/dev/null && ok "$t" || no "$t not on PATH"
done
command -v gh >/dev/null && ok gh || warn "gh not on PATH: releases cannot publish to GitHub"
python3 -c 'import yaml' 2>/dev/null && ok "python3 yaml" || no "python3 yaml missing (apt install python3-yaml)"
[[ -z "${ANDROID_SDK_HOME:-}" ]] || warn "ANDROID_SDK_HOME is set; make unexports it, Android Studio will not"

echo "repos"
missing=$(git submodule status --recursive 2>/dev/null | awk '/^-/ { print $2 }')
[[ -z "$missing" ]] && ok "every submodule is checked out" ||
	no "not checked out: $(echo $missing) (git submodule update --init --recursive)"

echo "apps"
wrapper=$(grep distributionUrl android/gradle-wrapper.properties)
for entry in "$@"; do
	name="${entry%%:*}" dir="${entry#*:}"
	if props=$(tool/signing.sh "$name" "$dir" 2>/dev/null); then ok "$name signs with $props"; else warn "$name has no release key: debug-signed"; fi
	[[ -d "$dir/android" ]] || continue
	cmp -s android/app-settings.gradle.kts "$dir/android/settings.gradle.kts" &&
		ok "$name uses flauk's Android config" || no "$name android/settings.gradle.kts differs from flauk's (make gradle-sync)"
	[[ "$(grep distributionUrl "$dir/android/gradle/wrapper/gradle-wrapper.properties")" == "$wrapper" ]] &&
		ok "$name Gradle wrapper matches" || no "$name Gradle wrapper differs (make gradle-sync)"
	[[ ! -f "$dir/android/key.properties" ]] || warn "$name has its own android/key.properties, it wins over signing/"
done
exit $bad
