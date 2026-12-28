#!/usr/bin/env bash
# Measures the Go labrig and the Blood one side by side: size, build time and run time.
#
#   scripts/bench.sh build  size and build time, about a minute and a half
#   scripts/bench.sh run    size and run time, about half a minute
#   scripts/bench.sh        both
#
# Run it on a quiet machine after scripts/check.sh. Every number is a median. Builds use caches of
# their own that start empty. That matters: Blood has a cache in the project and one for the whole
# machine, and a change that this machine has built before comes back from the second in no time. Blood
# wants that cache outside any checkout, so TMPDIR has to be too.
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
# mib: the median of numbers in KiB, in MiB
mib() { sort -n | awk '{ v[NR] = $1 } END { printf "%.1f", v[int((NR + 1) / 2)] / 1024 }'; }
# ms COMMAND...: its wall time in milliseconds
ms() {
  local from=$EPOCHREALTIME
  "$@" >/dev/null 2>"$work/err" </dev/null || { cat "$work/err" >&2; exit 1; }
  local to=$EPOCHREALTIME
  local us=$((${to/./} - ${from/./}))
  printf '%d.%03d\n' $((us / 1000)) $((us % 1000))
}

# cost FILE COMMAND...: adds its wall time and its processor time to FILE, in seconds
cost() {
  local file=$1 TIMEFORMAT='%R %U %S'
  shift
  { time "$@" >/dev/null 2>"$work/err" </dev/null; } 2>>"$work/$file" || { cat "$work/err" >&2; exit 1; }
}
# costs FILE: the median wall time, the fastest, and the median processor time
costs() {
  local wall cpu
  wall=$(sort -n "$work/$1" | awk '{ v[NR] = $1 } END { printf "%.2f (%.2f)", v[int((NR + 1) / 2)], v[1] }')
  cpu=$(awk '{ print $2 + $3 }' "$work/$1" | sort -n | awk '{ v[NR] = $1 } END { printf "%.1f", v[int((NR + 1) / 2)] }')
  printf '%s, cpu %s' "$wall" "$cpu"
}

cp -r "$(scripts/reference.sh --source)" "$work/go"
chmod -R u+w "$work/go"
mkdir "$work/blood"
cp -r src package.blood "$work/blood/"

go_build() { (cd "$work/go" && CGO_ENABLED=0 GOCACHE="$1" go build -trimpath -ldflags "-s -w" -o "$work/labrig-go" ./cmd/labrig); }
# The Blood ones take the project's cache and the machine's.
blood_build() { (cd "$work/blood" && BLOOD_CACHE_DIR="$2" blood --db "$1" build labrig.main -o "$work/labrig-blood"); }
go_check() { (cd "$work/go" && CGO_ENABLED=0 GOCACHE="$1" go vet ./...); }
blood_check() { (cd "$work/blood" && BLOOD_CACHE_DIR="$2" blood --db "$1" check); }
blood_lint() { (cd "$work/blood" && export BLOOD_CACHE_DIR="$2" && blood --db "$1" check && blood --db "$1" lint); }
# A real change of the same line in both: the word printed before a launch.
edit() { sed -i -E "s/Starting[0-9]* /Starting$1 /" "$work/go/internal/cli/app.go" "$work/blood/src/cli.blood"; }

go_build "$work/warm-go"
blood_build "$work/warm-blood" "$work/machine" >/dev/null

echo "## Size in bytes"
(cd "$work/go" && CGO_ENABLED=0 GOCACHE="$work/warm-go" go build -o "$work/labrig-go-plain" ./cmd/labrig)
printf 'Go, release flags\t%s\n' "$(stat -c %s "$work/labrig-go")"
printf 'Go, plain build\t%s\n' "$(stat -c %s "$work/labrig-go-plain")"
printf 'Blood\t%s\n' "$(stat -c %s "$work/labrig-blood")"
for which in go blood; do
  printf 'Needs, %s\t%s\n' "$which" "$(ldd "$work/labrig-$which" 2>/dev/null | awk '{ print $1 }' | tr '\n' ' ' || true)"
done

if [ "${1-}" != run ]; then
  echo; echo "## Build in seconds: median of $builds first builds and of $edits after a change, fastest in brackets"
  for i in $(seq "$builds"); do
    cost first-go go_build "$work/go.$i"
    cost first-blood blood_build "$work/blood.$i" "$work/machine.$i"
    rm -rf "$work/go.$i" "$work/blood.$i" "$work/machine.$i"
  done
  for i in $(seq "$edits"); do
    # Go has one cache for all, so for it a new checkout is the same as a change.
    edit "7$i"
    cost checkout-go go_build "$work/warm-go"
    cost checkout-blood blood_build "$work/blood.$i" "$work/machine"
    rm -rf "$work/blood.$i"
    edit "$i"
    cost edit-go go_build "$work/warm-go"
    cost edit-blood blood_build "$work/warm-blood" "$work/machine"
    edit "9$i"
    cost check-go go_check "$work/warm-go"
    cost check-blood blood_check "$work/warm-blood" "$work/machine"
    edit "8$i"
    cost lint-blood blood_lint "$work/warm-blood" "$work/machine"
  done
  printf 'step\tGo\tBlood\n'
  printf 'first build, nothing cached\t%s\t%s\n' "$(costs first-go)" "$(costs first-blood)"
  printf 'new checkout, one line changed, built on this machine before\t%s\t%s\n' "$(costs checkout-go)" "$(costs checkout-blood)"
  printf 'after a change\t%s\t%s\n' "$(costs edit-go)" "$(costs edit-blood)"
  printf 'check and lint after a change (go vet; blood check, blood lint)\t%s\t%s\n' "$(costs check-go)" "$(costs lint-blood)"
  printf 'types only, after a change (blood check)\t-\t%s\n' "$(costs check-blood)"
  edit ''
  go_build "$work/warm-go"
  blood_build "$work/warm-blood" "$work/machine" >/dev/null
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

echo; echo "## Run in ms: median of $runs launches taken in turns ($((runs / 4)) of the long list), and the fastest in brackets"
# The memory is the median of 5 launches, and of the largest process: for a short list that is the
# stand-in for labctl.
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
  rm -f "$work/kb-go" "$work/kb-blood"
  for which in go blood go blood go blood go blood go blood; do
    env -i HOME="$work/home" PATH=/usr/bin:/bin LABRIG_LABCTL_BIN="$work/labctl.$list" /usr/bin/time -a -f %M -o "$work/kb-$which" "$work/labrig-$which" "$@" >/dev/null
  done
  printf '%s\t%s\t%s\t%s\t%s\n' "$name" "$(both <"$work/run-go")" "$(both <"$work/run-blood")" "$(mib <"$work/kb-go")" "$(mib <"$work/kb-blood")"
}
for ((i = 0; i < runs; i++)); do ms env -i /bin/true; done | both | sed 's/^/(starting any program: /; s/$/)\n/'
measure "version" 3 version
measure "init bash" 3 init bash
measure "mise-config, full profile" 3 mise-config --with full
measure "setup, dry run" 3 setup
measure "ls, 3 sessions" 3 ls
measure "ls, 5,000 sessions" 5000 ls
