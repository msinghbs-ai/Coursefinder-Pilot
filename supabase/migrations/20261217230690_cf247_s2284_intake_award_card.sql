-- CF-247 s2284 Intakes-OwnAwardCard (approved by COORD-S1, release 464 §2; author lane S1-Build-3; S1-Build numbers, merges and deploys).
-- Generic engine: no country, university, address, course code, word, month or date.
--   Some course pages print several awards, each in its own card with its own start line and its own registration code. The page check (E16) rightly refuses such a page as a whole, so none of
--   the awards got a start. A new rule key, intakes.award_cards, names the shape of a card. Where it is set and the course's own code stands in exactly one card of the page's international
--   block, the calendar planner and the fill gate take the identity and the start wording from that card and from nothing else on the page.
--   Refused: a card without this course's code; the same code in two cards; a card in the domestic block; a card whose edges, start line or code are not exactly one. A neighbour's month is
--   never read. Unchanged: the calendar, the official link, the audience words, the year rules, withdrawn values, locks. No value in the key: no change at all, byte for byte.
-- Consumer API: untouched (G3). One rule key is registered with no value. No table, job, schedule or setting. Nothing dropped or deleted. No temporary objects. Spend: none.
-- Replaces: security.reader_rule_check_v1, security.intake_page_wording_v2, security.intake_wording_fp_v1, security.intake_dates_plan_v3 (as s2283 leaves it) and security.intake_fill_gate_v2,
--   each edited in place; every other line is the live definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2284-intake-award-card-contract.spec.mjs; rolled-back database test supabase/tests/s2284_intake_award_card.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
declare r record;
begin
  for r in select * from (values
    ('security.reader_rule_check_v1(text,text,jsonb,uuid)', '7d61bfbb26c2102dfa62b46a02d79d74'),
    ('security.intake_page_wording_v2(uuid,uuid,text)', 'ef0b60f2169d5c01eba123ab8a62594c'),
    ('security.intake_wording_fp_v1(uuid,uuid)', '3f23e6d2c0f23e7a49915ca2b7bb7296'),
    ('security.intake_dates_plan_v3(uuid[],integer)', 'ff6e4d399b98250e3c363281b6ebe389'),
    ('security.intake_fill_gate_v2(uuid,text[],text,text,boolean,text[],integer)', 'ee548292b631d73380854343034aa012')
  ) q(sig, m) loop
    if (select md5(prosrc) from pg_proc where oid = r.sig::regprocedure) is distinct from r.m then raise exception 's2284 pre-flight: % is not the definition this change edits', r.sig; end if;
  end loop;
end $pre$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('intakes', 'award_cards', 'Award cards: several awards on one page',
        'The shape of the cards on a page that prints several awards, each with its own start line and registration code. One line per part: "part=regular expression" (case ignored, matched on one printed line). start: the start label line. code: the label of the line that prints the registration code (the code follows it, or is the next line). end: the last line of a card. international: a line of the card, or the heading of its block, that shows it is for international students. Optional: domestic (a line only a domestic card prints), block (the heading that opens a block of cards; one domestic card makes the whole block domestic), stop (a line that ends the start wording early). The start is then read only from the one international card with the course''s own code. Set per university only; with no value nothing changes.',
        'text_list', null, 1, 'lines', 'security.intake_award_card_v1: security.intake_page_wording_v2, security.intake_dates_plan_v3, security.intake_fill_gate_v2 (s2284 Intakes-OwnAwardCard)', true, 77,
        'CF-247 s2284 Intakes-OwnAwardCard (COORD-S1 release 464 section 2)')
on conflict (field, rule_key) do nothing;

create or replace function security.intake_award_cards_rule_v1(p_rule jsonb)
returns jsonb language plpgsql immutable set search_path to ''
as $function$
-- CF-247 s2284: the value of intakes.award_cards read into one expression a part; problem names the first line that does not fit the format
declare x text; v_part text; v_re text; v_out jsonb := '{}'::jsonb;
begin
  if jsonb_typeof(p_rule) is distinct from 'array' then return jsonb_build_object('problem', 'a list is needed'); end if;
  for x in select e from jsonb_array_elements_text(p_rule) e loop
    v_part := lower(btrim(split_part(x, '=', 1))); v_re := btrim(substr(x, strpos(x, '=') + 1));
    if strpos(x, '=') = 0 or v_re = '' or v_part = '' or strpos(' start code end international domestic block stop ', ' ' || v_part || ' ') = 0 then
      return jsonb_build_object('problem', '"' || x || '" must be written "part=regular expression" (start, code, end, international, domestic, block, stop)'); end if;
    begin perform '' ~* v_re; exception when others then return jsonb_build_object('problem', '"' || x || '" is not a valid regular expression (' || sqlerrm || ')'); end;
    if '' ~* v_re then return jsonb_build_object('problem', '"' || x || '" matches an empty line'); end if;
    v_out := v_out || jsonb_build_object(v_part, coalesce(v_out->>v_part || '|', '') || '(?:' || v_re || ')');
  end loop;
  foreach x in array string_to_array('start code end international', ' ') loop
    if not v_out ? x then return jsonb_build_object('problem', 'the part "' || x || '" is missing'); end if;
  end loop;
  return v_out;
end $function$;

create or replace function security.intake_award_card_read_v1(p_text text, p_code text, p_rule jsonb)
returns jsonb language plpgsql immutable set search_path to ''
as $function$
-- CF-247 s2284: the one card of a page's signed text that prints this registration code. p_rule: the value of intakes.award_cards.
--   none: the page prints no such card, so nothing changes for it; own: wording is the start lines of the course's own card; refuse: the cards do not prove this course (reason).
declare q jsonb := security.intake_award_cards_rule_v1(p_rule); v_lines text[]; n int; i int; j int; l text; v_rest text;
        v_blk int := 0; v_blk_intl boolean := false; v_starts int := 0; v_codes text[] := '{}'; v_word text := null; v_in boolean := false; v_intl boolean := false; v_dom boolean := false;
        v_cards jsonb := '[]'::jsonb; v_own jsonb; k int; v_closed boolean; v_head boolean;
begin
  if q ? 'problem' or nullif(btrim(p_text), '') is null or nullif(btrim(p_code), '') is null then return jsonb_build_object('state', 'none'); end if;
  v_lines := string_to_array(translate(p_text, chr(13) || chr(160), '  '), chr(10));
  n := cardinality(v_lines);
  for i in 1 .. n + 1 loop
    l := case when i <= n then btrim(v_lines[i], ' ' || chr(9)) else '' end;
    continue when l = '' and i <= n;
    v_head := i <= n and q ? 'block' and l ~* (q->>'block'); v_closed := i <= n and l ~* (q->>'end');
    if i > n or v_head or v_closed then
      -- a card ends at its last line; a heading or the end of the page before that line leaves it open, and an open card proves nothing
      if v_closed then v_dom := v_dom or (q ? 'domestic' and l ~* (q->>'domestic')); v_intl := v_intl or l ~* (q->>'international'); end if;
      if v_starts > 0 or cardinality(v_codes) > 0 then
        v_cards := v_cards || jsonb_build_object('b', v_blk, 'codes', to_jsonb(v_codes), 'word', v_word, 'intl', v_intl or v_blk_intl, 'dom', v_dom,
                                                 'whole', v_closed and v_starts = 1 and cardinality(v_codes) = 1);
      elsif v_dom then v_cards := v_cards || jsonb_build_object('b', v_blk, 'codes', '[]'::jsonb, 'word', null, 'intl', false, 'dom', true, 'whole', false);
      end if;
      v_starts := 0; v_codes := '{}'; v_word := null; v_in := false; v_intl := false; v_dom := false;
      if v_head then v_blk := v_blk + 1; v_blk_intl := l ~* (q->>'international'); end if;
      continue;
    end if;
    v_intl := v_intl or l ~* (q->>'international'); v_dom := v_dom or (q ? 'domestic' and l ~* (q->>'domestic'));
    if l ~* (q->>'code') then
      v_in := false;
      -- the code is what follows the label on its line, or the next printed line. Words without a digit beside it ("full fee") are not part of it; a second word with a
      -- digit is, so a line that prints two codes is neither of them
      v_rest := btrim(regexp_replace(l, q->>'code', '', 'i'), ' :.');
      if v_rest = '' then
        j := i + 1; while j < n and btrim(v_lines[j], ' ' || chr(9)) = '' loop j := j + 1; end loop;
        v_rest := case when j <= n then btrim(v_lines[j], ' :.' || chr(9)) else '' end;
      end if;
      v_rest := coalesce((select string_agg(w, ' ' order by o) from unnest(string_to_array(translate(v_rest, '(),;/|' || chr(9), '       '), ' ')) with ordinality u(w, o)
                           where translate(w, '0123456789', '') <> w), v_rest);
      v_codes := v_codes || upper(v_rest);
    elsif l ~* (q->>'start') then
      v_starts := v_starts + 1; v_in := true; v_word := concat_ws(' ', v_word, l);
    elsif v_in then
      if l ~* (q->>'international') or (q ? 'domestic' and l ~* (q->>'domestic')) or (q ? 'stop' and l ~* (q->>'stop')) then v_in := false;
      else v_word := v_word || ' ' || l; end if;
    end if;
  end loop;
  -- a page without one whole card (one start line, one code, its end) is not a page of award cards: as before
  if not exists (select 1 from jsonb_array_elements(v_cards) c where (c->>'whole')::boolean) then return jsonb_build_object('state', 'none'); end if;
  -- the international cards: shown as such, no domestic line, and no domestic card in the same block
  select coalesce(jsonb_agg(c), '[]'::jsonb) into v_own from jsonb_array_elements(v_cards) c
   where (c->>'intl')::boolean and not (c->>'dom')::boolean
     and not (q ? 'block' and exists (select 1 from jsonb_array_elements(v_cards) d where d->'b' = c->'b' and (d->>'dom')::boolean));
  select count(*) into k from jsonb_array_elements(v_own) c where c->'codes' ? upper(btrim(p_code));
  if k = 1 then
    select c into v_own from jsonb_array_elements(v_own) c where c->'codes' ? upper(btrim(p_code));
    if (v_own->>'whole')::boolean then return jsonb_build_object('state', 'own', 'code', upper(btrim(p_code)), 'wording', v_own->>'word'); end if;
    return jsonb_build_object('state', 'refuse', 'reason', 'the card with this course''s code does not have exactly one start line, one code and an end');
  elsif k > 1 then return jsonb_build_object('state', 'refuse', 'reason', 'this course''s code stands in ' || k || ' international cards');
  elsif exists (select 1 from jsonb_array_elements(v_cards) c where c->'codes' ? upper(btrim(p_code))) then
    return jsonb_build_object('state', 'refuse', 'reason', 'this course''s code stands only in a card that is not in the international block');
  elsif exists (select 1 from jsonb_array_elements(v_own) c where (c->>'whole')::boolean) then
    return jsonb_build_object('state', 'refuse', 'reason', 'the page prints award cards and none has this course''s code');
  end if;
  return jsonb_build_object('state', 'none');
end $function$;

create or replace function security.intake_award_card_v1(p_course uuid, p_evidence uuid)
returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2284: security.intake_award_card_read_v1 for one course and one stored copy: the signed reading of the copy's own bytes. intakes.award_cards is set per university only
-- (security.reader_rule_check_v1 refuses it elsewhere), so the university's own row is read here at once: the planner asks this for every undated start. No value: none.
declare v_code text; v_rule jsonb; v_text text;
begin
  select c.course_code, r.value into v_code, v_rule
    from catalogue.courses c join pipeline.reader_rules r on r.provider_id = c.provider_id and r.scope = 'provider' and r.field = 'intakes' and r.rule_key = 'award_cards' and r.state = 'active'
   where c.id = p_course;
  if p_evidence is null or v_rule is null or jsonb_typeof(v_rule) <> 'array' or v_rule = '[]'::jsonb then return jsonb_build_object('state', 'none'); end if;
  select (array_agg(t.output->>'text' order by t.recorded_at desc))[1] into v_text
    from pipeline.reader_job_results t join pipeline.evidence_artifacts e on e.id = t.evidence_id and e.content_hash = t.evidence_sha256
   where t.evidence_id = p_evidence and t.route = 'page_text_v1' and t.status = 'ok' and nullif(t.output->>'text', '') is not null;
  return security.intake_award_card_read_v1(v_text, v_code, v_rule);
end $function$;

revoke all on function security.intake_award_cards_rule_v1(jsonb) from public, anon, authenticated;
revoke all on function security.intake_award_card_read_v1(text, text, jsonb) from public, anon, authenticated;
revoke all on function security.intake_award_card_v1(uuid, uuid) from public, anon, authenticated;
grant execute on function security.intake_award_cards_rule_v1(jsonb), security.intake_award_card_read_v1(text, text, jsonb), security.intake_award_card_v1(uuid, uuid) to service_role;


do $edit$
declare d text; a text; b text;
begin
  -- security.reader_rule_check_v1(text,text,jsonb,uuid)
  d := pg_get_functiondef('security.reader_rule_check_v1(text,text,jsonb,uuid)'::regprocedure);
  a := $a$  elsif k.value_kind = 'text_list' and p_field = 'aer' and p_key = 'course_country_rows' then  -- CF-247 s2269
$a$;
  b := $b$  elsif k.value_kind = 'text_list' and p_field = 'intakes' and p_key = 'award_cards' then  -- CF-247 s2284
    if p_provider is null then raise exception '%.% is set per university', p_field, p_key using errcode = '22023'; end if;
    x := security.intake_award_cards_rule_v1(p_value) ->> 'problem';
    if x is not null then raise exception '%.%: %', p_field, p_key, x using errcode = '22023'; end if;
  elsif k.value_kind = 'text_list' and p_field = 'aer' and p_key = 'course_country_rows' then  -- CF-247 s2269
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2284: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
  -- security.intake_page_wording_v2(uuid,uuid,text)
  d := pg_get_functiondef('security.intake_page_wording_v2(uuid,uuid,text)'::regprocedure);
  a := $a$  v_prov uuid; v_labels text; v_hash text; v_signed text;
begin
$a$;
  b := $b$  v_prov uuid; v_labels text; v_hash text; v_signed text;
  v_card jsonb;  -- CF-247 s2284
begin
  -- CF-247 s2284 (release 464 §2): on a page of award cards (rule key intakes.award_cards) the wording is the start lines of the course's own card and nothing else; where the
  -- cards do not prove this course there is none. No value, or a page without such cards: as before
  v_card := security.intake_award_card_v1(p_course, p_evidence);
  if v_card->>'state' in ('own', 'refuse') then
    wording := v_card->>'wording'; source := 'award_card'; return next; return;
  end if;
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2284: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
  -- security.intake_wording_fp_v1(uuid,uuid)
  d := pg_get_functiondef('security.intake_wording_fp_v1(uuid,uuid)'::regprocedure);
  a := $a$case when v_src = 'signed_text' then 'signed_text|' else '' end$a$;
  b := $b$case when v_src = 'signed_text' then 'signed_text|' when v_src = 'award_card' and v_w is not null then 'award_card|' else '' end$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2284: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
  -- security.intake_dates_plan_v3(uuid[],integer)
  d := pg_get_functiondef('security.intake_dates_plan_v3(uuid[],integer)'::regprocedure);
  a := $a$v_page_dates date[]; v_intl boolean;
$a$;
  b := $b$v_page_dates date[]; v_intl boolean;
  v_card jsonb;  -- CF-247 s2284
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2284: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$      v_chk := security.course_page_check_v1(r.course_id, v_url, null, null);
      if v_chk->>'verdict' is distinct from 'pass' then reason := 'page not proved to be the course''s own (E16 ' || coalesce(v_chk->>'verdict', 'no verdict') || ')'; end if;
$a$;
  b := $b$      -- CF-247 s2284 (release 464 §2): a page that prints several awards, each in its own card (rule key intakes.award_cards; no value: nothing here changes). The course's own
      -- code in exactly one international card proves the page for this course where the page check doubts only which course the page is for; a page of another
      -- provider, a search result, an old year, a domestic page or another campus is refused as before. Cards without this course's own refuse the page
      v_card := security.intake_award_card_v1(r.course_id, r.evidence_id);
      if v_card->>'state' = 'refuse' then reason := 'page not proved to be the course''s own (award card: ' || (v_card->>'reason') || ')';
      else
        v_chk := security.course_page_check_v1(r.course_id, v_url, null, null);
        if v_chk->>'verdict' is distinct from 'pass' and not (v_card->>'state' = 'own'
             and coalesce(v_chk->>'rule', '') = any (string_to_array('shared_page other_code level variant sibling name printed_other_code unproven', ' '))) then
          reason := 'page not proved to be the course''s own (E16 ' || coalesce(v_chk->>'verdict', 'no verdict') || ')'; end if;
      end if;
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2284: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$    if v_page_admit and v_named is null and r.start_date is null and coalesce(v_raw, '') <> '' then
$a$;
  b := $b$    -- CF-247 s2284: not where the course's own award card gives the wording: this route reads the snippets of the whole page, neighbours included
    if v_page_admit and v_named is null and r.start_date is null and coalesce(v_raw, '') <> '' and v_card->>'state' is distinct from 'own' then
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2284: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
  -- security.intake_fill_gate_v2(uuid,text[],text,text,boolean,text[],integer)
  d := pg_get_functiondef('security.intake_fill_gate_v2(uuid,text[],text,text,boolean,text[],integer)'::regprocedure);
  a := $a$        v_ywords text; v_signed text;  -- CF-247 s2236
$a$;
  b := $b$        v_ywords text; v_signed text;  -- CF-247 s2236
        v_card jsonb;  -- CF-247 s2284
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2284: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$  v_code := nullif(btrim(security.read_register_code_v1(i.provider_id, v_out)), '');  -- CF-247 s2224 stage 2
$a$;
  b := $b$  v_code := nullif(btrim(security.read_register_code_v1(i.provider_id, v_out)), '');  -- CF-247 s2224 stage 2
  -- CF-247 s2284 (release 464 §2): a page of award cards (rule key intakes.award_cards; no value: nothing here changes): the code and the start wording are those of the
  -- course's own international card and of nothing else on the page; the variant check below still asks that the code is this one course's
  v_card := security.intake_award_card_v1(i.course_id, i.evidence_id);
  if v_card->>'state' = 'refuse' then return jsonb_build_object('hold', 'AWARD_CARD_NOT_PROVED'); end if;
  if v_card->>'state' = 'own' then v_code := v_card->>'code'; p_page_text := left(v_card->>'wording', 600); end if;
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2284: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$  if v_out->'international_view' is distinct from 'true'::jsonb then return jsonb_build_object('hold', 'INTERNATIONAL_VIEW_UNPROVED'); end if;
$a$;
  b := $b$  -- CF-247 s2284: or the course's own card stands in the page's international block and no reading of this copy says otherwise
  if v_out->'international_view' is distinct from 'true'::jsonb
     and not (v_card->>'state' = 'own' and not exists (select 1 from pipeline.reader_job_item_results z where z.evidence_id = i.evidence_id and z.status = 'ok'
                                                          and z.output->'international_view' = 'false'::jsonb)) then
    return jsonb_build_object('hold', 'INTERNATIONAL_VIEW_UNPROVED'); end if;
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2284: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
end $edit$;

do $post$
declare r record;
begin
  for r in select * from (values
    ('security.reader_rule_check_v1(text,text,jsonb,uuid)', 'ae0a59fa98d99fc39e6b0536d6ca4d1d'),
    ('security.intake_page_wording_v2(uuid,uuid,text)', '8529d392dadb9dffeea7b925956b9543'),
    ('security.intake_wording_fp_v1(uuid,uuid)', '3f1eb82b2ec4b2f0b502568daa43c074'),
    ('security.intake_dates_plan_v3(uuid[],integer)', '7d5a4f09b98106e96192d147049ed96e'),
    ('security.intake_fill_gate_v2(uuid,text[],text,text,boolean,text[],integer)', '3cee9943dbf6e02f901b7efc70e39bbb')
  ) q(sig, m) loop
    if (select md5(prosrc) from pg_proc where oid = r.sig::regprocedure) is distinct from r.m then raise exception 's2284 read-back: % is not the definition of this change', r.sig; end if;
  end loop;
  if exists (select 1 from pipeline.reader_rules x where x.field = 'intakes' and x.rule_key = 'award_cards') then raise exception 's2284 read-back: the new key holds a value'; end if;
end $post$;
