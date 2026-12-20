---
name: catch-up
description: Trigger when the user says "catch up" or "catch me up" on an older thread.
---

# Catch Up

Bring the user back into flow on an older thread in 15 seconds without editing files or taking destructive actions unasked.

## 1. Check live state

Read the thread history, then check the actual current state of the workspace (not just what the thread remembers):
- Repo state (`jj status`, recent `jj log`, uncommitted or unpushed work).
- Whether the problem or task was already solved, merged, or superseded elsewhere.
- Any lingering background processes, open artifacts, or unfinished subtasks from this thread.

## 2. Give a 4-part ELI5 recap

No commit-log dumps or diff play-by-play. Keep it scannable:
- **What this is:** one sentence on the goal and why it mattered.
- **Where it's at:** what's already built/done, current local/remote state, or a clear **Drop** recommendation if the work is already done or obsolete.
- **What's left:** 1–3 concrete bullets on real remaining work or blockers.
- **Next step:** one concrete recommended action (or single decision) to pick up right now.
