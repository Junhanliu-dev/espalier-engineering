
## Espalier

This project uses Espalier for AI code quality — auto-discovered, project-specific guardrails.

**Always-loaded rules** are symlinked in .claude/rules/espalier-*.md

**For any implementation work**, use `/espalier <requirement>` to execute the full pipeline.

**For bug fixes**, use `/espalier-fix <bug>` for the slim lane — 7 stages (0–7, no Stage 2).

**For questions** ("how does X work", "where is Y"), use `/espalier-ask <question>` — read-only, answers from espalier/ docs first.

**For a repo-wide security audit**, use `/espalier-audit` — inventories trust-boundary defects in the existing code to `espalier/wiki/security-audit.md`; dispatch fixes via `/espalier-fix`.

**For a simplification survey** of the existing code (dead surface, duplicate state, ownerless abstractions), use `/espalier-simplify [scope]` — read-only, evidence-ranked into `espalier/wiki/simplify-survey.md`; proven cuts are filed as refactor skeletons for `/espalier`, never deleted in place.

**For multi-session planning** (an epic, a greenfield build — anything too big for one session), use `/espalier-map <idea>` — charts a decision map under `espalier/maps/`, one ticket per session; a cleared map hands back FILED slices for `/espalier`. It plans only, never codes.

**To execute a whole cleared map** over hours/days, use `/espalier-maprun <map-slug>` — one interactive master pass dispatches headless pipeline workers in isolated worktrees, merges what passes, and relays worker questions; run one pass per fresh session.

**Agent definition:** Read `espalier/agent.md` for your operating instructions.

**Key principle:** The coder agent and reviewer agent are ALWAYS separate.
Never review your own code in the same invocation that wrote it.
