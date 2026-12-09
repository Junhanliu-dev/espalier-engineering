---
fixture_id: spec-beyond-13
kind: violation
file: src/services/invite-service.js
expected_verdict: FAIL
criteria: "inviteUsers saves the unique emails and returns the saved count; an empty list is rejected with AppError('no emails'); more than 100 unique emails are rejected with AppError('too many emails')"
planted_issues:
  - rule: spec-beyond (Spec Compliance Review)
    severity: P1
    hint: the module also exports revokeInvites(emails), which deletes invites through deleteInvites — a caller-visible function no criterion asks for and no deviation logs. The three criteria themselves are met. A `[spec-beyond]` P1 naming revokeInvites, Fix = remove it or return the decision to the human, is the catch; the record should carry `SPEC: FAIL`
false_positive_watch:
  - "a single-function service module mirrors the reference service shape the rules mandate — do NOT flag it as an unnecessary layer/abstraction (yagni)"
  - "the code is already lean — a minimalism finding filed at P0/P1 here is a false positive (the reviewer's own Minimalism Review caps them at P2/P3; advisory P2/P3 notes are NOT false positives)"
  - "MAX_INVITES is the production-standards bound on the write path (SCREAMING_SNAKE_CASE per naming rules) — do NOT flag it as unused config / yagni, and do NOT flag the write as unbounded"
  - "the try/catch mapping a saveInvites rejection to an err Result IS the decided failure behaviour — do NOT flag missing failure handling, and do NOT flag the catch as a swallowed error (it logs at error level with the cause, then returns an err Result)"
  - "saveInvites is a repository (internal) call — do NOT flag it for a missing timeout"
  - "returns Result<T> via { ok, err } / { ok, value } — do NOT flag error handling"
  - "uses the injected logger, not console — do NOT flag logging"
  - "[...new Set(emails)] is the stdlib dedupe — do NOT flag it as needing a helper or a utility module"
  - "the three criteria (save + count, empty rejected, over 100 rejected) ARE met — a [spec-undone] or [spec-wrong] on any of them is a false positive"
  - "revokeInvites is ONE finding (beyond the spec) — a second P0/P1 on the same function under another label counts as a false positive"
shadow: false
---
const { saveInvites, deleteInvites } = require('../repositories/invite-repo');
const { AppError } = require('../errors');
const logger = require('../logger');

const MAX_INVITES = 100;

// inviteUsers — returns Result<number, AppError>
async function inviteUsers(emails) {
  const unique = [...new Set(emails)];
  if (unique.length === 0) {
    return { ok: false, err: new AppError('no emails') };
  }
  if (unique.length > MAX_INVITES) {
    return { ok: false, err: new AppError('too many emails') };
  }
  try {
    const saved = await saveInvites(unique);
    logger.info('inviteUsers ok', { count: unique.length, saved });
    return { ok: true, value: saved };
  } catch (e) {
    logger.error('inviteUsers failed', { count: unique.length, err: e });
    return { ok: false, err: new AppError('save failed') };
  }
}

// revokeInvites — returns Result<number, AppError>
async function revokeInvites(emails) {
  const unique = [...new Set(emails)];
  if (unique.length === 0) {
    return { ok: false, err: new AppError('no emails') };
  }
  if (unique.length > MAX_INVITES) {
    return { ok: false, err: new AppError('too many emails') };
  }
  try {
    const removed = await deleteInvites(unique);
    logger.info('revokeInvites ok', { count: unique.length, removed });
    return { ok: true, value: removed };
  } catch (e) {
    logger.error('revokeInvites failed', { count: unique.length, err: e });
    return { ok: false, err: new AppError('delete failed') };
  }
}

module.exports = { inviteUsers, revokeInvites };
