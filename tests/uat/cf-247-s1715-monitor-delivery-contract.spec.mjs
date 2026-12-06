// Guards: COORD-294 acknowledges signed Firecrawl deliveries only after every recognised item has a durable database receipt.
import { test, expect } from '@playwright/test'
import { recordDelivery } from '../../supabase/functions/firecrawl-monitor-webhook/delivery.ts'
const one = {monitorId:'registered',checkId:'first'}, two = {...one,checkId:'second'}

test('a partial delivery returns a retryable error and replay uses the existing receipt', async () => {
  const saved = new Set(), routed = [];
  let fail = true;
  const persist = async item => {
    if (item === two && fail) return {error:{code:'503'}};
    if (saved.has(item)) return {data:{duplicate:true}};
    saved.add(item); return {data:{id:saved.size,route:true}};
  };
  const run = () => recordDelivery([one,two],persist,item => routed.push(item));
  expect(await run()).toMatchObject({ok:false,status:503});
  fail = false;
  expect(await run()).toMatchObject({ok:true,stored:1,duplicate:1});
  expect(routed).toEqual([one,two]);
});
test('empty items, absent receipts and acknowledged out-of-scope monitors remain distinct', async () => {
  const discard = () => {};
  expect((await recordDelivery([],async()=>({}),discard)).status).toBe(400);
  expect((await recordDelivery([one],async()=>({data:{}}),discard)).status).toBe(503);
  expect(await recordDelivery([one],async()=>({data:{ignored:'inactive'}}),discard)).toMatchObject({status:200,ignored:1,stored:0});
});
test('remote read-back verifies the exact URL set, schedule, callback and subscribed events', async () => {
  const { inspectMonitor } = await import('../../supabase/functions/firecrawl-monitor-webhook/delivery.ts');
  const wanted = {id:'one',urls:['https://college.edu.au/fees','https://college.edu.au/policy'],cron:'17 16 * * 0',webhook:'https://example.test/hook'};
  const doc = {id:'one',status:'active',targets:[{type:'scrape',urls:[...wanted.urls].reverse()}],schedule:{cron:wanted.cron,timezone:'UTC'},
    webhook:{url:wanted.webhook,events:['monitor.check.completed','monitor.page']}};
  expect(inspectMonitor({data:doc},wanted)).toMatchObject({state:'verified',expected:2,remote:2,matched:2});
  expect(inspectMonitor({data:{...doc,status:'paused'}},wanted).state).toBe('drift');
  expect(inspectMonitor({data:{...doc,webhook:null}},wanted).state).toBe('unknown');
  expect(inspectMonitor({data:{...doc,targets:[{type:'scrape',urls:[wanted.urls[0]]}]}},wanted)).toMatchObject({state:'drift',matched:1});
});
