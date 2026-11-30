#!/usr/bin/env bash
# Tests runtime/templates/ui/webkit.sh (spec specs/webkit-pass.md, AC-1 to AC-3) against a stub
# project: its node_modules/playwright launches "WebKit" only once the stub CLI has "downloaded" it
# and "installed its system libraries", each step logged, so every path runs with no network, no
# apt and no browser. The real install and launch run in tests/ui-render-check-webkit.test.sh.
set -euo pipefail

repo_root=$(cd "$(dirname "$0")/.." && pwd)
source "$repo_root/tests/lib.sh"
script="$repo_root/runtime/templates/ui/webkit.sh"
[ -x "$script" ] || fail "missing or not executable: $script"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# project <dir> <installed version> [locked version]: a stub project. State files in <dir>/state:
#   browser, deps    present once "downloaded" / "installed"; launch needs both
#   fail-download, fail-deps, never-launches    make that step fail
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
    [ ! -e "$state/fail-download" ] || { echo 'Error: Download failed: server returned code 403' >&2; exit 1; }
    touch "$state/browser" ;;
  'install-deps webkit')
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

# go <name> <project dir> <want exit> <text the output must name, or ''> [env…]: runs the script.
go() {
  local name=$1 dir=$2 want=$3 needle=$4 rc=0
  shift 4
  log=$(env "$@" PATH="$stubs:$PATH" timeout 60 "$script" "$dir" 2>&1 </dev/null) || rc=$?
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
