# flauk

One build, signing, test and release setup for every Flutter app and library in `repos/`.
Each repo stays its own git repo, as a submodule. flauk holds what they share: the Makefile,
the Android Gradle config, the upload key and the release and Play scripts.

| Project | Kind | Repo |
|---|---|---|
| `doctale` | app: Android, web | `repos/doctale` |
| `murmur` | app: Android, Linux | `repos/murmur`, with the `lan_audio` library |
| `musiccella` | app: Android, Linux | `repos/musiccella`, with 8 libraries |
| `tincan` | app: Android, Linux | `repos/tincan`, with its Go transport `tailcat` as its own submodule |

None of this is configured anywhere: `make list` shows what is found right now.

## Set up a machine

Needs Flutter, the Android SDK and NDK, `java` 17+, `adb`, `jq`, `openssl`, `curl`, `git`,
`python3` with `python3-yaml`, and `gh` for GitHub releases. tincan also needs Go.

```sh
git clone --recurse-submodules <flauk-url> flauk && cd flauk
make doctor    # tools, submodules checked out, signing, Gradle drift
make deps      # link local libraries, then pub get in every project
```

After a plain clone, `git submodule update --init --recursive` fills `repos/`.

Signing: put the upload key's properties in `signing/default.properties` (gitignored):

```properties
storeFile=/home/you/keys/tincan-upload.keystore
keyAlias=upload
storePassword=...
keyPassword=...
```

or create a new key with `make keystore`. Back the key and its password up: Play needs that
key for every update.

Completion: bash completes every target as is. For zsh, add to `~/.zshrc`:

```sh
source <flauk>/tool/completion.zsh
```

## Everyday use

Targets are `<project>-<action>`. `make <project>` lists one project's targets, `make help`
the global ones.

```sh
make musiccella-run          # debug run on the connected device or the desktop
make musiccella-check        # analyze and test it, and every flauk library it uses
make musiccella-run-linux    # Linux release build, then run it
make murmur-run-arm64        # release APK for one ABI, adb install, launch
make doctale-install         # release APK on every connected device, keeping data
make tincan-run-aab          # the Play bundle, installed the way Play would (bundletool)
make check                   # every project; make -k check keeps going past a failure
```

`ADB_SERIAL=<serial>` (default `$ANDROID_SERIAL`) picks the device. `BUILD_NAME` and
`BUILD_NUMBER` pass through to every build.

| Target | What |
|---|---|
| `<p>-deps`, `-analyze`, `-test`, `-check`, `-clean` | Every project, libraries included |
| `<app>-run` | `flutter run`, debug |
| `<app>-apk`, `-apks`, `-apk-{arm,arm64,x64}`, `-aab` | Release builds: universal, split per ABI, one ABI, Play bundle |
| `<app>-run-apk`, `-run-{arm,arm64,x64}`, `-run-aab`, `-install` | Install a release build and launch it |
| `<app>-linux`, `-run-linux`, `-web` | Desktop and web release builds |
| `<app>-test-android`, `-test-device` | Robolectric tests; `integration_test` on a device |
| `<app>-store` | Play Store images |
| `<app>-version` | The version in its pubspec |
| `<app>-release`, `-publish`, `-keystore` | See below |
| `list`, `link`, `deps`, `analyze`, `test`, `check`, `clean`, `doctor`, `gradle-sync`, `keystore` | The whole checkout |

Each repo is a normal git repo: commit, branch and push inside `repos/<repo>`, then commit
the new submodule commit in flauk when you want to pin it.

## Libraries across repos

An app depends on a flauk library as it would without flauk, for instance
`lan_audio: {git: {url: git@github.com:AlexisTM/murmur.git, path: packages/lan_audio}}`.
`make link`, run by `make deps` and before every Android build, writes a gitignored
`pubspec_overrides.yaml` that points it at the local checkout, so edits show up at once.
Workspace members get it at their workspace root. Each app keeps its own `pubspec.lock`, and
`<app>-check` checks the libraries it uses too.

## Release

From a clean `main` in the app's repo:

```sh
make murmur-release VERSION=1.2.0 DRY_RUN=1    # check, build, print the notes; changes nothing
make murmur-release VERSION=1.2.0
```

It runs `<app>-check`, builds the app's release artifacts into
`<app dir>/build/release/v<version>/` with `SHA256SUMS`, then bumps `version:` in its pubspec
(build number + 1), prepends its `CHANGELOG.md`, commits and tags `v<version>` in its repo,
pushes and makes a GitHub release. A failure before the commit leaves the repo as it was; a
failed push rolls the commit and tag back. `BUILD_NUMBER=n` forces the version code;
`PLAY_KEY=<key.json>` takes the one after Play's highest.

## Publish to Google Play

```sh
make tincan-publish PLAY_KEY=~/keys/play.json [TRACK=internal|alpha|beta|production] [PLAY_STATUS=draft]
```

Takes the next version code from Play, builds the bundle with it, uploads it to the track and
commits the edit. A failure stops before the commit, so Play is left unchanged.

Once per Play account: in Google Cloud, enable the Google Play Android Developer API, create a
service account and download its JSON key (keep it out of every repo). In Play Console, Users
and permissions, invite its email with release rights for the app. Play takes API uploads
only once an app has a first bundle uploaded by hand.

## Add a project

```sh
git submodule add git@github.com:you/thing.git repos/thing
make thing          # found and listed: no Makefile change
make gradle-sync    # Android apps: flauk's settings.gradle.kts and Gradle wrapper
make doctor
```

A project is any `pubspec.yaml` under the checkout (5 levels deep, skipping build, platform
and `example/` folders), named by its pubspec `name`. It is an app when it has `lib/main.dart`
and a platform folder, else a library. Its platforms come from `android/app`,
`linux/CMakeLists.txt` and `web/index.html`.

For an Android app, also strip from its `android/app/build.gradle.kts` what flauk sets:
`signingConfigs`, the release `signingConfig`, the `compileOptions` source and target, the
`kotlin { jvmTarget }` block. The repo then builds inside a flauk checkout only.

To rename a project, change `name:` in its pubspec and its `package:` imports; its targets
follow.

### flauk.mk

A project can add a `flauk.mk` next to its `pubspec.yaml` for its own settings and targets.
It never names its project: the Makefile replaces `$(this)` with the project name before
reading it, so it survives renames. Recipes run from the flauk root; `$($(this).dir)` is the
project folder.

| Variable | Default | |
|---|---|---|
| `$(this).title` | Capitalized name | Release titles and artifact names |
| `$(this).abis` | `arm arm64 x64` | ABIs of `-apk`, `-apks`, `-aab` and the release |
| `$(this).release` | `aab` | Release artifacts: `aab apk apks linux` |
| `$(this).prebuild` | | Run in the project before every Android build |
| `$(this).store` | `screens_test.dart` + `make_listing.py` when present | `-store` command, run in the project |
| `$(this).github` | `1` | Release pushes and makes a GitHub release; `0` only commits and tags |
| `$(this).tag` | `v` | Tag prefix |
| `$(this).notes` | the project's folder | Paths, relative to its repo, whose commits make the release notes |
| `$(this).targets` | | Extra targets to list under `make <project>` |

Examples: `repos/murmur/apps/murmur/flauk.mk` (ABIs, Linux install), `repos/tincan/flauk.mk`
(Go prebuild), `repos/doctale/flauk.mk` (extra targets).

## Android build config

| Path | What |
|---|---|
| `android/build-logic/` | Gradle settings plugin `flauk.android`: AGP and Kotlin plugin versions, signing, Java 17, release ABI filtering |
| `android/app-settings.gradle.kts` | Every app's `android/settings.gradle.kts` |
| `android/gradle-wrapper.properties` | The Gradle version |

To move every app to new versions, edit those (AGP and Kotlin in
`android/build-logic/build.gradle.kts`), then `make gradle-sync`. `make doctor` reports any
app that drifted. Android Studio opens an app's `android/` folder as usual: its settings find
flauk by walking up.

## Signing

Release builds, `-run-aab` and `-release` take the first of:

1. `$FLAUK_SIGNING`
2. the app's `android/key.properties`
3. `signing/<project>.properties`
4. `signing/default.properties`

Without one, release builds use the debug key (fine for adb) and `-release` refuses.
`make <app>-keystore` creates a key for one app only (in `~/keys`, or `KEYS=<dir>`).

## Troubleshooting

- Run `make doctor` first: missing tools, empty submodules, signing, drift.
- "flauk not found above ...": the app was built outside a flauk checkout.
- "release is signed with the debug key": no signing properties found, see Signing.
- AGP rejects `ANDROID_SDK_HOME`: make unexports it; outside make, unset it and set
  `ANDROID_USER_HOME`.
- A sibling repo's library is not picked up: `make link`, then `make <p>-deps`.

## Layout

| Path | What |
|---|---|
| `Makefile` | Generates every target from what `tool/flauk.py` finds |
| `tool/flauk.py` | Project discovery (`mk`, `list`) and library linking (`link`) |
| `tool/release.sh`, `tool/play.sh` | Release and Play upload |
| `tool/signing.sh`, `tool/keystore.sh`, `tool/run_aab.sh`, `tool/doctor.sh` | Helpers behind the targets |
| `tool/completion.zsh` | zsh completion of generated targets |
| `signing/` | Upload key properties, gitignored |
| `repos/` | The submodules |
