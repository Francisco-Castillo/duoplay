import { fetchCountries } from '../../data/catalogs.repo.js';
import { fetchMyProfile } from '../../data/profiles.repo.js';
import { createCouple, fetchMyCouples, fetchPartnerProfile, joinCouple, leaveCouple, regenerateInvite, updateCoupleTimezone } from '../../data/couples.repo.js';
import { formatDate } from '../../i18n/format.js';
import { createNameFormatter } from '../../i18n/names.js';
import { coupleErrorKey, joinReasonKey } from '../../services/couple-errors.js';
import { COUPLE_STATUS, coupleSignature, isInviteExpired, selectCurrentCouple } from '../../services/couple-status.js';
import { formatInviteCode, isValidInviteCode, normalizeInviteCode } from '../../services/invite-code.js';
import { isProfileComplete, suggestTimezone, timezoneOptions } from '../../services/profile-form.js';
import { createAvatar } from '../../ui/avatar.js';
import { createField, createSelectField } from '../../ui/form-field.js';
import { createSubmitButton, setBusy } from '../../ui/form-helpers.js';
import { createNotice } from '../../ui/notice.js';

const POLL_INTERVAL_MS = 5000;
const KINDS = ['national', 'international'];
// Si el servidor dice que la pareja ya no está como se mostraba (la otra persona archivó), se vuelve a leer el estado.
const STALE_REASONS = ['no_active_couple', 'no_couple', 'no_pending_couple'];

function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

function button(label, className = 'button button--block') {
  const node = element('button', className, label);
  node.type = 'button';
  return node;
}

function supportedTimezones() {
  return typeof Intl.supportedValuesOf === 'function' ? Intl.supportedValuesOf('timeZone') : [];
}

export function render(context) {
  const { t } = context;
  const view = element('div', 'couple');
  const title = element('h1', 'page-title', t('couple.title'));
  title.tabIndex = -1;
  view.append(title);

  const body = element('div', 'couple__body');
  body.append(createNotice(t('couple.loading'), 'info'));
  view.append(body);

  createController({ context, view, body }).load();
  return view;
}

// Carga el estado, lo dibuja y, si hay una invitación pendiente, lo actualiza cada pocos segundos
// para notar que la otra persona se unió. La consulta se detiene sola al salir de la pantalla.
function createController({ context, view, body }) {
  const { t, session } = context;
  let timer = null;
  let signature = null;
  let transientNotice = null;

  const stopPolling = () => {
    clearTimeout(timer);
    timer = null;
  };

  async function readState() {
    const [profile, couples] = await Promise.all([fetchMyProfile(session.userId), fetchMyCouples()]);
    if (!profile) throw new Error('Perfil inexistente');
    const current = selectCurrentCouple(couples, session.userId);
    return { profile, current };
  }

  async function load() {
    stopPolling();
    try {
      const state = await readState();
      signature = coupleSignature(state.current);
      await draw(state);
      if (state.current.status === COUPLE_STATUS.PENDING) schedulePoll();
    } catch (error) {
      console.error(error);
      body.replaceChildren(createNotice(t('couple.loadFailed'), 'warn'));
    }
  }

  function schedulePoll() {
    stopPolling();
    timer = setTimeout(poll, POLL_INTERVAL_MS);
  }

  async function poll() {
    if (!view.isConnected) return;
    if (!document.hidden) {
      try {
        const state = await readState();
        if (!view.isConnected) return;
        if (coupleSignature(state.current) !== signature) return load();
      } catch (error) {
        console.error(error);
      }
    }
    schedulePoll();
  }

  const showNotice = (key, tone = 'ok') => { transientNotice = { key, tone }; };

  async function draw({ profile, current }) {
    const notices = [];
    if (transientNotice) {
      notices.push(createNotice(t(transientNotice.key), transientNotice.tone));
      transientNotice = null;
    }
    const actions = { reload: load, showNotice };
    if (current.status === COUPLE_STATUS.ACTIVE) {
      body.replaceChildren(...notices, await buildActive({ context, profile, current, actions }));
    } else if (current.status === COUPLE_STATUS.PENDING) {
      body.replaceChildren(...notices, buildPending({ context, profile, current, actions }));
    } else if (!isProfileComplete(profile)) {
      body.replaceChildren(...notices, buildIncompleteProfile(context));
    } else {
      body.replaceChildren(...notices, buildCreateForm({ context, profile, actions }), buildJoinForm({ context, actions }));
    }
  }

  return { load };
}

function buildIncompleteProfile({ t }) {
  const link = element('a', 'button button--block', t('couple.goToProfile'));
  link.href = '#/profile';
  return wrap(createNotice(t('couple.profileIncomplete'), 'info'), link);
}

function wrap(...children) {
  const node = element('div', 'couple__body');
  node.append(...children);
  return node;
}

function panel(titleText, text, shared = false) {
  const node = element('section', `couple-panel${shared ? ' couple-panel--shared' : ''}`);
  node.append(element('h2', 'couple-panel__title', titleText));
  if (text) node.append(element('p', 'couple-panel__text', text));
  return node;
}

// ---------------------------------------------------------------------------------------------
// Sin pareja: crear
// ---------------------------------------------------------------------------------------------
function buildKindChoice(t) {
  const group = element('fieldset', 'choice-group');
  group.append(element('legend', 'choice-group__legend', t('couple.kind.label')));
  const options = element('div', 'choice-group__options');
  for (const kind of KINDS) {
    const label = element('label', 'choice');
    const input = element('input');
    input.type = 'radio';
    input.name = 'couple-kind';
    input.value = kind;
    input.checked = kind === KINDS[0];
    label.append(input, element('span', 'choice__title', t(`couple.kind.${kind}`)), element('span', 'choice__hint', t(`couple.kind.${kind}Hint`)));
    options.append(label);
  }
  group.append(options);
  return { element: group, getValue: () => group.querySelector('input:checked').value };
}

function buildCreateForm({ context, profile, actions }) {
  const { t } = context;
  const section = panel(t('couple.create.title'), t('couple.create.text'));
  const form = element('form', 'form');
  form.noValidate = true;

  const kind = buildKindChoice(t);
  const zone = suggestTimezone(profile.timezone, Intl.DateTimeFormat().resolvedOptions().timeZone);
  const timezone = createSelectField({
    id: 'couple-timezone', label: t('couple.create.timezone'), hint: t('couple.create.timezoneHint'),
    options: timezoneOptions(supportedTimezones(), profile.timezone, zone).map((value) => ({ value, label: value.replaceAll('_', ' ') })),
    value: zone,
  });
  const feedback = element('div', 'form__feedback');
  const label = t('couple.create.submit');
  const submit = createSubmitButton(label);
  form.append(kind.element, timezone.element, feedback, submit);

  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    feedback.replaceChildren();
    setBusy(submit, true, label, t('couple.create.submitting'));
    try {
      await createCouple({ kind: kind.getValue(), timezone: timezone.select.value });
      await actions.reload();
    } catch (error) {
      console.error(error);
      feedback.replaceChildren(createNotice(t(coupleErrorKey(error)), 'warn'));
      setBusy(submit, false, label, t('couple.create.submitting'));
    }
  });

  section.append(form);
  return section;
}

// ---------------------------------------------------------------------------------------------
// Sin pareja: unirse con un código
// ---------------------------------------------------------------------------------------------
function buildJoinForm({ context, actions }) {
  const { t } = context;
  const section = panel(t('couple.join.title'), t('couple.join.text'));
  const form = element('form', 'form');
  form.noValidate = true;

  const code = createField({ id: 'couple-code', label: t('couple.join.code'), hint: t('couple.join.codeHint'), maxLength: 12 });
  code.input.autocomplete = 'off';
  code.input.autocapitalize = 'characters';
  code.input.spellcheck = false;
  const feedback = element('div', 'form__feedback');
  const label = t('couple.join.submit');
  const submit = createSubmitButton(label);
  form.append(code.element, feedback, submit);

  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    feedback.replaceChildren();
    // Un código mal escrito no se envía: cada intento fallido cuenta para el límite del servidor.
    if (!isValidInviteCode(code.input.value)) {
      code.setError(t('couple.join.codeInvalidFormat'));
      return;
    }
    code.setError(null);
    setBusy(submit, true, label, t('couple.join.submitting'));
    try {
      const result = await joinCouple(normalizeInviteCode(code.input.value));
      if (result.ok) {
        actions.showNotice('couple.joined');
        await actions.reload();
        return;
      }
      feedback.replaceChildren(createNotice(t(joinReasonKey(result.reason)), 'warn'));
      if (result.reason === 'already_in_couple') await actions.reload();
    } catch (error) {
      console.error(error);
      feedback.replaceChildren(createNotice(t(coupleErrorKey(error)), 'warn'));
    }
    setBusy(submit, false, label, t('couple.join.submitting'));
  });

  section.append(form);
  return section;
}

// ---------------------------------------------------------------------------------------------
// Pareja pendiente: código, copiar, regenerar y cancelar
// ---------------------------------------------------------------------------------------------
function buildPending({ context, profile, current, actions }) {
  const { t, locale } = context;
  const { couple } = current;
  const expired = isInviteExpired(couple);
  const section = panel(t('couple.pending.title'), t('couple.pending.text'), true);

  const code = element('p', `invite-code${expired ? ' invite-code--expired' : ''}`, formatInviteCode(couple.invite_code));
  code.setAttribute('aria-label', t('couple.pending.code'));
  const expires = formatDate(couple.invite_expires_at, locale, { timeZone: profile.timezone, dateStyle: 'medium', timeStyle: 'short' });
  const meta = element('p', 'couple-meta', `${t(`couple.kind.${couple.kind}`)} · ${couple.timezone.replaceAll('_', ' ')} · ${t('couple.pending.expires', { date: expires })}`);
  const feedback = element('div', 'form__feedback');
  section.append(code, meta);
  if (expired) section.append(createNotice(t('couple.pending.expired'), 'warn'));
  section.append(createNotice(t('couple.pending.waiting'), 'info'), feedback);

  const list = element('div', 'couple-actions');
  const copy = button(t('couple.pending.copy'));
  copy.disabled = expired;
  copy.addEventListener('click', async () => {
    try {
      await navigator.clipboard.writeText(formatInviteCode(couple.invite_code));
      feedback.replaceChildren(createNotice(t('couple.pending.copied'), 'ok'));
    } catch (error) {
      console.error(error);
      feedback.replaceChildren(createNotice(t('couple.pending.copyFailed'), 'warn'));
    }
  });

  const regenerate = button(t('couple.pending.regenerate'), 'button button--block button--ghost');
  regenerate.addEventListener('click', async () => {
    setBusy(regenerate, true, t('couple.pending.regenerate'), t('couple.pending.regenerating'));
    try {
      await regenerateInvite();
      actions.showNotice('couple.pending.regenerated');
      await actions.reload();
    } catch (error) {
      console.error(error);
      feedback.replaceChildren(createNotice(t(coupleErrorKey(error)), 'warn'));
      setBusy(regenerate, false, t('couple.pending.regenerate'), t('couple.pending.regenerating'));
    }
  });

  const cancelBox = element('div', 'couple-confirm');
  const cancel = button(t('couple.pending.cancel'), 'button button--block button--ghost');
  cancel.addEventListener('click', () => {
    cancel.hidden = true;
    cancelBox.replaceChildren(...buildLeaveConfirm({ t, actions, feedback, keys: LEAVE_KEYS.pending, restore: () => { cancelBox.replaceChildren(); cancel.hidden = false; } }));
    cancelBox.querySelector('button')?.focus();
  });

  list.append(copy, regenerate, cancel, cancelBox);
  section.append(list);
  return section;
}

const LEAVE_KEYS = {
  pending: { question: 'couple.pending.cancelConfirm', yes: 'couple.pending.cancelYes', no: 'couple.pending.cancelNo', busy: 'couple.pending.cancelling', done: 'couple.pending.cancelled' },
  active: { question: 'couple.active.archiveConfirm', yes: 'couple.active.archiveYes', no: 'couple.active.archiveNo', busy: 'couple.active.archiving', done: 'couple.active.archived' },
};

// Confirmación en línea para salir de la pareja (cancelar la invitación o archivar la pareja activa).
function buildLeaveConfirm({ t, actions, feedback, keys, restore }) {
  const question = element('p', 'couple-meta', t(keys.question));
  question.setAttribute('role', 'alert');
  const row = element('div', 'couple-confirm__buttons');
  const keep = button(t(keys.no), 'button button--ghost');
  const confirm = button(t(keys.yes), 'button');
  keep.addEventListener('click', restore);
  confirm.addEventListener('click', async () => {
    setBusy(confirm, true, t(keys.yes), t(keys.busy));
    keep.disabled = true;
    try {
      await leaveCouple();
      actions.showNotice(keys.done);
      await actions.reload();
    } catch (error) {
      console.error(error);
      feedback.replaceChildren(createNotice(t(coupleErrorKey(error)), 'warn'));
      if (STALE_REASONS.includes(error.reason)) return actions.reload();
      restore();
    }
  });
  row.append(keep, confirm);
  return [question, row];
}

// ---------------------------------------------------------------------------------------------
// Pareja activa: resumen, cambio de zona horaria y archivado
// ---------------------------------------------------------------------------------------------
async function buildActive({ context, profile, current, actions }) {
  const { t, locale } = context;
  const { couple } = current;
  const names = createNameFormatter(locale);
  const [partner, countries] = await Promise.all([
    current.partnerId ? fetchPartnerProfile(current.partnerId).catch((error) => { console.error(error); return null; }) : null,
    fetchCountries().catch(() => []),
  ]);
  const knownCountries = new Set(countries.map(({ code }) => code));

  const section = panel(t('couple.active.title'), t('couple.active.lead'), true);
  const members = element('div', 'couple-members');
  members.append(buildMember({ t, names, knownCountries, person: profile, suffix: t('couple.active.you') }));
  members.append(buildMember({ t, names, knownCountries, person: partner }));
  const since = formatDate(couple.activated_at, locale, { timeZone: couple.timezone, dateStyle: 'long' });
  section.append(members, element('p', 'couple-meta', `${t(`couple.kind.${couple.kind}`)} · ${t('couple.active.timezone')}: ${couple.timezone.replaceAll('_', ' ')} · ${t('couple.active.since', { date: since })}`));
  section.append(buildTimezoneForm({ t, couple, actions }), buildArchive({ t, actions }));
  return section;
}

function buildTimezoneForm({ t, couple, actions }) {
  const form = element('form', 'form couple-section');
  form.noValidate = true;
  const timezone = createSelectField({
    id: 'couple-active-timezone', label: t('couple.active.timezone'), hint: t('couple.active.timezoneHint'),
    options: timezoneOptions(supportedTimezones(), couple.timezone).map((value) => ({ value, label: value.replaceAll('_', ' ') })),
    value: couple.timezone,
  });
  const feedback = element('div', 'form__feedback');
  const label = t('couple.active.timezoneSave');
  const submit = createSubmitButton(label);
  form.append(timezone.element, feedback, submit);

  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    feedback.replaceChildren();
    if (timezone.select.value === couple.timezone) return;
    setBusy(submit, true, label, t('couple.active.timezoneSaving'));
    try {
      await updateCoupleTimezone(timezone.select.value);
      actions.showNotice('couple.active.timezoneSaved');
      await actions.reload();
    } catch (error) {
      console.error(error);
      feedback.replaceChildren(createNotice(t(coupleErrorKey(error)), 'warn'));
      setBusy(submit, false, label, t('couple.active.timezoneSaving'));
      if (STALE_REASONS.includes(error.reason)) await actions.reload();
    }
  });
  return form;
}

function buildArchive({ t, actions }) {
  const box = element('div', 'couple-section couple-actions');
  const feedback = element('div', 'form__feedback');
  const confirmBox = element('div', 'couple-confirm');
  const archive = button(t('couple.active.archive'), 'button button--block button--ghost');
  const restore = () => { confirmBox.replaceChildren(); archive.hidden = false; };
  archive.addEventListener('click', () => {
    archive.hidden = true;
    confirmBox.replaceChildren(...buildLeaveConfirm({ t, actions, feedback, keys: LEAVE_KEYS.active, restore }));
    confirmBox.querySelector('button')?.focus();
  });
  box.append(element('p', 'couple-meta', t('couple.active.archiveText')), feedback, archive, confirmBox);
  return box;
}

function buildMember({ t, names, knownCountries, person, suffix }) {
  const row = element('div', 'couple-member');
  if (!person) {
    row.append(createAvatar({ name: '?', size: 'md' }), element('p', 'couple-member__name', t('couple.active.partnerUnknown')));
    return row;
  }
  const text = element('div');
  text.append(element('p', 'couple-member__name', suffix ? `${person.display_name} (${suffix})` : person.display_name));
  if (person.country_code && knownCountries.has(person.country_code)) text.append(element('p', 'couple-member__detail', names.country(person.country_code)));
  row.append(createAvatar({ avatarKey: person.avatar_key, name: person.display_name, size: 'md' }), text);
  return row;
}
