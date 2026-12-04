#!/usr/bin/env bash
# Tests runtime/templates/ui/webkit.sh (spec specs/webkit-pass.md, AC-1 to AC-3) against a stub
# project: its node_modules/playwright launches "WebKit" only once the stub CLI has "downloaded" it
# and "installed its system libraries", each step logged, so every path runs with no network, no
# apt and no browser. The real install and launch run in tests/ui-render-check-webkit.test.sh.
set -euo pipefail

repo_root=$(cd "$(dirname "$0")/.." && pwd)
source "$repo_root/tests/lib.sh"
script=${WEBKIT_SH:-"$repo_root/runtime/templates/ui/webkit.sh"} # WEBKIT_SH: a mutant run's copy
[ -x "$script" ] || fail "missing or not executable: $script"

work=$(mktemp -d)
# The stalled launch's detached child (state/detached.pid) is killed even when a check fails first.
cleanup() {
  local f
  for f in "$work"/*/state/detached.pid; do [ ! -f "$f" ] || kill "$(cat "$f")" 2>/dev/null || true; done
  # A run that go's own limit killed leaves its step and the step's timeout running (they have a
  # process group of their own): kill whatever still works inside $work.
  for f in /proc/[0-9]*/cwd; do
    case $(readlink "$f" 2>/dev/null) in "$work"/*) f=${f#/proc/} && kill -KILL "${f%/cwd}" 2>/dev/null || true ;; esac
  done
  rm -rf "$work"
}
trap cleanup EXIT

# project <dir> <installed version> [locked version]: a stub project. State files in <dir>/state:
#   browser, deps    present once "downloaded" / "installed"; launch needs both
#   fail-download, fail-deps, never-launches    make that step fail
#   stall-download, stall-deps, stall-launch    make that step print a line, then never return
#   stall-deps-ignores-term  the system-library install also ignores SIGTERM
#   exit124-download, exit137-deps    that step exits 124 / 137 on its own, at once
#   stall-launch-detached    the launch also leaves a detached child holding its output open
#   calls            one line per CLI call: its arguments and the PLAYWRIGHT_BROWSERS_PATH it saw
project() {
  local dir=$1 version=$2 locked=${3:-}
  mkdir -p "$dir/node_modules/playwright" "$dir/node_modules/.bin" "$dir/state"
  printf '{"name":"playwright","version":"%s"}\n' "$version" >"$dir/node_modules/playwright/package.json"
  cat >"$dir/node_modules/playwright/index.js" <<'EOF'
const fs = require('fs');
const path = require('path');
const state = path.join(__dirname, '..', '..', 'state');
const has = (f) => fs.existsSync(path.join(state, f));
exports.webkit = {
  launch: async () => {
    fs.appendFileSync(path.join(state, 'calls'), 'launch\n');
    if (has('stall-launch-detached')) {
      // A browser in its own process group, holding the launch's output open, as Playwright's is.
      const child = require('child_process').spawn('sleep', ['1000'], { detached: true, stdio: 'inherit' });
      fs.writeFileSync(path.join(state, 'detached.pid'), String(child.pid));
      child.unref();
    }
    if (has('stall-launch') || has('stall-launch-detached')) {
      console.log('launching webkit');
      await new Promise(() => setInterval(() => {}, 1e6));
    }
    if (!has('browser')) throw new Error("Executable doesn't exist at /fake/webkit-0/pw_run.sh");
    if (!has('deps') || has('never-launches')) throw new Error('Host system is missing dependencies to run browsers.');
    return { version: () => '26.6', close: async () => {} };
  },
};
EOF
  cat >"$dir/node_modules/.bin/playwright" <<'EOF'
#!/usr/bin/env bash
state=$(cd "$(dirname "$0")/../.." && pwd)/state
echo "cli $* PWB=${PLAYWRIGHT_BROWSERS_PATH-unset}" >>"$state/calls"
case "$*" in
  'install webkit')
    [ ! -e "$state/exit124-download" ] || { echo 'Downloading WebKit 26.6: worker timed out'; exit 124; }
    [ ! -e "$state/stall-download" ] || { printf 'Downloading WebKit 26.6 from https://example.com/webkit.zip\n|10%% of 90 MiB\r|20%% of 90 MiB\r'; sleep 1000; }
    [ ! -e "$state/fail-download" ] || { echo 'Error: Download failed: server returned code 403' >&2; exit 1; }
    touch "$state/browser" ;;
  'install-deps webkit')
    # A step that ignores SIGTERM (as a process busy closing a browser may): only the KILL after it ends it.
    [ ! -e "$state/stall-deps-ignores-term" ] || { trap '' TERM; echo 'Get:9 still going'; while :; do sleep 1; done; }
    [ ! -e "$state/exit137-deps" ] || { echo 'dpkg: killed'; exit 137; }
    [ ! -e "$state/stall-deps" ] || { echo 'Get:9 http://archive.example.com/ubuntu noble/main libgstreamer1.0-0'; sleep 1000; }
    [ ! -e "$state/fail-deps" ] || { echo 'E: Could not get lock /var/lib/dpkg/lock-frontend' >&2; exit 100; }
    touch "$state/deps" ;;
  *) echo "stub: unexpected: $*" >&2; exit 64 ;;
esac
EOF
  chmod +x "$dir/node_modules/.bin/playwright"
  if [ -n "$locked" ]; then
    printf '{"lockfileVersion":3,"packages":{"node_modules/playwright":{"version":"%s"}}}\n' "$locked" >"$dir/package-lock.json"
  fi
}

# Stubs for id and sudo, first on PATH: FAKE_UID is the user id, sudo works only with FAKE_SUDO=ok.
stubs="$work/stubs"
mkdir -p "$stubs"
# shellcheck disable=SC2016 # the stubs' own variables, expanded when they run
printf '#!/usr/bin/env bash\necho "${FAKE_UID:-0}"\n' >"$stubs/id"
# shellcheck disable=SC2016
printf '#!/usr/bin/env bash\n[ "${FAKE_SUDO:-}" = ok ] || exit 1\n[ "$1" != -n ] || shift\nexec "$@"\n' >"$stubs/sudo"
chmod +x "$stubs/id" "$stubs/sudo"
export PLAYWRIGHT_BROWSERS_PATH="$work/browsers"

# go <name> <project dir> <want exit> <text the output must name, or ''> [env…]: runs the script,
# with GO_OPTS before the project dir, under a limit of GO_LIMIT seconds (default 60).
go() {
  local name=$1 dir=$2 want=$3 needle=$4 rc=0
  shift 4
  # shellcheck disable=SC2086 # GO_OPTS is a list of options
  log=$(env "$@" PATH="$stubs:$PATH" timeout "${GO_LIMIT:-60}" "$script" ${GO_OPTS:-} "$dir" 2>&1 </dev/null) || rc=$?
  [ "$rc" = "$want" ] || { echo "$log" >&2; fail "$name: expected exit $want, got $rc"; }
  [ -z "$needle" ] || grep -qF -- "$needle" <<<"$log" || { echo "$log" >&2; fail "$name: output doesn't name '$needle'"; }
}
calls() { cat "$1/state/calls" 2>/dev/null || true; }

# AC-1: from nothing, download, then system libraries, then a launch that prints the version.
p="$work/fresh"
project "$p" 1.63.0 1.63.0
go "webkit-pass AC-1: a fresh install" "$p" 0 "WebKit 26.6 launches (Playwright 1.63.0)"
[ "$(grep -c '^cli install webkit' <(calls "$p"))" = 1 ] || { calls "$p" >&2; fail "webkit-pass AC-1: expected one download"; }
[ "$(grep -c '^cli install-deps webkit' <(calls "$p"))" = 1 ] || { calls "$p" >&2; fail "webkit-pass AC-1: expected one system-library install"; }
echo "ok - webkit-pass AC-1: a fresh install downloads WebKit, installs its libraries, launches it and prints its version"
# AC-1: run again with WebKit working: no download, no apt, still a launch check.
: >"$p/state/calls"
go "webkit-pass AC-1: a second run" "$p" 0 "WebKit 26.6 launches"
[ "$(calls "$p")" = launch ] || { calls "$p" >&2; fail "webkit-pass AC-1: a second run did more than a launch check"; }
echo "ok - webkit-pass AC-1: a second run only checks the launch: no download, no apt"
# AC-1: WebKit already downloaded, libraries already there (a GitHub runner after the Chromium step
# installed shared ones, or a later Playwright): no apt when the launch works after the download.
p="$work/libs-there"
project "$p" 1.63.0
touch "$p/state/deps"
go "webkit-pass AC-1: libraries already there" "$p" 0 "launches"
! grep -q '^cli install-deps' <(calls "$p") || { calls "$p" >&2; fail "webkit-pass AC-1: ran apt though WebKit launched after the download"; }
echo "ok - webkit-pass AC-1: no apt when WebKit launches after the download (no lockfile: the installed version is used)"

# AC-2: every way it can't make WebKit launch exits 2, naming the cause.
go "webkit-pass AC-2: no Playwright" "$work/empty" 2 "no project directory"
mkdir -p "$work/bare"
go "webkit-pass AC-2: no Playwright installed" "$work/bare" 2 "no Playwright installed"
p="$work/stale"
project "$p" 1.62.0 1.63.0
go "webkit-pass AC-2: a stale node_modules" "$p" 2 "the installed Playwright is 1.62.0 but package-lock.json pins 1.63.0"
[ -z "$(calls "$p")" ] || { calls "$p" >&2; fail "webkit-pass AC-2: a stale node_modules still launched or installed"; }
p="$work/blocked"
project "$p" 1.63.0 1.63.0
touch "$p/state/fail-download"
go "webkit-pass AC-2: the download fails" "$p" 2 "the WebKit download for Playwright 1.63.0 failed"
grep -qF 403 <<<"$log" || { echo "$log" >&2; fail "webkit-pass AC-2: the download failure doesn't carry the cause (403)"; }
p="$work/nosudo"
project "$p" 1.63.0 1.63.0
go "webkit-pass AC-2: not root, no passwordless sudo" "$p" 2 "need root or passwordless sudo" FAKE_UID=1000 FAKE_SUDO=no
! grep -q '^cli install-deps' <(calls "$p") || { calls "$p" >&2; fail "webkit-pass AC-2: tried apt without root or sudo"; }
p="$work/sudo"
project "$p" 1.63.0 1.63.0
go "webkit-pass AC-2 (contrast): not root, passwordless sudo" "$p" 0 "launches" FAKE_UID=1000 FAKE_SUDO=ok
p="$work/aptlock"
project "$p" 1.63.0 1.63.0
touch "$p/state/fail-deps"
go "webkit-pass AC-2: the system-library install fails" "$p" 2 "installing WebKit's system libraries failed"
grep -qF 'lock-frontend' <<<"$log" || { echo "$log" >&2; fail "webkit-pass AC-2: the apt failure doesn't carry its cause"; }
p="$work/broken"
project "$p" 1.63.0 1.63.0
touch "$p/state/never-launches"
go "webkit-pass AC-2: WebKit installed but won't launch" "$p" 2 "WebKit still won't launch"
echo "ok - webkit-pass AC-2: no project, no Playwright, a stale node_modules, a failed download, no root or sudo, a failed apt and a WebKit that won't launch each exit 2 naming the cause"

# webkit-time-limit (specs/webkit-time-limit.md): main's slow tier once hung in webkit.sh, most
# likely on a system-library install crawling at 149 kB/s under a 900 s limit, until the job's
# 15 minutes ran out. Now the whole run has one time limit (--time-limit <s>, default 300); a step
# still running at it is stopped and the run exits 2 naming the step, the limit and the step's last
# line. Each stalled case runs under go's own limit of its --time-limit plus 8 s (GO_LIMIT): a run
# still going then is killed, and the case fails. Measured with every CPU busy: 2.2 to 3.3 s, and
# 8.4 s for the step that ignores SIGTERM (the limit plus timeout's 5 s grace).
stalled() { # stalled <name> <flag> <text the output must name> [state files present]
  local name=$1 flag=$2 needle=$3 f
  shift 3
  p="$work/$flag"
  project "$p" 1.63.0 1.63.0
  for f in "$flag" "$@"; do touch "$p/state/$f"; done
  GO_LIMIT=11 GO_OPTS="--time-limit 3" go "webkit-time-limit AC-2: $name" "$p" 2 "$needle"
  grep -qF -- "within the time limit of 3 s" <<<"$log" || { echo "$log" >&2; fail "webkit-time-limit AC-2: $name: output doesn't name the time limit"; }
}
stalled "a stalled download" stall-download "the WebKit download for Playwright 1.63.0 didn't finish"
{ grep -qF "its last line: |20% of 90 MiB" <<<"$log" && ! grep -qF "10% of" <<<"$log"; } \
  || { echo "$log" >&2; fail "webkit-time-limit AC-2: a stalled download: output doesn't carry the step's last progress update alone"; }
stalled "a stalled system-library install" stall-deps "installing WebKit's system libraries didn't finish" browser
grep -qF "libgstreamer1.0-0" <<<"$log" || { echo "$log" >&2; fail "webkit-time-limit AC-2: a stalled system-library install: output doesn't carry the step's last line"; }
stalled "a system-library install that ignores SIGTERM" stall-deps-ignores-term "installing WebKit's system libraries didn't finish" browser
stalled "a stalled launch" stall-launch "launching WebKit didn't finish" browser deps
# A step that exits 124 or 137 on its own, long before the limit, is a step that didn't finish, said
# as such (the spec's "How a step is stopped").
for c in "exit124-download|the WebKit download for Playwright 1.63.0 didn't finish: it exited 124 on its own|Downloading WebKit 26.6: worker timed out" \
  "exit137-deps|installing WebKit's system libraries didn't finish: it exited 137 on its own|dpkg: killed"; do
  IFS='|' read -r flag needle lastline <<<"$c"
  p="$work/$flag"
  project "$p" 1.63.0 1.63.0
  touch "$p/state/$flag"
  [ "$flag" != exit137-deps ] || touch "$p/state/browser"
  GO_LIMIT=20 GO_OPTS="--time-limit 60" go "webkit-time-limit AC-2: $flag" "$p" 2 "$needle"
  grep -qF "its last line: $lastline" <<<"$log" || { echo "$log" >&2; fail "webkit-time-limit AC-2: $flag: output doesn't carry the step's last line"; }
done
echo "ok - webkit-time-limit AC-2: a stalled download, system-library install (even one ignoring SIGTERM) or launch ends by the limit plus 8 s, exit 2 naming the step, the limit and its last line; one exiting 124 or 137 on its own says so"
stalled "a launch whose detached child holds its output" stall-launch-detached "launching WebKit didn't finish" browser deps
if command -v flock >/dev/null; then
  flock -n "$PLAYWRIGHT_BROWSERS_PATH/.webkit-sh.lock" true \
    || fail "webkit-time-limit AC-4: the launch's detached child still holds the browsers folder's lock"
fi
echo "ok - webkit-time-limit AC-4: a launch whose detached child holds its output still ends at the limit, and the child doesn't hold the lock"
# Another run holding the browsers folder's lock for the whole time limit.
if command -v flock >/dev/null; then
  p="$work/locked"
  project "$p" 1.63.0 1.63.0
  mkdir -p "$PLAYWRIGHT_BROWSERS_PATH"
  flock -o "$PLAYWRIGHT_BROWSERS_PATH/.webkit-sh.lock" sleep 30 </dev/null >/dev/null 2>&1 &
  holder=$!
  for _ in $(seq 50); do flock -n "$PLAYWRIGHT_BROWSERS_PATH/.webkit-sh.lock" true || break; sleep 0.1; done
  GO_LIMIT=10 GO_OPTS="--time-limit 2" go "webkit-time-limit AC-3: another run holds the lock" "$p" 2 "another webkit.sh run held"
  pkill -P "$holder" sleep 2>/dev/null || true
  kill "$holder" 2>/dev/null || true
  wait "$holder" 2>/dev/null || true
  [ -z "$(calls "$p")" ] || { calls "$p" >&2; fail "webkit-time-limit AC-3: launched or installed without the lock"; }
  echo "ok - webkit-time-limit AC-3: another run holding the lock for the whole limit: exit 2 naming the lock, nothing launched or installed"
fi
for bad in 0 -5 abc 007 100000; do
  GO_OPTS="--time-limit $bad" go "webkit-time-limit AC-1: --time-limit '$bad'" "$work/fresh" 2 "--time-limit needs"
done
# An empty value, and the option last with no value, called directly (GO_OPTS can't carry '').
for args in "--time-limit|" "--time-limit"; do
  IFS='|' read -r -a argv <<<"$args"
  [ "$args" = "--time-limit|" ] && argv+=("")
  rc=0
  log=$(timeout 60 "$script" "$work/fresh" "${argv[@]}" 2>&1 </dev/null) || rc=$?
  { [ "$rc" = 2 ] && grep -qF -- "--time-limit needs" <<<"$log"; } \
    || { echo "$log" >&2; fail "webkit-time-limit AC-1: --time-limit with an empty or missing value: expected exit 2 naming it, got $rc"; }
done
GO_OPTS="--bogus" go "webkit-time-limit AC-1: an unknown option" "$work/fresh" 2 "unknown option '--bogus'"
GO_OPTS="$work/fresh" go "webkit-time-limit AC-1: a second project root" "$work/fresh" 2 "one project root"
GO_OPTS="--time-limit 1 --time-limit 60" go "webkit-time-limit AC-1, AC-5: a run inside its limit (the last --time-limit counts)" "$work/fresh" 0 "WebKit 26.6 launches"
# The root before the option (go puts GO_OPTS first, so this one is called directly).
rc=0
log=$(timeout 60 "$script" "$work/fresh" --time-limit 60 2>&1 </dev/null) || rc=$?
{ [ "$rc" = 0 ] && grep -qF "WebKit 26.6 launches" <<<"$log"; } \
  || { echo "$log" >&2; fail "webkit-time-limit AC-1: the root before --time-limit: expected exit 0, got $rc"; }
echo "ok - webkit-time-limit AC-1: a bad, empty or missing --time-limit, an unknown option and a second root exit 2; the last --time-limit counts; the root may come first"

# AC-3: the project's own Playwright installs, into the browsers folder the caller set; nothing else.
p="$work/fresh"
! grep -v "PWB=$work/browsers\$" <(grep '^cli ' <(calls "$work/libs-there")) | grep -q . \
  || { calls "$work/libs-there" >&2; fail "webkit-pass AC-3: the CLI saw another PLAYWRIGHT_BROWSERS_PATH"; }
p="$work/unset"
project "$p" 1.63.0
touch "$p/state/deps"
go "webkit-pass AC-3: PLAYWRIGHT_BROWSERS_PATH unset" "$p" 0 "launches" -u PLAYWRIGHT_BROWSERS_PATH HOME="$work/home"
grep -q '^cli install webkit PWB=unset$' <(calls "$p") || { calls "$p" >&2; fail "webkit-pass AC-3: the script set PLAYWRIGHT_BROWSERS_PATH"; }
# Commands, not the advice in its messages (die "…" and comments are left out).
! grep -vE '^\s*#|die "' "$script" | grep -nE '\b(npm|npx|yarn|pnpm)\b' || fail "webkit-pass AC-3: the script runs a package manager"
! grep -nE 'PLAYWRIGHT_BROWSERS_PATH=' "$script" || fail "webkit-pass AC-3: the script sets PLAYWRIGHT_BROWSERS_PATH"
echo "ok - webkit-pass AC-3: only the project's own Playwright CLI installs, into the folder the caller set; no package manager, no PLAYWRIGHT_BROWSERS_PATH"
