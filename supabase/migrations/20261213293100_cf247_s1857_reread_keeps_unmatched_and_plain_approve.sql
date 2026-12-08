-- CF-247 s1857 (S1-Build, 8 Dec 2026; S1ENG-20261208-057 E8; COORD-20261208-481 "E8: BOTH"): a re-read never loses an earlier reading's
--   qualification, and a plain Approve never empties a country the new reading leaves out.
--   Found (S1BUILD-042): CDU's four clean 24 Nov proposals (Punjab & Haryana 75, Other State Boards 65, NEB Year 12 GPA 2.6, Nepal HSC
--   pre-2018 65%) were superseded on 7 Dec by security.entry_matrix_reread_keep_v1 because the new reading "gives this country again", although it
--   gave them as one joined row each that the AER decision adapter then held. They were proposals, never active.
--   (a) security.entry_matrix_reread_keep_v1 (prosrc md5 f2e635dc0265541515e6352ad56a69bd): an earlier proposal is superseded only when the
--       new reading carries the same qualification for that country (the same row identity, or the same qualification name with letters and
--       digits only, case ignored). Otherwise it is kept on the new reading's item as an earlier reading's row: provenance
--       reread_missing_country (so the gate, the completeness count and the adapter treat it as today's kept rows) and reread_kept_unmatched.
--   (b) security.entry_matrix_review_apply_v1 (prosrc md5 d3f7b6e18a3281c87649e6d73c72c384): a plain Approve supersedes an active row of the
--       source only in a country the approved reading carries. A country the reading leaves out keeps its active rows (as Approve except's
--       retained_not_in_read).
-- Replaces: security.entry_matrix_reread_keep_v1 and security.entry_matrix_review_apply_v1 as live on 8 Dec 2026 (the supersede conditions).
-- Retires: nothing.
-- G1: no job. G2: no new value. G3: no consumer object. Nothing dropped or deleted; no row is changed by the migration. No spend.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $e$
declare v_def text; e record;
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.entry_matrix_reread_keep_v1(uuid,boolean)'::regprocedure) <> 'f2e635dc0265541515e6352ad56a69bd' then
    raise exception 's1857 pre-check: security.entry_matrix_reread_keep_v1 is not the body this change was written for';
  end if;
  if (select md5(prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'security' and p.proname = 'entry_matrix_review_apply_v1') <> 'd3f7b6e18a3281c87649e6d73c72c384' then
    raise exception 's1857 pre-check: security.entry_matrix_review_apply_v1 is not the body this change was written for';
  end if;

  -- (a)
  v_def := pg_get_functiondef('security.entry_matrix_reread_keep_v1(uuid,boolean)'::regprocedure);
  for e in select * from (values
    (1, $a$                     and n.country_code = o.country_code);$a$,
        $a$                     and n.country_code = o.country_code
                     -- s1857 (E8): the same qualification, not only the same country
                     and (n.row_hash = o.row_hash
                          or lower(regexp_replace(coalesce(n.qualification_name, ''), '[^[:alnum:]]', '', 'g'))
                             = lower(regexp_replace(coalesce(o.qualification_name, ''), '[^[:alnum:]]', '', 'g'))));$a$),
    (2, $a$    update catalogue.provider_entry_matrix o set status = 'proposed', status_reason = 'kept: the re-read gave no row for this country (reread_missing_country)',
           provenance = (o.provenance - 'reread_pending') || jsonb_build_object('reread_missing_country', true, 'kept_at', now()), updated_at = now()$a$,
        $a$    -- s1857 (E8): kept when the re-read gives no row for its country, or none for its qualification (reread_kept_unmatched)
    update catalogue.provider_entry_matrix o set status = 'proposed',
           status_reason = case when exists (select 1 from catalogue.provider_entry_matrix n where n.run_id = p_run and n.status = 'proposed'
                                               and not (coalesce(n.provenance, '{}'::jsonb) ? 'reread_pending') and n.country_code = o.country_code)
                                then 'kept: the re-read gave no row for this qualification (reread_kept_unmatched)'
                                else 'kept: the re-read gave no row for this country (reread_missing_country)' end,
           provenance = (o.provenance - 'reread_pending') || jsonb_build_object('reread_missing_country', true, 'kept_at', now(),
             'reread_kept_unmatched', exists (select 1 from catalogue.provider_entry_matrix n where n.run_id = p_run and n.status = 'proposed'
                                                and not (coalesce(n.provenance, '{}'::jsonb) ? 'reread_pending') and n.country_code = o.country_code)),
           updated_at = now()$a$)
  ) x(n, a, b) order by n loop
    if (length(v_def) - length(replace(v_def, e.a, ''))) / length(e.a) <> 1 then raise exception 's1857: keep anchor % not found exactly once', e.n; end if;
    v_def := replace(v_def, e.a, e.b);
  end loop;
  execute v_def;

  -- (b)
  select pg_get_functiondef(p.oid) into v_def from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'security' and p.proname = 'entry_matrix_review_apply_v1';
  for e in select * from (values
    (1, $a$    update catalogue.provider_entry_matrix m set status = 'superseded', status_reason = 'replaced by run ' || r.id, updated_at = now()
     where m.provider_id = r.provider_id and m.source_id = r.source_id and m.status = 'active' and (m.run_id is distinct from r.id or coalesce(m.provenance ? 'reread_earlier', false));$a$,
        $a$    update catalogue.provider_entry_matrix m set status = 'superseded', status_reason = 'replaced by run ' || r.id, updated_at = now()
     where m.provider_id = r.provider_id and m.source_id = r.source_id and m.status = 'active' and (m.run_id is distinct from r.id or coalesce(m.provenance ? 'reread_earlier', false))
       -- s1857 (E8): only in a country the approved reading carries; a country it leaves out keeps its active rows
       and exists (select 1 from catalogue.provider_entry_matrix p where p.run_id = r.id and p.status = 'proposed'
                     and not coalesce(p.provenance ? 'reread_missing_country', false) and p.country_code = m.country_code);$a$)
  ) x(n, a, b) order by n loop
    if (length(v_def) - length(replace(v_def, e.a, ''))) / length(e.a) <> 1 then raise exception 's1857: apply anchor % not found exactly once', e.n; end if;
    v_def := replace(v_def, e.a, e.b);
  end loop;
  execute v_def;
end $e$;

-- read back
do $rb$ begin
  if position('reread_kept_unmatched' in pg_get_functiondef('security.entry_matrix_reread_keep_v1(uuid,boolean)'::regprocedure)) = 0 then
    raise exception 's1857 read-back: keep_v1 does not keep unmatched proposals';
  end if;
  if not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'security' and p.proname = 'entry_matrix_review_apply_v1'
                  and p.prosrc like '%s1857 (E8): only in a country the approved reading carries%') then
    raise exception 's1857 read-back: a plain Approve still supersedes countries the reading leaves out';
  end if;
end $rb$;
