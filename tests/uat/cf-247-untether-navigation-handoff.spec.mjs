// Guards: UNTETHER-01 UI-V743-Navigation §§1–2 and SS-016 UR-09/UR-17. A shared URL preserves the requested role handoff.
import { test, expect } from '@playwright/test'
import { canOpen, effectiveTab, hrefFor, refusedTab, resolveTarget } from '../../src/nav-map.js'

// The shell replaces old hashes with hrefFor output. Exercise the second read
// as well as the original request, including the first tab of a mixed-role page.
function readHash(hash) {
  const [page, query] = hash.slice(1).split('?')
  return resolveTarget(page, new URLSearchParams(query))
}

function canonical(route) {
  return hrefFor(route.page, route.tab, Object.fromEntries(route.params))
}

const context = { provider: 'qa & sample', at: 'panel/one', year: '2027' }
const aliases = ['layer-2-discovery', 'layer2', 'layer-2-3-build-enrich']
const workbench = [
  ...aliases.flatMap(page => ['builder', 'plan', 'enrich'].map(tab => [page, tab])),
  ['adapter-builder', ''], ['enrichment-plan', ''], ['enrich-fields', ''],
]

for (const rank of [3, 4, 5, 6]) {
  test(`rank ${rank} keeps the requested workbench and its role explanation on reload`, () => {
    for (const [page, tab] of workbench) {
      const params = new URLSearchParams(context)
      if (tab) params.set('tab', tab)
      const first = resolveTarget(page, params)
      const url = canonical(first)
      const copied = readHash(url)
      const detail = `${page} ${tab} at rank ${rank} via ${url}`
      expect(hrefFor(page, tab, context), detail).toBe(url)
      for (const route of [first, copied]) {
        expect(route.page, detail).toBe('readers')
        expect(Object.fromEntries(route.params), detail).toEqual(context)
        expect(canOpen(route.page, rank), detail).toBe(true)
        expect(effectiveTab(route.page, route.tab, rank), detail).toBe(rank < 5 ? 'universities' : 'workbench')
        const refusal = refusedTab(route.page, route.tab, rank)
        if (rank < 5) expect(refusal, detail).toMatchObject({ min: 5, tab: { key: 'workbench' } })
        else expect(refusal, detail).toBeNull()
      }
      expect(canonical(copied), detail).toBe(url)
    }
  })
}

test('a plain Readers link does not request a restricted tab', () => {
  const route = readHash(hrefFor('readers'))
  expect(route.page).toBe('readers')
  expect(route.tab).toBe('')
  for (const rank of [3, 4]) {
    expect(refusedTab(route.page, route.tab, rank)).toBeNull()
    expect(effectiveTab(route.page, route.tab, rank)).toBe('universities')
  }
})

test('a university build link moves the provider exactly once and keeps its focus', () => {
  for (const page of aliases) {
    const hash = hrefFor(page, 'build', context)
    const route = readHash(hash)
    expect(route).toMatchObject({ page: 'readers', tab: 'universities' })
    expect(Object.fromEntries(route.params)).toEqual({ build: context.provider, at: context.at, year: context.year })
    expect(canonical(route)).toBe(hash)
  }
})

test('saving a maintenance link keeps the rank 4 boundary and the requested university', () => {
  for (const page of aliases) {
    const route = readHash(hrefFor(page, 'maintenance', context))
    expect(route).toMatchObject({ page: 'readers', tab: 'maintenance' })
    expect(Object.fromEntries(route.params)).toEqual(context)
    expect(refusedTab(route.page, route.tab, 3)).toMatchObject({ min: 4, tab: { key: 'maintenance' } })
    expect(effectiveTab(route.page, route.tab, 3)).toBe('universities')
    expect(refusedTab(route.page, route.tab, 4)).toBeNull()
    expect(effectiveTab(route.page, route.tab, 4)).toBe('maintenance')
  }
})
