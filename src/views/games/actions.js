import { abandonSession } from '../../data/games.repo.js';
import { gameErrorKey } from '../../services/game-state.js';
import { createNotice } from '../../ui/notice.js';
import { setBusy } from '../../ui/form-helpers.js';
import { button, element } from './dom.js';

const DEFAULT_KEYS = { button: 'games.abandon', confirm: 'games.abandonConfirm', yes: 'games.abandonYes', no: 'games.abandonNo', busy: 'games.abandoning', done: 'games.abandonedNotice' };

// Abandonar (o cancelar la invitación) con confirmación en línea. Sin XP ni penalización.
export function buildAbandon({ game, feedback, sessionId, keys = DEFAULT_KEYS }) {
  const { t } = game.context;
  const box = element('div', 'couple-confirm');
  const abandon = button(t(keys.button), 'button button--block button--ghost');
  const restore = () => { box.replaceChildren(); abandon.hidden = false; };
  abandon.addEventListener('click', () => {
    abandon.hidden = true;
    const question = element('p', 'couple-meta', t(keys.confirm));
    question.setAttribute('role', 'alert');
    const row = element('div', 'couple-confirm__buttons');
    const keep = button(t(keys.no), 'button button--ghost');
    const confirm = button(t(keys.yes), 'button');
    keep.addEventListener('click', restore);
    confirm.addEventListener('click', async () => {
      setBusy(confirm, true, t(keys.yes), t(keys.busy));
      keep.disabled = true;
      try {
        await abandonSession(sessionId);
        await game.refresh(keys.done);
      } catch (error) {
        console.error(error);
        feedback.replaceChildren(createNotice(t(gameErrorKey(error)), 'warn'));
        restore();
        if (error.reason === 'session_not_open') await game.refresh();
      }
    });
    row.append(keep, confirm);
    box.replaceChildren(question, row);
    keep.focus();
  });
  const wrap = element('div', 'games__body');
  wrap.append(abandon, box);
  return wrap;
}

export const LOBBY_ABANDON_KEYS = {
  button: 'games.live.cancelInvite', confirm: 'games.live.cancelConfirm', yes: 'games.live.cancelYes', no: 'games.live.cancelNo',
  busy: 'games.live.cancelling', done: 'games.live.cancelledNotice',
};
