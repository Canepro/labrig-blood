#!/usr/bin/env bash
# Measures the Go labrig and the Blood one side by side: size, build time and run time.
#
#   scripts/bench.sh        everything, about a minute
#   scripts/bench.sh build  only size and build time
#   scripts/bench.sh run    only size and run time
#
# Run it on a quiet machine after scripts/check.sh. Every number is a median of wall times. Builds
# use caches of their own, so yours stay warm.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="${BLOOD_HOME:-$HOME/.blood}/bin:$PATH" GOTOOLCHAIN=go1.27.4 GOFLAGS="-mod=mod -buildvcs=false" LC_ALL=C
builds=${BUILDS:-3}   # clean builds of each kind
edits=${EDITS:-5}     # builds after a change
runs=${RUNS:-100}     # launches of each command
work=$(mktemp -d "${TMPDIR:-/tmp}/labrig-bench.XXXXXX")
trap 'chmod -R u+w "$work"; rm -rf "${work:?}"' EXIT

# both: the median and the fastest
both() { sort -n | awk '{ v[NR] = $1 } END { printf "%.1f (%.1f)", v[int((NR + 1) / 2)], v[1] }'; }
# ms COMMAND...: its wall time in milliseconds
ms() {
  local from=$EPOCHREALTIME
  "$@" >/dev/null 2>"$work/err" </dev/null || { cat "$work/err" >&2; exit 1; }
  local to=$EPOCHREALTIME
  local us=$((${to/./} - ${from/./}))
  printf '%d.%03d\n' $((us / 1000)) $((us % 1000))
}

cp -r "$(scripts/reference.sh --source)" "$work/go"
chmod -R u+w "$work/go"
mkdir "$work/blood"
cp -r src package.blood "$work/blood/"

go_build() { (cd "$work/go" && CGO_ENABLED=0 GOCACHE="$1" go build -trimpath -ldflags "-s -w" -o "$work/labrig-go" ./cmd/labrig); }
blood_build() { (cd "$work/blood" && blood --db "$1" build labrig.main -o "$work/labrig-blood"); }
go_check() { (cd "$work/go" && CGO_ENABLED=0 GOCACHE="$1" go vet ./...); }
blood_check() { (cd "$work/blood" && blood --db "$1" check); }
# A real change of the same line in both: the word printed before a launch.
edit() { sed -i -E "s/Starting[0-9]* /Starting$1 /" "$work/go/internal/cli/app.go" "$work/blood/src/cli.blood"; }

go_build "$work/warm-go"
blood_build "$work/warm-blood"

echo "## Size in bytes"
(cd "$work/go" && CGO_ENABLED=0 GOCACHE="$work/warm-go" go build -o "$work/labrig-go-plain" ./cmd/labrig)
printf 'Go, release flags\t%s\n' "$(stat -c %s "$work/labrig-go")"
printf 'Go, plain build\t%s\n' "$(stat -c %s "$work/labrig-go-plain")"
printf 'Blood\t%s\n' "$(stat -c %s "$work/labrig-blood")"
for which in go blood; do
  printf 'Needs, %s\t%s\n' "$which" "$(ldd "$work/labrig-$which" 2>/dev/null | awk '{ print $1 }' | tr '\n' ' ' || true)"
done

if [ "${1-}" != run ]; then
  echo; echo "## Build in ms: median of $builds clean builds and of $edits after a change, fastest in brackets"
  (cd "$work/go" && CGO_ENABLED=0 GOCACHE="$work/std-go" go build -trimpath std)
  for i in $(seq "$builds"); do
    ms go_build "$work/go.$i" >>"$work/clean-go"
    cp -r "$work/std-go" "$work/std.$i"
    ms go_build "$work/std.$i" >>"$work/clean-go-std"
    ms blood_build "$work/blood.$i" >>"$work/clean-blood"
    rm -rf "$work/go.$i" "$work/std.$i" "$work/blood.$i"
  done
  for i in $(seq "$edits"); do
    edit "$i"
    ms go_build "$work/warm-go" >>"$work/edit-go"
    ms blood_build "$work/warm-blood" >>"$work/edit-blood"
    edit "9$i"
    ms go_check "$work/warm-go" >>"$work/check-go"
    ms blood_check "$work/warm-blood" >>"$work/check-blood"
  done
  printf 'step\tGo\tBlood\n'
  printf 'clean, empty cache\t%s\t%s\n' "$(both <"$work/clean-go")" "$(both <"$work/clean-blood")"
  printf 'clean, standard library built\t%s\t(ships built)\n' "$(both <"$work/clean-go-std")"
  printf 'after a change\t%s\t%s\n' "$(both <"$work/edit-go")" "$(both <"$work/edit-blood")"
  printf 'check only, after a change (go vet, blood check)\t%s\t%s\n' "$(both <"$work/check-go")" "$(both <"$work/check-blood")"
  edit ''
  go_build "$work/warm-go"
  blood_build "$work/warm-blood"
fi

[ "${1-}" != build ] || exit 0

# A labctl that only prints a list, so that most of the time measured is labrig's own.
mkdir "$work/home"
list() {
  local i n=$1
  printf '['
  for i in $(seq "$n"); do
    [ "$i" = 1 ] || printf ','
    printf '{"id":"%024x","title":"lab-demo-%d","expiresIn":18295363,"status":{"stateEvents":[{"state":"CREATED"},{"state":"RUNNING"}]},"playground":{"name":"docker"},"pageUrl":"https://example.test/%d"}' "$i" "$i" "$i"
  done
  printf ']\n'
}
for n in 3 5000; do
  list "$n" >"$work/list.$n"
  printf '#!/bin/sh\nexec cat %s\n' "$work/list.$n" >"$work/labctl.$n"
  chmod +x "$work/labctl.$n"
done

echo; echo "## Run in ms: median of $runs launches taken in turns, and the fastest in brackets"
# The memory is that of the largest process, so for a short list it is the stand-in for labctl.
printf 'command\tGo\tBlood\tGo MiB\tBlood MiB\n'
measure() {
  local name=$1 list=$2 n=$runs which i
  shift 2
  [ "$list" = 3 ] || n=$((runs / 4))
  : >"$work/run-go"; : >"$work/run-blood"
  for ((i = 0; i < n; i++)); do
    for which in go blood; do
      ms env -i HOME="$work/home" PATH=/usr/bin:/bin LABRIG_LABCTL_BIN="$work/labctl.$list" "$work/labrig-$which" "$@" >>"$work/run-$which"
    done
  done
  for which in go blood; do
    env -i HOME="$work/home" PATH=/usr/bin:/bin LABRIG_LABCTL_BIN="$work/labctl.$list" /usr/bin/time -f %M -o "$work/kb-$which" "$work/labrig-$which" "$@" >/dev/null
  done
  printf '%s\t%s\t%s\t%s\t%s\n' "$name" "$(both <"$work/run-go")" "$(both <"$work/run-blood")" \
    "$(awk '{ printf "%.1f", $1 / 1024 }' "$work/kb-go")" "$(awk '{ printf "%.1f", $1 / 1024 }' "$work/kb-blood")"
}
for ((i = 0; i < runs; i++)); do ms env -i /bin/true; done | both | sed 's/^/(starting any program: /; s/$/)\n/'
measure "version" 3 version
measure "init bash" 3 init bash
measure "mise-config, full profile" 3 mise-config --with full
measure "setup, dry run" 3 setup
measure "ls, 3 sessions" 3 ls
measure "ls, 5,000 sessions" 5000 ls
