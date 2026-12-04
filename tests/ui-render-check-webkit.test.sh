#!/usr/bin/env bash
# tier: slow
# The WebKit pass for real (spec specs/webkit-pass.md): runtime/templates/ui/webkit.sh installs WebKit
# for the repo's pinned Playwright and launches it (a second run only checks the launch), Chromium
# still launches afterwards, render-check.mjs's --browser argument is checked, and every case of
# tests/ui-render-check.test.sh runs again in WebKit. Needs `npm ci`, the network to Playwright's
# download host and, when WebKit's system libraries are missing, root or passwordless sudo (a GitHub
# runner and a cloud session have both).
set -euo pipefail

repo_root=$(cd "$(dirname "$0")/.." && pwd)
source "$repo_root/tests/lib.sh"
ui="$repo_root/runtime/templates/ui"
check="$ui/render-check.mjs"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

rc=0
log=$("$ui/webkit.sh" "$repo_root" 2>&1) || rc=$?
[ "$rc" = 0 ] || { echo "$log" >&2; fail "webkit-pass AC-1: webkit.sh exited $rc"; }
grep -qE '^webkit.sh: WebKit [0-9.]+ launches \(Playwright [0-9.]+\)$' <<<"$log" || { echo "$log" >&2; fail "webkit-pass AC-1: no version line"; }
echo "ok - webkit-pass AC-1: $(tail -1 <<<"$log")"
rc=0
log=$("$ui/webkit.sh" "$repo_root" 2>&1) || rc=$?
[ "$rc" = 0 ] && [ "$(wc -l <<<"$log")" = 1 ] || { echo "$log" >&2; fail "webkit-pass AC-1: a second run did more than a launch check (exit $rc)"; }
echo "ok - webkit-pass AC-1: a second run only checks the launch"
(cd "$repo_root" && node -e '
  require("playwright").chromium.launch()
    .then((b) => b.close())
    .catch((e) => { console.error(e.message.split("\n")[0]); process.exit(1); });
') || fail "webkit-pass AC-3: Chromium no longer launches after webkit.sh"
echo "ok - webkit-pass AC-3: Chromium still launches"

# AC-5: the --browser argument.
page="file://$ui/example.html"
arg_case() {
  local name=$1 needle=$2 rc=0
  shift 2
  log=$(node "$check" "$@" 2>&1) || rc=$?
  [ "$rc" = 2 ] || { echo "$log" >&2; fail "$name: expected exit 2, got $rc"; }
  grep -qF -- "$needle" <<<"$log" || { echo "$log" >&2; fail "$name: output doesn't name '$needle'"; }
}
arg_case "webkit-pass AC-5: --browser with no value" "--browser must be chromium or webkit" --url "$page" --out "$work/o" --browser
arg_case "webkit-pass AC-5: --browser followed by another option" "--browser must be chromium or webkit" --browser --url "$page" --out "$work/o"
arg_case "webkit-pass AC-5: an unknown --browser" "not 'firefox'" --browser firefox --url "$page" --out "$work/o"
rc=0
log=$(PLAYWRIGHT_BROWSERS_PATH="$work/no-browsers" node "$check" --browser webkit --url "$page" --out "$work/o" 2>&1) || rc=$?
[ "$rc" = 2 ] || { echo "$log" >&2; fail "webkit-pass AC-5: WebKit that can't launch: expected exit 2, got $rc"; }
grep -qF "scripts/ui/webkit.sh" <<<"$log" || { echo "$log" >&2; fail "webkit-pass AC-5: the can't-launch message doesn't name scripts/ui/webkit.sh"; }
echo "ok - webkit-pass AC-5: no value, an unknown value and a WebKit that can't launch each exit 2"

# AC-10 and its mitigation: WebKit's page crashing, made real by killing the run's WebKit page process
# (WPEWebProcess). Once: the check runs again and passes. Every time: it can't be judged.
web_procs() { # the WPEWebProcess processes under <pid>
  local p
  for p in $(pgrep -P "$1" 2>/dev/null); do
    [ "$(ps -o comm= -p "$p" 2>/dev/null)" != WPEWebProcess ] || echo "$p"
    web_procs "$p"
  done
}
first_web_proc() { # the first of them, without a pipe: `| head -1` closing early kills web_procs with
  # SIGPIPE when there are two or more, and pipefail with set -e then ends this script with no message.
  local all
  all=$(web_procs "$1")
  echo "${all%%$'\n'*}"
}
# Two or more page processes (a crashed browser lingering beside its rerun's) leave the first one found.
cp "$(command -v sleep)" "$work/WPEWebProcess"
("$work/WPEWebProcess" 60 & "$work/WPEWebProcess" 60 & "$work/WPEWebProcess" 60 & wait) 2>/dev/null &
tree=$!
for _ in $(seq 100); do [ "$(web_procs "$tree" | wc -l)" = 3 ] && break; sleep 0.05; done
[ "$(web_procs "$tree" | wc -l)" = 3 ] || fail "webkit-pass AC-10: the fake tree's three page processes never appeared"
# In the background, so set -e applies inside as it does in the frozen-page loop (a `||` here would turn it off).
first_web_proc "$tree" >"$work/first" &
rc=0
wait $! || rc=$?
[ "$rc" = 0 ] && [ "$(cat "$work/first")" = "$(web_procs "$tree" | sed -n 1p)" ] \
  || fail "webkit-pass AC-10: first_web_proc with three page processes: exit $rc, gave '$(cat "$work/first")'"
pkill -KILL -P "$tree" || true
wait "$tree" 2>/dev/null || true
echo "ok - webkit-pass AC-10: with three page processes, the first is taken and the test goes on"
crash_run() { # crash_run once|always: runs the check on the example, killing its page process
  local mode=$1 pid killed=0 rc=0
  node "$check" --browser webkit --url "$page" --out "$work/crash" >"$work/crash.log" 2>&1 &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$mode" = always ] || [ "$killed" = 0 ]; then
      for w in $(web_procs "$pid"); do kill -KILL "$w" 2>/dev/null && killed=1; done
    fi
    sleep 0.2
  done
  wait "$pid" || rc=$?
  [ "$killed" = 1 ] || { cat "$work/crash.log" >&2; fail "webkit-pass AC-10: the test never found WebKit's page process to kill"; }
  return "$rc"
}
rc=0
crash_run once || rc=$?
{ [ "$rc" = 0 ] && grep -qF "running the check once more" "$work/crash.log"; } \
  || { cat "$work/crash.log" >&2; fail "webkit-pass AC-10: one page crash: expected a second run and exit 0, got exit $rc"; }
echo "ok - webkit-pass AC-10: one WebKit page crash runs the check once more, which passes"
rc=0
crash_run always || rc=$?
{ [ "$rc" = 2 ] && grep -qF "can't judge" "$work/crash.log"; } \
  || { cat "$work/crash.log" >&2; fail "webkit-pass AC-10: a page that keeps crashing: expected exit 2, got $rc"; }
echo "ok - webkit-pass AC-10: a WebKit page that crashes again can't be judged"

# A crash while the run hangs: the page freezes when its toggle is clicked, and the test kills WebKit's
# page process once it has been busy (frozen) for 3 s straight. Crashed and hung, the run still gets its one
# rerun; the rerun freezes too, so it ends at its own time limit, exit 2.
mkdir -p "$work/freeze"
cp "$ui/base.css" "$work/freeze/"
sed 's/theme\.js/freeze.js/' "$ui/example.html" >"$work/freeze/index.html"
echo "document.addEventListener('click', function () { for (;;) {} });" >"$work/freeze/freeze.js"
node "$check" --browser webkit --time-limit 20 --url "file://$work/freeze/index.html" --out "$work/crash" >"$work/crash.log" 2>&1 &
pid=$!
killed=0
busy=0
while kill -0 "$pid" 2>/dev/null; do
  if [ "$killed" = 0 ]; then
    # Busy for 3 s straight is the freeze; loading a page is never busy that long.
    w=$(first_web_proc "$pid")
    ticks=$(awk '{ print $14 + $15 }' "/proc/$w/stat" 2>/dev/null || echo 0)
    sleep 1
    now=$(awk '{ print $14 + $15 }' "/proc/$w/stat" 2>/dev/null || echo 0)
    if [ -n "$w" ] && [ $((now - ticks)) -ge 90 ]; then busy=$((busy + 1)); else busy=0; fi
    if [ "$busy" -ge 3 ]; then kill -KILL "$w" 2>/dev/null && killed=1; fi
  else
    sleep 0.5
  fi
done
rc=0
wait "$pid" || rc=$?
[ "$killed" = 1 ] || { cat "$work/crash.log" >&2; fail "webkit-pass AC-10: the frozen page's process was never found busy"; }
{ [ "$rc" = 2 ] && grep -qF "running the check once more" "$work/crash.log" && grep -qF "time limit of 20 s" "$work/crash.log"; } \
  || { cat "$work/crash.log" >&2; fail "webkit-pass AC-10: a crash while frozen: expected a rerun, then exit 2 at the time limit, got $rc"; }
echo "ok - webkit-pass AC-10: a page that crashes while the run hangs still gets its one rerun"

# AC-4 and AC-10: every case of the render-check test, in WebKit.
RC_BROWSER=webkit bash "$repo_root/tests/ui-render-check.test.sh"
echo "ok - webkit-pass AC-4: every render-check case passes in WebKit"
