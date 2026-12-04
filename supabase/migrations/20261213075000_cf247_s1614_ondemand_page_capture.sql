-- CF-247 s1614 (S2-Build, 4 Dec 2026; Platform Admin 19:40 queue (3), COORD-20261204-080 (5a)): a one-page capture that keeps the query string.
--   The discovery crawl keeps only the path of its root (security.ondemand_discovery_crawl_v1), and a Firecrawl crawl stored UWA's fee list
--   (https://www.fees.uwa.edu.au/Browse/BrowseCourses) without the query that selects the list. The list pages differ only by their query string.
--   (a) security.ondemand_page_capture_v1(provider, url, reason, via, read) captures exactly one address on the provider's own site or a subdomain,
--       with its query string kept (only a #fragment is dropped). English only (D41; COORD-20261204-087 and 088): an address with a language query
--       parameter (language=, lang=, hl=, locale=) or a language path segment (the first segment, or a segment with a region such as zh-cn, whose
--       language is in ref.languages and is not English) is recorded refused (HELD:NOT_ENGLISH) before anything is reserved or fetched. It opens the on-demand request, reserves ondemand.scrape_worst_credits first
--       (page limit 1), records the capture as a pipeline.ondemand_crawls row (page_url, page_read) and dispatches the edge function ondemand-crawl
--       with action "page". read 'direct_first' (default) reads the page directly first ($0, robots.txt respected) and only then through Firecrawl;
--       read 'firecrawl' goes straight to Firecrawl (for a page the direct read cannot render). English only: the page is asked for in English and a
--       page whose <html lang> is another language is not stored (D41). A redirect to another address is not stored.
--   (b) public.svc_ondemand_crawl_page_v1 records a captured page only at the requested address (NOT_THE_REQUESTED_ADDRESS otherwise) and labels
--       how it was read (direct_read or firecrawl_scrape; crawl pages stay firecrawl_crawl). The reservation settles at the credits used (0 for a
--       direct read) through the unchanged public.svc_ondemand_crawl_finish_v1.
-- Replaces: public.svc_ondemand_crawl_page_v1 (md5 298aec62…), in place: two exact replacements, each found once.
-- Retires: nothing (the whole-site crawl stays for discovery).
--   (c) ref.languages (live-only, empty, read by nothing until now) gains the ISO 639-1 codes and the legacy codes translation widgets use (iw, jw, fil,
--       ckb, haw, hmn, ceb, yue), so the D41 check reads languages from the database, not a list in code. Existing rows are kept.
--       The table is created here if it does not exist (live it existed with no creating migration), so a production build makes it, with row
--       level security on and grants to service_role only, as live (COORD-20261204-097).
-- No cron, job or new setting (reads ondemand.crawl_on and ondemand.scrape_worst_credits). Nothing dropped or deleted. Consumer APIs untouched.

do $pre$
begin
  if md5(pg_get_functiondef('public.svc_ondemand_crawl_page_v1(text,text,text,text)'::regprocedure)) <> '298aec6244f0bfeaa31e83274cffec01' then
    raise exception 's1614 pre-check: public.svc_ondemand_crawl_page_v1'; end if;
  if to_regprocedure('security.ondemand_page_capture_v1(uuid,text,text,text,text)') is not null then raise exception 's1614 pre-check: capture function exists'; end if;
end $pre$;

alter table pipeline.ondemand_crawls add column if not exists page_url text;
alter table pipeline.ondemand_crawls add column if not exists page_read text check (page_read in ('direct_first', 'firecrawl'));
comment on column pipeline.ondemand_crawls.page_url is 'CF-247 s1614: the one address a page capture reads, query string kept (null for a crawl)';
comment on column pipeline.ondemand_crawls.page_read is 'CF-247 s1614: how a page capture reads: direct_first ($0 direct read, then Firecrawl) or firecrawl (null for a crawl)';

create table if not exists ref.languages (code text primary key, name text not null, status text not null default 'active');  -- the live table had no creating migration (D43, PA-029)
alter table ref.languages enable row level security;  -- production parity (COORD-20261204-097): live has RLS on and no policies
revoke all on table ref.languages from public, anon, authenticated;  -- live grants: postgres and service_role only
grant all on table ref.languages to service_role;
insert into ref.languages (code, name) values
  ('aa', 'Afar'),
  ('ab', 'Abkhazian'),
  ('ae', 'Avestan'),
  ('af', 'Afrikaans'),
  ('ak', 'Akan'),
  ('am', 'Amharic'),
  ('an', 'Aragonese'),
  ('ar', 'Arabic'),
  ('as', 'Assamese'),
  ('av', 'Avaric'),
  ('ay', 'Aymara'),
  ('az', 'Azerbaijani'),
  ('ba', 'Bashkir'),
  ('be', 'Belarusian'),
  ('bg', 'Bulgarian'),
  ('bi', 'Bislama'),
  ('bm', 'Bambara'),
  ('bn', 'Bengali'),
  ('bo', 'Tibetan'),
  ('br', 'Breton'),
  ('bs', 'Bosnian'),
  ('ca', 'Catalan'),
  ('ce', 'Chechen'),
  ('ch', 'Chamorro'),
  ('co', 'Corsican'),
  ('cr', 'Cree'),
  ('cs', 'Czech'),
  ('cu', 'Church Slavic'),
  ('cv', 'Chuvash'),
  ('cy', 'Welsh'),
  ('da', 'Danish'),
  ('de', 'German'),
  ('dv', 'Divehi'),
  ('dz', 'Dzongkha'),
  ('ee', 'Ewe'),
  ('el', 'Greek'),
  ('en', 'English'),
  ('eo', 'Esperanto'),
  ('es', 'Spanish'),
  ('et', 'Estonian'),
  ('eu', 'Basque'),
  ('fa', 'Persian'),
  ('ff', 'Fulah'),
  ('fi', 'Finnish'),
  ('fj', 'Fijian'),
  ('fo', 'Faroese'),
  ('fr', 'French'),
  ('fy', 'Western Frisian'),
  ('ga', 'Irish'),
  ('gd', 'Scottish Gaelic'),
  ('gl', 'Galician'),
  ('gn', 'Guarani'),
  ('gu', 'Gujarati'),
  ('gv', 'Manx'),
  ('ha', 'Hausa'),
  ('he', 'Hebrew'),
  ('hi', 'Hindi'),
  ('ho', 'Hiri Motu'),
  ('hr', 'Croatian'),
  ('ht', 'Haitian Creole'),
  ('hu', 'Hungarian'),
  ('hy', 'Armenian'),
  ('hz', 'Herero'),
  ('ia', 'Interlingua'),
  ('id', 'Indonesian'),
  ('ie', 'Interlingue'),
  ('ig', 'Igbo'),
  ('ii', 'Sichuan Yi'),
  ('ik', 'Inupiaq'),
  ('io', 'Ido'),
  ('is', 'Icelandic'),
  ('it', 'Italian'),
  ('iu', 'Inuktitut'),
  ('ja', 'Japanese'),
  ('jv', 'Javanese'),
  ('ka', 'Georgian'),
  ('kg', 'Kongo'),
  ('ki', 'Kikuyu'),
  ('kj', 'Kuanyama'),
  ('kk', 'Kazakh'),
  ('kl', 'Kalaallisut'),
  ('km', 'Khmer'),
  ('kn', 'Kannada'),
  ('ko', 'Korean'),
  ('kr', 'Kanuri'),
  ('ks', 'Kashmiri'),
  ('ku', 'Kurdish'),
  ('kv', 'Komi'),
  ('kw', 'Cornish'),
  ('ky', 'Kyrgyz'),
  ('la', 'Latin'),
  ('lb', 'Luxembourgish'),
  ('lg', 'Ganda'),
  ('li', 'Limburgish'),
  ('ln', 'Lingala'),
  ('lo', 'Lao'),
  ('lt', 'Lithuanian'),
  ('lu', 'Luba-Katanga'),
  ('lv', 'Latvian'),
  ('mg', 'Malagasy'),
  ('mh', 'Marshallese'),
  ('mi', 'Maori'),
  ('mk', 'Macedonian'),
  ('ml', 'Malayalam'),
  ('mn', 'Mongolian'),
  ('mr', 'Marathi'),
  ('ms', 'Malay'),
  ('mt', 'Maltese'),
  ('my', 'Burmese'),
  ('na', 'Nauru'),
  ('nb', 'Norwegian Bokmal'),
  ('nd', 'North Ndebele'),
  ('ne', 'Nepali'),
  ('ng', 'Ndonga'),
  ('nl', 'Dutch'),
  ('nn', 'Norwegian Nynorsk'),
  ('no', 'Norwegian'),
  ('nr', 'South Ndebele'),
  ('nv', 'Navajo'),
  ('ny', 'Chichewa'),
  ('oc', 'Occitan'),
  ('oj', 'Ojibwa'),
  ('om', 'Oromo'),
  ('or', 'Odia'),
  ('os', 'Ossetian'),
  ('pa', 'Punjabi'),
  ('pi', 'Pali'),
  ('pl', 'Polish'),
  ('ps', 'Pashto'),
  ('pt', 'Portuguese'),
  ('qu', 'Quechua'),
  ('rm', 'Romansh'),
  ('rn', 'Kirundi'),
  ('ro', 'Romanian'),
  ('ru', 'Russian'),
  ('rw', 'Kinyarwanda'),
  ('sa', 'Sanskrit'),
  ('sc', 'Sardinian'),
  ('sd', 'Sindhi'),
  ('se', 'Northern Sami'),
  ('sg', 'Sango'),
  ('si', 'Sinhala'),
  ('sk', 'Slovak'),
  ('sl', 'Slovenian'),
  ('sm', 'Samoan'),
  ('sn', 'Shona'),
  ('so', 'Somali'),
  ('sq', 'Albanian'),
  ('sr', 'Serbian'),
  ('ss', 'Swati'),
  ('st', 'Southern Sotho'),
  ('su', 'Sundanese'),
  ('sv', 'Swedish'),
  ('sw', 'Swahili'),
  ('ta', 'Tamil'),
  ('te', 'Telugu'),
  ('tg', 'Tajik'),
  ('th', 'Thai'),
  ('ti', 'Tigrinya'),
  ('tk', 'Turkmen'),
  ('tl', 'Tagalog'),
  ('tn', 'Tswana'),
  ('to', 'Tongan'),
  ('tr', 'Turkish'),
  ('ts', 'Tsonga'),
  ('tt', 'Tatar'),
  ('tw', 'Twi'),
  ('ty', 'Tahitian'),
  ('ug', 'Uyghur'),
  ('uk', 'Ukrainian'),
  ('ur', 'Urdu'),
  ('uz', 'Uzbek'),
  ('ve', 'Venda'),
  ('vi', 'Vietnamese'),
  ('vo', 'Volapuk'),
  ('wa', 'Walloon'),
  ('wo', 'Wolof'),
  ('xh', 'Xhosa'),
  ('yi', 'Yiddish'),
  ('yo', 'Yoruba'),
  ('za', 'Zhuang'),
  ('zh', 'Chinese'),
  ('zu', 'Zulu'),
  ('iw', 'Hebrew (legacy code)'),
  ('jw', 'Javanese (legacy code)'),
  ('fil', 'Filipino'),
  ('ckb', 'Central Kurdish'),
  ('haw', 'Hawaiian'),
  ('hmn', 'Hmong'),
  ('ceb', 'Cebuano'),
  ('yue', 'Cantonese')
on conflict (code) do nothing;
comment on table ref.languages is 'Languages by code (ISO 639-1, plus legacy translation-widget codes). CF-247 s1614: read by security.ondemand_page_capture_v1 (D41 English only).';

create or replace function security.ondemand_page_capture_v1(p_provider uuid, p_url text, p_reason text, p_via text default 'claude_session', p_read text default 'direct_first')
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare v_id uuid := gen_random_uuid(); v_req jsonb; v_res jsonb; v_why text; v_site text; v_host text; v_url text; v_limit int; v_map int;
        v_path text; v_query text; v_seg text;
        v_open_via text := case when p_via in ('claude_session', 'admin_screen', 'fi', 'aer', 'desc', 's1') then p_via else 'claude_session' end;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  if coalesce(p_read, '') not in ('direct_first', 'firecrawl') then raise exception 'INVALID_INPUT: read is direct_first or firecrawl' using errcode = '22023'; end if;
  v_url := regexp_replace(btrim(coalesce(p_url, '')), '#.*$', '');  -- only the fragment goes; the query string is the page
  if v_url !~* '^https://[^/?#@\s]+([/?][^\s]*)?$' then raise exception 'INVALID_INPUT: the address must be one https address' using errcode = '22023'; end if;
  select lower(regexp_replace(regexp_replace(coalesce(p.website, ''), '^https?://', '', 'i'), '^www\.|[/:?#].*$', '', 'g')) into v_site
    from catalogue.providers p where p.id = p_provider;
  v_host := lower(substring(v_url from '^https://([^/?#]+)'));
  if coalesce(v_site, '') = '' then raise exception 'INVALID_INPUT: the provider has no registered website' using errcode = '22023'; end if;
  if not (v_host = v_site or v_host like '%.' || v_site) then
    raise exception 'INVALID_INPUT: % is not the provider''s own site (%)', v_host, v_site using errcode = '22023';
  end if;
  v_url := 'https://' || v_host || coalesce(substring(v_url from '^https://[^/?#]+([/?].*)$'), '/');
  if length(v_url) > 1000 then raise exception 'INVALID_INPUT: the address is longer than 1,000 characters' using errcode = '22023'; end if;
  -- D41 (COORD-20261204-087, 088): English only, refused before anything is reserved or fetched, so no credit is spent
  v_path := lower(coalesce(substring(v_url from '^https://[^/?#]+(/[^?#]*)'), '/'));
  v_query := coalesce(substring(v_url from '\?(.*)$'), '');
  if v_query ~* '(^|&)(language|lang|hl|locale)=' then
    v_why := 'HELD:NOT_ENGLISH (D41): a language query parameter';
  else
    select s.seg into v_seg
      from unnest(string_to_array(btrim(v_path, '/'), '/')) with ordinality s(seg, n)
     where s.seg ~ '^[a-z]{2,3}([-_]([a-z]{2}|hans|hant|latn|cyrl|arab|[0-9]{3}))?$'
       and (s.n = 1 or s.seg ~ '[-_]')
       and split_part(replace(s.seg, '_', '-'), '-', 1) <> 'en'
       and exists (select 1 from ref.languages l where l.code = split_part(replace(s.seg, '_', '-'), '-', 1) and l.status = 'active')
     limit 1;
    if v_seg is not null then v_why := 'HELD:NOT_ENGLISH (D41): language path segment /' || v_seg || '/'; end if;
  end if;
  select x.version into v_map from pipeline.uni_adapter_mapping_versions x where x.provider_id = p_provider and x.state in ('qualified', 'active')
   order by x.version desc limit 1;
  v_limit := greatest(ceil(security.pipeline_num_v1('ondemand.scrape_worst_credits', 5))::int, 1);
  v_why := coalesce(v_why, case when security.pipeline_num_v1('ondemand.crawl_on', 0) < 1 then 'HELD:CRAWL_OFF'
                when exists (select 1 from pipeline.ondemand_crawls c where c.page_url = v_url and c.state in ('starting', 'running')) then 'a capture of this address is in progress' end);
  if v_why is null then
    v_req := security.on_demand_open_v1(v_open_via, btrim(p_reason), array[p_provider],
                                        jsonb_build_object('credit_cap', v_limit, 'crawl', v_id, 'page_capture', true, 'url', v_url), null, array['firecrawl']);
    v_res := security.spend_reserve_v1('ondemand-crawl:' || v_id::text, v_limit, 'ondemand_crawl', p_provider, v_url, (v_req->>'id')::uuid, 'ondemand-crawl:' || v_id::text);
    if not coalesce((v_res->>'reserved')::boolean, false) then v_why := 'spend ' || coalesce(v_res->>'refusal', 'refused'); perform security.on_demand_close_v1((v_req->>'id')::uuid); end if;
  end if;
  insert into pipeline.ondemand_crawls (id, provider_id, mapping_version, request_id, reservation_key, include_paths, page_limit, page_url, page_read, state, refused, reason, requested_via, finished_at)
  values (v_id, p_provider, coalesce(v_map, 0), (v_req->>'id')::uuid, 'ondemand-crawl:' || v_id::text, '{}'::text[], 1, v_url, p_read,
          case when v_why is null then 'starting' else 'refused' end, v_why, btrim(p_reason), coalesce(p_via, 'claude_session'), case when v_why is not null then now() end);
  if v_why is not null then return jsonb_build_object('crawl_id', v_id, 'state', 'refused', 'refused', v_why, 'url', v_url); end if;
  perform pipeline.svc_pilot_submit_nonce('ondemand-crawl', jsonb_build_object('action', 'page', 'crawl_id', v_id, 'provider_id', p_provider, 'url', v_url, 'read', p_read));
  return jsonb_build_object('crawl_id', v_id, 'state', 'starting', 'url', v_url, 'read', p_read, 'reserved', v_limit, 'request_id', v_req->>'id',
                            'next', 'select state, pages_stored, credits_used, refused from pipeline.ondemand_crawls where id = ''' || v_id || '''');
end $function$;

comment on function security.ondemand_page_capture_v1(uuid, text, text, text, text) is
  'CF-247 s1614: capture one address on the provider''s own site with its query string kept (page limit 1, reserved first, settled at credits used; English only)';
revoke all on function security.ondemand_page_capture_v1(uuid, text, text, text, text) from public, anon, authenticated;  -- as the two crawl starts: postgres only

do $s1614$
declare d text; o text;
begin
  d := pg_get_functiondef('public.svc_ondemand_crawl_page_v1(text,text,text,text)'::regprocedure);
  o := $o$  if r.id is null then return jsonb_build_object('ok', false, 'code', 'UNKNOWN_CRAWL'); end if;$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1614: the crawl check was not found once'; end if;
  d := replace(d, o, o || $n$
  -- s1614: a page capture records only the address it was asked for (the query string is part of the address)
  if r.page_url is not null and p_url is distinct from r.page_url then return jsonb_build_object('ok', false, 'code', 'NOT_THE_REQUESTED_ADDRESS'); end if;$n$);
  o := $o$'read_via', 'firecrawl_crawl'$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1614: the read_via label was not found once'; end if;
  d := replace(d, o, $n$'read_via', case when r.page_url is null then 'firecrawl_crawl' when p_job like '%:direct' then 'direct_read' else 'firecrawl_scrape' end$n$);
  execute d;
end $s1614$;
