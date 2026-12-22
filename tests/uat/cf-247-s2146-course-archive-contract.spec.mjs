// Guards: COORD-S1 release 123 and its addendum (P0, Platform Admin 22 Dec 2026 04:14 and 04:34; release 114b / UI-32; Platform Admin 21 Dec 2026
// 20:32; Engine-CourseArchive and UI-CourseArchive): courses are archived like providers, with an audit record, their pending Layer 4 items closed
// as "course archived" (reopened on restore), every route (register sync, scope gate, drawer, service route) recorded by one trigger, an Archived
// courses tab on Catalogue › Courses, and coverage totals that count only active courses with the archived count shown beside them.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217199800_cf247_s2146_course_archive.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2146_course_archive.sql', 'utf8')
const read = f => fs.readFileSync(f, 'utf8')

test('one trigger records every archive and restore, closing and reopening Layer 4', () => {
  expect(code).toContain('create trigger course_archive_lifecycle after update of lifecycle_status on catalogue.courses')
  expect(code).toContain("for each row when (old.lifecycle_status is distinct from new.lifecycle_status)")
  expect(code).toContain("with i as (update pipeline.layer4_review_items x set status = 'superseded', decided_at = now()")
  expect(code).toContain("outcome text not null default 'course archived'")
  expect(code).toContain("update pipeline.layer4_review_items x set status = 'pending', decided_at = null where x.id = r.review_item_id and x.status = 'superseded';")
  expect(code).toContain("exception when unique_violation then")
  expect(code).toContain("if v_ret is not null then v_src := 'register_sync'; v_reason := v_ret;")
  expect(code).toContain("create unique index course_archives_open_idx on pipeline.course_archives (course_id) where restored_at is null;")
})

test('the route: preview, a reason and a source required, archived not inactive, locks respected, coverage rows gone', () => {
  expect(code).toContain("raise exception 'INVALID_INPUT: a reason is required to archive a course'")
  expect(code).toContain("p_source not in ('manual', 'coordination', 'university_sync')")
  expect(code).toContain("update catalogue.courses set lifecycle_status = 'archived', updated_at = now() where id = v_id;")
  expect(code).toContain("jsonb_build_object('course_id', v_id, 'why', 'kept_by_hand')")
  expect(code).toContain("jsonb_build_object('course_id', v_id, 'why', 'provider_archived')")
  expect(code).toContain('delete from pipeline.course_completeness where course_id = any (v_done);')
  expect(code).toContain("if p_preview then return security.course_archive_preview_v1(p_course_ids); end if;")
  expect(code).toContain("revoke all on function security.course_archive_service_v1(uuid[], text, text, boolean, text) from public, anon, authenticated;")
  expect(code).toContain("if auth.uid() is null or security.current_role_rank() < 5 then raise exception 'PIM Operator role or above required'")
})

test('the migration writes no row, drops nothing, changes no consumer API, carries Decision 260 lines', () => {
  const outside = code.replace(/\$function\$[\s\S]*?\$function\$/g, '').replace(/\$rb\$[\s\S]*?\$rb\$/g, '')
  expect(outside).not.toMatch(/^\s*(drop|delete|truncate|insert|update)\b/im)
  expect(code).not.toMatch(/website_v2|zoho_edge|website_edge|website_api_v2|svc_website_settings_v1|function api\./i)
  expect(code).not.toMatch(/https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
  for (const t of ['pipeline.course_archives', 'pipeline.course_archive_layer4']) expect(code).toContain(`comment on table ${t} is '`)
})

test('the rolled-back test proves archive, restore, the sync path, a hand edit, a lock and an archived provider', () => {
  for (const k of ["'(3) % of % items listed as course archived'", "'(4) % of % items pending again'", "a.source is distinct from 'register_sync'",
    "'(6) not recorded manual'", "'(7) a locked course changed'", "'provider_archived'", "raise exception 'CF-DBTEST-PASSED s2146"])
    expect(DBT).toContain(k)
})

test('screens: Archived courses tab, drawer checklist, archived count beside the coverage total', () => {
  const nav = read('src/nav-map.js')
  expect(nav).toContain("{ key: 'archived', label: 'Archived courses', min: 3 },")
  const main = read('src/mature-main.jsx')
  expect(main).toContain("case'courses':if(tab==='archived')return <CourseArchiveView onError={onError} navigate={navigate}/>")
  expect(main).toContain('emptyLabel="Active (archived are on Courses › Archived courses)"')
  const view = read('src/CourseArchive.jsx')
  expect(view).toContain("supabase.rpc('admin_course_archive_read_v1'")
  expect(view).toContain("supabase.rpc('admin_course_restore_v1'")
  expect(view).toContain("supabase.rpc('admin_course_archive_v1',{p_course_ids:[courseId],p_preview:true})")
  expect(read('src/RecordEditor.jsx')).toContain('<CourseArchiveChecklist courseId={courseId}')
  expect(read('src/ui-v1/StudySearchCoverage/index.jsx')).toContain("supabase.rpc('admin_course_archive_counts_v1')")
  expect(read('src/ui-v1/StudySearchCoverage/dashboard.jsx')).toContain('archived, not counted')
  expect(read('src/guide/platformGuide.js')).toContain('Archived courses (22 Dec 2026, s2146, release 123)')
})
