# Agent Instructions

## Agent skills

### Issue tracker

Issues are tracked in Linear workspace `Bolas Dev`, team `BOL`. See `docs/agents/issue-tracker.md`.

### Triage labels

Use the five canonical triage labels without aliases. See `docs/agents/triage-labels.md`.

### Domain docs

This is a single-context repo. See `docs/agents/domain.md`.

## Task topology

- A single main agent owns investigation, implementation, integration, and final verification.
- Subagents should default to independent review roles rather than implementation roles.
- Delegate implementation only when the task has clear, independent parallel workstreams.
- Review findings are advisory. The main agent evaluates, integrates, fixes, and verifies them.
- Re-review only when fixes materially change the design, resolve a critical issue, or leave unresolved disagreement.
