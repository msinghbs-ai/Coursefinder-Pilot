-- CF-247 s2276 Page scope by configuration on the live entry PDF route (size taken by COORD-S1, release 443 section 5; author lane S1-Build-3; S1-Build numbers,
-- merges and deploys). Generic engine: no university, address, title or page is written here. Goes after s2241.
--   Most stored entry PDFs are held at a page before their tables: the reader proves every page it is given. Today's page selection is one English title written
--   in code. The pattern-based selection (C1 operation pdf_cell_grid, key all.pdf_page_scope_patterns) was built and reaches no live route.
--   (1) the rule key all.pdf_page_scope_patterns is registered, with no value: words in a page's top lines that start the pages with the tables.
--   (2) security.aer_container_submit_v1 carries each university's value in the job's settings snapshot, one job set for each rule set, as the minimum patterns.
--   The container (server.ts, entry-tables-v1) uses it only when the whole document and the titled scope are both held, reads the pages with the same proven
--   reader, and names them in the reason. With no value every read is as before. It selects pages that draw a ruled table; the aligned grid reader is unchanged.
-- Consumer API: untouched (G3). No table, job, schedule or setting. Nothing dropped or deleted. No temporary objects. No value is written.
-- Replaces: security.aer_container_submit_v1 (four places, edited in place; every other line is the live definition with s2241's two edits)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2276-pdf-page-scope-contract.spec.mjs
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.aer_container_submit_v1(uuid[],text,text)'::regprocedure) is distinct from '28df6a885d7698db95431c9365abf3f7' then
    raise exception 's2276 pre-flight: security.aer_container_submit_v1 is not the definition of s2241 this change edits'; end if;
end $pre$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('all', 'pdf_page_scope_patterns', 'PDF pages that hold the tables',
        'Regular expressions (case ignored) for words printed in the top lines of the page where the tables start. Used only when a stored PDF cannot be read whole: the reader then takes that page, if it draws a ruled table, and each next page that draws one. Set per university; with no value only the standard entry table title is known.',
        'pattern_list', null, 1, 'patterns', 'reader container entry_tables_v1 through security.aer_container_submit_v1; container operation pdf_cell_grid (s2276)', true, 641, 'CF-247 s2276 (COORD-S1 release 443 section 5)')
on conflict (field, rule_key) do nothing;

do $edit$
declare d text := pg_get_functiondef('security.aer_container_submit_v1(uuid[],text,text)'::regprocedure); a text; b text;
begin
  a := $a$select x.mp, x.gp, array_agg($a$;
  b := $b$select x.mp, x.gp, x.sp, array_agg($b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2276: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$coalesce(security.reader_rule_v1(s.pid, 'aer', 'grade_scale_patterns', null), '[]'::jsonb) gp
$a$;
  b := $b$coalesce(security.reader_rule_v1(s.pid, 'aer', 'grade_scale_patterns', null), '[]'::jsonb) gp,
                   coalesce(security.reader_rule_v1(s.pid, 'all', 'pdf_page_scope_patterns', null), '[]'::jsonb) sp  -- s2276
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2276: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$     group by x.mp, x.gp
$a$;
  b := $b$     group by x.mp, x.gp, x.sp
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2276: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$'grade_scale_patterns', g.gp);$a$;
  b := $b$'grade_scale_patterns', g.gp, 'page_scope_patterns', g.sp);$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2276: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
end $edit$;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.aer_container_submit_v1(uuid[],text,text)'::regprocedure) is distinct from 'daad39479164daa3ba70ec1cfafd6012' then
    raise exception 's2276 read-back: security.aer_container_submit_v1 is not the definition of this change'; end if;
  if not exists (select 1 from pipeline.reader_rule_keys k where k.field = 'all' and k.rule_key = 'pdf_page_scope_patterns')
     or exists (select 1 from pipeline.reader_rules r where r.field = 'all' and r.rule_key = 'pdf_page_scope_patterns') then raise exception 's2276 read-back: the key is not registered as written, or it holds a value'; end if;
end $post$;
