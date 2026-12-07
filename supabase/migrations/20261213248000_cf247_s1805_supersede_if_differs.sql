-- CF-247 s1805 (S2-Build, 8 Dec 2026; COORD-20261208-426 item 6; Platform Admin 8 Dec 2026 09:24 "Yes to all" and "follow the course page proven dates"):
--   fees.on_filled, intakes.on_filled and english.on_filled accept supersede_if_differs beside hold (default stays hold; a provider is set as configuration).
--   With supersede_if_differs, a proven value equal to the live value is still held FIELD_ALREADY_FILLED; a proven value that differs supersedes it:
--   - fees: a different annual international tuition amount for the same year. The new row is admitted through security.native_fee_admit_v1 under its own key,
--     then the old row becomes superseded (the existing successor guard needs the new active row first).
--   - intakes: the same intake (same year and campus, and the same label or the same start month) with a different start date printed on the course page
--     (a dated row; a calendar-default or Rule B row never supersedes). The new row is inserted and the old row becomes inactive (as the previous-year rule does).
--     First case: Newcastle 60b9f937, page "Semester 1 — 15 Feb 2027" against live February 22 Feb 2027.
--   - english: a different IELTS overall or band for the course. catalogue.course_english_requirements keeps one row per course and test (a consumer table,
--     G3: its key is not changed), so the row is updated in place.
--   Each supersede runs in its own subtransaction: if the new value is not stored (a manual lock, the write fence, a gate) or the old row is not retired, both are
--   rolled back and the row is held SUPERSEDE_ROLLED_BACK. A live value is never removed without its replacement. Every supersede keeps the old row (or, in
--   place, its old values) with its evidence in pipeline.field_supersessions (new) and in the receipt (write supersede, before).
-- Replaces: security.d74_fee_proofs_v1 (e6431698…), security.d74_intake_proofs_v1 (b56be18b…), security.d74_english_proofs_v1 (0fa4d09b…),
--   security.d74_fee_batch_v1, security.d74_intake_batch_v1, security.d74_english_batch_v1 (md5 checked below), each by exact replacements of named lines.
-- Retires: nothing.
-- New: table pipeline.field_supersessions; functions security.d74_intake_on_filled_v1, security.d74_english_on_filled_v1. Not a scheduled job (G1).
--   Nothing dropped or deleted. No consumer API object is changed (G3).

do $pre$ begin
  if md5(pg_get_functiondef('security.d74_fee_proofs_v1(uuid,uuid,integer)'::regprocedure)) not like 'e6431698%' then raise exception 's1805 pre-check: d74_fee_proofs_v1'; end if;
  if md5(pg_get_functiondef('security.d74_intake_proofs_v1(uuid,uuid,integer)'::regprocedure)) not like 'b56be18b%' then raise exception 's1805 pre-check: d74_intake_proofs_v1'; end if;
  if md5(pg_get_functiondef('security.d74_english_proofs_v1(uuid,uuid,integer)'::regprocedure)) not like '0fa4d09b%' then raise exception 's1805 pre-check: d74_english_proofs_v1'; end if;
  if md5(pg_get_functiondef('security.d74_fee_batch_v1(uuid,uuid,integer,integer)'::regprocedure)) not like 'de1633ba%' then raise exception 's1805 pre-check: d74_fee_batch_v1'; end if;
  if md5(pg_get_functiondef('security.d74_intake_batch_v1(uuid,uuid,integer,integer)'::regprocedure)) not like 'd37a8ea8%' then raise exception 's1805 pre-check: d74_intake_batch_v1'; end if;
  if md5(pg_get_functiondef('security.d74_english_batch_v1(uuid,uuid,integer,integer)'::regprocedure)) not like '1ec79238%' then raise exception 's1805 pre-check: d74_english_batch_v1'; end if;
end $pre$;

update pipeline.reader_rule_keys set allowed = '["hold", "supersede_if_differs"]'::jsonb,
  help = 'hold: a course with an active international fee for the year is held FIELD_ALREADY_FILLED. supersede_if_differs: the same amount live is held; a different annual amount proven on the course page supersedes the live row (kept, superseded, with its evidence). CF-247 s1805.'
 where field = 'fees' and rule_key = 'on_filled';
update pipeline.reader_rule_keys set allowed = '["hold", "supersede_if_differs"]'::jsonb,
  help = 'hold: a course with an active dated intake for the year is held FIELD_ALREADY_FILLED. supersede_if_differs: the same intake (same campus, and the same label or start month) with a different start date printed on the course page supersedes the live row (kept, inactive, with its evidence); anything else is held. CF-247 s1805.'
 where field = 'intakes' and rule_key = 'on_filled';
update pipeline.reader_rule_keys set allowed = '["hold", "supersede_if_differs"]'::jsonb,
  help = 'hold: a course with an active English requirement is held FIELD_ALREADY_FILLED. supersede_if_differs: a different IELTS overall or band proven on the course page updates the IELTS row in place (its old values and evidence kept); a course with only other tests is held. CF-247 s1805.'
 where field = 'english' and rule_key = 'on_filled';

create table if not exists pipeline.field_supersessions (
  id bigint generated always as identity primary key,
  field text not null check (field in ('fees', 'intakes', 'english')),
  provider_id uuid not null,
  course_id uuid not null,
  batch_id uuid,
  superseded_row_ids uuid[] not null,
  new_row_id uuid not null,
  mode text not null check (mode in ('new_row', 'in_place')),
  before jsonb not null,
  after_evidence_id uuid,
  quote text,
  change_ref text not null default 'CF-247 s1805',
  created_at timestamptz not null default now()
);
comment on table pipeline.field_supersessions is 'CF-247 s1805 (COORD-20261208-426 item 6): each live fee, intake or English value superseded by a different value proven on the course page (on_filled = supersede_if_differs): the old rows as they were, with their evidence, and the row that replaced them. Never deleted.';
create index if not exists field_supersessions_course on pipeline.field_supersessions (course_id, field, created_at desc);
alter table pipeline.field_supersessions enable row level security;
revoke all on pipeline.field_supersessions from anon, authenticated;

create or replace function security.d74_intake_on_filled_v1(p_mode text, p_course uuid, p_year integer, p_label text, p_campus uuid, p_start date, p_page_dated boolean)
returns text
language sql
stable
security definer
set search_path to ''
as $function$
  -- s1805: null when the course has no active dated intake for the year; else FIELD_ALREADY_FILLED, or ROW_SUPERSEDES when on_filled is supersede_if_differs, the
  -- row is dated on the course page, and the same intake (same campus, and the same label or the same start month) is live with a different start date
  select case
    when not exists (select from catalogue.course_intakes i where i.course_id = p_course and i.status = 'active' and i.intake_year = p_year and i.start_date is not null) then null
    when coalesce(p_mode, 'hold') <> 'supersede_if_differs' or not coalesce(p_page_dated, false) or p_start is null then 'FIELD_ALREADY_FILLED'
    when exists (select from catalogue.course_intakes i where i.course_id = p_course and i.status = 'active' and i.intake_year = p_year and i.campus_id is not distinct from p_campus
                   and i.start_date = p_start) then 'FIELD_ALREADY_FILLED'
    when exists (select from catalogue.course_intakes i where i.course_id = p_course and i.status = 'active' and i.intake_year = p_year and i.campus_id is not distinct from p_campus
                   and i.start_date is not null and i.start_date <> p_start
                   and (lower(btrim(i.intake_label)) = lower(btrim(coalesce(p_label, ''))) or date_trunc('month', i.start_date) = date_trunc('month', p_start))) then 'ROW_SUPERSEDES'
    else 'FIELD_ALREADY_FILLED'
  end
$function$;
revoke all on function security.d74_intake_on_filled_v1(text, uuid, integer, text, uuid, date, boolean) from public, anon, authenticated;

create or replace function security.d74_english_on_filled_v1(p_mode text, p_course uuid, p_overall numeric, p_minimum numeric)
returns text
language sql
stable
security definer
set search_path to ''
as $function$
  -- s1805: null when the course has no active English requirement; else FIELD_ALREADY_FILLED, or ROW_SUPERSEDES when on_filled is supersede_if_differs and the
  -- live IELTS row differs from the proven overall and lowest band
  select case
    when not exists (select from catalogue.course_english_requirements r where r.course_id = p_course and r.status = 'active') then null
    when coalesce(p_mode, 'hold') <> 'supersede_if_differs' then 'FIELD_ALREADY_FILLED'
    when exists (select from catalogue.course_english_requirements r join ref.english_tests t on t.id = r.english_test_id and t.code = 'IELTS'
                  where r.course_id = p_course and r.status = 'active' and r.overall_score = p_overall
                    and r.component_scores = jsonb_build_object('listening', p_minimum, 'reading', p_minimum, 'writing', p_minimum, 'speaking', p_minimum)) then 'FIELD_ALREADY_FILLED'
    when exists (select from catalogue.course_english_requirements r join ref.english_tests t on t.id = r.english_test_id and t.code = 'IELTS'
                  where r.course_id = p_course and r.status = 'active') then 'ROW_SUPERSEDES'
    else 'FIELD_ALREADY_FILLED'
  end
$function$;
revoke all on function security.d74_english_on_filled_v1(text, uuid, numeric, numeric) from public, anon, authenticated;

create or replace function pg_temp.s1805_edit(p_fn regprocedure, p_pairs text[][], p_tag text)
returns void language plpgsql as $f$
declare d text := pg_get_functiondef(p_fn); k int; o text; n text; want int;
begin
  for i in 1 .. array_length(p_pairs, 1) loop
    o := p_pairs[i][1]; n := p_pairs[i][2]; want := coalesce(nullif(p_pairs[i][3], '')::int, 1);
    k := (length(d) - length(replace(d, o, ''))) / length(o);
    if k <> want then raise exception 's1805: % anchor % found % times (want %)', p_tag, i, k, want; end if;
    d := replace(d, o, n);
  end loop;
  execute d;
end $f$;

-- fees: the proof
select pg_temp.s1805_edit('security.d74_fee_proofs_v1(uuid,uuid,integer)'::regprocedure, array[
  array[$o$        and row.fee_year=p_year and row.audience='international') then 'FIELD_ALREADY_FILLED'
      when band.reason<>'OK' then band.reason
      else 'ROW_VERIFIED'$o$,
        $n$        and row.fee_year=p_year and row.audience='international') then 'FIELD_ALREADY_FILLED'
      -- s1805 (COORD-20261208-426 item 6): supersede_if_differs holds the same amount, and supersedes a different one once the level check passes
      when cfg.on_filled='supersede_if_differs' and exists(select from catalogue.course_fees row where row.course_id=f.course_id and row.status='active'
        and row.fee_year=p_year and row.audience='international' and (row.fee_type<>'provider_current_tuition' or row.amount=f.amount)) then 'FIELD_ALREADY_FILLED'
      when band.reason<>'OK' then band.reason
      when cfg.on_filled='supersede_if_differs' and exists(select from catalogue.course_fees row where row.course_id=f.course_id and row.status='active'
        and row.fee_year=p_year and row.audience='international') then 'ROW_SUPERSEDES'
      else 'ROW_VERIFIED'$n$, '1']
], 'fee proofs');

-- fees: the batch
select pg_temp.s1805_edit('security.d74_fee_batch_v1(uuid,uuid,integer,integer)'::regprocedure, array[
  array[$o$  expected jsonb;
begin$o$, $n$  expected jsonb;
  sup record; sup_result jsonb:='{}'::jsonb; sup_one jsonb; sup_before jsonb; sup_n integer;  -- s1805
begin$n$, '1'],
  array[$o$    from proofs p where p.reason='ROW_VERIFIED' group by p.course_id$o$, $n$    from proofs p where p.reason in ('ROW_VERIFIED','ROW_SUPERSEDES') group by p.course_id$n$, '1'],
  array[$o$      when u.chosen is distinct from v.evidence_id and v.reason='ROW_VERIFIED' then 'DUPLICATE_VERIFIED_FEE'$o$,
        $n$      when u.chosen is distinct from v.evidence_id and v.reason in ('ROW_VERIFIED','ROW_SUPERSEDES') then 'DUPLICATE_VERIFIED_FEE'$n$, '1'],
  array[$o$    from proofs v left join unique_fees u on u.course_id=v.course_id and v.reason='ROW_VERIFIED'$o$,
        $n$    from proofs v left join unique_fees u on u.course_id=v.course_id and v.reason in ('ROW_VERIFIED','ROW_SUPERSEDES')$n$, '1'],
  array[$o$    array_agg(distinct p.course_id) filter(where p.reason='ROW_VERIFIED')$o$, $n$    array_agg(distinct p.course_id) filter(where p.reason in ('ROW_VERIFIED','ROW_SUPERSEDES'))$n$, '1'],
  array[$o$    if requests is not null then written:=security.native_fee_admit_v1(requests,fenced,'d74:'||batch); end if;$o$,
        $n$    if requests is not null then written:=security.native_fee_admit_v1(requests,fenced,'d74:'||batch); end if;
    -- s1805 (COORD-20261208-426 item 6): a different proven amount supersedes the live row. The new row is admitted under its own key, then the old row is
    -- superseded; if either step does not happen, both roll back (a live value is never removed without its replacement)
    for sup in select p.course_id,p.amount,p.evidence_id,p.quote,c.course_code,
        case lower(c.duration_unit) when 'years' then c.duration_value when 'semesters' then c.duration_value/2 when 'months' then c.duration_value/12
          when 'weeks' then c.duration_value/52 end course_years
      from jsonb_to_recordset(selected) p(course_id uuid,amount numeric,evidence_id uuid,quote text,reason text)
      join catalogue.courses c on c.id=p.course_id
      where p.reason='ROW_SUPERSEDES' and source is not null and c.course_code is not null
    loop
      begin
        select coalesce(jsonb_agg(to_jsonb(f) order by f.id),'[]'::jsonb) into sup_before from catalogue.course_fees f
          where f.course_id=sup.course_id and f.status='active' and f.audience='international' and f.fee_year=p_year and f.fee_type='provider_current_tuition';
        sup_one:=security.native_fee_admit_v1(jsonb_build_array(jsonb_build_object('course_id',sup.course_id,'amount',sup.amount,'audience','international',
          'fee_type','provider_current_tuition','fee_year',p_year,'period','year','currency_code','AUD','source_id',source,'evidence_id',sup.evidence_id,
          'row_text',sup.quote,'source_fee_key',upper(sup.course_code)||':d74:'||p_year||':'||left(sup.evidence_id::text,8),
          'notes','D74 quote-backed annual international fee (supersedes a different live amount, s1805)',
          'confidence',security.pipeline_num_v1('structured_intake.confidence_verified',0.9),'course_years',sup.course_years)),fenced,'d74:'||batch)->'rows'->0;
        if sup_one->>'outcome'='admitted' then
          update catalogue.course_fees f set status='superseded',updated_at=now(),
            notes=left(coalesce(f.notes,'')||' | superseded by D74 fee '||(sup_one->>'fee_id')||' (s1805 supersede_if_differs) '||to_char(now(),'YYYY-MM-DD'),1000)
            where f.course_id=sup.course_id and f.status='active' and f.audience='international' and f.fee_year=p_year
              and f.fee_type='provider_current_tuition' and f.id<>(sup_one->>'fee_id')::uuid;
          get diagnostics sup_n=row_count;
          if sup_n=0 or sup_n<>jsonb_array_length(sup_before) then raise exception 's1805: the live fee was not superseded'; end if;
          insert into pipeline.field_supersessions(field,provider_id,course_id,batch_id,superseded_row_ids,new_row_id,mode,before,after_evidence_id,quote)
            values('fees',p_provider,sup.course_id,batch,array(select (x->>'id')::uuid from jsonb_array_elements(sup_before) x),(sup_one->>'fee_id')::uuid,
                   'new_row',sup_before,sup.evidence_id,sup.quote);
        end if;
        sup_result:=sup_result||jsonb_build_object(sup.course_id::text,sup_one||jsonb_build_object('before',sup_before));
      exception when others then
        sup_result:=sup_result||jsonb_build_object(sup.course_id::text,jsonb_build_object('outcome','held','reason','supersede_rolled_back','detail',left(sqlerrm,200)));
      end;
    end loop;$n$, '1'],
  array[$o$    if disposition='ROW_VERIFIED' then
      select x into writer_row from jsonb_array_elements(written->'rows') x$o$,
        $n$    if disposition='ROW_SUPERSEDES' then  -- s1805
      sup_one:=sup_result->(item.course_id::text);
      disposition:=case when source is null then 'NATIVE_SOURCE_MISSING'
        when sup_one is null then 'NATIVE_FEE_ROW_CONFLICT_OR_KEY_MISSING'
        when sup_one->>'outcome'='admitted' then 'ADMITTED'
        when sup_one->>'outcome'='unchanged' then 'FIELD_ALREADY_FILLED'
        when sup_one->>'reason'='supersede_rolled_back' then 'SUPERSEDE_ROLLED_BACK'
        when sup_one->>'reason'='identity_gate' then 'NATIVE_FEE_IDENTITY_HELD'
        when sup_one->>'reason'='refused_by_lock_or_fence' then 'NATIVE_FEE_LOCK_OR_FENCE'
        when sup_one->>'reason'='source_not_approved' then 'NATIVE_FEE_SOURCE_NOT_APPROVED'
        when sup_one->>'reason'='vet_row' then 'NATIVE_FEE_VET_ROW'
        else 'NATIVE_FEE_ROW_REFUSED' end;
      if disposition='ADMITTED' then
        insert into pipeline.admin_control_events(area,action,target,detail)
          select 'fees','pilot_write_v1',sup_one->>'fee_id',jsonb_build_object('contract','pilot_write_v1','by','D74',
            'method','row_verified','table','catalogue.course_fees','row_id',sup_one->>'fee_id','provider_id',p_provider,
            'course_id',item.course_id,'source_id',source,'batch',batch,'reader_job_id',p_job,'write','supersede','quote',item.quote,
            'before',sup_one->'before',
            'after',jsonb_build_object('course_id',item.course_id,'fee_year',p_year,'audience','international',
              'fee_type','provider_current_tuition','amount',nf.amount,'basis',nf.basis,
              'currency_code','AUD','status','active','source_id',source,'evidence_id',item.evidence_id),
            'evidence',jsonb_build_object('id',e.id,'sha256',item.sha256,'url',e.source_url,'storage_path',e.storage_path))
          from pipeline.evidence_artifacts e join catalogue.course_fees nf on nf.id=(sup_one->>'fee_id')::uuid
          where e.id=item.evidence_id and e.content_hash=item.sha256
          returning id into event_id;
        if event_id is null then disposition:='SUPERSEDE_RECEIPT_MISSING'; end if;
      end if;
    end if;
    if disposition='ROW_VERIFIED' then
      select x into writer_row from jsonb_array_elements(written->'rows') x$n$, '1'],
  array[$o$      item.reason in ('ROW_VERIFIED','FIELD_ALREADY_FILLED'),jsonb_build_object('fee_year'$o$,
        $n$      item.reason in ('ROW_VERIFIED','ROW_SUPERSEDES','FIELD_ALREADY_FILLED'),jsonb_build_object('fee_year'$n$, '1']
], 'fee batch');

-- intakes: the proof
select pg_temp.s1805_edit('security.d74_intake_proofs_v1(uuid,uuid,integer)'::regprocedure, array[
  array[$o$        case when coalesce(cfg.on_filled,'hold')='hold' and exists(select from catalogue.course_intakes i where i.course_id=r.course_id and i.status='active'
          and i.intake_year=p_year and i.start_date is not null) then 'FIELD_ALREADY_FILLED' else 'ROW_VERIFIED' end)$o$,
        $n$        coalesce(security.d74_intake_on_filled_v1(cfg.on_filled,r.course_id,p_year,coalesce(nullif(btrim(r.fact->>'period'),''),to_char(r.read_date,'FMMonth')),
          r.campus_id,r.read_date,false),'ROW_VERIFIED'))  -- s1805: a calendar row never supersedes$n$, '2'],
  array[$o$      when coalesce(cfg.on_filled,'hold')='hold' and exists(select from catalogue.course_intakes i where i.course_id=r.course_id and i.status='active'
        and i.intake_year=p_year and i.start_date is not null) then 'FIELD_ALREADY_FILLED'$o$,
        $n$      -- s1805 (COORD-20261208-426 item 6): a start dated on the course page supersedes the same intake with a different date (supersede_if_differs)
      when security.d74_intake_on_filled_v1(cfg.on_filled,r.course_id,p_year,coalesce(nullif(btrim(r.fact->>'period'),''),to_char(r.read_date,'FMMonth')),
        r.campus_id,r.read_date,true) is not null
        then security.d74_intake_on_filled_v1(cfg.on_filled,r.course_id,p_year,coalesce(nullif(btrim(r.fact->>'period'),''),to_char(r.read_date,'FMMonth')),
          r.campus_id,r.read_date,true)$n$, '1']
], 'intake proofs');

-- intakes: the batch
select pg_temp.s1805_edit('security.d74_intake_batch_v1(uuid,uuid,integer,integer)'::regprocedure, array[
  array[$o$  disposition text;
begin$o$, $n$  disposition text;
  sup_before jsonb; sup_ids uuid[]; sup_n integer;  -- s1805
begin$n$, '1'],
  array[$o$    array_agg(distinct x.course_id) filter(where x.reason='ROW_VERIFIED')$o$, $n$    array_agg(distinct x.course_id) filter(where x.reason in ('ROW_VERIFIED','ROW_SUPERSEDES'))$n$, '1'],
  array[$o$    if disposition='ROW_VERIFIED' and source is null then disposition:='NATIVE_SOURCE_MISSING'; end if;$o$,
        $n$    if disposition='ROW_VERIFIED' and source is null then disposition:='NATIVE_SOURCE_MISSING'; end if;
    -- s1805 (COORD-20261208-426 item 6): judged again after the fence; the new dated row is inserted, then the same intake with the other date becomes inactive;
    -- if either step does not happen, both roll back (a live value is never removed without its replacement)
    if disposition='ROW_SUPERSEDES' then
      disposition:=coalesce(security.d74_intake_on_filled_v1(security.reader_rule_v1(p_provider,'intakes','on_filled',null)#>>'{}',item.course_id,p_year,
        item.intake_label,item.campus_id,item.start_date,true),'ROW_VERIFIED');
      if disposition in ('ROW_VERIFIED','ROW_SUPERSEDES') and source is null then disposition:='NATIVE_SOURCE_MISSING'; end if;
    end if;
    if disposition='ROW_SUPERSEDES' then
      begin
        row_id:=null;
        select coalesce(jsonb_agg(to_jsonb(i) order by i.id),'[]'::jsonb),array_agg(i.id order by i.id) into sup_before,sup_ids
          from catalogue.course_intakes i where i.course_id=item.course_id and i.status='active' and i.intake_year=p_year
            and i.campus_id is not distinct from item.campus_id and i.start_date is not null and i.start_date<>item.start_date
            and (lower(btrim(i.intake_label))=lower(btrim(item.intake_label)) or date_trunc('month',i.start_date)=date_trunc('month',item.start_date));
        insert into catalogue.course_intakes(course_id,intake_year,intake_label,start_date,campus_id,status,
          source_id,evidence_id,confidence,source_intake_key)
        values(item.course_id,p_year,item.intake_label,item.start_date,item.campus_id,'active',source,item.evidence_id,
          security.pipeline_num_v1('structured_intake.confidence_verified',0.9),
          'd74:'||item.start_date||':'||coalesce(item.campus_id::text,'all'))
        on conflict (course_id,source_id,source_intake_key) where source_id is not null and source_intake_key is not null
          do nothing returning id into row_id;
        if row_id is null then raise exception 's1805: the new intake was not stored (lock, fence or duplicate)'; end if;
        update catalogue.course_intakes i set status='inactive' where i.id=any(sup_ids) and i.status='active';
        get diagnostics sup_n=row_count;
        if coalesce(cardinality(sup_ids),0)=0 or sup_n<>cardinality(sup_ids) then raise exception 's1805: the live intake was not retired'; end if;
        insert into pipeline.field_supersessions(field,provider_id,course_id,batch_id,superseded_row_ids,new_row_id,mode,before,after_evidence_id,quote)
          values('intakes',p_provider,item.course_id,batch,sup_ids,row_id,'new_row',sup_before,item.evidence_id,item.quote);
        intended:=jsonb_build_object('course_id',item.course_id,'intake_year',p_year,'intake_label',item.intake_label,
          'start_date',item.start_date,'campus_id',item.campus_id,'status','active','source_id',source,'evidence_id',item.evidence_id);
        insert into pipeline.admin_control_events(area,action,target,detail)
          select 'intakes','pilot_write_v1',row_id::text,jsonb_build_object('contract','pilot_write_v1','by','D74',
            'method','row_verified','table','catalogue.course_intakes','row_id',row_id,'provider_id',p_provider,
            'course_id',item.course_id,'source_id',source,'batch',batch,'reader_job_id',p_job,
            'write','supersede','quote',item.quote,'before',sup_before,'after',intended,
            'evidence',jsonb_build_object('id',e.id,'sha256',item.sha256,'url',e.source_url,'storage_path',e.storage_path))
          from pipeline.evidence_artifacts e where e.id=item.evidence_id and e.content_hash=item.sha256
          returning id into strict event_id;
        admitted_courses:=array_append(admitted_courses,item.course_id);
        disposition:='ADMITTED';
      exception when others then
        event_id:=null; row_id:=null;
        disposition:='SUPERSEDE_ROLLED_BACK';
      end;
    end if;$n$, '1'],
  array[$o$      item.reason in ('ROW_VERIFIED','FIELD_ALREADY_FILLED'),jsonb_build_object('intake_year'$o$,
        $n$      item.reason in ('ROW_VERIFIED','ROW_SUPERSEDES','FIELD_ALREADY_FILLED'),jsonb_build_object('intake_year'$n$, '1']
], 'intake batch');

-- english: the proof
select pg_temp.s1805_edit('security.d74_english_proofs_v1(uuid,uuid,integer)'::regprocedure, array[
  array[$o$      when coalesce(cfg.on_filled,'hold')='hold' and exists(select from catalogue.course_english_requirements r where r.course_id=e.course_id and r.status='active')
        then 'FIELD_ALREADY_FILLED'$o$,
        $n$      -- s1805 (COORD-20261208-426 item 6): supersede_if_differs supersedes a live IELTS row that differs
      when security.d74_english_on_filled_v1(cfg.on_filled,e.course_id,e.overall,e.minimum_band) is not null
        then security.d74_english_on_filled_v1(cfg.on_filled,e.course_id,e.overall,e.minimum_band)$n$, '1']
], 'english proofs');

-- english: the batch
select pg_temp.s1805_edit('security.d74_english_batch_v1(uuid,uuid,integer,integer)'::regprocedure, array[
  array[$o$  previous_extractor text:=coalesce(current_setting('cf.elr_extractor',true),'');
begin$o$, $n$  previous_extractor text:=coalesce(current_setting('cf.elr_extractor',true),'');
  sup_before jsonb;  -- s1805
begin$n$, '1'],
  array[$o$    from pending p where p.reason='ROW_VERIFIED' group by p.course_id$o$, $n$    from pending p where p.reason in ('ROW_VERIFIED','ROW_SUPERSEDES') group by p.course_id$n$, '1'],
  array[$o$        when p.reason='ROW_VERIFIED' and r.chosen<>p.evidence_id then 'DUPLICATE_VERIFIED_IELTS'$o$,
        $n$        when p.reason in ('ROW_VERIFIED','ROW_SUPERSEDES') and r.chosen<>p.evidence_id then 'DUPLICATE_VERIFIED_IELTS'$n$, '1'],
  array[$o$    from pending p left join resolved r on r.course_id=p.course_id and p.reason='ROW_VERIFIED'$o$,
        $n$    from pending p left join resolved r on r.course_id=p.course_id and p.reason in ('ROW_VERIFIED','ROW_SUPERSEDES')$n$, '1'],
  array[$o$    event_id:=null;
    if disposition='ROW_VERIFIED' then
      begin
        if not exists(select from pipeline.coverage_course_pages p$o$,
        $n$    event_id:=null;
    -- s1805 (COORD-20261208-426 item 6): the course's IELTS row is updated in place (one row per course and test; the consumer table's key is not changed),
    -- its old values and evidence kept in pipeline.field_supersessions and the receipt; anything not done rolls back
    if disposition='ROW_SUPERSEDES' then
      begin
        components:=jsonb_build_object('listening',item.minimum_band,'reading',item.minimum_band,'writing',item.minimum_band,'speaking',item.minimum_band);
        sup_before:=null; row_id:=null;
        select to_jsonb(r) into sup_before from catalogue.course_english_requirements r
          where r.course_id=item.course_id and r.english_test_id=test_id and r.status='active';
        if not exists(select from pipeline.coverage_course_pages p join pipeline.evidence_artifacts e
            on e.id=p.evidence_id and e.source_url=p.url where p.course_id=item.course_id
            and p.provider_id=p_provider and p.status='bound' and p.read_status='read' and p.evidence_id=item.evidence_id) then
          disposition:='ELR_NATIVE_EVIDENCE_UNBOUND';
        elsif sup_before is null then
          disposition:='ROW_VERIFIED';  -- the IELTS row is gone: the ordinary path below decides
        elsif (sup_before->>'overall_score')::numeric=item.overall and sup_before->'component_scores'=components then
          disposition:='FIELD_ALREADY_FILLED';
        elsif exists(select from pipeline.manual_locks l where l.entity='course' and l.entity_id=item.course_id
            and l.field in ('english','english_requirements','course_english','all')) then
          disposition:='MANUAL_LOCK';
        else
          source:=security.coverage_sweep_source(p_provider);
          if source is null then
            disposition:='NATIVE_SOURCE_MISSING';
          else
            update catalogue.course_english_requirements r set overall_score=item.overall,component_scores=components,evidence_id=item.evidence_id,
                source_id=source,source_requirement_key='d74:'||item.evidence_id,
                confidence=security.pipeline_num_v1('structured_intake.confidence_verified',0.9),last_verified_at=now(),
                notes=left(coalesce(r.notes,'')||' | superseded in place by D74 (s1805 supersede_if_differs) '||to_char(now(),'YYYY-MM-DD'),1000)
              where r.id=(sup_before->>'id')::uuid and r.status='active' and r.overall_score is not distinct from (sup_before->>'overall_score')::numeric
                and r.component_scores is not distinct from sup_before->'component_scores'
              returning r.id into row_id;
            if row_id is null then raise exception 's1805: the IELTS row was not updated (lock, gate or change)'; end if;
            insert into pipeline.field_supersessions(field,provider_id,course_id,batch_id,superseded_row_ids,new_row_id,mode,before,after_evidence_id,quote)
              values('english',p_provider,item.course_id,batch,array[row_id],row_id,'in_place',sup_before,item.evidence_id,item.quote);
            insert into pipeline.admin_control_events(area,action,target,detail)
              select 'english','pilot_write_v1',row_id::text,jsonb_build_object('contract','pilot_write_v1','by','D74',
                'method','row_verified','table','catalogue.course_english_requirements','row_id',row_id,
                'provider_id',p_provider,'course_id',item.course_id,'source_id',source,
                'batch',batch,'reader_job_id',p_job,'write','supersede','quote',item.quote,'before',sup_before,
                'after',jsonb_build_object('course_id',item.course_id,'english_test_id',test_id,
                  'overall_score',item.overall,'component_scores',components,'status','active',
                  'source_id',source,'evidence_id',item.evidence_id),
                'evidence',jsonb_build_object('id',e.id,'sha256',item.sha256,'url',e.source_url,'storage_path',e.storage_path))
              from pipeline.evidence_artifacts e where e.id=item.evidence_id and e.content_hash=item.sha256
              returning id into strict event_id;
            admitted:=array_append(admitted,item.course_id);
            disposition:='ADMITTED';
          end if;
        end if;
      exception when others then
        event_id:=null; row_id:=null;
        disposition:='SUPERSEDE_ROLLED_BACK';
      end;
    end if;
    if disposition='ROW_VERIFIED' then
      begin
        if not exists(select from pipeline.coverage_course_pages p$n$, '1'],
  array[$o$      item.reason in ('ROW_VERIFIED','FIELD_ALREADY_FILLED'),jsonb_build_object('overall_score'$o$,
        $n$      item.reason in ('ROW_VERIFIED','ROW_SUPERSEDES','FIELD_ALREADY_FILLED'),jsonb_build_object('overall_score'$n$, '1']
], 'english batch');

insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('table', 'pipeline.field_supersessions', 'Layer 2', 'Fees, intakes, English', 'Live values superseded by a different value proven on the course page, with the old rows and evidence', 'active', 's1805', 'COORD-20261208-426 item 6'),
  ('function', 'security.d74_intake_on_filled_v1', 'Layer 2', 'Intakes', 'on_filled for an intake: held, or supersedes the same intake with a different printed date', 'active', 's1805', 'COORD-20261208-426 item 6'),
  ('function', 'security.d74_english_on_filled_v1', 'Layer 2', 'English', 'on_filled for English: held, or supersedes a different live IELTS row', 'active', 's1805', 'COORD-20261208-426 item 6')
on conflict do nothing;
