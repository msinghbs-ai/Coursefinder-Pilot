-- Guards: CF-247 s2287 Binding-LinkHoldSeesDisproof (COORD-S1 release 473 section 5). Run after its migration in one transaction, then rolled back.
--   (A) no refusal that the course's own code disproves now is answered "rejected" by its page rejection; the order's two courses, 063747B and 083633B, answer no hold at all;
--   (B) every other source (a person's, the containment, the remediation) that would be reached is still "rejected"; (C) so are automatic refusals without the proof (300 looked at);
--   (D) on 063747B: the same refusal made by a person holds, a page block holds, and a refusal newer than the copy holds again even when it carries the mark.
-- Ends with CF-DBTEST-PASSED and the counts. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit
do $t$
declare q record; v jsonb; n_free int := 0; n_none int := 0; n_left text := ''; n_person int := 0; n_auto int := 0; n_two int := 0; k record;
begin
  for q in select x.course_id, x.url, c.course_code, (select l.status from catalogue.course_links l where l.course_id = x.course_id and l.url = x.url and l.link_type = 'official_course') st
             from pipeline.page_rejections x join catalogue.courses c on c.id = x.course_id and c.lifecycle_status = 'active' where x.source = 'binding_check' and security.page_refusal_disproof_v1(x.course_id, x.url) is not null loop
    if q.st = 'active' then continue; end if;
    n_free := n_free + 1; v := security.course_link_hold_basis_v1(q.course_id, 'official_course', q.url, null);
    if v->>'page_rejection' = 'binding_check' then raise exception 's2287 (A): % is still held by a refusal its own code disproves', q.course_code; end if;
    if v is null then n_none := n_none + 1; else n_left := n_left || ' ' || q.course_code || '=' || (v->>'route'); end if;
    if q.course_code in ('063747B', '083633B') then n_two := n_two + 1; if v is not null then raise exception 's2287 (A): % answers %', q.course_code, v; end if; end if;
  end loop;
  if n_two <> 2 then raise exception 's2287 (A): % of the order''s 2 courses found', n_two; end if;
  for q in select x.course_id, x.url, x.source from pipeline.page_rejections x where x.source <> 'binding_check'
             or (x.source = 'binding_check' and abs(hashtext(x.course_id::text || x.url)) % 40 = 0 and security.page_refusal_disproof_v1(x.course_id, x.url) is null) loop
    v := security.course_link_hold_basis_v1(q.course_id, 'official_course', q.url, null);
    if exists (select 1 from catalogue.course_links l where l.course_id = q.course_id and l.url = q.url and l.link_type = 'official_course' and l.status = 'active') then continue; end if;
    if v is null then raise exception 's2287 (B/C): a refusal of source % no longer holds', q.source; end if;
    if v ? 'page_rejection' then if q.source = 'binding_check' then n_auto := n_auto + 1; else n_person := n_person + 1; end if; end if;
  end loop;
  if n_person < 20 or n_auto < 100 then raise exception 's2287 (B/C): only % and % cases', n_person, n_auto; end if;
  select x.course_id c, x.url u, x.provider_id p, x.rejected_at at into k from pipeline.page_rejections x join catalogue.courses c on c.id = x.course_id and c.course_code = '063747B' and c.lifecycle_status = 'active'
   where x.source = 'binding_check' and security.page_refusal_disproof_v1(x.course_id, x.url) is not null limit 1;
  update pipeline.page_rejections x set source = 'layer4_refuse' where x.course_id = k.c and x.url = k.u;
  if security.course_link_hold_basis_v1(k.c, 'official_course', k.u, null)->>'page_rejection' is distinct from 'layer4_refuse' then raise exception 's2287 (D): a person''s refusal does not hold'; end if;
  update pipeline.page_rejections x set source = 'binding_check', rejected_at = now(), signals = x.signals || '{"disproved":{}}' where x.course_id = k.c and x.url = k.u;
  if security.course_link_hold_basis_v1(k.c, 'official_course', k.u, null)->>'page_rejection' is distinct from 'binding_check' then raise exception 's2287 (D): a refusal newer than the copy does not hold'; end if;
  update pipeline.page_rejections x set rejected_at = k.at where x.course_id = k.c and x.url = k.u;
  insert into pipeline.course_page_blocks (course_id, url, reason) values (k.c, k.u, 's2287 rolled-back proof');
  if security.course_link_hold_basis_v1(k.c, 'official_course', k.u, null)->>'route' is distinct from 'rejected' then raise exception 's2287 (D): a page block does not hold'; end if;
  raise exception 'CF-DBTEST-PASSED s2287: % disproved refusals without an active link, % answer no hold, others keep another hold:%; % refusals of other sources and % automatic ones without the proof still hold; a person''s refusal, a newer refusal and a block hold on 063747B',
    n_free, n_none, coalesce(nullif(n_left, ''), ' none'), n_person, n_auto;
end $t$;
