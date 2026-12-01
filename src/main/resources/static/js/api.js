// APIを呼ぶ共通部分。画面からは、fetch を直接呼ばず、必ずこの api() を通す。
// ここで次のことをまとめて行う:
//   1. トークンを Authorization ヘッダーに付ける
//   2. 通信が遅いとき(3秒)に「サーバーを起動しています」を出す。90秒で打ち切る
//   3. 返事が JSON でなくても(空・HTML・502など)壊れないよう、エラーを ApiError にそろえる
//   4. 401 を受けたら、トークンを捨てて、ログイン画面に戻す

import { showNotice, hideNotice } from './ui.js';

const TOKEN_KEY = 'accessToken';
const SLOW_MS = 3000;       // Render の無料枠は、止まったあとの再起動に1分ほどかかる
const TIMEOUT_MS = 90000;

// トークンは sessionStorage に置く(タブを閉じると消える)。
// localStorage より残る期間が短い。ただし、XSS で任意のJSが動くと、どちらも読み取られる。
// 使えない環境(プライベートモードなど)でも壊れないよう、メモリにも持つ。
let memoryToken = null;
export const session = {
  getToken() {
    try { return sessionStorage.getItem(TOKEN_KEY) ?? memoryToken; } catch { return memoryToken; }
  },
  setToken(token) {
    memoryToken = token;
    try { sessionStorage.setItem(TOKEN_KEY, token); } catch { /* メモリだけで続ける */ }
  },
  clear() {
    memoryToken = null;
    try { sessionStorage.removeItem(TOKEN_KEY); } catch { /* 何もしない */ }
  },
};

export class ApiError extends Error {
  constructor(status, message, errors = []) {
    super(message);
    this.status = status;   // 0 は「サーバーまで届かなかった」
    this.errors = errors;   // [{field, message}]
  }
}

let onUnauthorized = () => {};
export function setUnauthorizedHandler(handler) {
  onUnauthorized = handler;
}

let slowRequests = 0; // 「起動しています」を出している通信の数

// auth: false は、ログイン・登録用。ここでの 401 は「パスワードが違う」なので、ログイン画面に戻す処理はしない。
export async function api(method, path, { query, body, auth = true } = {}) {
  const headers = {};
  if (body !== undefined) headers['Content-Type'] = 'application/json';
  const token = session.getToken();
  if (auth && token) headers.Authorization = `Bearer ${token}`;

  const controller = new AbortController();
  const timeoutTimer = setTimeout(() => controller.abort(), TIMEOUT_MS);
  let slow = false;
  const slowTimer = setTimeout(() => {
    slow = true;
    slowRequests++;
    showNotice('サーバーを起動しています。最大1分ほどかかります');
  }, SLOW_MS);

  try {
    let res;
    try {
      res = await fetch(buildUrl(path, query), {
        method,
        headers,
        body: body === undefined ? undefined : JSON.stringify(body),
        signal: controller.signal,
      });
    } catch (e) {
      throw new ApiError(0, e.name === 'AbortError'
        ? '時間がかかりすぎています。しばらくしてから、もう一度お試しください'
        : 'サーバーに接続できません。ネットワークを確認してください');
    }

    const data = await readJson(res);
    if (res.ok) return data;

    if (res.status === 401 && auth) {
      session.clear();
      onUnauthorized();
    }
    throw new ApiError(res.status, errorMessage(res.status, data, auth), Array.isArray(data?.errors) ? data.errors : []);
  } finally {
    clearTimeout(timeoutTimer);
    clearTimeout(slowTimer);
    if (slow && --slowRequests === 0) hideNotice();
  }
}

function buildUrl(path, query) {
  const params = new URLSearchParams();
  for (const [key, value] of Object.entries(query ?? {})) {
    if (value !== undefined && value !== null && value !== '') params.set(key, value);
  }
  const qs = params.toString();
  return qs ? `${path}?${qs}` : path;
}

// 本文が空(204・401など)や、HTML(Renderの502など)でも、例外にしない。
async function readJson(res) {
  const text = await res.text();
  if (!text) return null;
  try { return JSON.parse(text); } catch { return null; }
}

function errorMessage(status, data, auth) {
  if (status === 401 && auth) return 'ログインの有効期限が切れました。もう一度ログインしてください';
  if (typeof data?.message === 'string' && data.message) return data.message;
  if (status === 401) return 'ログインに失敗しました';
  if (status === 403) return '権限がありません';
  if (status === 404) return '見つかりません';
  if (status === 502 || status === 503 || status === 504) {
    return 'サーバーを起動しています。少し待ってから、もう一度お試しください';
  }
  if (status >= 500) return 'サーバーでエラーが発生しました';
  return `通信に失敗しました(コード ${status})`;
}
