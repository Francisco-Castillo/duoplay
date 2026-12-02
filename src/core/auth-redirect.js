// Interpreta la URL con la que Supabase devuelve a la persona desde un correo.
// Éxito (PKCE): ?code=… en la query; supabase-js lo canjea al crear el cliente.
// Error (enlace vencido o ya usado): error_code en la query o en el fragmento (#error=…), que
// chocaría con el router por hash, por eso se interpreta y se limpia antes de iniciarlo.

export function parseAuthRedirect(search = '', hash = '') {
  const query = new URLSearchParams(search);
  const fragment = hash.startsWith('#/') ? new URLSearchParams() : new URLSearchParams(hash.replace(/^#/, ''));

  for (const params of [query, fragment]) {
    const code = params.get('error_code') ?? params.get('error');
    if (code) return { kind: 'error', code };
  }
  if (query.has('code')) return { kind: 'code' };
  return null;
}

// Deja la URL limpia (sin ?code ni #error) y con una ruta interna válida.
export function cleanAuthRedirectUrl(win = globalThis, hashPath = '') {
  const hash = hashPath ? `#${hashPath}` : win.location.hash.startsWith('#/') ? win.location.hash : '';
  win.history.replaceState(null, '', `${win.location.pathname}${hash}`);
}
