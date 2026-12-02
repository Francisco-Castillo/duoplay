import { createIcon } from './icons.js';

// Tarjeta con icono, título y texto. `tone` ('solo' | 'shared') colorea el icono.
export function createCard({ icon, title, text, tone = 'solo' }) {
  const card = document.createElement('article');
  card.className = `card card--${tone}`;

  const badge = document.createElement('span');
  badge.className = 'card__icon';
  badge.append(createIcon(icon, { size: 22 }));

  const body = document.createElement('div');
  const heading = document.createElement('h3');
  heading.className = 'card__title';
  heading.textContent = title;
  const paragraph = document.createElement('p');
  paragraph.className = 'card__text';
  paragraph.textContent = text;
  body.append(heading, paragraph);

  card.append(badge, body);
  return card;
}
