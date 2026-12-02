import { avatarUrl } from '../services/avatars.js';

// Selector de avatares como grupo de radios nativos (accesible con teclado).
export function createAvatarPicker({ legend, keys, selected, labelFor, onChange }) {
  const fieldset = document.createElement('fieldset');
  fieldset.className = 'avatar-picker';
  const legendNode = document.createElement('legend');
  legendNode.className = 'field__label';
  legendNode.textContent = legend;

  const grid = document.createElement('div');
  grid.className = 'avatar-picker__grid';
  let current = selected ?? null;

  keys.forEach((key, index) => {
    const label = document.createElement('label');
    label.className = 'avatar-option';

    const input = document.createElement('input');
    input.type = 'radio';
    input.name = 'avatar';
    input.value = key;
    input.checked = key === current;
    input.addEventListener('change', () => {
      current = key;
      onChange?.(key);
    });

    const image = document.createElement('img');
    image.src = avatarUrl(key);
    image.alt = labelFor(index + 1);

    label.append(input, image);
    grid.append(label);
  });

  fieldset.append(legendNode, grid);
  return { element: fieldset, getValue: () => current };
}
