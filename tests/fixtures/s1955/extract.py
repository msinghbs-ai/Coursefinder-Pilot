# Guards: Engine-AdmissionDecisionConsolidation and Engine-NoDecisionRequeue (Platform Admin, 14 Dec 2026, PC-V73-20261214-25 and -26).
# CF-247 s1955 fixture: writes the "before" definitions (as live has them before s1955) from the repository's own migrations, unchanged:
# the s1954 tick and diagnosis, the s1954 trace table and writer, the D74 refusal reasons and the D74 build key. Prints them to stdout.
import re
import sys

ROOT = sys.argv[1]
M = ROOT + '/supabase/migrations/'


def read(name):
    with open(M + name, encoding='utf-8') as f:
        return f.read()


def fn(text, name):
    i = text.index('create or replace function ' + name)
    tag = re.search(r'\bas (\$[a-z]*\$)', text[i:], re.I).group(1)
    j = text.index(tag, i) + len(tag)
    k = text.index(tag, j) + len(tag)
    return text[i:text.index(';', k) + 1]


s1954 = read('20261217130000_cf247_s1954_engine_admission_stage_trace.sql')
out = [
    fn(read('20261215030000_cf247_d74_retry_after_hold_clears.sql'), 'security.d74_write_refusal_reasons_v1'),
    fn(read('20261214100000_cf247_gold1_d74_fast_candidates_judge_once.sql'), 'security.d74_build_key_v1'),
    s1954[s1954.index('create table if not exists pipeline.admit_stage_trace'):s1954.index('revoke all on table pipeline.admit_stage_trace')],
    fn(s1954, 'security.admit_stage_trace_v1'),
    fn(s1954, 'security.admit_ready_tick_v1'),
    fn(s1954, 'security.admission_item_diagnose_v1'),
]
sys.stdout.write('\n\n'.join(out) + '\n')
