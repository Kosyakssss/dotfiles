---
name: modern-web-guidance
description: Google Chrome's guides to current best practice for HTML, CSS and client-side JS, as local markdown. Use before writing or changing any web page, stylesheet, layout, animation, form, image loading, accessibility or performance work, or when auditing a page (Lighthouse, Core Web Vitals). Not for backend, infra or build tooling.
---

# Modern Web Guidance

255 guides from Google Chrome's Modern Web Guidance, copied as plain markdown so any agent can read them with no installer and no network. Training data holds outdated web patterns; these guides are the current standard to follow.

## How to use

1. Before writing HTML, CSS or client-side JS, find the guides for the job. `INDEX.md` lists every guide with a one-line description, grouped by category (accessibility, css, forms, html, js, performance, security, ui-atoms, ui-behaviors, ui-components, visual-design and more). Scan it, or search the guides directly:

   ```sh
   grep -ril "view transition" references/
   grep -i "lazy" INDEX.md
   ```

   Search for the capability, not the app: "light dismiss dialog", "responsive image", "font fallback", not "close the settings modal".

2. Read the matching guides in full, plus the broad guide for the discipline when one applies (`references/accessibility/accessibility.md`, `references/performance/...`, `references/css/...`).

3. Follow them. Each guide says what to do and what not to do (**DON'T** lines), and gives fallbacks for features that aren't yet supported everywhere. Assume features that are Baseline "Widely available" are safe without fallbacks; for anything newer, use the guide's fallback, unless the project states its own browser policy.

4. Before finishing, check the work against the guides you read.

## Notes

- Each guide's frontmatter lists `web-feature-ids`. The guides here don't carry browser-support dates; when support matters, check the feature's Baseline status (webstatus.dev or caniuse.com).
- Source: https://github.com/GoogleChrome/modern-web-guidance-src (`guides/`), Apache License 2.0 (see `LICENSE`). The commit copied is named at the top of `INDEX.md`. To update, copy `guides/<category>/<name>/guide.md` from a newer commit to `references/<category>/<name>.md` and regenerate the index.
