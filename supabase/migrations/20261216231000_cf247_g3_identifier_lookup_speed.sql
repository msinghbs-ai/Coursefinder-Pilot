-- Consumer API change approved: Platform Admin, 9 Dec 2026 19:47 AEDT (chat), speed-only, same inputs and results, why: validator read-backs time out; completion approved by the Platform Admin 13 Dec 2026 (APPROVAL 1, relayed in the S1-Build chat 13:47 AEDT)
-- 13 Dec 2026 reconcile (S1-Build): migration slot 20261214050000 renumbered 20261216231000 (above live head 20261216230000); both live bodies re-read 13 Dec 13:5x AEDT and still
--   190f74ae / f667a4ea (the md5 check below is unchanged). The same three exact-once edits; nothing else. The C23 read-backs (security.fee_readback_v2,
--   security.intake_readback_v1, through website_v3_course and zoho_v3_course) reach this lookup about three times per admitted row.
-- CF-247 v7.2 G3 approved speed change (9 Dec 2026; relayed by COORD 19:50 AEDT; branch coord/g3-identifier-lookup-speed).
-- public.website_v2_course(text) and public.website_v2_course(text,text) found a course with one query:
--   where lower(course_stable_key)=x or lower(course_code)=x or course_id in (select ... from catalogue.course_identifiers where scheme='studysearch' ...)
-- The OR with a sub-select cannot use the existing indexes, so every call scanned search.course_documents (about 0.5 s; the one-argument form does it
-- twice, for its match count and its choice, and the two-argument form a third time). The website, Zoho v2 and v3 course reads and the validator's
-- fee and intake read-backs all reach it; the validator-batch firing of 9 Dec 07:22 UTC hit the statement timeout inside it.
-- Now the same match is a union of three indexed lookups (search.course_documents_stable_key_lower_idx, course_documents_course_code_lower_idx and
-- catalogue.idx_course_identifiers_studysearch, all already live). Nothing else changes: the same signatures, return shapes, errors (INVALID_INPUT,
-- NOT_FOUND), match count (other_matches), choice and order (stable key match first, then the stable key). search.course_documents.course_id is its
-- primary key, so the union of course ids is exactly the set of rows the OR matched.
-- Proof, read-only on live, 9 Dec 2026: 200 identifiers (40 stable keys, 40 course codes, 40 StudySearch identifiers, 40 CRICOS codes, 20 course
-- codes in lower case with spaces, 10 stable keys in upper case, 10 absent), old and new expressions side by side: identical in all four batches of 50
-- (match count and chosen course; digests db30e151, 473a6d56, 5371e941, a8a72ed5; 265 matches, 160 found). Time: old 229.9 s for the 200 (about
-- 1.15 s an identifier, count and choice); new 1.6 s for the 200 (about 8 ms).
-- The edge functions are unchanged (tests/uat/consumer-api-baseline.json keeps their hashes; its note records this change). The consumer API
-- baseline is re-taken at the end of this migration (security.consumer_api_rebaseline_v1, which runs only as postgres, that is, in a migration).
-- Guards: both live bodies are md5-checked first. G1: no job. G2: no operational value. No spend. No catalogue value. Nothing dropped or deleted.
-- live md5 before (read 9 Dec 2026 19:55 AEDT): public.website_v2_course(text) prosrc 190f74ae6f0cb458f67af42b1a0080bb;
--   public.website_v2_course(text,text) prosrc f667a4ea0eec2f10bc24adff0cbd879c. After: 179346ca9ecbb5c42249e120d734f896 and c275629074420567f60ea4bf8f46ece0
--   (checked at the end). As in s1834, each body is edited in place (pg_get_functiondef, an exact-once replace, execute): only the lookup changes.
-- api.zoho_course_lookup_v1(text) is not changed: its own lookup has no sub-select and already uses the two indexes (about 2 ms, measured 9 Dec);
--   public.zoho_v2_course reaches the slow lookup only through public.website_v2_course, which this change speeds up.
-- Replaces: public.website_v2_course(text), public.website_v2_course(text,text) (identifier lookup only)
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

do $do$
declare
  e record; v_def text; v_old text; v_new text;
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.website_v2_course(text)'::regprocedure) <> '190f74ae6f0cb458f67af42b1a0080bb' then
    raise exception 'G3 speed change: public.website_v2_course(text) is not the expected live body';
  end if;
  if (select md5(prosrc) from pg_proc where oid = 'public.website_v2_course(text,text)'::regprocedure) <> 'f667a4ea0eec2f10bc24adff0cbd879c' then
    raise exception 'G3 speed change: public.website_v2_course(text,text) is not the expected live body';
  end if;
  -- the edits of each function are applied to its text, then the function is replaced once; the two-argument body is stored with CRLF line ends
  for e in select * from (values
    (1, 'public.website_v2_course(text)', false, $o$  select count(*) into v_matches from search.course_documents d where lower(d.course_stable_key)=lower(btrim(p_identifier)) or lower(d.course_code)=lower(btrim(p_identifier))
    or d.course_id in (select i.course_id from catalogue.course_identifiers i where i.scheme = 'studysearch' and upper(i.identifier) = upper(btrim(p_identifier)));$o$, $n$  -- G3 approved speed change (Platform Admin, 9 Dec 2026 19:47 AEDT): the same match as before (stable key, course code or StudySearch identifier),
  -- as a union of three indexed lookups instead of one OR with a sub-select (a full scan of search.course_documents)
  select count(*) into v_matches from (
    select d.course_id from search.course_documents d where lower(d.course_stable_key)=lower(btrim(p_identifier))
    union select d.course_id from search.course_documents d where lower(d.course_code)=lower(btrim(p_identifier))
    union select i.course_id from catalogue.course_identifiers i join search.course_documents d on d.course_id = i.course_id
     where i.scheme = 'studysearch' and upper(i.identifier) = upper(btrim(p_identifier))) m;$n$),
    (2, 'public.website_v2_course(text)', false, $o$   where lower(d.course_stable_key)=lower(btrim(p_identifier)) or lower(d.course_code)=lower(btrim(p_identifier))
      or d.course_id in (select i.course_id from catalogue.course_identifiers i where i.scheme = 'studysearch' and upper(i.identifier) = upper(btrim(p_identifier)))
   order by (lower(d.course_stable_key)=lower(btrim(p_identifier))) desc, d.course_stable_key limit 1;$o$, $n$   where d.course_id in (
    select d.course_id from search.course_documents d where lower(d.course_stable_key)=lower(btrim(p_identifier))
    union select d.course_id from search.course_documents d where lower(d.course_code)=lower(btrim(p_identifier))
    union select i.course_id from catalogue.course_identifiers i join search.course_documents d on d.course_id = i.course_id
     where i.scheme = 'studysearch' and upper(i.identifier) = upper(btrim(p_identifier)))
   order by (lower(d.course_stable_key)=lower(btrim(p_identifier))) desc, d.course_stable_key limit 1;$n$),
    (3, 'public.website_v2_course(text,text)', true, $o$   where lower(d.course_stable_key) = lower(btrim(p_identifier)) or lower(d.course_code) = lower(btrim(p_identifier))
      or d.course_id in (select i.course_id from catalogue.course_identifiers i where i.scheme = 'studysearch' and upper(i.identifier) = upper(btrim(p_identifier)))
   order by$o$, $n$   -- G3 approved speed change (Platform Admin, 9 Dec 2026 19:47 AEDT): the same match, as a union of three indexed lookups
   where d.course_id in (
    select d.course_id from search.course_documents d where lower(d.course_stable_key)=lower(btrim(p_identifier))
    union select d.course_id from search.course_documents d where lower(d.course_code)=lower(btrim(p_identifier))
    union select i.course_id from catalogue.course_identifiers i join search.course_documents d on d.course_id = i.course_id
     where i.scheme = 'studysearch' and upper(i.identifier) = upper(btrim(p_identifier)))
   order by$n$)
  ) x(n, sig, crlf, old_text, new_text) order by n
  loop
    if e.n in (1, 3) then v_def := pg_get_functiondef(e.sig::regprocedure); end if;
    v_old := case when e.crlf then replace(e.old_text, chr(10), chr(13) || chr(10)) else e.old_text end;
    v_new := case when e.crlf then replace(e.new_text, chr(10), chr(13) || chr(10)) else e.new_text end;
    if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then
      raise exception 'G3 speed change: edit % of % is not found exactly once', e.n, e.sig;
    end if;
    v_def := replace(v_def, v_old, v_new);
    if e.n in (2, 3) then execute v_def; end if;
  end loop;
  if (select md5(prosrc) from pg_proc where oid = 'public.website_v2_course(text)'::regprocedure) <> '179346ca9ecbb5c42249e120d734f896'
     or (select md5(prosrc) from pg_proc where oid = 'public.website_v2_course(text,text)'::regprocedure) <> 'c275629074420567f60ea4bf8f46ece0' then
    raise exception 'G3 speed change: a new body is not the expected one';
  end if;
end
$do$;

select security.consumer_api_rebaseline_v1('Platform Admin 9 Dec 2026 19:47 AEDT (chat, relayed by COORD): speed-only change to the identifier lookup of public.website_v2_course(text) and (text,text); same inputs, results, shapes and errors; why: validator read-backs time out');
