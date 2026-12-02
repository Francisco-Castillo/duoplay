// Reglas de acceso por ruta. La decisión es pura; main.js la aplica.
// La autorización real de los datos la dan las políticas RLS: esto solo ordena la navegación.

export const ACCESS = Object.freeze({ PUBLIC: 'public', GUEST: 'guest', PRIVATE: 'private' });

export const LOGIN_PATH = '/login';
export const AUTHENTICATED_HOME = '/profile';

export function resolveAccess(route, sessionStatus) {
  if (!route) return { allowed: true };
  if (sessionStatus === 'loading') return { allowed: false, wait: true };
  if (route.access === ACCESS.PRIVATE && sessionStatus !== 'authenticated') {
    return { allowed: false, redirect: LOGIN_PATH };
  }
  if (route.access === ACCESS.GUEST && sessionStatus === 'authenticated') {
    return { allowed: false, redirect: AUTHENTICATED_HOME };
  }
  return { allowed: true };
}
