import { createCard } from '../../ui/card.js';
import { createLogoMark } from '../../ui/logo.js';
import { render as renderDashboard } from './dashboard.js';

function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

function createLegendItem(tone, label) {
  const item = element('li', `legend__item legend__item--${tone}`);
  item.append(element('span', 'legend__dot'), element('span', '', label));
  return item;
}

function renderWelcome({ t }) {
  const view = element('div', 'home');

  const hero = element('section', 'hero');
  const mark = element('div', 'hero__mark');
  mark.append(createLogoMark({ size: 76 }));
  const title = element('h1', 'hero__title', t('app.name'));
  title.tabIndex = -1;
  hero.append(
    mark,
    title,
    element('p', 'hero__tagline', t('app.tagline')),
    element('p', 'pill', t('home.status')),
  );

  const legend = element('ul', 'legend');
  legend.append(createLegendItem('solo', t('home.legend.solo')), createLegendItem('shared', t('home.legend.shared')));

  const features = element('section', 'features');
  const cards = element('div', 'features__list');
  cards.append(
    createCard({ icon: 'challenges', tone: 'solo', title: t('home.features.challenges.title'), text: t('home.features.challenges.text') }),
    createCard({ icon: 'games', tone: 'solo', title: t('home.features.games.title'), text: t('home.features.games.text') }),
    createCard({ icon: 'progress', tone: 'shared', title: t('home.features.progress.title'), text: t('home.features.progress.text') }),
  );
  features.append(element('h2', 'section-title', t('home.features.heading')), cards);

  view.append(hero, legend, features);
  return view;
}

// Con sesión, el inicio es el dashboard; sin sesión, la bienvenida pública.
export function render(context) {
  return context.session.status === 'authenticated' ? renderDashboard(context) : renderWelcome(context);
}
