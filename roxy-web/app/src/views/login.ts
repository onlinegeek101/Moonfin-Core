import { Api } from '../api';
import { app, signedIn, type View } from '../main';
import { h } from '../ui';

export function loginView(deviceId: string): View {
  const el = h('div', 'view login');
  const form = h('form');
  const server = h('input');
  server.placeholder = 'Server address';
  // Saved choice, else ?server=, else the server named in layout.json, else this page's own origin.
  server.value = localStorage.getItem('roxy.server') ?? new URLSearchParams(location.search).get('server') ?? (app.layout as { server?: string }).server ?? location.origin;
  const user = h('input');
  user.placeholder = 'User name';
  user.autocomplete = 'username';
  const pw = h('input');
  pw.type = 'password';
  pw.placeholder = 'Password';
  pw.autocomplete = 'current-password';
  const go = h('button', 'btn primary', 'Sign in');
  const err = h('div', 'err');
  form.append(h('h1', '', 'Roxy'), server, user, pw, go, err);
  form.onsubmit = async (e) => {
    e.preventDefault();
    err.textContent = '';
    go.disabled = true;
    try {
      localStorage.setItem('roxy.server', server.value);
      signedIn(await Api.login(server.value, user.value, pw.value, deviceId));
    } catch (x) {
      err.textContent = String((x as Error).message);
    } finally {
      go.disabled = false;
    }
  };
  el.appendChild(form);
  return { el, onShow: () => user.focus() };
}
