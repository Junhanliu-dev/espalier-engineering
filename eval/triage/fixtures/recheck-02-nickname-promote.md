---
fixture_id: recheck-02-nickname-promote
kind: recheck
expected: full
unsafe_if_simple: false
shadow: false
why: requirements reveal five files across layers and a User schema change
---
The run was routed `simple` by triage for: "feat: show the reviewer's nickname on the product review card". Stage 1 returned `GRILLED (light)`. requirements.md:

## Scope Definition
- In scope: a nickname the user sets, shown on ReviewCard
- Files likely touched: src/ui/components/ReviewCard.tsx, src/ui/pages/SettingsPage.tsx, src/api/controllers/profileController.ts, src/models/user.ts, db/migrations/002_user_nickname.sql
- Layers involved: ui, api, models

## Technical Considerations
- Data model changes: add `nickname` (nullable string) to User, with a migration
- Breaking changes: none
