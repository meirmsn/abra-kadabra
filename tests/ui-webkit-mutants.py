#!/usr/bin/env python3
"""Mutant run for webkit.sh's time limit (specs/webkit-time-limit.md AC-8), run by hand, about 6 minutes.

Each mutation is applied to a copy of runtime/templates/ui/webkit.sh, tests/ui-webkit.test.sh runs
against the copy (WEBKIT_SH), and the test must fail: the mutant is killed. A mutation whose text is
no longer in the script counts as a failure, so the list follows the code. Exit 0 = all killed.
Usage: python3 tests/ui-webkit-mutants.py [repo root]   (default: this file's repo)
"""
import os, shutil, subprocess, sys, tempfile

root = sys.argv[1] if len(sys.argv) > 1 else os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
src = open(os.path.join(root, "runtime/templates/ui/webkit.sh")).read()
M = [
    ("own cap used past the deadline", '[ "$cap" = - ] || [ "$cap" -ge "$left" ] || t=$cap', '[ "$cap" = - ] || t=$cap'),
    ("deadline check removed", '[ "$SECONDS" -lt "$deadline" ] \\', 'true \\'),
    ("own 124/137 exit treated as the cap", '[ $((SECONDS - start)) -ge "$t" ] \\', 'true \\'),
    ("deadline check off by one", '[ "$SECONDS" -lt "$deadline" ] \\', '[ "$SECONDS" -lt "$((deadline + 1))" ] \\'),
    ("download capped at 1 s", 'step "the WebKit download for Playwright $installed" - ', 'step "the WebKit download for Playwright $installed" 1 '),
    ("deps capped at 1 s", 'step "installing WebKit\'s system libraries" - ', 'step "installing WebKit\'s system libraries" 1 '),
    ("lock waits 900 s", 'flock -w "$((deadline > SECONDS ? deadline - SECONDS : 0))" 9', 'flock -w 900 9'),
    ("progress updates not split", "tr '\\r' '\\n' <<<\"$out\" | grep", "grep -v '^$' <<<\"$out\" | grep"),
    ("no upper bound", '^[1-9][0-9]{0,4}$', '^[1-9][0-9]*$'),
    ("zero accepted", '^[1-9][0-9]{0,4}$', '^[0-9]{1,5}$'),
    ("a 45 s kill grace", 'timeout -k 5 "$t"', 'timeout -k 45 "$t"'),
    ("no kill grace (-k 5 dropped)", 'timeout -k 5 "$t"', 'timeout "$t"'),
    ("KILL exit (137) not treated as the limit", '[ "$rc" = 124 ] || [ "$rc" = 137 ]', '[ "$rc" = 124 ]'),
    ("launch timeout not caught", '[ "$rc" = 124 ] || [ "$rc" = 137 ]', '[ "$rc" = 999 ]'),
    ("deadline ignores --time-limit", 'deadline=$((SECONDS + limit))', 'deadline=$((SECONDS + 900))'),
    ("output through a pipe", '  timeout -k 5 "$t" "$@" </dev/null >"$steplog" 2>&1 || rc=$?\n  out=$(cat "$steplog")',
     '  out=$(timeout -k 5 "$t" "$@" </dev/null 2>&1) || rc=$?'),
    ("no last line", '    last=$(tr', '    last=$(: tr'),
    ("second root overrides the first", '[ -z "$root" ] || die "one project root', 'true || die "one project root'),
]
bad = 0
for name, old, new in M:
    if src.count(old) != 1:
        print(f"MISSING ({src.count(old)}x): {name}"); bad += 1; continue
    d = tempfile.mkdtemp()
    p = os.path.join(d, "webkit.sh")
    open(p, "w").write(src.replace(old, new)); os.chmod(p, 0o755)
    r = subprocess.run(["bash", os.path.join(root, "tests/ui-webkit.test.sh")], env={**os.environ, "WEBKIT_SH": p},
                       capture_output=True, text=True)
    shutil.rmtree(d, ignore_errors=True)
    fails = [l for l in (r.stdout + r.stderr).splitlines() if l.startswith("FAIL")]
    if r.returncode == 0:
        print(f"SURVIVED: {name}"); bad += 1
    else:
        print(f"killed: {name} -- {fails[-1] if fails else r.returncode}")
print("survivors/missing:", bad)
sys.exit(1 if bad else 0)
