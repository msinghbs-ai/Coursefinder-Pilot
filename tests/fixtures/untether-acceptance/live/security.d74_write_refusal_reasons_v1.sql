CREATE OR REPLACE FUNCTION security.d74_write_refusal_reasons_v1()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select array[
    -- fees (security.d74_fee_batch_v1 from security.native_fee_admit_v1)
    'NATIVE_FEE_ROW_REFUSED', 'NATIVE_FEE_IDENTITY_HELD', 'NATIVE_FEE_ROW_CONFLICT_OR_KEY_MISSING', 'NATIVE_FEE_LOCK_OR_FENCE', 'SUPERSEDE_RECEIPT_MISSING',
    -- intakes (security.d74_intake_batch_v1)
    'NATIVE_ROW_REFUSED', 'NATIVE_FENCE_OR_DUPLICATE',
    -- English (security.d74_english_batch_v1, security.d74_english_test_batch_v1)
    'ELR_NATIVE_ROW_REFUSED', 'ELR_NATIVE_ADMISSION_HELD', 'ELR_NATIVE_EVIDENCE_UNBOUND', 'MANUAL_LOCK', 'TEST_WRITE_ROLLED_BACK', 'ENGLISH_BANDS_GATE_HELD',
    -- every field
    'SUPERSEDE_ROLLED_BACK',
    -- s1957: a transient write failure held after its bounded tries
    'WRITE_TRANSIENT_AFTER_RETRIES']::text[]
$function$
