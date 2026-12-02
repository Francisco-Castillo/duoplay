// Prepara el sitio para publicarlo: copia los archivos de la app a una carpeta de salida y añade "?v=<versión>"
// a todos los módulos, hojas de estilo y recursos locales. Así cada despliegue invalida la caché del navegador y
// nunca se mezclan archivos viejos con nuevos (GitHub Pages no permite configurar cabeceras de caché).
// El código fuente no cambia: en local la app sigue funcionando sin este paso.
//
// Uso: node scripts/stamp-version.mjs <carpeta-de-salida> <versión>
import { cpSync, mkdirSync, readFileSync, readdirSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(fileURLToPath(import.meta.url), '..', '..');
const COPIED = ['index.html', '404.html', '.nojekyll', 'assets', 'src', 'config'];
const VERSION_PATTERN = /^[0-9A-Za-z._-]{1,64}$/;

// Especificadores relativos de: `from './x.js'`, `import './x.js'` e `import('./x.js')`.
const RELATIVE_IMPORT = /(\bfrom\s*|\bimport\s*\(?\s*)(['"])(\.{1,2}\/[^'"\n?#]+)\2/g;
// Recursos locales de index.html: <link href>, <script src> e <img src> (no http(s), no data:, no anclas).
const HTML_RESOURCE = /(<(?:link|script|img)\b[^>]*?\b(?:href|src)=)(["'])(?![a-z][a-z0-9+.-]*:|\/\/|#)([^"'?#]+)\2/gi;

function assertVersion(version) {
  if (!VERSION_PATTERN.test(version)) throw new Error(`Versión no válida: "${version}"`);
}

export function stampJs(source, version) {
  assertVersion(version);
  return source.replace(RELATIVE_IMPORT, (_all, head, quote, path) => `${head}${quote}${path}?v=${version}${quote}`);
}

export function stampHtml(html, version) {
  assertVersion(version);
  return html.replace(HTML_RESOURCE, (_all, head, quote, path) => `${head}${quote}${path}?v=${version}${quote}`);
}

// Especificadores relativos que siguen sin versión: debe devolver una lista vacía tras estampar.
export function findUnversionedImports(source) {
  const found = [];
  for (const match of source.matchAll(/(\bfrom\s*|\bimport\s*\(?\s*)(['"])(\.{1,2}\/[^'"\n]+)\2/g)) {
    if (!/\?v=[0-9A-Za-z._-]+$/.test(match[3])) found.push(match[3]);
  }
  return found;
}

function listFiles(dir) {
  return readdirSync(dir).flatMap((name) => {
    const path = join(dir, name);
    return statSync(path).isDirectory() ? listFiles(path) : [path];
  });
}

export function buildSite({ outDir, version, rootDir = ROOT }) {
  assertVersion(version);
  rmSync(outDir, { recursive: true, force: true });
  mkdirSync(outDir, { recursive: true });
  for (const entry of COPIED) cpSync(join(rootDir, entry), join(outDir, entry), { recursive: true });

  for (const file of listFiles(join(outDir, 'src'))) {
    if (!file.endsWith('.js')) continue;
    const stamped = stampJs(readFileSync(file, 'utf8'), version);
    const pending = findUnversionedImports(stamped);
    if (pending.length > 0) throw new Error(`Imports sin versionar en ${file}: ${pending.join(', ')}`);
    writeFileSync(file, stamped);
  }
  // 404.html no se toca: su CSP depende del hash exacto de su script.
  const indexPath = join(outDir, 'index.html');
  const index = stampHtml(readFileSync(indexPath, 'utf8'), version);
  if (!index.includes(`src/main.js?v=${version}`)) throw new Error('index.html: no se pudo versionar src/main.js');
  writeFileSync(indexPath, index);
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const [outDir, version] = process.argv.slice(2);
  if (!outDir || !version) {
    console.error('Uso: node scripts/stamp-version.mjs <carpeta-de-salida> <versión>');
    process.exit(2);
  }
  buildSite({ outDir: resolve(outDir), version });
  console.log(`Sitio generado en ${outDir} con versión ${version}`);
}
