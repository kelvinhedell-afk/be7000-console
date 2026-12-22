# Mobile compatibility toolchain

Two tools, different jobs. Run the fast one on every build; run the slow one on
pull requests and before a release.

| Tool | Runtime | Needs a server / browser | Use it for |
|---|---|---|---|
| `mobile-preflight.mjs` | < 1s | no | static rules decidable from source + build output |
| `mobile-audit.mjs` | ~5-15s | yes (Chrome + preview) | real layout measurement and screenshots |

## Quick start

```bash
# 1. build
pnpm exec vite build

# 2. static checks (no browser)
node scripts/mobile-preflight.mjs
node scripts/mobile-preflight.mjs --json          # machine-readable
node scripts/mobile-preflight.mjs --strict        # warnings fail too

# 3. serve the build, then measure + screenshot
npx vite preview --port 4173 --strictPort --host 127.0.0.1
node scripts/mobile-audit.mjs --url http://127.0.0.1:4173
```

`npm run mobile:verify` chains the build and the preflight.

## What the preflight checks

Blocking:

- `<meta viewport>` present and contains `width=device-width`
- no `user-scalable=no` and no `maximum-scale=1` (both break pinch-zoom)
- no CSS rule putting a field font-size below 16px (iOS focus auto-zoom)

Warnings:

- `viewport-fit=cover` missing (notch / safe-area insets unusable)
- no `browserslist` config (autoprefixer targets unpinned)
- `100vh` usage (mobile URL-bar jump; prefer `dvh`)
- no `-webkit-text-size-adjust` / `-webkit-tap-highlight-color` / `-webkit-font-smoothing`
- no touch/pointer handlers, or touch listeners without `{ passive: true }`

## What the audit measures (per device x page)

- horizontal overflow of the document
- elements whose box extends past the viewport (with a CSS path)
- content silently clipped by `overflow: hidden` (unreachable, unscrollable)
- fields under 16px (iOS focus auto-zoom)
- tap targets under 44x44 CSS px
- meta viewport, DPR, and touch-event presence actually in effect

Exit codes: `0` pass, `1` checks failed, `2` tooling error.

## Devices

`iphone-se` `iphone-15` `pixel-7` `android-360` `ipad-mini` `desktop`

`desktop` is the baseline. If a page fails on a phone but passes on `desktop`,
that is a genuine mobile regression rather than a broken harness.

```bash
node scripts/mobile-audit.mjs --devices iphone-se --pages overview,containers --full
node scripts/mobile-audit.mjs --json --no-shots --devices android-360,iphone-se
```

## Extending

**Add a page.** `App.vue` has no router: navigation is a `ref` flipped by
sidebar buttons. The audit therefore clicks the nav button whose text matches
`PAGES[id]` in `mobile-audit.mjs`. Add the id and its Chinese label there.

**Add data.** `/api/*` responses live in the `MOCK` table. `Overview.vue` does
not use `/api` at all: it fetches `http://<hostname>:9002/cgi-bin/<name>`, so
those responses live in `CGI_MOCK`. Update `MOCK` whenever a page starts
depending on a new endpoint, otherwise it renders its empty/loading state.

**Login page.** `--pages login` audits the login form itself. It clears the
seeded token and reloads with `?audit_noseed=1`, which suppresses token seeding.

## Known limitations

- Chrome emulation is not Safari. It gets you viewport, DPR, UA and touch
  right, but it will not reproduce iOS-specific bugs (input auto-zoom without
  `maximum-scale`, momentum scroll, `position: fixed` + keyboard, safe-area
  insets). Confirm anything critical on a real iPhone.
- Screenshots are pixel baselines, not visual-diff assertions. A CSS change
  will legitimately move pixels; the measurement checks are the regression
  signal, the PNGs are for human review.
- `dist/` must exist and be current; the audit does not build.
