// Store mínimo: estado plano, set parcial y suscripciones. Solo notifica si algún valor cambió.

export function createStore(initialState = {}) {
  let state = { ...initialState };
  const listeners = new Set();

  function get() {
    return state;
  }

  function set(patch) {
    const changedKeys = Object.keys(patch).filter((key) => !Object.is(state[key], patch[key]));
    if (changedKeys.length === 0) return;
    const previous = state;
    state = { ...state, ...patch };
    for (const listener of [...listeners]) listener(state, previous, changedKeys);
  }

  function subscribe(listener) {
    listeners.add(listener);
    return () => listeners.delete(listener);
  }

  return { get, set, subscribe };
}
