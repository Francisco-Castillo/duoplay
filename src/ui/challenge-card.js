import { createIcon } from './icons.js';

// Tarjeta del reto del día. Coral: es del espacio compartido de la pareja.
// `large` muestra el texto completo del reto; sin él, solo el título (resumen del dashboard).
export function createChallengeCard({ t, info, large = false }) {
  const card = document.createElement('article');
  card.className = `challenge-card${large ? ' challenge-card--large' : ''}`;

  const head = document.createElement('div');
  head.className = 'challenge-card__head';
  const icon = document.createElement('span');
  icon.className = 'challenge-card__icon';
  icon.append(createIcon('challenges', { size: 22 }));
  const category = document.createElement('span');
  category.className = 'challenge-card__category';
  category.textContent = t(`challenges.category.${info.category}`);
  const reward = document.createElement('span');
  reward.className = 'challenge-card__reward';
  reward.textContent = t('challenges.reward', { xp: info.xpReward });
  head.append(icon, category, reward);

  const title = document.createElement('h2');
  title.className = 'challenge-card__title';
  title.textContent = info.title;
  card.append(head, title);

  if (large) {
    const body = document.createElement('p');
    body.className = 'challenge-card__body';
    body.textContent = info.body;
    card.append(body);
  }

  const status = document.createElement('p');
  status.className = `challenge-card__status challenge-card__status--${info.status}`;
  status.textContent = t(`challenges.status.${info.status}`);
  card.append(status);

  if (large) {
    const bonus = document.createElement('p');
    bonus.className = 'challenge-card__bonus';
    bonus.textContent = t(info.bonusEarned ? 'challenges.bonusEarned' : 'challenges.bonusHint', { xp: info.bonusXp });
    card.append(bonus);
  }
  return card;
}

