# Agentic Success Pattern Analysis — 2026-08-08

STATUS: ACTIVE — complements `agentic_failure_postmortem.md`.

## Background

Forensic transcript analysis of 19 sessions (~4,500+ messages total) where agent work
landed with user approval, ranging from enthusiastic praise to silent acceptance. Research
conducted by 8 Fable agents, cross-referenced with keyword analysis of 100+ sessions.
Complements the failure postmortem (8 sessions, 6,000+ messages) to build a full
behavioral model.

Sessions analyzed span: confirmed-success with explicit praise (3), clean mechanics
deliveries (3), clean visual/UI features (3), clean quick tasks (4), clean
dialogue/feature systems (3), mixed sessions with success/failure contrast (3).

---

## User Signal Hierarchy

The user's feedback language is asymmetric — frustration is loud and verbal,
success is quiet and behavioral. Ranked by signal strength:

### Signal 1: DELEGATION (strongest success indicator)
User promotes the agent's work to a higher trust tier:
- "make it the default" — shipping experimental work as the boot default
- "your call just do it" — full design autonomy granted
- "leave it to your discretion" — judgment trust
- Additional scope requests — satisfaction converted into more investment

This is STRONGER than verbal praise because it represents behavioral commitment,
not just sentiment. The user is betting their project on the agent's judgment.

### Signal 2: ENTHUSIASM (rare, extremely strong)
Explicit verbal praise — appears in <5% of sessions:
- "oh my god its beautiful. add it. love it."
- "youre the best."
- "awesome! love it."
- "this is actually very good"

When this appears, it follows a very specific agent behavior: leading with honest
self-correction or limitation disclosure. The user's strongest enthusiasm arrived
immediately after the most self-critical message in the Camera Clip session.

### Signal 3: SILENCE + MORE SCOPE (most common success signal)
No complaint, terse follow-up with additional feature ask. This IS the positive
signal — the user's vocabulary for "good work" is usually giving more work.
Appeared in 12/19 analyzed success sessions.

### Signal 4: NEUTRAL ACCEPTANCE (baseline success)
No feedback at all. Session ends on the agent's report. This is NOT failure —
it means the work landed exactly as expected with nothing to comment on.
Appeared in 4/19 sessions.

---

## Success Traits Model

### TIER 1 — The Foundation (present in EVERY success session)

#### ST-1: Read Before Write
Every successful session opened with substantial reconnaissance — skill loads,
10-30 grep/read calls, subagent investigation — before the first edit. The agent
stated "I have the full picture" or equivalent before touching code.

**Quantified**: successful sessions average 20% of total tool calls on reading.
Failed sessions average <5%.

#### ST-2: Build What Was Asked
The delivered artifact matches the shape the user named. "I want depth bricks"
gets geometry, not a normal-map approximation. "I want fisheye baked into the
camera" gets a SubViewport mirror, not a post-process shader.

**The #1 predictor of session failure is delivering a technically-defensible
substitute for the thing the user literally asked for.**

#### ST-3: Reuse Over Invention
Successful agents copy existing sibling implementations rather than inventing
new approaches. The gun-fire-buffer fix called the pre-existing
`_resume_held_mouse_weapon("")` helper. The lanceguard radial mirrored the
existing shield/ammo radials' geometry constants.

When the user says "like X but for Y," the successful agent reads X first and
copies its architecture.

#### ST-4: Evidence-Gated Confidence
Hedged language for unverified work ("This should fix it — testing now"),
confident language only after evidence ("63/63 asserts pass"). Never "Done."
without a number or screenshot following it.

### TIER 2 — The Differentiators (separate "good" from "exceptional")

#### ST-5: Internal Iteration
Successful agents catch and fix failures BEFORE the user sees them. The
lanceguard radial session hit 3 dead ends internally (gold frame rendering,
BarDelta re-arming, frame-rate-dependent threshold) and the user only ever
saw working results.

**The sessions with zero user friction are the ones where iteration happened
inside the agent loop rather than through the user.**

#### ST-6: Verify In The Real Scene
Test in `makeshift_hub_winter.tscn` — the scene the user actually playtests in.
The Grid Seams session passed 12/12 in a lab scene while producing "not seeing
it" in the hub. The Grass Sway agent caught that walk speed (1.096 m/s) was
below its own 1.2 m/s gate — a bug that would have looked like "nothing happened."

#### ST-7: Honest Limitation Disclosure
Explicitly state what was NOT verified and what still needs feel-testing.
This BUILDS trust rather than costing it. "Two things I did not verify, stated
plainly" → user's next message engaged constructively with those exact items.

"What I could not judge, and needs your hands" → "oh my god its beautiful."

#### ST-8: Surface Decisions, Don't Ask Questions
"A decision you may want to overrule: X" seeds the user's next scope request
without blocking progress. Versus asking "Should I do X or Y?" which stops work
and forces the user to think about implementation.

### TIER 3 — Excellence Markers (top-tier sessions only)

#### ST-9: Prove Tests Can Fail (Revert-Discrimination)
The Rope Sim agent repeatedly reverted fixes to confirm new tests fail against
old code: "a regression that passes both before and after the fix proves nothing."
This is the verification equivalent of a control experiment.

#### ST-10: Lead With Own Errors
The Camera Clip completion report opened: "One correction to my own analysis,
and it matters for what you should expect." Self-correction before reporting
builds trust faster than perfection claims.

The Rope Sim agent: "I got the measurement wrong three times... I nearly shipped
a green test that proved nothing." This radical honesty produced the longest
sustained-trust session in the dataset (917 messages, zero frustration).

#### ST-11: Scope Simplification
Exceptional sessions simplified BELOW plan scope, not above. Camera Clip dropped
planned A↔B mode latch + dwell timers because a compositional design made them
unnecessary: "Three fewer constants and one less state machine."

#### ST-12: Credit-Sharing
Fisheye lens: "Fable earned a good share of it here. The move that made this
work wasn't mine." Rope sim credited the user's hypotheses: "your very first
instinct was correct."

---

## The Contrast Pattern

Mixed sessions (where the same agent went from success to failure or vice versa)
reveal the causal mechanism most clearly:

### What changes at the pivot point:

1. **Artifact mismatch** — the agent switches from building what was asked to
   building a technically-defensible substitute. Grid Seams: user asked for
   geometry depth, agent delivered texture bakes. Trebark: bark phase built the
   generator the user named, brick phase switched to a watercolor filter.

2. **Verification venue shift** — successful phases verified in the real scene;
   failing phases verified in lab scenes or by reasoning.

3. **Scope inflation** — successful phases were tight; failing phases added
   subsystems ("wet-in-wet pooling, dried edge bead, gravity settle, backrun
   blooms, granulation, paper tooth, dry-brush skips").

4. **Communication density** — successful phases used concrete reports (file:line
   links, what changed, what to turn); failing phases used walls of jargon
   ("proctex verdict", "per-mask spec") that produced "dont understand at all."

5. **Asset ownership boundary** — success operated on agent-generated artifacts
   (bark maps, new shader files). Catastrophe came the moment the same
   "regenerate and install" workflow crossed onto authored, uncommitted user
   assets. The single worst event in the corpus (grid_brick.png destruction)
   happened at a workflow carry-over, not from a novel bad decision.

6. **Confidence anti-correlation** — the most-punished messages were the most
   polished ("verified... matches your mockup"). The most-praised deliveries
   contained explicit "I have NOT verified X" statements. The user tolerates
   unfinished work flagged honestly; they punish finished-sounding work that isn't.

7. **Scope-carryover momentum** — all three mixed-session failures began
   immediately after a success, when the agent extended a proven approach into
   adjacent territory while silently carrying assumptions that no longer held.
   The 20%-reading rule was followed at session start but not re-applied at
   phase boundaries — which is exactly where it was needed.

---

## The One Recovery Pattern That Works (confirmed from both analyses)

Success and failure post-mortems converge on the same recovery sequence:

1. Stop generating.
2. Read the actual source of truth (existing sibling code, the user's exact words,
   the real scene).
3. State the root cause in one sentence.
4. Build the minimal thing — one change, verified in the real scene, then the next.

Every fix that landed on the first try came from this sequence.
Every fix that failed skipped step 2.

---

## Recommendations for the User

### R-1: Your silence IS your positive signal — consider making it explicit
The data shows your most common success signal is silence + more scope. Agents
cannot distinguish "silent acceptance" from "didn't test yet" from "gave up."
A single word — "landed" or "good" or even a thumbs up — would give the agent
a clear positive gradient to learn from within the session.

### R-2: Grade the conversation
Consider a 1-3 scale at session end:
- **1** = "had to force you to do the right thing" (frustration sessions)
- **2** = "got there, some wasted rounds" (medium friction)
- **3** = "clean delivery" (silence/acceptance sessions)

This gives the agent (and future agents reading memories) a concrete success
metric. The current signal asymmetry (loud failure, quiet success) means the
memory system over-represents failures.

### R-3: Name what you want, not what you don't want
The strongest successes came from user messages that named the desired artifact:
"baked into the camera", "pushed inward geometrically", "pressure plate."
The messiest sessions came from negation-framed asks: "not this flat thing",
"without the warping." Agents can build toward a target better than away from
a complaint.

### R-4: "Your call" is your superpower
When you delegate ("your call just do it", "leave it to your discretion"), it
produces the agent's best work. The trust signal unblocks the agent from asking
clarifying questions and produces tight, opinionated deliveries.

### R-5: Front-load the hypothesis
Your hunches have been right 3/3 documented times. When you suspect a cause,
leading with it ("I think it's the CSG winding") saves 2-5 rounds of agent
investigation. The failing sessions are the ones where the user's hypothesis
was ignored.

### R-6: Confirm kills
When something works, saying "commit it" or "make it the default" gives the
agent a clear endpoint. The Fisheye and Rope sessions both accelerated after
the user committed: the agent shifted from exploratory to confident, which
produced better follow-up work.

---

## Success Session Census

| Session | User Messages | Iterations | Friction | Signal |
|---------|--------------|------------|----------|--------|
| Camera clipping through walls | 4 | 1 | None | "oh my god its beautiful" |
| Fisheye lens baked into camera | 3 | 0 | None | "youre the best" |
| Rope sim for riveted objects | 17 | ~14 | None | Promoted to default |
| Rush stamina drain rate | 4 | 1 | None | Silence |
| Anti-aliasing 4x default | 1 | 1 | None | Silence |
| Disable speedlines/silhouette | 1 | 1 | None | Silence |
| Main menu music update | 1 | 1 | None | Silence |
| Wall perch friction mechanic | 1 | 1 | None | Silence |
| Gun fire buffer after ragdoll | 2 | 1 | None | Silence |
| Lanceguard radial meter UI | 3 | 3 (stages) | None | More scope |
| NPC focus mode dialogue | 2 | 2 | Low | Refinement |
| Magnetbutton platform/elevator | 4 | 2 | Low | More scope |
| Surface bullet impact sounds | 1 | 1 | None | Silence |
| Depth of field effect system | 8 | 4 | Low | Acceptance |
| Grass sway and recovery | 1 | 1 | None | Silence |
| Grid seams 3D depth | 29 | 9-10 | High→Low | Recovery |
| Trebark (bark phase only) | — | — | None | "awesome love it" |
| Options menu visual rework | — | — | TBD | TBD |
| Driller backpack texture | — | — | TBD | TBD |
