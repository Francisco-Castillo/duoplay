// Utilidades comunes de los formularios de autenticación.

export function createSubmitButton(label) {
  const button = document.createElement('button');
  button.type = 'submit';
  button.className = 'button button--block';
  button.textContent = label;
  return button;
}

// Desactiva el botón y cambia su texto mientras se espera al servidor (evita dobles envíos).
export function setBusy(button, busy, idleLabel, busyLabel) {
  button.disabled = busy;
  button.textContent = busy ? busyLabel : idleLabel;
}

export function createLink(href, text) {
  const link = document.createElement('a');
  link.className = 'text-link';
  link.href = href;
  link.textContent = text;
  return link;
}

export function createLinkRow(...links) {
  const row = document.createElement('p');
  row.className = 'link-row';
  row.append(...links);
  return row;
}
