---
name: double-trouble
description: >-
  Run a calibrated two-agent adversarial audit and symmetric cross-examination
  on any concrete idea, plan, architecture, thesis, or decision. Use when the
  user says "double trouble" or asks to adversarially stress-test something
  with two independent agents.
---

# double-trouble

Two independent auditors stress-test one concrete bet across orthogonal lenses,
then cross-examine each other to eliminate both **false passes** (missed facts,
hidden failure modes, compounding blind spots) and **false kills** (lazy
skepticism, mistaking solvable friction for blockers, or sycophantic pile-ons).

Do not use this for open-ended brainstorming. Feed it a concrete proposal,
decision, or thesis with clear stakes and constraints.

## Budget & Stop Rules

- **Max 2 rounds:** Round 1 = independent parallel audits. Round 2 = symmetric
  cross-examination between the same two auditors.
- **Skip Round 2** when both auditors already converge on an evidence-backed
  unanimous `KILL` or clean unanimous `GO` with no open disputes.
- **Do not run Round 3+** unless the user asks; extra rounds degrade into nits,
  over-indexing, or drifting off-scope.
- **Clean up:** Terminate both subagents before writing the final synthesis.

## 1. Frame the Bet & Pick Two Orthogonal Lenses

Write a tight 5-10 line **Target Brief** before spawning:
- What is being proposed or decided (framed neutrally — never telegraph whether
  the user hopes it passes or fails).
- **Hard binary red lines only** (legal, physical, or non-negotiable scope walls).
- **Strip out soft target metrics and desired numbers** (e.g., target revenue,
  desired margin, hoped-for latency/ROI). Keep those hidden in coordinator
  context until Step 5 so auditors measure reality instead of anchoring to or
  gaming your numbers.

Split the audit into **two genuinely non-overlapping lenses** matched to the
problem so neither auditor dilutes its focus. Examples:
- *Idea / venture:* External reality (demand, substitutes, buyer behavior) vs.
  Internal reality (execution, technical/legal limits, unit economics).
- *Architecture / eng:* Failure modes, scale, security & hidden coupling vs.
  Simplicity, maintainability, migration cost & opportunity cost.
- *Strategy / thesis:* Empirical counter-evidence & base rates vs. Second-order
  consequences, incentives & execution traps.

## 2. Anti-Bias Calibration (Mandatory in Both Prompts)

1. **Symmetric error penalty:** False kills are just as bad as false passes.
2. **Metric blindness (anti-anchoring):** Auditors measure empirical ranges from
   evidence (realistic cost, pricing, latency, effort, timeline) without being
   seeded with aspirational targets or user preferences to confirm or nitpick.
3. **Separate `Fatal Flaws` from `Solvable Friction`:** Hard work, ugly edge
   cases, or manageable trade-offs are friction — never kills.
4. **Evidence-only claims:** Every kill or pass claim must cite verifiable
   evidence (live search, codebase/files, primary sources, explicit math). No
   vibes, vague hedging, or invented percentages.
5. **Strict Fatal-Flaw Bar:** Only claims that violate a hard binary red line,
   hit a proven structural impossibility, collapse the core objective, or create
   an unresolvable catch-22 qualify as fatal.

## 3. Round 1 — Independent Parallel Audits

Spawn **both auditors in parallel** as independent subagents on your current
model with fresh context (no parent brainstorm history) and whatever research
tools the subject requires (web search for external claims, file/repo access for
technical work; never a read-only/offline stub if external verification is
needed). Wait reactively for both replies; never poll.

**Round 1 brief template:**

```text
You are a subagent. Don't run memo.

You are Auditor [Alpha: <Lens A> | Beta: <Lens B>] in a calibrated two-agent
adversarial audit. Verify claims with live tools/evidence — zero guesswork.

### Subject Under Audit
<5-10 line neutral Target Brief + hard binary red lines ONLY; omit soft target metrics>

### Calibration Rules
- False kills are JUST as bad as false passes.
- Measure empirical reality independently (realistic ranges for cost, pricing,
  effort, timeline, or performance) — do not guess what answer is wanted.
- Never kill something on vague skepticism or solvable complexity.
- Separate **Fatal Flaws** (violates a hard red line, structurally impossible,
  or destroys the core goal) from **Solvable Friction** (hard work, trade-offs,
  or constraints that can be designed around).
- Every claim must cite concrete, verifiable evidence.

### Required Output
1. Verdict: `GO` | `MUTATE` | `KILL`
2. Two-column table: **Fatal Flaws (with evidence)** vs. **Solvable Friction**
3. Dense, evidence-backed findings for your lens only (zero fluff, zero emojis).
4. Sharpest mutated version of the bet (only if `MUTATE` or `GO`).

After replying, wait for Round 2 cross-examination.
```

## 4. Round 2 — Symmetric Cross-Examination

Check Round 1 verdicts:
- **Unanimous evidence-backed `KILL`** or **clean unanimous `GO` with no open
  disputes** -> Skip Round 2, terminate both subagents, go to Step 5.
- **Any `MUTATE`, split verdict, or untested escape hatch** -> Send each
  existing auditor the other's full Round 1 brief:

```text
## Round 2 Symmetric Cross-Examination

Here is the other independent auditor's Round 1 brief:
<paste brief>

Your two mandatory jobs (verify with fresh evidence — do not echo):
1. **Try to DISPROVE the other auditor's kill claims.** If they exaggerated a
   solvable friction or missed evidence, overturn it. If a kill holds up,
   concede cleanly.
2. **Attack their optimistic assumptions and proposed mutation.** Check whether
   their fix collides with your lens's constraints (creating a catch-22 or
   breaking the core objective).

End with a final decisive verdict: `GO` (exact narrowed scope) or `KILL`.
```

Wait for both Round 2 replies, then terminate both subagents.

## 5. Coordinator Spot-Check & Synthesis

Before reporting a final **`GO`** (or a close **`KILL`**), run 1-2 fast
independent checks yourself on the single most decisive claim so you never
rubber-stamp subagent consensus.

Only NOW compare the auditors' unbiased empirical ranges against the user's
hidden target metrics (e.g., desired revenue, margin, timeline, effort) to make
the final call.

Deliver a crisp verdict:
- **Final Verdict:** `GO` (exact narrowed scope) | `KILL` | `DISPUTED` (if
  auditors still split after Round 2, present both sides in 2-3 lines each and
  let the user decide).
- **Fatal Flaws vs. Solvable Friction** (evidence table).
- **What Round 2 Changed** (reversals, caught catch-22s, or overturned false
  kills).
- **If `GO`:** The cheapest, fastest real-world test to validate the narrowed
  bet before committing heavy effort.
