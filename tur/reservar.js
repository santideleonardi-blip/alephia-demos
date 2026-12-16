// Página de reservas del turnero: /turnos/<local>
(function () {
  'use strict';
  const { esc, money, rpc, toast, store, C } = FID;
  const app = document.getElementById('app');
  const slug = ((location.pathname.match(/\/turnos\/([a-z0-9-]{3,40})\/?$/i) || [])[1] || new URLSearchParams(location.search).get('l') || '').toLowerCase();
  const MK = 'tur-mis-' + slug, CK = 'tur-cliente';

  let L = null, S = [], P = [], espera = null;
  const st = { paso: 'srv', cart: [], extras: new Set(), prof: null, fecha: null, t: null, hora: '', dias: [], libres: [], pag: 0, cat: '', q: '', abiertos: new Set(), reemplaza: null, enviando: false };

  // ===== Ayudantes =====
  const IMG_RE = /^(tur|fid)-imagenes\/[0-9a-f-]{36}\/(logo|portada|srv)-[a-z0-9]{6,24}\.jpg$/;
  const img = p => IMG_RE.test(p || '') ? C.url + '/storage/v1/object/public/' + p : '';
  const fotoSrv = f => f ? img('tur-imagenes/' + f) : '';
  const dur = m => { m = +m || 0; const h = Math.floor(m / 60), r = m % 60; return h ? h + ' h' + (r ? ' ' + r + ' min' : '') : r + ' min'; };
  const TZ = 'America/Argentina/Cordoba';
  const may = x => x.charAt(0).toUpperCase() + x.slice(1);
  const fLarga = t => new Date(t).toLocaleDateString('es-AR', { weekday: 'long', day: 'numeric', month: 'long', timeZone: TZ }).replace(',', '');
  const fHora = t => new Date(t).toLocaleTimeString('es-AR', { hour: '2-digit', minute: '2-digit', hour12: false, timeZone: TZ });
  const isoDia = d => d.toISOString().slice(0, 10);
  const parseDia = s => { const [y, m, d] = s.split('-').map(Number); return new Date(Date.UTC(y, m - 1, d, 12)); };
  const waNum = n => { n = String(n || '').replace(/\D/g, ''); if (n.length < 8) return ''; if (!n.startsWith('54')) n = '549' + n; return n; };
  const CLOCK = '<svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" aria-hidden="true"><circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/></svg>';

  function mezcla(hex, p, con) {
    const a = parseInt(hex.slice(1), 16), b = parseInt((con || '#ffffff').slice(1), 16);
    const f = (x, y) => Math.round(x * p + y * (1 - p));
    return '#' + [f(a >> 16, b >> 16), f(a >> 8 & 255, b >> 8 & 255), f(a & 255, b & 255)].map(x => x.toString(16).padStart(2, '0')).join('');
  }
  function estilo(l) {
    const c = FID.colorOk(l.color), tema = ['claro', 'suave', 'oscuro'].includes(l.tema) ? l.tema : 'suave', r = document.documentElement.style;
    document.body.className = 't-' + tema;
    r.setProperty('--c', c);
    if (tema === 'suave') { r.setProperty('--bg', mezcla(c, .07)); r.setProperty('--chip', mezcla(c, .13)); r.setProperty('--line', mezcla(c, .2)); }
    else if (tema === 'claro') { r.setProperty('--chip', mezcla(c, .09)); }
    const m = document.querySelector('meta[name=theme-color]'); if (m) m.content = c;
  }

  const servDe = id => S.find(s => s.id === id);
  const carrito = () => st.cart.map(servDe).filter(Boolean);
  const extrasDe = s => (s.extras || []).filter(x => st.extras.has(x.id));
  const senaDe = precio => { const z = L && L.sena; if (!z) return 0; return z.modo === 'fijo' ? Math.min(z.valor, precio) : Math.round(precio * Math.min(z.valor, 100) / 100); };
  async function pagarSena(cod, btn) {
    if (btn) { btn.disabled = true; btn.textContent = 'Abriendo Mercado Pago…'; }
    try {
      const r = await fetch(C.url + '/functions/v1/tur-pago', { method: 'POST', headers: { 'Content-Type': 'application/json', apikey: C.key }, body: JSON.stringify({ codigo: cod }) });
      const j = await r.json().catch(() => ({}));
      if (!r.ok || !j.url || !/^https:\/\/[a-z0-9.-]*mercadopago\.com(\.ar)?\//.test(j.url)) throw new Error(j.error || 'No se pudo abrir Mercado Pago. Probá de nuevo.');
      location.href = j.url;
    } catch (e) { toast(e.message); if (btn) { btn.disabled = false; btn.textContent = '💳 Pagar la seña con Mercado Pago'; } }
  }
  function totales() {
    let min = 0, precio = 0;
    carrito().forEach(s => { min += s.minutos; precio += s.precio; extrasDe(s).forEach(x => { min += x.minutos; precio += x.precio; }); });
    return { min, precio };
  }
  const profsPosibles = () => P.filter(p => st.cart.every(id => (p.servicios || []).includes(id)));
  const hayExtras = () => carrito().some(s => (s.extras || []).length);
  function pasos() {
    const a = [['srv', 'Servicios']];
    if (hayExtras()) a.push(['ext', 'Adicionales']);
    if (profsPosibles().length > 1) a.push(['pro', 'Profesional']);
    a.push(['cuando', 'Día y hora'], ['datos', 'Tus datos']);
    return a;
  }

  // ===== Mis turnos guardados en este celu =====
  const misTurnos = () => { try { return JSON.parse(store.get(MK) || '[]'); } catch (e) { return []; } };
  function guardarTurno(c, t) { const a = misTurnos().filter(x => new Date(x.t) > Date.now() - 864e5 && x.c !== c); a.push({ c, t }); store.set(MK, JSON.stringify(a.slice(-5))); }
  function olvidarTurno(c) { store.set(MK, JSON.stringify(misTurnos().filter(x => x.c !== c))); }

  // ===== Inicio =====
  async function iniciar() {
    if (!slug) return cerrado('🔎', 'No encontramos este local', 'Revisá el link.');
    let r;
    try { r = await rpc('tur_local', { p_slug: slug }); }
    catch (e) { return cerrado('🔎', e.message === 'No encontramos este local' ? e.message : 'No pudimos cargar la página', e.message === 'No encontramos este local' ? 'Revisá el link.' : 'Revisá tu conexión y probá de nuevo.'); }
    if (r.pausado) { estilo(r); return cerrado('🙌', r.nombre, 'Por ahora no estamos tomando turnos online. Escribinos para reservar.'); }
    L = r.local; S = r.servicios || []; P = r.profesionales || [];
    estilo(L); document.title = 'Reservá en ' + L.nombre;
    const h = new URLSearchParams(location.hash.slice(1)), cod = h.get('t');
    if (cod && /^[a-f0-9]{32}$/.test(cod)) return verTurno(cod);
    pintar();
  }
  function cerrado(i, t, p) { app.innerHTML = `<div class="cerrado"><i>${i}</i><h2 style="margin:10px 0 6px">${esc(t)}</h2><p class="sub">${esc(p)}</p></div>`; }

  function cabecera() {
    const por = img(L.portada), lg = img(L.logo);
    return `<header class="hd ${por ? 'foto' : ''}">${por ? `<div class="por" style="background-image:url('${esc(por)}')"></div>` : ''}<div class="in"><div class="lg">${lg ? `<img src="${esc(lg)}" alt="Logo de ${esc(L.nombre)}">` : esc(L.emoji)}</div><div><h1>${esc(L.nombre)}</h1>${L.eslogan ? `<p>${esc(L.eslogan)}</p>` : ''}${L.direccion ? `<small>📍 ${esc(L.direccion)}</small>` : ''}</div></div></header>`;
  }
  function barraPasos() {
    const a = pasos(), i = a.findIndex(x => x[0] === st.paso);
    return `<nav class="pasos" aria-label="Pasos">${a.map((x, j) => `${j ? '<b></b>' : ''}<span class="${j < i ? 'hecho' : j === i ? 'on' : ''}"><i>${j < i ? '✓' : j + 1}</i>${j === i ? esc(x[1]) : ''}</span>`).join('')}</nav>`;
  }
  function puedeSeguir() {
    if (st.paso === 'srv') return st.cart.length > 0;
    if (st.paso === 'ext') return true;
    if (st.paso === 'pro') return true;
    if (st.paso === 'cuando') return !!st.t;
    return false;
  }
  function carro() {
    const cs = carrito(), T = totales(), lg = img(L.logo);
    const items = cs.length ? cs.map(s => `<div class="ci"><div><b>${esc(s.nombre)}</b><small>${CLOCK} ${dur(s.minutos)}${extrasDe(s).length ? ' · + ' + extrasDe(s).map(x => esc(x.nombre)).join(', ') : ''}</small></div><div style="text-align:right"><b>${money(s.precio + extrasDe(s).reduce((a, x) => a + x.precio, 0))}</b>${st.paso === 'srv' ? `<br><button class="x" data-quitar="${esc(s.id)}" aria-label="Quitar ${esc(s.nombre)}">×</button>` : ''}</div></div>`).join('')
      : '<div class="em">🛍️<br><b>Todavía no elegiste nada</b><br>Tocá + en un servicio para agregarlo</div>';
    const cuando = st.t ? `<div class="ci"><div><b>${esc(may(fLarga(st.t)))}</b><small>${esc(st.hora)} h${st.prof ? ' · con ' + esc((P.find(p => p.id === st.prof) || {}).nombre || '') : ''}</small></div></div>` : '';
    return `<div class="cart"><div class="ch"><div class="lg">${lg ? `<img src="${esc(lg)}" alt="">` : esc(L.emoji)}</div><div><b>${esc(L.nombre)}</b><small>Tu reserva</small></div></div><div class="it">${items}${cuando}</div>
      <div class="ft"><div class="tot"><span>Duración: <b style="font-size:15px">${T.min ? dur(T.min) : '—'}</b></span><span>Total: <b>${money(T.precio)}</b></span></div>${st.paso !== 'datos' ? `<button class="btn" data-seguir ${puedeSeguir() ? '' : 'disabled'}>Continuar</button>` : ''}</div></div>`;
  }

  function pintar() {
    let h = cabecera() + barraPasos() + '<div class="lay"><section>';
    if (st.reemplaza) h += `<div class="aviso">🔁 Estás cambiando tu turno. El anterior se cancela recién cuando confirmes el nuevo.</div>`;
    if (st.paso !== 'srv') h += `<button class="btn gh sm" data-atras style="margin-bottom:10px">← Volver</button>`;
    h += ({ srv: vServicios, ext: vExtras, pro: vProf, cuando: vCuando, datos: vDatos })[st.paso]();
    h += `</section><aside class="side">${carro()}</aside></div>`;
    if (st.paso !== 'datos') { const T = totales(); h += `<div class="barra"><div class="rs"><b>${money(T.precio)}</b><small>${st.cart.length ? st.cart.length + (st.cart.length === 1 ? ' servicio' : ' servicios') + ' · ' + dur(T.min) : 'Elegí un servicio'}${st.t ? ' · ' + esc(st.hora) + ' h' : ''}</small></div><button class="btn" data-seguir ${puedeSeguir() ? '' : 'disabled'}>Continuar</button></div>`; }
    h += `<div class="foot">Reservas online por <b>Alephia</b></div>`;
    app.innerHTML = h;
    enlazar();
  }

  // ===== Paso 1: servicios =====
  function vServicios() {
    let h = '';
    const mis = misTurnos().filter(x => new Date(x.t) > Date.now());
    if (mis.length && !st.reemplaza) h += mis.map(x => `<div class="mis">📅<b>Tenés un turno el ${esc(fLarga(x.t))} a las ${esc(fHora(x.t))}</b><a href="#t=${esc(x.c)}" data-ver="${esc(x.c)}">Ver</a></div>`).join('');
    if (L.aviso) h += `<div class="aviso">📌 ${esc(L.aviso)}</div>`;
    if (!S.length) return h + '<div class="vacio">Todavía no hay servicios para reservar online. Escribinos para sacar turno.</div>';
    const cats = [...new Set(S.map(s => s.categoria || ''))];
    const nombradas = cats.filter(Boolean);
    h += `<div class="busca"><input id="q" placeholder="🔎 Buscar servicios…" value="${esc(st.q)}" aria-label="Buscar servicios">${nombradas.length > 1 ? `<button class="cat ${st.cat ? '' : 'on'}" data-cat="">Todos</button>` + nombradas.map(c => `<button class="cat ${st.cat === c ? 'on' : ''}" data-cat="${esc(c)}">${esc(c)}</button>`).join('') : ''}</div><div id="lista">${listaServicios()}</div>`;
    return h;
  }
  function listaServicios() {
    const q = st.q.trim().toLowerCase();
    const vis = S.filter(s => (!st.cat || s.categoria === st.cat) && (!q || (s.nombre + ' ' + s.detalle + ' ' + s.categoria).toLowerCase().includes(q)));
    if (!vis.length) return '<div class="vacio">No encontramos servicios con eso.</div>';
    const grupos = {}; vis.forEach(s => (grupos[s.categoria || ''] = grupos[s.categoria || ''] || []).push(s));
    const orden = [...new Set(vis.map(s => s.categoria || ''))].sort((a, b) => (a === '') - (b === ''));
    const conTitulos = orden.length > 1 || orden[0] !== '';
    return orden.map(c => (conTitulos ? `<div class="grp">${esc(c || 'Otros servicios')} <em>${grupos[c].length}</em></div>` : '') + grupos[c].map(tarjeta).join('')).join('');
  }
  function tarjeta(s) {
    const sel = st.cart.includes(s.id), f = fotoSrv(s.foto), largo = (s.detalle || '').length > 110, ab = st.abiertos.has(s.id);
    return `<article class="srv ${sel ? 'sel' : ''}"><div class="ft">${f ? `<img src="${esc(f)}" alt="" loading="lazy">` : esc(L.emoji)}</div><div class="tx"><h3>${esc(s.nombre)}</h3><div class="meta"><span class="dur">${CLOCK} ${dur(s.minutos)}</span><span class="pre">${s.precio ? money(s.precio) : 'Consultar'}</span></div>${s.detalle ? `<p class="det ${largo && !ab ? 'corto' : ''}">${esc(s.detalle)}</p>${largo ? `<button class="vermas" data-mas="${esc(s.id)}">${ab ? 'Ver menos' : 'Ver más'}</button>` : ''}` : ''}</div><button class="add" data-srv="${esc(s.id)}" aria-label="${sel ? 'Quitar' : 'Agregar'} ${esc(s.nombre)}" aria-pressed="${sel}">${sel ? '✓' : '+'}</button></article>`;
  }

  // ===== Paso 2: adicionales =====
  function vExtras() {
    return `<h2 class="tit">Adicionales</h2><p class="sub" style="margin:-6px 0 12px">Sumale extras a tu servicio, si querés. Son opcionales.</p>` + carrito().filter(s => (s.extras || []).length).map(s => `<div class="grp">${esc(s.nombre)}</div>` + s.extras.map(x => `<button class="ext ${st.extras.has(x.id) ? 'on' : ''}" data-ext="${esc(x.id)}" aria-pressed="${st.extras.has(x.id)}"><span class="ck">${st.extras.has(x.id) ? '✓' : ''}</span><span class="tx"><b>${esc(x.nombre)}</b><br><small>${x.minutos ? '+' + dur(x.minutos) : 'Sin tiempo extra'}</small></span><b>${x.precio ? '+' + money(x.precio) : 'Gratis'}</b></button>`).join('')).join('');
  }

  // ===== Paso 3: profesional =====
  function vProf() {
    const ps = profsPosibles();
    return `<h2 class="tit">¿Con quién?</h2><button class="pro ${st.prof === null ? 'on' : ''}" data-prof=""><span class="av" style="background:var(--c)">★</span><span><b>Cualquiera</b><small>Te mostramos todos los horarios libres</small></span></button>` +
      ps.map(p => `<button class="pro ${st.prof === p.id ? 'on' : ''}" data-prof="${esc(p.id)}"><span class="av" style="background:${esc(FID.colorOk(p.color))}">${esc((p.nombre || '?')[0].toUpperCase())}</span><span><b>${esc(p.nombre)}</b>${p.detalle ? `<small>${esc(p.detalle)}</small>` : ''}</span></button>`).join('');
  }

  // ===== Paso 4: día y hora =====
  function vCuando() {
    if (!st.dias.length) return `<h2 class="tit">Día y hora</h2><div class="vacio">No quedan horarios libres para lo que elegiste en los próximos ${L.dias_max} días.${L.wa ? ' Escribinos y lo coordinamos.' : ''}</div>`;
    const hoy = parseDia(isoDia(new Date(Date.now() - 3 * 3600e3)));
    const ini = new Date(hoy.getTime() + st.pag * 14 * 864e5);
    const libres = new Set(st.dias), dias = [];
    for (let i = 0; i < 14; i++) dias.push(new Date(ini.getTime() + i * 864e5));
    const ult = parseDia(st.dias[st.dias.length - 1]);
    const mes = may(dias[0].toLocaleDateString('es-AR', { month: 'long', year: 'numeric', timeZone: 'UTC' }));
    let h = `<h2 class="tit">Día y hora</h2><div class="mes"><b>${esc(mes)}</b><div class="nav"><button data-pag="-1" aria-label="Días anteriores" ${st.pag ? '' : 'disabled'}>‹</button><button data-pag="1" aria-label="Días siguientes" ${dias[13] < ult ? '' : 'disabled'}>›</button></div></div><div class="dias">`;
    h += dias.map(d => { const k = isoDia(d), ok = libres.has(k); return `<button class="dia ${st.fecha === k ? 'on' : ''}" data-dia="${k}" ${ok ? '' : 'disabled'} aria-label="${esc(d.toLocaleDateString('es-AR', { weekday: 'long', day: 'numeric', month: 'long', timeZone: 'UTC' }))}"><small>${esc(d.toLocaleDateString('es-AR', { weekday: 'short', timeZone: 'UTC' }).slice(0, 3))}</small><b>${d.getUTCDate()}</b></button>`; }).join('');
    h += '</div>';
    if (!st.fecha) return h + '<p class="sub">Elegí un día con número de color.</p>';
    if (!st.libres.length) return h + '<div class="vacio">Ese día ya no quedan horarios. Probá con otro.</div>';
    const franjas = [['Mañana', x => +x.hora.slice(0, 2) < 13], ['Tarde', x => { const n = +x.hora.slice(0, 2); return n >= 13 && n < 19; }], ['Noche', x => +x.hora.slice(0, 2) >= 19]];
    franjas.forEach(([t, fn]) => { const hs = st.libres.filter(fn); if (hs.length) h += `<div class="franja">${t}</div><div class="horas">${hs.map(x => `<button class="hora ${st.t === x.t ? 'on' : ''}" data-hora="${esc(x.t)}">${esc(x.hora)}</button>`).join('')}</div>`; });
    return h;
  }

  // ===== Paso 5: datos y confirmar =====
  function vDatos() {
    let c = {}; try { c = JSON.parse(store.get(CK) || '{}'); } catch (e) {}
    const T = totales(), pr = st.prof ? P.find(p => p.id === st.prof) : null;
    return `<h2 class="tit">Confirmá tu turno</h2><div class="res" style="background:var(--card)"><div><span>Servicio</span><b>${esc(carrito().map(s => s.nombre).join(' + '))}</b></div>${carrito().some(s => extrasDe(s).length) ? `<div><span>Adicionales</span><b>${esc(carrito().flatMap(extrasDe).map(x => x.nombre).join(', '))}</b></div>` : ''}<div><span>Día</span><b>${esc(may(fLarga(st.t)))}</b></div><div><span>Hora</span><b>${esc(st.hora)} h · ${dur(T.min)}</b></div>${pr ? `<div><span>Con</span><b>${esc(pr.nombre)}</b></div>` : ''}<div><span>Total</span><b>${money(T.precio)}</b></div></div>
      <form id="f-datos" novalidate><label class="fld"><span>Tu nombre</span><input name="n" maxlength="40" autocomplete="name" placeholder="Ej: Lucía" value="${esc(c.n || '')}"></label>
      <label class="fld"><span>Tu celular (WhatsApp)</span><input name="t" inputmode="tel" maxlength="20" autocomplete="tel" placeholder="Ej: 351 555 1234" value="${esc(c.t || '')}"></label>
      <label class="chk"><input type="checkbox" name="ok"><span>Acepto que ${esc(L.nombre)} guarde mi nombre y celular para este turno y me escriba por WhatsApp sobre él. Alephia los guarda por cuenta del local.</span></label>
      ${senaDe(T.precio) ? `<div class="aviso" style="margin-bottom:12px">💳 Para confirmar el turno pagás una seña de <b>${money(senaDe(T.precio))}</b> con Mercado Pago. Tenés ${L.sena.minutos} minutos; si no, el horario se libera. El resto lo pagás en el local.</div>` : ''}
      <button class="btn" id="b-ok">${senaDe(T.precio) ? 'Reservar y pagar la seña' : 'Confirmar turno'}</button></form>
      <p class="nota">${L.cancelar_horas ? `Podés cancelar o cambiar el turno desde tu celu hasta ${L.cancelar_horas} ${L.cancelar_horas === 1 ? 'hora' : 'horas'} antes.` : 'Podés cancelar o cambiar el turno desde tu celu.'}</p>`;
  }

  async function cargarDias() {
    st.dias = []; st.fecha = null; st.t = null; st.libres = []; st.pag = 0;
    try { st.dias = await rpc('tur_dias', { p_slug: slug, p_servs: st.cart, p_extras: [...st.extras], p_prof: st.prof }) || []; }
    catch (e) { toast(e.message); }
    if (st.dias.length) await elegirDia(st.dias[0], true);
  }
  async function elegirDia(k, sinPintar) {
    st.fecha = k; st.t = null; st.libres = [];
    const hoy = parseDia(isoDia(new Date(Date.now() - 3 * 3600e3)));
    st.pag = Math.max(0, Math.floor((parseDia(k) - hoy) / (14 * 864e5)));
    try { st.libres = await rpc('tur_libres', { p_slug: slug, p_servs: st.cart, p_extras: [...st.extras], p_prof: st.prof, p_fecha: k }) || []; }
    catch (e) { toast(e.message); }
    if (!sinPintar) pintar();
  }

  async function ir(p) {
    st.paso = p;
    if (p === 'cuando') { app.querySelectorAll('[data-seguir]').forEach(b => { b.disabled = true; b.textContent = 'Buscando horarios…'; }); await cargarDias(); }
    pintar(); window.scrollTo(0, 0);
  }
  function siguiente() {
    const a = pasos().map(x => x[0]), i = a.indexOf(st.paso);
    if (st.paso === 'srv') {
      const ps = profsPosibles();
      if (!ps.length) return toast('Nadie hace todos esos servicios en un mismo turno: reservalos por separado');
      if (ps.length === 1) st.prof = ps[0].id; else if (st.prof && !ps.some(p => p.id === st.prof)) st.prof = null;
    }
    if (i >= 0 && i < a.length - 1) ir(a[i + 1]);
  }
  function anterior() { const a = pasos().map(x => x[0]), i = a.indexOf(st.paso); if (i > 0) ir(a[i - 1]); }

  function enlazar() {
    app.querySelectorAll('[data-seguir]').forEach(b => b.onclick = siguiente);
    app.querySelectorAll('[data-atras]').forEach(b => b.onclick = anterior);
    app.querySelectorAll('[data-quitar]').forEach(b => b.onclick = () => toggleSrv(b.dataset.quitar));
    app.querySelectorAll('[data-ver]').forEach(b => b.onclick = e => { e.preventDefault(); verTurno(b.dataset.ver); });
    if (st.paso === 'srv') enlazarServicios();
    app.querySelectorAll('[data-ext]').forEach(b => b.onclick = () => { const id = b.dataset.ext; st.extras.has(id) ? st.extras.delete(id) : st.extras.add(id); pintar(); });
    app.querySelectorAll('[data-prof]').forEach(b => b.onclick = () => { st.prof = b.dataset.prof || null; pintar(); });
    app.querySelectorAll('[data-pag]').forEach(b => b.onclick = () => { st.pag = Math.max(0, st.pag + +b.dataset.pag); pintar(); });
    app.querySelectorAll('[data-dia]').forEach(b => b.onclick = () => elegirDia(b.dataset.dia));
    app.querySelectorAll('[data-hora]').forEach(b => b.onclick = () => { const x = st.libres.find(y => y.t === b.dataset.hora); st.t = x.t; st.hora = x.hora; pintar(); if (innerWidth < 900) setTimeout(() => window.scrollTo({ top: document.body.scrollHeight, behavior: 'smooth' }), 50); });
    const f = document.getElementById('f-datos');
    if (f) f.onsubmit = reservar;
  }
  function enlazarServicios() {
    const lista = document.getElementById('lista');
    const bindLista = () => {
      lista.querySelectorAll('[data-srv]').forEach(b => b.onclick = () => toggleSrv(b.dataset.srv));
      lista.querySelectorAll('[data-mas]').forEach(b => b.onclick = () => { const id = b.dataset.mas; st.abiertos.has(id) ? st.abiertos.delete(id) : st.abiertos.add(id); lista.innerHTML = listaServicios(); bindLista(); });
    };
    if (lista) bindLista();
    const q = document.getElementById('q');
    if (q) q.oninput = () => { st.q = q.value; lista.innerHTML = listaServicios(); bindLista(); };
    app.querySelectorAll('[data-cat]').forEach(b => b.onclick = () => { st.cat = b.dataset.cat; app.querySelectorAll('[data-cat]').forEach(x => x.classList.toggle('on', x === b)); lista.innerHTML = listaServicios(); bindLista(); });
  }
  function toggleSrv(id) {
    const i = st.cart.indexOf(id);
    if (i >= 0) { st.cart.splice(i, 1); (servDe(id).extras || []).forEach(x => st.extras.delete(x.id)); }
    else { if (st.cart.length >= 5) return toast('Hasta 5 servicios por turno'); st.cart.push(id); }
    st.t = null;
    const y = window.scrollY; pintar(); window.scrollTo(0, y);
  }

  async function reservar(e) {
    e.preventDefault(); if (st.enviando) return;
    const f = e.target, n = f.n.value.trim(), t = f.t.value.trim();
    if (!n) return toast('Escribí tu nombre');
    if (t.replace(/\D/g, '').length < 8) return toast('Revisá el número de celular');
    if (!f.ok.checked) return toast('Tildá la casilla para reservar');
    st.enviando = true; const b = document.getElementById('b-ok'); b.disabled = true; b.textContent = 'Reservando…';
    try {
      const r = await rpc('tur_reservar', { p_slug: slug, p_servs: st.cart, p_extras: [...st.extras], p_prof: st.prof, p_inicio: st.t, p_nombre: n, p_tel: t, p_acepto: true, p_reemplaza: st.reemplaza });
      store.set(CK, JSON.stringify({ n, t }));
      if (st.reemplaza) olvidarTurno(st.reemplaza);
      guardarTurno(r.codigo, r.turno.inicio);
      history.replaceState(null, '', location.pathname + location.search + '#t=' + r.codigo);
      confirmado(r.codigo, r.turno, true);
      if (r.turno.estado === 'pendiente') pagarSena(r.codigo, document.getElementById('b-pagar'));
    } catch (x) {
      toast(x.message);
      if (/no está libre/.test(x.message)) { st.paso = 'cuando'; await elegirDia(st.fecha); return; }
      b.disabled = false; b.textContent = senaDe(totales().precio) ? 'Reservar y pagar la seña' : 'Confirmar turno';
    } finally { st.enviando = false; }
  }

  // ===== Turno confirmado / ver mi turno =====
  function calLink(T) {
    const z = d => new Date(d).toISOString().replace(/[-:]/g, '').replace(/\.\d{3}/, '');
    const q = new URLSearchParams({ action: 'TEMPLATE', text: T.servicio + ' · ' + T.local.nombre, dates: z(T.inicio) + '/' + z(T.fin), details: 'Turno' + (T.profesional ? ' con ' + T.profesional : '') + '. Para cancelar o cambiarlo: ' + location.href, location: T.local.direccion || '' });
    return 'https://calendar.google.com/calendar/render?' + q.toString();
  }
  function confirmado(cod, T, nuevo) {
    const n = waNum(T.local.wa);
    const msg = `¡Hola! Reservé un turno en ${T.local.nombre}: ${T.servicio}, el ${fLarga(T.inicio)} a las ${fHora(T.inicio)}${T.profesional ? ' con ' + T.profesional : ''}. Soy ${T.nombre}.`;
    const cancel = T.estado === 'cancelado', pasado = new Date(T.inicio) < Date.now(), pend = T.estado === 'pendiente';
    clearInterval(espera);
    let h = cabecera() + `<div class="ok"><div class="okc">`;
    if (pend) h += `<div class="ic" style="background:#fef3c7">⏳</div><h2>Falta la seña</h2><p class="sub" style="margin-top:6px">Tu horario está guardado hasta las <b>${esc(fHora(T.pago_vence))}</b>. Pagá la seña de <b>${money(T.sena)}</b> para confirmarlo.</p><button class="btn" id="b-pagar" style="margin-top:14px">💳 Pagar la seña con Mercado Pago</button><p class="nota">Si ya pagaste, esperá unos segundos: esta pantalla se actualiza sola.</p>`;
    else if (cancel) h += `<div class="ic" style="background:#fee2e2">✕</div><h2>Turno cancelado</h2><p class="sub" style="margin-top:6px">${T.cancelado_por === 'local' ? 'El local canceló este turno. Escribiles si querés coordinar otro.' : 'Cancelaste este turno. ¡Te esperamos otro día!'}</p>`;
    else if (nuevo) h += `<div class="ic">✅</div><h2>¡Turno confirmado!</h2><p class="sub" style="margin-top:6px">Te esperamos, ${esc(String(T.nombre).split(' ')[0])}.</p>`;
    else h += `<div class="ic">📅</div><h2>Tu turno</h2>${pasado ? '<p class="sub" style="margin-top:6px">Este turno ya pasó.</p>' : ''}`;
    h += `<div class="res"><div><span>Servicio</span><b>${esc(T.servicio)}</b></div>${(T.items || []).some(i => (i.extras || []).length) ? `<div><span>Adicionales</span><b>${esc(T.items.flatMap(i => i.extras || []).map(x => x.n).join(', '))}</b></div>` : ''}<div><span>Día</span><b>${esc(may(fLarga(T.inicio)))}</b></div><div><span>Hora</span><b>${esc(fHora(T.inicio))} a ${esc(fHora(T.fin))} h</b></div>${T.profesional ? `<div><span>Con</span><b>${esc(T.profesional)}</b></div>` : ''}<div><span>Total</span><b>${money(T.precio)}</b></div>${T.local.direccion ? `<div><span>Dónde</span><b>${esc(T.local.direccion)}</b></div>` : ''}</div>`;
    h += '<div class="acts">';
    if (T.sena && T.cobrado && !cancel) h += `<p class="nota" style="margin:-6px 0 4px">💳 Seña pagada: ${money(Math.min(T.cobrado, T.precio))}. ${T.precio > T.cobrado ? 'En el local pagás ' + money(T.precio - T.cobrado) + '.' : ''}</p>`;
    if (!cancel && !pend && n && nuevo) h += `<a class="btn wa" href="https://wa.me/${n}?text=${encodeURIComponent(msg)}" target="_blank" rel="noopener">💬 Avisar por WhatsApp</a>`;
    if (!cancel && !pend && !pasado) h += `<a class="btn gh" href="${esc(calLink(T))}" target="_blank" rel="noopener">📆 Agregar a mi calendario</a>`;
    if (T.puede_cancelar) h += `${pend ? '' : '<button class="btn gh" id="b-cambiar">🔁 Cambiar día u horario</button>'}<button class="btn gh" id="b-cancelar" style="color:var(--bad)">Cancelar turno</button>`;
    else if (!cancel && !pasado && n) h += `<a class="btn gh" href="https://wa.me/${n}" target="_blank" rel="noopener">💬 Escribirle al local</a>`;
    h += `<button class="btn ${nuevo || cancel ? 'gh' : ''}" id="b-otro">Sacar otro turno</button></div>`;
    if (nuevo && !pend) h += `<p class="nota">Guardamos tu turno en este celu: volvé a esta página para verlo, cambiarlo o cancelarlo.${T.local.cancelar_horas ? ` Se puede hasta ${T.local.cancelar_horas} ${T.local.cancelar_horas === 1 ? 'hora' : 'horas'} antes.` : ''}</p>`;
    else if (!cancel && !T.puede_cancelar && !pasado) h += `<p class="nota">Ya no se puede cancelar por acá: escribile al local.</p>`;
    h += `</div></div><div class="foot">Reservas online por <b>Alephia</b></div>`;
    app.innerHTML = h; window.scrollTo(0, 0);
    document.getElementById('b-otro').onclick = () => { history.replaceState(null, '', location.pathname + location.search); Object.assign(st, { paso: 'srv', cart: [], prof: null, t: null, fecha: null, reemplaza: null }); st.extras.clear(); pintar(); window.scrollTo(0, 0); };
    const bc = document.getElementById('b-cancelar');
    if (bc) bc.onclick = async () => {
      if (!bc.dataset.sure) { bc.dataset.sure = 1; bc.textContent = '¿Seguro? Tocá de nuevo para cancelar'; return; }
      try { const r = await rpc('tur_cancelar', { p_codigo: cod }); olvidarTurno(cod); toast('Turno cancelado'); confirmado(cod, r, false); } catch (x) { toast(x.message); }
    };
    const bp = document.getElementById('b-pagar');
    if (bp) bp.onclick = () => pagarSena(cod, bp);
    let vueltas = 0;
    if (pend) espera = setInterval(async () => { if (document.hidden) return; try {
      if (vueltas++ % 3 === 0) await fetch(C.url + '/functions/v1/tur-pago', { method: 'POST', headers: { 'Content-Type': 'application/json', apikey: C.key }, body: JSON.stringify({ codigo: cod, verificar: true }) }).catch(() => {});
      const N = await rpc('tur_mi_turno', { p_codigo: cod }); if (N && N.estado !== 'pendiente') { confirmado(cod, N, N.estado === 'confirmado'); if (N.estado === 'confirmado') toast('¡Seña recibida! Tu turno está confirmado'); } } catch (e) {} }, 4000);
    const bm = document.getElementById('b-cambiar');
    if (bm) bm.onclick = () => { Object.assign(st, { paso: 'srv', cart: [], prof: null, t: null, fecha: null, reemplaza: cod }); st.extras.clear(); history.replaceState(null, '', location.pathname + location.search); pintar(); window.scrollTo(0, 0); };
  }
  async function verTurno(cod) {
    let T = null;
    try { T = await rpc('tur_mi_turno', { p_codigo: cod }); } catch (e) {}
    if (!T || T.local.slug !== slug) { olvidarTurno(cod); history.replaceState(null, '', location.pathname + location.search); toast('No encontramos ese turno'); return pintar(); }
    history.replaceState(null, '', location.pathname + location.search + '#t=' + cod);
    confirmado(cod, T, false);
  }
  window.addEventListener('hashchange', () => { const c = new URLSearchParams(location.hash.slice(1)).get('t'); if (c && L) verTurno(c); });

  iniciar();
})();
