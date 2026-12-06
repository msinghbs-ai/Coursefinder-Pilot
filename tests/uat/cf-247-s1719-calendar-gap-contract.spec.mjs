// Guards: calendar_missing ties the native calendar reader to exact official source dates and the provider's approved Rule B edition.
import {test,expect} from '@playwright/test'
import {readCalendar} from '../../supabase/functions/coverage-sweep/ondemand-calendar.ts'
import fs from 'node:fs'
const sql=fs.readFileSync('supabase/migrations/20261213144800_cf247_s1719_calendar_missing.sql','utf8')
test('retained teaching starts carry the exact published date and supporting line',()=>{
  const body='Semester 1 starts on 22 February 2027\nSemester 2 commences on 19 July 2027'
  expect(readCalendar(body,2027)).toEqual([
    {period:'Semester 1',campus:null,date:'2027-02-22',quote:'Semester 1 starts on 22 February 2027'},
    {period:'Semester 2',campus:null,date:'2027-07-19',quote:'Semester 2 commences on 19 July 2027'},
  ])
  expect(readCalendar(body,2028)).toEqual([])
})
test('only an approved, current native decision resolves the calendar gap',()=>{
  expect(sql).toContain("d.verdict='approved' and d.approved_at is not null and d.withdrawn_at is null")
  expect(sql).toContain("d.detail->>'scope'='main_teaching'")
  expect(sql).toContain('GOVERNED_CALENDAR_DECISION_PENDING')
  expect(sql).toContain('QUOTE_DATE_MISMATCH')
  expect(sql).not.toContain('admin_provider_calendar_set')
})
