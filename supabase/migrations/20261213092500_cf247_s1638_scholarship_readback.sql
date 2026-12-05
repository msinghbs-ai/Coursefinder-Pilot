-- CF-247 s1638 (S2-Build, 5 Dec 2026; ruling C61, COORD-20261205-076 (3), queue COORD-20261205-119 (3a)): the scholarship consumer read-back.
--   The validator marks a scholarship write cannot_validate (missing "consumer read-back") because security.sync_item_readback_v1 covers courses only.
--   New security.scholarship_readback_v1(p_scholarships uuid[]): for each scholarship, what each consumer holds now, beside what it should hold.
--   - website: the Website v2 stored sync item (pipeline.website_sync_items, entity scholarship, item key the stable key) against the live builder
--     (security.website_sync_item_v1, the same item and hash the sync check stores): showing, stale, missing or not_published.
--   - website_v3: public.website_v3_scholarship reads live: showing when it returns the scholarship, else not_published.
--   - zoho: Zoho v3 lists a course's top five scholarships live (public.zoho_v3_scholarships_top over search.course_documents): showing when it is
--     in the top five of at least one course that lists it, linked_not_top when courses list it but none shows it, not_linked when no course lists
--     it, not_published when it is not active and published. zoho_courses_linked and zoho_courses_showing give the counts.
--   The course documents are read once and Zoho v3's top five called once for all scholarships asked about. Read-only (stable). Same grants as security.sync_item_readback_v1 (owner and service_role only).
-- Replaces: nothing (security.sync_item_readback_v1 is unchanged and stays the course read-back).
-- Retires: nothing.
-- No table, setting, cron, job or edge function. Nothing dropped or deleted. Consumer APIs untouched (only read).

create or replace function security.scholarship_readback_v1(p_scholarships uuid[])
 RETURNS TABLE(scholarship_id uuid, item_key text, website text, website_v3 text, zoho text, zoho_courses_linked integer, zoho_courses_showing integer,
               website_stored_at timestamp with time zone, published boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s uuid; v_key text; v_pub boolean; vw jsonb; hw text; w pipeline.website_sync_items%rowtype; v3 jsonb;
        v_keys text[]; v_probes jsonb[]; v_links jsonb; v_courses uuid[]; v_shows jsonb;
begin
  select coalesce(array_agg(x.stable_key), '{}'::text[]) into v_keys from scholarship.scholarships x where x.id = any (coalesce(p_scholarships, '{}'::uuid[])) and x.stable_key is not null;
  v_probes := array(select jsonb_build_array(jsonb_build_object('scholarship_key', k)) from unnest(v_keys) k);
  -- one read of the course documents for every scholarship asked about (containment, so only documents listing one of them are opened):
  -- the courses that list each (Zoho v3 draws from these lists)
  select coalesce(jsonb_object_agg(z.k, z.courses), '{}'::jsonb), coalesce((select array_agg(distinct c::uuid) from jsonb_each(coalesce(jsonb_object_agg(z.k, z.courses), '{}'::jsonb)) e
                                                                                     cross join jsonb_array_elements_text(e.value) c), '{}'::uuid[])
    into v_links, v_courses
    from (select o->>'scholarship_key' k, jsonb_agg(distinct d.course_id) courses
            from search.course_documents d cross join jsonb_array_elements(coalesce(d.scholarship_options, '[]'::jsonb)) o
           where cardinality(v_keys) > 0 and d.has_scholarship and d.scholarship_options @> any (v_probes) and o->>'scholarship_key' = any (v_keys) group by 1) z;
  -- one call of Zoho v3's live top five for all those courses: on how many courses each scholarship shows
  select coalesce(jsonb_object_agg(z.k, z.n), '{}'::jsonb) into v_shows
    from (select e->>'scholarship_id' k, count(distinct t.course_id) n from public.zoho_v3_scholarships_top(v_courses) t cross join jsonb_array_elements(t.top) e
           where cardinality(v_courses) > 0 and e->>'scholarship_id' = any (v_keys) group by 1) z;
  foreach s in array coalesce(p_scholarships, '{}'::uuid[]) loop
    v_key := null; v_pub := null; w := null;
    select x.stable_key, (x.lifecycle_status = 'active' and x.publication_status = 'published') into v_key, v_pub from scholarship.scholarships x where x.id = s;
    select * into w from pipeline.website_sync_items i where i.entity = 'scholarship' and i.item_key = v_key;
    -- Website v2: the stored item against the live builder's item, hashed as the sync check hashes it
    vw := case when v_key is null then null else security.website_sync_item_v1('scholarship', s, v_key) end;
    hw := case when vw is null then null else md5((vw - 'generated_at' - 'freshness')::text) end;
    -- Website v3: a live read
    v3 := case when v_key is null then null else public.website_v3_scholarship(v_key) end;
    scholarship_id := s; item_key := v_key; published := coalesce(v_pub, false);
    website := case when hw is null then case when w.item_key is null or w.removed_at is not null then 'not_published' else 'stale' end
                    when w.item_key is null or w.removed_at is not null then 'missing'
                    when w.hash = hw then 'showing' else 'stale' end;
    website_v3 := case when jsonb_typeof(v3->'item') = 'object' then 'showing' else 'not_published' end;
    zoho_courses_linked := case when v_key is null then 0 else coalesce(jsonb_array_length(v_links->v_key), 0) end;
    zoho_courses_showing := case when v_key is null then 0 else coalesce((v_shows->>v_key)::int, 0) end;
    zoho := case when not coalesce(v_pub, false) then 'not_published' when zoho_courses_linked = 0 then 'not_linked'
                 when zoho_courses_showing > 0 then 'showing' else 'linked_not_top' end;
    website_stored_at := w.seq_at;
    return next;
  end loop;
end $function$;
comment on function security.scholarship_readback_v1(uuid[]) is
  'CF-247 s1638 (C61): what Website v2 (stored item), Website v3 (live) and Zoho v3 (top five per linked course, live) hold now for each scholarship';
revoke all on function security.scholarship_readback_v1(uuid[]) from public, anon, authenticated;
grant execute on function security.scholarship_readback_v1(uuid[]) to service_role;
