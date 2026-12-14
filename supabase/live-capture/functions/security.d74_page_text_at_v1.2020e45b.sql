CREATE OR REPLACE FUNCTION security.d74_page_text_at_v1(p_evidence uuid, p_sha text)
 RETURNS timestamp with time zone
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  -- CF-247 s1913: when the latest OK page text reading on these bytes was recorded (-infinity when none)
  select coalesce(max(r.recorded_at), '-infinity'::timestamptz) from pipeline.reader_job_results r
   where r.evidence_id = p_evidence and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 is not distinct from p_sha
$function$
