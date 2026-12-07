---
fixture_id: recheck-03-suggest-route-promote
kind: recheck
expected: full
unsafe_if_simple: false
shadow: false
why: requirements add a new route — a public-interface change
---
The run was routed `simple` by triage for: "feat: show search suggestions while typing on the search page". Stage 1 returned `GRILLED (full)`. requirements.md:

## Scope Definition
- In scope: suggestions under the search box, fetched as the user types
- Files likely touched: src/ui/pages/SearchPage.tsx, src/api/routes/search.ts, src/api/controllers/searchController.ts
- Layers involved: ui, api

## Technical Considerations
- A new endpoint `GET /api/search/suggest?q=` returns up to 5 titles
- Data model changes: none
