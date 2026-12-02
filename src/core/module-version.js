// En producción cada módulo se sirve con "?v=<commit>" (ver scripts/stamp-version.mjs). Los recursos que se
// piden en tiempo de ejecución (p. ej. los textos JSON) heredan esa misma versión para no quedar cacheados.
export function withModuleVersion(url, moduleUrl) {
  const versioned = new URL(url);
  versioned.search = new URL(moduleUrl).search;
  return versioned;
}
