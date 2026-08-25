# Linux packaging: RPM, AppStream metadata, and a tagged release pipeline

Status: approved, not yet implemented
Date: 2026-08-25

## What exists today

`tool/package_deb.sh` and `tool/package_appimage.sh` both work and were
verified by running the packaged binary, not merely by building it.
`linux/packaging/` holds `trackurtime.desktop` and icons at seven sizes.
There is no CI, no RPM, no AppStream metadata, no `LICENSE`, and no
`CHANGELOG.md`. Version 0.1.0 artifacts sit in `dist/`.

## What this adds

1. An RPM, so a Fedora machine — the machine this is developed on — can
   `dnf install` the app instead of resorting to the AppImage.
2. AppStream metainfo, so the app appears in GNOME Software and Discover
   rather than only in a file manager.
3. A tag-triggered GitHub Actions workflow that tests, builds all three
   formats and publishes them to a GitHub Release.
4. `LICENSE` (GPL-3.0-or-later) and `CHANGELOG.md`, both of which the
   packages need as inputs rather than as courtesies.

Flatpak is deliberately **out of scope**. It conflicts with four of this
app's design decisions at once, and each needs its own answer: the
StatusNotifierItem tray and the Mutter idle monitor both need explicit
`--talk-name` holes; the X11 `libXss` monitor needs an x11 socket;
autostart needs the background portal; and the hotkey path — measured at
0.01s precisely because it avoids booting the Flutter engine — would
become a `flatpak run` at roughly 1s. That is a separate spec.

## Architecture

### The staging tree is shared by deb and rpm, not by all three

Both native packages install the identical tree, and duplicating it is
how the two silently drift apart:

```
/opt/trackurtime/            the Flutter bundle, binary + data/ + lib/
/usr/bin/trackurtime         symlink into it
/usr/share/applications/dev.dongtaes.trackurtime.desktop
/usr/share/metainfo/dev.dongtaes.trackurtime.metainfo.xml
/usr/share/icons/hicolor/<size>x<size>/apps/trackurtime.png   (7 sizes)
```

`tool/lib/stage_tree.sh` builds that tree into a caller-supplied
directory. `package_deb.sh` and `package_rpm.sh` source it.

The AppImage cannot share it. An AppDir puts the whole bundle under
`usr/bin/` beside an `AppRun` that sets `LD_LIBRARY_PATH`, with the
desktop file and icon duplicated at the AppDir root — a layout the format
dictates. `package_appimage.sh` therefore shares only the asset
renderers (`metainfo.sh` and the one desktop-file source), and keeps its
own layout.

The `/opt` choice is unchanged and load-bearing: the Flutter bundle
requires `data/` and `lib/` to sit beside the binary, so it cannot be
split across `/usr/bin` and `/usr/lib`.

### RPM is built with rpmbuild

The `.deb` is assembled by hand with `ar` and `tar`, because a `.deb` is
an ar archive of three members in a fixed order and requiring `dpkg`
would strand the build on a Debian machine. That reasoning does not carry
over. An RPM is a custom binary header plus a compressed cpio payload
plus optional signatures; hand-rolling it would be a large amount of
fragile code to avoid a dependency that Fedora ships natively and Ubuntu
provides as `apt-get install rpm`.

`package_rpm.sh` generates a `.spec` from `pubspec.yaml` and
`CHANGELOG.md`, then calls `rpmbuild -bb` against the staged tree. The
spec carries `License: GPL-3.0-or-later` directly; Debian has no such
control field, so the deb states the licence in
`/usr/share/doc/trackurtime/copyright` instead, which is where `dpkg`
and every Debian tool look for it.

Two spec-file details that are not incidental:

- **`%define _build_id_links none`.** rpmbuild otherwise tries to create
  build-id symlinks for every ELF file in the bundle, and the Flutter
  bundle ships shared objects it did not build. The build fails on
  duplicate or missing build-ids.
- **Automatic dependency generation is filtered, not trusted.** RPM
  resolves dependencies by soname (`libgtk-3.so.0()(64bit)`) rather than
  by distribution package name, which is what makes a package built on
  the Ubuntu runner installable on Fedora. But run unfiltered over this
  bundle it produces a package that cannot be installed and misses a
  dependency that matters:

  - `lib/libdartjni.so` declares `NEEDED libjvm.so`, so the RPM would
    require `libjvm.so()(64bit)` — unsatisfiable on a desktop Fedora.
  - The bundled plugin libraries all require `libflutter_linux_gtk.so`,
    which is bundled beside them. Left alone, the package advertises
    that private library to the whole system; excluded from provides
    without also being excluded from requires, it becomes unsatisfiable.
  - `libXss.so.1` and `libX11.so.6` are loaded with `dlopen`
    (`lib/platform/idle/x11_idle_monitor.dart:68-69`), so they appear in
    no `NEEDED` entry. Automatic generation misses them entirely, and
    the failure mode is a package that installs cleanly and whose idle
    detection silently does nothing.

  So: `%global __provides_exclude_from ^/opt/trackurtime/.*$`,
  `%global __requires_exclude` covering the bundled sonames and
  `libjvm.so`, and the two `dlopen`ed libraries declared by hand.
  Automatic generation stays on otherwise, because it is what carries
  the glibc version floor the ubuntu-22.04 runner establishes.

### The component id becomes dev.dongtaes.trackurtime

AppStream expects the metainfo component id and the desktop file's
basename to match. `linux/packaging/trackurtime.desktop` is renamed to
`dev.dongtaes.trackurtime.desktop` and installed under that name.

Nothing in the app changes: `StartupWMClass` and `APPLICATION_ID` in
`linux/CMakeLists.txt` are already that string.

`AutostartService` is **not** touched. Its `trackurtime.desktop` is a
file it writes into `~/.config/autostart/`, where entries are matched by
path and not by component id. Renaming it would churn eleven passing
tests and change a user-visible file path for no benefit.

### CHANGELOG.md is the single source for release notes

Two consumers need the same text, and hand-maintaining it in both places
guarantees they disagree by the second release:

- `tool/lib/metainfo.sh` renders the `<releases>` block into the
  metainfo at package time, which is what a software centre shows as
  "what's new".
- the release workflow lifts the same section as the GitHub Release body.

Format is Keep-a-Changelog, one `## [0.1.0] - 2026-08-25` section per
version. **A build whose version has no CHANGELOG section fails.** A
release with empty notes is indistinguishable from the previous one, and
the failure is cheap to fix at build time and impossible to fix after
publishing.

`appstreamcli validate` runs inside the packaging script, not only in
CI. A malformed metainfo file does not break installation — it just
means the app never appears in a software centre, which is a failure
with no symptom at the point it is introduced.

The metainfo carries no `<screenshots>` block for now. It is valid
without one, and the URLs must be reachable or validation fails, so an
empty placeholder would break the check being added here.

## The release workflow

`.github/workflows/release.yml`, `on: push: tags: ['v*']`, running on
**ubuntu-22.04**.

The runner choice fixes the minimum glibc at 2.35, which covers Ubuntu
22.04+, Debian 12+ and Fedora 36+. Building on `ubuntu-latest` would
raise it to 2.39 and the artifacts would fail to start on Debian 12 with
a `GLIBC_2.38 not found` that reads like a corrupt download.

Steps, in order:

1. checkout
2. `apt-get install` the build dependencies (clang, cmake, ninja-build,
   libgtk-3-dev, liblzma-dev, libayatana-appindicator3-dev, libxss-dev,
   libkeybinder-3.0-dev) plus `rpm` and `appstream`
3. Flutter **pinned to 3.47.1**, the SDK version the setup notes name.
   Artifacts built by a floating `stable` are not reproducible.
4. `flutter pub get` and `dart run build_runner build`. `*.g.dart` is
   gitignored, so this is mandatory, exactly as on a fresh machine.
5. **Version gate:** the pushed tag must equal `v` plus the `pubspec.yaml`
   version with any build suffix stripped. A `v0.2.0` tag that produces
   `trackurtime_0.1.0_amd64.deb` is not noticed until someone reports a
   bug against the wrong build.
6. `flutter analyze` and `flutter test`. A tag that cannot pass its own
   tests should not become a release.
7. `mkdir -p build/native_assets/linux`, then
   `flutter build linux --release`. This is the documented Flutter tool
   bug that bites whenever `build/` does not exist, which on a CI runner
   is every run.
8. the three packaging scripts
9. `tool/verify_packages.sh`
10. upload all three artifacts to a GitHub Release, body taken from the
    CHANGELOG section for this version

Third-party actions are **pinned to commit SHAs**, not to tags. A
mutable tag on an action that holds a release-publishing token is the
one supply-chain exposure this pipeline actually has.

## Verification

Packaging cannot be unit-tested, and this project's standing rule is
that platform work is verified by running rather than inferred.

`tool/verify_packages.sh` extracts each artifact into a temporary root
and asserts what would actually break a user.

For all three formats:

- `trackurtime` present and executable
- `data/` and `lib/` sitting beside that binary
- the desktop entry present under the new component id
- `appstreamcli validate` passing on the shipped metainfo

For the deb and rpm only, since the AppDir layout has neither:

- `/usr/bin/trackurtime` resolving into `/opt/trackurtime`
- all seven icon sizes under `hicolor`

For the rpm only:

- `rpm -qp --requires` naming all five expected sonames: libgtk-3,
  libayatana-appindicator3, libkeybinder-3.0, and the two `dlopen`ed
  ones, libXss and libX11.
- `rpm -qp --requires` containing **no** `libjvm.so` and no bundled
  soname. Both are the filtering above failing silently, and both
  produce a package that cannot be installed.
- `rpm -qp --provides` advertising nothing from `/opt/trackurtime`.

These are the assertions that the cross-distro build actually works,
rather than the assumption that it does.

It runs in CI and on a developer machine.

It deliberately does **not** launch the app under xvfb. A GUI smoke test
on a headless runner is the least reliable thing in any pipeline, and
this app's real surfaces — the tray, D-Bus notifications, the socket —
are precisely what a virtual display cannot honestly exercise. Launching
the packaged binary stays a manual pre-tag step. That is how the `quit`
bug was found.

## Files

| Path | Change |
|---|---|
| `tool/lib/stage_tree.sh` | new — shared deb/rpm staging tree |
| `tool/lib/metainfo.sh` | new — renders metainfo, `<releases>` from CHANGELOG |
| `tool/package_rpm.sh` | new — generates spec, calls `rpmbuild -bb` |
| `tool/verify_packages.sh` | new |
| `tool/package_deb.sh` | refactored onto `stage_tree.sh`; ships a copyright file |
| `tool/package_appimage.sh` | new desktop filename; ships metainfo |
| `linux/packaging/dev.dongtaes.trackurtime.desktop` | renamed |
| `linux/packaging/dev.dongtaes.trackurtime.metainfo.xml` | new |
| `.github/workflows/release.yml` | new |
| `CHANGELOG.md` | new |
| `LICENSE` | new — GPL-3.0-or-later |

## Out of scope

- Flatpak, per the reasoning above.
- arm64 artifacts. No hosted arm64 Linux runner is in use, and there is
  no device asking for one.
- Signing (`debsigs`, RPM GPG). Worth doing when a repository exists to
  serve the packages; a signature on a GitHub Release asset that nobody
  has a key to check is ceremony.
- An apt or dnf repository. Same reasoning: this is a direct-download
  release, and hosting a repo is its own piece of work.
