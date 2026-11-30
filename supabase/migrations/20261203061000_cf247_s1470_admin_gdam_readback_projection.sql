-- CF-247 s1470 (30 Nov 2026, S1-API-Frontend-Delivery; Platform Admin PC-20261130-1621-ORDERED-OUTCOME: "Integrate authorised s1406 readback into existing
-- Admin visibility after confirming the read contract. Distinguish registered modules, receipts, admissions and publication").
-- The s1406 read-back (security.gdam_admission_readback_v1, security.gdam_l1_lineage_check_v1) is closed to every client role by design. The existing
-- Admin read of the governed-intake panel (public.admin_data_intake_status_v1, rank 3 and above, drawn by src/GovernedIntake.jsx on Data Delivery)
-- gains one key, `readback`, built by a new closed helper:
--   security.gdam_readback_admin_v1(): the read-back in the shape the panel needs, and nothing else. It lists:
--     modules       the registered native modules (key, layer, domains, enabled);
--     receipts      every receipt the platform logged, and how many came from a registered native module;
--     stages        the read-back's counts by submitter, domain and stage, over every receipt;
--     layer4        of the receipts that reached an active row, how many wait for a person at Layer 4 and how many have a decision;
--     traces        the newest receipts (the setting gdam.readback_sample_rows) each with its stage reached, native module state, Layer 4 status and the
--                   three publication statuses side by side (provider switch, course, consumer document), so none is read as another;
--     lineage       the Layer 1 register lineage check (current and superseded observations, faults, duplicate current).
-- Registered module, receipt, admission and publication are four different facts and are never merged: a receipt is not an admission (an admission
-- is an active canonical row, which can still wait for a Layer 4 decision), and an admission is not publication (the consumer document says so).
-- The existing public.admin_data_intake_status_v1 is edited once, at one anchor that occurs once, and only when its live definition is the expected one.
-- No consumer API object, no writer, no job, no setting changes (the sample size is the existing gdam.readback_sample_rows, G2).
-- Replaces: public.admin_data_intake_status_v1 (one added key, readback; every earlier key and figure is unchanged)
-- Retires: nothing
-- Consumer API: no frozen object changes. G1: no job. G2: no new setting (gdam.readback_sample_rows from s1406).

do $guard$
begin
  if md5(pg_get_functiondef('public.admin_data_intake_status_v1()'::regprocedure)) <> '9d00ff6df14ac262e21da2a53908f186' then
    raise exception 'CF-247 s1470: public.admin_data_intake_status_v1() is not the expected live definition (md5 %)',
      md5(pg_get_functiondef('public.admin_data_intake_status_v1()'::regprocedure));
  end if;
  if not exists (select 1 from pg_proc where pronamespace = 'security'::regnamespace and proname = 'gdam_admission_readback_v1')
     or not exists (select 1 from pg_proc where pronamespace = 'security'::regnamespace and proname = 'gdam_l1_lineage_check_v1') then
    raise exception 'CF-247 s1470: the s1406 read-back functions are not present';
  end if;
end $guard$;

create function security.gdam_readback_admin_v1()
returns jsonb language plpgsql stable security definer
set search_path to 'pg_catalog', 'public', 'pg_temp' as $f$
declare
  v_all jsonb := security.gdam_admission_readback_v1(null, false);
  v_native jsonb := security.gdam_admission_readback_v1(null, true);
  v_lin jsonb := security.gdam_l1_lineage_check_v1();
begin
  return jsonb_build_object(
    'checked_at', v_all->'checked_at',
    'modules', coalesce(v_all->'modules', '[]'::jsonb),
    'receipts', coalesce((v_all->>'receipts')::int, 0),
    'native_receipts', coalesce((v_native->>'receipts')::int, 0),
    'stages', coalesce(v_all->'stages', '{}'::jsonb),
    'listed', jsonb_array_length(coalesce(v_all->'traces', '[]'::jsonb)),
    'layer4', (select jsonb_build_object('pending', count(*) filter (where l.status = 'pending'),
                                         'decided', count(*) filter (where l.status is distinct from 'pending'))
                 from pipeline.structured_intake_items i
                 join pipeline.layer4_review_items l on l.id = i.review_item_id
                where exists (select 1 from catalogue.course_entry_requirements r where r.id = any (i.row_ids) and r.status = 'active')),
    'traces', (select coalesce(jsonb_agg(jsonb_build_object(
                   'item_id', t->>'item_id', 'updated_at', t->>'updated_at', 'submitter', t->>'submitter', 'domain', t->>'domain',
                   'stage', t->>'stage', 'status', t->>'status', 'reason', left(t->>'reason', 300),
                   'course_id', t->>'course_id', 'course_code', c.course_code, 'provider', coalesce(pr.display_name, pr.canonical_name),
                   'native', coalesce((t->>'native')::boolean, false), 'module_registered', coalesce((t->>'module_registered')::boolean, false),
                   'module_enabled', coalesce((t->>'module_enabled')::boolean, false), 'writer', t->>'writer',
                   'layer4_status', t#>>'{layer4,status}', 'layer4_decided_at', t#>>'{layer4,decided_at}',
                   'canonical_rows', case when jsonb_typeof(t->'entry_rows') = 'array' then jsonb_array_length(t->'entry_rows') else 0 end,
                   'provider_status', pr.publication_status, 'course_status', c.publication_status,
                   'document_status', t#>>'{course_document,publication_status}',
                   'document_refreshed_after_receipt', (t#>>'{course_document,refreshed_after_receipt}')::boolean
                 ) order by t->>'updated_at' desc), '[]'::jsonb)
                 from jsonb_array_elements(coalesce(v_all->'traces', '[]'::jsonb)) t
                 left join catalogue.courses c on c.id = nullif(t->>'course_id', '')::uuid
                 left join catalogue.providers pr on pr.id = nullif(t->>'provider_id', '')::uuid),
    'lineage', jsonb_build_object('ok', v_lin->'ok', 'checked_at', v_lin->'checked_at', 'current', v_lin#>'{observations,current}',
                                  'superseded', v_lin#>'{observations,superseded}', 'faults', coalesce(v_lin->'faults', '{}'::jsonb),
                                  'duplicate_current', v_lin->'duplicate_current'));
end $f$;
comment on function security.gdam_readback_admin_v1() is
  'CF-247 s1470 (PC-20261130-1621-ORDERED-OUTCOME): the s1406 admission read-back and Layer 1 lineage check in the shape the Data Delivery governed-intake panel draws: registered modules, receipts, stage counts, Layer 4 split, the newest receipt traces with provider, course and consumer-document publication statuses side by side, and the lineage counts. Read only; closed to every client role; reached only through public.admin_data_intake_status_v1 (rank 3 and above).';
revoke all on function security.gdam_readback_admin_v1() from public, anon, authenticated, service_role;

-- the one edit of the existing Admin read: one anchor, which must occur exactly once
do $edit$
declare
  v_def text := pg_get_functiondef('public.admin_data_intake_status_v1()'::regprocedure);
  v_old constant text := $a$'recent', (select coalesce(jsonb_agg(z.j order by z.u desc), '[]'::jsonb) from ($a$;
  v_new constant text := $a$'readback', security.gdam_readback_admin_v1(), 'recent', (select coalesce(jsonb_agg(z.j order by z.u desc), '[]'::jsonb) from ($a$;
begin
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then
    raise exception 'CF-247 s1470: the anchor does not occur exactly once in public.admin_data_intake_status_v1()';
  end if;
  execute replace(v_def, v_old, v_new);
end $edit$;

comment on function public.admin_data_intake_status_v1() is
  'CF-247 s1388 and s1470: governed data admission (GDAM) overview for Data Delivery (rank 3 and above): by domain, producers, the most recent records, and the s1406 read-back (registered modules, receipts, stage counts, Layer 4 split, receipt traces with provider, course and consumer-document publication statuses, Layer 1 lineage).';

do $post$
declare v jsonb := security.consumer_api_check_v1(); r jsonb; s jsonb;
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then raise exception 'post-check: the consumer API moved: %', v; end if;
  if exists (select 1 from pg_proc p where p.pronamespace = 'security'::regnamespace and p.proname = 'gdam_readback_admin_v1'
               and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute')
                    or has_function_privilege('service_role', p.oid, 'execute'))) then
    raise exception 'post-check: the read-back projection is open to a client role';
  end if;
  r := security.gdam_readback_admin_v1();
  if (r->>'receipts')::int <> (select count(*) from pipeline.structured_intake_items) then raise exception 'post-check: the projection missed receipts: %', r->'receipts'; end if;
  if r->'modules' is null or r->'stages' is null or r->'traces' is null or r->'lineage' is null or r->'layer4' is null then raise exception 'post-check: the projection lacks a part: %', r; end if;
  if position('gdam_readback_admin_v1' in pg_get_functiondef('public.admin_data_intake_status_v1()'::regprocedure)) = 0 then raise exception 'post-check: the status read does not carry the read-back'; end if;
  if not (has_function_privilege('authenticated', 'public.admin_data_intake_status_v1()'::regprocedure, 'execute')) then raise exception 'post-check: the status read lost its grant'; end if;
  raise notice 'CF-247 s1470: receipts % native % modules % listed %', r->'receipts', r->'native_receipts', jsonb_array_length(r->'modules'), r->'listed';
end $post$;
