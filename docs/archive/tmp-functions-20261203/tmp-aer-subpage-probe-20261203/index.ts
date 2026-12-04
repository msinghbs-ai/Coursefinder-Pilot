// NEUTRALISED 3 Dec 2026 (S1-BrainMap-AER&SCh sub-page probe finished: 30 calls, 1,155 stored pages read, nothing written). On the S1 delete list: tmp-aer-subpage-probe-20261203. The MCP cannot delete functions.
Deno.serve(() => new Response(JSON.stringify({ error: "retired: AER sub-page probe finished 3 Dec 2026" }), { status: 410, headers: { "content-type": "application/json" } }));
