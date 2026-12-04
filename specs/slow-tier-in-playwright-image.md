# The slow CI tier's browser tests run in Playwright's image, with no apt at run time

**Go:** pending

## Intent

The owner, 2026-12-04, choosing among the alternatives to the slow tier's hang (specs/webkit-time-limit.md):
"Why not fix G already?", then "go" on "A + H now and write G's spec right after". G is: run the slow
CI job's browser tests in Playwright's own container image, pinned to the version `package.json`
pins. Its system libraries and browsers come preinstalled, so the runner's apt mirror is no longer on
the slow tier's path. That mirror is the root cause the time limits of webkit-time-limit only
mitigate: it served 149 kB/s one afternoon, stretched the setup step from 47 s to 3 min 10 s, and,
most likely, hung `webkit.sh`'s apt step until the job was cancelled.

What an experiment in a cloud session showed (2026-12-04, image `mcr.microsoft.com/playwright:v1.63.0-noble`,
the slow tier at the webkit-time-limit branch):

- The image is 3.55 GB and pulled in 33 s here. It has Node 24.20.0, runs as root, and has every
  browser at `/ms-playwright` (`PLAYWRIGHT_BROWSERS_PATH`). It has no `jq` and no `sudo`.
- `npm ci` and the design detector's install took 3 s. The slow tier ran in 208 s.
- In the image, `check-mutants`, `design-detector`, `nextjs-home-app` and `ui-render-check` pass.
  `ui-render-check-webkit` passes, `webkit.sh` then finding WebKit already there (its launch check
  only), apart from a race in the test that also exists on main
  (F-2026-12-04-webkit-test-sigpipe-race).
- `bootstrap.test.sh` and `reviewer-browse.test.sh` fail only because `jq` is missing.
- `bootstrap.test.sh`'s `unshare` sandbox is refused in the container by default, and also with
  seccomp off. It works with `--cap-add SYS_ADMIN` (or `--privileged`). This was on the session's
  Docker, not a GitHub runner's.

## Decisions

- **Only the browser tests move into the image; the install tests stay on the runner:** a new
  required job `slow-ui` runs the slow test files that need a browser (`ui-render-check`,
  `ui-render-check-webkit`, `reviewer-browse`, `nextjs-home-app`) in the image. `slow` keeps the
  rest (`bootstrap`, `check-mutants`, `design-detector`) on the runner, with no browser install and
  no apt. Then no job needs `SYS_ADMIN`, and the browser job has no apt step at all.
  - Rejected: the whole slow job in the image with `options: --cap-add SYS_ADMIN`. It is one job
    and no new tier, but it gives the container more power than the browser tests need, and it is
    untested on GitHub's runners.
  - (Claude, 2026-12-04; for the owner's go)
- **`jq` comes as a pinned, checksum-verified binary, as gitleaks does:** it's downloaded from its
  GitHub release with its sha256 in `ci.yml`. Rejected: `apt-get install jq` in the image, which
  puts the mirror back on the path. (Claude, 2026-12-04; for the owner's go)
- **The image's tag follows `package.json`'s Playwright pin, and a test checks it:** a mismatch
  would run another Playwright's browsers than the one the tests load. (Claude, 2026-12-04)
- **The test files say which job runs them:** the slow tier gets a second marker, `# tier: slow-ui`.
  `scripts/check-slow.sh` takes the tier to run (`slow` or `slow-ui`; both when run by hand), and
  each CI job runs one. That changes specs/ci-fast-slow-tiers.md's "two tiers"; the fast/slow line
  by concept stays. (Claude, 2026-12-04; for the owner's go)
- **`webkit.sh`'s real install path on CI:** in the image, `webkit.sh` only checks the launch. Its
  download and apt steps keep their stub tests (`tests/ui-webkit.test.sh`) in the fast tier. Their
  real run moves to a scheduled weekly job that isn't required, on a plain runner. A red run there
  is a FINDINGS row, not a blocked PR.
  - Rejected: dropping the real run, which loses the only check that `webkit.sh` works against the
    real download host and apt.
  - (owner to decide; Claude's recommendation)

## Acceptance items

- **AC-1** `.github/workflows/ci.yml` has a job `slow-ui`, after `fast` (to be made a required check), in
  `mcr.microsoft.com/playwright:v<version>-noble` where `<version>` is `package.json`'s Playwright
  pin. It runs `scripts/check-slow.sh slow-ui`, and no step in it runs apt or
  `playwright install`.
- **AC-2** The `slow` job runs `scripts/check-slow.sh slow` on the runner with no
  `playwright install` step.
- **AC-3** Every test file marked `# tier: slow` or `# tier: slow-ui` runs in exactly one of the two
  jobs. A test feeds the tier check a file with a missing or unknown marker, and it fails.
- **AC-4** A test fails when the image's tag in `ci.yml` and `package.json`'s Playwright pin
  differ, fed both a matching and a mismatched pair.
- **AC-5** `jq` in CI comes from a pinned release URL with its sha256 checked before use, and a
  wrong checksum fails the step.
- **AC-6** A scheduled workflow, not required, runs `tests/ui-render-check-webkit.test.sh` weekly on
  a plain runner, so `webkit.sh`'s real download and apt steps keep running against the real
  services.
- **AC-7** On this change's PR, `slow-ui` and `slow` both pass — verified by review: the run's jobs
  and log.

## Out of scope

- Fixing the WebKit test's SIGPIPE race (F-2026-12-04-webkit-test-sigpipe-race): its own small
  PR, first.
- Projects' CI template (`runtime/templates/ci.yml`): projects keep installing browsers on the
  runner until this has run on the devshop for a while.
- Changing the required checks in GitHub's branch protection: the owner's manual step after merge
  (`slow-ui` added).
