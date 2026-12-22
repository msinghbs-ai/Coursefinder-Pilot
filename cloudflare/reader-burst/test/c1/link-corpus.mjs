// Untether-Core C1 official course link identity: invented pages, rules and facts (no university's host, code, title or word). The page checks are
// recorded once from today's security.d74_link_page_refusal_v1 (link-goldens.json, by the read-only SELECT of goldenSql: the function reads only its
// arguments and the course_link.international_views setting, which none of these invented hosts matches); the identity bases are written by hand.
export const RULES = { hosts: ['example.edu'], domestic: ['[?&]student=domestic'], not_found: ['page not found'], refuse: ['/search(/|$|\\?)'],
  pref: [], query: ['[?&]view=print'], views: ['type=intl'], year: ['/y([0-9]{4})/'], max_codes: 3, head_chars: 200 }
const PREF = { ...RULES, pref: ['/study/2027/'] }
const T = 'Bachelor of Example Studies'
/** Page-check cases: [id, rules, url, title, text, codes, year]. */
export const REFUSAL_CASES = [
  ['own', RULES, 'https://www.example.edu/courses/bachelor-of-example-studies', T, 'Study with us.', 1, 2027],
  ['other-host', RULES, 'https://other.example.org/courses/x', T, '', 1, 2027],
  ['subdomain', RULES, 'https://study.example.edu/courses/x', T, '', 1, 2027],
  ['host-suffix-only', RULES, 'https://notexample.edu/courses/x', T, '', 1, 2027],
  ['domestic', RULES, 'https://example.edu/courses/x?student=domestic', T, '', 1, 2027],
  ['not-found-title', RULES, 'https://example.edu/courses/x', 'Page not found', '', 0, 2027],
  ['not-found-text', RULES, 'https://example.edu/courses/x', T, 'Sorry, page NOT found here.', 1, 2027],
  ['not-found-beyond-head', RULES, 'https://example.edu/courses/x', T, 'x'.repeat(400) + ' page not found', 1, 2027],
  ['search', RULES, 'https://example.edu/search?q=examples', 'Search', '', 0, 2027],
  ['query', RULES, 'https://example.edu/courses/x?foo=1', T, '', 1, 2027],
  ['query-allowed', RULES, 'https://example.edu/courses/x?view=print', T, '', 1, 2027],
  ['query-view', RULES, 'https://example.edu/courses/x?type=intl', T, '', 1, 2027],
  ['query-view-case', RULES, 'https://example.edu/courses/x?TYPE=INTL', T, '', 1, 2027],
  ['old-year-path', RULES, 'https://example.edu/courses/2025/x', T, '', 1, 2027],
  ['this-year-path', RULES, 'https://example.edu/courses/2027/x', T, '', 1, 2027],
  ['year-in-word', RULES, 'https://example.edu/courses/x2025/x', T, '', 1, 2027],
  ['old-year-rule', RULES, 'https://example.edu/y2026/x', T, '', 1, 2027],
  ['empty-title', RULES, 'https://example.edu/courses/x', '  ', '', 1, 2027],
  ['too-many-codes', RULES, 'https://example.edu/courses/x', T, '', 4, 2027],
  ['fragment', RULES, 'https://example.edu/courses/x#fees', T, '', 1, 2027],
  ['no-url', RULES, 'not an address', T, '', 1, 2027],
  ['pref-miss', PREF, 'https://example.edu/courses/x', T, '', 1, 2027],
  ['pref-hit', PREF, 'https://example.edu/study/2027/x', T, '', 1, 2027],
  ['pref-hit-query', PREF, 'https://example.edu/study/2027/x?foo=1', T, '', 1, 2027],
]
const sql = (s) => `'${String(s).replace(/'/g, "''")}'`
const rulesJson = (R) => sql(JSON.stringify(R)) + '::jsonb'
/** The read-only SELECT that records today's page checks for these cases. */
export function goldenSql() {
  const named = [['rules', RULES], ['pref', PREF]]
  const name = (R) => named.find(([, x]) => x === R)[0]
  const text = (t) => (/^x{400} /.test(t) ? `repeat('x', 400) || ${sql(t.slice(400))}` : sql(t))
  return `with r(n, j) as (values ${named.map(([n, R]) => `(${sql(n)}, ${rulesJson(R)})`).join(', ')}),
c(id, n, url, title, txt, codes, yr) as (values\n${REFUSAL_CASES.map(([id, R, url, title, t, codes, year]) => `(${sql(id)}, ${sql(name(R))}, ${sql(url)}, ${sql(title)}, ${text(t)}, ${codes}, ${year})`).join(',\n')})
select jsonb_object_agg(c.id, coalesce(security.d74_link_page_refusal_v1(null, r.j, c.url, c.title, c.txt, c.codes, c.yr), 'NULL')) from c join r using (n);`
}

// ---- identity: invented pages and the university's facts -----------------------------------------------------------------------------------------------
export const ME = '00000000-0000-4000-8000-000000000001', OTHER = '00000000-0000-4000-8000-000000000002'
export const html = ({ title = `${T} | Example University`, h1 = T, body = '' } = {}) =>
  `<html><head><title>${title}</title></head><body><h1>${h1}</h1><p>${body}</p><a href="https://example.edu/apply">Apply</a></body></html>`
export const FACTS = (over = {}) => ({ kind: 'read_page', source_url: 'https://example.edu/courses/bachelor-of-example-studies', year: 2027,
  course: { id: ME, codes: ['012345A'], title: T }, code_owners: { '012345A': ME, '054321B': OTHER, '099999C': null }, title_owners: { bachelorofexamplestudies: ME },
  identifiers: { ABC123: [ME], XYZ999: [OTHER, ME] }, code_pattern: '/courses/([A-Za-z]{3}[0-9]{3})', hosts: ['example.edu'], views: [], international_views: [],
  max_codes: 3, head_chars: 1500, ...over })
export const BASES_ALL = ['cricos_code', 'adapter_code', 'exact_title']
