// The Admin menu: sections in the route table's order; a page appears only when the rank may open it. Pure (no stylesheet import), so the shell,
// the specs and the guide check read the same list. COORD-S1 UI-7 (Amendment 2 D1): a page's module tag and "new" marker come with it.
export function menuFor({ sections, pages, rank, canOpen }) {
  return sections.map(s => ({ label: s.label, items: s.pages.filter(k => canOpen(k, rank)).map(k => ({ key: k, label: pages[k].label, ...(pages[k].module ? { module: pages[k].module } : {}), ...(pages[k].badge ? { badge: pages[k].badge } : {}) })) })).filter(s => s.items.length)
}
