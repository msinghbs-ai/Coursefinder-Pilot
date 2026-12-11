-- CF-247 s1903: the international-view window becomes a mapping setting (item 6 of lane S1-Build-Admission, step 2: engine gap (a)).
-- APPROVED BY NAME, in writing, by the Platform Admin on 11 Dec 2026 (S1-Build-Admission chat): 19:28 AEDT, "build the engine role in the v7.2 flow
-- section 'Engine role: check the value, ask for proof, track what is missing' ... as global capabilities driven by configuration", and 20:18 AEDT,
-- the field check ledger to be built "first in item 6, before the view-window and year fixes". COORD-S1 (20:16) put this gap first: "the
-- international-view check reads only the first ~3,950 characters (Newcastle)".
-- Kept inside the 18:40 approval's exclusions: the check does NOT read the whole page and the fee pattern does NOT switch it off.
-- Generic engine work: no university, course, address, pattern, amount, date or period wording.
--
-- The reader (fields_v1, supabase/functions/coverage-sweep/ondemand.ts, edge and container) looked for the mapping's view marker in the first
-- 4,000 characters of the page when no fee was matched, a number written into the code. It now reads page_view.window_chars from the mapping
-- (configuration per university, set through the existing mapping route and qualified like any mapping change); a mapping without it keeps 4,000,
-- so no mapping, reading or proof changes at release. This migration teaches the mapping check the new key: a whole number from 1,000 to 16,000.
-- Measured (fields_v1 readings of the last 3 days called "not international"): the word first printed at 4,001 to 8,000 characters on 167
-- pages (Newcastle's 75 among them, markers at 3,954 to 5,599), at 8,001 to 16,000 on 31.
-- Replaces: the reader's fixed 4,000-character view window (now page_view.window_chars, default 4,000)
-- Retires: nothing
-- G1: no job. G2: the window is a mapping setting. G3: no consumer object. No AI. Nothing dropped or deleted.
-- Guard: the live check body is md5-checked first (prosrc 231cd5eef57e62062747f4b95879a6c9) and its edit is found once.

do $$
declare v_def text; v_n integer;
  a text := $a$  if p->'page_view' ? 'html_scope' and coalesce(p->'page_view'->>'html_scope', '') !~ '^([a-z][a-z0-9]*)?(\.[A-Za-z0-9_-]+)+$' then v_err := v_err || 'page_view.html_scope is "tag.class" or ".class.class"'::text; end if;
$a$;
  b text := $b$  if p->'page_view' ? 'html_scope' and coalesce(p->'page_view'->>'html_scope', '') !~ '^([a-z][a-z0-9]*)?(\.[A-Za-z0-9_-]+)+$' then v_err := v_err || 'page_view.html_scope is "tag.class" or ".class.class"'::text; end if;
  -- CF-247 s1903: the international-view window, a whole number of characters from 1,000 to 16,000 (never the whole page)
  if p->'page_view' ? 'window_chars' and not (case when jsonb_typeof(p->'page_view'->'window_chars') = 'number' and (p->'page_view'->>'window_chars') ~ '^[0-9]{1,9}$'
                                                    then (p->'page_view'->>'window_chars')::bigint between 1000 and 16000 else false end) then
    v_err := v_err || 'page_view.window_chars is a whole number of characters from 1000 to 16000'::text;
  end if;
$b$;
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.uni_adapter_mapping_check_v1(jsonb)'::regprocedure) <> '231cd5eef57e62062747f4b95879a6c9' then
    raise exception 's1903: security.uni_adapter_mapping_check_v1 is not the expected live body';
  end if;
  v_def := pg_get_functiondef('security.uni_adapter_mapping_check_v1(jsonb)'::regprocedure);
  v_n := (length(v_def) - length(replace(v_def, a, ''))) / length(a);
  if v_n <> 1 then raise exception 's1903: the edit of security.uni_adapter_mapping_check_v1 is not found exactly once (% time(s))', v_n; end if;
  execute replace(v_def, a, b);
  if position('CF-247 s1903' in (select prosrc from pg_proc where oid = 'security.uni_adapter_mapping_check_v1(jsonb)'::regprocedure)) = 0 then
    raise exception 's1903: security.uni_adapter_mapping_check_v1 did not take the edit';
  end if;
end
$$;

-- self-test: the key is accepted in range, refused out of range or as text, and a mapping without it is checked as before
do $$
declare base jsonb := '{"page_view": {"type": "none"}}'::jsonb; e0 text; e1 text; e2 text; e3 text; e4 text;
begin
  e0 := coalesce((security.uni_adapter_mapping_check_v1(base)->'errors')::text, '');
  e1 := coalesce((security.uni_adapter_mapping_check_v1(jsonb_set(base, '{page_view,window_chars}', '6000'))->'errors')::text, '');
  e2 := coalesce((security.uni_adapter_mapping_check_v1(jsonb_set(base, '{page_view,window_chars}', '500'))->'errors')::text, '');
  e3 := coalesce((security.uni_adapter_mapping_check_v1(jsonb_set(base, '{page_view,window_chars}', '"6000"'))->'errors')::text, '');
  e4 := coalesce((security.uni_adapter_mapping_check_v1(jsonb_set(base, '{page_view,window_chars}', '99999'))->'errors')::text, '');
  if position('window_chars' in e0) > 0 or position('window_chars' in e1) > 0 then raise exception 's1903 self-test: an unset or in-range window was refused (% / %)', e0, e1; end if;
  if position('window_chars' in e2) = 0 or position('window_chars' in e3) = 0 or position('window_chars' in e4) = 0 then
    raise exception 's1903 self-test: an out-of-range or text window was accepted (% / % / %)', e2, e3, e4;
  end if;
  raise notice 'CF-247 s1903 self-test passed';
end
$$;
