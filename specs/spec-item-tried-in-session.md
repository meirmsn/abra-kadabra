# A spec item the session can't meet goes back to the owner before the go

**Go:** "Go" (owner, 2026-12-03)

## Intent

Fixes finding F-2026-11-30-spec-item-session-cant-meet (med). A project's spec had an acceptance
item asking for a WebKit screenshot. The cloud session had only Chromium, so it couldn't be met.
The item passed `spec-check.py` and the adversarial spec review, got the owner's go, and surfaced
only when the reviewer failed the PR. The owner then dropped the item after the go. The same kind
of gap was seen earlier in the pilot web app: phone end-to-end tests used a WebKit device profile
in a Chromium-only container (L-55, F-TPL-03). So it has been seen twice.

The owner (2026-12-02, in another devshop session, answering "roadmap or keep watching?"): "fix in
child session each". On where the step lives, the owner (2026-12-02): "Do adversarial review to
think whether were ocercomplicatimng or actually doing sometjing sensible". On the result below:
"Sounds good!".

The WebKit case itself is already covered: since `specs/webkit-pass.md`, `guidelines/ui.md` says a
WebKit-screenshot item can't be met without the opt-in and goes back to the owner before the go.
This change covers the general gap, for any tool. Today's wording has two holes:

- the template says every item is "checkable from the repo", which a WebKit screenshot is, in
  principle;
- the intent skill says an item that "can't be tested or done" goes back to the owner, but nothing
  prompts anyone to try it.

## Decisions

- **Prose only, where a spec is written and reviewed:** the spec template's comment under
  Acceptance items holds the rule (the writer tries, in this session, anything an item needs beyond
  the repo); the intent skill's § 3 points to it, and its § 4 gives the spec-review helper "items
  needing what the session lacks" to attack, as a backstop. The writer tries, not the helper: the
  helper is read-only and can name a need but can't be relied on to launch a browser. Rejected: a
  required `## Needs` section enforced by `spec-check.py` (most specs would fill it with "none", and
  projects' CI would need an exemption for older specs), and a probe script over a fixed list of
  kinds (it goes stale and misses the next unusual need: a device, a key). (Adversarial review of
  the options, 2026-12-02; the owner, 2026-12-02: "Sounds good!")
- **The rule's detail lives in the template, not the skill:** the intent skill is at its one-page
  budget (60 lines, 588 of 600 words, `scripts/skills-check.py`), and § 3 already says to fill the
  template "as its comments say". The skill gains only a pointer of a few words. Rejected: trimming
  other rules out of the skill to make room. (Claude, after the spec review, 2026-12-02)
- **What "try" means:** once, without side effects: a browser or device launch, a command's
  presence, a credential's presence (never its use), a read-only call to a host. What the repo's
  own scripts install counts as available (a project that opted in to WebKit has it). A need the
  session lacks, or can't try safely, goes back to the owner before the go. A need only CI has (a
  deploy token, a preview host) is named as such in the item, so the owner sees it before the go.
  (Claude, after the spec review, 2026-12-02)
- **No check script, so no proven-to-fail test:** CLAUDE.md exempts prose. The check is a
  before/after demonstration instead (AC-5). One run of each wording shows the change works; it
  doesn't prove a rate. (Claude, 2026-12-02, told to the owner before their "Sounds good!")
- **If the gap shows up again,** it gets a new `FINDINGS.md` row naming this spec. A third
  occurrence is when the `## Needs` section is reconsidered.
- **The finding's row is deleted in this PR** (FINDINGS.md rules: a fixed row goes).

## Acceptance items

- **AC-1** `runtime/skills/intent/SKILL.md` § 3 says an item that can't be tested or done in this
  session goes back to the owner, and points to trying it first as the template says — verified by
  review: the diff
- **AC-2** The same file's § 4 lists items needing what the session lacks among what the
  spec-review helper attacks — verified by review: the diff
- **AC-3** `runtime/templates/spec.md`'s comment under Acceptance items says every item is
  checkable from the repo with what the session has or the repo's own scripts install; that before
  the go, the writer tries once, without side effects, anything an item needs beyond that (a
  browser engine, a device, a service, a credential, a host); that a need the session lacks or
  can't try safely goes back to the owner before the go; and that a need only CI has is named in
  the item — verified by review: the diff
- **AC-4** `FINDINGS.md` has no row `F-2026-11-30-spec-item-session-cant-meet` — verified by
  review: the diff
- **AC-5** The PR's evidence shows, in this session (Chromium only, no WebKit opt-in): the
  writer's try of a WebKit launch and its failure; and a fresh spec-review helper, given a synthetic
  spec whose item asks for a WebKit screenshot in a project without the opt-in, run with the old
  and with the new wording, and what each run said about that item — verified by review: the PR
  body
- **AC-6** `scripts/skills-check.py runtime` prints no warning for the intent skill, and
  `spec-check.py runtime/templates/spec.md` still fails on the unfilled template — verified by
  review: both outputs in the PR's evidence

## Out of scope

- A `## Needs` section or any new `spec-check.py` rule; a probe script.
- A step that reads CI's config for each need: a need only CI has is named in the item instead.
- Changing the reviewer (`runtime/reviewer/`) or how it reviews PRs.
- The WebKit opt-in itself (`specs/webkit-pass.md`).
