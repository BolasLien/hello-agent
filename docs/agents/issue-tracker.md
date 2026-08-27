# Issue Tracker

This repo uses Linear as the sole source of truth for scope, status, dependencies, and discussion.

## Workspace

- Workspace: `Bolas Dev`
- URL: `https://linear.app/bolas-dev`
- Default team: `Bolas Dev`
- Team key: `BOL`

## Workflow

- Create one Linear Project for each feature or refactor.
- Store the complete specification in the Project Document.
- Create each implementation ticket as a separate Issue in that Project.
- Prefix implementation ticket titles with a two-digit sequence such as `01`, `02`, and `03`.
- Represent dependencies using Linear's native `blocked by` relation.
- Record discussion, validation evidence, and delivery notes as comments on the corresponding Issue.
- Use `.scratch/` only for temporary validation artifacts, generated reports, or recovery drafts.
- When a skill needs to read or publish tracker data, use the Linear MCP and return the Linear identifier and URL.
