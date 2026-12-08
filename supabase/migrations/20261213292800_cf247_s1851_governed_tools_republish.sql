-- CF-247 s1851 (S2-Dev-B, 8 Dec 2026; FBC-20261208-051 item 4): Federation 121141C's fee was made active by security.fee_identity_reverify_v1 but did
--   not show on the website or Portal. The governed tools changed catalogue rows without asking for a republish (security.gdam_publish_v1), which the
--   writers do (security.native_fee_admit_v1). The 226 courses those tools touched today were republished by hand at 17:25 AEDT. Now each tool
--   republishes the courses it changed, in the same call (guarded edits, md5 pre-checks):
--     security.fee_identity_reverify_v1, security.course_fee_year_relabel_v1 (apply), security.course_fee_year_relabel_reverse_v1,
--     security.fee_short_course_basis_correct_v1 (apply)  -> scope fees;
--     security.official_link_admit_v1                     -> scope links.
-- Replaces: nothing.
-- Retires: nothing.
-- G1: no job. G2: no new value. G3: no consumer object (the consumer reads the republished projection, unchanged in shape). Nothing dropped or deleted.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

do $edit$
declare e record; v_def text;
begin
  for e in select * from (values
    ('security.fee_identity_reverify_v1(uuid[],text)', '5f0274c35cd45e3c3ab568e51e665195',
     $a$  return jsonb_build_object('active', v_active, 'rows', v_out);$a$,
     $a$  perform security.gdam_publish_v1((select array_agg(distinct x.course_id) from catalogue.course_fees x where x.id = any (p_fee_ids)), 'courses', 'fees');  -- s1851: republish
  return jsonb_build_object('active', v_active, 'rows', v_out);$a$),
    ('security.course_fee_year_relabel_v1(uuid[],integer,jsonb,text,text,boolean)', '14ab00cea7628be93c350a8e91365034',
     $a$  return jsonb_build_object('mode', case when p_apply then 'apply' else 'preview' end, 'requested', cardinality(p_fee_ids), 'eligible', v_n,$a$,
     $a$  if p_apply and v_n > 0 then
    perform security.gdam_publish_v1((select array_agg(distinct x.course_id) from catalogue.course_fees x where x.id = any (p_fee_ids)), 'courses', 'fees');  -- s1851: republish
  end if;
  return jsonb_build_object('mode', case when p_apply then 'apply' else 'preview' end, 'requested', cardinality(p_fee_ids), 'eligible', v_n,$a$),
    ('security.course_fee_year_relabel_reverse_v1(bigint[],text)', '43f53f953dc1f78dfc17dcb5444e03b1',
     $a$  return jsonb_build_object('reversed', v_n, 'skipped', v_skip);$a$,
     $a$  if v_n > 0 then
    perform security.gdam_publish_v1((select array_agg(distinct x.course_id) from pipeline.course_fee_year_relabels x where x.id = any (p_relabel_ids)), 'courses', 'fees');  -- s1851
  end if;
  return jsonb_build_object('reversed', v_n, 'skipped', v_skip);$a$),
    ('security.fee_short_course_basis_correct_v1(uuid[],text,boolean)', '6aecd4eb12d90bda72c995516807b7ec',
     $a$  return jsonb_build_object('mode', case when p_apply then 'apply' else 'preview' end, 'eligible', v_n, 'refused', v_refused, 'rows', v_ok);$a$,
     $a$  if p_apply and v_n > 0 then
    perform security.gdam_publish_v1((select array_agg(distinct x.course_id) from catalogue.course_fees x where x.id = any (p_fee_ids)), 'courses', 'fees');  -- s1851: republish
  end if;
  return jsonb_build_object('mode', case when p_apply then 'apply' else 'preview' end, 'eligible', v_n, 'refused', v_refused, 'rows', v_ok);$a$),
    ('security.official_link_admit_v1(integer)', 'a28522cee6e7854369a3fd1c349e15e0',
     $a$  return jsonb_build_object('admitted', v_n, 'layer4', v_l4, 'links', v_out);$a$,
     $a$  if v_n > 0 then
    perform security.gdam_publish_v1((select array_agg(distinct (x->>'course_id')::uuid) from jsonb_array_elements(v_out) x where x ? 'link_id'), 'courses', 'links');  -- s1851
  end if;
  return jsonb_build_object('admitted', v_n, 'layer4', v_l4, 'links', v_out);$a$)
  ) x(sig, m, a, b) loop
    if md5((select prosrc from pg_proc where oid = e.sig::regprocedure)) <> e.m then raise exception 's1851: % is not the body this change was written for', e.sig; end if;
    v_def := pg_get_functiondef(e.sig::regprocedure);
    if (length(v_def) - length(replace(v_def, e.a, ''))) / length(e.a) <> 1 then raise exception 's1851: anchor not found exactly once in %', e.sig; end if;
    execute replace(v_def, e.a, e.b);
    if position('gdam_publish_v1' in pg_get_functiondef(e.sig::regprocedure)) = 0 then raise exception 's1851: edit not applied to %', e.sig; end if;
  end loop;
end $edit$;
