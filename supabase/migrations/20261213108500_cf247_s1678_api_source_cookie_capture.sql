-- CF-247 s1678 (S2-Build, 6 Dec 2026; COORD-20261206-215, -216; AER-20261205-055): a university API source whose answers are read by plain GET with a Cookie
--   header; Carleton registered as the first one.
--   Carleton's program form (POST /index.php) answers 302 to /applicant-type/<background>/ and sets cookies apply_type, apply_program and, for an
--   international curriculum, apply_type_intl; that GET page renders the program's lines only when the cookies are sent (BUILD-20261206-0927; runs
--   47576706314, 47576779180, 47579882590, 47580019364: Computer Science with apply_type 1256 adds "Min. Required Grade 85-88%", and each curriculum
--   adds its own required courses). So no form is posted: each program x background page is captured by GET with its cookie.
--   (a) security.ondemand_page_capture_v2(provider, url, reason, via, read, cookie): v1 with one optional Cookie header (name=value pairs, at most 500
--       characters, direct read only), kept on pipeline.ondemand_crawls.request_cookie, the in-progress test per address and cookie; v1 calls it with
--       no cookie. Edge ondemand-crawl v1.6.0 sends the cookie on the direct read only, never to Firecrawl, never to another host (redirects followed
--       by hand on the provider's hosts, robots.txt read again on a new origin).
--   (b) pipeline.university_api_sources and pipeline.university_api_requests: a source is a provider's program list x its backgrounds; each request is
--       one GET address and cookie, captured once (D58) by security.university_api_capture_next_v1 (setting ondemand.api_capture_batch per call);
--       security.university_api_requests_v1 reads the state from the capture (stored, refused, running, planned) with the evidence and sha256.
--   (c) Carleton: 131 programs (wp-json adm-programs, X-WP-Total 131) x 12 international backgrounds (United States High School 1255, International
--       Baccalaureate 1257, International Post-Secondary 25317, and International High School 1256 with each of 9 curricula) = 1,572 requests.
--       Nothing is captured by this migration. robots.txt (admissions.carleton.ca): only /wp-admin/ disallowed, no crawl-delay.
-- Replaces: security.ondemand_page_capture_v1 (md5 e0314efe…), whole: it now calls v2 with no cookie (S2-Build's own, s1675).
-- Retires: nothing.
-- New column, two tables, four functions, one setting. Edge ondemand-crawl v1.6.0. No cron. Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.ondemand_page_capture_v1(uuid,text,text,text,text)'::regprocedure)) not like 'e0314efe%' then raise exception 's1678 pre-check: capture v1'; end if;
  if to_regprocedure('security.ondemand_page_capture_v2(uuid,text,text,text,text,text)') is not null then raise exception 's1678 pre-check: v2 already live'; end if;
end $pre$;

alter table pipeline.ondemand_crawls add column if not exists request_cookie text;
comment on column pipeline.ondemand_crawls.request_cookie is 'CF-247 s1678: the Cookie header a page capture sent (name=value pairs; direct read only, never to another host); null for none';

-- (a) v2 from the live v1, by exact replacements
do $v2$
declare d text := pg_get_functiondef('security.ondemand_page_capture_v1(uuid,text,text,text,text)'::regprocedure); o text; n text; a text[]; i int;
begin
  a := array[
    $o$security.ondemand_page_capture_v1(p_provider uuid, p_url text, p_reason text, p_via text DEFAULT 'claude_session'::text, p_read text DEFAULT 'direct_first'::text)$o$,
    $n$security.ondemand_page_capture_v2(p_provider uuid, p_url text, p_reason text, p_via text DEFAULT 'claude_session'::text, p_read text DEFAULT 'direct_first'::text, p_cookie text DEFAULT NULL::text)$n$,
    $o$  if coalesce(p_read, '') not in ('direct_first', 'firecrawl') then raise exception 'INVALID_INPUT: read is direct_first or firecrawl' using errcode = '22023'; end if;
$o$,
    $n$  if coalesce(p_read, '') not in ('direct_first', 'firecrawl') then raise exception 'INVALID_INPUT: read is direct_first or firecrawl' using errcode = '22023'; end if;
  -- s1678: one Cookie header (name=value pairs separated by "; "), on the direct read only
  if p_cookie is not null then
    if length(p_cookie) > 500 or p_cookie !~ '^[A-Za-z0-9_]+=[^;\s]*(; [A-Za-z0-9_]+=[^;\s]*)*$' then
      raise exception 'INVALID_INPUT: the cookie is name=value pairs separated by "; " (at most 500 characters)' using errcode = '22023';
    end if;
    if p_read <> 'direct_first' then raise exception 'INVALID_INPUT: a cookie capture is a direct read only' using errcode = '22023'; end if;
  end if;
$n$,
    $o$where c.page_url = v_url and c.state in ('starting', 'running')$o$,
    $n$where c.page_url = v_url and c.request_cookie is not distinct from p_cookie and c.state in ('starting', 'running')$n$,
    $o$page_url, page_read, state, refused, reason, requested_via, finished_at)$o$,
    $n$page_url, page_read, state, refused, reason, requested_via, finished_at, request_cookie)$n$,
    $o$coalesce(p_via, 'claude_session'), case when v_why is not null then now() end);$o$,
    $n$coalesce(p_via, 'claude_session'), case when v_why is not null then now() end, p_cookie);$n$,
    $o$'hosts', to_jsonb(security.provider_hosts_v1(p_provider))));$o$,
    $n$'hosts', to_jsonb(security.provider_hosts_v1(p_provider))) || case when p_cookie is not null then jsonb_build_object('cookie', p_cookie) else '{}'::jsonb end);$n$];
  for i in 1 .. array_length(a, 1) by 2 loop
    o := a[i]; n := a[i + 1];
    if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1678: v2 anchor % not found once', (i + 1) / 2; end if;
    d := replace(d, o, n);
  end loop;
  execute d;
end $v2$;
comment on function security.ondemand_page_capture_v2(uuid, text, text, text, text, text) is
  'CF-247 s1675, s1678: capture one page of a provider''s own hosts (direct read first, then one Firecrawl scrape), with an optional Cookie header on the direct read only';
revoke all on function security.ondemand_page_capture_v2(uuid, text, text, text, text, text) from public, anon, authenticated, service_role;

create or replace function security.ondemand_page_capture_v1(p_provider uuid, p_url text, p_reason text, p_via text DEFAULT 'claude_session'::text, p_read text DEFAULT 'direct_first'::text)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1678: v2 with no cookie
  select security.ondemand_page_capture_v2(p_provider, p_url, p_reason, p_via, p_read, null)
$function$;

-- (b) sources and requests
create table if not exists pipeline.university_api_sources (
  id uuid primary key default gen_random_uuid(),
  provider_id uuid not null,
  label text not null,
  method text not null default 'GET' check (method = 'GET'),
  programs_from text,
  state text not null default 'active' check (state in ('active', 'retired')),
  reason text not null,
  registered_via text not null,
  created_at timestamptz not null default now(),
  unique (provider_id, label));
comment on table pipeline.university_api_sources is 'CF-247 s1678 (D58, route 4): a university source read by plain GET per program x background (an address and a Cookie header on the provider''s own hosts); its requests are in university_api_requests';

create table if not exists pipeline.university_api_requests (
  id uuid primary key default gen_random_uuid(),
  source_id uuid not null references pipeline.university_api_sources(id),
  provider_id uuid not null,
  program_key text not null,
  program_label text,
  background_key text not null,
  background_label text,
  url text not null,
  cookie text,
  crawl_id uuid,
  created_at timestamptz not null default now(),
  unique (source_id, program_key, background_key));
comment on table pipeline.university_api_requests is 'CF-247 s1678 (D58): one GET address and Cookie of a university API source (one program x one background), captured once through security.ondemand_page_capture_v2; crawl_id names the capture';
create index if not exists university_api_requests_open_idx on pipeline.university_api_requests (source_id, program_key, background_key) where crawl_id is null;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
values ('pipeline', 'ondemand.api_capture_batch', 'University API sources: captures started per call',
        'security.university_api_capture_next_v1 starts at most this many page captures of one source per call (each a $0 plain read of the provider''s own site). Keep it small so the site sees a few requests at a time.',
        'number', to_jsonb(5), 1, 25, 'pages', 1120, 'Job sizes',
        'security.university_api_capture_next_v1 (s1678)', 'CF-247 s1678 (COORD-20261206-216)')
on conflict do nothing;

create or replace function security.university_api_source_register_v1(p_provider uuid, p_label text, p_programs jsonb, p_backgrounds jsonb, p_programs_from text, p_reason text, p_via text DEFAULT 'claude_session'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1678: p_programs [{key, label}], p_backgrounds [{key, label, url, cookie}]; a background's cookie may hold {program}, replaced by each program key.
-- Every address must be https on the provider's hosts and every cookie name=value pairs; requests already registered are kept as they are.
declare v_src uuid; v_bad text; v_n int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' or coalesce(btrim(p_label), '') = '' then raise exception 'INVALID_INPUT: a label and a reason are required' using errcode = '22023'; end if;
  if jsonb_typeof(p_programs) <> 'array' or jsonb_array_length(p_programs) = 0 or jsonb_typeof(p_backgrounds) <> 'array' or jsonb_array_length(p_backgrounds) = 0 then
    raise exception 'INVALID_INPUT: programs and backgrounds are non-empty arrays' using errcode = '22023';
  end if;
  select coalesce(b->>'key', '?') into v_bad from jsonb_array_elements(p_backgrounds) b
   where coalesce(b->>'key', '') = '' or coalesce(b->>'url', '') !~* '^https://[^/?#@\s]+([/?][^\s]*)?$'
      or not exists (select 1 from unnest(security.provider_hosts_v1(p_provider)) h
                      where lower(substring(b->>'url' from '^https://([^/?#]+)')) = h or lower(substring(b->>'url' from '^https://([^/?#]+)')) like '%.' || h)
      or (b ? 'cookie' and replace(b->>'cookie', '{program}', 'x') !~ '^[A-Za-z0-9_]+=[^;\s]*(; [A-Za-z0-9_]+=[^;\s]*)*$')
   limit 1;
  if v_bad is not null then raise exception 'INVALID_INPUT: background % needs an https address on the provider''s hosts and a cookie of name=value pairs', v_bad using errcode = '22023'; end if;
  select coalesce(p->>'key', '?') into v_bad from jsonb_array_elements(p_programs) p where coalesce(p->>'key', '') !~ '^[A-Za-z0-9_-]{1,40}$' limit 1;
  if v_bad is not null then raise exception 'INVALID_INPUT: program key % is not 1 to 40 letters, digits, - or _', v_bad using errcode = '22023'; end if;
  insert into pipeline.university_api_sources (provider_id, label, programs_from, reason, registered_via)
  values (p_provider, btrim(p_label), p_programs_from, btrim(p_reason), coalesce(p_via, 'claude_session'))
  on conflict (provider_id, label) do update set programs_from = excluded.programs_from
  returning id into v_src;
  insert into pipeline.university_api_requests (source_id, provider_id, program_key, program_label, background_key, background_label, url, cookie)
  select v_src, p_provider, p->>'key', p->>'label', b->>'key', b->>'label', b->>'url', replace(b->>'cookie', '{program}', p->>'key')
    from jsonb_array_elements(p_programs) p cross join jsonb_array_elements(p_backgrounds) b
  on conflict (source_id, program_key, background_key) do nothing;
  get diagnostics v_n = row_count;
  return jsonb_build_object('source_id', v_src, 'requests_added', v_n,
                            'requests', (select count(*) from pipeline.university_api_requests r where r.source_id = v_src));
end $function$;
comment on function security.university_api_source_register_v1(uuid, text, jsonb, jsonb, text, text, text) is
  'CF-247 s1678: register a university API source (programs x backgrounds; each an address and cookie on the provider''s hosts) and its requests';
revoke all on function security.university_api_source_register_v1(uuid, text, jsonb, jsonb, text, text, text) from public, anon, authenticated, service_role;

create or replace function security.university_api_capture_next_v1(p_source uuid, p_reason text, p_via text DEFAULT 'claude_session'::text, p_n integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1678: start the next captures of a source, at most the setting per call; a request captured once is never captured again (D58). A request whose
-- capture was refused before anything was read (crawl off, spend) is planned again; one refused by the site keeps its refusal.
declare v_cap int := greatest(1, least(coalesce(p_n, 1000), ceil(security.pipeline_num_v1('ondemand.api_capture_batch', 5))::int)); r record; v_out jsonb := '[]'::jsonb; v_res jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  if not exists (select 1 from pipeline.university_api_sources s where s.id = p_source and s.state = 'active') then
    raise exception 'INVALID_INPUT: no active university API source %', p_source using errcode = '22023';
  end if;
  for r in select q.* from pipeline.university_api_requests q
            left join pipeline.ondemand_crawls c on c.id = q.crawl_id
           where q.source_id = p_source
             and (q.crawl_id is null or (c.state = 'refused' and (c.refused like 'HELD:%' or c.refused like 'spend %')))
           order by q.program_key, q.background_key
           limit v_cap
  loop
    v_res := security.ondemand_page_capture_v2(r.provider_id, r.url, btrim(p_reason) || ' [api request ' || r.id || ']', p_via, 'direct_first', r.cookie);
    update pipeline.university_api_requests set crawl_id = (v_res->>'crawl_id')::uuid where id = r.id;
    v_out := v_out || jsonb_build_object('request_id', r.id, 'program', r.program_key, 'background', r.background_key, 'crawl_id', v_res->>'crawl_id', 'state', v_res->>'state', 'refused', v_res->>'refused');
    exit when v_res->>'state' = 'refused' and coalesce(v_res->>'refused', '') like 'HELD:%';  -- held for the whole source: stop here
  end loop;
  return jsonb_build_object('source_id', p_source, 'started', v_out, 'batch', v_cap);
end $function$;
comment on function security.university_api_capture_next_v1(uuid, text, text, integer) is
  'CF-247 s1678: start the next page captures of a university API source (setting ondemand.api_capture_batch per call; each request captured once)';
revoke all on function security.university_api_capture_next_v1(uuid, text, text, integer) from public, anon, authenticated, service_role;

create or replace function security.university_api_requests_v1(p_source uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1678: each request with the state of its capture (planned, running, stored, refused) and the stored evidence
  with q as (
    select q.id, q.program_key, q.program_label, q.background_key, q.background_label, q.url, q.cookie, q.crawl_id,
           case when q.crawl_id is null then 'planned' when c.state = 'refused' then 'refused' when c.pages_stored > 0 then 'stored'
                when c.state in ('starting', 'running') then 'running' else coalesce(c.state, 'planned') end state,
           c.refused, e.id evidence_id, e.sha256, e.storage_path
      from pipeline.university_api_requests q
      left join pipeline.ondemand_crawls c on c.id = q.crawl_id
      left join lateral (select p.evidence_id id, p.sha256, p.storage_path from pipeline.ondemand_crawl_pages p where p.crawl_id = q.crawl_id order by p.stored_at desc limit 1) e on true
     where q.source_id = p_source)
  select jsonb_build_object('source_id', p_source,
                            'counts', (select coalesce(jsonb_object_agg(state, n), '{}'::jsonb) from (select state, count(*) n from q group by state) s),
                            'requests', (select coalesce(jsonb_agg(to_jsonb(q) order by q.program_key, q.background_key), '[]'::jsonb) from q))
$function$;
comment on function security.university_api_requests_v1(uuid) is 'CF-247 s1678: a university API source''s requests with the state, evidence and sha256 of each capture';
revoke all on function security.university_api_requests_v1(uuid) from public, anon, authenticated, service_role;

-- (c) Carleton (provider 881a0ebc…): 131 programs from https://admissions.carleton.ca/wp-json/wp/v2/adm-programs (run 47579882590, programs.json sha256
-- 11f8fa19…) x 12 international backgrounds. Curriculum values as the form sends them, URL-encoded as Carleton's own Set-Cookie does.
select security.university_api_source_register_v1(
  '881a0ebc-9e8c-4e7e-8172-6c1e6f149e67'::uuid, 'Carleton admissions: program x applicant type',
  $cj$[{"key":"420","label":"Social Work (BSW)","slug":"social-work"},{"key":"421","label":"Science (BSc)","slug":"science"},{"key":"422","label":"Public Affairs and Policy Management (BPAPM)","slug":"public-affairs-and-policy-management"},{"key":"423","label":"Music (BMus)","slug":"music-bmus"},{"key":"424","label":"Mathematics (BMath)","slug":"mathematics"},{"key":"425","label":"Journalism (BJ)","slug":"journalism"},{"key":"427","label":"Information Technology (BIT)","slug":"information-technology"},{"key":"428","label":"Industrial Design (BID)","slug":"industrial-design"},{"key":"429","label":"Humanities (Great Books) (includes HUMS-Biology) (BHum)","slug":"humanities"},{"key":"430","label":"Engineering (BEng)","slug":"engineering"},{"key":"431","label":"Computer Science (BCS)","slug":"computer-science"},{"key":"432","label":"Commerce (Business) (BCom)","slug":"commerce"},{"key":"433","label":"Cognitive Science (BCogSc)","slug":"cognitive-science"},{"key":"434","label":"Arts (BA)","slug":"arts"},{"key":"435","label":"Architectural Studies (BAS)","slug":"architectural-studies"},{"key":"771","label":"African Studies","slug":"african-studies"},{"key":"772","label":"Applied Physics","slug":"applied-physics"},{"key":"773","label":"Aerospace Engineering","slug":"aerospace-engineering"},{"key":"1275","label":"Accounting (BCom)","slug":"accounting"},{"key":"1277","label":"Algorithms","slug":"algorithms"},{"key":"1280","label":"Anthropology","slug":"anthropology"},{"key":"1288","label":"Applied Linguistics and Discourse Studies","slug":"applied-linguistics-and-discourse-studies"},{"key":"1294","label":"Architectural Conservation and Sustainability Engineering","slug":"architectural-conservation-and-sustainability-engineering"},{"key":"1298","label":"Art History","slug":"art-history"},{"key":"1301","label":"Biochemistry","slug":"biochemistry"},{"key":"1304","label":"Bioinformatics","slug":"bioinformatics"},{"key":"1308","label":"Biology (BA)","slug":"biology-ba"},{"key":"1312","label":"Biology (BSc)","slug":"biology-bsc"},{"key":"1319","label":"Biomedical and Electrical Engineering","slug":"biomedical-and-electrical-engineering"},{"key":"1323","label":"Biomedical and Mechanical Engineering","slug":"biomedical-and-mechanical-engineering"},{"key":"1329","label":"Biotechnology","slug":"biotechnology"},{"key":"1336","label":"Chemistry","slug":"chemistry"},{"key":"1340","label":"Childhood and Youth Studies","slug":"childhood-and-youth-studies"},{"key":"1343","label":"Civil Engineering","slug":"civil-engineering"},{"key":"1353","label":"Telecommunications Engineering","slug":"telecommunications-engineering"},{"key":"1356","label":"Computational and Applied Mathematics and Statistics","slug":"computational-and-applied-mathematics-and-statistics"},{"key":"1365","label":"Cybersecurity (BCS)","slug":"cybersecurity"},{"key":"1368","label":"Computer Game Development","slug":"computer-game-development"},{"key":"1371","label":"Computer Systems Engineering","slug":"computer-systems-engineering"},{"key":"1374","label":"Criminology and Criminal Justice","slug":"criminology-and-criminal-justice"},{"key":"1383","label":"Earth Sciences","slug":"earth-sciences"},{"key":"1386","label":"Economics (BEcon)","slug":"economics"},{"key":"1390","label":"Electrical Engineering","slug":"electrical-engineering"},{"key":"1393","label":"Engineering Physics","slug":"engineering-physics"},{"key":"1397","label":"English","slug":"english"},{"key":"1400","label":"Entrepreneurship (BCom)","slug":"entrepreneurship"},{"key":"1403","label":"Environmental Engineering","slug":"environmental-engineering"},{"key":"1406","label":"Environmental Science","slug":"environmental-science"},{"key":"1409","label":"Environmental and Climate Change Studies","slug":"environmental-studies"},{"key":"1412","label":"European and Russian Studies","slug":"european-and-russian-studies"},{"key":"1415","label":"Film Studies","slug":"film-studies"},{"key":"1418","label":"Finance","slug":"finance"},{"key":"1424","label":"French","slug":"french"},{"key":"1427","label":"Geography (BA)","slug":"geography-ba"},{"key":"1430","label":"Physical Geography","slug":"physical-geography"},{"key":"1433","label":"Geomatics (BA)","slug":"geomatics"},{"key":"1439","label":"Greek and Roman Studies","slug":"greek-and-roman-studies"},{"key":"1442","label":"History","slug":"history"},{"key":"1445","label":"History and Theory of Architecture","slug":"history-and-theory-of-architecture"},{"key":"1448","label":"Human Rights and Social Justice (BA)","slug":"human-rights-ba"},{"key":"1455","label":"Information Systems","slug":"information-systems"},{"key":"1462","label":"Interactive Multimedia and Design (IMD)","slug":"interactive-multimedia-and-design-imd"},{"key":"1465","label":"International Business (BCom)","slug":"international-business-bcomm"},{"key":"1479","label":"Law (BA)","slug":"law-ba"},{"key":"1482","label":"Linguistics (BA)","slug":"linguistics"},{"key":"1485","label":"Management","slug":"management"},{"key":"1488","label":"Management and Business Systems","slug":"management-and-business-systems"},{"key":"1491","label":"Marketing","slug":"marketing"},{"key":"1495","label":"Mathematics","slug":"mathematics-3"},{"key":"1499","label":"Mechanical Engineering","slug":"mechanical-engineering"},{"key":"1505","label":"Music (BA)","slug":"music-ba"},{"key":"1511","label":"Neuroscience and Mental Health","slug":"neuroscience-and-mental-health"},{"key":"1514","label":"Philosophy","slug":"philosophy"},{"key":"1522","label":"Physics","slug":"physics"},{"key":"1526","label":"Political Science","slug":"political-science"},{"key":"1529","label":"Psychology (BA)","slug":"psychology-ba"},{"key":"1532","label":"Psychology (BSc)","slug":"psychology-bsc"},{"key":"1539","label":"Religion","slug":"religion"},{"key":"1548","label":"Sociology","slug":"sociology"},{"key":"1551","label":"Software Engineering (BEng)","slug":"software-engineering-beng"},{"key":"1554","label":"Software Engineering (Computer Science)","slug":"software-engineering-computer-science"},{"key":"1557","label":"Statistics","slug":"statistics"},{"key":"1566","label":"Supply Chain Management","slug":"supply-chain-management"},{"key":"1572","label":"Undeclared","slug":"undeclared"},{"key":"1575","label":"Women’s and Gender Studies","slug":"womens-and-gender-studies"},{"key":"1587","label":"Network Technology (NET)","slug":"network-technology-net"},{"key":"2490","label":"Actuarial Science","slug":"actuarial-science"},{"key":"2494","label":"Geomatics (BSc)","slug":"geomatics-bsc"},{"key":"3717","label":"Health Sciences (BHSc)","slug":"health-sciences"},{"key":"3823","label":"Biomedical Sciences","slug":"biomedical-sciences"},{"key":"3828","label":"Global Health","slug":"global-health"},{"key":"3833","label":"Environment and Health","slug":"environment-health"},{"key":"3838","label":"Health Throughout the Lifespan","slug":"health-throughout-lifespan"},{"key":"3843","label":"Disability and Chronic Illness","slug":"disability-chronic-illness"},{"key":"5914","label":"Journalism and Humanities (BJHum)","slug":"journalism-humanities"},{"key":"6030","label":"Global and International Studies (BGInS)","slug":"global-international-studies"},{"key":"6033","label":"Global and Transnational History","slug":"global-transnational-history"},{"key":"6034","label":"Africa and Globalization","slug":"africa-globalization"},{"key":"6035","label":"Europe and Russia in the World","slug":"europe-russia-world"},{"key":"6036","label":"Global Development","slug":"global-development"},{"key":"6037","label":"Global Law and Social Justice","slug":"global-law-social-justice"},{"key":"6039","label":"Global Politics","slug":"global-politics"},{"key":"6040","label":"Globalization and the Environment","slug":"globalization-environment"},{"key":"6041","label":"Globalization, Culture, and Power","slug":"globalization-culture-power"},{"key":"6042","label":"International Economic Policy","slug":"international-economic-policy"},{"key":"9975","label":"Information Resource Management (IRM)","slug":"information-resource-management-irm"},{"key":"10378","label":"Communication and Media Studies (BCoMS)","slug":"communication-media-studies"},{"key":"10381","label":"Global Media and Communication","slug":"global-media-and-communication"},{"key":"13070","label":"Indigenous Studies","slug":"indigenous-studies"},{"key":"13082","label":"Global Inequalities and Social Change","slug":"global-inequalities-social-change"},{"key":"15834","label":"Global Genders and Sexualities","slug":"global-genders-sexualities"},{"key":"15894","label":"Media Production and Design (BMPD)","slug":"media-production-design"},{"key":"18947","label":"Global Religions: Identity and Community","slug":"global-religions-identity-and-community"},{"key":"20442","label":"Linguistics (BSc)","slug":"linguistics-bsc"},{"key":"29454","label":"Artificial Intelligence and Machine Learning","slug":"ai-and-machine-learning"},{"key":"32834","label":"Business Analytics","slug":"business-analytics"},{"key":"36377","label":"Nursing (BScN) with RN Prescribing","slug":"nursing"},{"key":"46026","label":"Cybersecurity (BCyber)","slug":"bachelor-of-cybersecurity"},{"key":"46049","label":"Accounting (BAcc)","slug":"bachelor-of-accounting"},{"key":"46143","label":"Data Science (BDS)","slug":"data-science"},{"key":"46160","label":"General Studies (Online)","slug":"general-studies-online"},{"key":"46166","label":"Mechatronics Engineering","slug":"mechatronics-engineering"},{"key":"51482","label":"Psycholinguistics and Communication Differences","slug":"psycholinguistics-and-communication-differences"},{"key":"51490","label":"Earth Sciences in Vertebrate Paleontology and Paleoecology","slug":"earth-sciences-in-vertebrate-paleontology-and-paleoecology"},{"key":"52004","label":"User Experience and User Interfaces (UX/UI)","slug":"user-experience-and-user-interfaces-ux-ui"},{"key":"52123","label":"Humanities and Biology","slug":"humanities-and-biology"},{"key":"55743","label":"Sustainable Electrical Power Engineering","slug":"sustainable-electrical-power-engineering"},{"key":"55746","label":"Sustainable Energy Engineering","slug":"sustainable-energy-engineering"},{"key":"55778","label":"Systems Security Engineering","slug":"systems-security-engineering"},{"key":"55786","label":"Entrepreneurship (BEnt)","slug":"bachelor-of-entrepreneurship"},{"key":"55908","label":"Gateway (Life Sciences or Physical Sciences)","slug":"gateway-life-sciences-or-physical-sciences"}]$cj$::jsonb,
  $cb$[
    {"key":"1255","label":"United States High School","url":"https://admissions.carleton.ca/applicant-type/united-states-high-school-students/","cookie":"apply_type=1255; apply_program={program}"},
    {"key":"1257","label":"International Baccalaureate","url":"https://admissions.carleton.ca/applicant-type/international-baccalaureate-students/","cookie":"apply_type=1257; apply_program={program}"},
    {"key":"25317","label":"International Post-Secondary","url":"https://admissions.carleton.ca/applicant-type/international-post-secondary/","cookie":"apply_type=25317; apply_program={program}"},
    {"key":"1256-caribbean-cape","label":"International High School: Caribbean – CAPE","url":"https://admissions.carleton.ca/applicant-type/international-applicants/","cookie":"apply_type=1256; apply_program={program}; apply_type_intl=Caribbean%20%E2%80%93%20CAPE"},
    {"key":"1256-chinese","label":"International High School: Chinese High School","url":"https://admissions.carleton.ca/applicant-type/international-applicants/","cookie":"apply_type=1256; apply_program={program}; apply_type_intl=Chinese%20High%20School"},
    {"key":"1256-french-bacc","label":"International High School: French Baccalaureate","url":"https://admissions.carleton.ca/applicant-type/international-applicants/","cookie":"apply_type=1256; apply_program={program}; apply_type_intl=French%20Baccalaureate"},
    {"key":"1256-indian","label":"International High School: Indian High School","url":"https://admissions.carleton.ca/applicant-type/international-applicants/","cookie":"apply_type=1256; apply_program={program}; apply_type_intl=Indian%20High%20School"},
    {"key":"1256-ib","label":"International High School: International Baccalaureate","url":"https://admissions.carleton.ca/applicant-type/international-applicants/","cookie":"apply_type=1256; apply_program={program}; apply_type_intl=International%20Baccalaureate"},
    {"key":"1256-uk-a-levels","label":"International High School: UK/British System A Levels","url":"https://admissions.carleton.ca/applicant-type/international-applicants/","cookie":"apply_type=1256; apply_program={program}; apply_type_intl=UK%2FBritish%20System%20A%20Levels"},
    {"key":"1256-us-hs","label":"International High School: United States High School","url":"https://admissions.carleton.ca/applicant-type/international-applicants/","cookie":"apply_type=1256; apply_program={program}; apply_type_intl=United%20States%20High%20School"},
    {"key":"1256-waec","label":"International High School: West Africa – WAEC","url":"https://admissions.carleton.ca/applicant-type/international-applicants/","cookie":"apply_type=1256; apply_program={program}; apply_type_intl=West%20Africa%20%E2%80%93%20WAEC"},
    {"key":"1256-other","label":"International High School: Other national curriculum","url":"https://admissions.carleton.ca/applicant-type/international-applicants/","cookie":"apply_type=1256; apply_program={program}; apply_type_intl=Other%20national%20curriculum"}
  ]$cb$::jsonb,
  'https://admissions.carleton.ca/wp-json/wp/v2/adm-programs',
  'CF-247 s1678 (COORD-20261206-216): Carleton program requirements by applicant type, read by GET with the form''s cookies (BUILD-20261206-0927)', 'migration');
