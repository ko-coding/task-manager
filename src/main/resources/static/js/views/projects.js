import { api } from '../api.js';
import { el, fill, field, selectField, formMessage, clearErrors, showFormErrors, withBusy, formatDateTime, pager, errorBlock, recallMessage } from '../ui.js';

export function renderProjects(container) {
  const formBox = el('div');
  const list = el('div');
  let teamNames = new Map(); // teamId → チーム名(プロジェクトのレスポンスには、チームIDしかないため)

  // プロジェクトを削除したあとに、この画面へ戻ってきたときのメッセージ
  const returned = recallMessage();

  fill(container, el('h1', {}, 'プロジェクト'), returned && el('p', { class: 'flash', role: 'status' }, returned),
    formBox, el('h2', {}, '参加しているプロジェクト'), list);
  init();

  // チーム名は、一覧の表示と、作成フォームの選択肢の両方で使う。
  // (100チームを超える人は、選択肢に出ないチームがある。このアプリの範囲では、考えない)
  async function init() {
    try {
      const teams = await api('GET', '/api/teams', { query: { size: 100, sort: 'name' } });
      teamNames = new Map(teams.content.map((team) => [team.id, team.name]));
      fill(formBox, createCard(teams.content));
    } catch (err) {
      fill(formBox, errorBlock(err.message, init));
    }
    loadList(0);
  }

  async function loadList(pageNumber) {
    fill(list, el('p', { class: 'muted' }, '読み込み中…'));
    try {
      const res = await api('GET', '/api/projects', { query: { page: pageNumber, size: 20, sort: 'createdAt,desc' } });
      fill(list,
        res.content.length === 0
          ? el('p', { class: 'muted' }, 'まだプロジェクトがありません。上のフォームで作成してください。')
          : el('ul', { class: 'items' }, res.content.map(projectItem)),
        pager(res.page, loadList));
    } catch (err) {
      fill(list, errorBlock(err.message, () => loadList(pageNumber)));
    }
  }

  function projectItem(project) {
    return el('li', { class: 'item' },
      el('a', { class: 'item-title', href: `#/projects/${project.id}` }, project.name),
      project.description && el('div', {}, project.description),
      el('div', { class: 'meta' },
        `チーム: ${teamNames.get(project.teamId) ?? `ID ${project.teamId}`} / 作成: ${formatDateTime(project.createdAt)}`));
  }

  function createCard(teams) {
    if (teams.length === 0) {
      return el('section', { class: 'card' },
        el('h2', {}, 'プロジェクトを作る'),
        el('p', {}, 'プロジェクトは、チームの中に作ります。先に、', el('a', { href: '#/teams' }, 'チームを作成するか、参加してください'), '。'));
    }
    const team = selectField({ id: 'project-team', name: 'teamId', label: 'チーム', required: true,
      options: teams.map((t) => ({ value: t.id, label: t.name })) });
    const name = field({ id: 'project-name', name: 'name', label: 'プロジェクト名', required: true, maxlength: 128 });
    const description = field({ id: 'project-description', name: 'description', label: '説明(任意)', maxlength: 255 });
    const form = el('form', {}, formMessage(), team.root, name.root, description.root,
      el('div', { class: 'form-actions' }, el('button', { type: 'submit' }, 'プロジェクトを作成')));

    form.addEventListener('submit', (e) => {
      e.preventDefault();
      withBusy(form, async () => {
        clearErrors(form);
        try {
          const project = await api('POST', `/api/teams/${team.input.value}/projects`, {
            body: { name: name.input.value.trim(), description: description.input.value.trim() || undefined },
          });
          location.hash = `#/projects/${project.id}`;
        } catch (err) {
          showFormErrors(form, err);
        }
      });
    });
    return el('section', { class: 'card' }, el('h2', {}, 'プロジェクトを作る'), form);
  }
}
