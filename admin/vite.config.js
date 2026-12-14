import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'

// StudySearch Admin (s1700, D38): the new lightweight Admin, its own app and Worker (studysearch-admin), beside the current Admin in the
// repository root and the Portal in portal/. The current Admin is not changed by anything in this folder.
// s1948: the page names the commit it was built from (Cloudflare Workers Builds sets WORKERS_CI_COMMIT_SHA), so signed acceptance can show
// which revision is deployed. A local build says "local".
const commit = (process.env.WORKERS_CI_COMMIT_SHA || process.env.GITHUB_SHA || 'local').replace(/[^0-9a-z]/gi, '').slice(0, 40) || 'local'

export default defineConfig({
  plugins: [react(), {
    name: 'studysearch-build-commit',
    transformIndexHtml: (html) => html.replace('</head>', `    <meta name="studysearch-build" content="${commit}" />\n  </head>`),
  }],
  server: { port: 5175 },
})
