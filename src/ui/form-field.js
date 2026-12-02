// Campos de formulario accesibles: etiqueta, ayuda opcional, error asociado y, en contraseñas, mostrar/ocultar.

function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

// Arma etiqueta + control + ayuda + error y enlaza aria-describedby / aria-invalid.
function assemble({ id, label, control, hint, rowExtras = [] }) {
  const wrapper = element('div', 'field');
  const labelNode = element('label', 'field__label', label);
  labelNode.htmlFor = id;

  const row = element('div', 'field__row');
  row.append(control, ...rowExtras);
  wrapper.append(labelNode, row);

  const describedBy = [];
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
  control.setAttribute('aria-describedby', describedBy.join(' '));

  function setError(message) {
    errorNode.textContent = message ?? '';
    errorNode.hidden = !message;
    control.setAttribute('aria-invalid', String(Boolean(message)));
  }

  return { element: wrapper, setError };
}

export function createField({ id, label, type = 'text', autocomplete, hint, maxLength, toggleLabels, value = '' }) {
  const input = element('input', 'field__input');
  input.id = id;
  input.name = id;
  input.type = type;
  input.required = true;
  input.value = value;
  if (autocomplete) input.autocomplete = autocomplete;
  if (maxLength) input.maxLength = maxLength;
  if (type === 'email') {
    input.inputMode = 'email';
    input.autocapitalize = 'none';
    input.spellcheck = false;
  }

  const rowExtras = [];
  if (type === 'password' && toggleLabels) {
    const toggle = element('button', 'field__toggle', toggleLabels.show);
    toggle.type = 'button';
    toggle.addEventListener('click', () => {
      const hidden = input.type === 'password';
      input.type = hidden ? 'text' : 'password';
      toggle.textContent = hidden ? toggleLabels.hide : toggleLabels.show;
    });
    rowExtras.push(toggle);
  }

  return { ...assemble({ id, label, control: input, hint, rowExtras }), input };
}

export function createTextareaField({ id, label, hint, maxLength, rows = 4 }) {
  const input = element('textarea', 'field__input field__input--multiline');
  input.id = id;
  input.name = id;
  input.rows = rows;
  input.required = true;
  if (maxLength) input.maxLength = maxLength;
  return { ...assemble({ id, label, control: input, hint }), input };
}

// options: [{ value, label }]. placeholder agrega una primera opción vacía.
export function createSelectField({ id, label, options, value = '', placeholder, hint }) {
  const select = element('select', 'field__input');
  select.id = id;
  select.name = id;
  if (placeholder) select.append(new Option(placeholder, ''));
  for (const option of options) select.append(new Option(option.label, option.value));
  select.value = value ?? '';

  return { ...assemble({ id, label, control: select, hint }), select };
}
