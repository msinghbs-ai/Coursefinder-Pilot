-- CF-247 s1936 (Engine-OnePreparedPage, plan item E3; the Platform Admin's approval by name 12 Dec 2026 09:22, extra (b) "one prepared page for reading
-- and proof", meaning given by COORD-S1 10:05: the container returns its prepared text with the reading, and qualification and D74 proof use that text).
-- Replaces: a second page_text_v1 read of the same stored copy before qualification and proof (MEL12 read 264 pages twice)
-- Retires: nothing
--
-- The reader gateway (cloudflare/reader-burst) asks fields_v1 for the page prepared exactly as page_text_v1 prepares it (the same readPageText and the
-- same options, settings.proof_page_text = page_text.max_chars), and the container returns it as prepared_page beside the unchanged reading. When the
-- result is recorded, this trigger moves prepared_page out of the fields_v1 row (the row keeps only its sha256) and records it as that copy's
-- page_text_v1 result (reader_version 'prepared:<fields reader version>'), unless an ok page_text_v1 result of the same copy already exists. Qualification,
-- the D74 proof and the quote re-check read page_text_v1 as before, so no d74_ function changes (the D74 build key does not move) and no pattern sees the
-- page differently. Takes effect with the next reader release; until then fields_v1 rows carry no prepared_page and nothing changes.

create or replace function security.reader_prepared_page_tg_v1()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $function$
-- CF-247 s1936: a fields_v1 reading's prepared page becomes the copy's page_text_v1 text (once per copy)
declare v_page jsonb := new.output->'prepared_page';
begin
  if jsonb_typeof(v_page) <> 'object' or coalesce(v_page->>'text', '') = '' then return new; end if;
  new.output := (new.output - 'prepared_page') || jsonb_build_object('prepared_page_sha256', encode(sha256(convert_to(v_page->>'text', 'UTF8')), 'hex'));
  if new.status = 'ok' and not exists (select 1 from pipeline.reader_job_results t
                                        where t.evidence_id = new.evidence_id and t.route = 'page_text_v1' and t.status = 'ok'
                                          and t.evidence_sha256 is not distinct from new.evidence_sha256) then
    insert into pipeline.reader_job_results (evidence_id, route, reader_version, job_id, status, output, error, wall_ms, recorded_at, evidence_sha256, reader_build, settings_sha256)
    values (new.evidence_id, 'page_text_v1', 'prepared:' || new.reader_version, new.job_id, 'ok',
            v_page || jsonb_build_object('ok', true, 'prepared_by', 'fields_v1'), null, 0, now(), new.evidence_sha256, new.reader_build, new.settings_sha256)
    on conflict (evidence_id, route, reader_version) do nothing;
  end if;
  return new;
end
$function$;
revoke all on function security.reader_prepared_page_tg_v1() from public, anon, authenticated;

create or replace trigger reader_prepared_page before insert or update of output on pipeline.reader_job_results
  for each row when (new.route = 'fields_v1') execute function security.reader_prepared_page_tg_v1();

-- self-test, rolled back inside its own block (nothing is left behind): a fields_v1 row with a prepared page keeps only its hash, and the page becomes
-- the copy's page_text_v1 text
do $$
declare v_job uuid := (select j.id from pipeline.reader_jobs j order by j.created_at desc limit 1); v_ev uuid := gen_random_uuid(); v_ok boolean;
begin
  if v_job is null then return; end if;
  begin
    insert into pipeline.reader_job_results (evidence_id, route, reader_version, job_id, status, output, recorded_at, evidence_sha256)
    values (v_ev, 'fields_v1', 's1936-self-test', v_job, 'ok', jsonb_build_object('prepared_page', jsonb_build_object('text', 's1936 self-test page')), now(), repeat('0', 64));
    select not (r.output ? 'prepared_page') and r.output ? 'prepared_page_sha256'
           and exists (select 1 from pipeline.reader_job_results t where t.evidence_id = v_ev and t.route = 'page_text_v1' and t.output->>'text' = 's1936 self-test page')
      into v_ok from pipeline.reader_job_results r where r.evidence_id = v_ev and r.route = 'fields_v1';
    raise exception using message = 's1936-self-test:' || coalesce(v_ok::text, 'null');
  exception when raise_exception then
    if sqlerrm <> 's1936-self-test:true' then raise exception 's1936: self-test failed (%)', sqlerrm; end if;
  end;
end $$;
