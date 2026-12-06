// Access › Sign-in & email: pure rules for the links, the Invite and Reset password emails, and the sender (no browser or network code).
// The server (public.admin_auth_template_settings_save, public.admin_email_delivery_save) checks all of this again; these mirror its
// checks so the screen says what is wrong before saving.
export const TEMPLATE_KINDS = [['invite', 'Invite'], ['recovery', 'Reset password']]
export const TOKENS = ['link', 'guide_link', 'user_email', 'user_name', 'role']
export const TOKEN_LABEL = { link: 'Sign-in link', guide_link: 'Guide link', user_email: 'Their email', user_name: 'Their name', role: 'Their role' }
export const SUBJECT_MAX = 200   // fixed: the server's subject bound
export const BODY_MAX = 30000    // fixed: the server's input-safety bound on one email
export const SENDER_MAX = 80     // fixed: the server's display-name bound

const esc = v => String(v ?? '').replace(/&/g, '&amp;').replace(/"/g, '&quot;').replace(/</g, '&lt;').replace(/>/g, '&gt;')

export const unknownTokens = text => [...new Set([...String(text || '').matchAll(/\{\{\s*([^{}]*?)\s*\}\}/g)].map(m => m[1]).filter(t => !TOKENS.includes(t)))]

// Sample values for the preview (a link that signs nobody in).
export const sampleValues = (siteUrl, guideLink) => ({
  link: `${String(siteUrl || '').replace(/\/+$/, '')}/#sample-sign-in-link`, guide_link: String(guideLink || ''),
  user_email: 'alex.nguyen@example.com', user_name: 'Alex Nguyen', role: 'Curator',
})
export const renderTemplate = (text, values) => String(text || '').replace(/\{\{\s*(link|guide_link|user_email|user_name|role)\s*\}\}/g, (_m, t) => esc(values[t]))

// The preview document: the saved body with sample values, drawn in a sandboxed frame that runs no script.
export const previewDoc = (body, values) => `<!doctype html><meta charset="utf-8"><body style="margin:0;padding:16px;font-family:system-ui,sans-serif">${renderTemplate(body, values)}</body>`

export const isHttps = url => /^https:\/\/[^\s<>"]+$/.test(String(url || ''))

export function linkProblems({ site_url: site, guide_link: guide }) {
  const out = []
  if (!/^https:\/\/[a-z0-9.-]+(:[0-9]+)?(\/[^\s<>"]*)?$/.test(String(site || '').trim()) || /supabase\.co/i.test(String(site || ''))) {
    out.push('The sign-in address must be an https address of the Admin (not a supabase.co address).')
  }
  if (!isHttps(String(guide || '').trim())) out.push('The guide link must be an https address.')
  return out
}

export function templateProblems(kind, t) {
  const name = kind === 'invite' ? 'Invite' : 'Reset password'
  const subject = String(t?.subject || '').trim()
  const body = String(t?.body || '')
  const out = []
  if (!subject || subject.length > SUBJECT_MAX || /[\r\n]/.test(subject)) out.push(`${name}: the subject must be one line of 1 to ${SUBJECT_MAX} characters.`)
  if (!body.trim() || body.length > BODY_MAX) out.push(`${name}: the body must be 1 to ${BODY_MAX.toLocaleString('en-AU')} characters.`)
  if (!/\{\{\s*link\s*\}\}/.test(body)) out.push(`${name}: the body must contain the sign-in link ({{link}}), or the person cannot sign in.`)
  if (/<\s*script/i.test(body)) out.push(`${name}: the body may not contain a script.`)
  const bad = unknownTokens(`${subject} ${body}`)
  if (bad.length) out.push(`${name}: unknown ${bad.length === 1 ? 'token' : 'tokens'} ${bad.map(b => `{{${b}}}`).join(', ')}.`)
  return out
}

export function deliveryProblems({ email_provider: provider, sender_name: sender, from_email: from }, newKey = '') {
  const out = []
  if (!['supabase', 'resend'].includes(provider)) out.push('Choose Supabase or Resend.')
  const s = String(sender || '').trim()
  if (!s || s.length > SENDER_MAX || /[<>"\r\n]/.test(s)) out.push(`The sender name is 1 to ${SENDER_MAX} characters, without < > or quotes.`)
  const f = String(from || '').trim().toLowerCase()
  if (f && !/^[^\s@<>"]+@[a-z0-9.-]+\.[a-z]{2,}$/.test(f)) out.push('The from email is not an email address.')
  if (provider === 'resend' && !f) out.push('Resend needs a from email on a domain verified in Resend.')
  const k = String(newKey || '').trim()
  if (k && !/^re_[A-Za-z0-9_-]{8,200}$/.test(k)) out.push('A Resend key begins re_ and holds only letters, digits, _ and -.')
  return out
}

export const reasonOk = text => String(text || '').trim().length >= 4

export const EVENT_LABEL = { auth_templates_save: 'Saved', auth_templates_sync: 'Copied to Supabase Auth', auth_template_test: 'Test email', email_delivery_save: 'Sender saved' }
