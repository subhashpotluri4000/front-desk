import { resolve } from 'node:path'
import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'

const page = (p) => resolve(import.meta.dirname, p)

export default defineConfig({
  plugins: [react()],
  build: { rolldownOptions: { input: { form: page('index.html'), inbox: page('inbox/index.html'), monitor: page('monitor/index.html') } } },
  server: { proxy: { '/api/enquiry': { target: 'http://localhost:5678', rewrite: () => '/webhook/frontdesk-enquiry' }, '/api/inbox/list': { target: 'http://localhost:5678', rewrite: () => '/webhook/frontdesk-inbox' }, '/api/inbox/decide': { target: 'http://localhost:5678', rewrite: () => '/webhook/frontdesk-decide' }, '/api/inbox/slots': { target: 'http://localhost:5678', rewrite: () => '/webhook/frontdesk-slots' }, '/api/monitor': { target: 'http://localhost:5678', rewrite: () => '/webhook/frontdesk-monitor' }, '/api/inbox/book': { target: 'http://localhost:5678', rewrite: () => '/webhook/frontdesk-book' } } },
})
