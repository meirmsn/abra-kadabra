# WebKit in the session and an optional WebKit pass in the slow tier

**Go:** "A" (owner, 2026-11-30, answering "If A is right, say \"go\"": option A, the slow tier installs WebKit and a session runs `scripts/ui/webkit.sh` on demand, with the spec as it stood)

## Intent

The owner's report and proposal (2026-11-29, in chat in a devshop session), with the project's page
and feature replaced by a description in brackets: "a [layout] bug showed only in Safari ([a page's
layout at the fold], MacBook Air). The cloud container has only Chromium
(Playwright 1.63.0, /opt/pw-browsers), and its instructions say not to run `playwright install`, so
a spec item asking for a WebKit screenshot couldn't be met and the reviewer failed the PR. Proposal:
WebKit in the session container (setup script installs it for the pinned Playwright) and an optional
WebKit pass in the slow tier (render check or e2e)."

Why: a layout bug that shows only in Safari can't be seen, tested or screenshotted in a session or
in CI today, so a spec item that asks for it can't be met. It happened once, in the website project
(a spec item asking for a WebKit screenshot at 1470 × 837 was dropped after the go). Earlier, in the
pilot web app, a Chromium-only install failed every phone end-to-end spec that used a WebKit device
profile (L-55, F-TPL-03).

Shown possible on 2026-11-29 in a cloud session (Ubuntu 24.04, root, the image's Playwright
1.63.0): `playwright install webkit` downloaded WebKit 2359 in 11 s (299 MB, from a host the
network allows); its launch then failed on 11 missing system libraries; `playwright install-deps
webkit` installed them with apt in 15 s (93 packages); WebKit 26.6 then launched, laid out a page
and wrote a screenshot at 1280 × 800, and the image's Chromium 158 still launched. Another session
found that `playwright.download.prss.microsoft.com` answers 403 through the proxy while
`cdn.playwright.dev` is reachable.

## Decisions

- **Built now, ahead of the roadmap's open entries:** the owner, 2026-11-29: "1 Build now".
- **Opt-in per project, never every session:** a project that wants WebKit says so in its repo;
  others pay nothing (each fresh container would otherwise pay about 30 s, 300 MB and an apt
  install as root). The owner, 2026-11-29: "2 opt-in". Rejected: installing it in every
  environment's bootstrap (Claude's proposal, 2026-11-29).
- **The render check gains a WebKit pass, every rule in both engines:** `render-check.mjs
--browser webkit` runs the same views and rules in WebKit; the default stays Chromium. A
  project-specific test (an element above the fold at one size) stays the project's own end-to-end
  test in its Playwright config. The owner, 2026-11-29: "3. sounds good". Rejected after
  measuring: WebKit running only the layout rules, or skipping rules that misfire (Claude's first
  recommendation, overturned by the second adversarial review the owner asked for, 2026-11-29:
  "what would be simple and reliable").
- **The check forces a rendering update before it measures:** in WebKit, right after a load or a
  reload, the computed style of `body` and `main` is stale (background transparent, colour black,
  padding 0) when a script precedes the stylesheet in `<head>`, as the baseline's `example.html`
  has it, though layout and paint are right. Waiting doesn't fix it; a screenshot does. So the
  check's one load step takes a throwaway screenshot before any reading, in both engines. Measured
  2026-11-29: without it, the real render-check test fails the example page in WebKit (a false
  theme-toggle finding); with it, the whole test passes in WebKit and still in Chromium. Rejected:
  excluding the colour, theme and contrast rules from WebKit; reordering the template's `<head>`,
  which wouldn't fix a project that orders it the other way (the review, 2026-11-29).
- **A crash is "couldn't judge", never "findings":** one WebKit page crash was seen in two full
  test runs (the next run passed); today an unexpected Playwright error mid-run exits 1 with no rule
  named. The check exits 2 naming it, in both engines (the review, 2026-11-29).
- **A WebKit page crash runs the check once more, and no run hangs (changed after the go):** while
  building, WebKit's page crashed 7 times in about 270 whole-check runs (1 in 120 page loads in a
  loop of the pressed-state step), only when the check presses
  buttons for the pressed-state rule (a real press is the only way WebKit shows that state); the
  crash is WebKit's, and a real crash sometimes left Playwright waiting forever instead of failing.
  So a WebKit page crash starts the whole check once more, a second crash can't be judged, and a time
  limit (`--time-limit <seconds>`, default 300) ends a run that hangs with exit 2. Rejected: no
  rerun, which would fail about every other devshop slow run for no fault of the page; skipping the
  pressed-state rule in WebKit, which loses a rule (AC-4). The owner, 2026-12-01, choosing between
  "try once more" and "never retry": "1".
- **The opt-in is one devshop script, called by the slow tier:** `scripts/ui/webkit.sh`, a
  devshop-owned optional contract item, makes WebKit launchable for the Playwright the project has
  installed. The project's `scripts/check-slow.sh` calls it just before
  `render-check.mjs --browser webkit`, so only the slow tier pays for it: in CI's slow job on every
  PR, and in a session whenever the slow tier runs. In a session that needs only a WebKit
  screenshot, Claude runs `scripts/ui/webkit.sh` directly (`ui.md`). Rejected:
  - the environment's setup script, the owner's own words ("setup script installs it"). It lives
    outside the repo, so neither review nor CI sees it; it belongs to the environment, and most
    projects share the Default one, so it can't be opt-in per project; and it never runs in CI.
    This departs from the owner's words and needs their confirmation at the go.
  - the project's `scripts/setup.sh`. CI runs it in the fast, slow and deploy jobs, so every fast
    run and every deploy would pay about 300 MB and an apt install. Its contract allows "no network
    beyond the registries", and it runs at every session start under a 600 s timeout.
    (Claude, 2026-11-29, from the adversarial review the owner asked for: "re 4 perhaps what you
    raised is what make sense to have, do adverarial review to decide".)
- **The version is the project's installed Playwright, checked against its pin:** the script reads
  `node_modules/playwright/package.json`'s version and runs that package's own CLI, so WebKit's
  build is the one the tests load. Each Playwright release names its own WebKit build, so one
  installed by the image's Playwright works only for a project on the image's version. When the
  installed version differs from the lockfile's (a stale `node_modules`), the script stops rather
  than install for the wrong one. It never installs a Playwright package, and never sets
  `PLAYWRIGHT_BROWSERS_PATH`: WebKit goes where the project's Playwright looks (`/opt/pw-browsers`
  in the cloud image, `~/.cache/ms-playwright` on a GitHub runner). A project on another version
  than the image's gets a working WebKit pass in a session, while its Chromium pass there already
  needs that version's Chromium; that is unchanged here (the review, 2026-11-29).
- **Launch first, install only what's missing:** the script launches WebKit first and is done when
  that works. Otherwise it downloads WebKit if absent, launches again, and runs the system-library
  install only if that launch fails. A second run with WebKit working touches neither the network
  nor apt. Runs in one browsers folder are serialized with a lock, so the reviewer and Claude can't
  install at the same time. Without root and without passwordless sudo, it stops at once and names
  the cause; it never waits on a password prompt (the review, 2026-11-29).
- **A missing WebKit is never a pass:** the script exits 2 (the devshop's "couldn't run") and
  names the cause on stderr when the install fails, the system libraries can't be installed or
  WebKit won't launch; a partial download is never reported as installed; `render-check.mjs --browser webkit` exits 2 when WebKit can't
  load or launch, as it does for Chromium (CLAUDE.md: every check is proven to fail).
- **The session's network note is the platform's, not the devshop's:** the container's instruction
  not to run `playwright install` is the platform's prompt. The devshop's guidance (`ui.md`) says
  WebKit comes only through `scripts/ui/webkit.sh`, which installs for the pinned version, the case
  that instruction guards against (Claude, 2026-11-29).
- **Linux WebKit is close to Safari, not Safari:** a WebKit screenshot is evidence for the PR, and
  the owner's own Safari stays the final check for a Safari bug; `ui.md` says so (Claude and the
  website session, 2026-11-29).

## Acceptance items

- **AC-1** `runtime/templates/ui/webkit.sh`, run from a project whose `node_modules` holds
  Playwright at its lockfile's version, makes that version's WebKit launch headless and exits 0
  printing the WebKit version; run again with WebKit working, it runs no download and no apt step
  and still exits 0 after the launch check.
- **AC-2** `webkit.sh` exits 2, naming the cause on stderr, never 0, when: no Playwright is
  installed; the installed version differs from the lockfile's; the WebKit download fails; the
  system libraries are needed and the user is neither root nor has passwordless sudo (it exits at
  once, without prompting); the system-library install fails; WebKit still won't launch.
- **AC-3** `webkit.sh` installs no Playwright package, never sets `PLAYWRIGHT_BROWSERS_PATH`, and
  leaves a Chromium already in the browsers folder in place and launchable.
- **AC-4** `render-check.mjs --browser webkit --url <page> --out <dir>` runs every view and rule the
  Chromium run does, in WebKit, writing the screenshots as `webkit-<width>-<theme>.png`; it passes
  the baseline's example page and fails each injected fault the Chromium run fails, naming the same
  rule.
- **AC-5** `render-check.mjs --browser webkit` exits 2 when WebKit can't launch, with a message
  naming `scripts/ui/webkit.sh`; `--browser` with no value or an unknown value exits 2; with no
  `--browser` it runs Chromium as before, and the existing Chromium tests still pass.
- **AC-6** The project contract lists `scripts/ui/webkit.sh` as an optional, devshop-owned,
  executable item, and `runtime/project-files.txt` lists it as optional, so the upgrade copies it to
  a project that has it; the render check's contract text names both browsers.
- **AC-7** `runtime/guidelines/ui.md` says how a project opts in (`scripts/check-slow.sh` runs
  `scripts/ui/webkit.sh`, then the render check with `--browser webkit`), that a spec item asking for a
  WebKit screenshot is met by `scripts/ui/webkit.sh`, then the render check with `--browser webkit`,
  with its `webkit-*` screenshots in the PR, that a WebKit pass is evidence and not
  Safari, and that a spec item asking for WebKit needs the project opted in — verified by review:
  the section reads so.
- **AC-8** The devshop's slow CI job runs `runtime/templates/ui/webkit.sh` from the repo root and
  then the render-check test's cases in both engines, so the shipped script and the WebKit pass run on every devshop PR —
  verified by review: the job's steps and a green slow run's log.
- **AC-9** FINDINGS.md has a row for the gap this change surfaced: a spec item the container couldn't
  meet passed the spec check and the spec review, and the reviewer failed the PR for it — verified
  by review: the row.
- **AC-10** In either engine, a browser or page crash or any other unexpected Playwright error
  during the run exits 2 naming it, never 1 or 0, and a run that outlasts its time limit exits 2
  naming the limit; a WebKit page crash first runs the whole check once more, and only a second
  crash exits 2 (owner, 2026-12-01: "1").

## Out of scope

- Firefox, and WebKit device profiles in a project's end-to-end config (the project's choice, once
  WebKit is there).
- Installing WebKit in projects that don't opt in, or in the devshop's bootstrap.
- A fold check (an element above the fold at a given size) in the render check: project-specific.
- Changing the platform's own instruction about `playwright install`.
- Closing the gap AC-9 logs (a spec check or spec review that catches an item the container can't
  meet): logged only.
- Installing WebKit at session start: a session gets it when the slow tier runs, or on demand.
