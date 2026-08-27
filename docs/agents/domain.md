# Domain Docs

This is a single-context repo.

## Before exploring

- Read `CONTEXT.md` at the repo root.
- Read relevant ADRs under `docs/adr/`.

If either location does not exist, proceed silently. Domain documentation is created lazily when terminology or architectural decisions are resolved.

## Layout

/
├── CONTEXT.md
├── docs/
│   └── adr/
└── src/

## Use the glossary vocabulary

When naming domain concepts in issues, specifications, proposals, tests, or code, use the canonical terms defined in `CONTEXT.md`.

Do not use synonyms listed under `_Avoid_`. If a required concept is missing, reconsider whether the term belongs to the domain or raise it through the domain-modeling workflow.

## Flag ADR conflicts

If proposed work contradicts an existing ADR, identify the conflict explicitly instead of silently overriding the recorded decision.
