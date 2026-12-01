// 画面を作る小さな道具。
// ユーザーが入力した文字列(名前・タイトルなど)は、必ず createTextNode / textContent で入れる。
// innerHTML には入れない(入れると、文字列の中の <script> などが実行される = XSS)。

export function el(tag, props = {}, ...children) {
  const node = document.createElement(tag);
  for (const [key, value] of Object.entries(props)) {
    if (value === undefined || value === null || value === false) continue;
    if (key === 'class') node.className = value;
    else if (key.startsWith('on')) node.addEventListener(key.slice(2).toLowerCase(), value);
    else node.setAttribute(key, value === true ? '' : value);
  }
  append(node, children);
  return node;
}

// node の中身を、children に入れ替える。null / false は無視する。
// (node.replaceChildren(null) だと、文字の「null」が表示されてしまうので、こちらを使う)
export function fill(node, ...children) {
  node.replaceChildren();
  append(node, children);
}

// node の末尾に、children を足す。null / false は無視する(fill と同じ理由)。
export function add(node, ...children) {
  append(node, children);
}

function append(node, children) {
  for (const child of children) {
    if (child === undefined || child === null || child === false) continue;
    if (Array.isArray(child)) append(node, child);
    else if (child instanceof Node) node.append(child);
    else node.append(document.createTextNode(String(child)));
  }
}

// 日時はサーバーがUTCのISO形式で返す。表示は日本時間にする。
const dateTimeFormat = new Intl.DateTimeFormat('ja-JP', {
  timeZone: 'Asia/Tokyo',
  year: 'numeric', month: '2-digit', day: '2-digit',
  hour: '2-digit', minute: '2-digit',
});

export function formatDateTime(iso) {
  return iso ? dateTimeFormat.format(new Date(iso)) : '';
}

// 画面を移ったあとに、1回だけ出すメッセージ(「チームを削除しました」など)
let remembered = null;
export function rememberMessage(message) {
  remembered = message;
}
export function recallMessage() {
  const message = remembered;
  remembered = null;
  return message;
}

// 画面上部の通知(「サーバーを起動しています」など)
export function showNotice(message) {
  const notice = document.getElementById('notice');
  notice.textContent = message;
  notice.hidden = false;
}

export function hideNotice() {
  document.getElementById('notice').hidden = true;
}

// ラベル + 入力欄 + エラー表示の1組。入力欄の name は、APIのエラーの field と同じ名前にする。
export function field({ id, name = id, label, type = 'text', ...attrs }) {
  const errorId = `${id}-error`;
  const input = el('input', { id, name, type, 'aria-describedby': errorId, ...attrs });
  const root = el('div', { class: 'field' },
    el('label', { for: id }, label),
    input,
    el('div', { id: errorId, class: 'field-error' }));
  return { root, input };
}

// プルダウン版。options は [{ value, label }]。
export function selectField({ id, name = id, label, options, ...attrs }) {
  const errorId = `${id}-error`;
  const input = el('select', { id, name, 'aria-describedby': errorId, ...attrs },
    options.map((option) => el('option', { value: option.value }, option.label)));
  const root = el('div', { class: 'field' },
    el('label', { for: id }, label),
    input,
    el('div', { id: errorId, class: 'field-error' }));
  return { root, input };
}

// 読み込みに失敗したときの表示(メッセージ + 再読み込みボタン)
export function errorBlock(message, onRetry) {
  return el('div', {},
    el('p', { class: 'form-message', role: 'alert' }, message),
    onRetry && el('button', { type: 'button', class: 'secondary', onclick: onRetry }, '再読み込み'));
}

export function formMessage() {
  return el('p', { class: 'form-message', role: 'alert' });
}

export function clearErrors(form) {
  for (const input of form.querySelectorAll('[aria-invalid]')) input.removeAttribute('aria-invalid');
  for (const error of form.querySelectorAll('.field-error, .form-message')) error.textContent = '';
}

// APIのエラー(400の errors)は、項目の近くに出す。項目に結び付かないものは、フォームの上に出す。
export function showFormErrors(form, err) {
  const unplaced = [];
  for (const { field: name, message } of err.errors ?? []) {
    const input = form.elements[name];
    const box = input && document.getElementById(`${input.id}-error`);
    if (box) {
      box.textContent = message;
      input.setAttribute('aria-invalid', 'true');
    } else {
      unplaced.push(message);
    }
  }
  const message = form.querySelector('.form-message');
  if (message && (unplaced.length > 0 || !err.errors?.length)) {
    message.textContent = unplaced.length > 0 ? unplaced.join(' / ') : err.message;
  }
}

// 一覧の下のページ送り。page は API の { number, totalPages, totalElements }(number は0始まり)。
export function pager(page, onMove) {
  if (!page || page.totalPages <= 1) return null;
  return el('nav', { class: 'pager', 'aria-label': 'ページ送り' },
    el('button', { type: 'button', class: 'secondary', disabled: page.number <= 0, onclick: () => onMove(page.number - 1) }, '前へ'),
    el('span', {}, `${page.number + 1} / ${page.totalPages} ページ(全${page.totalElements}件)`),
    el('button', { type: 'button', class: 'secondary', disabled: page.number + 1 >= page.totalPages, onclick: () => onMove(page.number + 1) }, '次へ'));
}

// 通信中は、フォームのボタンを無効にして、二重送信を防ぐ。
export async function withBusy(form, task) {
  if (form.dataset.busy) return;
  form.dataset.busy = '1';
  const buttons = [...form.querySelectorAll('button')];
  for (const button of buttons) button.disabled = true;
  try {
    return await task();
  } finally {
    delete form.dataset.busy;
    for (const button of buttons) button.disabled = false;
  }
}
