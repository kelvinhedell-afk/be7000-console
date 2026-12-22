#!/usr/bin/env node
/**
 * BE7000 Console - static mobile preflight.
 *
 * Fast, browser-free, safe for every build. Inspects dist/ and src/ for the
 * mobile rules that are decidable without rendering:
 *
 *   1. meta viewport: present, width=device-width, viewport-fit=cover,
 *      and NOT user-scalable=no / maximum-scale=1 (breaks pinch-zoom a11y)
 *   2. touch readiness: viewport is not locked, touch handlers exist
 *   3. -webkit- prefix coverage actually emitted by autoprefixer
 *   4. browserslist targets: undefined targets silently change prefix output
 *   5. input font-size >= 16px on fields (iOS focus auto-zoom)
 *   6. 100vh usage (mobile URL-bar jump; prefer dvh/svh)
 *   7. -webkit-tap-highlight-color / text-size-adjust presence
 *
 * Exit codes: 0 pass | 1 a blocking issue was found | 2 tooling error
 */

import { readFile, readdir } from 'node:fs/promises'
import { existsSync } from 'node:fs'
import { join, dirname, extname } from 'node:path'

const argv = process.argv.slice(2)
if (argv.indexOf('-h') >= 0 || argv.indexOf('--help') >= 0) {
  process.stdout.write([
    'BE7000 Console - static mobile preflight',
    '',
    'USAGE',
    '  node scripts/mobile-preflight.mjs [options]',
    '',
    'OPTIONS',
    '  --root <dir>   Project root (default: parent of this script)',
    '  --json         Machine-readable JSON on stdout',
    '  --strict       Treat warnings as failures',
    '  -h, --help     This help',
    '',
    'Checks meta viewport, zoom locks, touch handlers, -webkit- prefix coverage,',
    'browserslist targets, input font-size (iOS auto-zoom), 100vh usage.',
    'Requires a prior build: run vite build first.',
    '',
    'EXIT CODES',
    '  0 pass   1 blocking issue found (or warning under --strict)   2 tooling error',
    ''
  ].join('\n'))
  process.exit(0)
}

const getArg = (name, fallback) => {
  const i = argv.indexOf(name)
  return i >= 0 && argv[i + 1] ? argv[i + 1] : fallback
}
const ROOT = getArg('--root', dirname(dirname(new URL(import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, '$1'))))
const AS_JSON = argv.indexOf('--json') >= 0
const STRICT = argv.indexOf('--strict') >= 0

const fails = []
const warns = []
const notes = []
const fail = (m) => fails.push(m)
const warn = (m) => warns.push(m)
const note = (m) => notes.push(m)

async function readText(p) {
  try { return await readFile(p, 'utf8') } catch (e) { return null }
}

async function walk(dir, exts, out) {
  let entries = []
  try { entries = await readdir(dir, { withFileTypes: true }) } catch (e) { return out }
  for (const e of entries) {
    const full = join(dir, e.name)
    if (e.isDirectory()) await walk(full, exts, out)
    else if (exts.indexOf(extname(e.name)) >= 0) out.push(full)
  }
  return out
}

/* ---------------------------------------------------------------- 1. viewport */
const htmlPath = join(ROOT, 'dist', 'index.html')
const html = await readText(htmlPath)
if (html === null) {
  console.error('No dist/index.html. Run the build first:\n  npx vite build')
  process.exit(2)
}

const mViewport = html.match(/<meta[^>]+name=["']viewport["'][^>]*>/i)
if (!mViewport) {
  fail('no <meta name="viewport"> in dist/index.html - mobile browsers fall back to a 980px layout viewport')
} else {
  const tag = mViewport[0]
  const contentM = tag.match(/content=["']([^"']*)["']/i)
  const content = contentM ? contentM[1] : ''
  note('viewport: ' + content)

  if (!/width\s*=\s*device-width/i.test(content)) {
    fail('meta viewport lacks width=device-width - the page will render at a desktop width and be shrunk')
  }
  if (!/initial-scale\s*=\s*1/i.test(content)) {
    warn('meta viewport lacks initial-scale=1')
  }
  if (!/viewport-fit\s*=\s*cover/i.test(content)) {
    warn('meta viewport lacks viewport-fit=cover - safe-area insets (notch) will not be usable')
  }
  if (/user-scalable\s*=\s*no/i.test(content)) {
    fail('meta viewport sets user-scalable=no - blocks pinch-zoom, an accessibility defect')
  }
  if (/maximum-scale\s*=\s*(1|1\.0)\b/i.test(content)) {
    fail('meta viewport sets maximum-scale=1 - blocks pinch-zoom, an accessibility defect')
  }
}

if (!/<html[^>]+lang=/i.test(html)) warn('html element has no lang attribute')

/* ------------------------------------------------------- 2. build artefacts */
const distAssets = await walk(join(ROOT, 'dist'), ['.css', '.js'], [])
const cssFiles = distAssets.filter((f) => extname(f) === '.css')
const jsFiles = distAssets.filter((f) => extname(f) === '.js')
if (!cssFiles.length) fail('no CSS emitted in dist/ - did the build run?')
const css = (await Promise.all(cssFiles.map(readText))).filter(Boolean).join('\n')
const js = (await Promise.all(jsFiles.map(readText))).filter(Boolean).join('\n')

/* --------------------------------------------------- 3. input font-size rule */
// iOS Safari zooms the viewport when a focused field's computed font-size is
// below 16px. Emitted rules under 16px that target fields are the source.
const fieldRules = []
const ruleRe = /([^{}]+)\{([^{}]*)\}/g
let m
while ((m = ruleRe.exec(css)) !== null) {
  const sel = m[1].trim()
  const body = m[2]
  if (!/\b(input|textarea|select)\b|\.input\b|\.field\b/i.test(sel)) continue
  const fs = body.match(/font-size\s*:\s*([0-9.]+)px/i)
  if (fs && parseFloat(fs[1]) < 16) {
    fieldRules.push({ sel: sel.slice(0, 120), fontSize: parseFloat(fs[1]) })
  }
}
if (fieldRules.length) {
  const worst = fieldRules.reduce((a, b) => (a.fontSize <= b.fontSize ? a : b))
  fail(fieldRules.length + ' CSS rule(s) set a field font-size below 16px (iOS focus auto-zoom), smallest ' +
    worst.fontSize + 'px in "' + worst.sel + '". Raise field font-size to >= 16px, e.g. ' +
    '.input { font-size: 16px } (visual size can be kept with padding/line-height).')
}

// source-level hint: fields exist at all
const srcFiles = await walk(join(ROOT, 'src'), ['.vue', '.js'], [])
let fieldCount = 0
for (const f of srcFiles) {
  const t = await readText(f)
  if (t) fieldCount += (t.match(/<(input|textarea|select)\b/gi) || []).length
}
if (fieldCount > 0 && fieldRules.length === 0) note(fieldCount + ' form field(s) in src, none below 16px - good')

/* ------------------------------------------------------ 4. webkit prefix audit */
const REQUIRED_PREFIXES = [
  { prop: 'text-size-adjust', why: 'prevents iOS text inflation' },
  { prop: 'tap-highlight-color', why: 'prevents grey flash on tap' },
  { prop: 'font-smoothing', why: 'consistent text weight on iOS/macOS' }
]
const present = new Set()
const preRe = /-webkit-([a-z-]+)/g
let pm
while ((pm = preRe.exec(css)) !== null) present.add(pm[1])
note('-webkit- properties emitted: ' + Array.from(present).sort().join(', '))

for (const r of REQUIRED_PREFIXES) {
  if (!present.has(r.prop)) {
    warn('no -webkit-' + r.prop + ' in the build (' + r.why + ')')
  }
}

/* ------------------------------------------------- 5. browserslist / autoprefix */
const pkgPath = join(ROOT, 'package.json')
const pkgText = await readText(pkgPath)
let pkg = null
try { pkg = JSON.parse(pkgText) } catch (e) { /* handled below */ }

const browserslistFile = existsSync(join(ROOT, '.browserslistrc'))
const hasBrowserslist = browserslistFile || (pkg && pkg.browserslist)
if (!hasBrowserslist) {
  warn('no browserslist config: autoprefixer falls back to its default targets, which are not pinned to ' +
    'the phones you support. Add a "browserslist" field, e.g. ["chrome >= 100", "ios_saf >= 15", "safari >= 15"].')
} else {
  note('browserslist: ' + (browserslistFile ? '.browserslistrc' : JSON.stringify(pkg.browserslist)))
}

const hasAutoprefixer = Boolean((pkg && pkg.devDependencies && pkg.devDependencies.autoprefixer) ||
  (pkg && pkg.dependencies && pkg.dependencies.autoprefixer))
if (!hasAutoprefixer) warn('autoprefixer is not a dependency - -webkit- prefixes will not be generated')

/* ------------------------------------------------------------- 6. 100vh usage */
const vhCount = (css.match(/100vh/g) || []).length
if (vhCount > 0) {
  warn(vhCount + ' use(s) of 100vh: on mobile 100vh includes the collapsible URL bar and causes layout jump. ' +
    'Prefer 100dvh with a 100vh fallback. Affects classes like h-[calc(100vh-140px)].')
}

/* -------------------------------------------------------- 7. touch readiness */
const touchHits = (js.match(/touchstart|touchmove|touchend|pointerdown|pointermove/g) || []).length
if (touchHits === 0) {
  warn('no touch/pointer handlers found in the bundle: interactive elements rely on click only')
} else {
  note('touch/pointer handler references in bundle: ' + touchHits)
}

// passive listeners: scroll performance on touch
if (/addEventListener\([^)]*(touchmove|touchstart)[^)]*\)/.test(js) && !/passive:\s*true/.test(js)) {
  warn('touch listeners without { passive: true } - these can block scrolling on mobile')
}

/* ---------------------------------------------------------------- reporting */
const ok = fails.length === 0 && (!STRICT || warns.length === 0)
if (AS_JSON) {
  process.stdout.write(JSON.stringify({ ok, fails, warns, notes }, null, 2) + '\n')
} else {
  if (fails.length) {
    console.log('BLOCKING (' + fails.length + ')')
    for (const f of fails) console.log('  x ' + f)
  }
  if (warns.length) {
    console.log((fails.length ? '\n' : '') + 'WARNINGS (' + warns.length + ')')
    for (const w of warns) console.log('  ! ' + w)
  }
  if (notes.length) {
    console.log('\nNOTES')
    for (const n of notes) console.log('  - ' + n)
  }
  console.log('\n' + (ok
    ? 'mobile preflight: PASS' + (fails.length ? '' : ' (' + warns.length + ' warning' + (warns.length === 1 ? '' : 's') + ')')
    : 'mobile preflight: FAIL'))
}

process.exitCode = ok ? 0 : 1
