import { GAMES } from '../../services/game-catalog.js';
import { GAME_REWARD_XP } from '../../services/game-state.js';
import { element } from './dom.js';

// Menú de juegos: una tarjeta por juego del catálogo. No lee datos: cada juego carga lo suyo al entrar.
export function render({ t }) {
  const view = element('div', 'games');
  const title = element('h1', 'page-title', t('games.title'));
  title.tabIndex = -1;
  const body = element('div', 'games__body');
  body.append(element('p', 'lead', t('games.hub.intro', { xp: GAME_REWARD_XP })));
  for (const game of GAMES) {
    const card = element('section', 'games-panel');
    const play = element('a', 'button button--block', t('games.hub.play'));
    play.href = `#${game.route}`;
    play.setAttribute('aria-label', `${t('games.hub.play')}: ${t(game.titleKey)}`);
    card.append(element('h2', 'games-panel__title', t(game.titleKey)), element('p', 'games-panel__text', t(game.textKey, { xp: GAME_REWARD_XP })), play);
    body.append(card);
  }
  view.append(title, body);
  return view;
}
