// Página que abre el cartel (NFC o QR): /r/<local>
(function () {
  'use strict';
  const { $, $$, esc, money, rpc, toast, setColor, store, confetti, cada } = FID;
  const slug = ((location.pathname.match(/\/r\/([a-z0-9-]{3,40})\/?$/i) || [])[1] || new URLSearchParams(location.search).get('l') || '').toLowerCase();
  const DK = 'fid-disp-' + slug;
  const root = $('#tap'), view = $('#v-tap');
  let L = null, T = null, last = null, stopPoll = null, ocupado = false;

  // Código del cartel (?k=...): viene solo al apoyar el celu o escanear el QR del local.
  // Se guarda 20 minutos en esta pestaña y se borra de la barra, así un link guardado no sirve para canjear.
  const KK = 'fid-k-' + slug, KMIN = 20;
  (function () {
    const u = new URL(location.href), k = u.searchParams.get('k');
    if (k !== null) {
      if (/^[a-f0-9]{6,20}$/.test(k)) { try { sessionStorage.setItem(KK, JSON.stringify({ k, t: Date.now() })); } catch (e) {} }
      u.searchParams.delete('k'); history.replaceState(null, '', u.pathname + (u.search || '') + u.hash);
    }
  })();
  function codigo() {
    try { const v = JSON.parse(sessionStorage.getItem(KK) || 'null'); if (v && Date.now() - v.t < KMIN * 60000) return v.k; } catch (e) {}
    return null;
  }
  const puedeCanjear = () => !L.canje_en_local || !!codigo();
  const avisoLocal = '<div class="here off" style="margin-top:12px">🎁 Para pedir tu premio, andá al local y apoyá el celu en el cartel (o escaneá el QR).</div>';

  const GOOGLE = '<svg width="24" height="24" viewBox="0 0 48 48" aria-hidden="true"><path fill="#FFC107" d="M43.6 20.5H42V20H24v8h11.3C33.7 32.7 29.2 36 24 36c-6.6 0-12-5.4-12-12s5.4-12 12-12c3.1 0 5.8 1.2 7.9 3.1l5.7-5.7C34 6.1 29.3 4 24 4 13 4 4 13 4 24s9 20 20 20 20-9 20-20c0-1.3-.1-2.4-.4-3.5z"/><path fill="#FF3D00" d="m6.3 14.7 6.6 4.8C14.7 15.1 19 12 24 12c3.1 0 5.8 1.2 7.9 3.1l5.7-5.7C34 6.1 29.3 4 24 4 16.3 4 9.7 8.3 6.3 14.7z"/><path fill="#4CAF50" d="M24 44c5.2 0 9.9-2 13.4-5.2l-6.2-5.2C29.2 35.1 26.7 36 24 36c-5.2 0-9.6-3.3-11.3-8l-6.5 5C9.5 39.6 16.2 44 24 44z"/><path fill="#1976D2" d="M43.6 20.5H42V20H24v8h11.3c-.8 2.2-2.2 4.2-4.1 5.6l6.2 5.2C37 39.2 44 34 44 24c0-1.3-.1-2.4-.4-3.5z"/></svg>';
  const httpsOk = u => /^https:\/\/[^\s<>"]+$/.test(u || '');
  const waLink = n => { n = String(n || '').replace(/\D/g, ''); if (!n.startsWith('54')) n = '549' + n; return 'https://wa.me/' + n; };

  function head(l) {
    const por = FID.img(l.portada), logo = FID.img(l.logo);
    return `<div class="tap-hd ${por ? 'foto' : ''}">${por ? `<div class="por" style="background-image:url('${esc(por)}')"></div>` : ''}<div class="av ${logo ? 'conlogo' : ''}">${logo ? `<img src="${esc(logo)}" alt="Logo de ${esc(l.nombre)}">` : esc(l.emoji)}</div><h1>${esc(l.nombre)}</h1>${l.rubro ? `<p>${esc(l.rubro)}</p>` : ''}</div>`;
  }
  function pie() {
    return `<div class="foot">Hecho por <b>Alephia</b>${T ? ' · <a href="#" id="b-borrar" style="color:inherit">Borrar mis datos</a>' : ''}</div>`;
  }

  async function iniciar() {
    if (!slug) return fin('No encontramos este cartel', 'Revisá el link.');
    let r;
    try { r = await rpc('fid_cartel', { p_slug: slug, p_disp: store.get(DK) }); }
    catch (e) { return fin(e.message === 'No encontramos este cartel' ? e.message : 'No pudimos cargar la página', e.message === 'No encontramos este cartel' ? 'Revisá el link.' : 'Revisá tu conexión y probá de nuevo.'); }
    if (r.link) { if (httpsOk(r.link)) location.replace(r.link); return; }
    if (r.pausado) {
      setColor(view, r.color); document.title = r.nombre;
      root.innerHTML = head({ nombre: r.nombre, emoji: r.emoji, logo: r.logo, portada: r.portada }) + `<div class="box closed"><i>🙌</i><b>¡Gracias por pasar!</b><p>Esta página no está disponible por el momento.</p></div><div class="foot">Hecho por <b>Alephia</b></div>`;
      return;
    }
    L = r.local; T = r.tarjeta;
    if (!T && store.get(DK)) store.del(DK); // la llave ya no sirve (por ejemplo, borró sus datos)
    setColor(view, L.color); document.title = L.nombre;
    pintar();
    if (L.modo !== 'ninguno') stopPoll = cada(3000, refrescar);
  }

  function fin(t, p) { root.innerHTML = `<div class="box closed" style="margin-top:20vh"><i>🔎</i><b>${esc(t)}</b><p>${esc(p)}</p></div>`; }

  async function refrescar() {
    if (!T || ocupado) return;
    const n = await rpc('fid_mi_tarjeta', { p_slug: slug, p_disp: store.get(DK) });
    if (!n) { store.del(DK); T = null; pintar(); return; }
    const k = JSON.stringify(n); if (k === last) return;
    const antes = T; T = n; pintar(antes);
  }

  function pintar(antes) {
    last = T ? JSON.stringify(T) : null;
    const B = L.btn || {};
    let h = head(L);
    const tieneG = B.google && B.google.on && httpsOk(L.review);
    if (tieneG) h += `<button class="rev" id="b-rev">${'<div class="g">' + GOOGLE + '</div>'}<div><b>Dejanos tu reseña</b><span>Te lleva a Google, tarda un minuto</span></div><div class="stars">★★★★★</div></button>`;
    const ex = [];
    const turl = L.turnero ? '/turnos/' + encodeURIComponent(L.turnero) : (B.turnos && B.turnos.on && httpsOk(B.turnos.url) ? B.turnos.url : '');
    if (turl) ex.push(`<a class="lk" data-go="turnos" href="${esc(turl)}" ${L.turnero ? '' : 'target="_blank" rel="noopener"'}><span class="li" style="background:var(--c)">📅</span><div><b>Sacá tu turno</b><small>Elegí día y horario online</small></div><span class="ar">›</span></a>`);
    if (B.ig && B.ig.on && B.ig.user) ex.push(`<a class="lk" data-go="ig" href="https://www.instagram.com/${encodeURIComponent(B.ig.user)}/" target="_blank" rel="noopener"><span class="li" style="background:linear-gradient(45deg,#f9a825,#e91e63,#8e24aa)">📸</span><div><b>Seguinos en Instagram</b><small>@${esc(B.ig.user)}</small></div><span class="ar">›</span></a>`);
    if (B.wa && B.wa.on && B.wa.num) ex.push(`<a class="lk" data-go="wa" href="${waLink(B.wa.num)}" target="_blank" rel="noopener"><span class="li" style="background:#25D366">💬</span><div><b>Escribinos por WhatsApp</b><small>Consultas, pedidos y reservas</small></div><span class="ar">›</span></a>`);
    if (B.wifi && B.wifi.on && B.wifi.red) ex.push(`<button class="lk" data-go="wifi"><span class="li" style="background:#3b82f6">📶</span><div><b>Conectate al Wi-Fi</b><small>Red: ${esc(B.wifi.red)}</small></div><span class="ar">›</span></button><div class="wifi" id="wifi" hidden><span>Clave</span><b>${esc(B.wifi.clave || 'Sin clave')}</b>${B.wifi.clave ? '<button class="btn pri sm" id="b-wcp">Copiar clave</button>' : ''}</div>`);
    if (ex.length) h += `<div class="box lks ${tieneG ? '' : 'first'}">${ex.join('')}</div>`;
    if (L.modo !== 'ninguno') h += T ? tarjeta() : alta();
    h += pie();
    root.innerHTML = h;
    enlazar(antes);
  }

  function alta() {
    const s = L.modo === 'sellos';
    return `<div class="box"><h2>${s ? '🎟️ Tu tarjeta de sellos' : '💎 Sumá puntos'}</h2>
     <p class="sub">${s ? `Juntá ${L.sellos.meta} sellos y te llevás: <b>${esc(L.sellos.premio)}</b>.` : (L.puntos.tipo === 'servicios' ? 'Sumás puntos con cada servicio y los cambiás por premios.' : `Por cada ${money(L.puntos.cada)} de compra sumás 1 punto y los cambiás por premios.`)}</p>
     <form id="f-alta" style="margin-top:14px" novalidate>
      <label class="fld"><span>Tu nombre</span><input name="n" required maxlength="40" autocomplete="given-name" placeholder="Ej: Lucía"></label>
      <label class="fld"><span>Tu celular</span><input name="t" required inputmode="tel" maxlength="20" autocomplete="tel" placeholder="Ej: 351 555 1234"></label>
      <label class="chk"><input type="checkbox" name="ok"><span>Acepto que ${esc(L.nombre)} guarde mi nombre y celular solo para mi tarjeta. Alephia los guarda por cuenta del local. Puedo borrarlos cuando quiera desde esta página.</span></label>
      <button class="btn pri" style="width:100%">Crear mi tarjeta</button>
     </form>
     <p class="sub" style="margin-top:10px;font-size:12px">Es la única vez: después este celular te reconoce solo.</p></div>`;
  }

  function tarjeta() {
    const c = T, s = L.modo === 'sellos', pd = c.pendiente, cj = c.canje && c.canje.estado === 'pendiente' ? c.canje : null;
    let h = '';
    if (pd) h += `<div class="box conf"><div class="ct">${s ? '🎟️' : '💎'}</div><b>¿Confirmás ${s ? '+1 sello' : '+' + pd.n + ' puntos'}?</b><p>${esc(pd.empleado)} te ${s ? 'lo' : 'los'} quiere sumar en ${esc(L.nombre)}${s ? '' : ' · ' + esc(pd.det)}.</p><div class="two"><button class="btn gh" id="b-pno">No fui yo</button><button class="btn pri" id="b-psi">Sí, confirmar</button></div></div>`;
    h += `<div class="box"><div class="hi"><h2>Hola, ${esc(String(c.nombre).split(' ')[0])} 👋</h2><a href="#" id="b-out">No soy yo</a></div>`;
    if (!pd) h += `<button class="btn dk" id="b-qr" style="width:100%;margin-top:12px">📱 Mostrar mi QR para sumar</button>`;
    if (s) {
      const m = L.sellos.meta, n = Math.min(c.sellos, m);
      h += `<p class="sub">${n >= m ? '¡Completaste la tarjeta! 🎉' : `Te ${m - n === 1 ? 'falta 1 sello' : 'faltan ' + (m - n) + ' sellos'} para: <b>${esc(L.sellos.premio)}</b>`}</p>
        <div class="stamps ${m > 8 ? 'n10' : ''}">${Array.from({ length: m }, (_, i) => i < n ? `<div class="st on">${esc(L.emoji)}</div>` : i === m - 1 ? '<div class="st gift">🎁</div>' : `<div class="st">${i + 1}</div>`).join('')}</div>`;
      if (cj) h += espera(cj);
      else if (n >= m) h += puedeCanjear() ? `<button class="btn pri" style="width:100%;margin-top:12px" data-canje="0">🎁 Pedir mi premio</button>` : avisoLocal;
    } else {
      const pr = (L.puntos.premios || []).map((p, i) => ({ ...p, i })).sort((a, b) => a.pts - b.pts);
      const nx = pr.find(p => p.pts > c.puntos);
      h += `<div class="pts"><b>${c.puntos}</b><span>puntos</span></div>`;
      if (nx) h += `<div class="prog"><i style="width:${Math.min(100, c.puntos / nx.pts * 100)}%"></i></div><p class="sub">Te faltan <b>${nx.pts - c.puntos}</b> para: ${esc(nx.txt)}</p>`;
      h += `<p class="sub" style="margin-top:6px">${L.puntos.tipo === 'servicios' ? 'Sumás puntos por cada servicio: ' + (L.puntos.servicios || []).map(x => esc(x.n) + ' ' + x.pts).join(' · ') : '1 punto cada ' + money(L.puntos.cada) + ' de compra.'}</p>`;
      if (cj) h += espera(cj);
      else if (!puedeCanjear() && pr.some(p => c.puntos >= p.pts)) h += avisoLocal;
      h += `<div style="margin-top:14px">${pr.map(p => `<div class="prem"><div class="ic">🎁</div><div><b>${esc(p.txt)}</b><small>${p.pts} puntos</small></div>${!cj && c.puntos >= p.pts && puedeCanjear() ? `<button class="btn pri sm" data-canje="${p.i}">Canjear</button>` : ''}</div>`).join('')}</div>`;
    }
    h += c.presente
      ? `<div class="here"><span class="dot"></span>La caja te ve por 5 minutos. Cuando pagues, ${s ? 'te suman el sello' : 'te suman los puntos'} y lo confirmás acá.</div></div>`
      : `<div class="here off">Para sumar, apoyá el celu en el cartel cuando estés por pagar.</div></div>`;
    return h;
  }
  const espera = cj => `<div class="wait">⏳ Mostrale esta pantalla a la caja<small>Están por confirmar: ${esc(cj.premio)}</small></div><button class="btn gh sm" id="b-cx" style="margin-top:8px;width:100%">Cancelar el pedido</button>`;

  async function accion(fn, args, okMsg) {
    if (ocupado) return; ocupado = true;
    try { const r = await rpc(fn, Object.assign({ p_slug: slug, p_disp: store.get(DK) }, args || {})); if (r && r.tarjeta) { const a = T; T = r.tarjeta; pintar(a); } if (okMsg) toast(okMsg); return r; }
    catch (e) { toast(e.message); try { T = await rpc('fid_mi_tarjeta', { p_slug: slug, p_disp: store.get(DK) }) || T; pintar(); } catch (x) {} }
    finally { ocupado = false; }
  }

  function enlazar(antes) {
    const br = $('#b-rev');
    if (br) br.onclick = () => { rpc('fid_evento', { p_slug: slug, p_tipo: 'review' }).catch(() => {}); location.href = L.review; };
    $$('[data-go]').forEach(b => b.addEventListener('click', e => {
      const k = b.dataset.go; rpc('fid_evento', { p_slug: slug, p_tipo: k }).catch(() => {});
      if (k === 'wifi') { e.preventDefault(); const w = $('#wifi'); w.hidden = !w.hidden; }
    }));
    const wc = $('#b-wcp');
    if (wc) wc.onclick = () => { const k = L.btn.wifi.clave; (navigator.clipboard ? navigator.clipboard.writeText(k) : Promise.reject()).then(() => toast('Clave copiada: elegí la red y pegala'), () => toast('La clave es: ' + k)); };
    const f = $('#f-alta');
    if (f) f.onsubmit = async e => {
      e.preventDefault();
      if (!f.n.value.trim()) return toast('Escribí tu nombre');
      if (f.t.value.replace(/\D/g, '').length < 8) return toast('Revisá el número de celular');
      if (!f.ok.checked) return toast('Tildá la casilla para crear la tarjeta');
      const b = f.querySelector('button'); b.disabled = true;
      try { const r = await rpc('fid_alta', { p_slug: slug, p_nombre: f.n.value, p_tel: f.t.value, p_acepto: true }); store.set(DK, r.disp); T = r.tarjeta; pintar(); toast('¡Listo! Ya tenés tu tarjeta'); }
      catch (x) { toast(x.message); b.disabled = false; }
    };
    const out = $('#b-out');
    if (out) out.onclick = e => { e.preventDefault(); store.del(DK); T = null; pintar(); };
    const bor = $('#b-borrar');
    if (bor) bor.onclick = async e => {
      e.preventDefault();
      if (!bor.dataset.sure) { bor.dataset.sure = 1; bor.textContent = '¿Seguro? Se borra tu tarjeta. Tocá de nuevo'; return; }
      try { await rpc('fid_borrar_mis_datos', { p_slug: slug, p_disp: store.get(DK) }); store.del(DK); T = null; pintar(); toast('Listo: borramos tus datos'); } catch (x) { toast(x.message); }
    };
    const si = $('#b-psi'), no = $('#b-pno');
    if (si) si.onclick = () => accion('fid_confirmar', { p_si: true });
    if (no) no.onclick = () => accion('fid_confirmar', { p_si: false }, 'Listo, no se sumó nada');
    $$('[data-canje]').forEach(b => b.onclick = () => { if (!puedeCanjear()) { toast('Para pedir tu premio, apoyá el celu en el cartel del local'); pintar(); return; } accion('fid_pedir_canje', { p_idx: +b.dataset.canje, p_k: codigo() }); });
    const bq = $('#b-qr');
    if (bq) bq.onclick = abrirQR;
    const cx = $('#b-cx');
    if (cx) cx.onclick = () => accion('fid_cancelar_canje');
    // Animaciones cuando suma
    if (antes && T) {
      const s = L.modo === 'sellos', d = s ? T.sellos - antes.sellos : T.puntos - antes.puntos;
      if (d > 0) {
        cerrarQR();
        if (s) $$('.st.on').slice(-d).forEach(x => x.classList.add('new')); else { const p = $('.pts'); if (p) p.classList.add('bump'); }
        toast(s ? '¡Sumaste un sello!' : '¡Sumaste ' + d + ' puntos!'); if (navigator.vibrate) navigator.vibrate(60);
      }
      const k = T.canje;
      if (k && k.estado === 'entregado' && !store.get('fid-won-' + k.id)) { store.set('fid-won-' + k.id, '1'); premio(k.premio); }
    }
  }

  // QR del cliente: un código nuevo cada minuto; vence a los 3 minutos y sirve para una sola carga
  let qrM = null, qrT = null, qrTick = null;
  function cerrarQR() { if (qrM) { qrM.remove(); qrM = null; } clearTimeout(qrT); clearInterval(qrTick); }
  async function abrirQR() {
    cerrarQR();
    qrM = document.createElement('div'); qrM.className = 'won';
    qrM.innerHTML = `<div class="in qrc"><b>Mostrale este QR a la caja</b><p>Te escanean y se suma al toque.</p><div class="qbig" id="qbig">…</div><div class="qcod" id="qcod"></div><p class="sub" id="qseg" style="margin:6px 0 14px"></p><button class="btn gh" style="width:100%" id="b-qx">Cerrar</button></div>`;
    document.body.appendChild(qrM); qrM.querySelector('#b-qx').onclick = cerrarQR; qrM.onclick = e => { if (e.target === qrM) cerrarQR(); };
    const pedir = async () => {
      try {
        const r = await rpc('fid_mi_codigo', { p_slug: slug, p_disp: store.get(DK) });
        if (!qrM) return;
        const q = qrcode(0, 'M'); q.addData('FID:' + r.codigo); q.make();
        qrM.querySelector('#qbig').innerHTML = q.createSvgTag({ cellSize: 6, margin: 0, scalable: true });
        qrM.querySelector('#qcod').textContent = r.codigo.replace(/(\d{3})(\d{3})/, '$1 $2');
        let s = 60; const tick = () => { const e = qrM && qrM.querySelector('#qseg'); if (e) e.textContent = 'Se renueva en ' + s + ' s'; s--; };
        clearInterval(qrTick); tick(); qrTick = setInterval(tick, 1000);
        clearTimeout(qrT); qrT = setTimeout(pedir, 60000);
      } catch (e) { toast(e.message); cerrarQR(); }
    };
    pedir();
  }

  function premio(txt) {
    const w = document.createElement('div'); w.className = 'won';
    w.innerHTML = `<div class="in"><i>🎉</i><b>¡Disfrutalo!</b><p>${esc(txt)}</p><button class="btn pri" style="width:100%">Gracias</button></div>`;
    w.querySelector('button').onclick = () => w.remove(); document.body.appendChild(w); confetti(L.color);
  }

  iniciar();
})();
