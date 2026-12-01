import { api } from '../api.js';
import { el, fill, add, field, selectField, formMessage, clearErrors, showFormErrors, withBusy, formatDateTime, pager, errorBlock, rememberMessage } from '../ui.js';

const ROLE_LABEL = { OWNER: 'オーナー', MEMBER: 'メンバー' };
const SORT_OPTIONS = [
  { value: '', label: '参加が早い順' },
  { value: 'name,asc', label: '名前順' },
];

// チームの画面。メンバー一覧・退出は、チームのメンバーなら誰でも。
// チームの編集・削除、メンバーの昇格・削除は OWNER だけ(できない操作のボタンは出さない。判断はサーバーが行う)。
export async function renderTeam(container, ctx) {
  const { user, teamId } = ctx;
  const head = el('div');
  const memberList = el('div');
  let sort = '';

  fill(container, el('p', {}, el('a', { href: '#/teams' }, '← チーム一覧')), head);
  fill(head, el('p', { class: 'muted' }, '読み込み中…'));

  let team;
  try {
    team = await api('GET', `/api/teams/${teamId}`);
  } catch (err) {
    // 存在しないチームと、メンバーでないチームは、同じ 404(存在を漏らさない設計)
    fill(head, errorBlock(err.message, () => renderTeam(container, ctx)));
    return;
  }
  const isOwner = team.role === 'OWNER';

  fill(head,
    el('h1', {}, team.name),
    team.description && el('p', {}, team.description),
    el('p', { class: 'meta' }, `あなたの役割: ${ROLE_LABEL[team.role] ?? team.role}`));

  const sortSelect = selectField({ id: 'member-sort', name: 'sort', label: '並び順', options: SORT_OPTIONS });
  sortSelect.input.addEventListener('change', () => {
    sort = sortSelect.input.value;
    loadMembers(0);
  });

  add(container,
    isOwner && manageCard(),
    el('h2', {}, 'メンバー'),
    sortSelect.root,
    memberList,
    leaveCard());
  loadMembers(0);

  // ---- メンバー一覧 ----

  async function loadMembers(page) {
    fill(memberList, el('p', { class: 'muted' }, '読み込み中…'));
    try {
      const res = await api('GET', `/api/teams/${teamId}/members`, { query: { page, size: 20, sort } });
      fill(memberList,
        el('ul', { class: 'items' }, res.content.map((m) => memberItem(m, page))),
        pager(res.page, loadMembers));
    } catch (err) {
      fill(memberList, errorBlock(err.message, () => loadMembers(page)));
    }
  }

  function memberItem(member, page) {
    const message = el('p', { class: 'form-message', role: 'alert' });
    const isMe = member.userId === user.id;
    // 自分は、ここでは外さない(下の「退出」を使う)。ロールは昇格(MEMBER → OWNER)だけで、降格はできない。
    const canManage = isOwner && !isMe;

    async function run(button, task) {
      message.textContent = '';
      button.disabled = true;
      try {
        await task();
        await loadMembers(page);
      } catch (err) {
        message.textContent = err.message;
        button.disabled = false;
      }
    }

    return el('li', { class: 'item' },
      el('div', { class: 'item-title' }, isMe ? `${member.name}(あなた)` : member.name),
      el('div', { class: 'meta' }, `役割: ${ROLE_LABEL[member.role] ?? member.role} / 参加: ${formatDateTime(member.joinedAt)}`),
      canManage && el('div', { class: 'task-actions' },
        member.role === 'MEMBER' && el('button', {
          type: 'button',
          class: 'secondary',
          onclick: (e) => {
            if (!window.confirm(`${member.name}さんをオーナーにします。オーナーに昇格すると、元のメンバーには戻せません。よろしいですか？`)) return;
            run(e.currentTarget, () => api('PATCH', `/api/teams/${teamId}/members/${member.userId}/role`, { body: { role: 'OWNER' } }));
          },
        }, 'オーナーにする'),
        el('button', {
          type: 'button',
          class: 'danger',
          onclick: (e) => {
            if (!window.confirm(`${member.name}さんをチームから外します。よろしいですか？`)) return;
            run(e.currentTarget, () => api('DELETE', `/api/teams/${teamId}/members/${member.userId}`));
          },
        }, 'チームから外す')),
      message);
  }

  // ---- 退出 ----

  function leaveCard() {
    const message = el('p', { class: 'form-message', role: 'alert' });
    async function leave(e) {
      if (!window.confirm(`チーム「${team.name}」から退出します。よろしいですか？`)) return;
      const button = e.currentTarget;
      button.disabled = true;
      message.textContent = '';
      try {
        await api('DELETE', `/api/teams/${teamId}/members/me`);
        rememberMessage(`チーム「${team.name}」から退出しました`);
        location.hash = '#/teams';
      } catch (err) {
        // 最後のオーナー、自分が作ったプロジェクトが残っている、など(422)
        message.textContent = err.message;
        button.disabled = false;
      }
    }
    return el('section', { class: 'card' },
      el('h2', {}, 'チームから退出する'),
      el('p', { class: 'muted' }, '最後のオーナーや、自分が作ったプロジェクトが残っている人は、退出できません。'),
      el('button', { type: 'button', class: 'danger', onclick: leave }, 'このチームから退出する'),
      message);
  }

  // ---- 編集・削除(OWNER だけ) ----

  function manageCard() {
    const name = field({ id: 'team-edit-name', name: 'name', label: 'チーム名', required: true, maxlength: 128, value: team.name });
    const description = field({ id: 'team-edit-description', name: 'description', label: '説明(空にすると消えます)', maxlength: 255, value: team.description ?? '' });
    const form = el('form', {}, formMessage(), name.root, description.root,
      el('div', { class: 'form-actions' }, el('button', { type: 'submit' }, '保存')));

    // 変えた項目だけを送る(PATCH)。省略 = 変更しない、null = 空にする。何も変えていなければ、通信しない。
    form.addEventListener('submit', (e) => {
      e.preventDefault();
      withBusy(form, async () => {
        clearErrors(form);
        const patch = {};
        if (name.input.value !== team.name) patch.name = name.input.value.trim();
        if (description.input.value !== (team.description ?? '')) patch.description = description.input.value.trim() || null;
        if (Object.keys(patch).length === 0) return;
        try {
          await api('PATCH', `/api/teams/${teamId}`, { body: patch });
          renderTeam(container, ctx);
        } catch (err) {
          showFormErrors(form, err);
        }
      });
    });

    const deleteMessage = el('p', { class: 'form-message', role: 'alert' });
    async function deleteTeam(e) {
      if (!window.confirm(`チーム「${team.name}」を削除します。チームのプロジェクトとタスクも、すべて削除されます。元に戻せません。よろしいですか？`)) return;
      const button = e.currentTarget;
      button.disabled = true;
      deleteMessage.textContent = '';
      try {
        await api('DELETE', `/api/teams/${teamId}`);
        rememberMessage(`チーム「${team.name}」を削除しました`);
        location.hash = '#/teams';
      } catch (err) {
        deleteMessage.textContent = err.message;
        button.disabled = false;
      }
    }

    return el('details', { class: 'card' },
      el('summary', {}, 'チームの管理(オーナーのみ)'),
      el('h3', {}, 'チームの情報'), form,
      el('h3', {}, 'チームの削除'),
      el('button', { type: 'button', class: 'danger', onclick: deleteTeam }, 'このチームを削除する'),
      deleteMessage);
  }
}
