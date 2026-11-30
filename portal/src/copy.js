// Words shown on screen. Example prompts are illustrations of how to type a search, not data: they carry no provider, fee or
// intake figure that the platform holds, so they never go stale against the catalogue.
export const EXAMPLE_PROMPTS = [
  'Master of Data Science with internship in Sydney or Brisbane',
  'Bachelor of Nursing in Melbourne under $40,000 per year',
  'Diploma of Business starting February, IELTS 6.0',
  'MBA in Canada with scholarships',
]

// s1472 (S6c screen part; S1-Portal-Admin-Config §25.3 item 2, decision P1): the line under every course search box. Fixed wording from the
// design; the guard that removes personal details before anything is embedded is the database's (security.portal_query_scrub_v1, S2-Build).
export const SEARCH_HELP = "Describe the course, not the student. Don't type names or contact details."
