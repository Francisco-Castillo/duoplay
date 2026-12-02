import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync } from 'node:fs';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

// Cada módulo del frontend debe poder cargarse: un error de sintaxis o un import inexistente rompe la pantalla entera.
function listModules(dir) {
  return readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
    const path = join(dir, entry.name);
    if (entry.isDirectory()) return listModules(path);
    return entry.name.endsWith('.js') && entry.name !== 'main.js' ? [path] : [];
  });
}

test('todos los módulos de src/ se cargan sin errores', async () => {
  const failures = [];
  for (const file of listModules('src')) {
    try {
      await import(pathToFileURL(join(process.cwd(), file)).href);
    } catch (error) {
      failures.push(`${file}: ${error.message}`);
    }
  }
  assert.deepEqual(failures, []);
});
