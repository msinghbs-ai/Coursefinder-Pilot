// NEUTRALISED 3 Dec 2026 (S1-BrainMap-AER&SCh pilot finished). On the S1 delete list: tmp-aer-pilot-20261203. The MCP cannot delete functions.
Deno.serve(() => new Response(JSON.stringify({ error: "retired: AER and scholarship pilot finished 3 Dec 2026" }), { status: 410, headers: { "content-type": "application/json" } }));
