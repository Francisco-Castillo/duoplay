// Aviso en línea. tone: 'ok' | 'warn' | 'info'. 'warn' se anuncia como alerta a lectores de pantalla.

export function createNotice(message, tone = 'info') {
  const node = document.createElement('p');
  node.className = `notice notice--${tone}`;
  node.setAttribute('role', tone === 'warn' ? 'alert' : 'status');
  node.textContent = message;
  return node;
}
