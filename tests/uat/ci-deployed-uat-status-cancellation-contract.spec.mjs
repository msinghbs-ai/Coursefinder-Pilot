// Guards: CI-DeployedUATStatusCancellation (Platform Admin named approval, 16 Dec 2026): keep main green truthfully; never publish an invalid tier on cancellation; fail closed for genuine failures and every required viewport.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { spawnSync } from 'node:child_process'

const wf = fs.readFileSync('.github/workflows/deployed-uat.yml', 'utf8')
const publisher = wf.split('\n      - name: Publish deployed UAT commit statuses\n')[1].split('\n      - name:')[0]
const shell = publisher.split('\n        run: |\n')[1].split('\n').map(line => line.replace(/^ {10}/, '')).join('\n')

// Execute the actual workflow shell with a local gh stub; no GitHub request or live data write is made.
function run(tier, desktop = '', mobile = '', targetedMobile = 'false') {
  const result = spawnSync('bash', ['--noprofile', '--norc', '-e', '-o', 'pipefail', '-c',
    'gh() { printf "%s\\n" "$@"; }\n' + shell], {
    env: {
      PATH: process.env.PATH,
      UAT_TIER: tier, DESKTOP_OUTCOME: desktop, MOBILE_OUTCOME: mobile, TARGETED_MOBILE: targetedMobile,
      GITHUB_REPOSITORY: 'fixture/pilot', GITHUB_SHA: 'fixture-sha',
      GITHUB_SERVER_URL: 'https://github.example', GITHUB_RUN_ID: '123',
    },
    encoding: 'utf8', timeout: 3000,
  })
  expect(result.error).toBeUndefined()
  const statuses = [...result.stdout.matchAll(/^state=(\w+)\n-f\ncontext=([^\n]+)$/gm)].map(([, state, context]) => ({ state, context }))
  return { ...result, statuses }
}

function status(tier, viewport, state) {
  return { state, context: 'coursefinder/deployed-uat/' + tier + '/chromium-' + viewport }
}

test('cancelled runs or failed tier resolution cannot enter the status publisher; no live-acting or test trigger change', () => {
  expect(publisher).toContain("if: ${{ always() && !cancelled() && steps.tier.outcome == 'success' }}")
  expect(publisher).toContain('TARGETED_MOBILE: ${{ steps.suites.outputs.mobile }}')
  expect(wf).toContain("LIVE_GREP: ${{ inputs.live_acting == 'on' && '.*' || '@live-acting' }}")
})

test('invalid or absent tier fails without invoking gh or publishing a malformed context', () => {
  for (const tier of ['', 'typo']) {
    const result = run(tier, 'success', 'success', 'true')
    expect(result.status).toBe(1)
    expect(result.stdout).toBe('')
    expect(result.statuses).toEqual([])
  }
})

test('a successful targeted run without a requested mobile gate publishes only desktop success', () => {
  const result = run('targeted', 'success', 'skipped')
  expect(result.status).toBe(0)
  expect(result.statuses).toEqual([status('targeted', 'desktop', 'success')])
})

test('failed, skipped or absent desktop outcomes on a resolved tier cannot report success', () => {
  for (const desktop of ['failure', 'skipped', '']) {
    const result = run('targeted', desktop, 'skipped')
    expect(result.status).toBe(0)
    expect(result.statuses).toEqual([status('targeted', 'desktop', 'failure')])
    expect(result.stdout).toContain('deployed desktop UAT ' + (desktop || 'not_run'))
  }
})

test('requested targeted mobile is published and a failed, skipped or absent viewport cannot report success', () => {
  for (const mobile of ['success', 'failure', 'skipped', '']) {
    const result = run('targeted', 'success', mobile, 'true')
    expect(result.status).toBe(0)
    expect(result.statuses).toEqual([
      status('targeted', 'desktop', 'success'),
      status('targeted', 'mobile', mobile === 'success' ? 'success' : 'failure'),
    ])
  }
})

test('integration and acceptance always require mobile and preserve actual desktop and mobile states', () => {
  for (const tier of ['integration', 'acceptance']) {
    expect(run(tier, 'success', 'success').statuses).toEqual([
      status(tier, 'desktop', 'success'), status(tier, 'mobile', 'success'),
    ])
    expect(run(tier, 'failure', 'skipped').statuses).toEqual([
      status(tier, 'desktop', 'failure'), status(tier, 'mobile', 'failure'),
    ])
  }
})
