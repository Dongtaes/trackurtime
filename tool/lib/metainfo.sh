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

# Emits one <li>...</li> per Markdown bullet in $1, joining a bullet's
# wrapped continuation lines onto it first. CHANGELOG.md bullets are wrapped
# at the repo's prevailing prose width, so a renderer that only recognised
# lines starting with "- " silently truncated every multi-line bullet down
# to its first line -- well-formed XML, sentence fragments, and no
# validator error class covers "sentence fragment".
_render_bullets() {
  local notes="$1" li="" line stripped

  _flush_li() {
    [[ -n "$li" ]] || return 0
    printf '          <li>%s</li>\n' "$(printf '%s' "$li" | _xml_escape)"
    li=""
  }

  while IFS= read -r line; do
    if [[ "$line" == "- "* ]]; then
      _flush_li
      li="${line#- }"
    elif [[ -z "$line" || "$line" == "### "* ]]; then
      # A blank line or a heading ends the bullet it followed.
      _flush_li
    else
      # A continuation line: join onto the open bullet with a single space,
      # after stripping the wrap's leading indentation. Text before the
      # first bullet (li still empty) is dropped, as before.
      stripped="$(printf '%s' "$line" | sed -e 's/^[[:space:]]*//')"
      [[ -n "$li" ]] && li="$li $stripped"
    fi
  done <<< "$notes"
  _flush_li
}

# Note on error handling throughout this file: bash does NOT inherit errexit
# into a command substitution, so every failure inside `$(_render_releases)`
# is invisible to `set -e` at the call site -- the substitution simply runs to
# completion and reports the status of its last command. Two of this file's
# callers (tool/verify_packages.sh, tool/test/lib_test.sh) run without -e at
# all. So nothing here may rely on errexit: each step checks its own status
# and returns.
_render_releases() {
  local versions version date notes
  # Newest first, which is the order AppStream expects.
  if ! versions="$(grep -oP '^## \[\K[0-9]+\.[0-9]+\.[0-9]+(?=\])' CHANGELOG.md)"; then
    echo "CHANGELOG.md has no version headings to render" >&2
    return 1
  fi

  echo "  <releases>"
  while read -r version; do
    [[ -z "$version" ]] && continue
    # A heading missing its date used to render date="" beside an empty <ul>.
    # appstreamcli calls that a W:, validate_metainfo passes it, and the
    # release ships with no notes -- so it has to be fatal here instead.
    if ! date="$(changelog_date "$version")" || [[ -z "$date" ]]; then
      echo "cannot render <releases>: no date in the heading for $version" >&2
      return 1
    fi
    if ! notes="$(changelog_section "$version")" || [[ -z "$notes" ]]; then
      echo "cannot render <releases>: no notes for $version" >&2
      return 1
    fi
    echo "    <release version=\"$version\" date=\"$date\">"
    echo "      <description>"
    # The changelog is Markdown and AppStream descriptions are XML, so the
    # bullets are re-emitted as a <ul>. Anything that is not a bullet is
    # dropped: AppStream permits only <p>, <ul> and <ol> here, and a stray
    # "### Added" heading is a validation error rather than a formatting nit.
    echo "        <ul>"
    _render_bullets "$notes"
    echo "        </ul>"
    echo "      </description>"
    echo "    </release>"
  done <<< "$versions"
  echo "  </releases>"
}

render_metainfo() {
  local releases
  releases="$(_render_releases)" || return 1
  # awk rather than sed: the replacement is multi-line, and sed's handling
  # of embedded newlines differs between GNU and BSD.
  awk -v repl="$releases" '
    /<!--RELEASES-->/ { print repl; next }
    { print }
  ' "$_metainfo_template" || return 1
}

# appstreamcli is a hard requirement of packaging, not a nice-to-have.
# validate_metainfo used to return 0 when it was absent, so every caller
# downstream reported "valid" about a file nothing had looked at: a metainfo
# of literally `<component><id>unclosed` built a .deb and passed the whole
# verifier. A validator that cannot validate has not validated.
require_appstreamcli() {
  command -v appstreamcli >/dev/null 2>&1 && return 0
  echo "appstreamcli is required to validate the AppStream metainfo." >&2
  echo "  Fedora:        sudo dnf install appstream" >&2
  echo "  Debian/Ubuntu: sudo apt install appstream" >&2
  return 1
}

validate_metainfo() {
  local file="$1" output
  require_appstreamcli || return 1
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
