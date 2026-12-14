# StudySearch Admin (new) — build and deploy

The new Admin app (`admin/`) is a Vite + React single-page app served by the Cloudflare Worker `studysearch-admin` (`wrangler.jsonc`: static assets from `./dist`, single-page fallback). It is built and deployed by Cloudflare Workers Builds on every merge to `main`, the same way the Portal (`portal/`, Worker `studysearch-portal`) is.

## Workers Builds settings (Cloudflare › Workers & Pages › studysearch-admin › Settings › Build)

| Setting | Value |
|---|---|
| Git repository | `msinghbs-ai/Coursefinder-Pilot` |
| Production branch | `main` |
| Root directory | `admin` |
| Build command | `npm run build` |
| Deploy command | `npx wrangler deploy` |
| Build watch paths (optional) | include `admin/*` |
| Non-production branch builds | off (pull requests are checked by the Pilot Frontend Build in GitHub) |

## Build variables (Settings › Build › Variables and secrets)

Both are public values, read at build time by Vite (`import.meta.env`). They must be **build** variables, not runtime variables.

| Name | Value |
|---|---|
| `VITE_SUPABASE_URL` | `https://fxcwkweaxjtknorudmwp.supabase.co` |
| `VITE_SUPABASE_PUBLISHABLE_KEY` | the project's publishable key (Supabase › Project settings › API keys) |
| `VITE_PILOT_ADMIN_URL` (optional, s1948) | the current Admin that interim links open; unset means `https://coursefinder-pilot.techm.workers.dev` |

No other secret is needed: the app signs in with Supabase and every read goes through the database's own role checks.

## Local

```
cd admin
npm install
cp .env.example .env.local   # then fill in the publishable key
npm run dev
```

Do not commit `package-lock.json` or `node_modules` (repository rule).

## Interim access to the current Admin (s1948)

A destination without a screen of its own here shows **Interim access**: one link that opens the matching screen of the current Admin
in a new tab (`src/lib/pilotAdmin.js`), or says that no matching screen exists in either Admin. It reads nothing and carries no control.
The Shell shows it only to a role that may open the destination, and the current Admin checks the role again. A link is never counted as
parity. Each build names its commit in `<meta name="studysearch-build">` (Workers Builds `WORKERS_CI_COMMIT_SHA`).
