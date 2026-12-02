import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, readdirSync, statSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { buildSite, findUnversionedImports, stampHtml, stampJs } from '../scripts/stamp-version.mjs';

test('stamp: versiona imports estáticos, de efecto y dinámicos, solo los relativos', () => {
  const source = [
    "import { a } from './a.js';",
    'import {\n  b,\n} from "../b.js";',
    "import './side.js';",
    "export { c } from './c.js';",
    "const m = await import('./views/x.js');",
    "import { s } from 'https://cdn.example/x.js';",
    "const t = 'texto from ./no-es-import';",
  ].join('\n');
  const out = stampJs(source, 'abc123');
  assert.match(out, /from '\.\/a\.js\?v=abc123'/);
  assert.match(out, /from "\.\.\/b\.js\?v=abc123"/);
  assert.match(out, /import '\.\/side\.js\?v=abc123'/);
  assert.match(out, /from '\.\/c\.js\?v=abc123'/);
  assert.match(out, /import\('\.\/views\/x\.js\?v=abc123'\)/);
  assert.match(out, /'https:\/\/cdn\.example\/x\.js'/);
  assert.deepEqual(findUnversionedImports(out), []);
});

test('stamp: index.html versiona recursos locales y deja intactos los externos y las anclas', () => {
  const html = [
    '<link rel="stylesheet" href="assets/css/base.css">',
    '<script src="https://cdn.jsdelivr.net/x.js" integrity="sha384-abc" crossorigin="anonymous"></script>',
    '<script type="module" src="src/main.js"></script>',
    '<a href="#/">inicio</a>',
  ].join('\n');
  const out = stampHtml(html, 'v9');
  assert.match(out, /href="assets\/css\/base\.css\?v=v9"/);
  assert.match(out, /src="src\/main\.js\?v=v9"/);
  assert.match(out, /src="https:\/\/cdn\.jsdelivr\.net\/x\.js"/);
  assert.match(out, /href="#\/"/);
});

test('stamp: rechaza versiones con caracteres peligrosos', () => {
  assert.throws(() => stampJs("import './a.js';", 'a"b'), /Versión no válida/);
  assert.throws(() => stampHtml('', '../x'), /Versión no válida/);
});

test('buildSite: el sitio generado carga entero, sin imports sin versionar y con 404.html intacto', async () => {
  const out = mkdtempSync(join(tmpdir(), 'duoplay-site-'));
  try {
    buildSite({ outDir: out, version: 'test123' });
    const files = (dir) => readdirSync(dir).flatMap((n) => (statSync(join(dir, n)).isDirectory() ? files(join(dir, n)) : [join(dir, n)]));
    const modules = files(join(out, 'src')).filter((f) => f.endsWith('.js') && !f.endsWith('main.js'));
    for (const file of modules) assert.deepEqual(findUnversionedImports(readFileSync(file, 'utf8')), [], file);
    const failures = [];
    for (const file of modules) {
      try { await import(`${pathToFileURL(file).href}?v=test123`); } catch (error) { failures.push(`${file}: ${error.message}`); }
    }
    assert.deepEqual(failures, []);
    assert.equal(readFileSync(join(out, '404.html'), 'utf8'), readFileSync('404.html', 'utf8'));
    assert.match(readFileSync(join(out, 'index.html'), 'utf8'), /src="src\/main\.js\?v=test123"/);
    assert.ok(!readdirSync(out).includes('tests'));
  } finally {
    rmSync(out, { recursive: true, force: true });
  }
});

test('withModuleVersion: el recurso hereda la versión del módulo (y no añade nada en local)', async () => {
  const { withModuleVersion } = await import('../src/core/module-version.js');
  assert.equal(withModuleVersion(new URL('https://x.test/src/i18n/es.json'), 'https://x.test/src/main.js?v=abc').href, 'https://x.test/src/i18n/es.json?v=abc');
  assert.equal(withModuleVersion(new URL('https://x.test/src/i18n/es.json'), 'https://x.test/src/main.js').href, 'https://x.test/src/i18n/es.json');
});
