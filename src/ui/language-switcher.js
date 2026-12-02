// Selector de idioma de interfaz (control segmentado). Delegado: no conoce el almacenamiento ni el store.

export function renderLanguageSwitcher(container, { supported, current, onSelect }) {
  container.replaceChildren(
    ...supported.map(({ code, short, label }) => {
      const button = document.createElement('button');
      button.type = 'button';
      button.className = 'segmented__option';
      button.textContent = short;
      button.lang = code;
      button.setAttribute('aria-label', label);
      button.setAttribute('aria-pressed', String(code === current));
      button.addEventListener('click', () => onSelect(code));
      return button;
    }),
  );
}
