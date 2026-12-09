// Guards: v7.2 PR-A A11 (Platform Admin approval by name 9 Dec 2026 17:45; first built by S2-Build): D74 does not judge a stored row again while its judgement key (document, quote, course rows and binding, official links, reader rules, mapping version, band settings, calendar decision) is unchanged, so a course already filled for the year is judged once, until the setting d74.rejudge_unchanged_after_hours passes; a pending official-link re-check is still judged at once.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const migration = fs.readFileSync('supabase/migrations/20261214011100_cf247_pra_a4_a5_a11_fees_year_basis_skip.sql', 'utf8')
const batches = ['d74_fee_batch_v1', 'd74_english_batch_v1', 'd74_english_test_batch_v1', 'd74_intake_batch_v1']

test('all four batches skip an unchanged row, and keep judging a pending official-link re-check first', () => {
  for (const b of batches) expect(migration).toContain(`'security.${b}(uuid,uuid,integer,integer)'`)
  const edits = migration.match(/or not security\.d74_row_unchanged_v1\([^)]*\) and not exists ?\(/g) || []
  expect(edits).toHaveLength(4)
  for (const f of ["'fees'", "'english'", "'intakes'"]) expect(migration).toContain(`or not security.d74_row_unchanged_v1(p_provider,p_job,${f},p_year`)
  expect(migration).toContain('raise exception \'A11: the edit point of % is not found exactly once\'')
})

test('the judgement key names every input that can change a verdict', () => {
  const key = migration.slice(migration.indexOf('create or replace function security.d74_judgement_key_v1'), migration.indexOf('create or replace function security.d74_row_unchanged_v1'))
  expect(key).toContain('from pipeline.evidence_artifacts e where e.id=p_evidence')
  expect(key).toContain("md5(coalesce(p_quote,''))")
  expect(key).toContain('security.d74_course_field_state_v1(p_course,p_field,p_year)')
  expect(key).toContain('security.d74_official_link_revision_v1(l.id,l.evidence_id)')
  expect(key).toContain("from pipeline.reader_rules r where r.field in (p_field,'all')")
  expect(key).toContain('from pipeline.calendar_qualify_decisions c where c.provider_id=p_provider')
  expect(key).toContain("where m.job_id=p_job and map->>'provider_id'=p_provider::text")
  expect(key).toContain("coalesce(map->>'mapping_sha256','')")
  expect(key).toContain("s.key like 'd74.fee\\_level.%'")
})

test('the re-judge time is a pipeline setting with label, range, unit and used_by; no number decides it in code', () => {
  expect(migration).toContain("'pipeline','d74.rejudge_unchanged_after_hours'")
  expect(migration).toContain("security.pipeline_num_v1('d74.rejudge_unchanged_after_hours',24)")
  expect(migration).toMatch(/'number','24'::jsonb,1,720,'hours','D74'/)
})

test('the fee batch is checked as A5 left it; judgements are written by the disposition trigger after the batch writes; nothing is dropped, deleted or scheduled', () => {
  expect(migration).toContain("'security.d74_fee_batch_v1(uuid,uuid,integer,integer)','1df261c66f01f1f323f1a08a8e554149'")
  expect(migration).toContain('security.d74_judgement_key_v1(b.provider_id,b.job_id,b.field,b.reporting_year,new.evidence_id,new.row_number,new.course_id,new.quote)')
  expect(migration).toContain('create trigger d74_row_judgement_tg after insert on pipeline.d74_row_dispositions')
  expect(migration).toContain('comment on table pipeline.d74_row_judgements')
  expect(migration).not.toMatch(/\bdrop\s+(function|table|trigger)\b/i)
  expect(migration).not.toMatch(/\bdelete\s+from\b/i)
  expect(migration).not.toMatch(/cron\.(schedule|alter_job)\s*\(/)
})
