#!/usr/bin/env bash
# Runs the Go labrig and the Blood one on the same input and compares everything they do: standard
# output, errors, exit status, each labctl call with its arguments, the script sent to a playground,
# and the files left in HOME with their permissions.
#
#   scripts/parity.sh GO_BINARY BLOOD_BINARY [REPORT]
#
# The cases are split over PARITY_JOBS processes (4), each with a directory of its own.
#
# Nothing here can reach iximiuz. Both programs run with an empty environment, a PATH without the
# real labctl, and tests/stub/labctl in its place. REPORT gets one line per case.
set -euo pipefail
cd "$(dirname "$0")/.."
go=$(realpath "$1")
blood=$(realpath "$2")
report=$(realpath -m "${3:-/dev/null}")
stub=$PWD/tests/stub
jobs=${PARITY_JOBS:-4}
# Which cases this process runs: "K" of every "jobs". Empty in the one that starts the others.
shard=${PARITY_SHARD-}

work=$(mktemp -d "${TMPDIR:-/tmp}/labrig-parity.XXXXXX")
trap 'chmod -R u+w "$work" 2>/dev/null || true; rm -rf "${work:?}"' EXIT

# --- splitting the work -------------------------------------------------------------------------

# Another launch holds the lock for good, so both programs give up after their 15 seconds. They wait
# at the same time, each in a HOME of its own whose name is then taken out of the message.
gives_up_on_the_lock() {
  local which binary pids=()
  for which in go blood; do
    binary=${!which}
    (
      home=$work/lock-$which
      mkdir -p "$home/.cache/labrig" "$home/stub"
      echo '[]' >"$home/stub/list.json"
      exec 9>"$home/.cache/labrig/up.lock"
      flock 9
      # An old file is no reason to break a lock that is held.
      touch -d "1 hour ago" "$home/.cache/labrig/up.lock"
      code=0
      env -i PATH=/usr/bin:/bin HOME="$home" STUB_DIR="$home/stub" LABRIG_LABCTL_BIN="$stub/labctl" \
        "$binary" up -n x --max-slots 3 >"$home/said" 2>&1 9>&- || code=$?
      { sed "s#$home#HOME#g" "$home/said"; echo "exit $code"; cat "$home/stub/calls" 2>/dev/null || echo "no calls"; } >"$work/lock-$which.txt"
    ) &
    pids+=($!)
  done
  wait "${pids[@]}"
  cmp "$work/lock-go.txt" "$work/lock-blood.txt" && grep -q 'timed out' "$work/lock-blood.txt" && grep -q 'no calls' "$work/lock-blood.txt"
}

if [ -z "$shard" ]; then
  running=()
  for k in $(seq 0 $((jobs - 1))); do
    PARITY_SHARD=$k "$0" "$go" "$blood" "$work/report.$k" >"$work/said.$k" 2>&1 &
    running+=($!)
  done
  lock=0
  gives_up_on_the_lock >"$work/lock-said" 2>&1 || lock=1
  failed=0
  for pid in "${running[@]}"; do wait "$pid" || failed=1; done
  cat "$work"/said.*
  all=$work/all
  cat "$work"/report.* >"$all"
  if [ "$lock" = 0 ]; then printf 'same\t1\tup gives up on a lock that stays held\n' >>"$all"; else echo "NOT AS EXPECTED: giving up on the lock"; cat "$work/lock-said"; failed=1; fi
  echo "$(grep -c ^same "$all" || true) cases match, $(grep -c ^reworded "$all" || true) differ in wording only, $(grep -c ^sigpipe "$all" || true) differ as expected on SIGPIPE, $(grep -c ^different "$all" || true) unexpected results"
  cat "$all" >"$report"
  exit "$failed"
fi

fixture=$work/fixture
mkdir "$fixture"

# A PATH with only what the stub and the checks need, so a real labctl or mise can't be found.
mkdir "$work/bin"
for tool in bash cat mv sleep touch env sh true; do ln -s "$(type -P "$tool")" "$work/bin/$tool"; done
ln -s "$stub/labctl" "$work/bin/labctl"

matched=0
known=0
broken=0
: >"$report"

# --- fixtures -----------------------------------------------------------------------------------

# session ID TITLE PLAYGROUND STATE [EXPIRES_MS]
session() {
  printf '{"id":"%s","title":"%s","expiresIn":%s,"status":{"stateEvents":[{"state":"CREATED"},{"state":"%s"}]},"playground":{"name":"%s"},"pageUrl":"https://example.test/%s?a=1&b=2"}' \
    "$1" "$2" "${5:-18295363}" "$4" "$3" "$1"
}
# sessions SESSION... : a JSON list
sessions() { local IFS=,; printf '[%s]\n' "$*"; }

# fresh: empties the fixture. Files put in fixture/home become the HOME of the run.
fresh() {
  chmod -R u+w "$fixture"
  rm -rf "${fixture:?}"
  mkdir -p "$fixture/stub" "$fixture/home"
}
stubbed() { cat >"$fixture/stub/$1"; }

usual() {
  fresh
  sessions "$(session 6b1fef62a262bea85ec240e8 lab-demo ubuntu-26-04 RUNNING)" \
    "$(session 7c2aef62a262bea85ec240e9 ci-build docker RUNNING 45000)" \
    "$(session 8d3bef62a262bea85ec240ea '' k3s STOPPING 3600000)" | stubbed list.json
  echo newpg1234567890 | stubbed start.out
}
lone() {
  fresh
  sessions "$(session 6b1fef62a262bea85ec240e8 lab-demo ubuntu-26-04 RUNNING)" | stubbed list.json
  sessions | stubbed list-after.json
  echo newpg1234567890 | stubbed start.out
}

# --- running and comparing ----------------------------------------------------------------------

environment=()
signal=
output=
number=0
run_one() { # BINARY OUTDIR ARGS...
  local binary=$1 out=$2 code=0
  shift 2
  mkdir "$out"
  cp -a "$fixture" "$work/live"
  local vars=(PATH="$work/bin" HOME="$work/live/home" STUB_DIR="$work/live/stub" "${environment[@]}")
  if [ -n "$signal" ]; then
    env -i "${vars[@]}" "$binary" "$@" >"$out/stdout" 2>"$out/stderr" </dev/null &
    local pid=$!
    # Wait until the stub says it hangs, then stop labrig itself and not the stub.
    for _ in $(seq 100); do [ -e "$work/live/stub/hanging" ] && break; sleep 0.05; done
    [ -e "$work/live/stub/hanging" ] || { echo "the stub never got to hang: $*"; exit 1; }
    kill "-$signal" "$pid"
    wait "$pid" || code=$?
    local child
    child=$(cat "$work/live/stub/hanging")
    if [ "$child" != pause ]; then
      if kill -0 "$child" 2>/dev/null; then echo "labctl still runs" >"$out/child"; kill -9 "$child"; else echo "labctl is gone" >"$out/child"; fi
    fi
    # How often a noisy stub gets to speak before it is stopped is chance.
    sed -i '/^still busy$/d' "$out/stderr"
  elif [ "$output" = full ]; then
    env -i "${vars[@]}" "$binary" "$@" >/dev/full 2>"$out/stderr" </dev/null || code=$?
  elif [ "$output" = default ] || [ "$output" = ignore ]; then
    # Wait for the reader to close. Set SIGPIPE explicitly even if the parent shell ignores it.
    local pipe_fd
    exec {pipe_fd}> >(true)
    wait "$!"
    env -i "--$output-signal=PIPE" "${vars[@]}" "$binary" "$@" 1>&"$pipe_fd" 2>"$out/stderr" </dev/null || code=$?
    exec {pipe_fd}>&-
  elif [ "$output" = locked ]; then
    # Another process holds the launch lock for a second.
    mkdir -p "$work/live/home/.cache/labrig"
    flock "$work/live/home/.cache/labrig/up.lock" sleep 1 &
    local holder=$!
    while flock -n "$work/live/home/.cache/labrig/up.lock" true; do
      kill -0 "$holder" 2>/dev/null || { echo "the lock was gone before it was seen held: $*"; exit 1; }
      sleep 0.01
    done
    env -i "${vars[@]}" "$binary" "$@" >"$out/stdout" 2>"$out/stderr" </dev/null || code=$?
    if kill -0 "$holder" 2>/dev/null; then echo "started while locked" >"$out/lock"; else echo "waited" >"$out/lock"; fi
    wait "$holder"
  else
    env -i "${vars[@]}" "$binary" "$@" >"$out/stdout" 2>"$out/stderr" </dev/null || code=$?
  fi
  echo "$code" >"$out/exit"
  local trace
  for trace in calls stdin; do
    if [ -e "$work/live/stub/$trace" ]; then cp "$work/live/stub/$trace" "$out/"; fi
  done
  (cd "$work/live/home" && find . -printf '%P %y %m\n' | sort) >"$out/files"
  (cd "$work/live/home" && find . -type f -readable | sort | while read -r f; do echo "== $f"; cat "$f"; done) >"$out/contents"
  chmod -R u+w "$work/live"
  rm -rf "${work:?}/live"
}

# Go stops on the first write in both modes. Blood respects the parent's choice to ignore SIGPIPE.
expected_closed_pipe() {
  local ref=$work/go port=$work/blood
  diff -u <(echo 141) "$ref/exit" || return 1
  diff -u /dev/null "$ref/stderr" || return 1
  if [ "${1-}" = up ] && [ -e "$ref/calls" ]; then echo "Go called labctl before stopping"; return 1; fi
  # The ordinary comparison already checks every file in the default case.
  if [ "$output" = default ]; then return 0; fi
  case "$*" in
    "init bash" | mise-config | "ls --json")
      diff -u <(echo 1) "$port/exit" || return 1
      diff -u <(echo 'labrig: write /dev/stdout: broken pipe') "$port/stderr" || return 1 ;;
    ls | version | help | setup | "up docker -n x --no-equip --no-connect")
      diff -u <(echo 0) "$port/exit" || return 1
      diff -u /dev/null "$port/stderr" || return 1 ;;
    *) echo "No closed-pipe expectation for '$*'"; return 1 ;;
  esac
  # Only Blood gets past the "Starting" message. Check the whole call, including its arguments.
  local exclusions=(-x exit -x stderr)
  if [ "${1-}" = up ]; then
    diff -u <(echo '<playground><start><-q><--title><lab-x><docker>') "$port/calls" || return 1
    exclusions+=(-x calls)
  fi
  diff -rq "${exclusions[@]}" "$ref" "$port" >/dev/null
}

compare() { # EXPECT NAME ARGS...
  local expect=$1 name=$2 tries=0
  shift 2
  number=$((number + 1))
  if [ $((number % jobs)) != "$shard" ]; then
    environment=()
    signal=
    output=
    return
  fi
  while :; do
    rm -rf "${work:?}/go" "${work:?}/blood"
    run_one "$go" "$work/go" "$@"
    run_one "$blood" "$work/blood" "$@"
    local result=same
    diff -r "$work/go" "$work/blood" >"$work/diff" || result=different
    if [ "$output" = default ] || [ "$output" = ignore ]; then
      if ! expected_closed_pipe "$@" >>"$work/diff"; then
        result=different
      elif [ "$output" = ignore ]; then
        result=sigpipe
      fi
    fi
    if [ "$result" = different ] && [ "$expect" = reworded ]; then
      # Go refused the list, and Blood has to do the same with the same start of the message.
      sed -i -E 's/^(labrig: parse labctl JSON: ).+/\1/' "$work/go/stderr" "$work/blood/stderr"
      if [ "$(cat "$work/go/exit")" = 1 ] && diff -r "$work/go" "$work/blood" >"$work/diff"; then result=reworded; fi
    fi
    # The default title holds the minute, which can turn between the two runs.
    tries=$((tries + 1))
    { [ "$result" = different ] && [ "$expect" = same ] && [ -z "$output" ] && [ "$tries" -lt 2 ]; } || break
  done
  environment=()
  signal=
  output=
  # An unexpected match also fails the case. Keep the observed result in the diagnostic below.
  local reported=$result
  if [ "$result" != "$expect" ]; then reported=different; fi
  printf '%s\t%s\t%s\n' "$reported" "$(cat "$work/go/exit")" "$name" >>"$report"
  if [ "$result" = "$expect" ]; then
    if [ "$expect" = same ]; then matched=$((matched + 1)); else known=$((known + 1)); fi
    return
  fi
  broken=$((broken + 1))
  echo "NOT AS EXPECTED ($result, expected $expect): $name"
  head -20 "$work/diff" | sed 's/^/    /'
}
same() { compare same "$@"; }
# A list that both refuse, each in its own words after the same start, as docs/comparison.md says. It
# is an error when anything else differs, and also when nothing does, so that page stays true.
reworded() { compare reworded "$@"; }

# --- cases --------------------------------------------------------------------------------------

usual
same "no arguments"
for a in help -h --help version --version -v; do same "$a" "$a"; done
same "unknown command" frobnicate
same "unknown command with quotes, a tab and an accent" $'a "b"\té'
for c in up equip check ssh ls down catalog init mise-config setup; do
  same "$c -h" "$c" -h
  same "$c --help" "$c" --help
  same "$c with an unknown flag" "$c" --bogus
  same "$c with bad flag syntax" "$c" ---x
  same "$c with -=x" "$c" -=x
  environment=("LABRIG_DEFAULT_WITH=k8s,dev")
  same "$c -h with default profiles" "$c" -h
done
same "alias list" list
same "alias cat" cat
same "alias rm without a name" rm
same "alias destroy without a name" destroy

for sh in bash zsh pwsh powershell BASH " zsh "; do
  same "init '$sh'" init "$sh"
  same "init '$sh' --no-kube" init "$sh" --no-kube
done
same "init with nothing" init
same "init fish" init fish
same "init with two shells" init bash zsh
same "init bash --" init bash --
same "init --no-kube=false" init --no-kube=false bash
same "init --no-kube=maybe" init bash --no-kube=maybe

for p in "" core k8s dev iac ops full k8s,dev iac,ops,core " K8S , dev ,," full,k8s; do same "mise-config --with '$p'" mise-config --with "$p"; done
same "mise-config --with nope" mise-config --with nope
same "mise-config --with='a\"b'" mise-config '--with=a"b'
for pg in k3s k0s k8s-omni k3s-bare docker ubuntu K8S; do same "mise-config --playground $pg" mise-config --playground "$pg"; done
same "mise-config with a bad playground" mise-config --playground 'a b'
same "mise-config with an ignored argument" mise-config extra --with nope
environment=(LABRIG_DEFAULT_WITH=ops)
same "mise-config with default profiles" mise-config
environment=(LABRIG_DEFAULT_WITH=ops)
same "mise-config with a flag over the default" mise-config --with iac

fresh
same "setup" setup
same "setup --with full" setup --with full
same "setup --with nope" setup --with nope
ln -s "$(type -P true)" "$work/bin/mise"
same "setup with mise installed" setup
rm "$work/bin/mise"
environment=(HOME=)
same "setup without HOME" setup
environment=(XDG_CONFIG_HOME=/x//y/../z/)
same "setup with XDG_CONFIG_HOME" setup
same "setup --apply" setup --apply
same "setup --apply=false" setup --apply=false
mkdir -p "$fixture/home/.config/mise/conf.d"
printf '# mine\n"kubectl" = "1.30"\n "jq"= "1.6" # pinned\n"odd\n"empty" = ""\n"kubectl" = "9"\nplain = "1"\n' >"$fixture/home/.config/mise/conf.d/labrig.toml"
chmod 640 "$fixture/home/.config/mise/conf.d/labrig.toml"
printf '# user owned\n' >"$fixture/home/.config/mise/config.toml"
same "setup --apply over an earlier config" setup --with iac --apply
chmod 666 "$fixture/home/.config/mise/conf.d/labrig.toml"
same "setup --apply keeps open permissions" setup --apply
mv "$fixture/home/.config/mise/conf.d/labrig.toml" "$fixture/home/real.toml"
ln -s ../../../real.toml "$fixture/home/.config/mise/conf.d/labrig.toml"
same "setup --apply over a symlink" setup --apply
fresh
mkdir -p "$fixture/home/.config/mise/conf.d/labrig.toml"
same "setup --apply where the config is a directory" setup --apply
fresh
echo x >"$fixture/home/.config"
same "setup --apply below a file" setup --apply
fresh
mkdir "$fixture/home/.config"
chmod 500 "$fixture/home/.config"
[ "$(id -u)" = 0 ] || same "setup --apply in a read-only directory" setup --apply

usual
for pg in "" ubuntu ubuntu26 ubuntu24 ubuntu22 debian docker podman k3s K8S node go py k0s-x My_box.1; do
  same "up '$pg' --dry-run" up "$pg" --name t --dry-run
done
same "up --dry-run with the default title" up --dry-run
same "up --dry-run with every option" up k3s --dry-run -n Lab-X --with dev,iac --force --max-slots 3 -m m1 --user root --ide Zed
same "up --dry-run --no-equip" up docker --dry-run --no-equip -n x
same "up with a bad slug" up 'a;b'
same "up with a slug that is too long" up "$(printf 'a%.0s' $(seq 65))"
same "up with two playgrounds" up docker k3s
same "up --name with a space" up --name 'a b'
same "up --name without a value" up k3s --name
same "up -name without a value" up k3s -name
same "up --ide nope" up --ide nope
same "up --open --no-connect" up --open --no-connect
same "up --with nope" up --with nope
for n in -1 abc '' ' 5 ' +5 1_0 99999999999999999999; do same "up --max-slots '$n'" up -n t --dry-run "--max-slots=$n"; done
for n in -2 five ' 4 ' 0; do
  environment=(LABRIG_MAX_SLOTS="$n")
  same "up with LABRIG_MAX_SLOTS='$n'" up -n t --dry-run
done
environment=(LABRIG_DEFAULT_PLAYGROUND=k3s LABRIG_DEFAULT_WITH=dev)
same "up with a default playground" up -n t --dry-run
environment=(LABRIG_PROTECTED_PREFIXES="lab-ci-, repro-")
same "up refuses a protected title" up --name ci-1 --protect-prefix team-
environment=(LABRIG_PROTECTED_PREFIXES="ci-")
same "up refuses a title protected by the flag" up --name LAB-Team-1 --protect-prefix x-,Lab-Team-

same "up equips and connects" up k3s --name c1 --with dev
same "up with a machine and a user" up docker -m node-01 --user root --force
environment=(LABRIG_ALLOW_UNSUPPORTED=1)
same "up with LABRIG_ALLOW_UNSUPPORTED" up docker -n x --no-connect
same "up --no-connect" up docker -n x --no-connect
same "up --no-equip" up docker -n x --no-equip
same "up --open" up docker -n x --no-equip --open
echo ' https://example.test/pg ' | stubbed open.out
same "up --open prints the address" up docker -n x --no-equip --open
same "up --ide" up docker -n x --no-equip --ide CODE -m m2
same "up with single-dash flags" up k3s -name box1 -max-slots 5 -no-connect -no-equip
same "up below the slot limit takes the lock" up -n x --max-slots 9 --no-equip --no-connect
same "up at the slot limit" up -n x --max-slots 3
same "up --max-slots 0 over the environment" up -n x --max-slots 0 --no-equip --no-connect
mkdir "$fixture/home/.cache"
chmod 500 "$fixture/home/.cache"
[ "$(id -u)" = 0 ] || same "up when the lock directory can't be made" up -n x --max-slots 9
chmod 700 "$fixture/home/.cache"
echo x >"$fixture/home/.cache/labrig"
same "up when the lock directory is a file" up -n x --max-slots 9
usual
mkdir -p "$fixture/home/.cache/labrig/up.lock"
same "up when the lock is a directory" up -n x --max-slots 9

usual
printf 'warning: slow\n\n  abc123  \n\n' | stubbed start.out
same "up takes the last line as the id" up -n x --no-equip --no-connect
printf ' \n' | stubbed start.out
same "up when labctl prints no id" up -n x --no-equip --no-connect
echo ' quota "used up" ' | stubbed start.err
echo 3 | stubbed start.code
same "up when the start fails" up docker -n x
usual
echo 7 | stubbed shell.code
same "up when the shell ends with 7" up docker -n x --no-equip
same "ssh when the shell ends with 7" ssh demo
usual
printf 'installing\n' | stubbed ssh.out
printf '[labrig] Unsupported distro detected: Alpine Linux (musl libc).\n' | stubbed ssh.err
echo 2 | stubbed ssh.code
same "up on an unsupported distro" up alpine -n x
same "equip on an unsupported distro" equip demo
printf 'Error: invalid machine option\n' | stubbed ssh.err
same "up when labctl ends with 2 for its own reason" up docker -n x
same "equip when labctl ends with 2 for its own reason" equip demo
same "check when labctl ends with 2" check demo
rm "$fixture/stub/ssh.code"
echo 15 | stubbed ssh.kill
same "equip when labctl dies from a signal" equip demo
rm "$fixture/stub/ssh.kill"
touch "$fixture/stub/ssh.deaf"
same "equip when labctl never reads the script" equip demo

usual
same "equip by title" equip lab-demo
same "equip by short title and options" equip demo -m m1 --user u1 --with ops --force
same "equip --dry-run" equip demo --dry-run --with k8s
same "equip the only free one" equip --protect-prefix ci-
same "equip with several to choose from" equip
environment=(LABRIG_PROTECTED_PREFIXES=ci-)
same "equip refuses a protected session" equip ci-build --protect-prefix team-
same "equip an untitled one adds k8s" equip k3s
same "equip an unknown one" equip nope
same "equip with two names" equip a b
same "equip --protect-prefix without a value" equip lab-demo --protect-prefix

# What the check script really prints here, for a report with real paths.
lone
same "check with no answer" check
sed "s/@SPECS@/$(printf 'jq|core\nyq|core\nrg|core\nfd|core\nbat|core\neza|core\nfzf|core\nzoxide|core\ngh|core\nstarship|core\n' | base64 -w0)/" assets/check.sh |
  env -i HOME=/nonexistent PATH="$PATH" sh -s | stubbed ssh.out
same "check with a real answer" check
{ printf 'META|mise|/m\nMETA|conf|present|/c\nMETA|aliases|missing|/a\nMETA|new|thing|more|fields\n\nnoise\n'
  for t in jq yq rg fd bat eza fzf zoxide gh starship; do printf '  TOOL|%s|core|installed|mise|/m/%s  \r\n' "$t" "$t"; done; } | stubbed ssh.out
same "check with every tool" check demo -u me
same "check --all on an answer for core" check --all
for bad in 'META|mise|a|b' 'META|conf|x' 'META|x' 'TOOL|jq|core|installed' 'TOOL|jq|core|installed|system|/jq|x' 'TOOL|bogus|core|installed|system|/x' \
  'TOOL|jq|ops|installed|system|/x' 'TOOL|jq|core|maybe|system|/x' 'TOOL|jq|core|installed|apt|/x' 'TOOL|jq|core|installed|mise|-' \
  'TOOL|jq|core|missing|-|/x' 'TOOL|jq|core|installed|system|/usr/bin/jq'; do
  echo "$bad" | stubbed ssh.out
  same "check with the line $bad" check
done
printf 'TOOL|jq|core|missing|-|-\nTOOL|jq|core|missing|-|-\n' | stubbed ssh.out
same "check with a doubled line" check

usual
for q in demo LAB-DEMO 6b1fef62a262bea85ec240e8 6B1F 7c ci k3s "" nope lab-; do same "ssh '$q'" ssh "$q"; done
same "ssh with a machine and a user" ssh demo -m m1 -u u1
same "ssh with nothing" ssh
same "ssh with two names" ssh a b
same "ssh --user without a value" ssh demo --user
sessions "$(session aa1 lab-x docker RUNNING)" "$(session aa2 LAB-X docker RUNNING)" "$(session aa3 x docker RUNNING)" "$(session aa4 x docker RUNNING)" "$(session b lab-y docker RUNNING)" "$(session b2 lab-y docker RUNNING)" | stubbed list.json
for q in x y aa lab-x b; do same "ssh '$q' among twins" ssh "$q"; done

usual
same "ls" ls
same "ls -a" ls -a
same "ls --json" ls --json
same "ls --max-slots 5" ls --max-slots 5
same "ls ignores arguments" ls extra --json
environment=(LABRIG_MAX_SLOTS=bad)
same "ls with a bad limit" ls
environment=(LABRIG_PROTECTED_PREFIXES=CI-)
same "ls shows protected sessions" ls --json --protect-prefix lab-
environment=(LABRIG_PROTECTED_PREFIXES=CI-)
same "ls shows the protected role" ls
for empty in '[]' null ' [ ] '; do
  echo "$empty" | stubbed list.json
  same "ls of $empty" ls
  same "ls --json of $empty" ls --json
  same "ls --max-slots 2 of $empty" ls --max-slots 2
done
cat <<'E' | stubbed list.json
[{"ID":"caps1","Title":"é日本 <b>&\u2028\"\\","PLAYGROUND":{"name":"x"},"expiresIn":59999},
 {"id":"short","title":"tab\there","status":{"machines":[{"state":"stopped"},{"state":" running "}]},"expiresIn":-5},
 {"id":"machines-only","status":{"stateEvents":[{"state":" "}],"machines":[{"state":"STOPPED"},{"state":""}]},"unknown":{"a":[1,2.5e3]}},
 {"id":"ended","title":"lab-ended","status":{"machines":[{"state":"STOPPED"},{"state":"DELETED"}]},"expiresIn":86400000},
 {"id":"nothing","title":null,"status":null,"playground":null,"machines":null}]
E
same "ls of odd sessions" ls --max-slots 9
same "ls --json of odd sessions" ls --json
for bad in '' '   ' '[{}]' '[null]' '[{"id":"  "}]' '[{"id":"a"},{"title":"b"}]'; do
  echo "$bad" | stubbed list.json
  same "ls of the bad list '$bad'" ls
done
for bad in '{' '[{"id":"a"}' '{"id":"a"}' '[1]' '[{"id":5}]' '[{"id":"a","expiresIn":1.5}]' '[{"id":"a","status":[]}]' '"x"' '[] x' \
  '[{"id":"a","status":{"stateEvents":[1,{"state":"RUNNING"}]}}]' '[{"id":"a","status":{"stateEvents":[{"state":9},{"state":"RUNNING"}]}}]'; do
  echo "$bad" | stubbed list.json
  reworded "ls of the malformed list '$bad' (other words after the same start)" ls
done
usual
echo 1 | stubbed list.code
echo ' not logged in ' | stubbed list.err
same "ls when labctl fails" ls
same "down when labctl fails" down demo
same "up with a limit when labctl fails" up -n x --max-slots 3

lone
same "down by title" down lab-demo
same "down by short title" down demo
same "down by id" down 6B1FEF62A262BEA85EC240E8
same "down --id with a prefix" down --id 6b1f
same "down --id that matches nothing" down --id zz
same "down --id with nothing" down --id ''
same "down --id and a name" down demo --id 6b
same "down with a prefix never matches" down 6b1f
same "down with nothing" down
same "down with two names" down a b
same "down with an empty name" down ' '
same "down demo --" down demo --
same "down with a flag after the name" down demo -protect-prefix ci-
same "down --protect-prefix without a value" down demo other --protect-prefix
environment=(LABRIG_PROTECTED_PREFIXES=LAB-)
same "down refuses a protected session" down demo --protect-prefix team-
environment=(LABRIG_PROTECTED_PREFIXES=ci-)
same "down --id refuses a protected session" down --id 6b --protect-prefix 'x-, lab-d'
echo 1 | stubbed destroy.code
echo gone | stubbed destroy.err
same "down when labctl refuses" down demo
rm "$fixture/stub/destroy.code"
sessions "$(session 6b1fef62a262bea85ec240e8 lab-demo ubuntu-26-04 STOPPING)" | stubbed list-after.1.json
same "down waits for a session that is stopping" down demo
sessions "$(session 6b1fef62a262bea85ec240e8 lab-demo ubuntu-26-04 DESTROYED)" | stubbed list-after.2.json
same "down accepts a session that ended" down demo
echo '[{"id":"6b1fef62a262bea85ec240e8"}]' | stubbed list-after.json
same "down gives up on an unknown state" down demo
echo | stubbed list-after.json
rm "$fixture/stub/list-after.1.json" "$fixture/stub/list-after.2.json"
same "down when the check afterwards fails" down demo
usual
sessions "$(session old111 lab-cluster k3s DESTROYED)" "$(session 6b1f44a2a262bea85e927d9c lab-cluster-prod k3s RUNNING)" "$(session dead1 lab-6b1f44a2a2 k3s DESTROYED)" | stubbed list.json
same "down never falls through to a longer title" down cluster
same "down never falls through to an id" down 6b1f44a2a2
same "down never destroys an ended session" down old111
sessions "$(session abc123 lab-first docker RUNNING)" "$(session abc999 lab-abc123 docker RUNNING)" | stubbed list.json
same "down refuses an id that is also a title" down abc123
same "down --id refuses an unclear prefix" down --id abc

usual
printf 'Available playgrounds:\n docker \n\nk3s\n' | stubbed catalog.out
same "catalog" catalog
same "catalog --filter" catalog --filter popular
same "catalog -f" catalog -f recent
same "catalog with a blank filter" catalog -f ' '
echo 1 | stubbed catalog.code
same "catalog when labctl fails" catalog

usual
for bin in "$work/bin/missing" missing ./labctl /etc/passwd /etc ' '; do
  environment=(LABRIG_LABCTL_BIN="$bin")
  same "ls with LABRIG_LABCTL_BIN='$bin'" ls
done
environment=(PATH=/nonexistent)
same "ls without labctl" ls
printf 'not a program' >"$work/bin/broken"
chmod +x "$work/bin/broken"
environment=(LABRIG_LABCTL_BIN="$work/bin/broken")
same "ls when labctl isn't a program" ls

# Being told to stop: labctl goes first, and the message says what state is left behind.
for s in INT TERM; do
  usual
  echo 30 | stubbed list.hang
  signal=$s
  # A background job of a script ignores Ctrl-C from the start, and both programs start to watch it again.
  same "SIG$s while labctl lists" ls
  usual
  echo 30 | stubbed ssh.hang
  signal=$s
  same "SIG$s while tools install" up docker -n x
  usual
  echo 4 | stubbed ssh.noisy
  signal=$s
  same "SIG$s while an install keeps printing" up docker -n x
  lone
  sessions "$(session 6b1fef62a262bea85ec240e8 lab-demo ubuntu-26-04 STOPPING)" | stubbed list-after.json
  touch "$fixture/stub/pause.mark"
  signal=$s
  same "SIG$s while a removal is confirmed" down demo
done

# Output that can't be written.
usual
for c in "init bash" "mise-config" "ls --json" "ls" "version" "help" "setup" "up docker -n x --no-equip --no-connect"; do
  read -ra words <<<"$c"
  output=full
  same "$c with output full" "${words[@]}"
  output=default
  same "$c with a closed pipe and default SIGPIPE" "${words[@]}"
  output=ignore
  compare sigpipe "$c with a closed pipe and SIGPIPE ignored" "${words[@]}"
done
output=locked
same "up waits for the launch lock" up -n x --max-slots 9 --no-equip --no-connect

[ "$broken" = 0 ]
