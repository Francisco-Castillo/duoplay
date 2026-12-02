// Campo de formulario accesible: etiqueta, ayuda opcional, error asociado y, para contraseñas, mostrar/ocultar.

function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

export function createField({ id, label, type = 'text', autocomplete, hint, maxLength, toggleLabels }) {
  const wrapper = element('div', 'field');
  const labelNode = element('label', 'field__label', label);
  labelNode.htmlFor = id;

  const input = element('input', 'field__input');
  input.id = id;
  input.name = id;
  input.type = type;
  input.required = true;
  if (autocomplete) input.autocomplete = autocomplete;
  if (maxLength) input.maxLength = maxLength;
  if (type === 'email') {
    input.inputMode = 'email';
    input.autocapitalize = 'none';
    input.spellcheck = false;
  }

  const describedBy = [];
  const row = element('div', 'field__row');
  row.append(input);

  if (type === 'password' && toggleLabels) {
    const toggle = element('button', 'field__toggle', toggleLabels.show);
    toggle.type = 'button';
    toggle.addEventListener('click', () => {
      const hidden = input.type === 'password';
      input.type = hidden ? 'text' : 'password';
      toggle.textContent = hidden ? toggleLabels.hide : toggleLabels.show;
    });
    row.append(toggle);
  }

  wrapper.append(labelNode, row);

  if (hint) {
    const hintNode = element('p', 'field__hint', hint);
    hintNode.id = `${id}-hint`;
    describedBy.push(hintNode.id);
    wrapper.append(hintNode);
  }

  const errorNode = element('p', 'field__error');
  errorNode.id = `${id}-error`;
  errorNode.hidden = true;
  describedBy.push(errorNode.id);
  wrapper.append(errorNode);
  input.setAttribute('aria-describedby', describedBy.join(' '));

  function setError(message) {
    errorNode.textContent = message ?? '';
    errorNode.hidden = !message;
    input.setAttribute('aria-invalid', String(Boolean(message)));
  }

  return { element: wrapper, input, setError };
}
