// Router por hash (#/ruta). Funciona bajo cualquier subruta de hosting (p. ej. /duoplay/) porque
// el servidor solo ve la URL sin el fragmento. La lógica de coincidencia es pura y testeable.

export function parseHash(hash) {
  const raw = (hash ?? '').replace(/^#/, '');
  const [pathPart, queryPart = ''] = raw.split('?');
  let path = pathPart.startsWith('/') ? pathPart : `/${pathPart}`;
  if (path.length > 1) path = path.replace(/\/+$/, '');
  return { path, query: new URLSearchParams(queryPart) };
}

export function matchRoute(routes, path) {
  return Object.hasOwn(routes, path) ? { path, load: routes[path] } : null;
}

export function createRouter({ routes, onChange, win = globalThis }) {
  function resolve() {
    const { path, query } = parseHash(win.location.hash);
    onChange({ path, query, route: matchRoute(routes, path) });
  }

  function start() {
    win.addEventListener('hashchange', resolve);
    if (!win.location.hash) {
      win.location.replace('#/');
      return;
    }
    resolve();
  }

  function stop() {
    win.removeEventListener('hashchange', resolve);
  }

  return { start, stop };
}
