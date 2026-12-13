// CF-247 v7.2 close item 5 (Platform Admin approval by name, 10 Dec 2026 07:52 AEDT: "v7.2 close: reader gaps and self-recovery"): the entry minimum
// and grade-scale patterns (reader rules aer.minimum_patterns, aer.grade_scale_patterns) are read for each university: its own value, then its
// country's, then the global value (security.reader_rule_v1 through public.svc_reader_rule_v1). The entry readers take the rules in use from
// entryMinimumsUse, so the items of one call are read in groups that share one rule set, each group after its rules are set. No rule, pattern or
// country is written here.
import { entryMinimumsUse } from "./entry-cells.ts";

export type EntryRuleRead = (provider: string | null, key: "minimum_patterns" | "grade_scale_patterns") => Promise<unknown>;
export type EntryRules = [unknown, unknown];

// one reader of the two rules a call, cached by provider; a provider that is not a uuid is read as no provider (the global value)
export function entryRulesByProvider(read: EntryRuleRead) {
  const cache = new Map<string, Promise<EntryRules>>();
  const rulesFor = (provider: string | null | undefined): Promise<EntryRules> => {
    const key = typeof provider === "string" && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(provider) ? provider.toLowerCase() : "";
    let v = cache.get(key);
    if (!v) {
      v = Promise.all([read(key || null, "minimum_patterns").catch(() => null), read(key || null, "grade_scale_patterns").catch(() => null)]) as Promise<EntryRules>;
      cache.set(key, v);
    }
    return v;
  };
  // the items grouped by their university's rule values (in order of first appearance); each group runs after its rules are set
  async function byEntryRules<T>(items: T[], providerOf: (x: T) => string | null | undefined, run: (group: T[]) => Promise<unknown>): Promise<void> {
    const groups = new Map<string, { rules: EntryRules; items: T[] }>();
    for (const it of items) {
      const rules = await rulesFor(providerOf(it));
      const k = JSON.stringify(rules);
      let g = groups.get(k);
      if (!g) { g = { rules, items: [] }; groups.set(k, g) }
      g.items.push(it);
    }
    for (const g of groups.values()) { entryMinimumsUse(g.rules[0], g.rules[1]); await run(g.items) }
  }
  return Object.assign(byEntryRules, { rulesFor });
}
