
declare r record; e record; o record;
begin
  select x.url, x.provider_id, x.rejected_at, x.signals->>'rule' rule into r from pipeline.page_rejections x where x.course_id = p_course and x.url = p_url and x.source = 'binding_check';
  if r.url is null or not security.page_refusal_identity_rule_v1(r.rule)
     or exists (select 1 from pipeline.course_page_blocks b where b.course_id = p_course and b.url = p_url) then return null; end if;
  -- the newest open copy of exactly this address, filed under the course or its university, decides alone: an older one never stands in for it
  select a.id, a.content_hash, coalesce(a.captured_at, a.created_at) at into e from pipeline.evidence_artifacts a
   where lower(a.source_url) = lower(p_url) and a.source_url = p_url and a.storage_path is not null and a.content_hash is not null and a.valid_to is null
     and (a.entity_id = p_course or a.entity_id = r.provider_id or (a.entity_id is null and a.metadata->>'provider_id' = r.provider_id::text))
     and coalesce(a.evidence_type, '') <> 'provider_course_page_text'
   order by coalesce(a.captured_at, a.created_at) desc, a.created_at desc limit 1;
  if e.id is null or e.at <= r.rejected_at then return null; end if;
  select * into o from security.course_identity_outcome_v2(r.provider_id, e.id);
  if o.outcome is distinct from 'matched' or o.step is distinct from 1 or o.course_id is distinct from p_course then return null; end if;
  return jsonb_build_object('evidence_id', e.id, 'content_hash', e.content_hash, 'captured_at', e.at, 'basis', o.basis, 'scheme', o.scheme, 'rule', r.rule);
end 