# Canonical landing

`home.html` and `canonical/` are a production export of the sibling
`thamani-landing` project, served by `PageController.home/2` for anonymous
visitors. The live hero, theme control, fonts and artwork ship locally.
Signed-in visitors still go to their portal dashboard.

Developer navigation is adapted to `/docs`; login and signup use this app.
Contact links use the app's existing `/contact` form. Documentation MCP
endpoints keep their configured service addresses.

To refresh from the canonical source:

1. In `thamani-landing`, run `pnpm build`.
2. Run `pnpm preview --port 4322` there.
3. In this repository, run `python scripts/sync_canonical_landing.py`.
   An optional first argument selects another source directory.
4. Stop preview when the export finishes.

The exporter copies only the public client build and materialises processed
images. It does not require the Astro server or CMS in production.
