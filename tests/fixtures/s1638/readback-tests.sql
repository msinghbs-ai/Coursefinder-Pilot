-- CF-247 s1638 executed cases. Runs only inside a rolled-back rehearsal after 20261213092500. The read-back only reads; nothing is written.
create temp table s1638_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare a uuid; b uuid; r record; t0 timestamptz; ms int; ids uuid[]; dist jsonb;
begin
  -- 1 a published scholarship whose stored Website v2 item exists, listed by at least one course (the key taken from one course document)
  select x.id into a from (select o->>'scholarship_key' k from search.course_documents d cross join jsonb_array_elements(d.scholarship_options) o
                            where d.has_scholarship limit 200) l
    join scholarship.scholarships x on x.stable_key = l.k and x.lifecycle_status = 'active' and x.publication_status = 'published'
    join pipeline.website_sync_items i on i.entity = 'scholarship' and i.item_key = x.stable_key and i.removed_at is null limit 1;
  select * into r from security.scholarship_readback_v1(array[a]);
  insert into s1638_t values (1, 'published, stored and linked: Website v2 showing or stale, Website v3 showing, Zoho showing or linked_not_top, counts consistent',
    r.published and r.website in ('showing', 'stale') and r.website_v3 = 'showing' and r.zoho in ('showing', 'linked_not_top')
    and r.zoho_courses_linked >= 1 and r.zoho_courses_showing between 0 and r.zoho_courses_linked and r.website_stored_at is not null, to_jsonb(r));
  -- 2 a scholarship that is not active and published
  select x.id into b from scholarship.scholarships x where not (x.lifecycle_status = 'active' and x.publication_status = 'published') and x.stable_key is not null limit 1;
  select * into r from security.scholarship_readback_v1(array[b]);
  insert into s1638_t values (2, 'not published: Zoho not_published, Website v3 not_published, published false', r.scholarship_id is null and b is null or (not r.published and r.zoho = 'not_published' and r.website_v3 = 'not_published'), to_jsonb(r));
  -- 3 an unknown id: no key, nothing held anywhere
  select * into r from security.scholarship_readback_v1(array[gen_random_uuid()]);
  insert into s1638_t values (3, 'unknown id: no item key; not_published on all three', r.item_key is null and r.website = 'not_published' and r.website_v3 = 'not_published' and r.zoho = 'not_published', to_jsonb(r));
  -- 4 twenty published scholarships in one call, timed, with the state spread
  select array_agg(x.id) into ids from (select x.id from scholarship.scholarships x where x.lifecycle_status = 'active' and x.publication_status = 'published' order by x.id limit 20) x;
  t0 := clock_timestamp();
  with rb as materialized (select * from security.scholarship_readback_v1(ids))
  select jsonb_build_object('rows', (select count(*) from rb),
           'website', (select jsonb_object_agg(k, n) from (select website k, count(*) n from rb group by 1) q),
           'website_v3', (select jsonb_object_agg(k, n) from (select website_v3 k, count(*) n from rb group by 1) q),
           'zoho', (select jsonb_object_agg(k, n) from (select zoho k, count(*) n from rb group by 1) q)) into dist;
  ms := round(extract(epoch from clock_timestamp() - t0) * 1000);
  insert into s1638_t values (4, 'twenty published scholarships read back in one call within 8 s; every row published and Website v3 showing',
    (dist->>'rows')::int = 20 and ms < 8000 and coalesce((dist->'website_v3'->>'showing')::int, 0) = 20, dist || jsonb_build_object('ms', ms));
  -- 5 grants as the course read-back
  insert into s1638_t values (5, 'grants equal security.sync_item_readback_v1 (owner and service_role)',
    (select p.proacl::text from pg_proc p where p.oid = 'security.scholarship_readback_v1(uuid[])'::regprocedure) = (select p.proacl::text from pg_proc p where p.oid = 'security.sync_item_readback_v1(uuid[])'::regprocedure),
    jsonb_build_object('acl', (select p.proacl::text from pg_proc p where p.oid = 'security.scholarship_readback_v1(uuid[])'::regprocedure),
                       'md5', md5(pg_get_functiondef('security.scholarship_readback_v1(uuid[])'::regprocedure))));
end $t$;
