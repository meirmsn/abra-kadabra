# A spec item the session can't meet goes back to the owner before the go

**Go:** pending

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

- **Prose only, in the two places a spec is written and reviewed:** the intent skill's § 3 (the
  writer tries, in this session, anything an item needs beyond the repo's code) and § 4 (the
  reviewer's attack list gains "items needing something the session lacks", as a backstop), and one
  phrase in the spec template's comment. The writer tries, not the reviewer: the reviewer is a
  read-only helper that can name a need but can't be relied on to launch a browser. Rejected: a
  required `## Needs` section enforced by `spec-check.py` (a section most specs would fill with
  "none", and projects' CI would need an exemption for older specs), and a probe script over a
  fixed list of kinds (it goes stale and misses the next unusual need: a device, a key). If the gap
  shows up a third time after this, the `## Needs` section is the next step. (Adversarial review of
  the options, 2026-12-02; the owner, 2026-12-02: "Sounds good!")
- **No check script, so no proven-to-fail test:** CLAUDE.md exempts prose. The check written
  first is a before/after run instead: a fresh spec-review helper gets a synthetic spec with a
  WebKit-screenshot item, in this Chromium-only container, with today's wording, then with the new
  wording. Both results go in the PR's evidence. (Claude, 2026-12-02, told to the owner before
  their "Sounds good!")
- **The finding's row is deleted in this PR** (FINDINGS.md rules: a fixed row goes).

## Acceptance items

- **AC-1** `runtime/skills/intent/SKILL.md` § 3 says an item that can't be tested or done in this
  session goes back to the owner, never reworded; and that before the go, the writer tries once,
  in the session, anything an item needs beyond the repo's code (a browser engine, a device, a
  service, a credential, a host) — verified by review: the diff
- **AC-2** The same file's § 4 lists "items needing something the session lacks" among what the
  spec-review helper attacks — verified by review: the diff
- **AC-3** `runtime/templates/spec.md`'s comment under Acceptance items says every item is
  checkable from the repo with the tools the session has — verified by review: the diff
- **AC-4** `FINDINGS.md` has no row `F-2026-11-30-spec-item-session-cant-meet` — verified by
  review: the diff
- **AC-5** The PR's evidence has the before/after run: a fresh spec-review helper, given a
  synthetic spec whose item asks for a WebKit screenshot, in a session without WebKit, with the old
  and the new wording, and what each run said about that item — verified by review: the PR body
- **AC-6** `tests/skills-check.test.sh` still passes on the intent skill, and
  `spec-check.py runtime/templates/spec.md` still fails on the unfilled template as before —
  verified by review: both outputs in the PR's evidence

## Out of scope

- A `## Needs` section or any new `spec-check.py` rule; a probe script.
- Checking CI's config for each need: CI runs the same scripts the session does.
- Changing the reviewer (`runtime/reviewer/`) or how it reviews PRs.
- The WebKit opt-in itself (`specs/webkit-pass.md`).
