-- CF-247 s1734 (D74 D-5, COORD-20261207-309): first passes in priority order, then rotate by provider and field.
-- Replaces: fixed priority on every batch, which makes a large retained job delay all smaller jobs behind it.
-- Retires: none.

create index d74_field_batches_provider_rotation_idx
  on pipeline.d74_field_batches(reporting_year,field,provider_id,created_at desc);

do $intakes$
declare
  d text:=pg_get_functiondef('security.d74_intake_candidates_v1(integer,integer)'::regprocedure);
  anchor text:=$old$  select e.provider_id,e.job_id,e.priority_rank from next_per_provider e
  order by e.priority_rank nulls last,e.finished_at desc,e.job_id$old$;
begin
  if md5(d)<>'e0ba4a43c1963578320b6b39a8db9c70' or (length(d)-length(replace(d,anchor,'')))/length(anchor)<>1 then
    raise exception 's1734: intake candidate scope changed';
  end if;
  execute replace(d,anchor,$new$  select e.provider_id,e.job_id,e.priority_rank from next_per_provider e
  left join lateral (
    select b.created_at last_batch_at from pipeline.d74_field_batches b
      where (b.reporting_year,b.field,b.provider_id)=(p_year,'intakes',e.provider_id)
      order by b.created_at desc limit 1
  ) activity on true
  order by (activity.last_batch_at is null and e.priority_rank is not null) desc,
    activity.last_batch_at nulls first,e.priority_rank nulls last,e.finished_at desc,e.job_id$new$);
end $intakes$;

do $fields$
declare
  d text:=pg_get_functiondef('security.d74_field_candidates_v1(integer,integer)'::regprocedure);
  anchor text:=$old$  select e.provider_id,e.job_id,e.field from next_per_field e
  order by e.priority_rank nulls last,e.finished_at desc,e.provider_id,e.field,e.job_id$old$;
begin
  if md5(d)<>'a5760f97c503cf0b805ba1192b159c5c' or (length(d)-length(replace(d,anchor,'')))/length(anchor)<>1 then
    raise exception 's1734: fee and IELTS candidate scope changed';
  end if;
  execute replace(d,anchor,$new$  select e.provider_id,e.job_id,e.field from next_per_field e
  left join lateral (
    select b.created_at last_batch_at from pipeline.d74_field_batches b
      where (b.reporting_year,b.field,b.provider_id)=(p_year,e.field,e.provider_id)
      order by b.created_at desc limit 1
  ) activity on true
  order by case
      when activity.last_batch_at is not null then 3
      when e.priority_rank is not null then 0
      when e.field='fees' and exists(select from pipeline.mapping_module_state m
        where m.provider_id=e.provider_id and m.module='intakes' and m.active_version is not null)
        and not exists(select from pipeline.mapping_module_state m
          where m.provider_id=e.provider_id and m.module='fees' and m.active_version is not null) then 1
      else 2 end,
    activity.last_batch_at nulls first, e.priority_rank nulls last, (e.field='fees') desc,
    e.finished_at desc,e.provider_id,e.field,e.job_id$new$);
end $fields$;
