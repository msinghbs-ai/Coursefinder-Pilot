// CF-247 v7.2 close item 3. No imports, so the contract spec runs it.
// v7.2 close item 3 (Platform Admin approval by name 10 Dec 2026 07:52 AEDT): a list whose registration declares its amount column header
// (amount_header_quote) proves that header from the stored document itself: the declared header, spaces aside, is printed on one line or on two or
// three adjacent lines (a PDF may wrap a header). Returns the declared header when it is printed, else null; the database then reads the list's
// bare amounts only when the header names the currency (reader rule fees.schedule_currency_header_patterns).
export function scheduleHeaderPrinted(lines: string[], header: string | undefined | null): string | null {
  const flat = (x: string) => String(x || "").replace(/\s+/g, " ").trim();
  const want = flat(String(header || ""));
  if (want.length < 4) return null;  // fixed: the registration's own lower bound on a header
  for (let i = 0; i < lines.length; i++) {
    for (let w = 1; w <= 3 && i + w <= lines.length; w++) {
      if (flat(lines.slice(i, i + w).join(" ")).includes(want)) return String(header);
    }
  }
  return null;
}
