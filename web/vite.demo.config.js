// Builds the online demo into demo-dist: the same pages, with the pretend server loaded first.
import base from './vite.config.js'

export default {
  ...base,
  plugins: [...base.plugins, {
    name: 'demo', transformIndexHtml: { order: 'pre', handler: (html) => html.replace('<script type="module"', '<script type="module" src="/demo/demo.js"></script>\n    <script type="module"') },
  }],
  build: { ...base.build, outDir: 'demo-dist' },
}
