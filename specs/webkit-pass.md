# WebKit in the session and an optional WebKit pass in the slow tier

**Go:** pending

## Intent

The owner's report and proposal (2026-11-29, in chat in a devshop session): "a portfolio layout bug
showed only in Safari (captions on the fold, MacBook Air). The cloud container has only Chromium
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
- **The render check gains a WebKit pass:** `render-check.mjs --browser webkit` runs the same views
  and rules in WebKit; the default stays Chromium. A project-specific test (a caption above the
  fold at one size) stays the project's own end-to-end test in its Playwright config. The owner,
  2026-11-29: "3. sounds good".
- **The opt-in is one devshop script the project calls:** `scripts/ui/webkit.sh`, a devshop-owned
  optional contract item, installs WebKit and its system libraries for the Playwright the project
  pins (its installed `node_modules/playwright`), into the default browser folder beside the image's
  Chromium, and checks that it launches. The project's `scripts/setup.sh` calls it, so session start
  runs it (sessions) and CI's slow job runs it (PRs). Opting in is that one call; turning on the
  WebKit pass is the project's `scripts/check-slow.sh` calling the render check with
  `--browser webkit`. Rejected: a flag in the environment's setup script, since that runs before
  anything knows the project's pin and lives outside the repo, where neither review nor CI can see
  it (Claude's proposal, 2026-11-29; the owner, 2026-11-29: "re 4 perhaps what you raised is what
  make sense to have, do adverarial review to decide").
- **The version is the project's pin, not the image's:** the script runs the project's own
  `node_modules/.bin/playwright`, so WebKit's build matches the Playwright the tests load. It never
  touches the image's Chromium, and never installs a second Playwright (Claude's proposal,
  2026-11-29, decided by the adversarial review at the owner's request).
- **A missing WebKit is never a pass:** the script exits non-zero when a download, the apt step or
  the launch fails, and says which; `render-check.mjs --browser webkit` exits 2 when WebKit can't
  load or launch, as it does for Chromium (CLAUDE.md: every check is proven to fail).
- **The session's network note is the platform's, not the devshop's:** the container's instruction
  not to run `playwright install` is the platform's prompt. The devshop's guidance (`ui.md`) says
  WebKit comes only through `scripts/ui/webkit.sh`, which installs for the pinned version, the case
  that instruction guards against (Claude, 2026-11-29).
- **Linux WebKit is close to Safari, not Safari:** a WebKit screenshot is evidence for the PR, and
  the owner's own Safari stays the final check for a Safari bug; `ui.md` says so (Claude and the
  website session, 2026-11-29).

## Acceptance items

- **AC-1** `runtime/templates/ui/webkit.sh`, run in a project whose `node_modules` holds a pinned
  Playwright, installs that version's WebKit and its system libraries, launches it headless, and
  exits 0 printing the WebKit version; run again with WebKit already there, it downloads nothing and
  still exits 0 after the launch check.
- **AC-2** `webkit.sh` exits non-zero and names the cause, never 0, when: the project has no
  installed Playwright; the WebKit download fails; the system-library install fails; WebKit installed
  but won't launch.
- **AC-3** `webkit.sh` leaves the image's Chromium where it was and still launchable, and installs no
  Playwright package of its own.
- **AC-4** `render-check.mjs --browser webkit --url <page> --out <dir>` runs every view and rule the
  Chromium run does, in WebKit, writes the same screenshots with a `webkit-` prefix, fails the same
  injected faults, and passes the baseline's example page.
- **AC-5** `render-check.mjs --browser webkit` exits 2 when WebKit can't be launched; an unknown
  `--browser` value exits 2; with no `--browser` it runs Chromium as before.
- **AC-6** The project contract lists `scripts/ui/webkit.sh` as an optional devshop-owned item;
  the upgrade copies it to a project that has it, like the other `scripts/ui/` files.
- **AC-7** `runtime/guidelines/ui.md` says how a project opts in (`scripts/setup.sh` calls
  `scripts/ui/webkit.sh`; `scripts/check-slow.sh` runs the render check with `--browser webkit`),
  that a WebKit pass is evidence and not Safari, and that a spec item asking for a WebKit screenshot
  needs the project opted in — verified by review: the section reads so.
- **AC-8** The devshop's slow CI job installs WebKit with the pinned Playwright and runs AC-4's
  WebKit cases, so the WebKit pass is tested on every devshop PR.
- **AC-9** FINDINGS.md has a row for the gap this change surfaced: a spec item the container
  couldn't meet passed the spec check and the spec review, and the reviewer failed the PR for it.

## Out of scope

- Firefox, and WebKit device profiles in a project's end-to-end config (the project's choice, once
  WebKit is there).
- Installing WebKit in projects that don't opt in, or in the devshop's bootstrap.
- A fold check (an element above the fold at a given size) in the render check: project-specific.
- Changing the platform's own instruction about `playwright install`.
