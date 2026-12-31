# Reader container image (CF-247 s1320, S1-Build, 27 Nov 2026). PREPARED, NOT DEPLOYED: HELD:DEPLOYMENT_APPROVAL.
# Build context is the repository root (wrangler.jsonc images.reader.build_context "../.."), so the existing reader modules are copied
# byte for byte from supabase/functions/coverage-sweep. linux/amd64, pinned base, non-root, dependencies cached at build time
# (the container runs with enableInternet false).
FROM --platform=linux/amd64 denoland/deno:debian-2.1.4
WORKDIR /app
COPY supabase/functions/coverage-sweep/pdf.ts supabase/functions/coverage-sweep/entry-pdf-scope.ts supabase/functions/coverage-sweep/ondemand.ts supabase/functions/coverage-sweep/ondemand-calendar.ts ./reader/
# s1590: the AER table readers (route entry_tables_v1), byte for byte
COPY supabase/functions/coverage-sweep/entry.ts supabase/functions/coverage-sweep/entry-cells.ts supabase/functions/coverage-sweep/entry-html-table.ts supabase/functions/coverage-sweep/aer-table-map.ts ./reader/
# s2241 Reader-EntryGridOnDemand: the aligned grid proof and cell reader (pdf-grid-v1), byte for byte
COPY supabase/functions/coverage-sweep/pdf-grid.ts supabase/functions/coverage-sweep/entry-grid.ts ./reader/
# s1592: page-meta-v1 (D26) and description-v1 (D21), byte for byte
COPY supabase/functions/coverage-sweep/page-meta.ts supabase/functions/coverage-sweep/ondemand-description.ts ./reader/
# s1628: page-text-v1, byte for byte
COPY supabase/functions/coverage-sweep/page-text.ts ./reader/
# PR J (Platform Admin approval by name 10 Dec 2026 15:33): the page-local D74 checks, byte for byte
COPY supabase/functions/coverage-sweep/d74-proof.ts ./reader/
# Engine-V74-ReaderNormalisation: typed records with their holds (typed-candidate-v1), byte for byte
COPY supabase/functions/coverage-sweep/typed-candidates.ts ./reader/
# Untether-Core C1 (COORD-S1 UI-6 B): the generic read operations, parameterised only by reader rule keys
COPY cloudflare/reader-burst/container/ops/op-contract.ts cloudflare/reader-burst/container/ops/op-fee-schedule-block.ts cloudflare/reader-burst/container/ops/op-rows.ts cloudflare/reader-burst/container/ops/op-index.ts cloudflare/reader-burst/container/ops/op-term-date-join.ts cloudflare/reader-burst/container/ops/op-table.ts cloudflare/reader-burst/container/ops/op-term-row-deadline.ts cloudflare/reader-burst/container/ops/op-central-deadline.ts cloudflare/reader-burst/container/ops/op-page-text.ts cloudflare/reader-burst/container/ops/op-official-link.ts cloudflare/reader-burst/container/ops/op-accordion.ts cloudflare/reader-burst/container/ops/op-labelled-value.ts cloudflare/reader-burst/container/ops/op-pg-regex.ts cloudflare/reader-burst/container/ops/op-list.ts cloudflare/reader-burst/container/ops/op-json-rows.ts cloudflare/reader-burst/container/ops/op-band-ladder.ts cloudflare/reader-burst/container/ops/op-entry-cells.ts cloudflare/reader-burst/container/ops/op-pdf.ts cloudflare/reader-burst/container/ops/op-pdf-cell-grid.ts cloudflare/reader-burst/container/ops/op-html.ts cloudflare/reader-burst/container/ops/op-course-country-rows.ts cloudflare/reader-burst/container/ops/op-course-entry-rank.ts cloudflare/reader-burst/container/ops/op-entry-clause.ts ./reader/
# one rule for a printed range, shared by the operations that read an entry mark (s2269, s2272)
COPY cloudflare/reader-burst/container/ops/op-mark-range.ts ./reader/
# CF-247 s2277: the register code a page labels as its own (all.own_code_labels)
COPY cloudflare/reader-burst/container/ops/op-own-code-label.ts ./reader/
# CF-247 s2288: the own code and the registry code a course page prints as one pair (fees.schedule_own_code_page_patterns)
COPY cloudflare/reader-burst/container/ops/op-own-code-pair.ts ./reader/
# CF-247 s2332: one English score of a policy page, and what a course's own page says about English
COPY cloudflare/reader-burst/container/ops/op-english-policy.ts cloudflare/reader-burst/container/ops/op-english-policy-table.ts ./reader/
# CF-247 s2311: the rows a page prints about closing dates (intakes.term_row_layout, course_section_layout, central_term_layout)
COPY cloudflare/reader-burst/container/ops/op-closing-rows.ts ./reader/
COPY cloudflare/reader-burst/container/server.ts ./server.ts
# CF-247 s1999 Engine-ReaderImageBuildBinding: the image records the hash of its own reader code; /health reports it
RUN cat server.ts reader/*.ts | sha256sum | cut -c1-16 > code.sha
RUN deno cache --allow-import server.ts && chown -R deno:deno /app
USER deno
EXPOSE 8080
CMD ["run", "--cached-only", "--allow-net=0.0.0.0:8080", "--allow-read=/app", "--allow-env", "server.ts"]
