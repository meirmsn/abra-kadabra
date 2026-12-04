#!/usr/bin/env bash
# webkit-time-limit AC-7: the slow job's step that installs Playwright's browsers and their system
# libraries has a time limit of its own (at most 5 minutes), and that limit plus webkit.sh's default
# time limit leaves at least 5 minutes of the job for the other slow tests. Once, a slow apt mirror
# stretched that step from 47 s to 3 min 10 s, and webkit.sh's apt step then ran until the job's
# 15-minute limit cancelled it, unnamed.
set -euo pipefail

repo_root=$(cd "$(dirname "$0")/.." && pwd)
source "$repo_root/tests/lib.sh"
python3 -c 'import yaml' 2>/dev/null || fail "PyYAML is not installed"
webkit="$repo_root/runtime/templates/ui/webkit.sh"

# check <workflow> <webkit.sh>: exit 0 when the slow job's budget has the shape, else the reason.
check() {
  python3 - "$1" "$2" <<'PY'
import re, sys, yaml
wf, script = yaml.safe_load(open(sys.argv[1])), open(sys.argv[2]).read()
m = re.search(r"^limit=([0-9]+)$", script, re.M)
if not m:
    sys.exit("webkit.sh has no default time limit (limit=<seconds>)")
default = int(m.group(1))
job = (wf.get("jobs") or {}).get("slow")
if not isinstance(job, dict) or not isinstance(job.get("timeout-minutes"), int):
    sys.exit("no slow job with a whole-minute timeout-minutes")
steps = [s for s in job.get("steps") or [] if "playwright install" in str(s.get("run", ""))]
if not steps:
    sys.exit("no slow-job step runs `playwright install`")
for s in steps:
    t = s.get("timeout-minutes")
    if not isinstance(t, int) or not 0 < t <= 5:
        sys.exit(f"step '{s.get('name')}' has timeout-minutes {t!r}, want 1 to 5")
    left = job["timeout-minutes"] * 60 - t * 60 - default
    if left < 300:
        sys.exit(f"step '{s.get('name')}' ({t} min) and webkit.sh's {default} s leave {left} s of the job, want 300")
PY
}

check "$repo_root/.github/workflows/ci.yml" "$webkit" || fail "webkit-time-limit AC-7: the slow job's budget (above)"
echo "ok - webkit-time-limit AC-7: the slow job's browser-install step has its own time limit, and with webkit.sh's default it leaves 5 minutes of the job"

# The check fails on known-bad input: no limit on the step, a limit too long, limits that leave the
# job less than 5 minutes, and a webkit.sh with no default.
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
wf() { # wf <job minutes> <step limit line or ''>
  printf 'jobs:\n  slow:\n    timeout-minutes: %s\n    steps:\n      - name: Install\n%b        run: npx playwright install --with-deps chromium\n' "$1" "$2" >"$work/wf.yml"
}
bad() { ! check "$work/wf.yml" "$1" 2>/dev/null || fail "webkit-time-limit AC-7: the check passed $2"; }
wf 15 '        timeout-minutes: 5\n'
check "$work/wf.yml" "$webkit" || fail "webkit-time-limit AC-7: the check failed a good workflow"
wf 15 ''
bad "$webkit" "a step with no limit"
wf 15 '        timeout-minutes: 6\n'
bad "$webkit" "a step limit over 5 minutes"
wf 12 '        timeout-minutes: 5\n'
bad "$webkit" "limits that leave the job under 5 minutes"
wf 15 '        timeout-minutes: 5\n'
sed 's/^limit=300$/limit=unset/' "$webkit" >"$work/webkit.sh"
bad "$work/webkit.sh" "a webkit.sh with no default"
echo "ok - webkit-time-limit AC-7: the check fails a step with no limit, one over 5 minutes, a budget that leaves under 5 minutes and a webkit.sh with no default"
