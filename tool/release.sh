#!/usr/bin/env bash
# Usage: make <project>-release VERSION=x.y.z [DRY_RUN=1] [PLAY_KEY=<key.json> | BUILD_NUMBER=n]
#
# Builds the artifacts in $ARTIFACTS first, so a broken build never leaves a tag, then
# bumps pubspec, prepends CHANGELOG.md, commits and tags in the project's repo and,
# with GITHUB=1, pushes and publishes a GitHub release. The Makefile sets the environment.
set -euo pipefail
die() { echo "release: $*" >&2; exit 1; }
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

version="${VERSION:-}" dry="${DRY_RUN:-}"
: "${NAME:?}" "${DIR:?}" "${REPO:?}" "${TITLE:?}" "${ARTIFACTS:?}" "${TAG_PREFIX:?}"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "usage: make $NAME-release VERSION=x.y.z"
tag="$TAG_PREFIX$version"
slug="${TITLE,,}"
git=(git -C "$REPO")

[[ "$("${git[@]}" branch --show-current)" == main ]] || die "$REPO is not on main"
[[ -z "$("${git[@]}" status --porcelain --untracked-files=no)" ]] || die "$REPO has uncommitted changes"
if [[ -z "$dry" && "${GITHUB:-}" == 1 ]]; then
	"${git[@]}" fetch -q --tags origin main
	[[ "$("${git[@]}" rev-parse HEAD)" == "$("${git[@]}" rev-parse origin/main)" ]] || die "main is not in sync with origin/main"
	[[ -z "$("${git[@]}" ls-remote --tags origin "refs/tags/$tag")" ]] || die "tag $tag already exists on origin"
	command -v gh >/dev/null || die "gh not installed"
fi
! "${git[@]}" rev-parse -q --verify "refs/tags/$tag" >/dev/null || die "tag $tag already exists"
tool/signing.sh "$NAME" "$DIR" >/dev/null

# Play keeps every version code ever uploaded, including ones pubspec never saw.
build_number=$(($(sed -n 's/^version: .*+\([0-9]*\)$/\1/p' "$DIR/pubspec.yaml") + 1))
if [[ -n "${PLAY_KEY:-}" ]]; then
	played=$(tool/play.sh version-code "$PACKAGE") || die "could not read version codes from Play"
	((played < build_number)) || build_number=$((played + 1))
fi
build_number="${BUILD_NUMBER:-$build_number}"
[[ "$build_number" =~ ^[1-9][0-9]*$ ]] || die "BUILD_NUMBER must be a positive integer"

prev=$("${git[@]}" describe --tags --abbrev=0 --match "$TAG_PREFIX[0-9]*.[0-9]*.[0-9]*" 2>/dev/null || true)
read -ra paths <<<"${NOTES:-.}"
if [[ -n "$prev" ]]; then
	notes=$("${git[@]}" log --no-merges --pretty='- %s (%h)' "$prev"..HEAD -- "${paths[@]}" | grep -v '^- Release ' || true)
	[[ -n "$notes" ]] || notes="- No changes since $prev"
else
	notes="- First release"
fi

make "$NAME-check"
build=(BUILD_NAME="$version" BUILD_NUMBER="$build_number")
out="$DIR/build/release/$tag"
rm -rf "$out" && mkdir -p "$out"
outputs="$DIR/build/app/outputs"
for artifact in $ARTIFACTS; do
	case "$artifact" in
	aab)
		make "$NAME-aab" "${build[@]}"
		cp "$outputs/bundle/release/app-release.aab" "$out/$slug-$version-android.aab"
		;;
	apk)
		make "$NAME-apk" "${build[@]}"
		cp "$outputs/flutter-apk/app-release.apk" "$out/$slug-$version-android.apk"
		;;
	apks)
		make "$NAME-apks" "${build[@]}"
		# Only this app's ABIs: the folder can hold splits from earlier builds.
		for abi in ${ABIS:?}; do
			cp "$outputs/flutter-apk/app-$abi-release.apk" "$out/$slug-$version-android-$abi.apk"
		done
		;;
	linux)
		make "$NAME-linux" "${build[@]}"
		case "$(uname -m)" in aarch64 | arm64) arch=arm64 ;; *) arch=x64 ;; esac
		tar -C "$DIR/build/linux/$arch/release" -czf "$out/$slug-$version-linux-$arch.tar.gz" \
			--transform "s,^bundle,$slug-$version," bundle
		;;
	*) die "unknown artifact $artifact (aab apk apks linux)" ;;
	esac
done
(cd "$out" && sha256sum -- * >SHA256SUMS)

section="## $version ($(date +%Y-%m-%d))"$'\n\n'"$notes"
if [[ -n "$dry" ]]; then
	printf '%s\n\nVersion code %s. Artifacts in %s:\n' "$section" "$build_number" "$out"
	ls -l "$out"
	exit 0
fi

changelog="$DIR/CHANGELOG.md"
{
	echo "# Changelog"; echo; echo "$section"; echo
	if [[ -f "$changelog" ]]; then tail -n +3 "$changelog"; fi
} >"$changelog.new"
mv "$changelog.new" "$changelog"
sed -i "s/^version: .*/version: $version+$build_number/" "$DIR/pubspec.yaml"

"${git[@]}" add "$(realpath --relative-to="$REPO" "$DIR/pubspec.yaml")" "$(realpath --relative-to="$REPO" "$changelog")"
"${git[@]}" commit -qm "Release $TITLE $version"
"${git[@]}" tag -a "$tag" -m "$TITLE $version"
if [[ "${GITHUB:-}" != 1 ]]; then
	echo "Tagged $tag in $REPO (not pushed). Artifacts in $out, version code $build_number."
	echo "Upload the bundle to Play Console, or: make $NAME-publish PLAY_KEY=<key.json>"
	exit 0
fi
if ! "${git[@]}" push --atomic origin main "$tag"; then
	"${git[@]}" tag -d "$tag"
	"${git[@]}" reset -q --keep HEAD~1
	die "push failed; release commit and tag rolled back"
fi
notes_file="$out-notes.md"
printf '%s\n' "$notes" >"$notes_file"
(cd "$REPO" && gh release create "$tag" --title "$TITLE $version" --notes-file "$root/$notes_file" "$root/$out"/*) ||
	die "tag $tag is pushed but the GitHub release failed; retry in $REPO with:
  gh release create $tag --title '$TITLE $version' --notes-file $root/$notes_file $root/$out/*"
echo "Released $TITLE $version (version code $build_number). Bundle: $out, or: make $NAME-publish PLAY_KEY=<key.json>"
