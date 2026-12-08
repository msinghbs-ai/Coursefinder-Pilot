-- CF-247 s1824 (S2-Dev-B, 8 Dec 2026; COORD-20261208-448 item 2, from SPRINT-CAL: 18 official 2027 calendars cannot pass the recorder today).
--   security.calendar_decision_record_v1 (s1810), guarded edits:
--   a. The start date of a period: when a start word follows the label (reader rule intakes.calendar_start_words), the first date after that word;
--      otherwise the first date after the label that is not an orientation, enrolment, census or deadline date (reader rule
--      intakes.calendar_skip_words, matched in the words just before the date); otherwise, when the dates sit BEFORE the label as a range
--      ("1 March - 28 May Semester 1"), the range's first date; otherwise the last date before the label, as before.
--   b. The year: printed in the quote, else in a '#' heading of the page, else in the stored page's title or the document's title
--      (year_basis page_title).
--   d. A date printed as dd/mm/yyyy (Canberra) is read as day, month, year; its year must be the period's.
--   c. security.calendar_fact_source_register_v1(provider, url, reason, approved_by): COORD registers a university's own calendar address as an
--      intake_calendar fact source (standing approval: UTAS PDF, NIDA, Alphacrucis HE PDF, UNE important dates, SAE, AFTRS, Canberra, JCU). The
--      address must be on the provider's own host (its website's host, or the host of one of its active official course links). Logged.
-- Replaces: nothing.
-- Retires: nothing.
-- G1: no job. G2: two reader rules. G3: no consumer object. Nothing dropped or deleted.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('intakes', 'calendar_start_words', 'Calendar start words',
   'Regular expression fragments (whole words, case ignored). When one follows a period''s label in a recorded calendar quote, the period starts on the first date after it.',
   'regex_list', null, 1, 'patterns', 'security.calendar_decision_record_v1', true, 71, 'CF-247 s1824'),
  ('intakes', 'calendar_skip_words', 'Calendar dates that are not a start',
   'Regular expression fragments (whole words, case ignored). A date with one of these in the words just before it (orientation, enrolment, census, a deadline) is never taken as a period''s start.',
   'regex_list', null, 0, 'patterns', 'security.calendar_decision_record_v1', true, 72, 'CF-247 s1824')
on conflict do nothing;
insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, reason, created_by)
select 'global', null, 'intakes', 'calendar_start_words', '["starts?", "commenc(e|es|ement)", "classes (begin|commence|start)", "teaching (begins|starts|commences)", "teaching"]'::jsonb,
       's1824 seed (COORD-20261208-448 item 2a)', null
 where not exists (select 1 from pipeline.reader_rules r where r.scope = 'global' and r.field = 'intakes' and r.rule_key = 'calendar_start_words' and r.state = 'active');
insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, reason, created_by)
select 'global', null, 'intakes', 'calendar_skip_words', '["orientation", "o-week", "enrol(l)?ment", "census", "deadlines?", "last day", "applications? close"]'::jsonb,
       's1824 seed (COORD-20261208-448 item 2a)', null
 where not exists (select 1 from pipeline.reader_rules r where r.scope = 'global' and r.field = 'intakes' and r.rule_key = 'calendar_skip_words' and r.state = 'active');

do $edit$
declare
  v_sig regprocedure := 'security.calendar_decision_record_v1(uuid,integer,text,jsonb,text,text)'::regprocedure;
  v_def text := pg_get_functiondef('security.calendar_decision_record_v1(uuid,integer,text,jsonb,text,text)'::regprocedure);
  e record;
begin
  if md5((select prosrc from pg_proc where oid = v_sig)) <> 'cca9371eb111809fa92ae66d4f7cfd67' then
    raise exception 's1824: security.calendar_decision_record_v1 is not the body this change was written for';
  end if;
  for e in select * from (values
    (1, $a$\M';  -- fixed: a printed day and month name$a$,
        $a$\M|\m(\d{1,2})/(\d{1,2})/(\d{4})\M';  -- fixed: a printed day and month name, or dd/mm/yyyy (s1824)$a$),
    (2, $a$  v_year_basis text; v_heading text;$a$,
        $a$  v_year_basis text; v_heading text;
  v_rx_start text := security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'intakes', 'calendar_start_words', null), 'words');  -- s1824
  v_rx_skip text := security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'intakes', 'calendar_skip_words', null), 'words');    -- s1824
  v_pos int[]; v_hits text[]; v_k int; v_sw int; v_prev_end int;$a$),
    (3, $a$r.output ->> 'text' txt into ev$a$,
        $a$r.output ->> 'text' txt, coalesce(nullif(btrim(r.output ->> 'title'), ''), nullif(btrim(e.metadata ->> 'title'), '')) ttl into ev$a$),
    (4, $a$    -- the day and month: the first printed after the period, else the last printed before it
    v_best := null; v_n := 1;
    loop
      exit when regexp_instr(v_nq, v_dm, 1, v_n) = 0;
      v_hit := regexp_substr(v_nq, v_dm, 1, v_n);
      if regexp_instr(v_nq, v_dm, 1, v_n) > v_ppos then v_best := v_hit; exit; end if;
      v_best := v_hit; v_n := v_n + 1;
    end loop;$a$,
        $a$    -- s1824 (COORD-20261208-448 item 2a): every printed date with its place; the start is the first date after a start word that follows the
    -- label; else the first date after the label that is not an orientation, enrolment, census or deadline date; else, for dates before the
    -- label, the first date of a range ("1 march - 28 may semester 1"), else the last date before it
    v_best := null; v_pos := '{}'; v_hits := '{}'; v_n := 1;
    loop
      exit when regexp_instr(v_nq, v_dm, 1, v_n) = 0 or v_n > 200;  -- fixed: dates read from one quote
      v_pos := v_pos || regexp_instr(v_nq, v_dm, 1, v_n);
      v_hits := v_hits || regexp_substr(v_nq, v_dm, 1, v_n);
      v_n := v_n + 1;
    end loop;
    v_sw := case when v_rx_start is null then 0 else coalesce(regexp_instr(v_nq, v_rx_start, v_ppos), 0) end;
    if v_sw > 0 then
      for v_k in 1 .. coalesce(array_length(v_pos, 1), 0) loop
        if v_pos[v_k] > v_sw then v_best := v_hits[v_k]; exit; end if;
      end loop;
    end if;
    if v_best is null then
      for v_k in 1 .. coalesce(array_length(v_pos, 1), 0) loop
        if v_pos[v_k] > v_ppos then
          v_prev_end := greatest(v_ppos, case when v_k > 1 then v_pos[v_k - 1] + length(v_hits[v_k - 1]) else 1 end);
          if v_rx_skip is null or substr(v_nq, v_prev_end, v_pos[v_k] - v_prev_end) !~ v_rx_skip then v_best := v_hits[v_k]; exit; end if;
        end if;
      end loop;
    end if;
    if v_best is null then
      for v_k in reverse coalesce(array_length(v_pos, 1), 0) .. 1 loop
        if v_pos[v_k] < v_ppos then
          if v_k > 1 and substr(v_nq, v_pos[v_k - 1] + length(v_hits[v_k - 1]), v_pos[v_k] - v_pos[v_k - 1] - length(v_hits[v_k - 1])) ~ '^\s*(\d{4}\s*)?([-–—]|to|until)\s*(\d{4}\s*)?$'
            then v_best := v_hits[v_k - 1];
            else v_best := v_hits[v_k];
          end if;
          exit;
        end if;
      end loop;
    end if;$a$),
    (5, $a$    v_day := coalesce(v_pick[1], v_pick[4])::int;$a$,
        $a$    v_day := coalesce(v_pick[1], v_pick[4], v_pick[5])::int;$a$),
    (6, $a$left(coalesce(v_pick[2], v_pick[3]), 3));$a$,
        $a$left(coalesce(v_pick[2], v_pick[3]), 3));
    v_mon := coalesce(v_mon, nullif(v_pick[6], '')::int);  -- s1824: dd/mm/yyyy
    if v_pick[7] is not null and v_pick[7]::int is distinct from extract(year from v_date)::int then
      raise exception 'INVALID_INPUT: % is given as % but its quote prints %', v_period, v_date, v_best using errcode = '22023';
    end if;$a$),
    (7, $a$      if v_heading is null then raise exception 'INVALID_INPUT: the year % is printed neither in the quote for % nor in a heading of the page', p_edition, v_period using errcode = '22023'; end if;
      v_year_basis := 'heading';$a$,
        $a$      if v_heading is not null then v_year_basis := 'heading';
      elsif coalesce(ev.ttl, '') ~ ('\m' || p_edition || '\M') then v_heading := ev.ttl; v_year_basis := 'page_title';  -- s1824 (item 2b)
      else raise exception 'INVALID_INPUT: the year % is printed neither in the quote for %, in a heading of the page nor in its title', p_edition, v_period using errcode = '22023';
      end if;$a$)
  ) x(n, a, b) order by n loop
    if (length(v_def) - length(replace(v_def, e.a, ''))) / length(e.a) <> 1 then raise exception 's1824: anchor % not found exactly once', e.n; end if;
    v_def := replace(v_def, e.a, e.b);
  end loop;
  execute v_def;
  if position('calendar_start_words' in pg_get_functiondef(v_sig)) = 0 then raise exception 's1824: edit not applied'; end if;
end $edit$;

create or replace function security.calendar_fact_source_register_v1(p_provider uuid, p_url text, p_reason text, p_approved_by text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_url text := btrim(coalesce(p_url, ''));
  v_host text := lower(regexp_replace(substring(btrim(coalesce(p_url, '')) from '^https?://([^/?#:]+)'), '^www\.', ''));
  v_site text; v_ok boolean; v_id uuid; v_new boolean := false;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 or length(btrim(coalesce(p_approved_by, ''))) < 2 then raise exception 'INVALID_INPUT: reason and approved_by are required' using errcode = '22023'; end if;
  if v_host is null or v_url !~* '^https://' then raise exception 'INVALID_INPUT: an https address is required' using errcode = '22023'; end if;
  select lower(regexp_replace(substring(btrim(coalesce(p.website, '')) from '^(?:https?://)?([^/?#:]+)'), '^www\.', '')) into v_site from catalogue.providers p where p.id = p_provider;
  if not found then raise exception 'INVALID_INPUT: no such provider' using errcode = '22023'; end if;
  -- the provider's own host: its website's host (or a subdomain of it), or the host of one of its active official course links
  v_ok := (v_site is not null and v_site <> '' and (v_host = v_site or v_host like '%.' || v_site))
       or exists (select 1 from catalogue.course_links l join catalogue.courses c on c.id = l.course_id
                   where c.provider_id = p_provider and l.link_type = 'official_course' and l.status = 'active'
                     and lower(regexp_replace(substring(l.url from '^https?://([^/?#:]+)'), '^www\.', '')) = v_host);
  if not v_ok then raise exception 'INVALID_INPUT: % is not the provider''s own host', v_host using errcode = '22023'; end if;
  select f.id into v_id from pipeline.provider_fact_sources f where f.provider_id = p_provider and f.kind = 'intake_calendar' and f.url = v_url;
  if v_id is null then
    insert into pipeline.provider_fact_sources(provider_id, kind, url, found_via, status, decision, decided_at, decision_note)
    values (p_provider, 'intake_calendar', v_url, 'manual', 'found', 'approved', now(), left(format('%s: %s', btrim(p_approved_by), btrim(p_reason)), 500))
    returning id into v_id;
    v_new := true;
  end if;
  insert into pipeline.admin_control_events(area, action, target, detail, actor)
  values ('policies', 'calendar_fact_source_register', 'intake_calendar: ' || v_url,
          jsonb_build_object('decision', 'COORD-20261208-448 item 2c (standing approval)', 'provider_id', p_provider, 'fact_source_id', v_id, 'url', v_url,
                             'new', v_new, 'host', v_host, 'reason', p_reason, 'approved_by', p_approved_by,
                             'reverse', 'set the fact source status to rejected with a reason'), null);
  return jsonb_build_object('ok', true, 'fact_source_id', v_id, 'new', v_new, 'url', v_url);
end $function$;
comment on function security.calendar_fact_source_register_v1(uuid, text, text, text) is
  'CF-247 s1824 (COORD-20261208-448 item 2c): registers a university''s own calendar address (on its own host) as an intake_calendar fact source, logged.';
revoke all on function security.calendar_fact_source_register_v1(uuid, text, text, text) from public, anon, authenticated;
grant execute on function security.calendar_fact_source_register_v1(uuid, text, text, text) to service_role;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.calendar_fact_source_register_v1', 'Layer 2', 'Intake dates', 'Registers a university''s own calendar address as an intake calendar source', 'active', '{}'::text[], 's1824', 'COORD-20261208-448')
on conflict do nothing;
