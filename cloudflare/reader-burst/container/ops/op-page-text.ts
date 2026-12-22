// Untether-Core C1 (COORD-S1 UI-20 option A): the one page reader, shared. The container image copies supabase/functions/coverage-sweep/page-text.ts
// (with its ondemand.ts and page-meta.ts) byte for byte into ./reader/ beside the operations, so an operation reads a stored page exactly as the
// page_text_v1 route reads it: one reading of one page, no second copy of the reader. The specs build the same layout (fee-compare.mjs loadOps).
export { PAGE_TEXT_V1, readPageText, type PageText } from "./page-text.ts";
export { DEFAULT_CODES } from "./page-meta.ts";
