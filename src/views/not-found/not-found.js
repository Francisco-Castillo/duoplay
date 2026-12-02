export function render({ t }) {
  const view = document.createElement('div');
  view.className = 'not-found';

  const title = document.createElement('h1');
  title.className = 'page-title';
  title.tabIndex = -1;
  title.textContent = t('notFound.title');

  const text = document.createElement('p');
  text.className = 'lead';
  text.textContent = t('notFound.text');

  const back = document.createElement('a');
  back.className = 'button';
  back.href = '#/';
  back.textContent = t('notFound.back');

  view.append(title, text, back);
  return view;
}
