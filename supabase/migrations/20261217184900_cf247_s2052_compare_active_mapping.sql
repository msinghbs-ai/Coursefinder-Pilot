-- CF-247 s2052 MAINT-05 comparison only of jobs read on the active module mapping (Engine/UI-ReaderGateMaintenance, admin #3498, #3664;
-- PC-V743-AU53-29 Curtin intake disagreement).
-- The one unequal intakes comparison on c32e03af1086 (job e03e8b98, Curtin) came from a job read with mapping v28 while the active intakes module is
-- v35: security.d74_proof_source_v1 already refuses such a job for admission ('mapping_not_active'), but the comparison ticks counted it.
--   * security.d74_job_read_active_module_v1(provider, job, field): false when the field's module has an active version the job did not read, the
--     same test (and the same field-to-module rule) as d74_proof_source_v1's 'mapping_not_active'.
--   * Both comparison ticks take only jobs for which it is true. The release check's counts then reflect only jobs that could be admitted.
-- Replaces: security.d74_proof_compare_tick_v1(), security.proof_compare_confirmed_tick_v1() (guarded edits; s2051 bodies)
-- Retires: nothing
create or replace function security.d74_job_read_active_module_v1(p_provider uuid, p_job uuid, p_field text)
returns boolean language sql stable security definer set search_path to '' as $f$
  -- CF-247 s2052: d74_proof_source_v1's 'mapping_not_active' test, field to module as there
  select not exists (select from pipeline.mapping_module_state st where st.provider_id = p_provider and st.active_version is not null
                       and st.module = case p_field when 'fees' then 'fees' when 'english' then 'english' when 'duration' then null when 'delivery' then null else 'intakes' end
                       and not coalesce(security.d74_job_mapping_active_v1(p_provider, p_job, st.module), false))
$f$;
comment on function security.d74_job_read_active_module_v1(uuid, uuid, text) is 'CF-247 s2052: false when the field''s module has an active version the job did not read (d74_proof_source_v1 mapping_not_active); comparison ticks take only true.';
revoke all on function security.d74_job_read_active_module_v1(uuid, uuid, text) from public, anon, authenticated;

do $g$
declare d text; n int;
  a text := $o$jj.items_total <= security.pipeline_num_v1('d74.proof_chunk_pages', 25)::int$o$;
  b text := $o$jj.items_total <= security.pipeline_num_v1('d74.proof_chunk_pages', 25)::int
          and security.d74_job_read_active_module_v1(z.provider_id, z.job_id, z.field) /* CF-247 s2052: read on the field's active module mapping */$o$;
  f text;
begin
  foreach f in array array['security.d74_proof_compare_tick_v1()', 'security.proof_compare_confirmed_tick_v1()'] loop
    d := pg_get_functiondef(f::regprocedure);
    n := (length(d) - length(replace(d, a, ''))) / length(a);
    if n <> 1 then raise exception 's2052: % anchor found % times (s2051 must be live)', f, n; end if;
    execute replace(d, a, b);
  end loop;
end $g$;
