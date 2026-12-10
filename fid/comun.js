// Cartel NFC + QR de Alephia — ayudantes compartidos
(function () {
  'use strict';
  const C = window.FID_CFG;
  const sb = window.supabase.createClient(C.url, C.key, { auth: { persistSession: true, storageKey: 'fid-auth' } });
  const $ = (s, r = document) => r.querySelector(s);
  const $$ = (s, r = document) => [...r.querySelectorAll(s)];
  const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const money = n => '$' + Math.round(Number(n) || 0).toLocaleString('es-AR');
  async function rpc(fn, args) {
    const { data, error } = await sb.rpc(fn, args || {});
    if (error) throw new Error(error.message || 'No se pudo. Probá de nuevo.');
    if (data && typeof data === 'object' && !Array.isArray(data) && data.error) throw new Error(data.error);
    return data;
  }
  let tt;
  function toast(m) {
    let t = $('#toast');
    if (!t) { t = document.createElement('div'); t.id = 'toast'; t.className = 'toast'; t.setAttribute('role', 'status'); document.body.appendChild(t); }
    t.textContent = m; t.classList.add('on'); clearTimeout(tt); tt = setTimeout(() => t.classList.remove('on'), 2800);
  }
  function shade(hex, p) {
    const n = parseInt(String(hex).slice(1), 16) || 0; const f = x => Math.max(0, Math.min(255, Math.round(p < 0 ? x * (1 + p) : x + (255 - x) * p)));
    return '#' + [n >> 16, n >> 8 & 255, n & 255].map(x => f(x).toString(16).padStart(2, '0')).join('');
  }
  const colorOk = c => /^#[0-9a-fA-F]{6}$/.test(c || '') ? c : '#0f9d8a';
  function setColor(el, c) { c = colorOk(c); el.style.setProperty('--c', c); el.style.setProperty('--cd', shade(c, -.35)); }
  const store = {
    get(k) { try { return localStorage.getItem(k); } catch (e) { return null; } },
    set(k, v) { try { localStorage.setItem(k, v); } catch (e) {} },
    del(k) { try { localStorage.removeItem(k); } catch (e) {} }
  };
  function confetti(c) {
    const f = document.createElement('div'); f.className = 'confetti';
    const cs = [colorOk(c), '#FFB547', '#2DD4BF', '#FF6B4A', '#C6F432'];
    for (let i = 0; i < 60; i++) { const p = document.createElement('i'); p.style.left = Math.random() * 100 + '%'; p.style.background = cs[i % cs.length]; p.style.animationDelay = Math.random() * .5 + 's'; p.style.animationDuration = 1.2 + Math.random() + 's'; f.appendChild(p); }
    document.body.appendChild(f); setTimeout(() => f.remove(), 3000);
  }
  // Repite una tarea cada n ms, solo con la pestaña visible
  function cada(ms, fn) {
    let h = null;
    const run = async () => { if (document.hidden) return; try { await fn(); } catch (e) {} };
    h = setInterval(run, ms);
    document.addEventListener('visibilitychange', () => { if (!document.hidden) run(); });
    return () => clearInterval(h);
  }
  const fecha = (t, o) => new Date(t).toLocaleString('es-AR', o || { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' });
  const linkCartel = slug => C.sitio + '/r/' + slug;
  window.FID = { sb, $, $$, esc, money, rpc, toast, setColor, colorOk, store, confetti, cada, fecha, linkCartel, C };
})();
