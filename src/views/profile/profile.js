import { signOut } from '../../data/auth.repo.js';
import { fetchCountries, fetchLanguages } from '../../data/catalogs.repo.js';
import { fetchMyProfile, updateMyProfile } from '../../data/profiles.repo.js';
import { createNameFormatter, sortByLabel } from '../../i18n/names.js';
import { AVATAR_KEYS } from '../../services/avatars.js';
import { buildProfileChanges, isProfileComplete, suggestTimezone, timezoneOptions, validateProfileValues } from '../../services/profile-form.js';
import { profileErrorKey } from '../../services/profile-errors.js';
import { DISPLAY_NAME_MAX_LENGTH } from '../../services/validation.js';
import { createAvatar, updateAvatar } from '../../ui/avatar.js';
import { createAvatarPicker } from '../../ui/avatar-picker.js';
import { createField, createSelectField } from '../../ui/form-field.js';
import { createSubmitButton, setBusy } from '../../ui/form-helpers.js';
import { createNotice } from '../../ui/notice.js';
import { createDeleteAccountSection } from './delete-account.js';

function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

function browserTimezone() {
  return Intl.DateTimeFormat().resolvedOptions().timeZone;
}

function supportedTimezones() {
  return typeof Intl.supportedValuesOf === 'function' ? Intl.supportedValuesOf('timeZone') : [];
}

export function render({ t, locale, session, navigate, setNotice, consumeNotice, onProfileSaved }) {
  const view = element('div', 'profile');
  const title = element('h1', 'page-title', t('profile.title'));
  title.tabIndex = -1;
  view.append(title);

  const pending = consumeNotice();
  if (pending) view.append(createNotice(t(pending.key), pending.tone));

  const body = element('div', 'profile__body');
  body.append(createNotice(t('profile.loading'), 'info'));
  view.append(body);

  Promise.all([fetchMyProfile(session.userId), fetchLanguages(), fetchCountries()])
    .then(([profile, languages, countries]) => {
      if (!profile) throw new Error('Perfil inexistente');
      body.replaceChildren(...buildContent({ t, locale, session, navigate, setNotice, onProfileSaved, profile, languages, countries }));
    })
    .catch((error) => {
      console.error(error);
      body.replaceChildren(createNotice(t('profile.loadFailed'), 'warn'), createLogoutButton({ t, navigate }));
    });

  return view;
}

function createLogoutButton({ t, navigate }) {
  const button = element('button', 'button button--ghost button--block', t('auth.logout'));
  button.type = 'button';
  button.addEventListener('click', async () => {
    button.disabled = true;
    try {
      await signOut();
      navigate('/');
    } catch (error) {
      console.error(error);
      button.disabled = false;
    }
  });
  return button;
}

function buildContent({ t, locale, session, navigate, setNotice, onProfileSaved, profile: initialProfile, languages, countries }) {
  let profile = initialProfile;
  const names = createNameFormatter(locale);

  const incomplete = createNotice(t('profile.completeNotice'), 'info');
  incomplete.hidden = isProfileComplete(profile);

  const card = element('section', 'profile-card');
  const avatar = createAvatar({ avatarKey: profile.avatar_key, name: profile.display_name, size: 'lg' });
  const nameNode = element('p', 'profile-card__name', profile.display_name);
  const identity = element('div', 'profile-card__identity');
  identity.append(nameNode, element('p', 'profile-card__email', session.email ?? ''));
  card.append(avatar, identity);

  const form = element('form', 'form');
  form.noValidate = true;

  const picker = createAvatarPicker({
    legend: t('profile.avatar'),
    keys: AVATAR_KEYS,
    selected: profile.avatar_key,
    labelFor: (number) => t('profile.avatarOption', { number }),
    onChange: (key) => updateAvatar(avatar, { avatarKey: key, name: nameNode.textContent }),
  });

  const displayName = createField({
    id: 'profile-name', label: t('auth.register.displayName'), autocomplete: 'nickname',
    hint: t('auth.register.displayNameHint'), maxLength: DISPLAY_NAME_MAX_LENGTH, value: profile.display_name,
  });
  const country = createSelectField({
    id: 'profile-country', label: t('profile.country'), placeholder: t('profile.countryPlaceholder'),
    options: sortByLabel(countries.map(({ code }) => ({ value: code, label: names.country(code) })), locale),
    value: profile.country_code,
  });
  const languageOptions = sortByLabel(languages.map(({ code }) => ({ value: code, label: names.language(code) })), locale);
  const native = createSelectField({
    id: 'profile-native', label: t('profile.nativeLanguage'), placeholder: t('profile.languagePlaceholder'),
    options: languageOptions, value: profile.native_language,
  });
  const learning = createSelectField({
    id: 'profile-learning', label: t('profile.learningLanguage'), placeholder: t('profile.learningNone'),
    options: languageOptions, value: profile.learning_language,
  });

  const zone = suggestTimezone(profile.timezone, browserTimezone());
  const timezone = createSelectField({
    id: 'profile-timezone', label: t('profile.timezone'),
    hint: profile.timezone === 'UTC' ? t('profile.timezoneHint') : undefined,
    options: timezoneOptions(supportedTimezones(), profile.timezone, zone).map((value) => ({ value, label: value.replaceAll('_', ' ') })),
    value: zone,
  });

  const feedback = element('div', 'form__feedback');
  const saveLabel = t('profile.save');
  const submit = createSubmitButton(saveLabel);
  form.append(picker.element, displayName.element, country.element, native.element, learning.element, timezone.element, feedback, submit);

  const fields = { display_name: displayName, country_code: country, native_language: native, timezone };

  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    feedback.replaceChildren();
    const values = {
      display_name: displayName.input.value,
      avatar_key: picker.getValue(),
      country_code: country.select.value,
      native_language: native.select.value,
      learning_language: learning.select.value,
      timezone: timezone.select.value,
    };
    const errors = validateProfileValues(values);
    for (const [column, field] of Object.entries(fields)) field.setError(errors[column] ? t(errors[column]) : null);
    if (Object.keys(errors).length > 0) return;

    const changes = buildProfileChanges(profile, values);
    if (Object.keys(changes).length === 0) {
      feedback.replaceChildren(createNotice(t('profile.saved'), 'ok'));
      return;
    }

    setBusy(submit, true, saveLabel, t('profile.saving'));
    try {
      profile = await updateMyProfile(session.userId, changes);
      onProfileSaved(profile);
      nameNode.textContent = profile.display_name;
      updateAvatar(avatar, { avatarKey: profile.avatar_key, name: profile.display_name });
      incomplete.hidden = isProfileComplete(profile);
      feedback.replaceChildren(createNotice(t('profile.saved'), 'ok'));
    } catch (error) {
      console.error(error);
      feedback.replaceChildren(createNotice(t(profileErrorKey(error)), 'warn'));
    } finally {
      setBusy(submit, false, saveLabel, t('profile.saving'));
    }
  });

  return [incomplete, card, form, createLogoutButton({ t, navigate }), createDeleteAccountSection({ t, session, navigate, setNotice })];
}
