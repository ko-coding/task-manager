// 入口。URLの # 以降(#/login など)を見て、表示する画面を切り替える。
// Spring Boot は、どのURLにも index.html を返す仕組みを持たないので、URL のパスではなく # を使う。

import { api, session, setUnauthorizedHandler } from './api.js';
import { el } from './ui.js';
import { renderLogin } from './views/login.js';
import { renderTeams } from './views/teams.js';
import { renderTeam } from './views/team.js';
import { renderProjects } from './views/projects.js';
import { renderProject } from './views/project.js';

const header = document.getElementById('header');
const view = document.getElementById('view');

let currentUser = null; // { id, name, email }
let flash = null;       // ログイン画面の上に1回だけ出す文
let renderId = 0;       // 古い通信が終わったあとで、新しい画面を上書きしないための番号

// 通信の途中でトークン切れ(401)になったとき、ログイン画面に戻す。
setUnauthorizedHandler(() => {
  currentUser = null;
  flash = 'ログインの有効期限が切れました。もう一度ログインしてください';
  goTo('#/login');
});

function goTo(hash) {
  // 同じ # のときは hashchange が起きないので、直接描き直す
  if (location.hash === hash) render();
  else location.hash = hash;
}

function takeFlash() {
  const message = flash;
  flash = null;
  return message;
}

function logout() {
  session.clear();
  currentUser = null;
  flash = 'ログアウトしました';
  goTo('#/login');
}

function renderHeader() {
  // replaceChildren に null を渡すと、文字の「null」が表示されるので、ここで取り除く
  const here = location.hash || '#/teams';
  const navLink = (hash, label) => el('a', { href: hash, 'aria-current': here.startsWith(hash) ? 'page' : null }, label);
  header.replaceChildren(...[
    el('a', { class: 'brand', href: '#/teams' }, 'タスク管理'),
    currentUser && el('nav', { 'aria-label': 'メイン' }, navLink('#/teams', 'チーム'), navLink('#/projects', 'プロジェクト')),
    // 狭い画面で折り返しても、名前とログアウトは一緒に動くよう、1つにまとめる
    currentUser && el('div', { class: 'account' },
      el('span', { class: 'user' }, currentUser.name),
      el('button', { type: 'button', class: 'secondary', onclick: logout }, 'ログアウト')),
  ].filter(Boolean));
}

// URL(#/...)から、表示する画面を決める。合うものがなければ null。
function resolve(route) {
  if (route === '#/teams') return renderTeams;
  if (route === '#/projects') return renderProjects;
  const team = route.match(/^#\/teams\/(\d+)$/);
  if (team) return (container, ctx) => renderTeam(container, { ...ctx, teamId: Number(team[1]) });
  const project = route.match(/^#\/projects\/(\d+)$/);
  if (project) return (container, ctx) => renderProject(container, { ...ctx, projectId: Number(project[1]) });
  return null;
}

// 画面ごとに新しい入れ物を作って渡す。通信が遅くて、画面を移ったあとに返事が来ても、
// 古い入れ物(すでに画面から外れている)に書き込むだけなので、新しい画面を壊さない。
function mount(draw) {
  const container = el('div');
  view.replaceChildren(container);
  draw(container);
}

async function render() {
  const id = ++renderId;
  const route = location.hash || '#/teams';

  if (!session.getToken()) {
    if (route !== '#/login') return goTo('#/login');
    renderHeader();
    mount((container) => renderLogin(container, {
      flash: takeFlash(),
      onLoggedIn: () => goTo('#/teams'),
    }));
    return;
  }

  const screen = resolve(route);
  if (route === '#/login' || !screen) return goTo('#/teams');

  if (!currentUser) {
    try {
      currentUser = await api('GET', '/api/users/me');
    } catch (err) {
      // 401 のときは、api() がログイン画面に戻す(その描き直しで renderId が進むので、ここは何もしない)
      if (id === renderId) {
        renderHeader();
        view.replaceChildren(el('section', { class: 'card' },
          el('p', { class: 'form-message', role: 'alert' }, err.message),
          el('button', { type: 'button', onclick: render }, '再読み込み')));
      }
      return;
    }
    if (id !== renderId) return;
  }

  renderHeader();
  mount((container) => screen(container, { user: currentUser }));
}

window.addEventListener('hashchange', render);
render();
