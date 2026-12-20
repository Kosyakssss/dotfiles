---
name: ship
description: >-
  Craft clean commits, check for secrets/private data, verify proof, and ship
  changes via jj + Tangled or GitHub (PR or direct push). Use whenever
  committing changes, cleaning up commit history, opening a PR, pushing, or on
  "ship", "full send", or "full stop".
---

# Ship

Turn finished work into clean commits, verified proof, and a clear PR or push.
Never assume autonomy unasked:
- **Default:** prepare commits/PR, stop before pushing or merging unless asked.
- **`full send`:** end-to-end autonomously — prove, review, PR, wait on CI, merge, report.
- **`full stop`:** same as `full send`, but stop at the gate with the PR open and unmerged. Never merge.

## 1. Clean the history & safety check (`jj`)

Treat committed data as public unless you know the repo is private (and even then, never commit secrets):
- Review the full diff (`jj diff -r 'main..@-'`) and all new files; preserve unrelated changes.
- Never commit secrets, credentials, private keys, session data, personal data, or machine-local state.
- Run a wider secret and history check when changes involve auth, private URLs, generated files, large data, Git history, or other sensitive content.
- Split mechanical formatting (`bun fmt`) from logic changes so real diffs stay readable.
- Squash throwaway churn (`jj squash`) — e.g. bumping a dep you delete in the next commit.
- Never push, create a public remote, rewrite shared history, or change repository visibility without explicit approval (`full send` covers pushing/merging the task's PR branch). If unsure whether data is safe to publish, stop and ask.

## 2. Prove it

Proof must be observed directly in this session on the **final** commit — never rely on stale or mocked runs:
- Run the repo's real checks (typecheck, lint, format check, test suite, build).
- For bugfixes, reproduce the failure before the fix and watch it pass after.
- For UI/runtime changes, run the app and verify the actual rendered result.
- If you cannot prove a change, stop and ask.

## 3. Direct push vs. PR

- **Open a PR** on **public repos** for major changes (architecture/API migrations, new features, refactors, public releases) or when CI should run before touching `main`.
- **Push straight to `main`** (with approval or `full send`) on private repos, personal config repos, and small solo chores/dep bumps.

## 4. Write a human PR

- **Title:** concise, matches repo history, explains *why* the change matters — not an implementation dump.
  - Bad: `refactor(fetch): pass FetchSession into four scraper modules`
  - Good: `chore: adopt Bun 1.5 tooling and pooled FetchSession scrapers`
- **Body:**
  1. 1–2 plain sentences on the problem or goal (why we did this).
  2. Brief plain-English summary of what changed (no file-by-file inventory).
  3. **Proof:** one short line listing the exact checks/tests that passed.
  4. End with `Created with <model> in <harness>.` (verified name only; never guess).

## 5. Forge & merge gate

- **Tangled repos:** push a feature bookmark (`jj git push --bookmark <name>`), open via `tangled pull create` (merge via `tangled pull merge`, then sync `main`).
- **GitHub repos:** use T3 `pull_request_*` tools when available (else `gh pr create`). Use `watch_pull_request` while waiting on CI; always `unwatch_pull_request` before handoff or stopping.
- **Dual-remote repos** (GitHub + Tangled): after merging on one, sync `main` to both.
- **Merge gate (`full send`):** proof covers final diff, CI green, branch up to date, mergeable. Never bypass protections or force-merge red CI.

## 6. Stop rules

Stop and ask (using the question tool so the thread shows it's waiting) if:
- You cannot prove the change, or CI fails and can't be fixed cleanly.
- The goal is ambiguous in a way that changes the result.
- Next steps touch anything outside the repo (production, deleting data, force-pushing shared branches).

Report: PR link (or commit SHAs), final state (merged vs. open), proof run, and any decisions made.
