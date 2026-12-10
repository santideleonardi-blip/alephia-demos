// Ingreso con email y contraseña (panel del dueño y panel de Alephia)
(function () {
  'use strict';
  const { sb, $, toast } = FID;
  let mode = 'in', alEntrar = null;
  const vistas = ['v-login', 'v-reset', 'v-none'];
  function show(id) { document.querySelectorAll('.view').forEach(x => x.hidden = x.id !== id); }
  function msg(id, t, err) { const m = $(id); m.textContent = t; m.style.color = err ? 'var(--bad)' : ''; m.hidden = !t; }
  const pwOk = p => p.length >= 8 && /[a-zA-Z]/.test(p) && /\d/.test(p);
  const titulo = document.body.dataset.titulo || 'Panel de mi local';
  function modo(m) {
    mode = m;
    $('#lg-t').textContent = m === 'up' ? 'Crear mi cuenta' : m === 'fg' ? 'Recuperar contraseña' : titulo;
    $('#lg-h').textContent = m === 'up' ? 'Usá el mismo email que le pasaste a Alephia.' : m === 'fg' ? 'Te mandamos un mail para elegir una contraseña nueva.' : 'Entrá con el email y la contraseña de tu cuenta.';
    $('#lg-pwl').hidden = m === 'fg'; $('#lg-pw').autocomplete = m === 'up' ? 'new-password' : 'current-password';
    $('#lg-go').textContent = m === 'up' ? 'Crear cuenta' : m === 'fg' ? 'Mandarme el mail' : 'Entrar';
    $('#lg-sw').textContent = m === 'in' ? 'Crear mi cuenta' : 'Ya tengo cuenta'; msg('#lg-msg', '');
  }
  $('#lg-sw').onclick = e => { e.preventDefault(); modo(mode === 'in' ? 'up' : 'in'); };
  $('#lg-fg').onclick = e => { e.preventDefault(); modo('fg'); };
  $('#f-lg').onsubmit = async e => {
    e.preventDefault();
    const mail = $('#lg-mail').value.trim(), pw = $('#lg-pw').value; msg('#lg-msg', '');
    if (!/^\S+@\S+\.\S+$/.test(mail)) return msg('#lg-msg', 'Revisá el email', 1);
    $('#lg-go').disabled = true;
    const vuelta = location.origin + location.pathname;
    try {
      if (mode === 'fg') { const { error } = await sb.auth.resetPasswordForEmail(mail, { redirectTo: vuelta }); if (error) throw error; return msg('#lg-msg', 'Listo. Revisá tu mail (y la carpeta de spam).'); }
      if (mode === 'up') {
        if (!pwOk(pw)) return msg('#lg-msg', 'La contraseña tiene que tener al menos 8 caracteres, con letras y números.', 1);
        const { error } = await sb.auth.signUp({ email: mail, password: pw, options: { emailRedirectTo: vuelta } }); if (error) throw error;
        return msg('#lg-msg', 'Te mandamos un mail para confirmar la cuenta. Después entrá desde acá.');
      }
      const { error } = await sb.auth.signInWithPassword({ email: mail, password: pw });
      if (error) throw new Error(/confirm/i.test(error.message) ? 'Primero confirmá tu email con el link que te mandamos.' : 'Email o contraseña incorrectos.');
      $('#lg-pw').value = '';
      await entrar();
    } catch (x) { msg('#lg-msg', x.message || 'No se pudo. Probá de nuevo.', 1); }
    finally { $('#lg-go').disabled = false; }
  };
  $('#rs-go').onclick = async () => {
    const pw = $('#rs-pw').value; if (!pwOk(pw)) return msg('#rs-msg', 'Mínimo 8 caracteres, con letras y números.', 1);
    const { error } = await sb.auth.updateUser({ password: pw }); if (error) return msg('#rs-msg', error.message, 1);
    history.replaceState(null, '', location.pathname); toast('Contraseña guardada'); entrar();
  };
  async function salir() { try { await sb.auth.signOut(); } catch (e) {} modo('in'); show('v-login'); }
  const no = $('#none-out'); if (no) no.onclick = salir;
  async function entrar() {
    const { data } = await sb.auth.getUser(); const u = data && data.user;
    if (!u) { modo('in'); return show('v-login'); }
    try { await alEntrar(u); } catch (e) { toast(e.message); }
  }
  sb.auth.onAuthStateChange(ev => { if (ev === 'PASSWORD_RECOVERY') show('v-reset'); });
  window.FID_ACCESO = {
    iniciar(fn) { alEntrar = fn; modo('in'); if (/type=recovery/.test(location.hash)) return show('v-reset'); entrar(); },
    salir, show, vistas
  };
})();
