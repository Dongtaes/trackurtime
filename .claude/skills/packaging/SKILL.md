---
name: packaging
description: Build, package and release TrackUrTime — the Linux deb, rpm and AppImage builds, the Android APK and its signing keys, the load-bearing rpm spec globals, reproducibility rules, and the three-job tagged-release workflow. Use when packaging, verifying artifacts, signing an APK, bumping the version, or cutting a release.
---

# Packaging and releases


```bash
mkdir -p build/native_assets/linux && flutter build linux --release
./tool/package_deb.sh          # dist/trackurtime_0.1.0_amd64.deb
./tool/package_rpm.sh          # dist/trackurtime-0.1.0-1.x86_64.rpm
./tool/package_appimage.sh     # dist/TrackUrTime-0.1.0-x86_64.AppImage
./tool/verify_packages.sh      # extracts all three and asserts the layout
```

`rpmbuild` is required for the RPM (`sudo dnf install rpm-build`, or
`apt-get install rpm` on Debian/Ubuntu), and `appstreamcli` is required for
all three.

The deb and the rpm install exactly the same tree, and it is built once by
`tool/lib/stage_tree.sh`: `/opt/trackurtime` with a symlink at
`/usr/bin/trackurtime`, because the Flutter bundle requires its `data/` and
`lib/` directories to sit beside the binary and so cannot be split across
`/usr/bin` and `/usr/lib`. Two packagers each laying out their own copy of
that tree is how the two formats silently come to install different files.
The AppImage cannot share it — the format puts the bundle under `usr/bin`
beside an `AppRun`, with the desktop file and icon at the AppDir root — so it
shares only the asset renderers, and `verify_packages.sh` asserts the AppDir
layout rather than the native one.

`package_deb.sh` uses `ar` and `tar` rather than `dpkg-deb`, because a `.deb`
*is* an ar archive of three members in a fixed order, and requiring `dpkg`
would mean the Debian package could only be built on a Debian machine — this
is developed on Fedora, which has no `dpkg`. `package_rpm.sh` does shell out
to `rpmbuild`, because an RPM is a custom binary header plus a cpio payload
rather than three files in an archive.

**The rpm resolves its dependencies by soname, not by distribution package
name.** `libgtk-3.so.0` means the same thing on Fedora and on openSUSE, while
`libgtk-3-0` is a Debian name that resolves nowhere else — and that is the
whole reason an rpm built on the Ubuntu runner installs on Fedora. Four
things in the generated spec are load-bearing, and all four were found by
building and installing the package rather than by reading documentation:

- **`libXss.so.1` and `libX11.so.6` are declared by hand.** The X11 idle
  monitor `dlopen`s them, so they appear in no `NEEDED` entry and the
  automatic dependency generator cannot see them. Without those two lines the
  package installs cleanly and idle detection silently does nothing.
- **`%global __requires_exclude` drops `libjvm.so`**, which `libdartjni.so`
  declares as `NEEDED` and which no desktop Fedora can satisfy. Left in, the
  package refuses to install at all.
- **`%global __provides_exclude_from ^/opt/trackurtime/.*$`** stops the
  bundle advertising its private copy of Flutter to the whole system, where
  another package could come to depend on it.
- **`%global __os_install_post %{nil}`** disables Fedora's `brp-*` scripts.
  The interesting one is `brp-strip`, which would strip the bundled `.so`
  files: the rpm would then no longer ship the same bytes as the deb, which
  is the one thing a shared `stage_tree` exists to guarantee.

`Release:` is a bare `1` with **no `%{?dist}`**. The conventional dist tag
expands to the *build host's* distribution — `.fc42` here, nothing at all on
the Ubuntu runner — so the same source would produce differently-named
packages depending on where it was built, and the name would claim a
distribution the package is not actually specific to.

Both native packages are byte-reproducible: the tar calls pin sort order,
ownership and mtime, and the spec pins the header's build time and the
payload mtimes to `SOURCE_DATE_EPOCH` (taken from the changelog's own date)
with a fixed `_buildhost`. Checked, not assumed — building both twice and
comparing `sha256sum` gives identical digests.

`package_appimage.sh` downloads `appimagetool` to `build/tools` on first run
and falls back to `--appimage-extract` when FUSE is unavailable, which is the
normal case in a container and on CI.

`CHANGELOG.md` is the single source for release notes: the AppStream
`<releases>` block, the rpm `%changelog` and the GitHub Release body all come
from it. Maintaining three copies of the same notes guarantees they disagree,
and a version with no changelog section fails the build rather than shipping
empty notes.

**`appstreamcli` is required, and packaging fails without it.** That is
deliberate. A malformed metainfo file does not break the install — the app
just never appears in a software centre — so it is a failure with no symptom
anywhere near where it is introduced. The validator used to return 0 when it
was absent, and a metainfo of literally `<component><id>unclosed` built a
`.deb` and passed the whole verifier. A validator that cannot validate has
not validated, and the same rule now applies to the verifier.

Structural checks are what `./tool/verify_packages.sh` is for, and it belongs
in the "Verifying platform work" table above: it extracts each artifact and
asserts, on the real bytes, the things that would actually break an install —
the archive's own ownership and modes rather than an extracted copy's, member
order, the declared sonames, the icon sizes, the metainfo. It is a harness,
so it runs every check and reports all the failures rather than aborting at
the first.

It is still not a substitute for launching the thing. Install the packaged
binary and run it before tagging — that is how the `quit` bug was found, and
the AppImage was checked the same way: run it, `trackurtime ping` → `pong`,
`trackurtime quit`.

Pushing a `v*` tag runs `.github/workflows/release.yml`. Nothing runs on an
ordinary push: the workflow publishes a release, so it fires only for a tag.

It is **three jobs** — `linux`, `android`, and a `publish` that needs both —
and the split is not cosmetic. The two builds want different runners. `linux`
is pinned to **ubuntu-22.04**, not `ubuntu-latest`, because the runner's glibc
is the floor for every native artifact: 2.35 covers Debian 12 and Fedora 36+,
where 24.04's 2.38 fails to start with an error that reads like a corrupt
download. An APK links nothing from the runner — its compatibility floor is
`minSdk` — so `android` follows the current image instead of being frozen
alongside the desktop one. Flutter is pinned to 3.47.1 in both, for the same
reason a floating channel is not reproducible. And the token that can write a
release now lives in `publish` alone: the build jobs run gradle plugins and
pub packages, and have no reason to hold it.

`tool/check_release_version.sh` gates the whole thing before anything is
built: the tag must equal `v` plus the `pubspec.yaml` version and that version
must have changelog notes, because a `v0.2.0` tag shipping
`trackurtime_0.1.0_amd64.deb` is not noticed until somebody reports a bug
against the wrong build. It runs in `linux` only, with `flutter analyze` and
`flutter test` — one gate, not two copies of it to drift apart. `android`
therefore does not wait on it, and does not need to: a failure in either build
stops `publish`, so nothing is released on a half-built tag.

The builds hand their output over through `upload-artifact`, whose
`if-no-files-found: error` is what `fail_on_unmatched_files` used to be — a
glob that matches nothing fails next to the build that should have produced the
file, rather than in the job that publishes it. `publish` then attaches the
deb, rpm, AppImage and APK to a GitHub Release whose body is that version's
changelog section.

### The APK is signed if there is a key, and says so if there is not

`android/app/build.gradle.kts` reads `android/key.properties` when it exists
and falls back to the debug signing config when it does not; the workflow
writes that file from the `ANDROID_KEYSTORE_BASE64`,
`ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` and `ANDROID_KEY_PASSWORD`
secrets. **None of those are set yet, so a tag today publishes a debug-signed
APK.**

The fallback is deliberate rather than a hard failure. A build with no keystore
still produces something that installs and runs — on a dev machine, and on a
runner holding no secret — while a job that fails instead publishes nothing at
all, including the Linux packages that were fine. What a debug-signed APK
cannot do is be installed over a properly signed one: Android refuses the
update, and the symptom surfaces months later as somebody who cannot upgrade.
So the job writes `UNSIGNED.md` and `publish` appends it to the release notes,
because the person reading "cannot install update" is looking at the release
page and not at a CI log.

The keystore reaches the script through `env:` rather than being interpolated
into its body, so the value never lands on a command line. `key.properties`,
`*.jks` and `*.keystore` are gitignored: a committed keystore lets anyone ship
an update Android accepts as ours.

To sign for real, generate a keystore and set the four secrets:

```bash
keytool -genkey -v -keystore upload-keystore.jks -keyalg RSA \
  -keysize 2048 -validity 10000 -alias upload
base64 -w0 upload-keystore.jks   # the value of ANDROID_KEYSTORE_BASE64
```

Keep that file somewhere it cannot be lost. A lost upload key cannot be
replaced on an existing install base, which is the one packaging mistake with
no fix after the fact.

```bash
# Bump pubspec.yaml, add the CHANGELOG section, prove it locally, then:
git tag v0.2.0 && git push origin v0.2.0
```

