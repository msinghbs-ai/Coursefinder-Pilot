# Field-level decision matrix (proposed)

Source: `fields/fields.ts` and its tests (`fields/fields.test.mts`, 5 tests, all pass). Synthetic fixtures only. English, academic entry and scholarships are **contract fixtures**: their real routes (AER, scholarships, English) keep their own admission.

**Rules.**
- Each fact is decided on its own.
- The attributes that prove a fact stay together as one value:
  - a fee: amount, currency, year, basis and audience;
  - an English requirement: test, overall score and all four components;
  - an academic entry: qualification, threshold, scale and country;
  - an intake: year, date and campus.
- No fact vetoes another.
- An unresolved course identity holds only the facts that depend on the page's identity.

## The P0 brief example (one course, one read)

| Fact | Existing | Read | Decision | Existing behaviour (evidence) |
|---|---|---|---|---|
| Official link | old URL | new URL, verified for this course | **WOULD_ADMIT** (changed) | Link writer is separate (v72); no cross-field veto in the tick, which groups by field |
| 2027 tuition | none | A$ amount, currency, 2027, annual | **WOULD_ADMIT** (new) | Fee writer (s1731 / PRA-A4) |
| Intake | 22 Feb 2027 | 22 Feb 2027 | **UNCHANGED** (no write, no credit) | `FIELD_ALREADY_FILLED` |
| English | none | IELTS 6.5, speaking missing | **HOLD_MISSING_EVIDENCE** (`components.speaking`) | English writer per band (s1843/s1844) |
| Academic entry | none | qualification, threshold, scale | **WOULD_ADMIT** | AER route (s741, s1953 keeps the approved row) |
| Scholarship | none | award without eligibility evidence | **HOLD_MISSING_EVIDENCE** (`eligibility`) | Scholarship route (s1403 family) |

## PC-V73-21 acceptance (asserted)

| Case | Decision | Second identical pass |
|---|---|---|
| New official link | WOULD_ADMIT | UNCHANGED |
| 2027 fee "38,905.00" with a 2026 fee held | WOULD_ADMIT; the 2026 value is preserved | UNCHANGED |
| Same intake in an equivalent format | UNCHANGED | UNCHANGED |
| Additional intake without a proved date | HOLD_MISSING_EVIDENCE for that fact only; valid date kept | Same hold; WOULD_ADMIT only when its date becomes provable, nothing else re-decided |

## Multi-value cases (asserted)

| Case | Decisions | Existing engine today |
|---|---|---|
| Existing February + new July intake | UNCHANGED, WOULD_ADMIT | **FIELD_ALREADY_FILLED** for July (R9, verbatim `d74_intake_on_filled_v1`) |
| Existing 2026 fee + new 2027 fee; 2026 proof | WOULD_ADMIT; HOLD_PRIOR_YEAR (never promoted) | 2027 admitted; prior year not promoted (s1764) |
| Same date at two campuses | WOULD_ADMIT ×2 | Campus-scoped rows (s1730 `CAMPUS_UNPROVED`) |
| A levels GB (same), A levels SG (new), IB (new), Gaokao without threshold | UNCHANGED, WOULD_ADMIT, WOULD_ADMIT, HOLD_MISSING_EVIDENCE | AER route |
| IELTS same, PTE new, TOEFL missing writing | UNCHANGED, WOULD_ADMIT, HOLD_MISSING_EVIDENCE | English per band |
| Two scholarship awards | WOULD_ADMIT ×2 | Scholarship route |
| Shared page with several CRICOS codes (identity unresolved) | Link (course-verified) WOULD_ADMIT; fee and intake HOLD_IDENTITY | Writer gives the row to the page's own code (R4) |
| Locked fee + new intake | HOLD_LOCKED, WOULD_ADMIT | Locks per row (`NATIVE_FEE_LOCK_OR_FENCE`) |
| Approved replacement awaiting review | HOLD_EXISTING_REVIEW | s1953 keeps the last approved row |
| Different current-year fee vs approved (ar:146 shape) + new intake | HOLD_CONFLICT, WOULD_ADMIT | `NATIVE_FEE_ROW_CONFLICT_OR_KEY_MISSING` (writer-repro S7) |
| Two values for one fact in one read | HOLD_CONFLICT ×2, link unaffected | — |
| Fee without currency or basis | HOLD_MISSING_EVIDENCE (`currency`, `basis`); never detached | Fee year/basis checks (PRA-A4/A5) |
| Permission off for fees | HOLD_NOT_PERMITTED; link admitted | Writer permission per provider and field |

**Completion** is counted only on an actual transition: link, target-year audience fee and dated target-year intake all held, where they were not before. An identical repeat counts nothing.
