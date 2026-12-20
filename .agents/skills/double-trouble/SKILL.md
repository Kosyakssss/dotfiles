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
hidden failure modes, blind spots) and **false kills** (lazy skepticism,
mistaking solvable friction for blockers, or sycophantic pile-ons).

Use only on a concrete proposal, decision, or thesis — not open-ended
brainstorming.

## Budget & Stop Rules

- **Max 2 rounds:** Round 1 = parallel independent audits; Round 2 = symmetric
  cross-examination between the same two auditors.
- **Skip Round 2** on an evidence-backed unanimous `KILL` or clean unanimous
  `GO` with no open disputes.
- **No Round 3+** unless the user asks. Terminate both subagents before writing
  the final synthesis.

## 1. Frame the Bet & Orthogonal Lenses

Write a neutral 5–10 line **Target Brief** (never telegraph whether the user
wants it to pass or fail):
- Include **hard binary red lines only** (legal, physical, or non-negotiable
  scope walls).
- **Strip out soft target metrics** (desired revenue, margin, latency, timeline).
  Keep those in coordinator context until Step 4 so auditors measure empirical
  reality without anchoring or gaming.

Split into **two non-overlapping lenses** matched to the subject, e.g.:
- *Idea / venture:* External reality (demand, substitutes, buyer behavior) vs.
  Internal reality (execution, technical/legal limits, unit economics).
- *Architecture / eng:* Failure modes, scale, security & coupling vs.
  Simplicity, maintainability, migration & opportunity cost.
- *Strategy / thesis:* Empirical counter-evidence & base rates vs. Second-order
  consequences, incentives & execution traps.

## 2. Round 1 — Independent Parallel Audits

Spawn **both auditors in parallel** as fresh subagents on your current model
(no parent brainstorm history) with live verification tools (web search for
external claims, codebase access for technical work; never an offline stub if
external checks are needed). Wait reactively; never poll.

```text
You are a subagent. Don't run memo.

You are Auditor [Alpha: <Lens A> | Beta: <Lens B>] in a calibrated two-agent
adversarial audit. Verify every claim with live tools/evidence — zero guesswork.

### Subject Under Audit
<5-10 line neutral Target Brief + hard binary red lines ONLY; no soft targets>

### Calibration Rules
- False kills are JUST as bad as false passes.
- Measure empirical ranges independently (realistic cost, pricing, effort,
  timeline, or performance) — never guess what answer is wanted.
- Separate **Fatal Flaws** (violates a hard red line, proven structural
  impossibility, destroys the core goal, or unresolvable catch-22) from
  **Solvable Friction** (hard work, edge cases, manageable trade-offs).
- Cite verifiable evidence for every claim (live search, files, primary sources,
  explicit math). No vibes or invented percentages.

### Required Output
1. Verdict: `GO` | `MUTATE` | `KILL`
2. Table: **Fatal Flaws (with evidence)** vs. **Solvable Friction**
3. Dense findings for your lens only (zero fluff, zero emojis).
4. Sharpest mutated version of the bet (if `MUTATE` or `GO`).

Wait for Round 2 cross-examination after replying.
```

## 3. Round 2 — Symmetric Cross-Examination

If Round 1 produced any `MUTATE`, split verdict, or untested escape hatch, send
each existing auditor the other's full Round 1 brief:

```text
## Round 2 Cross-Examination

Other independent auditor's Round 1 brief:
<paste brief>

Two mandatory jobs (verify with fresh evidence — do not echo):
1. **Try to DISPROVE their kill claims.** Overturn exaggerated friction or
   missed evidence; concede cleanly if a kill holds up.
2. **Attack their optimistic assumptions and mutation.** Check whether their fix
   collides with your lens's constraints or breaks the core goal.

End with a final verdict: `GO` (exact narrowed scope) or `KILL`.
```

Wait for both replies, then terminate both subagents.

## 4. Spot-Check & Synthesis

Before delivering a final `GO` (or close `KILL`), independently verify the
single most decisive claim yourself. Now compare the auditors' empirical ranges
against the user's hidden target metrics and report:
- **Final Verdict:** `GO` (narrowed scope) | `KILL` | `DISPUTED` (2–3 lines per
  side for the user to call).
- **Fatal Flaws vs. Solvable Friction** (evidence table).
- **What Round 2 Changed** (reversals, caught catch-22s, overturned false kills).
- **If `GO`:** Cheapest, fastest real-world validation test.
