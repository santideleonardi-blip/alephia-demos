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
  const linkCartel = (slug, k) => C.sitio + '/r/' + slug + (k ? '?k=' + k : '');
  // Imágenes del local (logo y portada) en el almacenamiento público
  const IMG_RE = /^[0-9a-f-]{36}\/(logo|portada)-[a-z0-9]{6,24}\.jpg$/;
  const img = path => IMG_RE.test(path || '') ? C.url + '/storage/v1/object/public/fid-imagenes/' + path : '';
  // Abre la imagen y deja que la persona la acomode (arrastrar + zoom) antes de guardarla
  function ajustar(file, tipo) {
    return new Promise((ok, mal) => {
      if (!/^image\//.test(file.type)) return mal(new Error('Elegí una imagen (foto o logo)'));
      const u = URL.createObjectURL(file), im = new Image();
      im.onerror = () => { URL.revokeObjectURL(u); mal(new Error('No se pudo abrir esa imagen')); };
      im.onload = () => {
        const [W, H] = tipo === 'logo' ? [400, 400] : [1200, 600];
        const m = document.createElement('div'); m.className = 'modal aj';
        m.innerHTML = `<div class="in"><h2>${tipo === 'logo' ? 'Acomodá el logo' : 'Acomodá la portada'}</h2>
          <p class="sub" style="margin:-8px 0 10px">Arrastrá la foto para moverla y usá la barra para acercar o alejar. Si la alejás del todo entra entera${tipo === 'logo' ? ' (con fondo blanco)' : ' (los costados se rellenan con la misma foto difuminada)'}.</p>
          <div class="aj-fr ${tipo}">${tipo === 'logo' ? '' : '<img class="aj-bg" alt="" draggable="false">'}<img class="aj-im" alt="" draggable="false"></div>
          <div class="aj-zm"><span>➖</span><input type="range" min="${(Math.min(W / im.width, H / im.height) / Math.max(W / im.width, H / im.height)).toFixed(3)}" max="4" step="0.01" value="1" aria-label="Zoom"><span>➕</span></div>
          <div class="mact"><button type="button" class="btn gh" data-x>Cancelar</button><button type="button" class="btn dk" data-ok>Guardar</button></div></div>`;
        document.body.appendChild(m);
        const fr = m.querySelector('.aj-fr'), pic = fr.querySelector('.aj-im'), bg = fr.querySelector('.aj-bg'), zm = m.querySelector('input');
        pic.src = u; if (bg) bg.src = u;
        let fw = 0, fh = 0, base = 1, s = 1, ox = 0, oy = 0;
        const dims = () => [im.width * base * s, im.height * base * s];
        const entre = (v, a, b) => Math.min(Math.max(a, b), Math.max(Math.min(a, b), v));
        const limitar = () => { const [w, h] = dims(); ox = entre(ox, 0, fw - w); oy = entre(oy, 0, fh - h); };
        const pintar = () => { limitar(); const [w, h] = dims(); pic.style.width = w + 'px'; pic.style.height = h + 'px'; pic.style.left = ox + 'px'; pic.style.top = oy + 'px'; };
        const medir = () => {
          const viejo = fw ? [(fw / 2 - ox) / dims()[0], (fh / 2 - oy) / dims()[1]] : [.5, .5];
          fw = fr.clientWidth; fh = fr.clientHeight; base = Math.max(fw / im.width, fh / im.height);
          const [w, h] = dims(); ox = fw / 2 - viejo[0] * w; oy = fh / 2 - viejo[1] * h; pintar();
        };
        medir(); window.addEventListener('resize', medir);
        zm.oninput = () => { const cx = (fw / 2 - ox) / dims()[0], cy = (fh / 2 - oy) / dims()[1]; s = +zm.value; const [w, h] = dims(); ox = fw / 2 - cx * w; oy = fh / 2 - cy * h; pintar(); };
        let arr = null;
        fr.addEventListener('pointerdown', e => { arr = { x: e.clientX, y: e.clientY, ox, oy }; fr.setPointerCapture(e.pointerId); });
        fr.addEventListener('pointermove', e => { if (!arr) return; ox = arr.ox + e.clientX - arr.x; oy = arr.oy + e.clientY - arr.y; pintar(); });
        const soltar = () => { arr = null; }; fr.addEventListener('pointerup', soltar); fr.addEventListener('pointercancel', soltar);
        fr.addEventListener('wheel', e => { e.preventDefault(); zm.value = Math.min(4, Math.max(+zm.min, s - e.deltaY * .002)); zm.oninput(); }, { passive: false });
        const cerrar = () => { window.removeEventListener('resize', medir); URL.revokeObjectURL(u); m.remove(); };
        m.querySelector('[data-x]').onclick = () => { cerrar(); mal(null); };
        m.querySelector('[data-ok]').onclick = () => {
          const k = W / fw, [w, h] = dims();
          const cv = document.createElement('canvas'); cv.width = W; cv.height = H; const cx = cv.getContext('2d');
          cx.fillStyle = '#fff'; cx.fillRect(0, 0, W, H);
          if (tipo !== 'logo') {
            // Relleno: la misma foto, cubriendo todo, difuminada y un poco oscura
            const r = Math.max(W / im.width, H / im.height) * 1.15, bw = im.width * r, bh = im.height * r;
            cx.save(); cx.filter = 'blur(28px)'; cx.drawImage(im, (W - bw) / 2, (H - bh) / 2, bw, bh); cx.restore();
            cx.fillStyle = 'rgba(0,0,0,.18)'; cx.fillRect(0, 0, W, H);
          }
          cx.drawImage(im, ox * k, oy * k, w * k, h * k);
          cerrar();
          const intento = q => cv.toBlob(b => { if (!b) return mal(new Error('No se pudo leer la imagen')); if (b.size > 580000 && q > .5) return intento(q - .12); ok(b); }, 'image/jpeg', q);
          intento(.85);
        };
      };
      im.src = u;
    });
  }
  async function subirImagen(localId, tipo, file) {
    const blob = await ajustar(file, tipo);
    const r = [...crypto.getRandomValues(new Uint8Array(8))].map(x => (x % 36).toString(36)).join('');
    const name = localId + '/' + tipo + '-' + r + '.jpg';
    const { error } = await sb.storage.from('fid-imagenes').upload(name, blob, { contentType: 'image/jpeg', upsert: false });
    if (error) throw new Error('No se pudo subir la imagen');
    const res = await rpc('fid_imagenes_guardar', tipo === 'logo' ? { p_local: localId, p_logo: name } : { p_local: localId, p_portada: name });
    const viejo = res && (res.viejo_logo || res.vieja_portada); if (viejo) sb.storage.from('fid-imagenes').remove([viejo]).catch(() => {});
    return name;
  }
  async function quitarImagen(localId, tipo) {
    const res = await rpc('fid_imagenes_guardar', tipo === 'logo' ? { p_local: localId, p_logo: '' } : { p_local: localId, p_portada: '' });
    const viejo = res && (res.viejo_logo || res.vieja_portada); if (viejo) sb.storage.from('fid-imagenes').remove([viejo]).catch(() => {});
  }
  // Editor de logo y portada (lo usan el panel del dueño y el de Alephia)
  function editorImagenes(box, local, alCambiar) {
    const slot = (tipo, t, ayuda) => `<div class="islot i-${tipo}"><div class="iprev">${local[tipo] ? `<img src="${esc(img(local[tipo]))}" alt="">` : `<span>${tipo === 'logo' ? esc(local.emoji || '🏪') : 'Sin foto'}</span>`}</div><div><b>${t}</b><small>${ayuda}</small><div class="iacts"><label class="btn gh sm">${local[tipo] ? 'Cambiar' : 'Subir'}<input type="file" accept="image/*" data-up="${tipo}" hidden></label>${local[tipo] ? `<button type="button" class="btn gh sm" data-qx="${tipo}" style="color:var(--bad)">Quitar</button>` : ''}</div></div></div>`;
    box.innerHTML = slot('logo', 'Logo', 'Cuadrado. Va en el círculo de arriba.') + slot('portada', 'Foto de portada', 'Horizontal: el local, el salón, un trabajo. Va de fondo arriba.');
    box.querySelectorAll('[data-up]').forEach(i => i.onchange = async () => {
      const f = i.files && i.files[0]; if (!f) return; const lab = i.parentElement; lab.classList.add('cargando');
      try { local[i.dataset.up] = await subirImagen(local.id, i.dataset.up, f); toast('Imagen guardada ✔'); editorImagenes(box, local, alCambiar); if (alCambiar) alCambiar(); }
      catch (e) { if (e) toast(e.message); lab.classList.remove('cargando'); i.value = ''; }
    });
    box.querySelectorAll('[data-qx]').forEach(b => b.onclick = async () => {
      if (!b.dataset.sure) { b.dataset.sure = 1; b.textContent = '¿Seguro?'; return; }
      try { await quitarImagen(local.id, b.dataset.qx); local[b.dataset.qx] = ''; toast('Imagen quitada'); editorImagenes(box, local, alCambiar); if (alCambiar) alCambiar(); } catch (e) { toast(e.message); }
    });
  }
  // Instalar como app
  let instalador = null;
  const instalada = () => matchMedia('(display-mode: standalone)').matches || navigator.standalone === true;
  window.addEventListener('beforeinstallprompt', e => { e.preventDefault(); instalador = e; ponerBotonApp(); });
  window.addEventListener('appinstalled', () => { instalador = null; const b = $('#b-app'); if (b) b.remove(); toast('¡Listo! Ya la tenés como app'); });
  function ponerBotonApp() {
    if (instalada() || $('#b-app') || !document.body.dataset.app) return;
    const ios = /iphone|ipad|ipod/i.test(navigator.userAgent) && !instalador;
    if (!instalador && !ios) return;
    const b = document.createElement('button'); b.id = 'b-app'; b.className = 'b-app'; b.textContent = '📲 Instalar como app';
    b.onclick = async () => {
      if (instalador) { instalador.prompt(); try { await instalador.userChoice; } catch (e) {} instalador = null; b.remove(); return; }
      toast('En iPhone: tocá Compartir (el cuadrado con la flecha) y después “Agregar a inicio”');
    };
    document.body.appendChild(b);
  }
  if (/iphone|ipad|ipod/i.test(navigator.userAgent)) setTimeout(ponerBotonApp, 1500);

  window.FID = { sb, $, $$, esc, money, rpc, toast, setColor, colorOk, store, confetti, cada, fecha, linkCartel, img, editorImagenes, C };
})();
