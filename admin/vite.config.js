import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'

// StudySearch Admin (s1700, D38): the new lightweight Admin, its own app and Worker (studysearch-admin), beside the current Admin in the
// repository root and the Portal in portal/. The current Admin is not changed by anything in this folder.
export default defineConfig({
  plugins: [react()],
  server: { port: 5175 },
})
