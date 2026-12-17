-- CF-247 s1996 fixture, run before the migration in the same rolled-back transaction: the snapshot of two universities as they are today
create temp table s1996_pre on commit drop as
select x.id provider_id, security.d74_proof_snapshot_v1(x.id, 2027, null) snap
  from (select x.id from catalogue.providers x where exists (select 1 from pim.entity_registry r where r.id = x.id) order by x.id limit 2) x;
