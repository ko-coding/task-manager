import { api } from '../api.js';
import { el, fill, add, field, formMessage, clearErrors, showFormErrors, withBusy, formatDateTime, pager, recallMessage } from '../ui.js';

const ROLE_LABEL = { OWNER: 'オーナー', MEMBER: 'メンバー' };

export function renderTeams(container) {
  // 作成直後のコードを出す場所。一覧を読み直しても消えないよう、一覧とは別の入れ物にする。
  const codeBox = el('div');
  const joinResult = el('p', { class: 'flash', role: 'status', hidden: true });
  const list = el('div');
  // チームの削除・退出のあとに、この画面へ戻ってきたときのメッセージ
  const returned = recallMessage();

  add(container,
    el('h1', {}, 'チーム'),
    returned && el('p', { class: 'flash', role: 'status' }, returned),
    codeBox,
    createForm(),
    joinForm(),
    el('h2', {}, '参加しているチーム'),
    list);
  loadList(0);

  async function loadList(pageNumber) {
    fill(list, el('p', { class: 'muted' }, '読み込み中…'));
    try {
      const res = await api('GET', '/api/teams', { query: { page: pageNumber, size: 20, sort: 'createdAt,desc' } });
      fill(list,
        res.content.length === 0
          ? el('p', { class: 'muted' }, 'まだチームがありません。上のフォームで作成するか、チームコードで参加してください。')
          : el('ul', { class: 'items' }, res.content.map(teamItem)),
        pager(res.page, loadList));
    } catch (err) {
      fill(list,
        el('p', { class: 'form-message', role: 'alert' }, err.message),
        el('button', { type: 'button', class: 'secondary', onclick: () => loadList(pageNumber) }, '再読み込み'));
    }
  }

  function teamItem(team) {
    return el('li', { class: 'item' },
      el('a', { class: 'item-title', href: `#/teams/${team.id}` }, team.name),
      team.description && el('div', {}, team.description),
      el('div', { class: 'meta' },
        `役割: ${ROLE_LABEL[team.role] ?? team.role} / 作成: ${formatDateTime(team.createdAt)}`));
  }

  function createForm() {
    const name = field({ id: 'team-name', name: 'name', label: 'チーム名', required: true, maxlength: 128 });
    const description = field({ id: 'team-description', name: 'description', label: '説明(任意)', maxlength: 255 });
    const form = el('form', {}, formMessage(), name.root, description.root,
      el('div', { class: 'form-actions' }, el('button', { type: 'submit' }, 'チームを作成')));

    form.addEventListener('submit', (e) => {
      e.preventDefault();
      withBusy(form, async () => {
        clearErrors(form);
        try {
          const res = await api('POST', '/api/teams', {
            body: { name: name.input.value.trim(), description: description.input.value.trim() || undefined },
          });
          form.reset();
          showCode(res.team, res.code);
          loadList(0);
        } catch (err) {
          showFormErrors(form, err);
        }
      });
    });
    return el('section', { class: 'card' }, el('h2', {}, 'チームを作る'), form);
  }

  // チームコードは、作成したこの1回しか返ってこない(サーバーにはハッシュしか残らない)。
  function showCode(team, code) {
    const input = el('input', { type: 'text', class: 'code', readonly: true, value: code, 'aria-label': 'チームコード' });
    const status = el('p', { role: 'status' });

    async function copy() {
      try {
        await navigator.clipboard.writeText(code);
        status.textContent = 'コピーしました';
      } catch {
        input.select();
        status.textContent = '自動でコピーできませんでした。選択されているコードを、手動でコピーしてください';
      }
    }

    function close() {
      if (window.confirm('閉じると、このコードは二度と表示できません。コピーして保管しましたか？')) {
        codeBox.replaceChildren();
      }
    }

    codeBox.replaceChildren(el('section', { class: 'card highlight' },
      el('h2', {}, `チーム「${team.name}」を作成しました`),
      el('p', {}, '下のチームコードを、参加してほしい人に伝えてください。'),
      el('p', { class: 'warning' }, 'このコードは、この1回しか表示されません。再表示できません。必ずコピーして保管してください。'),
      input,
      el('div', { class: 'form-actions' },
        el('button', { type: 'button', onclick: copy }, 'コピー'),
        el('button', { type: 'button', class: 'secondary', onclick: close }, '閉じる')),
      status));
    input.select();
  }

  function joinForm() {
    const code = field({ id: 'join-code', name: 'code', label: 'チームコード', required: true, autocomplete: 'off', autocapitalize: 'characters', spellcheck: 'false' });
    const form = el('form', {}, formMessage(), code.root,
      el('div', { class: 'form-actions' }, el('button', { type: 'submit' }, '参加する')));

    form.addEventListener('submit', (e) => {
      e.preventDefault();
      withBusy(form, async () => {
        clearErrors(form);
        joinResult.hidden = true;
        try {
          const team = await api('POST', '/api/teams/join', { body: { code: code.input.value } });
          form.reset();
          joinResult.textContent = `チーム「${team.name}」に参加しました`;
          joinResult.hidden = false;
          loadList(0);
        } catch (err) {
          showFormErrors(form, err);
        }
      });
    });
    return el('section', { class: 'card' }, el('h2', {}, 'チームコードで参加する'), joinResult, form);
  }
}
