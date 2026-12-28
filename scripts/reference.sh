#!/usr/bin/env bash
# Builds the Go labrig that this port is compared with into build/ref/labrig.
#
#   scripts/reference.sh            builds it, unless it is there already
#   scripts/reference.sh --source   prints the directory of its source, which is read-only
#
# It comes from the public module at a fixed commit, so the comparison never needs a checkout of
# Canepro/labrig and can't change one. The Go release is fixed too, because some messages come from
# Go's own library.
set -euo pipefail
cd "$(dirname "$0")/.."
commit=b3b41581d35c4510ee3aab0ed206a6cf00339b71
export GOTOOLCHAIN=go1.27.4 GOFLAGS=-mod=mod

if [ "${1-}" = --source ]; then
  go mod download -json "github.com/Canepro/labrig@$commit" | sed -n 's/^\t"Dir": "\(.*\)",$/\1/p'
  exit
fi
[ -x build/ref/labrig ] || GOBIN=$PWD/build/ref go install "github.com/Canepro/labrig/cmd/labrig@$commit"
