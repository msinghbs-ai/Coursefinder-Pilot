# Batch 1 university mapping configuration (COORD-20261207-361)

One file per university: `<provider_id>.json`, a complete mapping (url_pattern, discovery, identity, page_view,
calendar periods with 2027 dates and evidence ids, intake and fee patterns or fee_bands, fee_page_year 2027).
On deploy each file is saved through `security.uni_adapter_mapping_save_v1` as a new draft version, then the
release runs the flow per university (page text, read, qualify, switch on, D74 admit, links current-year, publish).

Configuration only (C92). No university-specific code anywhere else.

## Files (exported 7 Dec 2026 15:40 AEDT by S2-Build, verbatim from the database; COORD-20261207-369)

Each file is the latest non-retired version's `mapping`, parsed and indented. Its canonical jsonb text hashes to the
sha256 below, which equals `encode(sha256(convert_to(mapping::text,'UTF8')),'hex')` in the database at export.

| Provider | File | Version | State | sha256 (first 12) |
|---|---|---|---|---|
| Australian University College of Divinity | 11e427cd-da7a-4f6f-b18a-99426b4d3b25.json | 2 | draft | e32ba716bb3d |
| Australian University of Theology | 95a1f220-4617-4ea1-81e5-b50debd72404.json | 2 | draft | c40edbb51956 |
| Australian Film Television and Radio School | ba4385a8-3d29-49ed-a779-ba30cb4b469f.json | 1 | draft | 5872aa20a2c5 |
| Excelsia University College | c537423d-028a-4b06-b135-003f2c6c393d.json | 1 | draft | 94e80a736bcc |
| Alphacrucis College | cb666a5e-3874-45b9-9e77-588cd9f750ab.json | 2 | draft | a447af6fd14b |
| National Institute of Dramatic Art | ec5e44d4-33c9-4d0f-89b1-02fce066d591.json | 2 | draft | 0c9dc5ae970a |
| Avondale University | fd815678-46ec-49f1-bcc4-ac9b5880d76c.json | 6 | draft | 86464697c2d1 |
| The University of Notre Dame Australia | dce54a01-39c1-4bdf-877d-b67da3afc81e.json | 5 | draft | 7a291072fcac |
| The University of Melbourne | de6d32b0-f91b-4dd0-a3da-a542f1aba5f2.json | 12 | draft | 6a69fc36e1b2 |

Not exported, because their latest version is already active (live): JCU v8, La Trobe v8, Moore v4, SAE v6, Canberra v5.

Loading rule for the deploy: a file whose canonical mapping equals the provider's latest non-retired version is not saved
again (no empty version); a changed file is saved as a new draft through `security.uni_adapter_mapping_save_v1`.
Lanes without push access hand their new drafts to S2-Build, who exports them here the same way.
