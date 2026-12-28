#!/usr/bin/env bash
# Everything CI runs: the type and ownership check, the linter, the unit tests, a release build, and
# the comparison of the built program with the Go one.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="${BLOOD_HOME:-$HOME/.blood}/bin:$PATH"
pinned=$(sed -n 's/^ *toolchain: "\(.*\)"$/\1/p' package.blood)
blood --version | grep -qF "$pinned" || { echo "this needs Blood $pinned: run scripts/install-blood.sh" >&2; exit 1; }
if command -v shellcheck >/dev/null; then
  shellcheck scripts/*.sh tests/stub/labctl assets/bootstrap.sh
  shellcheck -s bash assets/aliases.sh
  shellcheck -s sh assets/check.sh assets/equip.sh
fi
scripts/embed-assets.sh --check

# only PATTERN FILE...: no other file of the program may name PATTERN. The compiler holds every
# function to the effects in its `needs`, and the package to the ones in package.blood. This holds
# each effect to its file, which neither of them does. It searches for names, so it stops a slip and
# not somebody who means to get around it.
only() {
  local pattern=$1 file
  shift
  while read -r file; do
    file=$(basename "$file" .blood)
    case " $* " in *" $file "*) ;; *) echo "src/$file.blood may not use $pattern" >&2; exit 1 ;; esac
  done < <(grep -rlP --include='*.blood' "$pattern" src | grep -v '_tests\.blood$')
}
only 'std\.(net|http)|sys\.Net' none
only 'sys\.(Process\b|spawn|command|IoChild)' process main
only 'sys\.Signal' pause main
only 'sys\.Fs\.' disk
# The library also reaches files through functions that don't have Fs in their name. process gets only
# the ones that look for labctl and start it.
only 'fs_ops|path\.resolve|sys\.AtomicFile|sys\.(?!(which|command|arg|spawn_io)\()[a-z]' disk
only 'sys\.which' process disk
only 'sys\.Fs\b' disk process cli main
only 'sys\.Stdio\b' cli process main
only 'sys\.Clock\b' cli disk main
only 'sys\.Env\b' cli disk process main

blood check
blood lint
mkdir -p build
scripts/reference.sh &
reference=$!
blood build labrig.main -o build/labrig &
build=$!
trap 'kill "$reference" "$build" 2>/dev/null || true' EXIT
blood test
wait "$reference"
wait "$build"
trap - EXIT
scripts/parity.sh build/ref/labrig build/labrig build/parity.tsv
