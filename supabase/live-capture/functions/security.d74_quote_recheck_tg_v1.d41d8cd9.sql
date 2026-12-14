CREATE OR REPLACE FUNCTION security.d74_quote_recheck_tg_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if exists (select from pipeline.d74_row_dispositions d where d.evidence_id = new.evidence_id and d.reason = 'QUOTE_NOT_ON_PAGE') then
    perform security.d74_quote_recheck_enqueue_v1(new.evidence_id);
  end if;
  return null;
end $function$
