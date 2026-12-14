CREATE OR REPLACE FUNCTION security.calendar_approved_proposal_starts_v1(p_provider uuid, p_year integer)
 RETURNS TABLE(proposal_id uuid, source_url text, decided_at timestamp with time zone, dt date, quote text, period text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select p.id, p.url, p.decided_at, (s->>'date')::date, btrim(s->>'quote'),
         lower(regexp_replace(btrim(coalesce(nullif(s->>'period', ''), per->>'period', '')), '\s+', ' ', 'g'))
    from pipeline.provider_policy_proposals p
    cross join jsonb_array_elements(case when jsonb_typeof(p.proposal->'periods') = 'array' then p.proposal->'periods' else '[]'::jsonb end) per
    cross join jsonb_array_elements(case when jsonb_typeof(per->'starts') = 'array' then per->'starts' else '[]'::jsonb end) s
   where p.provider_id = p_provider and p.kind = 'intake_calendar' and p.status = 'approved' and p.decided_at is not null
     and p.evidence_id is not null
     and not exists (select from pipeline.calendar_qualify_decisions d where d.proposal_id = p.id)
     and pg_input_is_valid(s->>'date', 'date') and (s->>'date') ~ '^\d{4}-\d{2}-\d{2}$'
     and extract(year from (s->>'date')::date) = p_year
     and coalesce(btrim(s->>'quote'), '') <> ''
$function$
