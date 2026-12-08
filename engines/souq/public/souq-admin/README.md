# SOUQ admin assets

Served by `Souq::Admin::AssetsController` from the same origin, so they fit
Mastodon's `'self'` CSP without touching `package.json` or Vite (design 6.5).

- `sortable.min.js`: SortableJS 1.15.7, MIT licence (`SORTABLE_LICENSE`),
  copied from the npm package `sortablejs@1.15.7`; only an `eslint-disable`
  comment line was added on top, so the upstream JS lint skips it.
- `admin.js`, `admin.css`: the SOUQ admin pages, written for this engine.
