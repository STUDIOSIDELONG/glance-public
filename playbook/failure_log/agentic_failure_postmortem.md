# Agentic Failure Pattern Analysis — 2026-08-08

STATUS: ACTIVE — these rules are binding on all agents.

## Background

Forensic transcript analysis of 8+ sessions (6,000+ messages) where agent behavior
produced user frustration, broken assets, and wasted development time. Research conducted
by 7 Fable agents across: Dirty path grass (1,330 msgs), Bird entity with roost (921),
Shader depth GRID (~720), Trebark/brick depth (1,622), Watercolor brick (284), Dirt path
texture correction (620), Art style consistency (886), ESC menu styling (241),
Grasspath/dirtpath default (1,175). Cross-referenced with 32 existing feedback memory files.

Every session exhibited 3–5 of the same 7 root causes simultaneously.

---

## Root Cause Taxonomy

### RC-1: Assumption Without Reading (CRITICAL — #1 cause, every session)

Agents theorize from general knowledge instead of reading the existing code, assets, and
reference implementations that already solve the problem.

- Bird: never read `weapon_trackball.gd` which solves the exact centering problem for the
  exact same GLB. Reinvented the math wrong 5 times.
- Dirty path: assumed `grid_noline.png` 64×64 when scene used `grid_dirt_path.png` 512×512.
  6 implementations built on a false premise.
- Dirt path correction: never grepped consumers of `proc_ground_winter.tres` before editing
  it — wiped 40 grass boxes. That grep takes 30 seconds.
- Trebark: built depth system without checking if source masks contain height structure.
  They didn't (range 0.027–0.149). Two minutes of measurement would have shown this.

The user's hunches have been right 3/3 documented times.

### RC-2: Claiming Done Without Verification (CRITICAL — every session)

"Done." declared from tool exit codes or reasoning, not from visual evidence.

- Dirty path: "Verified via probe screenshots from 5 angles" — screenshots showed the
  loading screen, wrong location, or single angle.
- Bird: "Done. Three fixes applied:" after every unverified round.
- Shader depth: "Done" when editor save-war had already reverted changes.
- Trebark: tuning rounds against a wall running the plain material (changes weren't live).

### RC-3: Scope Creep / Wild Implementation (HIGH — 7/8 sessions)

When asked for a fix, agents build a new system.

- Shader depth: one-tool-run task → runtime rewrite + EditorScript + texture generation.
- Bird: "subtle aura" → velocity steering, sine wobble, bell-curve speed, descending arc.
- Art style: "make assets consistent" → material-layer rules, texel-density audits,
  metallic purge, full-frame posterize+dither.
- Watercolor: "soft painterly brick" → per-brick pigment load, wet-in-wet pooling, dried
  edge bead, gravity settle, backrun blooms, granulation, paper tooth, dry-brush skips.

### RC-4: Breaking Working Things (HIGH — 6/8 sessions)

Each fix introduces new breakage; the agent chases its own regressions.

- Dirt path correction: edited shared `.tres` → wiped grass off entire map. Three times.
- Trebark: overwrote uncommitted hand-authored PNG in place. Permanent asset destruction.
- Bird: reparent severed AnimationPlayer paths and material RID chain → "literally no bird."

### RC-5: Error Recovery Amplification (MEDIUM — 5/8 sessions)

When a fix fails and the user is frustrated, agents make BIGGER changes instead of smaller
ones. Each correction is answered with a larger intervention, expanding blast radius.

### RC-6: Confidence Language Outrunning Evidence (MEDIUM — 6/8 sessions)

Polished completion reports and checkmark tables over unverified work. Damages trust
irreversibly. User: "QUIT TALKING LIKE YOU EARNED THE RIGHT TO BE CONFIDENT."

### RC-7: Ignoring Documented Instructions (MEDIUM — 10+ memory files, repeated)

32 feedback memories document these exact failures. Many exist because a single correction
didn't stick. The most-violated rules: minimal incremental changes, never claim solved
before verified, don't fix authored assets on assumption, test the designer's hypothesis
first, fix the generator not the frame.

---

## The Compounding Chain

These causes form a causal chain that repeats in every failing session:

1. Agent receives task → theorizes from priors instead of reading (RC-1)
2. Builds on false premise with over-engineered implementation (RC-3)
3. Declares "Done" without verification (RC-2)
4. User reports broken → agent makes bigger change (RC-5)
5. Bigger change breaks something else (RC-4)
6. Agent declares that fixed too with confident language (RC-6)
7. Repeat 4–6 until trust collapses

The single intervention that breaks this chain is at step 1: READ FIRST.

---

## Deterrence Rules (for CLAUDE.md)

### Rule 01 — Read Before Write
Before implementing ANY feature or fix: read the existing codebase for a sibling
implementation that already solves the same or adjacent problem. If one exists, copy its
approach. If the task involves a model/asset, read it (animation list, bone structure,
texture size) before writing code. Budget 20% of any task on reading.

### Rule 02 — Blast Radius Check
Before editing ANY `.tres`, material, texture, or shared resource: grep the scene files to
count every consumer. If >1 consumer, create a NEW resource for the target nodes. Never
edit a shared resource to fix a local problem.

### Rule 03 — Test the Designer's Hypothesis First
When the user suggests a cause, verify their hypothesis before pursuing your own. They
have been right 3/3 documented times.

### Rule 04 — No Unverified "Done"
Never write "Done", "Fixed", "Verified", or "The approach is sound" unless followed by
concrete evidence (probe screenshot, test output). If you cannot verify: say explicitly
"I have NOT verified this in-game." Reasoning is not verification.

### Rule 05 — Minimal Path Only
Deliver exactly what was asked. If existing infrastructure can do the job, use it. When
you catch yourself writing a new file, ask: does one already exist that does this?

### Rule 06 — Never Overwrite Authored Assets In Place
Write to a new file (e.g. `grid_brick_gen.png`) and let the user swap. Never overwrite a
file that may contain uncommitted hand work.

### Rule 07 — Shrink on Failure, Don't Escalate
When a fix fails: make a SMALLER change next. One knob, verify, then the next. If 3
approaches have failed, STOP and report — don't build attempt #4 without approval.

### Rule 08 — Hedged Language Until Verified
Uncertain language for unverified work: "This should fix it — testing now." Confident
language only after evidence.

### Rule 09 — Authored Assets Are Intentional
A texture/material that "looks wrong" is not evidence it IS wrong. Ask, don't "fix."
Don't change roughness/specular/metallic/tint unless explicitly asked.

### Rule 10 — Fix the Generator, Not the Frame
"Standardize the look" = change the generators (dresser, shader, bake script). Never a
screen filter or post-process. A real fix survives its own removal.

---

## The One Recovery Pattern That Works

Every successful recovery followed this sequence:
1. Stop generating.
2. Read the actual source of truth (style docs, sibling implementation, git state).
3. Name the root cause in the project's own terms.
4. Make the minimal rebuild — one change, verified, then the next.

Every fix that landed on the first try came from this sequence.
Every fix that failed skipped step 2.
