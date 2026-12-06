-- CF-247 s1752 executed cases. Runs only inside a rolled-back rehearsal after 20261213150100. Every batch, row and receipt rolls back.
create temp table s1752_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare r jsonb; ok boolean; g bigint; p uuid; c1 int; c2 int; a jsonb := '{}'::jsonb; b jsonb := '{}'::jsonb; q jsonb := '{}'::jsonb;
begin
  -- 1. the block reader on the printed wordings
  select bool_and(case n
      when 0 then x->>'complete' = 'true' and (x->>'overall')::numeric = 7 and (x->>'writing')::numeric = 6.5 and (x->>'lowest')::numeric = 6.5
      when 1 then x->>'complete' = 'true' and (x->>'overall')::numeric = 6 and (x->>'lowest')::numeric = 6
      when 2 then x->>'complete' = 'true' and (x->>'lowest')::numeric = 6.5 and (x->>'overall')::numeric = 7
      when 3 then x->>'complete' = 'false' and x->>'reason' = 'IELTS_BLOCK_INCOMPLETE'
      when 4 then x is null
      when 5 then x->>'complete' = 'true' and (x->>'overall')::numeric = 6.5 and (x->>'reading')::numeric = 6 and (x->>'writing')::numeric = 6
      when 6 then x->>'complete' = 'true' and (x->>'lowest')::numeric = 6 end), jsonb_agg(jsonb_build_object('n', n, 'r', x) order by n) into ok, r
  from (select n, security.ielts_named_block_v1(c) x from (values
    (0, 'IELTS Academic with a minimum overall score of 7.0 and a minimum score of 7.0 in each of the three components of listening, reading and speaking, and a minimum score of 6.5 in the writing component. This includes IELTS One Skill Retake (OSR).'),
    (1, E'IELTS Academic Overall band minimum score of 6.0 (no individual band less than 6.0);\nSuccessfully completed'),
    (2, 'IELTS Academic: overall score of 7.0 with Listening 6.5, Reading 7.0, Writing 7.0, Speaking 7.0'),
    (3, 'IELTS Academic: overall score of 6.5 with Listening 6.0, Reading 6.0'),
    (4, 'Find an IELTS test centre near you'),
    (5, E'IELTS Overall 6.5\nIELTS Reading 6\nIELTS Listening 6\nIELTS Speaking 6\nIELTS Writing 6\nEquivalent English qualifications'),
    (6, 'IELTS 6.5 overall (6.0 in each band). TOEFL iBT 79')) v(n, c)) y;
  insert into s1752_t values (1, 'the named block: complete wordings read, a partly named block held, no default copied', ok, r);
  -- 2. ENG-110: Adelaide's nine retained pages (example 115658B, 0be2b651)
  select count(*) filter (where (x->>'complete') = 'true' and (x->>'overall')::numeric = 6.5 and (x->>'lowest')::numeric = 6), count(*), jsonb_agg(x->'quote') filter (where x is not null)
    into c1, c2, r from (select security.ielts_named_block_v1(t.output->>'text') x from pipeline.reader_job_item_results t
                        where t.evidence_id = '0be2b651-99f2-457a-a58b-48e4a3c9c0d9' and t.route = 'page_text_v1' and t.status = 'ok' order by t.recorded_at desc limit 1) z;
  insert into s1752_t values (2, 'ENG-110 Adelaide 115658B: Overall 6.5 and four components of 6, complete', c1 = 1, jsonb_build_object('quotes', r));
  -- 3. census per university (COORD-324) and the row check again
  for g, p in select b.gap_id, b.provider_id from pipeline.mapping_builds b where b.gap_id in (2036, 2038, 2040, 2041, 2042, 2043, 2044) order by b.gap_id loop
    a := a || jsonb_build_object(g::text, security.mapping_build_census_v1(g));
    begin
      q := q || jsonb_build_object(g::text, (select jsonb_build_object('status', x->>'status', 'reason', x->>'reason',
              'english', (x#>'{row_checks,english}') - 'census', 'fees', (x#>'{row_checks,fees}') - 'census', 'intakes', (x#>'{row_checks,intakes}') - 'census')
            from (select security.mapping_build_qualify_v1(g) x) y));
    exception when others then q := q || jsonb_build_object(g::text, jsonb_build_object('error', left(sqlerrm, 200)));
    end;
  end loop;
  insert into s1752_t values (3, 'census of the seven drafts', jsonb_typeof(a) = 'object' and (select count(*) from jsonb_object_keys(a)) = 7, a);
  insert into s1752_t values (4, 'row checks again (stored answers had no census)', (select count(*) from jsonb_object_keys(q)) = 7, q);
  insert into s1752_t values (5, 'md5', true, jsonb_build_object('block', md5(pg_get_functiondef('security.ielts_named_block_v1(text)'::regprocedure)),
     'english', md5(pg_get_functiondef('security.d74_english_proofs_v1(uuid,uuid,integer)'::regprocedure)),
     'qualify', md5(pg_get_functiondef('security.mapping_build_qualify_v1(bigint)'::regprocedure)),
     'census', md5(pg_get_functiondef('security.mapping_build_census_v1(bigint)'::regprocedure)),
     'module_census', md5(pg_get_functiondef('security.mapping_build_module_census_v1(uuid,uuid,integer,text)'::regprocedure))));
end $t$;
