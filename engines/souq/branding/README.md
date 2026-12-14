# SUQ branding

Files here replace Mastodon's default images at the same path, at Docker build
time (`COPY engines/souq/branding/ /opt/mastodon/` in both the precompiler and
the final stage of the Dockerfile), so no upstream file is edited.

- `public/avatars/original/missing.png`: default avatar (400×400)
- `public/headers/original/missing.png`: default profile banner (1500×500)
- `public/oops.*`, `public/loading.*`: server error and loading pages
- `public/badge.png`, `public/web-push-icon_*.png`: push notification icons
- `app/javascript/images/preview.png`: server thumbnail (link previews, instance API)
- `app/javascript/icons/*`: favicons and app icons, generated from the SUQ logo (1024×1024)

Images designed with Gemini for ben (2026-12-14).
