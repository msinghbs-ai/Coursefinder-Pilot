// Untether-Core C1 (COORD-S1 UI-20 option A, applied to op 8): the one reading of an entry cell's minimum, shared. The container image already copies
// supabase/functions/coverage-sweep/entry-cells.ts byte for byte into ./reader/ beside the operations (container/Dockerfile, s1590), so the board
// columns read a minimum exactly as the AER table readers do: aer.minimum_patterns and aer.grade_scale_patterns set with entryMinimumsUse, then
// entryCellMinimum. No second copy. The specs build the same layout (fee-compare.mjs loadOps, SHARED_READERS).
export { entryCellMinimum, entryMinimumsUse, type CellMinimum } from "./entry-cells.ts";
