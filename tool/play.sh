#!/usr/bin/env bash
# Usage: tool/play.sh version-code <package>
#          prints the highest version code Play has for <package> (0 if none)
#        tool/play.sh publish <package> <aab> <build command...>
#          runs <build command> with BUILD_NUMBER set to that code + 1, uploads <aab>
#          to $TRACK (internal) as $PLAY_STATUS (completed) and commits the edit
# PLAY_KEY is the service account's JSON key. Needs curl, jq and openssl.
set -euo pipefail
die() { echo "play: $*" >&2; exit 1; }
[[ -n "${PLAY_KEY:-}" ]] || die "set PLAY_KEY to the service account's JSON key"
key="${PLAY_KEY/#\~/$HOME}"
[[ -f "$key" ]] || die "$key not found"

b64url() { openssl base64 -e -A | tr '+/' '-_' | tr -d '='; }
token() {
	local now header claim pem jwt
	now=$(date +%s)
	header=$(printf '{"alg":"RS256","typ":"JWT"}' | b64url)
	claim=$(jq -cj --argjson now "$now" '{iss: .client_email, scope: "https://www.googleapis.com/auth/androidpublisher",
		aud: "https://oauth2.googleapis.com/token", iat: $now, exp: ($now + 3600)}' "$key" | b64url)
	pem=$(jq -er .private_key "$key")
	jwt="$header.$claim.$(printf '%s' "$header.$claim" | openssl dgst -sha256 -sign <(printf '%s\n' "$pem") | b64url)"
	curl -fsS --data-urlencode grant_type=urn:ietf:params:oauth:grant-type:jwt-bearer \
		--data-urlencode "assertion=$jwt" https://oauth2.googleapis.com/token | jq -er .access_token
}

cmd="${1:-}" package="${2:-}"
[[ -n "$package" ]] || die "usage: tool/play.sh version-code|publish <package> ..."
api="https://androidpublisher.googleapis.com/androidpublisher/v3/applications/$package"
h="Authorization: Bearer $(token)"
edit=$(curl -fsS -X POST -H "$h" "$api/edits" | jq -er .id)
committed=
# An edit left open blocks nothing, but deleting it keeps the console tidy.
trap '[[ -n "$committed" ]] || curl -fsS -o /dev/null -X DELETE -H "$h" "$api/edits/$edit" || true' EXIT
last=$(curl -fsS -H "$h" "$api/edits/$edit/bundles" | jq -e '[.bundles[]?.versionCode] | max // 0')

case "$cmd" in
version-code)
	echo "$last"
	;;
publish)
	aab="${3:?usage: tool/play.sh publish <package> <aab> <build command...>}"
	shift 3
	(($#)) || die "no build command"
	next=$((last + 1)) track="${TRACK:-internal}" status="${PLAY_STATUS:-completed}"
	echo "$package: version code $next to $track ($status)"
	BUILD_NUMBER=$next "$@"
	curl -fsS -o /dev/null -X POST -H "$h" -H "Content-Type: application/octet-stream" --data-binary "@$aab" \
		"https://androidpublisher.googleapis.com/upload/androidpublisher/v3/applications/$package/edits/$edit/bundles?uploadType=media"
	curl -fsS -o /dev/null -X PUT -H "$h" -H "Content-Type: application/json" \
		-d "{\"releases\":[{\"versionCodes\":[\"$next\"],\"status\":\"$status\"}]}" "$api/edits/$edit/tracks/$track"
	curl -fsS -o /dev/null -X POST -H "$h" "$api/edits/$edit:commit"
	committed=1
	echo "$package: committed version code $next"
	;;
*) die "unknown command $cmd" ;;
esac
