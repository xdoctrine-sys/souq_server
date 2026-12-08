# SOUQ admin assets

Served by `Souq::Admin::AssetsController` from the same origin, so they fit
Mastodon's `'self'` CSP without touching `package.json` or Vite (design 6.5).

- `sortable-1.15.7.min.js.vendor`: SortableJS 1.15.7, MIT licence
  (`SORTABLE_LICENSE`), byte for byte the `Sortable.min.js` of the npm package
  `sortablejs@1.15.7`, served as `/admin/souq/assets/sortable.min.js`. The
  extension keeps the upstream JS lint and formatter away from it.
- `admin.js`, `admin.css`: the SOUQ admin pages, written for this engine.
