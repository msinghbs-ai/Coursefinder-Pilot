# Batch 1 university mapping configuration (COORD-20261207-361)

One file per university: `<provider_id>.json`, a complete mapping (url_pattern, discovery, identity, page_view,
calendar periods with 2027 dates and evidence ids, intake and fee patterns or fee_bands, fee_page_year 2027).
On deploy each file is saved through `security.uni_adapter_mapping_save_v1` as a new draft version, then the
release runs the flow per university (page text, read, qualify, switch on, D74 admit, links current-year, publish).

Configuration only (C92). No university-specific code anywhere else.
