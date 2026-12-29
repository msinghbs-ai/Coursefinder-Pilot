// S1-Acceptance, 30 Dec 2026, 01:23 (holds on #2670 and #2673): two numbers joined by a dash, "to" or "and" are a range, never one mark ("55 - 60%" is neither 55 nor 60). One rule for every
// operation that reads an entry mark by a configured pattern. The number may carry a percent sign on either side of the join. What a pattern leaves out does not matter: the page's own words decide.
const JOIN = "(?:[-\\u2010-\\u2015\\u2212~]|to|and)", GAP = "[ \\t\\u00a0]*";
const AFTER = new RegExp(`^${GAP}%?${GAP}${JOIN}${GAP}[0-9]`, "i"), BEFORE = new RegExp(`[0-9]${GAP}%?${GAP}${JOIN}${GAP}$`, "i");
/** Whether the number printed at [start, end) of a text is one end of a range. */
export const inRange = (text: string, start: number, end: number): boolean => AFTER.test(text.slice(end, end + 40)) || BEFORE.test(text.slice(Math.max(0, start - 40), start));  // fixed: how far a join is looked for
