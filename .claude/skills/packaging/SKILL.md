---
name: packaging
description: Build, package and release TrackUrTime for Linux — deb, rpm and AppImage builds, the load-bearing rpm spec globals, reproducibility rules, and the tagged-release workflow. Use when packaging, verifying artifacts, bumping the version, or cutting a release.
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
ordinary push: the job holds a token that can publish a release. It builds on
**ubuntu-22.04**, not `ubuntu-latest` — the runner's glibc is the floor for
every artifact, and 2.35 covers Debian 12 and Fedora 36+, where 24.04's 2.38
would fail to start with an error that reads like a corrupt download. Flutter
is pinned to 3.47.1 for the same reason a floating channel is not
reproducible. `tool/check_release_version.sh` gates the whole thing before
anything is built: the tag must equal `v` plus the `pubspec.yaml` version and
that version must have changelog notes, because a `v0.2.0` tag shipping
`trackurtime_0.1.0_amd64.deb` is not noticed until somebody reports a bug
against the wrong build. Then `flutter analyze`, `flutter test`,
all three packages, `verify_packages.sh` as a gate, and the artifacts
attached to a GitHub Release whose body is that version's changelog section.

```bash
# Bump pubspec.yaml, add the CHANGELOG section, prove it locally, then:
git tag v0.2.0 && git push origin v0.2.0
```

