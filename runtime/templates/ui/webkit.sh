#!/usr/bin/env bash
# WebKit for the project's pinned Playwright (devshop UI baseline; copy unchanged into a project's
# scripts/ui/; spec specs/webkit-pass.md). A project opts in to the WebKit pass by running this from
# scripts/check-slow.sh before `render-check.mjs --browser webkit`; a session needing a WebKit
# screenshot runs it by hand. It launches WebKit first and stops there when that works; otherwise it
# downloads WebKit with the project's own Playwright, launches again, and only if that fails installs
# WebKit's system libraries (apt, as root or with passwordless sudo) and launches a third time.
# It installs no Playwright package and never sets PLAYWRIGHT_BROWSERS_PATH: WebKit goes where the
# project's Playwright looks. Runs into one browsers folder take turns (a lock).
# The whole run, the lock included, has one time limit (--time-limit, default 300 s; a fresh install
# takes about 30 s): a step still running at it is stopped, and the run exits 2 naming the step and
# its last line. It is a mitigation: a download or apt mirror that crawls is outside this script, and
# without one limit the steps' own limits added up past a 15-minute CI job (main's slow tier, once,
# most likely in this apt step while the mirror served 149 kB/s; specs/webkit-time-limit.md). Each step's output goes to a file, not a pipe, so a child left running (a
# browser in its own process group) can't keep the run waiting.
# Usage: scripts/ui/webkit.sh [--time-limit <seconds>] [project root]   (default root: the current directory)
# Exit 0 = WebKit launches (its version printed); 2 = couldn't make it launch, the cause on stderr.
set -uo pipefail

die() {
  echo "webkit.sh: $*" >&2
  exit 2
}

usage="usage: webkit.sh [--time-limit <seconds>] [project root]"
limit=300
root=
while [ $# -gt 0 ]; do
  case $1 in
    --time-limit)
      [[ ${2:-} =~ ^[1-9][0-9]{0,4}$ ]] || die "--time-limit needs a whole number of seconds from 1 to 99999, not '${2:-}' ($usage)"
      limit=$2
      shift 2
      ;;
    -*) die "unknown option '$1' ($usage)" ;;
    *)
      [ -z "$root" ] || die "one project root, not '$root' and '$1' ($usage)"
      root=$1
      shift
      ;;
  esac
done
deadline=$((SECONDS + limit))
root=${root:-.}
cd "$root" 2>/dev/null || die "no project directory '$root'"
pkg=node_modules/playwright/package.json
cli=node_modules/.bin/playwright
[ -f "$pkg" ] && [ -x "$cli" ] || die "no Playwright installed in $(pwd)/node_modules: install the project's pinned version first (npm ci)"
command -v node >/dev/null || die "node isn't on PATH"

installed=$(node -p "require('./$pkg').version" 2>/dev/null) || die "can't read the installed Playwright's version from $pkg"
if [ -f package-lock.json ]; then
  locked=$(node -p "(require('./package-lock.json').packages || {})['node_modules/playwright']?.version || ''" 2>/dev/null) \
    || die "can't read package-lock.json"
  [ -z "$locked" ] || [ "$locked" = "$installed" ] \
    || die "the installed Playwright is $installed but package-lock.json pins $locked: run npm ci first, so WebKit matches the pin"
fi

# One run at a time per browsers folder: the reviewer and the session may both call this.
browsers=${PLAYWRIGHT_BROWSERS_PATH:-${XDG_CACHE_HOME:-$HOME/.cache}/ms-playwright}
if command -v flock >/dev/null; then
  mkdir -p "$browsers" 2>/dev/null || die "can't create the browsers folder $browsers"
  exec 9>"$browsers/.webkit-sh.lock" || die "can't open the lock $browsers/.webkit-sh.lock"
  flock -w "$((deadline > SECONDS ? deadline - SECONDS : 0))" 9 || die "another webkit.sh run held $browsers/.webkit-sh.lock for the whole time limit of $limit s (--time-limit)"
fi

steplog=$(mktemp) || die "can't create a temporary file"
trap 'rm -f "$steplog"' EXIT

# step <what> <cap> <command…>: runs the command, its output in $out, for at most <cap> seconds
# ("-": no cap of its own) and never past the run's time limit, and returns its exit status (124
# when it reached <cap>). Stopped with the run's time limit reached ($SECONDS at the deadline: the
# step was given exactly the time left), the run ends: exit 2 naming <what> and the step's last line.
# A step that exits 124 or 137 on its own, before its cap and the deadline, ends the run the same
# way, saying so.
step() {
  local what=$1 cap=$2 start=$SECONDS left=$((deadline - SECONDS)) t rc=0 last
  shift 2
  [ "$left" -gt 0 ] || die "no time left for $what within the time limit of $limit s (--time-limit)"
  t=$left
  [ "$cap" = - ] || [ "$cap" -ge "$left" ] || t=$cap
  timeout -k 5 "$t" "$@" </dev/null >"$steplog" 2>&1 || rc=$?
  out=$(cat "$steplog")
  if [ "$rc" = 124 ] || [ "$rc" = 137 ]; then
    last=$(tr '\r' '\n' <<<"$out" | grep -v '^[[:space:]]*$' | tail -1 | cut -c1-200)
    [ "$SECONDS" -lt "$deadline" ] \
      || die "$what didn't finish within the time limit of $limit s (--time-limit); its last line: $last"
    [ $((SECONDS - start)) -ge "$t" ] \
      || die "$what didn't finish: it exited $rc on its own, before the time limit of $limit s; its last line: $last"
    return 124
  fi
  return "$rc"
}

# launch: prints WebKit's version and succeeds when it launches headless; the first line of the
# error otherwise, in $why.
why=
launch() {
  local rc=0
  step "launching WebKit" 120 node -e '
    const { webkit } = require("./node_modules/playwright");
    webkit.launch()
      .then(async (b) => { console.log(b.version()); await b.close(); })
      .catch((e) => { console.log(String(e.message).split("\n")[0]); process.exit(1); });
  ' || rc=$?
  if [ "$rc" = 0 ]; then
    echo "webkit.sh: WebKit $out launches (Playwright $installed)"
    return 0
  fi
  why=${out:-"no output"}
  [ "$rc" != 124 ] || why="the launch took over 120 s"
  return 1
}

launch && exit 0
echo "webkit.sh: WebKit doesn't launch yet ($why); downloading it for Playwright $installed" >&2
step "the WebKit download for Playwright $installed" - "$cli" install webkit \
  || die "the WebKit download for Playwright $installed failed: $(grep -iE 'error|fail|403|host' <<<"$out" | head -3 | tr '\n' ' ')"
launch && exit 0

echo "webkit.sh: WebKit still doesn't launch ($why); installing its system libraries" >&2
command -v apt-get >/dev/null || die "WebKit needs system libraries and this system has no apt-get: $why"
if [ "$(id -u)" != 0 ]; then
  sudo -n true </dev/null 2>/dev/null \
    || die "WebKit needs system libraries, which need root or passwordless sudo, and this user has neither: $why"
fi
step "installing WebKit's system libraries" - "$cli" install-deps webkit \
  || die "installing WebKit's system libraries failed: $(tail -3 <<<"$out" | tr '\n' ' ')"
launch && exit 0
die "WebKit still won't launch after its download and system libraries: $why"
