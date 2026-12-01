import { api } from '../api.js';
import { el, fill, field, selectField, formMessage, clearErrors, showFormErrors, withBusy, pager, errorBlock } from '../ui.js';

const STATUS_LABEL = { TODO: '未着手', IN_PROGRESS: '進行中', DONE: '完了' };
const PAGE_SIZE = 10;

// プロジェクトの画面。タスクの一覧・作成・ステータス更新・削除。
// できない操作のボタンは出さない。ただし、最終的な権限の判断はサーバーが行う(403 / 404 も画面で扱う)。
export async function renderProject(container, ctx) {
  const { user, projectId } = ctx;
  const head = el('div');
  const body = el('div');
  const list = el('div');
  let statusFilter = '';
  let pageNumber = 0;
  let loadId = 0; // 絞り込みを素早く切り替えたとき、古い返事で上書きしないための番号

  fill(container, el('p', {}, el('a', { href: '#/projects' }, '← プロジェクト一覧')), head, body);
  fill(head, el('p', { class: 'muted' }, '読み込み中…'));

  let project;
  let members;
  try {
    [project, members] = await Promise.all([
      api('GET', `/api/projects/${projectId}`),
      api('GET', `/api/projects/${projectId}/members`, { query: { size: 100, sort: 'name' } }),
    ]);
  } catch (err) {
    // 存在しないプロジェクトと、メンバーでないプロジェクトは、同じ 404(存在を漏らさない設計)
    fill(head, errorBlock(err.message, () => renderProject(container, ctx)));
    return;
  }

  // タスクの担当者・作成者はIDだけなので、メンバー一覧から名前を引く。
  // (100人を超えるプロジェクトでは、引けない人が出る。そのときはIDを出す)
  const memberNames = new Map(members.content.map((m) => [m.userId, m.name]));
  const nameOf = (id) => memberNames.get(id) ?? `ユーザーID ${id}`;

  fill(head,
    el('h1', {}, project.name),
    project.description && el('p', {}, project.description),
    el('p', { class: 'meta' }, `メンバー: ${members.content.map((m) => m.name).join('、')}`));

  const filter = selectField({
    id: 'task-filter',
    label: 'ステータスで絞り込み',
    options: [{ value: '', label: 'すべて' }, ...Object.entries(STATUS_LABEL).map(([value, label]) => ({ value, label }))],
  });
  filter.input.addEventListener('change', () => {
    statusFilter = filter.input.value;
    loadTasks(0);
  });

  fill(body, createCard(), el('h2', {}, 'タスク'), filter.root, list);
  loadTasks(0);

  async function loadTasks(page) {
    const id = ++loadId;
    pageNumber = page;
    fill(list, el('p', { class: 'muted' }, '読み込み中…'));
    try {
      const res = await api('GET', `/api/projects/${projectId}/tasks`, {
        query: { page, size: PAGE_SIZE, status: statusFilter || undefined },
      });
      if (id !== loadId) return;
      // 最後のページの最後の1件を消したときは、1つ前のページを出す
      if (res.content.length === 0 && page > 0) return loadTasks(page - 1);
      fill(list,
        res.content.length === 0
          ? el('p', { class: 'muted' }, statusFilter ? 'この条件のタスクはありません。' : 'まだタスクがありません。上のフォームで作成してください。')
          : el('ul', { class: 'items' }, res.content.map(taskItem)),
        pager(res.page, loadTasks));
    } catch (err) {
      if (id === loadId) fill(list, errorBlock(err.message, () => loadTasks(page)));
    }
  }

  function taskItem(task) {
    const message = el('p', { class: 'form-message', role: 'alert' });
    const canChangeStatus = user.id === task.createdBy || user.id === task.assignedTo;
    const canDelete = user.id === task.createdBy;

    let statusSelect = null;
    if (canChangeStatus) {
      statusSelect = el('select', {}, Object.entries(STATUS_LABEL).map(([value, label]) =>
        el('option', { value, selected: value === task.status }, label)));
      statusSelect.addEventListener('change', () => changeStatus(task, statusSelect, message));
    }

    return el('li', { class: 'item' },
      el('div', { class: 'item-title' }, task.title),
      task.description && el('div', {}, task.description),
      el('div', { class: 'meta' },
        `担当: ${task.assignedTo == null ? '未割り当て' : nameOf(task.assignedTo)} / 作成者: ${nameOf(task.createdBy)} / 期限: ${task.dueDate ?? 'なし'}`),
      el('div', { class: 'task-actions' },
        // 色だけで伝えない。ステータスは、文字でも出す
        el('span', { class: `badge status-${task.status}` }, `ステータス: ${STATUS_LABEL[task.status]}`),
        statusSelect && el('label', { class: 'inline-label' }, '変更 ', statusSelect),
        canDelete && el('button', { type: 'button', class: 'danger', onclick: (e) => deleteTask(task, e.currentTarget, message) }, '削除')),
      message);
  }

  async function changeStatus(task, select, message) {
    message.textContent = '';
    select.disabled = true;
    try {
      await api('PATCH', `/api/tasks/${task.id}/status`, { body: { status: select.value } });
      await loadTasks(pageNumber);
    } catch (err) {
      select.value = task.status;
      message.textContent = err.message;
      select.disabled = false;
    }
  }

  async function deleteTask(task, button, message) {
    if (!window.confirm(`タスク「${task.title}」を削除します。よろしいですか？`)) return;
    message.textContent = '';
    button.disabled = true;
    try {
      await api('DELETE', `/api/tasks/${task.id}`);
      await loadTasks(pageNumber);
    } catch (err) {
      message.textContent = err.message;
      button.disabled = false;
    }
  }

  function createCard() {
    const title = field({ id: 'task-title', name: 'title', label: 'タイトル', required: true, maxlength: 128 });
    const description = field({ id: 'task-description', name: 'description', label: '説明(任意)', maxlength: 255 });
    const assignee = selectField({
      id: 'task-assignee',
      name: 'assignedTo',
      label: '担当者(任意)',
      options: [{ value: '', label: '未割り当て' }, ...members.content.map((m) => ({ value: m.userId, label: m.name }))],
    });
    const dueDate = field({ id: 'task-due', name: 'dueDate', label: '期限(任意)', type: 'date' });
    const form = el('form', {}, formMessage(), title.root, description.root, assignee.root, dueDate.root,
      el('div', { class: 'form-actions' }, el('button', { type: 'submit' }, 'タスクを作成')));

    form.addEventListener('submit', (e) => {
      e.preventDefault();
      withBusy(form, async () => {
        clearErrors(form);
        try {
          await api('POST', `/api/projects/${projectId}/tasks`, {
            body: {
              title: title.input.value.trim(),
              description: description.input.value.trim() || undefined,
              assignedTo: assignee.input.value ? Number(assignee.input.value) : undefined,
              dueDate: dueDate.input.value || undefined,
            },
          });
          form.reset();
          loadTasks(0);
        } catch (err) {
          showFormErrors(form, err);
        }
      });
    });
    return el('section', { class: 'card' }, el('h2', {}, 'タスクを作る'), form);
  }
}
