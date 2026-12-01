import { api } from '../api.js';
import { el, fill, field, selectField, formMessage, clearErrors, showFormErrors, withBusy, pager, errorBlock, rememberMessage } from '../ui.js';

const STATUS_LABEL = { TODO: '未着手', IN_PROGRESS: '進行中', DONE: '完了' };
const SORT_OPTIONS = [
  { value: '', label: '作成日が新しい順' },
  { value: 'createdAt,asc', label: '作成日が古い順' },
  { value: 'dueDate,asc', label: '期限が近い順' },
  { value: 'dueDate,desc', label: '期限が遠い順' },
];
const PAGE_SIZE = 10;

// プロジェクトの画面。タスクの一覧・絞り込み・作成・編集・ステータス更新・削除と、
// プロジェクトの管理(作成者だけ。編集・削除・メンバーの追加と削除)。
// できない操作のボタンは出さない。ただし、最終的な権限の判断はサーバーが行う(403 / 404 も画面で扱う)。
export async function renderProject(container, ctx) {
  const { user, projectId } = ctx;
  const head = el('div');
  const body = el('div');
  const list = el('div');
  let filters = {};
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
  const isCreator = user.id === project.createdBy;
  const memberOptions = (first) => [{ value: '', label: first }, ...members.content.map((m) => ({ value: m.userId, label: m.name }))];

  fill(head,
    el('h1', {}, project.name),
    project.description && el('p', {}, project.description),
    el('p', { class: 'meta' }, `メンバー: ${members.content.map((m) => m.name).join('、')}`),
    isCreator && manageCard());

  const filterForm = createFilterForm();
  fill(body, createCard(), el('h2', {}, 'タスク'), filterForm, list);
  loadTasks(0);

  // ---- タスクの一覧 ----

  async function loadTasks(page) {
    const id = ++loadId;
    pageNumber = page;
    fill(list, el('p', { class: 'muted' }, '読み込み中…'));
    try {
      const res = await api('GET', `/api/projects/${projectId}/tasks`, {
        query: { page, size: PAGE_SIZE, ...filters },
      });
      if (id !== loadId) return;
      // 最後のページの最後の1件を消したときは、1つ前のページを出す
      if (res.content.length === 0 && page > 0) return loadTasks(page - 1);
      const filtered = Object.entries(filters).some(([key, value]) => key !== 'sort' && value);
      fill(list,
        res.content.length === 0
          ? el('p', { class: 'muted' }, filtered ? 'この条件のタスクはありません。' : 'まだタスクがありません。上のフォームで作成してください。')
          : el('ul', { class: 'items' }, res.content.map(taskItem)),
        pager(res.page, loadTasks));
    } catch (err) {
      if (id !== loadId) return;
      if (err.status === 400) {
        // 期間の指定の誤りなど。絞り込みのフォームに出す
        filterForm.querySelector('.form-message').textContent = err.message;
        fill(list);
      } else {
        fill(list, errorBlock(err.message, () => loadTasks(page)));
      }
    }
  }

  function createFilterForm() {
    const keyword = field({ id: 'filter-keyword', name: 'keyword', label: 'キーワード(タイトル)', type: 'search', maxlength: 128 });
    const status = selectField({
      id: 'task-filter',
      name: 'status',
      label: 'ステータス',
      options: [{ value: '', label: 'すべて' }, ...Object.entries(STATUS_LABEL).map(([value, label]) => ({ value, label }))],
    });
    const assignee = selectField({ id: 'filter-assignee', name: 'assignedTo', label: '担当者', options: memberOptions('すべて') });
    const from = field({ id: 'filter-from', name: 'dueDateFrom', label: '期限(から)', type: 'date' });
    const to = field({ id: 'filter-to', name: 'dueDateTo', label: '期限(まで)', type: 'date' });
    const sort = selectField({ id: 'filter-sort', name: 'sort', label: '並び順', options: SORT_OPTIONS });

    const form = el('form', {}, formMessage(), status.root, sort.root, keyword.root, assignee.root, from.root, to.root,
      el('div', { class: 'form-actions' },
        el('button', { type: 'submit' }, '絞り込む'),
        el('button', { type: 'button', class: 'secondary', onclick: () => { form.reset(); form.requestSubmit(); } }, '条件をクリア')));

    form.addEventListener('submit', (e) => {
      e.preventDefault();
      clearErrors(form);
      const data = Object.fromEntries(new FormData(form));
      filters = { status: data.status, assignedTo: data.assignedTo, keyword: data.keyword.trim(), dueDateFrom: data.dueDateFrom, dueDateTo: data.dueDateTo, sort: data.sort };
      loadTasks(0);
    });
    // 選ぶだけの項目は、選んだらすぐ反映する
    for (const input of [status.input, sort.input, assignee.input, from.input, to.input]) {
      input.addEventListener('change', () => form.requestSubmit());
    }
    return el('details', { class: 'filter-box', open: true }, el('summary', {}, '絞り込み・並び替え'), form);
  }

  // ---- タスク1件 ----

  function taskItem(task) {
    const li = el('li', { class: 'item', 'data-task-id': task.id });
    const message = el('p', { class: 'form-message', role: 'alert' });
    const canChangeStatus = user.id === task.createdBy || user.id === task.assignedTo;
    const isTaskCreator = user.id === task.createdBy;
    showView();
    return li;

    function showView() {
      let statusSelect = null;
      if (canChangeStatus) {
        statusSelect = el('select', {}, Object.entries(STATUS_LABEL).map(([value, label]) =>
          el('option', { value, selected: value === task.status }, label)));
        statusSelect.addEventListener('change', () => changeStatus(task, statusSelect, message));
      }
      message.textContent = '';
      fill(li,
        el('div', { class: 'item-title' }, task.title),
        task.description && el('div', {}, task.description),
        el('div', { class: 'meta' },
          `担当: ${task.assignedTo == null ? '未割り当て' : nameOf(task.assignedTo)} / 作成者: ${nameOf(task.createdBy)} / 期限: ${task.dueDate ?? 'なし'}`),
        el('div', { class: 'task-actions' },
          // 色だけで伝えない。ステータスは、文字でも出す
          el('span', { class: `badge status-${task.status}` }, `ステータス: ${STATUS_LABEL[task.status]}`),
          statusSelect && el('label', { class: 'inline-label' }, '変更 ', statusSelect),
          isTaskCreator && el('button', { type: 'button', class: 'secondary', onclick: showEdit }, '編集'),
          isTaskCreator && el('button', { type: 'button', class: 'danger', onclick: (e) => deleteTask(task, e.currentTarget, message) }, '削除')),
        message);
    }

    function showEdit() {
      fill(li, editForm(task, showView));
    }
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

  // 変えた項目だけを送る(PATCH)。省略 = 変更しない、null = 空にする(説明・担当者・期限)。
  // タイトルは、null にできない(必須)。何も変えていなければ、通信しない。
  function editForm(task, onCancel) {
    const suffix = `-${task.id}`;
    const title = field({ id: `edit-title${suffix}`, name: 'title', label: 'タイトル', required: true, maxlength: 128, value: task.title });
    const description = field({ id: `edit-description${suffix}`, name: 'description', label: '説明(空にすると消えます)', maxlength: 255, value: task.description ?? '' });
    const assignee = selectField({ id: `edit-assignee${suffix}`, name: 'assignedTo', label: '担当者', options: memberOptions('未割り当て') });
    assignee.input.value = task.assignedTo == null ? '' : String(task.assignedTo);
    const dueDate = field({ id: `edit-due${suffix}`, name: 'dueDate', label: '期限(空にすると消えます)', type: 'date', value: task.dueDate ?? '' });
    const form = el('form', {}, formMessage(), title.root, description.root, assignee.root, dueDate.root,
      el('div', { class: 'form-actions' },
        el('button', { type: 'submit' }, '保存'),
        el('button', { type: 'button', class: 'secondary', onclick: onCancel }, 'キャンセル')));

    form.addEventListener('submit', (e) => {
      e.preventDefault();
      withBusy(form, async () => {
        clearErrors(form);
        const patch = {};
        if (title.input.value !== task.title) patch.title = title.input.value.trim();
        if (description.input.value !== (task.description ?? '')) patch.description = description.input.value.trim() || null;
        const assignedTo = assignee.input.value === '' ? null : Number(assignee.input.value);
        if (assignedTo !== (task.assignedTo ?? null)) patch.assignedTo = assignedTo;
        if (dueDate.input.value !== (task.dueDate ?? '')) patch.dueDate = dueDate.input.value || null;
        if (Object.keys(patch).length === 0) {
          onCancel();
          return;
        }
        try {
          await api('PATCH', `/api/tasks/${task.id}`, { body: patch });
          await loadTasks(pageNumber);
        } catch (err) {
          showFormErrors(form, err);
        }
      });
    });
    return form;
  }

  // ---- タスクの作成 ----

  function createCard() {
    const title = field({ id: 'task-title', name: 'title', label: 'タイトル', required: true, maxlength: 128 });
    const description = field({ id: 'task-description', name: 'description', label: '説明(任意)', maxlength: 255 });
    const assignee = selectField({ id: 'task-assignee', name: 'assignedTo', label: '担当者(任意)', options: memberOptions('未割り当て') });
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

  // ---- プロジェクトの管理(作成者だけ) ----

  function manageCard() {
    const reload = () => renderProject(container, { ...ctx, openManage: true });
    const memberBox = el('div');
    const details = el('details', { class: 'card', open: ctx.openManage }, el('summary', {}, 'プロジェクトの管理(作成者のみ)'));

    const name = field({ id: 'project-edit-name', name: 'name', label: 'プロジェクト名', required: true, maxlength: 128, value: project.name });
    const description = field({ id: 'project-edit-description', name: 'description', label: '説明(空にすると消えます)', maxlength: 255, value: project.description ?? '' });
    const editForm = el('form', {}, formMessage(), name.root, description.root,
      el('div', { class: 'form-actions' }, el('button', { type: 'submit' }, '保存')));
    editForm.addEventListener('submit', (e) => {
      e.preventDefault();
      withBusy(editForm, async () => {
        clearErrors(editForm);
        const patch = {};
        if (name.input.value !== project.name) patch.name = name.input.value.trim();
        if (description.input.value !== (project.description ?? '')) patch.description = description.input.value.trim() || null;
        if (Object.keys(patch).length === 0) return;
        try {
          await api('PATCH', `/api/projects/${projectId}`, { body: patch });
          reload();
        } catch (err) {
          showFormErrors(editForm, err);
        }
      });
    });

    const deleteMessage = el('p', { class: 'form-message', role: 'alert' });
    async function deleteProject(e) {
      if (!window.confirm(`プロジェクト「${project.name}」を削除します。プロジェクトのタスクもすべて削除されます。元に戻せません。よろしいですか？`)) return;
      const button = e.currentTarget;
      button.disabled = true;
      deleteMessage.textContent = '';
      try {
        await api('DELETE', `/api/projects/${projectId}`);
        rememberMessage(`プロジェクト「${project.name}」を削除しました`);
        location.hash = '#/projects';
      } catch (err) {
        deleteMessage.textContent = err.message;
        button.disabled = false;
      }
    }

    fill(memberBox, el('h3', {}, 'メンバー'), memberList(reload), addMemberForm(reload));
    fill(details, el('summary', {}, 'プロジェクトの管理(作成者のみ)'),
      el('h3', {}, 'プロジェクトの情報'), editForm,
      memberBox,
      el('h3', {}, 'プロジェクトの削除'),
      el('button', { type: 'button', class: 'danger', onclick: deleteProject }, 'このプロジェクトを削除する'),
      deleteMessage);
    return details;
  }

  function memberList(reload) {
    return el('ul', { class: 'items' }, members.content.map((m) => {
      const message = el('p', { class: 'form-message', role: 'alert' });
      const removable = m.userId !== project.createdBy; // 作成者は、プロジェクトから外せない
      // タスクの行(.item)とは別の名前にする(画面の中で、行の数え間違いを避ける)
      return el('li', { class: 'member-row' },
        el('div', { class: 'item-title' }, m.name),
        el('div', { class: 'meta' }, m.userId === project.createdBy ? '作成者' : 'メンバー'),
        removable && el('button', {
          type: 'button',
          class: 'danger',
          onclick: async (e) => {
            if (!window.confirm(`${m.name}さんをプロジェクトから外します。担当しているタスクは、担当者なしになります。よろしいですか？`)) return;
            e.currentTarget.disabled = true;
            try {
              await api('DELETE', `/api/projects/${projectId}/members/${m.userId}`);
              reload();
            } catch (err) {
              message.textContent = err.message;
              e.currentTarget.disabled = false;
            }
          },
        }, '外す'),
        message);
    }));
  }

  // 追加できるのは、同じチームのメンバーだけ。チームのメンバー一覧から、まだ入っていない人を選ばせる。
  function addMemberForm(reload) {
    const box = el('div', {}, el('p', { class: 'muted' }, '追加できる人を読み込み中…'));
    api('GET', `/api/teams/${project.teamId}/members`, { query: { size: 100, sort: 'name' } }).then((res) => {
      const candidates = res.content.filter((m) => !memberNames.has(m.userId));
      if (candidates.length === 0) {
        fill(box, el('p', { class: 'muted' }, '追加できる人がいません(チームのメンバーは、全員が参加しています)。'));
        return;
      }
      const user_ = selectField({ id: 'add-member', name: 'userId', label: 'メンバーを追加', required: true,
        options: candidates.map((m) => ({ value: m.userId, label: m.name })) });
      const form = el('form', {}, formMessage(), user_.root,
        el('div', { class: 'form-actions' }, el('button', { type: 'submit' }, '追加する')));
      form.addEventListener('submit', (e) => {
        e.preventDefault();
        withBusy(form, async () => {
          clearErrors(form);
          try {
            await api('POST', `/api/projects/${projectId}/members`, { body: { userId: Number(user_.input.value) } });
            reload();
          } catch (err) {
            showFormErrors(form, err);
          }
        });
      });
      fill(box, form);
    }).catch((err) => fill(box, errorBlock(err.message)));
    return box;
  }
}
