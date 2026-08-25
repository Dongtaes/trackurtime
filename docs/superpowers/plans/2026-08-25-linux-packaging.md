# Linux Packaging Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship TrackUrTime as a `.deb`, an `.rpm` and an AppImage carrying AppStream metadata, built and published by a tag-triggered GitHub Actions release.

**Architecture:** A shared staging tree (`tool/lib/stage_tree.sh`) builds the identical `/opt` layout that the deb and the rpm both install; the AppImage keeps its own AppDir layout, which the format dictates, and shares only the asset renderers. `CHANGELOG.md` is the single source for both the AppStream `<releases>` block and the GitHub Release body. Every script runs unchanged on a developer machine and on the runner.

**Tech Stack:** Bash, `ar`/`tar` (deb), `rpmbuild` (rpm), `appimagetool` (AppImage), `appstreamcli` (metadata validation), GitHub Actions on `ubuntu-22.04`, Flutter 3.47.1.

**Spec:** `docs/superpowers/specs/2026-08-25-linux-packaging-design.md`

## Global Constraints

- Licence is **GPL-3.0-or-later** everywhere it is stated: `LICENSE`, the rpm spec's `License:` field, the metainfo's `<project_license>`, and the deb's `/usr/share/doc/trackurtime/copyright`.
- AppStream component id is **`dev.dongtaes.trackurtime`**, and the installed desktop file must be **`dev.dongtaes.trackurtime.desktop`** to match it.
- Install prefix for the native packages is **`/opt/trackurtime`** with a symlink at **`/usr/bin/trackurtime`**. The Flutter bundle requires `data/` and `lib/` beside the binary, so it cannot be split across `/usr/bin` and `/usr/lib`.
- Icons ship at **7 sizes**: 16, 32, 48, 64, 128, 256, 512.
- The version is **`pubspec.yaml`**, with any `+build` suffix stripped. No script may parse it independently — they all call `project_version`.
- CI runner is **`ubuntu-22.04`** (glibc 2.35). Not `ubuntu-latest`.
- Flutter is pinned to **3.47.1**. Never a floating `stable`.
- `AutostartService` and its `~/.config/autostart/trackurtime.desktop` are **not** touched by any task here.
- Scripts are `set -euo pipefail` and runnable from any working directory (they `cd` to the repo root, as the existing ones do).
- No task modifies `CLAUDE.md` except Task 6. Another session is editing that file concurrently.

## Prerequisites

`rpmbuild` is not installed on this machine. Before Task 4:

```bash
sudo dnf install -y rpm-build
```

A release bundle must exist for Tasks 3-5. If `build/linux/x64/release/bundle/trackurtime` is missing:

```bash
mkdir -p build/native_assets/linux && flutter build linux --release
```

## File Structure

| Path | Responsibility |
|---|---|
| `tool/lib/version.sh` | `project_version` — the one place `pubspec.yaml` is parsed |
| `tool/lib/changelog.sh` | `changelog_section` — extracts one version's notes |
| `tool/lib/metainfo.sh` | `render_metainfo` — injects `<releases>` into the metainfo template |
| `tool/lib/stage_tree.sh` | `stage_tree` — the `/opt` + `/usr/share` tree deb and rpm both install |
| `tool/package_deb.sh` | assembles the ar archive (existing, refactored) |
| `tool/package_rpm.sh` | generates the spec, calls `rpmbuild -bb` |
| `tool/package_appimage.sh` | AppDir + `appimagetool` (existing, updated) |
| `tool/verify_packages.sh` | extracts each artifact and asserts its layout |
| `tool/test/lib_test.sh` | unit tests for the four `tool/lib` helpers |
| `linux/packaging/dev.dongtaes.trackurtime.desktop` | the desktop entry (renamed) |
| `linux/packaging/dev.dongtaes.trackurtime.metainfo.xml` | AppStream metadata, `<!--RELEASES-->` placeholder |
| `.github/workflows/release.yml` | the tagged release pipeline |
| `CHANGELOG.md`, `LICENSE` | inputs the packages consume |

---

### Task 1: Version and changelog helpers

Every packaging script currently re-parses `pubspec.yaml` with its own `grep | awk | cut` pipeline, and nothing reads release notes at all. Both belong in one place before anything depends on them.

**Files:**
- Create: `tool/lib/version.sh`
- Create: `tool/lib/changelog.sh`
- Create: `tool/test/lib_test.sh`
- Create: `CHANGELOG.md`
- Create: `LICENSE`

**Interfaces:**
- Consumes: nothing.
- Produces:
  - `project_version` — prints the `pubspec.yaml` version with any `+build` suffix stripped, e.g. `0.1.0`. No arguments.
  - `changelog_section <version>` — prints the body of that version's `## [<version>] - <date>` section from `CHANGELOG.md`, without the heading, with leading and trailing blank lines trimmed. Exits 1 with a message on stderr if the section is absent or empty.
  - `changelog_date <version>` — prints the `YYYY-MM-DD` date from that section's heading. Exits 1 if absent.

- [ ] **Step 1: Write the failing test**

Create `tool/test/lib_test.sh`:

```bash
#!/usr/bin/env bash
# Unit tests for the tool/lib helpers.
#
#   ./tool/test/lib_test.sh
#
# Plain bash rather than a framework: these helpers are consumed by shell
# scripts, and a Dart test could only exercise them through a subprocess.
set -uo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$repo_root"

failures=0

check() {
  local name="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    echo "  ok   $name"
  else
    echo "  FAIL $name"
    echo "         expected: $expected"
    echo "         actual:   $actual"
    failures=$((failures + 1))
  fi
}

check_fails() {
  local name="$1"; shift
  if "$@" >/dev/null 2>&1; then
    echo "  FAIL $name (expected non-zero exit)"
    failures=$((failures + 1))
  else
    echo "  ok   $name"
  fi
}

source tool/lib/version.sh
source tool/lib/changelog.sh

echo "version.sh"
check "the version comes from pubspec.yaml, without any build suffix" \
  "$(grep '^version:' pubspec.yaml | awk '{print $2}' | cut -d+ -f1)" \
  "$(project_version)"

echo "changelog.sh"
check "a released version yields its notes without the heading" \
  "yes" \
  "$(changelog_section "$(project_version)" | grep -q '^## ' && echo no || echo yes)"

check "the notes are not empty" \
  "yes" \
  "$([[ -n "$(changelog_section "$(project_version)")" ]] && echo yes || echo no)"

check "the date comes from the section heading" \
  "yes" \
  "$(changelog_date "$(project_version)" | grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' && echo yes || echo no)"

# An unreleased version must fail loudly. A release published with empty
# notes is indistinguishable from the one before it, and by then it is
# too late to fix.
check_fails "an absent version is an error, not empty output" \
  changelog_section 9.9.9
check_fails "an absent version has no date either" \
  changelog_date 9.9.9

echo
if (( failures > 0 )); then
  echo "$failures test(s) failed"
  exit 1
fi
echo "all tests passed"
```

```bash
chmod +x tool/test/lib_test.sh
```

- [ ] **Step 2: Run it to verify it fails**

Run: `./tool/test/lib_test.sh`
Expected: FAIL — `tool/lib/version.sh: No such file or directory`.

- [ ] **Step 3: Write `tool/lib/version.sh`**

```bash
# The one place pubspec.yaml is parsed. Sourced, not executed.
#
#   source tool/lib/version.sh
#   project_version   # -> 0.1.0

project_version() {
  local raw
  raw="$(grep '^version:' pubspec.yaml | awk '{print $2}')"
  if [[ -z "$raw" ]]; then
    echo "no version: line in pubspec.yaml" >&2
    return 1
  fi
  # Flutter versions may carry a +build suffix. Package versions may not.
  echo "${raw%%+*}"
}
```

- [ ] **Step 4: Write `tool/lib/changelog.sh`**

```bash
# Reads CHANGELOG.md, which is the single source for release notes: the
# AppStream <releases> block and the GitHub Release body both come from
# here, and maintaining them separately guarantees they disagree.
#
#   source tool/lib/changelog.sh
#   changelog_section 0.1.0
#   changelog_date 0.1.0

_changelog_heading() {
  # Matches "## [0.1.0] - 2026-08-25". The brackets are literal, so the
  # version has to be escaped before it reaches grep.
  local version="$1"
  local escaped="${version//./\\.}"
  grep -n "^## \[${escaped}\] - " CHANGELOG.md | head -1
}

changelog_date() {
  local version="$1" heading
  heading="$(_changelog_heading "$version")"
  if [[ -z "$heading" ]]; then
    echo "CHANGELOG.md has no section for $version" >&2
    return 1
  fi
  echo "${heading##* - }"
}

changelog_section() {
  local version="$1" heading start body
  heading="$(_changelog_heading "$version")"
  if [[ -z "$heading" ]]; then
    echo "CHANGELOG.md has no section for $version" >&2
    return 1
  fi
  start="${heading%%:*}"

  # From the line after the heading up to the next "## " heading or EOF.
  body="$(awk -v start="$start" '
    NR > start {
      if ($0 ~ /^## /) exit
      print
    }
  ' CHANGELOG.md)"

  # Trim leading and trailing blank lines.
  body="$(printf '%s\n' "$body" | sed -e '/./,$!d' | tac | sed -e '/./,$!d' | tac)"

  if [[ -z "$body" ]]; then
    echo "CHANGELOG.md section for $version is empty" >&2
    return 1
  fi
  printf '%s\n' "$body"
}
```

- [ ] **Step 5: Write `CHANGELOG.md`**

```markdown
# Changelog

All notable changes to this project are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.1.0] - 2026-08-25

First release. Linux desktop.

### Added

- Time tracking against a task tree of unlimited depth, with stopwatch,
  countdown and Pomodoro modes.
- Sessions recorded as ordered work, break and idle segments, so a paused
  session reports the break rather than a shorter stretch of work.
- Idle detection on both X11 and GNOME/Wayland, with a prompt offering to
  keep, discard or reassign the idle time.
- Crash recovery: an interrupted session is offered on the next launch, to
  keep, trim to a stated length, or discard.
- System tray presence with the running task and elapsed time, close-to-tray,
  and a single-instance socket that doubles as the global hotkey transport.
- Desktop notifications for a countdown reaching zero and for Pomodoro phase
  changes.
- Daily and weekly reports with subtree roll-ups, weekly goals that preserve
  their history, and CSV/JSON export split per local day.
- Autostart via an XDG desktop entry, with a `--minimized` launch.
```

- [ ] **Step 6: Write `LICENSE`**

```bash
curl -fsSL -o LICENSE https://www.gnu.org/licenses/gpl-3.0.txt
head -3 LICENSE   # expect: GNU GENERAL PUBLIC LICENSE / Version 3, 29 June 2007
wc -l LICENSE     # expect: 674
```

- [ ] **Step 7: Run the test to verify it passes**

Run: `./tool/test/lib_test.sh`
Expected: PASS — every line `ok`, ending `all tests passed`.

- [ ] **Step 8: Commit**

```bash
git add tool/lib/version.sh tool/lib/changelog.sh tool/test/lib_test.sh CHANGELOG.md LICENSE
git commit -m "feat(packaging): a changelog, a licence, and one place the version is parsed"
```

---

### Task 2: AppStream metainfo and the component id rename

**Files:**
- Create: `linux/packaging/dev.dongtaes.trackurtime.metainfo.xml`
- Create: `tool/lib/metainfo.sh`
- Rename: `linux/packaging/trackurtime.desktop` → `linux/packaging/dev.dongtaes.trackurtime.desktop`
- Modify: `tool/test/lib_test.sh` (append a metainfo section)
- Modify: `tool/package_deb.sh:38-39`, `tool/package_appimage.sh:46,51-52` — the desktop path only, so the tree still builds

**Interfaces:**
- Consumes: `project_version`, `changelog_section`, `changelog_date` from Task 1.
- Produces:
  - `render_metainfo` — prints the complete metainfo XML to stdout, with `<!--RELEASES-->` replaced by a `<releases>` block built from every version present in `CHANGELOG.md`, newest first. No arguments.
  - `validate_metainfo <file>` — runs `appstreamcli validate` and fails only on `E:` lines. Exits 0 when `appstreamcli` is absent, printing a warning.

- [ ] **Step 1: Write the failing test**

Append to `tool/test/lib_test.sh`, before the final `echo` / failure count block:

```bash
source tool/lib/metainfo.sh

echo "metainfo.sh"
rendered="$(mktemp)"; trap 'rm -f "$rendered"' EXIT
render_metainfo > "$rendered"

check "the rendered metainfo is well-formed XML" \
  "yes" \
  "$(xmllint --noout "$rendered" 2>/dev/null && echo yes || echo no)"

check "no placeholder survives rendering" \
  "yes" \
  "$(grep -q 'RELEASES' "$rendered" && echo no || echo yes)"

check "the current version appears as a release" \
  "yes" \
  "$(grep -q "version=\"$(project_version)\"" "$rendered" && echo yes || echo no)"

check "the launchable matches the installed desktop file name" \
  "yes" \
  "$(grep -q '<launchable type="desktop-id">dev.dongtaes.trackurtime.desktop</launchable>' "$rendered" && echo yes || echo no)"

# A malformed metainfo file does not break installation. It means the app
# never appears in a software centre, which is a failure with no symptom
# at the point it is introduced.
check "appstreamcli accepts it" \
  "yes" \
  "$(validate_metainfo "$rendered" >/dev/null 2>&1 && echo yes || echo no)"

check "the desktop file is installed under the component id" \
  "yes" \
  "$([[ -f linux/packaging/dev.dongtaes.trackurtime.desktop ]] && echo yes || echo no)"
```

- [ ] **Step 2: Run it to verify it fails**

Run: `./tool/test/lib_test.sh`
Expected: FAIL — `tool/lib/metainfo.sh: No such file or directory`.

- [ ] **Step 3: Rename the desktop file and fix its two consumers**

```bash
git mv linux/packaging/trackurtime.desktop linux/packaging/dev.dongtaes.trackurtime.desktop

sed -i \
  -e 's|linux/packaging/trackurtime.desktop|linux/packaging/dev.dongtaes.trackurtime.desktop|' \
  -e 's|/usr/share/applications/trackurtime.desktop|/usr/share/applications/dev.dongtaes.trackurtime.desktop|' \
  tool/package_deb.sh

sed -i \
  -e 's|linux/packaging/trackurtime.desktop|linux/packaging/dev.dongtaes.trackurtime.desktop|' \
  -e 's|\$appdir/trackurtime.desktop|$appdir/dev.dongtaes.trackurtime.desktop|g' \
  -e 's|/usr/share/applications/trackurtime.desktop|/usr/share/applications/dev.dongtaes.trackurtime.desktop|' \
  tool/package_appimage.sh

grep -rn 'trackurtime\.desktop' tool/ linux/packaging/
```

Expected from that last `grep`: no matches. `lib/platform/autostart/autostart_service.dart:43` still says `trackurtime.desktop` and must stay that way — it names a file the app writes into `~/.config/autostart/`, matched by path rather than by component id.

- [ ] **Step 4: Write `linux/packaging/dev.dongtaes.trackurtime.metainfo.xml`**

```xml
<?xml version="1.0" encoding="UTF-8"?>
<component type="desktop-application">
  <id>dev.dongtaes.trackurtime</id>

  <metadata_license>CC0-1.0</metadata_license>
  <project_license>GPL-3.0-or-later</project_license>

  <name>TrackUrTime</name>
  <summary>Track time against a tree of tasks</summary>

  <description>
    <p>
      TrackUrTime records where your hours go, against a tree of tasks of any
      depth. Time logged against a leaf rolls up into every parent above it,
      so a goal set on Study is met by time spent on Math.
    </p>
    <p>
      A session is a sequence of work, break and idle segments rather than a
      single span, so a paused session reports the break instead of simply
      counting less work. Elapsed time is derived from timestamps, never
      accumulated by counting ticks, which means suspending the machine
      mid-session loses nothing.
    </p>
    <p>Features:</p>
    <ul>
      <li>Stopwatch, countdown and Pomodoro timers</li>
      <li>Nested tasks of unlimited depth, with per-task colours</li>
      <li>Idle detection on X11 and on GNOME/Wayland</li>
      <li>Crash recovery that offers to keep, trim or discard the session</li>
      <li>A tray presence showing the running task and elapsed time</li>
      <li>Weekly reports, weekly goals, and CSV or JSON export</li>
    </ul>
  </description>

  <launchable type="desktop-id">dev.dongtaes.trackurtime.desktop</launchable>

  <url type="homepage">https://github.com/Dongtaes/trackurtime</url>
  <url type="bugtracker">https://github.com/Dongtaes/trackurtime/issues</url>

  <developer id="dev.dongtaes">
    <name>Dongtaes</name>
  </developer>

  <content_rating type="oars-1.1"/>

  <categories>
    <category>Utility</category>
    <category>Office</category>
    <category>ProjectManagement</category>
  </categories>

  <keywords>
    <keyword>time</keyword>
    <keyword>tracker</keyword>
    <keyword>timer</keyword>
    <keyword>pomodoro</keyword>
    <keyword>productivity</keyword>
  </keywords>

  <!--RELEASES-->
</component>
```

There is deliberately no `<screenshots>` block. The element is optional, its URLs must be reachable or validation fails, and no screenshots exist in the repository yet.

- [ ] **Step 5: Write `tool/lib/metainfo.sh`**

```bash
# Renders the AppStream metainfo, injecting a <releases> block built from
# CHANGELOG.md. The template is a real, lintable XML file rather than a
# heredoc, so an editor and xmllint can both check it.
#
#   source tool/lib/metainfo.sh
#   render_metainfo > out.xml
#   validate_metainfo out.xml

_metainfo_template="linux/packaging/dev.dongtaes.trackurtime.metainfo.xml"

_xml_escape() {
  sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'
}

_render_releases() {
  local versions version date notes
  # Newest first, which is the order AppStream expects.
  versions="$(grep -oP '^## \[\K[0-9]+\.[0-9]+\.[0-9]+(?=\])' CHANGELOG.md)"

  echo "  <releases>"
  while read -r version; do
    [[ -z "$version" ]] && continue
    date="$(changelog_date "$version")"
    notes="$(changelog_section "$version")"
    echo "    <release version=\"$version\" date=\"$date\">"
    echo "      <description>"
    # The changelog is Markdown and AppStream descriptions are XML, so the
    # bullets are re-emitted as a <ul>. Anything that is not a bullet is
    # dropped: AppStream permits only <p>, <ul> and <ol> here, and a stray
    # "### Added" heading is a validation error rather than a formatting nit.
    echo "        <ul>"
    printf '%s\n' "$notes" | sed -n 's/^- //p' | _xml_escape | while read -r line; do
      echo "          <li>$line</li>"
    done
    echo "        </ul>"
    echo "      </description>"
    echo "    </release>"
  done <<< "$versions"
  echo "  </releases>"
}

render_metainfo() {
  local releases
  releases="$(_render_releases)"
  # awk rather than sed: the replacement is multi-line, and sed's handling
  # of embedded newlines differs between GNU and BSD.
  awk -v repl="$releases" '
    /<!--RELEASES-->/ { print repl; next }
    { print }
  ' "$_metainfo_template"
}

validate_metainfo() {
  local file="$1" output
  if ! command -v appstreamcli >/dev/null 2>&1; then
    echo "appstreamcli not installed; skipping metainfo validation" >&2
    return 0
  fi
  output="$(appstreamcli validate --no-net "$file" 2>&1 || true)"
  echo "$output"
  # Fail on errors only. appstreamcli reports informational and warning
  # findings (a missing screenshot, a short summary) that would otherwise
  # block every build over things that do not affect the result.
  if grep -qE '^E: |: error ' <<< "$output"; then
    echo "metainfo validation found errors" >&2
    return 1
  fi
  return 0
}
```

Note the multi-line bullet lines in `CHANGELOG.md` — a `- ` bullet wrapped across lines contributes only its first line to the `<li>`. Keep changelog bullets to one line each; the rendered `<li>` is what a software centre shows.

- [ ] **Step 6: Run the test to verify it passes**

Run: `./tool/test/lib_test.sh`
Expected: PASS on all fifteen checks.

If `appstreamcli` reports `E: dev.dongtaes.trackurtime:*`, run `render_metainfo | appstreamcli validate --explain --no-net /dev/stdin` to see the reasoning before changing the template.

- [ ] **Step 7: Confirm the deb still builds after the rename**

Run: `./tool/package_deb.sh && dpkg-deb --contents dist/trackurtime_0.1.0_amd64.deb 2>/dev/null || ar p dist/trackurtime_0.1.0_amd64.deb data.tar.gz | tar tz | grep applications`
Expected: `./usr/share/applications/dev.dongtaes.trackurtime.desktop`

- [ ] **Step 8: Commit**

```bash
git add linux/packaging tool/lib/metainfo.sh tool/test/lib_test.sh tool/package_deb.sh tool/package_appimage.sh
git commit -m "feat(packaging): AppStream metainfo, and the desktop file takes the component id"
```

---

### Task 3: The shared staging tree, and the deb refactored onto it

**Files:**
- Create: `tool/lib/stage_tree.sh`
- Create: `tool/verify_packages.sh`
- Modify: `tool/package_deb.sh` (replace its staging block; add the copyright file)

**Interfaces:**
- Consumes: `project_version`, `render_metainfo`, `validate_metainfo`.
- Produces:
  - `stage_tree <dest>` — populates `<dest>` with the full installed layout. Fails if the release bundle is missing. It takes no version: nothing in the tree is versioned, and the metainfo gets its versions from `CHANGELOG.md`.
  - `verify_deb <path>`, `verify_rpm <path>`, `verify_appimage <path>` in `tool/verify_packages.sh`. Task 3 implements `verify_deb`; Tasks 4 and 5 add the others. Running the script with no arguments verifies every artifact present in `dist/`.

- [ ] **Step 1: Write the failing verification**

Create `tool/verify_packages.sh`:

```bash
#!/usr/bin/env bash
# Extracts each built package and asserts the layout a user depends on.
#
#   ./tool/verify_packages.sh            # every artifact in dist/
#   ./tool/verify_packages.sh dist/x.deb # one artifact
#
# Packaging cannot be unit-tested. This is the substitute: it checks the
# things that would actually break an install, on the real artifact, the
# same way every other platform integration in this project is verified.
set -uo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

source tool/lib/version.sh
source tool/lib/metainfo.sh

failures=0
icon_sizes=(16 32 48 64 128 256 512)

fail() { echo "  FAIL $1"; failures=$((failures + 1)); }
ok()   { echo "  ok   $1"; }

assert() {
  local name="$1" condition="$2"
  if [[ "$condition" == "yes" ]]; then ok "$name"; else fail "$name"; fi
}

# The layout every format shares: the binary, and the two directories the
# Flutter bundle requires to sit beside it.
assert_bundle() {
  local bindir="$1" prefix="$2"
  assert "$prefix: the binary is present and executable" \
    "$([[ -x "$bindir/trackurtime" ]] && echo yes || echo no)"
  assert "$prefix: data/ sits beside the binary" \
    "$([[ -d "$bindir/data" ]] && echo yes || echo no)"
  assert "$prefix: lib/ sits beside the binary" \
    "$([[ -d "$bindir/lib" ]] && echo yes || echo no)"
}

# The native-package layout: /opt tree, PATH symlink, icons, metadata.
assert_native_tree() {
  local root="$1" prefix="$2"
  assert_bundle "$root/opt/trackurtime" "$prefix"

  local link="$root/usr/bin/trackurtime"
  assert "$prefix: /usr/bin/trackurtime is a symlink" \
    "$([[ -L "$link" ]] && echo yes || echo no)"
  assert "$prefix: the symlink points into /opt/trackurtime" \
    "$([[ "$(readlink "$link")" == "/opt/trackurtime/trackurtime" ]] && echo yes || echo no)"

  local missing=0 size
  for size in "${icon_sizes[@]}"; do
    [[ -f "$root/usr/share/icons/hicolor/${size}x${size}/apps/trackurtime.png" ]] || missing=1
  done
  assert "$prefix: all ${#icon_sizes[@]} icon sizes are installed" \
    "$([[ $missing -eq 0 ]] && echo yes || echo no)"

  assert "$prefix: the desktop entry carries the component id" \
    "$([[ -f "$root/usr/share/applications/dev.dongtaes.trackurtime.desktop" ]] && echo yes || echo no)"

  local metainfo="$root/usr/share/metainfo/dev.dongtaes.trackurtime.metainfo.xml"
  assert "$prefix: the metainfo is installed" \
    "$([[ -f "$metainfo" ]] && echo yes || echo no)"
  if [[ -f "$metainfo" ]]; then
    assert "$prefix: the installed metainfo validates" \
      "$(validate_metainfo "$metainfo" >/dev/null 2>&1 && echo yes || echo no)"
  fi
}

verify_deb() {
  local deb="$1"
  echo "deb: $deb"
  local root; root="$(mktemp -d)"
  ar p "$deb" data.tar.gz | tar xz -C "$root"
  assert_native_tree "$root" "deb"

  local control; control="$(ar p "$deb" control.tar.gz | tar xzO ./control)"
  assert "deb: the version matches pubspec.yaml" \
    "$(grep -q "^Version: $(project_version)$" <<< "$control" && echo yes || echo no)"
  assert "deb: the four runtime dependencies are declared" \
    "$(grep '^Depends:' <<< "$control" | grep -q 'libgtk-3-0' \
       && grep '^Depends:' <<< "$control" | grep -q 'libayatana-appindicator3-1' \
       && grep '^Depends:' <<< "$control" | grep -q 'libxss1' \
       && grep '^Depends:' <<< "$control" | grep -q 'libkeybinder-3.0-0' \
       && echo yes || echo no)"
  # Debian has no License control field, so the licence has to be stated
  # where dpkg and every Debian tool actually look for it.
  assert "deb: the copyright file states the licence" \
    "$(grep -q 'GPL-3.0-or-later' "$root/usr/share/doc/trackurtime/copyright" 2>/dev/null && echo yes || echo no)"
  rm -rf "$root"
}

main() {
  local targets=("$@")
  if (( ${#targets[@]} == 0 )); then
    shopt -s nullglob
    targets=(dist/*.deb dist/*.rpm dist/*.AppImage)
    shopt -u nullglob
  fi
  if (( ${#targets[@]} == 0 )); then
    echo "nothing in dist/ to verify" >&2
    exit 1
  fi

  local target
  for target in "${targets[@]}"; do
    case "$target" in
      *.deb)      verify_deb "$target" ;;
      *.rpm)      echo "rpm: $target — no verifier yet" ;;
      *.AppImage) echo "AppImage: $target — no verifier yet" ;;
      *)          fail "unknown artifact type: $target" ;;
    esac
    echo
  done

  if (( failures > 0 )); then
    echo "$failures check(s) failed"
    exit 1
  fi
  echo "all checks passed"
}

main "$@"
```

```bash
chmod +x tool/verify_packages.sh
```

- [ ] **Step 2: Run it to verify it fails**

Run: `./tool/package_deb.sh && ./tool/verify_packages.sh dist/trackurtime_0.1.0_amd64.deb`
Expected: FAIL on `deb: the metainfo is installed` and `deb: the copyright file states the licence`. Every other check passes — the existing script already produces the rest.

- [ ] **Step 3: Write `tool/lib/stage_tree.sh`**

```bash
# Builds the tree that both the .deb and the .rpm install. Sourced, not
# executed. Both packages install exactly the same files; duplicating the
# layout in two scripts is how the two silently drift apart.
#
#   source tool/lib/stage_tree.sh
#   stage_tree "$staging"

_bundle="build/linux/x64/release/bundle"
_icon_sizes=(16 32 48 64 128 256 512)

stage_tree() {
  local dest="$1"

  if [[ ! -x "$_bundle/trackurtime" ]]; then
    echo "No release bundle. Build it first:" >&2
    echo "  mkdir -p build/native_assets/linux && flutter build linux --release" >&2
    return 1
  fi

  # The app ships as an opt/ tree with a symlink on PATH: the Flutter bundle
  # expects its data/ and lib/ directories to sit beside the binary, so it
  # cannot be split across /usr/bin and /usr/lib the way a plain C program
  # would be.
  install -d "$dest/opt/trackurtime"
  cp -r "$_bundle"/. "$dest/opt/trackurtime/"

  install -d "$dest/usr/bin"
  ln -sf /opt/trackurtime/trackurtime "$dest/usr/bin/trackurtime"

  install -Dm644 linux/packaging/dev.dongtaes.trackurtime.desktop \
    "$dest/usr/share/applications/dev.dongtaes.trackurtime.desktop"

  local size
  for size in "${_icon_sizes[@]}"; do
    install -Dm644 "linux/packaging/icon_${size}.png" \
      "$dest/usr/share/icons/hicolor/${size}x${size}/apps/trackurtime.png"
  done

  local metainfo="$dest/usr/share/metainfo/dev.dongtaes.trackurtime.metainfo.xml"
  install -d "$(dirname "$metainfo")"
  render_metainfo > "$metainfo"
  chmod 644 "$metainfo"
  # Validate at package time, not only in CI. A malformed metainfo file does
  # not break installation — the app just never appears in a software
  # centre, which is a failure with no symptom where it is introduced.
  validate_metainfo "$metainfo" >/dev/null

  install -Dm644 /dev/stdin "$dest/usr/share/doc/trackurtime/copyright" <<'EOF'
Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/
Upstream-Name: trackurtime
Source: https://github.com/Dongtaes/trackurtime

Files: *
Copyright: Dongtaes <ardanazimatalay@gmail.com>
License: GPL-3.0-or-later
 This program is free software: you can redistribute it and/or modify it
 under the terms of the GNU General Public License as published by the Free
 Software Foundation, either version 3 of the License, or (at your option)
 any later version.
 .
 This program is distributed in the hope that it will be useful, but WITHOUT
 ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
 FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for
 more details.
 .
 On Debian systems, the complete text of the GNU General Public License
 version 3 can be found in "/usr/share/common-licenses/GPL-3".
EOF
}
```

- [ ] **Step 4: Refactor `tool/package_deb.sh` onto it**

Replace everything between the `version=` assignment and the `installed_kb=` line with the sourcing and one call. The file becomes:

```bash
#!/usr/bin/env bash
# Builds a .deb from the release bundle.
#
# Uses ar and tar directly rather than dpkg-deb, because a .deb *is* an ar
# archive of three members and requiring dpkg would mean this package can only
# be built on a Debian machine. It is developed on Fedora.
#
#   ./tool/package_deb.sh [VERSION]
#
# Output: dist/trackurtime_<version>_amd64.deb
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

source tool/lib/version.sh
source tool/lib/changelog.sh
source tool/lib/metainfo.sh
source tool/lib/stage_tree.sh

version="${1:-$(project_version)}"
arch=amd64

staging="$(mktemp -d)"
build_dir="$(mktemp -d)"
trap 'rm -rf "$staging" "$build_dir"' EXIT

stage_tree "$staging"

installed_kb="$(du -ks "$staging" | cut -f1)"

install -d "$staging/DEBIAN"
cat > "$staging/DEBIAN/control" <<EOF
Package: trackurtime
Version: $version
Section: utils
Priority: optional
Architecture: $arch
Depends: libgtk-3-0, libayatana-appindicator3-1, libxss1, libkeybinder-3.0-0
Installed-Size: $installed_kb
Maintainer: Dongtaes <ardanazimatalay@gmail.com>
Description: Personal time tracker with nested tasks and a tray timer
 Tracks time against a tree of tasks of any depth, with stopwatch, countdown
 and Pomodoro timers, recorded breaks, idle detection, weekly reports and
 CSV/JSON export. Elapsed time is derived from timestamps, so suspending the
 machine mid-session does not lose time.
EOF

echo '2.0' > "$build_dir/debian-binary"

# --sort=name and a fixed mtime make the archive reproducible: two builds of
# the same source produce byte-identical packages.
tar_common=(--sort=name --owner=root --group=root --numeric-owner
            --mtime=@0 --format=gnu)

( cd "$staging" && tar "${tar_common[@]}" -czf "$build_dir/control.tar.gz" \
    -C DEBIAN . )
( cd "$staging" && tar "${tar_common[@]}" -czf "$build_dir/data.tar.gz" \
    --exclude=./DEBIAN . )

mkdir -p dist
output="dist/trackurtime_${version}_${arch}.deb"
rm -f "$output"

# Member order matters: dpkg requires debian-binary first.
ar rcD "$output" \
  "$build_dir/debian-binary" \
  "$build_dir/control.tar.gz" \
  "$build_dir/data.tar.gz"

echo "Built $output ($(du -h "$output" | cut -f1))"
echo "Install with: sudo apt install ./$output"
```

Note the single `trap` now covering both temporary directories: the original file set `trap` twice, and the second call silently replaced the first.

- [ ] **Step 5: Run the verification to confirm it passes**

Run: `./tool/package_deb.sh && ./tool/verify_packages.sh dist/trackurtime_0.1.0_amd64.deb`
Expected: PASS — every check `ok`, ending `all checks passed`.

- [ ] **Step 6: Confirm reproducibility survived the refactor**

```bash
./tool/package_deb.sh && sha256sum dist/trackurtime_0.1.0_amd64.deb > /tmp/deb.sha
./tool/package_deb.sh && sha256sum -c /tmp/deb.sha
```

Expected: `OK`. If it fails, the metainfo rendering has introduced a timestamp or an unstable ordering — `render_metainfo` must be deterministic.

- [ ] **Step 7: Commit**

```bash
git add tool/lib/stage_tree.sh tool/verify_packages.sh tool/package_deb.sh
git commit -m "feat(packaging): one staging tree for the native packages, and a verifier"
```

---

### Task 4: The RPM

**Files:**
- Create: `tool/package_rpm.sh`
- Modify: `tool/verify_packages.sh` (add `verify_rpm`, dispatch to it)

**Interfaces:**
- Consumes: `project_version`, `changelog_section`, `changelog_date`, `stage_tree`.
- Produces: `dist/trackurtime-<version>-1.x86_64.rpm`.

- [ ] **Step 1: Write the failing verification**

In `tool/verify_packages.sh`, add `verify_rpm` after `verify_deb`:

```bash
verify_rpm() {
  local rpm="$1"
  echo "rpm: $rpm"
  if ! command -v rpm >/dev/null 2>&1; then
    echo "  skip rpm (rpm not installed)"
    return 0
  fi

  local root abs
  root="$(mktemp -d)"
  abs="$(readlink -f "$rpm")"
  ( cd "$root" && rpm2cpio "$abs" | cpio -idm --quiet )
  assert_native_tree "$root" "rpm"

  assert "rpm: the version matches pubspec.yaml" \
    "$([[ "$(rpm -qp --queryformat '%{VERSION}' "$rpm" 2>/dev/null)" == "$(project_version)" ]] && echo yes || echo no)"
  assert "rpm: the licence is stated" \
    "$([[ "$(rpm -qp --queryformat '%{LICENSE}' "$rpm" 2>/dev/null)" == "GPL-3.0-or-later" ]] && echo yes || echo no)"

  local requires; requires="$(rpm -qp --requires "$rpm" 2>/dev/null)"
  local soname missing=0
  # Dependencies are matched by soname, not by distribution package name.
  # That is what makes a package built on the Ubuntu runner installable on
  # Fedora, and it is worth asserting rather than assuming.
  for soname in libgtk-3.so.0 libayatana-appindicator3.so.1 \
                libkeybinder-3.0.so.0 libXss.so.1 libX11.so.6; do
    grep -q "$soname" <<< "$requires" || { echo "         missing: $soname"; missing=1; }
  done
  assert "rpm: all five runtime sonames are required" \
    "$([[ $missing -eq 0 ]] && echo yes || echo no)"

  # libdartjni.so declares NEEDED libjvm.so. Unfiltered, the automatic
  # dependency generator turns that into a requirement no desktop Fedora
  # can satisfy, and the package simply refuses to install.
  assert "rpm: libjvm.so is not required" \
    "$(grep -q 'libjvm' <<< "$requires" && echo no || echo yes)"

  # The bundled libraries require each other. If they leak into the
  # package's requires while being excluded from its provides, the result
  # is unsatisfiable.
  assert "rpm: no bundled soname leaked into requires" \
    "$(grep -qE 'libapp\.so|libflutter_linux_gtk\.so|_plugin\.so' <<< "$requires" && echo no || echo yes)"

  local provides; provides="$(rpm -qp --provides "$rpm" 2>/dev/null)"
  assert "rpm: the bundled libraries are not advertised system-wide" \
    "$(grep -qE 'libflutter_linux_gtk\.so|_plugin\.so' <<< "$provides" && echo no || echo yes)"

  rm -rf "$root"
}
```

Change the dispatch line from `*.rpm) echo "rpm: $target — no verifier yet" ;;` to `*.rpm) verify_rpm "$target" ;;`.

- [ ] **Step 2: Run it to verify it fails**

Run: `./tool/verify_packages.sh dist/trackurtime-0.1.0-1.x86_64.rpm`
Expected: FAIL — `nothing in dist/ to verify`, or a missing-file error. No rpm exists yet.

- [ ] **Step 3: Install rpmbuild**

```bash
sudo dnf install -y rpm-build
command -v rpmbuild
```

- [ ] **Step 4: Write `tool/package_rpm.sh`**

```bash
#!/usr/bin/env bash
# Builds an .rpm from the release bundle.
#
# Unlike the .deb, this shells out to rpmbuild. A .deb is an ar archive of
# three members and is cheap to assemble by hand; an RPM is a custom binary
# header plus a compressed cpio payload, and hand-rolling it would be a large
# amount of fragile code to avoid a tool Fedora ships natively and Ubuntu
# provides as `apt-get install rpm`.
#
#   ./tool/package_rpm.sh [VERSION]
#
# Output: dist/trackurtime-<version>-1.x86_64.rpm
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

source tool/lib/version.sh
source tool/lib/changelog.sh
source tool/lib/metainfo.sh
source tool/lib/stage_tree.sh

if ! command -v rpmbuild >/dev/null 2>&1; then
  echo "rpmbuild not found. Install it:" >&2
  echo "  sudo dnf install rpm-build      # Fedora" >&2
  echo "  sudo apt-get install rpm        # Debian/Ubuntu" >&2
  exit 1
fi

version="${1:-$(project_version)}"
release=1
arch=x86_64

topdir="$(mktemp -d)"
# Deliberately not named buildroot: the spec below also refers to rpm's own
# %{buildroot}, and two different things under one name in one file is how
# the wrong one gets edited.
stagedir="$(mktemp -d)"
trap 'rm -rf "$topdir" "$stagedir"' EXIT

stage_tree "$stagedir"

# rpm wants the changelog date as "Tue Aug 25 2026".
changelog_rpm_date="$(date -u -d "$(changelog_date "$version")" '+%a %b %d %Y')"
changelog_entries="$(changelog_section "$version" | sed -n 's/^- /- /p')"

mkdir -p "$topdir"/{BUILD,RPMS,SOURCES,SPECS,SRPMS}
spec="$topdir/SPECS/trackurtime.spec"

cat > "$spec" <<EOF
# Generated by tool/package_rpm.sh. Do not edit by hand.

# The Flutter bundle ships shared objects it did not build. rpmbuild would
# otherwise try to create build-id symlinks for each of them and fail on
# duplicate or absent build-ids.
%define _build_id_links none

# The bundled libraries are private to this application. Advertising them
# system-wide would let another package depend on our copy of Flutter.
%global __provides_exclude_from ^/opt/trackurtime/.*\$

# The same libraries require each other, and libdartjni.so declares
# NEEDED libjvm.so, which no desktop Fedora can satisfy. Automatic
# generation stays on otherwise, because it is what carries the glibc
# version floor the build host establishes.
%global __requires_exclude ^(libapp\\.so.*|libflutter_linux_gtk\\.so.*|lib.*_plugin\\.so.*|libjvm\\.so.*)\$

Name:           trackurtime
Version:        $version
Release:        $release%{?dist}
Summary:        Personal time tracker with nested tasks and a tray timer

License:        GPL-3.0-or-later
URL:            https://github.com/Dongtaes/trackurtime
BuildArch:      $arch

# libXss and libX11 are opened with dlopen by the X11 idle monitor, so they
# appear in no NEEDED entry and automatic generation misses them. Without
# these two lines the package installs cleanly and idle detection silently
# does nothing.
Requires:       libXss.so.1()(64bit)
Requires:       libX11.so.6()(64bit)

%description
Tracks time against a tree of tasks of any depth, with stopwatch, countdown
and Pomodoro timers, recorded breaks, idle detection, weekly reports and
CSV/JSON export. Elapsed time is derived from timestamps, so suspending the
machine mid-session does not lose time.

%install
cp -a $stagedir/. %{buildroot}/

%files
/opt/trackurtime
/usr/bin/trackurtime
/usr/share/applications/dev.dongtaes.trackurtime.desktop
/usr/share/metainfo/dev.dongtaes.trackurtime.metainfo.xml
/usr/share/icons/hicolor/*/apps/trackurtime.png
# Listed as a plain file rather than %license: %license relocates into
# rpm's own versioned docdir, which would move it out from under the path
# the staging tree and the deb both put it at.
/usr/share/doc/trackurtime/copyright

%changelog
* $changelog_rpm_date Dongtaes <ardanazimatalay@gmail.com> - $version-$release
$changelog_entries
EOF

rpmbuild -bb "$spec" --define "_topdir $topdir" --quiet

mkdir -p dist
output="dist/trackurtime-${version}-${release}.${arch}.rpm"
rm -f "$output"
cp "$topdir/RPMS/$arch/trackurtime-${version}-${release}"*".${arch}.rpm" "$output"

echo "Built $output ($(du -h "$output" | cut -f1))"
echo "Install with: sudo dnf install ./$output"
```

```bash
chmod +x tool/package_rpm.sh
```

- [ ] **Step 5: Build it and run the verification**

Run: `./tool/package_rpm.sh && ./tool/verify_packages.sh dist/trackurtime-0.1.0-1.x86_64.rpm`
Expected: PASS on every check.

If `all five runtime sonames are required` fails naming `libgtk-3.so.0`, the `__requires_exclude` regex is too broad — it must match only the bundled sonames and `libjvm`, never a system library.

- [ ] **Step 6: Install it for real**

```bash
sudo dnf install -y ./dist/trackurtime-0.1.0-1.x86_64.rpm
trackurtime ping || echo "no instance running (expected)"
trackurtime &
sleep 3 && trackurtime ping   # expect: pong
trackurtime quit
```

A package that passes every structural check and does not launch has taught you nothing. This is the step that finds what the checks do not cover — it is how the `quit` bug was found in the deb.

- [ ] **Step 7: Commit**

```bash
git add tool/package_rpm.sh tool/verify_packages.sh
git commit -m "feat(packaging): an RPM, with the bundle's private libraries kept private"
```

---

### Task 5: The AppImage carries the metadata too

**Files:**
- Modify: `tool/package_appimage.sh`
- Modify: `tool/verify_packages.sh` (add `verify_appimage`, dispatch to it)

**Interfaces:**
- Consumes: `project_version`, `render_metainfo`, `validate_metainfo`.
- Produces: `dist/TrackUrTime-<version>-x86_64.AppImage`, now containing `usr/share/metainfo/dev.dongtaes.trackurtime.metainfo.xml`.

- [ ] **Step 1: Write the failing verification**

In `tool/verify_packages.sh`, add after `verify_rpm`:

```bash
verify_appimage() {
  local image="$1"
  echo "AppImage: $image"
  local work abs
  work="$(mktemp -d)"
  abs="$(readlink -f "$image")"
  # --appimage-extract rather than mounting: FUSE is unavailable in
  # containers and on CI runners, which is where this runs most often.
  ( cd "$work" && "$abs" --appimage-extract >/dev/null 2>&1 )
  local root="$work/squashfs-root"

  # An AppDir puts the whole bundle under usr/bin beside an AppRun, rather
  # than in /opt with a symlink. The format dictates it, so the native-tree
  # assertions do not apply here.
  assert_bundle "$root/usr/bin" "AppImage"
  assert "AppImage: AppRun is present and executable" \
    "$([[ -x "$root/AppRun" ]] && echo yes || echo no)"
  assert "AppImage: the desktop entry sits at the AppDir root" \
    "$([[ -f "$root/dev.dongtaes.trackurtime.desktop" ]] && echo yes || echo no)"
  assert "AppImage: the icon sits at the AppDir root" \
    "$([[ -f "$root/trackurtime.png" ]] && echo yes || echo no)"

  local metainfo="$root/usr/share/metainfo/dev.dongtaes.trackurtime.metainfo.xml"
  assert "AppImage: the metainfo is included" \
    "$([[ -f "$metainfo" ]] && echo yes || echo no)"
  if [[ -f "$metainfo" ]]; then
    assert "AppImage: the included metainfo validates" \
      "$(validate_metainfo "$metainfo" >/dev/null 2>&1 && echo yes || echo no)"
  fi

  # Inside an AppImage there is no /usr/bin/trackurtime on PATH, and %U
  # would be forwarded to the socket command parser as an argument.
  assert "AppImage: Exec is the bare binary name" \
    "$(grep -q '^Exec=trackurtime$' "$root/dev.dongtaes.trackurtime.desktop" && echo yes || echo no)"

  rm -rf "$work"
}
```

Change the dispatch line to `*.AppImage) verify_appimage "$target" ;;`.

- [ ] **Step 2: Run it to verify it fails**

Run: `./tool/package_appimage.sh && ./tool/verify_packages.sh dist/TrackUrTime-0.1.0-x86_64.AppImage`
Expected: FAIL on `the metainfo is included`. The rest already passes — Task 2 renamed the desktop file inside this script.

- [ ] **Step 3: Add the metainfo to the AppDir**

In `tool/package_appimage.sh`, after the `source` block is added at the top:

```bash
source tool/lib/version.sh
source tool/lib/changelog.sh
source tool/lib/metainfo.sh
```

and `version="${1:-$(grep '^version:' pubspec.yaml | awk '{print $2}' | cut -d+ -f1)}"` is replaced with:

```bash
version="${1:-$(project_version)}"
```

then insert immediately after the two `install -Dm644` lines that place the icon and desktop entry:

```bash
# appimaged and some software centres read metadata from inside the image,
# so it ships here too rather than only in the native packages.
metainfo="$appdir/usr/share/metainfo/dev.dongtaes.trackurtime.metainfo.xml"
install -d "$(dirname "$metainfo")"
render_metainfo > "$metainfo"
chmod 644 "$metainfo"
validate_metainfo "$metainfo" >/dev/null
```

- [ ] **Step 4: Run the verification to confirm it passes**

Run: `./tool/package_appimage.sh && ./tool/verify_packages.sh dist/TrackUrTime-0.1.0-x86_64.AppImage`
Expected: PASS on every check.

- [ ] **Step 5: Run the AppImage itself**

```bash
./dist/TrackUrTime-0.1.0-x86_64.AppImage &
sleep 3 && trackurtime ping   # expect: pong
trackurtime quit
```

- [ ] **Step 6: Verify all three artifacts together**

Run: `./tool/verify_packages.sh`
Expected: deb, rpm and AppImage sections all passing, ending `all checks passed`.

- [ ] **Step 7: Commit**

```bash
git add tool/package_appimage.sh tool/verify_packages.sh
git commit -m "feat(packaging): the AppImage ships the metainfo, and is verified like the rest"
```

---

### Task 6: The tagged release workflow

**Files:**
- Create: `.github/workflows/release.yml`
- Create: `tool/check_release_version.sh`
- Modify: `tool/test/lib_test.sh` (a check for the version gate)
- Modify: `CLAUDE.md` (the Packaging section only)

**Interfaces:**
- Consumes: `project_version`, `changelog_section`.
- Produces: `tool/check_release_version.sh <tag>` — exits 0 when `<tag>` equals `v` plus `project_version` and the changelog has a section for it; exits 1 with a message on stderr otherwise.

- [ ] **Step 1: Write the failing test**

Append to `tool/test/lib_test.sh`, before the final failure-count block:

```bash
echo "check_release_version.sh"
check "the matching tag is accepted" \
  "yes" \
  "$(./tool/check_release_version.sh "v$(project_version)" >/dev/null 2>&1 && echo yes || echo no)"

# A v0.2.0 tag producing trackurtime_0.1.0_amd64.deb is not noticed until
# someone reports a bug against the wrong build.
check_fails "a mismatched tag is refused" \
  ./tool/check_release_version.sh v9.9.9
check_fails "a tag without the leading v is refused" \
  ./tool/check_release_version.sh "$(project_version)"
```

- [ ] **Step 2: Run it to verify it fails**

Run: `./tool/test/lib_test.sh`
Expected: FAIL — `./tool/check_release_version.sh: No such file or directory` on the first of the three.

- [ ] **Step 3: Write `tool/check_release_version.sh`**

```bash
#!/usr/bin/env bash
# Refuses a release whose tag disagrees with pubspec.yaml, or whose version
# has no changelog section.
#
#   ./tool/check_release_version.sh v0.1.0
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

source tool/lib/version.sh
source tool/lib/changelog.sh

tag="${1:?usage: check_release_version.sh <tag>}"
expected="v$(project_version)"

if [[ "$tag" != "$expected" ]]; then
  echo "tag $tag does not match pubspec.yaml, which says $expected" >&2
  exit 1
fi

# changelog_section fails loudly on an absent or empty section. A release
# with empty notes is indistinguishable from the one before it.
changelog_section "$(project_version)" >/dev/null

echo "$tag matches pubspec.yaml and has release notes"
```

```bash
chmod +x tool/check_release_version.sh
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `./tool/test/lib_test.sh`
Expected: PASS on every check.

- [ ] **Step 5: Write `.github/workflows/release.yml`**

Pin both third-party actions to commit SHAs before committing — resolve each with `git ls-remote https://github.com/<owner>/<repo> refs/tags/<tag>` and substitute. A mutable tag on an action that holds a release-publishing token is the one supply-chain exposure this pipeline has.

```yaml
name: Release

on:
  push:
    tags: ['v*']

permissions:
  contents: write

jobs:
  release:
    # Not ubuntu-latest. The runner's glibc becomes the floor for every
    # artifact: 22.04 gives 2.35, which covers Ubuntu 22.04+, Debian 12+ and
    # Fedora 36+. On 24.04 the packages fail to start on Debian 12 with a
    # "GLIBC_2.38 not found" that reads like a corrupt download.
    runs-on: ubuntu-22.04

    steps:
      - uses: actions/checkout@<sha>  # v4.2.2

      - name: Install build dependencies
        run: |
          sudo apt-get update
          sudo apt-get install -y \
            clang cmake ninja-build pkg-config \
            libgtk-3-dev liblzma-dev \
            libayatana-appindicator3-dev libxss-dev libkeybinder-3.0-dev \
            rpm appstream

      - uses: subosito/flutter-action@<sha>  # v2.18.0
        with:
          # Pinned, not "stable". Artifacts built by a floating channel are
          # not reproducible.
          flutter-version: 3.47.1
          channel: stable
          cache: true

      - name: Fetch dependencies
        run: flutter pub get

      - name: Generate code
        # *.g.dart is gitignored, so nothing compiles without this — the
        # same mandatory step a fresh machine needs.
        run: dart run build_runner build --delete-conflicting-outputs

      - name: Check the tag against pubspec.yaml
        run: ./tool/check_release_version.sh "${GITHUB_REF_NAME}"

      - name: Analyze
        run: flutter analyze

      - name: Test
        run: flutter test

      - name: Build the release bundle
        # A Flutter tool bug: `file INSTALL cannot find
        # build/native_assets/linux` whenever build/ does not already exist,
        # which on a runner is every single run.
        run: |
          mkdir -p build/native_assets/linux
          flutter build linux --release

      - name: Package
        run: |
          ./tool/package_deb.sh
          ./tool/package_rpm.sh
          ./tool/package_appimage.sh

      - name: Verify the packages
        run: ./tool/verify_packages.sh

      - name: Extract the release notes
        id: notes
        run: |
          source tool/lib/version.sh
          source tool/lib/changelog.sh
          {
            echo 'body<<RELEASE_NOTES_EOF'
            changelog_section "$(project_version)"
            echo 'RELEASE_NOTES_EOF'
          } >> "$GITHUB_OUTPUT"
        shell: bash

      - uses: softprops/action-gh-release@<sha>  # v2.2.1
        with:
          body: ${{ steps.notes.outputs.body }}
          files: |
            dist/*.deb
            dist/*.rpm
            dist/*.AppImage
          fail_on_unmatched_files: true
```

- [ ] **Step 6: Check the workflow parses**

```bash
python3 -c "import yaml,sys; yaml.safe_load(open('.github/workflows/release.yml')); print('valid yaml')"
grep -n '<sha>' .github/workflows/release.yml
```

Expected: `valid yaml`, and **no** `<sha>` placeholders remaining. If any remain, resolve them before committing — an unpinned action here is the finding a reviewer should reject the task for.

- [ ] **Step 7: Update the Packaging section of CLAUDE.md**

Replace the existing "## Packaging" section with the following. Touch nothing else in the file — another session is editing the Android sections concurrently.

```markdown
## Packaging

```bash
flutter build linux --release
./tool/package_deb.sh          # dist/trackurtime_0.1.0_amd64.deb
./tool/package_rpm.sh          # dist/trackurtime-0.1.0-1.x86_64.rpm
./tool/package_appimage.sh     # dist/TrackUrTime-0.1.0-x86_64.AppImage
./tool/verify_packages.sh      # extracts all three and asserts the layout
```

`rpmbuild` is required for the RPM (`sudo dnf install rpm-build`, or
`apt-get install rpm`).

The deb and the rpm install the same tree, built once by
`tool/lib/stage_tree.sh`: `/opt/trackurtime` with a symlink at
`/usr/bin/trackurtime`, because the Flutter bundle requires its `data/` and
`lib/` directories to sit beside the binary. The AppImage cannot share that
tree — an AppDir puts the bundle under `usr/bin` beside an `AppRun` — so it
shares only the asset renderers.

`package_deb.sh` uses `ar` and `tar` rather than `dpkg-deb`, because a `.deb`
*is* an ar archive of three members in a fixed order, and requiring `dpkg`
would mean the Debian package could only be built on a Debian machine — this
is developed on Fedora, which has no `dpkg`. The tar invocations pin sort
order, ownership and mtime, so two builds of the same source are
byte-identical.

`package_rpm.sh` does shell out to `rpmbuild`, because an RPM is a custom
binary header plus a cpio payload rather than three files in an archive.
Three lines in the generated spec are load-bearing, and all three were found
by building the package rather than by reading documentation:

- `%global __requires_exclude` drops `libjvm.so`, which `libdartjni.so`
  declares as `NEEDED` and which no desktop Fedora can satisfy. Left in, the
  package refuses to install.
- `%global __provides_exclude_from ^/opt/trackurtime/.*$` stops the bundle
  advertising its private copy of Flutter to the whole system.
- `libXss.so.1` and `libX11.so.6` are declared by hand, because the X11 idle
  monitor `dlopen`s them and they therefore appear in no `NEEDED` entry.
  Without those two lines the package installs cleanly and idle detection
  silently does nothing.

`package_appimage.sh` downloads `appimagetool` to `build/tools` on first run
and falls back to `--appimage-extract` when FUSE is unavailable, which is the
normal case in a container.

All three ship the AppStream metainfo, rendered by `tool/lib/metainfo.sh` and
validated at package time — a malformed metainfo file does not break the
install, it just means the app never appears in a software centre.
`CHANGELOG.md` is the single source for its `<releases>` block and for the
GitHub Release body; a version with no changelog section fails the build.

Pushing a `v*` tag runs `.github/workflows/release.yml`, which builds on
**ubuntu-22.04** (glibc 2.35, so the artifacts run on Debian 12 and Fedora
36+), gates on the tag matching `pubspec.yaml`, runs the full test suite, and
attaches all three artifacts to a GitHub Release.

Structural checks are what `verify_packages.sh` is for; they are not a
substitute for launching the thing. Install the packaged binary and run it
before tagging — that is how the `quit` bug was found.
```

- [ ] **Step 8: Full local check before committing**

```bash
./tool/test/lib_test.sh
flutter analyze
flutter test
./tool/verify_packages.sh
```

Expected: all four clean. `flutter test` should report the same count as before this plan started — no Dart source was modified by any task here.

- [ ] **Step 9: Commit**

```bash
git add .github/workflows/release.yml tool/check_release_version.sh tool/test/lib_test.sh CLAUDE.md
git commit -m "feat(packaging): a tagged release workflow, gated on the version and its notes"
```

---

## Releasing, once this is done

```bash
# 1. Bump pubspec.yaml, add the CHANGELOG section for the new version.
# 2. Prove it locally.
./tool/test/lib_test.sh && flutter analyze && flutter test
mkdir -p build/native_assets/linux && flutter build linux --release
./tool/package_deb.sh && ./tool/package_rpm.sh && ./tool/package_appimage.sh
./tool/verify_packages.sh
# 3. Launch the packaged binary. Structural checks do not catch a quit bug.
# 4. Tag and push.
git tag v0.2.0 && git push origin v0.2.0
```
