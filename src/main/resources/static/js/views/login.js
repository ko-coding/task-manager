import { api, session } from '../api.js';
import { el, field, formMessage, clearErrors, showFormErrors, withBusy } from '../ui.js';

// ログインとユーザー登録を、1つの画面で切り替える。
export function renderLogin(container, { flash, onLoggedIn }) {
  let mode = 'login';
  let message = flash;
  draw();

  function draw() {
    const signup = mode === 'signup';
    const name = signup && field({ id: 'name', label: '名前', required: true, maxlength: 128, autocomplete: 'name' });
    const email = field({ id: 'email', label: 'メールアドレス', type: 'email', required: true, maxlength: 255, autocomplete: 'email' });
    const password = field(signup
      ? { id: 'password', label: 'パスワード(8〜72文字)', type: 'password', required: true, minlength: 8, maxlength: 72, autocomplete: 'new-password' }
      : { id: 'password', label: 'パスワード', type: 'password', required: true, autocomplete: 'current-password' });

    const form = el('form', {},
      formMessage(),
      name && name.root,
      email.root,
      password.root,
      el('div', { class: 'form-actions' }, el('button', { type: 'submit' }, signup ? '登録する' : 'ログイン')));
    form.addEventListener('submit', (e) => {
      e.preventDefault();
      withBusy(form, () => submit(form));
    });

    container.replaceChildren(el('section', { class: 'card' },
      el('h1', {}, signup ? 'ユーザー登録' : 'ログイン'),
      message && el('p', { class: 'flash', role: 'status' }, message),
      form,
      el('p', { class: 'switch' },
        el('button', { type: 'button', class: 'link-button', onclick: toggle },
          signup ? 'アカウントをお持ちの方はログイン' : 'アカウントを作成する'))));
    (name || email).input.focus();
  }

  function toggle() {
    mode = mode === 'login' ? 'signup' : 'login';
    message = null;
    draw();
  }

  async function submit(form) {
    clearErrors(form);
    const data = Object.fromEntries(new FormData(form));
    const credentials = { email: data.email.trim(), password: data.password };
    let created = false;
    try {
      if (mode === 'signup') {
        await api('POST', '/api/auth/signup', { body: { name: data.name.trim(), ...credentials }, auth: false });
        created = true;
      }
      const res = await api('POST', '/api/auth/login', { body: credentials, auth: false });
      session.setToken(res.accessToken);
      onLoggedIn();
    } catch (err) {
      if (created) {
        // 登録はできたが、続けてのログインに失敗した。もう一度ログインしてもらう。
        mode = 'login';
        message = 'アカウントを作成しました。ログインしてください';
        draw();
        return;
      }
      showFormErrors(form, err);
    }
  }
}
