-- CF-247 s1946: UI-CoverageCompleteness. One server read for Coverage & completeness > Courses: coverage by provider (rank 3 and above),
--   reader configuration and hourly admission activity (rank 6). Aggregates only; no catalogue write; no consumer API object changed.
-- Approval (RULE 0.1): Platform Admin, 13 Dec 2026 19:53 AEDT, "I approve ONE consolidated Pilot PR named: UI-CoverageCompleteness"
--   (PC-COVERAGE-20261213-01). Source: admin repo docs/platform/globaled-pim/v7.2/coord-s1/2026-12-13/coverage-completeness at 9c984c3f.
-- Changes from the reviewed draft: access by section (coverage from rank 3, as the page today; readers and activity rank 6); the fee
--   schedule join uses the provider's own code with no country written in; countries, year and currencies come from ref.countries,
--   catalogue rows and platform settings.
-- Replaces: nothing (new read). The Courses tab's former reads stay for their other users (Attributes, Monitoring, Field coverage).
-- Retires: nothing in the database.

create or replace function security.admin_course_delivery_v1(p_section text)
returns jsonb
language plpgsql stable security definer
set search_path = ''
as $f$
declare v_need integer := 6;
begin
  -- coverage: everyone who can open Coverage & completeness today (rank 3 and above, nav-map), readers and hourly activity: operational
  -- detail for the Platform Admin (rank 6). Enforced here, never in the browser.
  if p_section = 'coverage' then v_need := 3; end if;
  if auth.uid() is null or coalesce(security.current_role_rank(),0) < v_need then
    raise exception using errcode='42501', message='Access to this report section is not permitted';
  end if;
  case p_section
    when 'coverage' then
      return (
        select coalesce(jsonb_agg(to_jsonb(report) order by report.scope, report.provider_id),'[]'::jsonb) from (
        with params as (select (extract(year from (now() at time zone 'Australia/Melbourne'))::integer
                + coalesce((select (s.value #>> '{}')::numeric from pipeline.platform_toolset_settings s where s.toolset_key='pipeline' and s.key='d74.intake_reporting_year_ahead'), 1)::integer) as yr, (now() at time zone 'Australia/Melbourne')::date as today),
        base as materialized (
          select c.id, c.provider_id, p.display_name, upper(split_part(p.stable_key,':',3)) as cricos, co.iso_alpha2 as country, pt.code as kind, c.open_to_international, q.yr,
            nullif(btrim(c.description), '') is not null as descr,
            exists (select 1 from catalogue.course_links x where x.course_id=c.id and x.link_type='official_course'
               and x.status='active' and (x.audience='international' or x.audience is null) and x.url ~* '^https?://'
               and (x.valid_from is null or x.valid_from<=q.today) and (x.valid_to is null or x.valid_to>=q.today)) as link,
            exists (select 1 from catalogue.course_fees x where x.course_id=c.id and x.status='active' and x.fee_year=q.yr) as fee,
            exists (select 1 from catalogue.course_intakes x where x.course_id=c.id and x.status='active' and x.intake_year=q.yr and x.start_date is not null) as intake,
            exists (select 1 from catalogue.course_entry_requirements x where x.course_id=c.id and x.status='active') as entry,
            exists (select 1 from catalogue.course_english_requirements x where x.course_id=c.id and x.status='active') as english,
            exists (select 1 from search.course_documents x where x.course_id=c.id and x.has_scholarship) as scholarship,
            exists (select 1 from catalogue.course_fees x where x.course_id=c.id and x.status='active' and x.fee_type='provider_current_tuition' and x.audience='international'
               and x.fee_year=q.yr and x.amount>0 and x.currency_code=co.default_currency_code and x.basis is not null and x.evidence_id is not null) as priority_fee,
            exists (select 1 from catalogue.course_intakes x where x.course_id=c.id and x.status='active' and x.intake_year=q.yr
               and x.start_date>=make_date(q.yr,1,1) and x.start_date<make_date(q.yr+1,1,1) and x.evidence_id is not null) as priority_intake
          from catalogue.courses c
          join catalogue.providers p on p.id=c.provider_id
          join ref.provider_types pt on pt.id=p.provider_type_id
          join ref.countries co on co.id=p.country_id
          cross join params q
          where co.student_search_enabled and co.course_ingestion_enabled and pt.code in ('university','university_college')
            and c.lifecycle_status='active' and p.lifecycle_status='active'
        ), scoped as materialized (
          select b.*, g.scope, b.descr::int+b.link::int+b.fee::int+b.intake::int+b.entry::int+b.english::int+b.scholarship::int as present,
            b.link::int+b.priority_fee::int+b.priority_intake::int as priority
          from base b cross join lateral (values ('dashboard',b.kind='university'),('international',b.open_to_international is true)) g(scope,keep)
          where g.keep
        ),
        regions as materialized (
          select co.iso_alpha2 as iso,co.name,co.default_currency_code as currency,
            coalesce((select s.value from pipeline.platform_toolset_settings s where s.toolset_key='pipeline' and s.key='d74.countries'),'[]'::jsonb) ? co.iso_alpha2 as tracked
          from ref.countries co where co.student_search_enabled and co.course_ingestion_enabled
            and exists(select 1 from catalogue.providers p where p.country_id=co.id and p.lifecycle_status='active')
        ),
        by_provider as (
        select s.scope, s.yr, s.provider_id, s.display_name, s.cricos,s.kind,s.country, count(*) as courses, count(*) filter(where s.present=7) complete,
               count(*) filter(where s.priority=3) as priority_complete,
               array[count(*) filter(where s.link),count(*) filter(where s.priority_fee),count(*) filter(where s.priority_intake)] as core,
               array[count(*) filter(where s.priority=2 and not s.link),count(*) filter(where s.priority=2 and not s.priority_fee),
                     count(*) filter(where s.priority=2 and not s.priority_intake)] as core_last,
               array[count(*) filter(where s.descr),
                     count(*) filter(where s.link),
                     count(*) filter(where s.fee),
                     count(*) filter(where s.intake),
                     count(*) filter(where s.entry),
                     count(*) filter(where s.english),
                     count(*) filter(where s.scholarship)] as filled,
               array[count(*) filter(where s.present=6 and not s.descr),
                     count(*) filter(where s.present=6 and not s.link),
                     count(*) filter(where s.present=6 and not s.fee),
                     count(*) filter(where s.present=6 and not s.intake),
                     count(*) filter(where s.present=6 and not s.entry),
                     count(*) filter(where s.present=6 and not s.english),
                     count(*) filter(where s.present=6 and not s.scholarship)] as last_gaps,
               count(*) filter(where a.outcome='admitted_provider' and not s.entry) as matrix_signal,
               count(*) filter(where a.outcome='admitted_provider' and not s.entry and s.present=6) as matrix_last
        from scoped s left join (select distinct course_id, outcome from pipeline.aer_course_outcomes where outcome='admitted_provider') a on a.course_id=s.id
        group by 1,2,3,4,5,6,7
        )
        select to_char(now() at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') as measured_at, count(*) over ()::integer as report_rows, b.*,
               case when row_number() over(order by b.scope,b.display_name,b.provider_id)=1 then (select jsonb_agg(to_jsonb(r) order by iso) from regions r) end as regions
        from by_provider b
        order by b.scope,b.display_name,b.provider_id
        ) report
      );
    when 'readers' then
      return (
        select coalesce(jsonb_agg(to_jsonb(report) order by report.scope, report.provider_id),'[]'::jsonb) from (
        with params as (select (extract(year from (now() at time zone 'Australia/Melbourne'))::integer
                + coalesce((select (s.value #>> '{}')::numeric from pipeline.platform_toolset_settings s where s.toolset_key='pipeline' and s.key='d74.intake_reporting_year_ahead'), 1)::integer) as yr, (now() at time zone 'Australia/Melbourne')::date as today),
        base as materialized (
          select c.id, c.provider_id, p.display_name, upper(split_part(p.stable_key,':',3)) as cricos, co.iso_alpha2 as country, pt.code as kind, c.open_to_international, q.yr,
            cy.evidence_id is not null as cycle_copy,
            cy.evidence_id is not null and exists (select 1 from pipeline.reader_job_results rr where rr.route='fields_v1' and rr.evidence_id=cy.evidence_id) as cycle_read
          from catalogue.courses c
          join catalogue.providers p on p.id=c.provider_id
          join ref.provider_types pt on pt.id=p.provider_type_id
          join ref.countries co on co.id=p.country_id
          cross join params q
          left join pipeline.course_page_cycle_state cy on cy.course_id=c.id
          where co.student_search_enabled and co.course_ingestion_enabled and pt.code in ('university','university_college')
            and c.lifecycle_status='active' and p.lifecycle_status='active'
        ),
        mods as materialized (select provider_id,
                   bool_or(module = 'fees') fees, bool_or(module = 'intakes') intakes,
                   bool_or(module = 'english') english, bool_or(module = 'scholarships') schol
                 from pipeline.mapping_module_state where active_version is not null group by 1),
        fsr as materialized (select provider_cricos, count(*) n from pipeline.fee_schedule_registrations where state = 'active' and not capture_only group by 1),
        cal as materialized (select distinct on (provider_id) provider_id, edition_year
                from pipeline.calendar_qualify_decisions
                where verdict = 'approved' and withdrawn_at is null
                order by provider_id, decided_at desc),
        aer as materialized (select provider_id, count(*) filter (where state in ('reviewed', 'active', 'qualified')) ok, count(*) n
                from pipeline.aer_table_mappings group by 1),
        ems as materialized (select provider_id,
                  count(*) filter (where url !~* '\.(pdf|xlsx?|csv)(\?|$)') html,
                  count(*) filter (where url ~* '\.pdf(\?|$)') pdf,
                  count(*) filter (where url ~* '\.(xlsx?|csv)(\?|$)') xls
                from pipeline.entry_matrix_sources where status = 'read' group by 1),
        feedrule as materialized (select distinct provider_id from pipeline.reader_rules
                     where rule_key = 'feed_page_template' and scope = 'provider' and state = 'active' and retired_at is null),
        dsc as materialized (select provider_id, count(*) n from pipeline.course_description_machine_admissions
                where outcome='admitted' and withdrawn_at is null group by 1),
        by_provider as (
          select g.scope,b.provider_id,b.cricos,b.country,b.yr,count(*) as courses,
            count(*) filter(where b.cycle_copy) as cycle_copies, count(*) filter(where b.cycle_read) as fields_results
          from base b cross join lateral (values ('dashboard',b.kind='university'),('international',b.open_to_international is true)) g(scope,keep)
          where g.keep group by 1,2,3,4,5
        )
        select to_char(now() at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') as measured_at, count(*) over ()::integer as report_rows, b.scope,b.provider_id,b.yr,b.courses,
               b.cycle_copies,b.fields_results,
               array[case when dsc.n>0 then 'Yes' else 'Built, not run' end,
                     case when fr.provider_id is not null then 'Yes' else 'Partial' end,
                     case when coalesce(mods.fees,false) or fsr.n>0 then 'Yes' else 'No' end,
                     case when coalesce(mods.intakes,false) and cal.provider_id is not null then 'Yes'
                          when coalesce(mods.intakes,false) or cal.provider_id is not null then 'Partial' else 'No' end,
                     case when aer.ok>0 then 'Yes' when ems.html+ems.pdf+ems.xls>0 then 'Source only' else 'No' end,
                     case when coalesce(mods.english,false) then 'Yes' else 'Partial' end,
                     case when coalesce(mods.schol,false) then 'Yes' else 'Partial' end] as readers,
               coalesce(mods.fees,false) as fee_rule,coalesce(fsr.n,0) as schedules,
               coalesce(mods.intakes,false) as intake_rule,cal.edition_year as calendar_year,
               coalesce(ems.html+ems.pdf+ems.xls,0) as entry_sources
        from by_provider b
        left join mods on mods.provider_id=b.provider_id
        left join fsr on fsr.provider_cricos=b.cricos  -- the register is keyed by the provider's own code
        left join cal on cal.provider_id=b.provider_id
        left join aer on aer.provider_id=b.provider_id
        left join ems on ems.provider_id=b.provider_id
        left join feedrule fr on fr.provider_id=b.provider_id
        left join dsc on dsc.provider_id=b.provider_id
        order by b.scope,b.provider_id
        ) report
      );
    when 'activity' then
      return (
        select coalesce(jsonb_agg(to_jsonb(report) order by report.scope, report.provider_id),'[]'::jsonb) from (
        with params as (select (extract(year from (now() at time zone 'Australia/Melbourne'))::integer
                + coalesce((select (s.value #>> '{}')::numeric from pipeline.platform_toolset_settings s where s.toolset_key='pipeline' and s.key='d74.intake_reporting_year_ahead'), 1)::integer) as yr, (now() at time zone 'Australia/Melbourne')::date as today),
        base as materialized (
          select c.id, c.provider_id, p.display_name, upper(split_part(p.stable_key,':',3)) as cricos, co.iso_alpha2 as country, pt.code as kind, c.open_to_international, q.yr
          from catalogue.courses c
          join catalogue.providers p on p.id=c.provider_id
          join ref.provider_types pt on pt.id=p.provider_type_id
          join ref.countries co on co.id=p.country_id
          cross join params q
          where co.student_search_enabled and co.course_ingestion_enabled and pt.code in ('university','university_college')
            and c.lifecycle_status='active' and p.lifecycle_status='active'
        ),
        clock as materialized (
          select date_trunc('hour',now()) as start_hour,
                 date_trunc('hour',now())-interval '23 hours' as from_time, now() as until_time
        ),
        decisions as materialized (
          select b.provider_id,d.course_id,b.field,b.created_at as event_at,
            d.receipt_id is not null and d.reason='ADMITTED' as wrote, false as bulk,
            d.proof_ok is true as proved, coalesce(nullif(d.writer_reason,''),d.reason,'UNKNOWN') as reason,
            d.receipt_id,b.job_id,d.evidence_id,d.row_number,null::bigint as candidate_id
          from pipeline.d74_field_batches b
            join pipeline.d74_row_dispositions d on d.batch_id=b.id
            cross join clock w cross join params q
          where b.created_at>=w.from_time and b.created_at<=w.until_time and b.reporting_year=q.yr
            and b.field in ('official_link','fees','intakes','english')
          union all
          select x.provider_id,x.course_id,x.field,x.received_at,x.outcome='admitted',true,false,
            case when x.outcome='same' then 'FIELD_ALREADY_FILLED' else coalesce(x.reasons[1],x.outcome,'UNKNOWN') end,
            null::bigint,null::uuid,x.evidence_id,null::integer,x.candidate_id
          from pipeline.bulk_admission_receipts x cross join clock w cross join params q
          where x.received_at>=w.from_time and x.received_at<=w.until_time and x.reporting_year=q.yr
            and x.field in ('official_link','fees','intakes','english')
        ),
        admitted as materialized (
          select * from decisions where wrote and course_id is not null
        ),
        success as materialized (
          select a.provider_id,a.course_id,a.field,a.event_at,a.bulk,
                 case when a.bulk then bc.created_at when a.field='intakes' then pi.created_at else pc.created_at end as proved_at,
                 v.validated_at,v.state
          from admitted a
          left join lateral (
            select o.state,o.validated_at from pipeline.pilot_write_outcomes o
            where o.receipt_event_id=a.receipt_id order by o.id asc limit 1
          ) v on true
          left join lateral (select c.created_at from pipeline.d74_proved_candidates c where a.bulk and c.id=a.candidate_id and c.field=a.field and c.evidence_id=a.evidence_id and c.provider_id=a.provider_id limit 1) bc on true
          left join lateral (
            select r.route,r.reader_version from pipeline.reader_job_item_results r
             where a.field in ('fees','intakes','english') and r.job_id=a.job_id and r.evidence_id=a.evidence_id and r.route='fields_v1'
             order by r.reader_version desc limit 1
          ) jr on true
          left join lateral (select pi.created_at from pipeline.d74_proved_rows pi where a.field='intakes' and pi.field=a.field and pi.evidence_id=a.evidence_id and pi.ordinal=a.row_number and pi.reader_version=jr.reader_version and pi.route=jr.route and pi.provider_id=a.provider_id limit 1) pi on true
          left join lateral (select pc.created_at from pipeline.d74_proved_candidates pc where a.field in ('fees','english') and pc.field=a.field and pc.evidence_id=a.evidence_id and pc.reader_version=jr.reader_version and pc.route=jr.route and pc.provider_id=a.provider_id limit 1) pc on true
        ),
        classified as materialized (
          select d.provider_id,d.course_id,d.field,d.event_at,d.bulk,
            case when d.reason='FIELD_ALREADY_FILLED' then 1
                 when d.reason ~ 'BINDING|IDENTITY|UNBOUND|NOT_BOUND|LINK_|PAGE_OF_RECORD' then 2
                 when d.reason ~ 'CALENDAR|RULE_B_|PERIOD_|SESSION_' then 3
                 when d.reason ~ 'CONFLICT_OR_KEY|DIFFERENT_VALUE|NATIVE_FEE|DUPLICATE_ROW' then 6
                 when d.reason ~ 'IELTS_|ENGLISH_|ELR_' then 5
                 when d.reason ~ 'YEAR|PROOF|UNPROVED|INTERNATIONAL_VIEW|UNVERIFIED|QUOTE_|_QUOTE|BASIS|EVIDENCE' then 4
                 else 7 end as category,
            d.proved,null::timestamptz as proved_at,null::timestamptz as validated_at,null::text as state
          from decisions d where d.wrote is not true and d.course_id is not null
          union all
          select provider_id,course_id,field,event_at,bulk,0,false,proved_at,validated_at,state from success
        ),
        clocked as materialized (
          select s.open_to_international is true as eligible,s.kind,s.provider_id,x.course_id,
                 floor(extract(epoch from (w.start_hour-date_trunc('hour',x.event_at)))/3600)::integer as age,
                 case x.field when 'official_link' then 0 when 'fees' then 1 when 'intakes' then 2 else 3 end as f,
                 x.category cat,x.proved,x.bulk,
                 case when x.event_at>=x.proved_at then round(extract(epoch from x.event_at-x.proved_at))::bigint end proof_delay,
                 case when x.validated_at>=x.event_at then round(extract(epoch from x.validated_at-x.event_at))::bigint end validation_delay,
                 x.state
          from classified x join base s on s.id=x.course_id and s.provider_id=x.provider_id cross join clock w
        ),
        points as (
          select eligible,kind,provider_id,age,f,
            array[age,f,count(*),count(*) filter(where cat=0),count(distinct course_id) filter(where cat=0),
              count(*) filter(where cat=1),count(*) filter(where cat=2),count(*) filter(where cat=3),
              count(*) filter(where cat=4),count(*) filter(where cat=5),count(*) filter(where cat=6),count(*) filter(where cat=7),
              count(*) filter(where proved and cat>1),count(*) filter(where bulk),count(*) filter(where bulk and cat=0),
              coalesce(sum(proof_delay),0),count(proof_delay),coalesce(sum(validation_delay),0),count(validation_delay),
              count(*) filter(where cat=0 and not bulk and state in ('invalid','cannot_validate')),
              count(*) filter(where cat=0 and not bulk and state is null)]::bigint[] metrics
          from clocked group by eligible,kind,provider_id,age,f
        ),
        traffic as materialized (
          select g.scope,provider_id,jsonb_agg(metrics order by age,f,eligible) as activity from points
          cross join lateral (values ('dashboard',kind='university'),('international',eligible)) g(scope,keep)
          where g.keep group by g.scope,provider_id
        ),
        by_provider as (
          select g.scope,b.provider_id,b.cricos,b.country,b.yr,count(*) as courses
          from base b cross join lateral (values ('dashboard',b.kind='university'),('international',b.open_to_international is true)) g(scope,keep)
          where g.keep group by 1,2,3,4,5
        )
        select to_char(now() at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') as measured_at, count(*) over ()::integer as report_rows, b.scope,b.provider_id,b.yr,b.courses,
               coalesce(t.activity,'[]'::jsonb) as activity
        from by_provider b left join traffic t on t.provider_id=b.provider_id and t.scope=b.scope
        order by b.scope,b.provider_id
        ) report
      );
    else
      raise exception using errcode='22023', message='Unknown report section';
  end case;
end;
$f$;

revoke all on function security.admin_course_delivery_v1(text) from public, anon, authenticated, service_role;
grant execute on function security.admin_course_delivery_v1(text) to authenticated;

create or replace function public.admin_course_delivery_v1(p_section text)
returns jsonb
language sql stable security invoker
set search_path = ''
as $f$
  select security.admin_course_delivery_v1(p_section);
$f$;

revoke all on function public.admin_course_delivery_v1(text) from public, anon, authenticated, service_role;
grant execute on function public.admin_course_delivery_v1(text) to authenticated;
comment on function public.admin_course_delivery_v1(text) is
'Platform Admin. Aggregated coverage, readers or activity in enabled catalogue countries. No catalogue writes.';

comment on function security.admin_course_delivery_v1(text) is 'CF-247 s1946 (UI-CoverageCompleteness): coverage (rank 3+), readers and activity (rank 6) for Coverage & completeness > Courses. Aggregates only.';

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, replaced_by, introduced_in, retire_after, usage, note, registered_at, updated_at)
values ('function', 'public.admin_course_delivery_v1', 'Platform', 'Admin UI', 'Coverage & completeness > Courses: coverage by provider, reader configuration and hourly admission activity', 'active', '{}', null, 's1946', null, '{}'::jsonb, 'UI-CoverageCompleteness (PC-COVERAGE-20261213-01)', now(), now()),
       ('function', 'security.admin_course_delivery_v1', 'Platform', 'Admin UI', 'The checked reader behind public.admin_course_delivery_v1 (section access by rank)', 'active', '{}', null, 's1946', null, '{}'::jsonb, null, now(), now())
on conflict (kind, name) do update set note = coalesce(pipeline.component_register.note || ' | ', '') || coalesce(excluded.note, 'CF-247 s1946'), updated_at = now();
