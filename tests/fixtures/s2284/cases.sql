-- CF-247 s2284: security.intake_award_card_read_v1 on invented pages (run on a scratch PostgreSQL by the contract spec). Each row: name, expected state, expected wording or reason, answer.
with rule as (select '["start=^starts:", "code=^reg code:", "end=^more on fees$", "international=^reg code:", "domestic=^local code", "block=^awards$", "stop=^notes"]'::jsonb r),
     head as (select E'Welcome\nstarts whenever you like\nfor all students\n' h),
     dom as (select E'Awards\nDiploma of X\nStarts:\nApril\nMay\nLocal code 77\nMore on fees\nMasters of X\nStarts:\nApril\nLocal code 78\nMore on fees\nApply with local code\n' d),
     intl as (select E'Awards\nDiploma of X\n\r\nStarts:\n\r\nMarch\n\r\nJuly\nReg code: AAA1\nFees: 2020: 5\nMore on fees\nCertificate of X\nStarts:\nMarch\nReg code: AAA2\nMore on fees\nMasters of X\nStarts: March, July\nOctober\nNotes: June only by letter\nReg code:\n AAA3\nMore on fees\nThe end\n' i)
select t.name || '|' || t.want || '|' || t.says || '|' || (x.a->>'state') || '|' || coalesce(x.a->>'wording', x.a->>'reason', '')
  from rule, head, dom, intl cross join lateral (values
    ('own card, blank lines between the months', 'own', 'Starts: March July', h || d || i, 'AAA1', r),
    ('own card, one month: the neighbours'' months are not read', 'own', 'Starts: March', h || d || i, 'aaa2', r),
    ('own card, months on the label line, a stop line, the code on the next line', 'own', 'Starts: March, July October', h || d || i, 'AAA3', r),
    ('no card has the code', 'refuse', 'the page prints award cards and none has this course''s code', h || d || i, 'AAA9', r),
    ('part of a code is not the code', 'refuse', 'the page prints award cards and none has this course''s code', h || d || i, 'AAA', r),
    ('the same code in two cards with different months', 'refuse', 'this course''s code stands in 2 international cards', h || d || replace(i, 'AAA2', 'AAA1'), 'AAA1', r),
    ('the same code in a card and in one without its end', 'refuse', 'this course''s code stands in 2 international cards', h || d || i || E'Starts:\nJune\nReg code: AAA1\n', 'AAA1', r),
    ('own code only in a card of the domestic block', 'refuse', 'this course''s code stands only in a card that is not in the international block', h || replace(d, E'Masters of X\nStarts:\nApril\nLocal code 78', E'Masters of X\nStarts:\nApril\nReg code: AAA8') || i, 'AAA8', r),
    ('a domestic card with the same code does not count', 'own', 'Starts: March July', h || replace(d, 'Local code 78', E'Local code 78\nReg code: AAA1') || i, 'AAA1', r),
    ('words without a digit beside the code', 'own', 'Starts: March', h || d || replace(i, 'Reg code: AAA2', 'Reg code: AAA2 (full fee)'), 'AAA2', r),
    ('one line with two codes is neither of them', 'refuse', 'the page prints award cards and none has this course''s code', h || d || replace(i, 'Reg code: AAA2', 'Reg code: AAA2, AAA7'), 'AAA2', r),
    ('two codes in the own card', 'refuse', 'the card with this course''s code does not have exactly one start line, one code and an end', h || d || replace(i, 'Reg code: AAA2', E'Reg code: AAA2\nReg code: AAA7'), 'AAA2', r),
    ('two start lines in the own card', 'refuse', 'the card with this course''s code does not have exactly one start line, one code and an end', h || d || replace(i, 'Reg code: AAA2', E'Starts:\nMay\nReg code: AAA2'), 'AAA2', r),
    ('a card without its end runs into the next one', 'refuse', 'the card with this course''s code does not have exactly one start line, one code and an end', h || d || replace(i, E'AAA2\nMore on fees', 'AAA2'), 'AAA2', r),
    ('the domestic block alone', 'none', '', h || d, 'AAA1', r),
    ('cards without a code', 'none', '', h || d || E'Awards\nDiploma of X\nStarts:\nMarch\nMore on fees\n', 'AAA1', r),
    ('a page with a code line and no card', 'none', '', h || E'Reg code: AAA1\nApply\n', 'AAA1', r),
    ('no value in the key', 'none', '', h || d || i, 'AAA1', null::jsonb),
    ('an empty list', 'none', '', h || d || i, 'AAA1', '[]'::jsonb),
    ('no signed text', 'none', '', null, 'AAA1', r),
    ('the block''s heading shows the audience', 'own', 'Starts: March July', h || i, 'AAA1', '["start=^starts:", "code=^reg code:", "end=^more on fees$", "international=^awards$", "block=^awards$"]'::jsonb),
    ('nothing shows the international audience', 'refuse', 'this course''s code stands only in a card that is not in the international block', h || i, 'AAA1', '["start=^starts:", "code=^reg code:", "end=^more on fees$", "international=^overseas"]'::jsonb)
  ) t(name, want, says, txt, code, rl)
  cross join lateral (select security.intake_award_card_read_v1(t.txt, t.code, t.rl) a) x
union all
select 'rule: ' || w.want || '|' || w.want || '||' || coalesce(security.intake_award_cards_rule_v1(w.v)->>'problem', 'ok') || '|' from (values
    ('the part "end" is missing', '["start=^a", "code=^b", "international=^c"]'::jsonb),
    ('"stops=^a" must be written "part=regular expression" (start, code, end, international, domestic, block, stop)', '["stops=^a"]'::jsonb),
    ('"start=x*" matches an empty line', '["start=x*"]'::jsonb),
    ('ok', '["start=^a", "code=^b", "end=^d", "international=^c"]'::jsonb)) w(want, v);
