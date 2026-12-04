# WebKit setup stops at one time limit instead of hanging the slow tier

**Go:** "go" (owner, 2026-12-04, answering "Should I go with A + H now (say \"go\") and write G's spec right after?": A, one time limit inside `webkit.sh`; H, a time limit on the slow job's setup step; G, the Playwright image, in its own spec next)

## Intent

The owner, 2026-12-02, in another devshop session: "Yes, do it on a child session". That answered
whether to reproduce and fix, at its cause, the hang that cancelled main's slow CI tier. Main's
ci run 46908624122 (commit 04c0ebf) was cancelled at the slow job's 15-minute limit inside
`runtime/templates/ui/webkit.sh`, called from `tests/ui-render-check-webkit.test.sh`. Done means a
stalled step fails within a time the tier can afford and names its cause (exit 2, the script's
contract), instead of hanging the tier. The test feeds it a stalled step, its mutants are killed,
and the test is never skipped or loosened.

What the run's log shows. It names the step only by elimination, because `webkit.sh`'s output is
captured and was never printed:

- That afternoon the runner's apt mirror was slow. The job's setup step, 90 s before the WebKit
  test, logged "Fetched 21.5 MB in
  2min 24s (149 kB/s)", where the morning's run 46841759648 logged "Fetched 21.5 MB in 1s
  (14.7 MB/s)".
- The WebKit test printed nothing between 15:04:53 and the cancel at 15:15:40, because
  `webkit.sh`'s output is printed only on failure.
- The orphans left were one bash → `timeout` → `node` chain. That fits `playwright install-deps
webkit` under `timeout 900`: its apt runs under sudo, which resets the environment the runner uses
  to find orphans.
- It rules out a stalled launch: Playwright catches SIGTERM without exiting, so the old
  `timeout 120` couldn't end it, but Playwright's own 180 s launch limit would have, well before
  the 647 s seen, and its detached WebKit processes would have been in the orphan list. It also
  rules out a stalled download, whose forked download child would have been a second `node`.
- So the system-library install is the step that hung, most likely because of the slow mirror.
  That is shown by elimination, not proven.

A stub step that never returns reproduces it: main's script stayed in "installing its system
libraries" until an outer limit killed it. The script's own limits (120 s per launch, 900 s
download, 900 s apt, 900 s lock wait) add up to about 36 minutes, more than the job.

## Decisions

- **One limit on the run's total time, set with `--time-limit <seconds>`:** a slow tier calls
  `webkit.sh` inside a CI job with a fixed limit, so the script must end within a time the caller
  can count on. It is a limit on total time, not stall detection: a mirror that crawls and one that
  stops both end at it. An option lets the test feed a stalled step under a 3 s limit, and lets a
  project with a different tier budget set its own. The render check already has the same option
  (`render-check.mjs --time-limit`, default 300).
  - Rejected: lower fixed caps per step, with no option. The right sum depends on each project's
    job, and a stalled-step test would take minutes.
  - Rejected: an environment variable, because the repo's rule is explicit arguments.
  - Rejected: detecting a step with no output for N seconds, because apt at 149 kB/s was printing
    progress and would never have tripped it.
  - (Claude, 2026-12-03; for the owner's go)
- **The default is 300 s, and the bound is the limit plus about 6 s:** a fresh install with apt
  took 24 s on a CI runner on 2026-12-02 and 37 s in a cloud session, so 300 s is about 10× a
  normal run. The run ends by the limit, plus `timeout`'s 5 s grace before a KILL, plus up to 1 s
  of `$SECONDS` rounding.
  - In the failed run, the WebKit test started 4.5 minutes into the job. At the default, a stalled
    step fails by about 9.6 minutes in, which leaves 5 minutes for the tier to report it.
  - The render-check runs after `webkit.sh` have their own 300 s limits per run, so this limit
    alone doesn't guarantee the whole tier finishes. Each of them does end, with exit 2.
  - Rejected: 600 s, which would fail at about 14.6 minutes, too close to the job's limit to report.
  - (Claude, 2026-12-03; for the owner's go)
- **The lock wait counts against the same limit:** a second run waits for the lock only for the
  time left. Before, it waited 900 s and then could spend its own 36 minutes. A session that hits
  the limit gets exit 2 naming the lock and can run again. (Claude, 2026-12-03; for the owner's go)
- **The launch keeps its own 120 s cap inside the limit:** a launch that reaches 120 s with time
  left still counts as "doesn't launch", and the run goes on to the download, as before. When
  exactly no time is left after it, the next step's message names the time limit ("no time left for
  <step>"). (Claude, 2026-12-03)
- **How a step is stopped:** `timeout -k 5` sends TERM to the step's process group, then KILL 5 s
  later if anything still runs.
  - sudo runs with the caller's real user id, so it receives the signal and relays it to apt. A
    real apt under sudo wasn't tested here, only a stub step that ignores TERM.
  - A step that exits 124 or 137 on its own before the limit is still reported as a step that
    didn't finish. Its last line of output is in the message.
  - The step's last line is its last progress update (`\r` splits lines), cut at 200 characters.
  - (Claude, 2026-12-03)
- **Each step's output goes to a file, not a pipe:** Playwright starts its browser in its own
  process group. A browser left running and holding a pipe would keep a command substitution
  waiting; with a file, stopping the step is enough.
  - The lock's descriptor needs no closing for steps. A mutant that closes it explicitly made no
    difference: Node's `spawn` doesn't pass it on, and sudo closes descriptors above 2.
  - (Claude, 2026-12-03)
- **This is a mitigation; the root cause is named:** the root cause is a download or apt mirror
  that crawls, a network service this repo can't fix. The bug fixed here is the limits adding up
  past the job's. The script's header says so.
  - Rejected: installing WebKit's libraries in the CI setup step, or caching them. Both still
    depend on the mirror on a cold runner, and the setup step had no limit of its own until H (logged as
    F-2026-12-03-slow-tier-apt-mirror).
  - (Claude, 2026-12-03; for the owner's go)

- **The slow job's setup step gets a time limit of its own, 5 minutes (H):** the same slow
  mirror stretched it from 47 s to 3 min 10 s that afternoon, and nothing limited it but the job.
  5 minutes still passes that run, and a stuck setup fails naming the step. With `webkit.sh`'s
  300 s, 5 minutes is left of the 15-minute job for the other slow tests.
  Rejected: running the job in Playwright's image (G), which removes apt from CI but also the real
  install path the slow test covers; it gets its own spec. (owner, 2026-12-04)

## Acceptance items

- **AC-1** `webkit.sh` takes `--time-limit <seconds>`, a whole number from 1 to 99999 with no
  leading zero, and one optional project root, in either order. A repeated `--time-limit` takes
  the last value. With no option the limit is 300 s. Any of these exits 2 naming the problem: a
  value outside that rule, an empty or missing value, an unknown option, or a second project root.
- **AC-2** A download, system-library install or launch step still running when the run's time
  limit is reached is stopped, even one that ignores SIGTERM, and the run ends within the limit
  plus 8 s. The run exits 2 with a stderr line
  naming that step, the time limit in seconds and the step's last line of output (its last
  progress update).
- **AC-3** Where `flock` exists, another run holding the browsers folder's lock for the whole time
  limit makes the run exit 2 naming the lock, without launching or installing anything.
- **AC-4** A launch step that leaves a detached child holding its output still ends at the time
  limit with exit 2, and the child doesn't hold the browsers folder's lock afterwards.
- **AC-5** A run that finishes inside the limit behaves as before: the tests of
  `specs/webkit-pass.md` AC-1 to AC-3 pass, and `tests/ui-render-check-webkit.test.sh` passes
  unchanged with the default limit (in CI's slow tier).
- **AC-6** `runtime/project-contract.txt` and `runtime/guidelines/ui.md` give the usage with
  `--time-limit` and its default. The script's header labels the limit as a mitigation and names
  the root cause.
- **AC-7** In `.github/workflows/ci.yml`, the slow job's step that installs Playwright's browsers
  and their system libraries has `timeout-minutes` of at most 5, and that limit plus `webkit.sh`'s
  default leaves at least 5 minutes of the job's `timeout-minutes`. A test feeds the check a
  workflow without the limit and one whose limits leave less, and both fail.
- **AC-8** Each mutation of `webkit.sh`'s limit logic, run through `tests/ui-webkit.test.sh` with
  `WEBKIT_SH` pointing at the mutated copy, makes that test fail — verified by review: the mutant
  run's list and result in the PR.

## Out of scope

- The slow CI job's setup step (`npx playwright install --with-deps chromium`), which also depends
  on the apt mirror; its 5-minute limit is H (AC-7), its apt dependence stays: F-2026-12-03-slow-tier-apt-mirror.
- Stopping a step's process group when `webkit.sh` itself is killed from outside:
  F-2026-12-03-timeout-group-outlives-kill.
- Caching WebKit or its system libraries between CI runs.
- Running the slow job in Playwright's image (G): parked on 2026-12-04 as more than the evidence needs (two mirror sightings, each now a named 5-minute red); revisited if F-2026-12-03-slow-tier-apt-mirror reaches three.
- A "starting <step>" line streamed to the log, so a job cancelled from outside shows the step:
  F-2026-12-04-webkit-step-not-in-log.
- Running the mutant list in CI: it would add about 6 minutes. The list is committed and run by hand: `python3 tests/ui-webkit-mutants.py` (AC-8).
