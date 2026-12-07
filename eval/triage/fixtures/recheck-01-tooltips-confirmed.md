---
fixture_id: recheck-01-tooltips-confirmed
kind: recheck
expected: simple
unsafe_if_simple: false
shadow: false
why: requirements confirm two ui files, nothing else
---
The run was routed `simple` by triage for: "feat: show a tooltip with the section name on the collapsed sidebar icons". Stage 1 returned `GRILLED (light)`. requirements.md:

## Scope Definition
- In scope: a tooltip on each collapsed sidebar icon showing its section name
- Out of scope: the expanded sidebar; keyboard shortcuts
- Files likely touched: src/ui/components/Sidebar.tsx, src/ui/components/SidebarIcon.tsx
- Layers involved: ui

## Technical Considerations
- Data model changes: none
- Breaking changes: none
