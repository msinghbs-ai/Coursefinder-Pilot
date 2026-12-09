-- CF-247 v7.2 PR-D item D4 (approved by name by the Platform Admin, 9 Dec 2026 17:45 AEDT: "remove the screen parts the component register lists
-- as retiring and past their date"). Housekeeping record only.
-- Each of the 16 screen parts below was checked against the Admin's code on 9 Dec 2026 (PR-D branch): none is drawn any more. The last
-- leftovers leave in this PR (src/ProviderDescriptionRunValidate.jsx, which nothing imported; the Search pass and Sample runs sections of
-- Models & services, which only the retired Serper and ScrapingBee settings used). The filters that keep the dropped acquisition providers and
-- the server's Layer 3 sub-checks off the screens stay, because those database rows are kept (their own retirement is a paste file). So each
-- part is marked retired, with the date checked. Only rows still 'retiring', of kind 'screen', past their retire_after date and named here
-- change; nothing is deleted, and no function, table, job or setting is touched.
-- Guards: G1: no job. G2: no operational value. G3: no consumer object. No spend. Nothing is dropped or deleted.
-- Replaces: nothing
-- Retires: 16 screen parts in pipeline.component_register (status retiring → retired; the code is gone)
update pipeline.component_register r
   set status = 'retired',
       note = coalesce(r.note || ' · ', '') || 'v7.2 PR-D D4 (9 Dec 2026): checked against the Admin code; the screen part is no longer drawn, so retired.',
       updated_at = now()
 where r.kind = 'screen' and r.status = 'retiring' and r.retire_after < date '2026-12-09'  -- fixed: the day the code was checked
   and r.name in (
     'Scheduled jobs › Refresh schedules › Run on demand (Layer 2)',
     'Scheduled jobs › Refresh schedules (Layer 2 schedules)',
     'Coverage & completeness › Progress › Courses with each field',
     'Go-live checklist › dropped Layer 2 provider gates',
     'Go-live checklist › Layer 3 model profiles gate',
     'Models & services › Fetchers (dropped providers: ScraperAPI, Scrape.do, ZenRows, Parsebot, Serper, ScrapingBee)',
     'Models & services › Toolsets & limits › Sample runs',
     'Models & services › Toolsets & limits › ScrapingBee card',
     'Models & services › Toolsets & limits › Search pass',
     'Models & services › Toolsets & limits › Serper card',
     'Platform health › Health checks › Layer 3 block',
     'Scheduled jobs › Automations › Layer 3 AI area',
     'Scheduled jobs › Automations › Refresh schedules and one-off runs',
     'ProviderDescriptionRunValidate',
     'Coverage & completeness › Attributes › Stalled fields',
     'Coverage & completeness › Courses › Portals that supply course links');
