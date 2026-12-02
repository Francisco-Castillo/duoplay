// Estado de sesión en el store: { status, userId, email, recovery, available }.
// status: 'loading' | 'anonymous' | 'authenticated'. Nunca guarda contraseñas ni tokens.

export const initialSessionState = Object.freeze({
  status: 'loading',
  userId: null,
  email: null,
  recovery: false,
  available: true,
});

export function unavailableSession() {
  return { ...initialSessionState, status: 'anonymous', available: false };
}

// 'recovery' indica que la sesión viene de un enlace de recuperación de contraseña.
export function reduceAuthEvent(state, event, session) {
  let recovery = state.recovery;
  if (event === 'PASSWORD_RECOVERY') recovery = true;
  else if (event === 'USER_UPDATED' || event === 'SIGNED_OUT' || !session) recovery = false;

  return {
    ...state,
    status: session ? 'authenticated' : 'anonymous',
    userId: session?.user?.id ?? null,
    email: session?.user?.email ?? null,
    recovery,
  };
}

export function isSameSession(a, b) {
  return ['status', 'userId', 'email', 'recovery', 'available'].every((key) => a[key] === b[key]);
}

// Se suscribe ANTES de pedir la sesión: el evento PASSWORD_RECOVERY se emite durante la
// inicialización del cliente y una suscripción tardía no lo recibiría.
// El callback no llama a Supabase (hacerlo dentro de onAuthStateChange puede bloquear el cliente).
export async function startSession({ store, auth }) {
  const apply = (event, session) => {
    const current = store.get().session;
    const next = reduceAuthEvent(current, event, session);
    if (!isSameSession(current, next)) store.set({ session: next });
  };

  try {
    const unsubscribe = auth.onChange(apply);
    apply('INITIAL_SESSION', await auth.getSession());
    return unsubscribe;
  } catch (error) {
    console.error(error);
    store.set({ session: unavailableSession() });
    return () => {};
  }
}
