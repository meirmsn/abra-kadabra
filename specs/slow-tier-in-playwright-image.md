# The slow CI tier's browser tests run in Playwright's image, with no apt at run time

**Go:** pending

## Intent

The owner, 2026-12-04, choosing among the alternatives to the slow tier's hang: "Why not fix G
already?", then "go" on "A + H now and write G's spec right after". A + H is
`specs/webkit-time-limit.md` (open PR on branch `fix/webkit-stalled-step`). This change builds on it
once it has merged.

G is: run the slow CI job's browser tests in Playwright's own container image, pinned to the
version `package.json` pins. The image has its system libraries and browsers preinstalled, so the
runner's apt mirror is off the browser tests' path. That mirror is the root cause the time limits of
A + H only mitigate: one afternoon it served 149 kB/s, stretched the setup step from 47 s to
3 min 10 s, and, most likely, hung `webkit.sh`'s apt step until the job was cancelled.

What an experiment in a cloud session showed (2026-12-04, image
`mcr.microsoft.com/playwright:v1.63.0-noble`, the slow tier at the A + H branch, the session's
Docker, not a GitHub runner):

- The image is 3.55 GB and pulled in 33 s. It has Node 24.20.0, runs as root, and has every
  browser at `/ms-playwright` (`PLAYWRIGHT_BROWSERS_PATH`). It has no `jq` and no `sudo`.
- `npm ci` and the design detector's install took 3 s, and the slow tier ran in 208 s.
- In the image, these pass: `check-mutants`, `design-detector`, `nextjs-home-app`, `ui-render-check`
  and `ui-render-check-webkit`. In the last, `webkit.sh` finds WebKit already there and only checks
  the launch. The exception is a race in that test that also exists on main
  (F-2026-12-04-webkit-test-sigpipe-race).
- `bootstrap.test.sh` and `reviewer-browse.test.sh` fail only because `jq` is missing.
  `bootstrap.test.sh`'s `unshare` sandbox is refused in the container, even with seccomp off; it
  works only with `--cap-add SYS_ADMIN`.

## Decisions

- **This supersedes `specs/webkit-pass.md` AC-8 in part:** AC-8 says "the shipped script and the
  WebKit pass run on every devshop PR"; its go was the owner's "A" on 2026-11-30 ("the slow tier
  installs WebKit"). After this change:
  - Every PR still runs `webkit.sh` and the whole WebKit pass, in the image.
  - But `webkit.sh` only checks the launch there.
  - Its download and apt steps run for real only in a weekly scheduled job that isn't required.
  - Their stub tests (`tests/ui-webkit.test.sh`) stay in the fast tier on every PR.
  - Rejected: dropping the real run, which loses the only check of `webkit.sh` against the real
    download host and apt.
  - (owner to decide, as its own question; Claude's recommendation)
- **Only the browser tests move into the image; the rest of the slow tier stays on the runner:**
  - A new job `slow-ui` runs the slow test files that need a browser in the image.
  - `slow` keeps the rest on the runner, with no browser install and no apt.
  - No job needs `SYS_ADMIN`, and neither job has an apt step. Chromium's `playwright install
--with-deps` uses apt too, so moving only the WebKit test would leave the mirror on the path.
  - Rejected: the whole slow job in the image with `--cap-add SYS_ADMIN`. It gives the container
    more power than the browser tests need, and it is untested on GitHub's runners.
  - (Claude, 2026-12-04; for the owner's go)
- **Which slow tests need a browser is a marker in the file, not a list in `ci.yml`:**
  - A slow test file that needs a browser has a second line, `# needs: browser`.
  - `tests/run.sh slow` takes `--browser only` or `--browser none`. With neither it runs them all, as
    by hand today.
  - `scripts/check-slow.sh` passes the flag on.
  - The tiers stay two, fast and slow (specs/ci-fast-slow-tiers.md), and projects'
    `runtime/templates/ci.yml` and `ci-tiers-check.py` are unchanged. The split is the devshop's
    own CI only.
  - A browser test left unmarked fails loudly in `slow`, where no browser is installed.
  - Rejected: a third tier `slow-ui`, which changes the tiers contract for every project.
  - (Claude, 2026-12-04; for the owner's go)
- **The image is pinned by tag and digest:** `mcr.microsoft.com/playwright:v<version>-noble@sha256:<digest>`.
  `<version>` must equal `package.json`'s Playwright pin, and a test checks that. A tag on the
  registry can move; a digest can't, as gitleaks' checksum can't. (Claude, 2026-12-04)
- **`jq` comes as a pinned, checksum-verified binary, as gitleaks does:** it's downloaded from its
  GitHub release with its sha256 in `ci.yml`. Rejected: `apt-get install jq`, which puts the
  mirror back. (Claude, 2026-12-04; for the owner's go)
- **Pulling the image is a new network dependency, from a different service:** a slow or failed
  pull from mcr.microsoft.com turns `slow-ui` red, inside its own `timeout-minutes: 15`. That limit
  is checked against the pull time measured on the PR's real run. A pull failure is handled like
  any CI failure: its cause is looked at, never a re-run on reflex. Caching the image is out of
  scope. (Claude, 2026-12-04)
- **What differs inside the image, and is checked by the PR's run:**
  - It runs as root, so `webkit.sh` needs no sudo.
  - It has Node 24.20.0 where the runner has its own Node; the browser tests passed on it in the
    experiment.
  - `actions/checkout` inside a container needs git's `safe.directory` for the workspace.
  - (Claude, 2026-12-04)

## Acceptance items

- **AC-1** `.github/workflows/ci.yml` has a job `slow-ui`, after `fast`, with
  `timeout-minutes: 15`, in the image pinned by tag and digest. It runs
  `scripts/check-slow.sh --browser only`, and no step in it runs apt or `playwright install`.
- **AC-2** The `slow` job runs `scripts/check-slow.sh --browser none` on the runner, with no
  `playwright install` step.
- **AC-3** `deploy` needs `slow-ui` as well as `fast` and `slow`, `report` passes `slow-ui`'s
  result on as it does `slow`'s, and the workflow's header comment names `slow-ui` among the
  required checks.
- **AC-4** `tests/run.sh slow --browser only` runs exactly the slow files marked
  `# needs: browser`, and `--browser none` exactly the other slow files. A file with an unknown
  `# needs:` value, or `--browser` with an unknown value, fails. `tests/run-tiers.test.sh` proves
  each case, including the failing ones.
- **AC-5** A test fails when the image's tag in `ci.yml` and `package.json`'s Playwright pin differ,
  or the image has no digest. It is fed a matching pair and each bad case.
- **AC-6** `jq` in CI comes from a pinned release URL with its sha256 checked before use. A wrong
  checksum fails the step.
- **AC-7** A scheduled workflow, not required, runs `tests/ui-render-check-webkit.test.sh` weekly on
  a plain runner with Chromium installed as today. So `webkit.sh`'s real download and apt steps keep
  running against the real services.
- **AC-8** `runtime/scripts/ci-tiers-check.py` still passes on the devshop's `ci.yml`, and
  `runtime/templates/ci.yml` is unchanged.
- **AC-9** On this change's PR, `slow-ui` and `slow` both pass, and the PR body gives each job's
  time and the image's pull time beside a recent `slow` run's time — verified by review: the run's
  jobs and log.

## Out of scope

- Fixing the WebKit test's SIGPIPE race (F-2026-12-04-webkit-test-sigpipe-race): its own small PR,
  which goes first.
- Projects' CI template: projects keep installing browsers on the runner until this has run on the
  devshop for a while.
- Caching the image between runs.
- Adding `slow-ui` to the required checks in GitHub's branch protection: the owner's manual step,
  done before the next PR merges.
