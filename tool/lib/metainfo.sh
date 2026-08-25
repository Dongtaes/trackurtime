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
    _render_bullets "$notes"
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
