// Untether-Core C1: the one reading of a reader rule's PostgreSQL pattern and of a fee's printed amount forms, shared. The container image already copies
// supabase/functions/coverage-sweep/d74-proof.ts byte for byte into ./reader/ beside the operations (container/Dockerfile), so an operation reads a
// rule exactly as the reader container's D74 checks read it: pgRegex translates a PostgreSQL pattern exactly or answers null (never approximated), and
// amountFormsRx is security.fee_amount_forms_rx_v1's reading of fees.amount_forms. No second copy of either. The specs build the same layout
// (fee-compare.mjs loadOps, SHARED_READERS).
export { amountFormsRx, pgRegex } from "./d74-proof.ts";
