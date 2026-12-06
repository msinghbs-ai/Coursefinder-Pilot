// Plain-language errors for the new Admin's database calls. Pure: no browser or network code, so a spec can run it directly.
export class ApiError extends Error {
  constructor(kind, message, code = '') { super(message); this.kind = kind; this.code = code }
}

const PLATFORM_PREFIX = /^INVALID_INPUT:\s*/

export function toApiError(error) {
  const text = String(error?.message || '')
  const code = String(error?.code || '')
  // A screen built ahead of its backend: the RPC contract is with S1-Build, so the screen says so instead of failing.
  if (code === 'PGRST202' || code === '42883' || /could not find the function|schema cache/i.test(text)) {
    return new ApiError('missing', 'This screen is built, but its data is not switched on yet.', code)
  }
  if (PLATFORM_PREFIX.test(text)) return new ApiError('input', text.replace(PLATFORM_PREFIX, ''), code)
  if (code === '42501' || /permission denied|role required|not allowed|insufficient/i.test(text)) {
    return new ApiError('access', 'Your role does not include this. Ask the Platform Admin if you need it.', code)
  }
  if (code === '57014' || /statement timeout|canceling statement/i.test(text)) {
    return new ApiError('timeout', 'The database took too long to answer. Try again; if it keeps happening, tell the Platform Admin.', code)
  }
  if (/failed to fetch|network|load failed/i.test(text)) return new ApiError('network', 'We could not reach StudySearch. Check your connection and try again.', code)
  return new ApiError('failed', 'Something went wrong on our side. Please try again in a moment.', code)
}
