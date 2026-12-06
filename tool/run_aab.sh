#!/usr/bin/env bash
# Usage: tool/run_aab.sh <project> <project-dir> <package> <bundletool.jar> [serial]
# Installs the release bundle on a device the way Play would, signed like Gradle signs it.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
name="$1" dir="$2" package="$3" bundletool="$4" serial="${5:-}"
aab="$dir/build/app/outputs/bundle/release/app-release.aab"
apks="${aab%.aab}.apks"
ks=()
if props=$("$root/tool/signing.sh" "$name" "$dir" 2>/dev/null); then
	p() { sed -n "s/^[[:space:]]*$1[[:space:]]*[=:][[:space:]]*//p" "$props" | tr -d '\r'; }
	store=$(p storeFile); [[ "$store" == /* ]] || store="$(dirname "$props")/$store"
	ks=(--ks="$store" --ks-key-alias="$(p keyAlias)" --ks-pass="pass:$(p storePassword)" --key-pass="pass:$(p keyPassword)")
fi
device=(${serial:+--device-id="$serial"})
java -jar "$bundletool" build-apks --overwrite --connected-device "${device[@]}" "${ks[@]}" --bundle="$aab" --output="$apks"
java -jar "$bundletool" install-apks "${device[@]}" --apks="$apks"
adb ${serial:+-s "$serial"} shell am start -n "$package/.MainActivity"
