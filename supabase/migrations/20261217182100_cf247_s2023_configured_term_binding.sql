-- CF-247 s2023 Engine-ConfiguredTermBinding (Platform Admin approval by name, Admin #3585 PC-V743-TERM-01; PC-AU53-DEPLOY-01)
-- A generic D74 deadline operation: a course page row that prints a term label, its closing date and (optionally) its start, read
-- with a configured row template. Templates, headings, terms, separators, markers, date formats and aliases are configuration
-- (reader rule intakes.term_row_layout, intakes.date_formats, intakes.period_aliases). No provider, course, term or date is in code.
-- Every key the operation would write must be listed in an active authorised scope (pipeline.d74_authorised_scopes); unlisted
-- siblings are reported OUT_OF_AUTHORISED_SCOPE and never written.
-- Replaces: nothing
-- Retires: nothing

-- 1. The configuration key (UniFinder and COORD own its values)
insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('intakes', 'term_row_layout', 'Course page: term-labelled rows',
   'Per university, one "role=value" per line: row (a template naming {term} and {close}, and optionally {year}, {start} and {note}), scope (the heading line the rows follow), term (each accepted term label), non_target, exclude (a phrase that excludes the row), marker and marker_note (a mark after the closing date and the footnote line that must be printed), start (row: the row prints the start; intake: the start is the course intake''s own calendar start) and label_split.',
   'text_list', null, 2, 'roles', 'D74 deadline term-row binding (s2023)', true, 64, 'CF-247 s2023')
on conflict (field, rule_key) do nothing;

-- 2. The authorised scope: the exact keys an operation may write, with the authority that listed them
create table if not exists pipeline.d74_authorised_scopes (
  id bigserial primary key,
  provider_id uuid not null,
  field text not null check (field in ('deadline', 'intakes')),
  keys uuid[] not null check (cardinality(keys) > 0),
  digest text not null,
  authority text not null check (length(btrim(authority)) >= 4),
  reason text not null,
  state text not null default 'active' check (state in ('active', 'retired')),
  expires_at timestamptz,
  created_by uuid,
  created_at timestamptz not null default now(),
  retired_at timestamptz
);
comment on table pipeline.d74_authorised_scopes is
  'CF-247 s2023: the exact keys (intake ids) a configured D74 operation may write for one university and field, with the authority that listed them. One active scope per university and field; a key not listed is reported OUT_OF_AUTHORISED_SCOPE and never written.';
create unique index if not exists d74_authorised_scopes_one_active on pipeline.d74_authorised_scopes (provider_id, field) where state = 'active';
alter table pipeline.d74_authorised_scopes enable row level security;

create or replace function security.d74_authorised_scope_set_v1(p_provider uuid, p_field text, p_keys uuid[], p_authority text, p_expires timestamptz, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $f$
-- CF-247 s2023: list the exact keys an operation may write (replaces the active list; the old list is kept retired); null keys retire it
declare v_old pipeline.d74_authorised_scopes; v_new pipeline.d74_authorised_scopes; v_keys uuid[];
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 6 then  -- fixed: role rule
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 or length(btrim(coalesce(p_authority, ''))) < 4 then  -- fixed: a reason and an authority reference
    raise exception 'INVALID_INPUT: give the authority and the reason' using errcode = '22023';
  end if;
  if p_field not in ('deadline', 'intakes') then raise exception 'INVALID_INPUT: field is deadline or intakes' using errcode = '22023'; end if;
  if p_expires is not null and p_expires <= now() then raise exception 'INVALID_INPUT: the expiry is in the past' using errcode = '22023'; end if;
  v_keys := array(select distinct k from unnest(coalesce(p_keys, '{}'::uuid[])) k where k is not null order by 1);
  if p_keys is not null and cardinality(v_keys) <> cardinality(p_keys) then
    raise exception 'INVALID_INPUT: a key is repeated or empty' using errcode = '22023';
  end if;
  if exists (select from unnest(v_keys) k where not exists (select from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id
                                                            where i.id = k and c.provider_id = p_provider)) then
    raise exception 'INVALID_INPUT: a key is not an intake of this university' using errcode = '22023';
  end if;
  update pipeline.d74_authorised_scopes s set state = 'retired', retired_at = now()
   where s.provider_id = p_provider and s.field = p_field and s.state = 'active' returning * into v_old;
  if cardinality(v_keys) > 0 then
    insert into pipeline.d74_authorised_scopes (provider_id, field, keys, digest, authority, reason, expires_at, created_by)
    values (p_provider, p_field, v_keys, md5(array_to_string(v_keys, ',')), btrim(p_authority), left(btrim(p_reason), 500), p_expires, auth.uid())
    returning * into v_new;
  end if;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('d74', 'authorised_scope', p_provider::text || ':' || p_field,
          jsonb_build_object('before', case when v_old.id is null then null else jsonb_build_object('id', v_old.id, 'keys', cardinality(v_old.keys), 'digest', v_old.digest, 'authority', v_old.authority) end,
                             'after', case when v_new.id is null then null else jsonb_build_object('id', v_new.id, 'keys', cardinality(v_new.keys), 'digest', v_new.digest, 'authority', v_new.authority) end,
                             'reason', btrim(p_reason), 'change_ref', 'CF-247 s2023 Engine-ConfiguredTermBinding'),
          auth.uid());
  return jsonb_build_object('ok', true, 'provider_id', p_provider, 'field', p_field, 'id', v_new.id, 'keys', coalesce(cardinality(v_new.keys), 0),
                            'digest', v_new.digest, 'retired', v_old.id);
end $f$;
revoke all on function security.d74_authorised_scope_set_v1(uuid, text, uuid[], text, timestamptz, text) from public, anon, authenticated;

create or replace function security.d74_authorised_scope_v1(p_provider uuid, p_field text)
returns table (scope_id bigint, keys uuid[], digest text, authority text)
language sql stable security definer set search_path = '' as $f$
  -- CF-247 s2023: the active, unexpired authorised scope (none: nothing is written by an operation that needs one)
  select s.id, s.keys, s.digest, s.authority from pipeline.d74_authorised_scopes s
   where s.provider_id = p_provider and s.field = p_field and s.state = 'active' and (s.expires_at is null or s.expires_at > now())
$f$;
revoke all on function security.d74_authorised_scope_v1(uuid, text) from public, anon, authenticated;

-- 3. The layout: "role=value" lines as an object, and the row template as an anchored pattern
create or replace function security.term_row_layout_v1(p_list jsonb)
returns jsonb language sql immutable set search_path = '' as $f$
  -- CF-247 s2023: single roles keep their first value; list roles keep every value in order
  with e as (select btrim(split_part(x, '=', 1)) r, btrim(substr(x, strpos(x, '=') + 1)) v, o
               from jsonb_array_elements_text(case when jsonb_typeof(p_list) = 'array' then p_list else '[]'::jsonb end) with ordinality t(x, o)
              where strpos(x, '=') > 1)
  select coalesce(jsonb_object_agg(k, val), '{}'::jsonb) from (
    select r k, to_jsonb((array_agg(v order by o))[1]) val from e
     where r in ('row', 'scope', 'marker', 'marker_note', 'start', 'label_split') group by r
    union all
    select case r when 'term' then 'terms' when 'non_target' then 'nonTarget' when 'exclude' then 'excludes' end, jsonb_agg(v order by o)
      from e where r in ('term', 'non_target', 'exclude') group by r) z
$f$;

create or replace function security.term_row_template_v1(p_row text)
returns jsonb language plpgsql immutable set search_path = '' as $f$
-- CF-247 s2023: a row template as an anchored regular expression with its placeholders in order; null when the template is not usable
declare rest text := coalesce(p_row, ''); rx text := '^'; names text[] := '{}'; m text[]; pos int; lit text;
begin
  if btrim(rest) = '' then return null; end if;
  loop
    m := regexp_match(rest, '\{(term|year|close|start|note)\}');
    if m is null then lit := rest; else pos := strpos(rest, '{' || m[1] || '}'); lit := left(rest, pos - 1); end if;
    lit := regexp_replace(lit, '([.^$*+?()\[\]{}|\\])', '\\\1', 'g');
    rx := rx || regexp_replace(lit, '\s+', '\\s+', 'g');
    exit when m is null;
    if m[1] = any (names) then return null; end if;
    names := names || m[1];
    rx := rx || case m[1] when 'year' then '([0-9]{4})' when 'note' then '(.*)' else '(.+?)' end;
    rest := substr(rest, pos + length(m[1]) + 2);
  end loop;
  if not ('term' = any (names)) or not ('close' = any (names)) then return null; end if;
  return jsonb_build_object('rx', rx || '$', 'names', to_jsonb(names));
end $f$;

create or replace function security.term_row_layout_problem_v1(p_list jsonb)
returns text language plpgsql immutable set search_path = '' as $f$
-- CF-247 s2023: why a term_row_layout value cannot be used (null when it can)
declare l jsonb := security.term_row_layout_v1(p_list); t jsonb;
begin
  if exists (select from jsonb_array_elements_text(case when jsonb_typeof(p_list) = 'array' then p_list else '[]'::jsonb end) x
              where strpos(x, '=') < 2 or btrim(split_part(x, '=', 1)) not in ('row', 'scope', 'marker', 'marker_note', 'start', 'label_split', 'term', 'non_target', 'exclude')) then
    return 'each line is "role=value" with role row, scope, term, non_target, exclude, marker, marker_note, start or label_split'; end if;
  t := security.term_row_template_v1(l->>'row');
  if t is null then return 'row must be a template naming {term} and {close} once each ({year}, {start} and {note} optional)'; end if;
  if jsonb_typeof(l->'terms') is distinct from 'array' then return 'name at least one term'; end if;
  if coalesce(l->>'start', '') not in ('row', 'intake') then return 'start is row or intake'; end if;
  if (l->>'start' = 'row') is distinct from ((t->'names') ? 'start') then return 'start=row needs {start} in the row template, and only start=row may name it'; end if;
  if (l ? 'marker') is distinct from (l ? 'marker_note') then return 'marker and marker_note are set together'; end if;
  return null;
end $f$;

-- 4. The proof: the page's rows are read once (term_rows_read_v1); each intake selects its own terms (term_rows_select_v1)
create or replace function security.term_rows_read_v1(p_text text, p_layout jsonb, p_year int)
returns jsonb language plpgsql immutable set search_path = '' as $f$
-- CF-247 s2023: the rows the configured template reads on one page (under the configured heading when there is one)
declare tpl jsonb; ln text[]; cl text[]; n int; i int; s int; m text[]; names text[]; rowv jsonb; rows jsonb := '[]'::jsonb;
  c_scope text; v_matched int := 0; v_note boolean := false;
begin
  if p_text is null or p_layout is null or p_year is null or security.term_row_layout_problem_v1(p_layout->'source') is not null
     or jsonb_typeof(p_layout->'date_formats') is distinct from 'array' then
    return jsonb_build_object('hold', 'invalid_scope'); end if;
  if coalesce(p_layout->>'scope', '') <> '' then
    c_scope := lower(regexp_replace(btrim(p_layout->>'scope'), '\s+', ' ', 'g'));
    if position(c_scope in lower(regexp_replace(p_text, '[ \t]+', ' ', 'g'))) = 0 then return jsonb_build_object('hold', 'no_scope'); end if;
  end if;
  tpl := security.term_row_template_v1(p_layout->>'row');
  names := array(select jsonb_array_elements_text(tpl->'names'));
  ln := array(select regexp_replace(btrim(x), '\s+', ' ', 'g') from regexp_split_to_table(p_text, E'\\r?\\n') x);
  cl := array(select lower(x) from unnest(ln) x);
  n := coalesce(cardinality(ln), 0);
  s := 1;
  if c_scope is not null then
    if (select count(*) from unnest(cl) x where x = c_scope) = 0 then return jsonb_build_object('hold', 'no_scope'); end if;
    if (select count(*) from unnest(cl) x where x = c_scope) > 1 then return jsonb_build_object('hold', 'ambiguous_scope'); end if;
    select min(i2) + 1 into s from generate_subscripts(cl, 1) i2 where cl[i2] = c_scope;
  end if;
  if p_layout ? 'marker_note' then
    v_note := lower(regexp_replace(btrim(p_layout->>'marker_note'), '\s+', ' ', 'g')) = any (cl);
  end if;
  for i in s .. n loop
    continue when ln[i] = '';
    m := regexp_match(ln[i], tpl->>'rx', 'i');
    if m is null then
      exit when c_scope is not null;  -- under a heading the rows are contiguous; the first other line ends them
      continue;
    end if;
    v_matched := v_matched + 1;
    rowv := jsonb_build_object('line', i, 'quote', ln[i]);
    for k in 1 .. cardinality(names) loop rowv := rowv || jsonb_build_object(names[k], btrim(m[k])); end loop;
    if not ((p_layout->'terms') ? (rowv->>'term')) then
      if coalesce(p_layout->'nonTarget', '[]'::jsonb) ? (rowv->>'term') then continue; end if;
      return jsonb_build_object('hold', 'unknown_term', 'quote', ln[i]);
    end if;
    continue when rowv ? 'year' and (rowv->>'year')::int <> p_year;  -- another year's row is not this intake's (never transferred)
    rows := rows || jsonb_build_array(rowv);
  end loop;
  if v_matched = 0 then return jsonb_build_object('hold', 'no_rows'); end if;
  return jsonb_build_object('hold', null, 'rows', rows, 'marker_note', v_note);
end $f$;

create or replace function security.term_rows_select_v1(p_read jsonb, p_layout jsonb, p_terms text[], p_start date)
returns jsonb language plpgsql immutable set search_path = '' as $f$
-- CF-247 s2023: the closing date printed for exactly these terms (holds are reasons, never guesses)
declare rows jsonb; term text; close_t text; start_t text; d date; sd date; hit jsonb; deadline date; mk text; picked jsonb := '[]'::jsonb;
begin
  if p_read is null or p_read->>'hold' is not null then return coalesce(p_read, jsonb_build_object('hold', 'invalid_scope')); end if;
  if p_start is null or coalesce(cardinality(p_terms), 0) = 0
     or exists (select from unnest(p_terms) t where not ((p_layout->'terms') ? t) or coalesce(p_layout->'nonTarget', '[]'::jsonb) ? t)
     or (select count(distinct t) from unnest(p_terms) t) <> cardinality(p_terms) then
    return jsonb_build_object('hold', 'invalid_scope'); end if;
  rows := p_read->'rows';
  foreach term in array p_terms loop
    if (select count(*) from jsonb_array_elements(rows) r where r->>'term' = term) = 0 then return jsonb_build_object('hold', 'missing_term'); end if;
    if (select count(*) from jsonb_array_elements(rows) r where r->>'term' = term) > 1 then return jsonb_build_object('hold', 'repeated_row'); end if;
    select r into hit from jsonb_array_elements(rows) r where r->>'term' = term;
    if exists (select from jsonb_array_elements_text(coalesce(p_layout->'excludes', '[]'::jsonb)) x
                where position(lower(regexp_replace(btrim(x), '\s+', ' ', 'g')) in lower(hit->>'quote')) > 0) then
      return jsonb_build_object('hold', 'excluded_row', 'quote', hit->>'quote'); end if;
    close_t := hit->>'close'; mk := p_layout->>'marker';
    if mk is not null and right(close_t, length(mk)) = mk then
      if (p_read->>'marker_note')::boolean is distinct from true then return jsonb_build_object('hold', 'marker_unproved', 'quote', hit->>'quote'); end if;
      close_t := btrim(left(close_t, length(close_t) - length(mk)));
    end if;
    d := security.config_date_v1(close_t, p_layout->'date_formats');
    if d is null then return jsonb_build_object('hold', 'unproved_date', 'quote', hit->>'quote'); end if;
    if p_layout->>'start' = 'row' then
      start_t := hit->>'start';
      sd := security.config_date_v1(start_t, p_layout->'date_formats');
      if sd is null then return jsonb_build_object('hold', 'unproved_date', 'quote', hit->>'quote'); end if;
      if sd <> p_start then return jsonb_build_object('hold', 'different_start', 'quote', hit->>'quote'); end if;
    end if;
    if deadline is not null and deadline <> d then return jsonb_build_object('hold', 'conflict'); end if;
    deadline := d;
    picked := picked || jsonb_build_array(hit || jsonb_build_object('deadline', d));
  end loop;
  return jsonb_build_object('hold', null, 'deadline', deadline, 'start_source', p_layout->>'start', 'rows', picked);
end $f$;

create or replace function security.course_term_row_proof_v1(p_text text, p_layout jsonb, p_terms text[], p_year int, p_start date)
returns jsonb language sql immutable set search_path = '' as $f$
  -- CF-247 s2023: one page and one intake in a single call
  select security.term_rows_select_v1(security.term_rows_read_v1(p_text, p_layout, p_year), p_layout, p_terms, p_start)
$f$;

-- 5. The D74 source: course pages of the job, their intakes, the proof and one recorded outcome per intake
create or replace function security.d74_deadline_term_row_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
returns table (evidence_id uuid, row_number bigint, course_id uuid, intake_id uuid, deadline date, quote text, sha256 text, reason text)
language plpgsql stable security definer set search_path = '' as $f$
-- CF-247 s2023 Engine-ConfiguredTermBinding: interpretation is configuration; only keys in the active authorised scope are verified
declare v_src jsonb := security.reader_rule_v1(p_provider, 'intakes', 'term_row_layout', '[]'::jsonb);
  v_lay jsonb := security.term_row_layout_v1(v_src);
  v_fmt jsonb := security.reader_rule_v1(p_provider, 'intakes', 'date_formats', null);
  v_alias jsonb; v_today date := (now() at time zone 'Australia/Melbourne')::date;
  v_scope uuid[]; v_has_scope boolean;
begin
  if v_lay = '{}'::jsonb or jsonb_typeof(v_fmt) is distinct from 'array' then return; end if;
  -- the central join (s2014) is the university's configured route when it has one; one route per university and field
  if security.reader_layout_v1(security.reader_rule_v1(p_provider, 'intakes', 'central_term_layout', '[]'::jsonb)) <> '{}'::jsonb then return; end if;
  v_lay := v_lay || jsonb_build_object('date_formats', v_fmt, 'source', v_src);
  select coalesce(jsonb_object_agg(btrim(split_part(x, '=', 2)), btrim(split_part(x, '=', 1))), '{}'::jsonb) into v_alias
    from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'period_aliases', null)) = 'array'
                                        then security.reader_rule_v1(p_provider, 'intakes', 'period_aliases', null) else '[]'::jsonb end) x
   where strpos(x, '=') > 1;
  select a.keys into v_scope from security.d74_authorised_scope_v1(p_provider, 'deadline') a;
  v_has_scope := v_scope is not null;
  return query
  with pages as materialized (select p.evidence_id, p.course_id, p.content_hash, p.evidence_sha256, p.bound, p.storage_path, p.source_url,
                          security.term_rows_read_v1(p.printed, v_lay, p_year) rd  -- each page is read once
                   from security.d74_course_pages_v1(p_provider, p_job) p where p.course_id is not null),
  r as (select pg.*, i.id iid, i.start_date, i.intake_label,
               array(select coalesce(v_alias->>btrim(x), btrim(x))
                       from unnest(case when coalesce(v_lay->>'label_split', '') = '' then array[i.intake_label]
                                        else string_to_array(i.intake_label, v_lay->>'label_split') end) x) parts
          from pages pg join catalogue.course_intakes i on i.course_id = pg.course_id and i.status = 'active' and i.intake_year = p_year and i.start_date is not null),
  j as (select r.*,
          case when exists (select from unnest(r.parts) pt where not ((v_lay->'terms') ? pt) or coalesce(v_lay->'nonTarget', '[]'::jsonb) ? pt) then null
               else security.term_rows_select_v1(r.rd, v_lay, r.parts, r.start_date) end tp,
          (select count(*) from catalogue.course_intakes o where o.course_id = r.course_id and o.status = 'active' and o.intake_year = p_year
                                                             and o.intake_label = r.intake_label and o.start_date is distinct from r.start_date) other_starts
        from r)
  select j.evidence_id, (800000000 + mod(abs(hashtext(j.iid::text))::bigint, 100000000))::bigint, j.course_id, j.iid, (j.tp->>'deadline')::date,
         left(coalesce((select string_agg(x->>'quote', ' | ') from jsonb_array_elements(j.tp->'rows') x), '') || ' [term row ' || coalesce(j.tp->>'start_source', '') || ']', 1500),
         j.content_hash,
         case
           when j.storage_path is null or j.content_hash is null or j.evidence_sha256 is distinct from j.content_hash then 'RETAINED_HASH_MISMATCH'
           when security.d74_domestic_course_url_v2(p_provider, j.source_url) then 'DOMESTIC_VIEW_SELECTED'
           when j.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'
           when j.tp is null then 'TERM_LABEL_UNSUPPORTED'
           when j.tp->>'hold' is not null then 'TERM_ROW_' || upper(j.tp->>'hold')
           when j.other_starts > 0 then 'TERM_ROW_AMBIGUOUS_OFFERING'
           when (j.tp->>'deadline')::date >= j.start_date then 'DEADLINE_DATE_INVALID'
           when (j.tp->>'deadline')::date < v_today then 'DEADLINE_PAST_DISPLAY_UNVERIFIED'
           when exists (select from pipeline.manual_locks k where k.entity = 'course' and k.entity_id = j.course_id and k.field in ('intakes', 'intake')) then 'MANUAL_LOCK'
           when not v_has_scope then 'AUTHORISED_SCOPE_MISSING'
           when not (j.iid = any (v_scope)) then 'OUT_OF_AUTHORISED_SCOPE'
           else 'ROW_VERIFIED' end
    from j;
end $f$;
revoke all on function security.d74_deadline_term_row_proofs_v1(uuid, uuid, integer) from public, anon, authenticated;

-- 6. Guarded edits: the D74 deadline source picks the new operation; the rule check validates the layout and accepts numeric months
do $g$
declare d text; n int; md text;
begin
  d := pg_get_functiondef('security.d74_deadline_proofs_pick_v1(uuid,uuid,integer)'::regprocedure);
  md := md5(d);
  if md <> '35d4319e66e657e0159e3394eeffd36a' and position('d74_deadline_term_row_proofs_v1' in d) = 0 then
    raise exception 's2023: d74_deadline_proofs_pick_v1 is not the expected version (%)', md; end if;
  if position('d74_deadline_term_row_proofs_v1' in d) = 0 then
    n := (length(d) - length(replace(d, '  return query select * from security.d74_deadline_central_proofs_v1(p_provider, p_job, p_year);', ''))) / length('  return query select * from security.d74_deadline_central_proofs_v1(p_provider, p_job, p_year);');
    if n <> 1 then raise exception 's2023: pick anchor found % times', n; end if;
    d := replace(d, '  return query select * from security.d74_deadline_central_proofs_v1(p_provider, p_job, p_year);',
      '  return query select * from security.d74_deadline_central_proofs_v1(p_provider, p_job, p_year);' || chr(10) ||
      '  -- CF-247 s2023: term-labelled course page rows (configuration only; authorised keys only)' || chr(10) ||
      '  return query select * from security.d74_deadline_term_row_proofs_v1(p_provider, p_job, p_year);');
    execute d;
  end if;

  d := pg_get_functiondef('security.reader_rule_check_v1(text,text,jsonb,uuid)'::regprocedure);
  md := md5(d);
  if md <> '6307184be3e46da4a215ecf6ad2f9747' and position('term_row_layout' in d) = 0 then
    raise exception 's2023: reader_rule_check_v1 is not the expected version (%)', md; end if;
  if position('term_row_layout' in d) = 0 then
    n := (length(d) - length(replace(d, 'or (strpos(x, ''Mon'') = 0) then', ''))) / length('or (strpos(x, ''Mon'') = 0) then');
    if n <> 1 then raise exception 's2023: date format anchor found % times', n; end if;
    d := replace(d, 'or (strpos(x, ''Mon'') = 0) then', 'or (strpos(x, ''Mon'') = 0 and strpos(x, ''MM'') = 0) then  /* CF-247 s2023: a numeric month (MM) too */');
    d := replace(d, '(Month or Mon) and the year', '(Month, Mon or MM) and the year');
    n := (length(d) - length(replace(d, E'    end loop;\n  end if;\nend', ''))) / length(E'    end loop;\n  end if;\nend');
    if n <> 1 then raise exception 's2023: rule check end anchor found % times', n; end if;
    d := replace(d, E'    end loop;\n  end if;\nend',
      E'    end loop;\n  elsif k.value_kind = ''text_list'' and p_field = ''intakes'' and p_key = ''term_row_layout'' then  -- CF-247 s2023\n' ||
      E'    x := security.term_row_layout_problem_v1(p_value);\n' ||
      E'    if x is not null then raise exception ''%.%: %'', p_field, p_key, x using errcode = ''22023''; end if;\n  end if;\nend');
    execute d;
  end if;
end $g$;

-- 7. Read-back
do $rb$
declare t jsonb;
begin
  if position('d74_deadline_term_row_proofs_v1' in pg_get_functiondef('security.d74_deadline_proofs_pick_v1(uuid,uuid,integer)'::regprocedure)) = 0 then
    raise exception 's2023 read-back: pick does not call the term-row source'; end if;
  if position('term_row_layout_problem_v1' in pg_get_functiondef('security.reader_rule_check_v1(text,text,jsonb,uuid)'::regprocedure)) = 0 then
    raise exception 's2023 read-back: rule check does not validate term_row_layout'; end if;
  if not exists (select from pipeline.reader_rule_keys where field = 'intakes' and rule_key = 'term_row_layout') then
    raise exception 's2023 read-back: rule key missing'; end if;
  t := security.term_row_template_v1('Lead {term} Close {close} Start {start}');
  if t is null or t->'names' <> '["term","close","start"]'::jsonb then raise exception 's2023 read-back: template %', t; end if;
end $rb$;
