#!/usr/bin/env bash
# Writes the files in assets/ into src/assets.blood, because Blood has no `go:embed`.
#
#   scripts/embed-assets.sh           writes the file
#   scripts/embed-assets.sh --check   fails when it is out of date
set -euo pipefail
cd "$(dirname "$0")/.."
target=src/assets.blood

generate() {
  echo '/// Generated from assets/ by scripts/embed-assets.sh. Change the files there, then run it again.'
  echo 'namespace labrig.assets'
  local entry name file text
  for entry in BOOTSTRAP:bootstrap.sh BASH_ALIASES:aliases.sh PWSH_ALIASES:aliases.ps1 CHECK:check.sh EQUIP:equip.sh; do
    name=${entry%%:*}
    file=assets/${entry#*:}
    # The added dot keeps the newline at the end, which $(...) would drop.
    text=$(cat "$file"; echo .)
    text=${text%.}
    case $text in *'"###'*) echo "$file holds the end mark of the raw string" >&2; exit 1 ;; esac
    # The backticks are part of the comment written, not a command.
    # shellcheck disable=SC2016
    printf '\n/// `%s`\npub const %s: str = r###"%s"###\n' "$file" "$name" "$text"
  done
}

if [ "${1-}" = --check ]; then
  generate | cmp -s - "$target" || { echo "$target is out of date: run scripts/embed-assets.sh" >&2; exit 1; }
else
  generate >"$target"
fi
