// Panel del dueño: solo él lo ve, con su cuenta
(function () {
  'use strict';
  const { $, $$, esc, money, rpc, toast, setColor, store, fecha, linkCartel } = FID;
  const A = window.FID_ACCESO;
  const v = $('#v-dueno');
  let locs = [], loc = null, D = null, negs = [], neg = null, tab = store.get('fid-dueno-tab') || 'cartel';

  A.iniciar(async u => {
    try { await rpc('fid_reclamar'); } catch (e) {}
    try { await rpc('tur_reclamar'); } catch (e) {}
    locs = await rpc('fid_mis_locales') || [];
    let tl = []; try { tl = await rpc('tur_mis_locales') || []; } catch (e) {}
    // Cada negocio: su cartel, su turnero, o los dos
    negs = locs.map(l => ({ id: l.id, nombre: l.nombre, fid: l, tur: tl.find(t => t.fid_local_id === l.id) || null }))
      .concat(tl.filter(t => !locs.some(l => l.id === t.fid_local_id)).map(t => ({ id: t.id, nombre: t.nombre, fid: null, tur: t })));
    if (!negs.length) { $('#none-mail').textContent = u.email; return A.show('v-none'); }
    const lastId = store.get('fid-dueno-local');
    neg = negs.find(n => n.id === lastId) || negs[0];
    await cargar();
  });

  async function cargar() {
    if (!neg.fid) tab = 'reservas'; else if (!neg.tur) tab = 'cartel';
    loc = neg.fid;
    if (tab === 'reservas') { A.show('v-dueno'); return window.FID_RESERVAS.montar(v, neg.tur.id, { cabecera, enlazar: enlazarComun }); }
    D = await rpc('fid_dueno', { p_local: loc.id });
    A.show('v-dueno'); pintar();
  }

  // Encabezado compartido por "Cartel" y "Reservas"
  function cabecera(o) {
    const conCaja = tab === 'cartel' && D && D.local && D.local.modo !== 'ninguno';
    let h = `<div class="pnl"><div class="pnl-hd"><div class="av ${o.logo ? 'conlogo' : ''}">${o.logo ? `<img src="${esc(o.logo)}" alt="">` : esc(o.emoji)}</div><div><h1>${esc(o.nombre)}</h1><small>Panel del dueño</small></div><div class="sp" style="display:flex;gap:8px;flex-wrap:wrap">${negs.length > 1 ? `<select id="pick" class="btn gh sm">${negs.map(x => `<option value="${esc(x.id)}" ${x.id === neg.id ? 'selected' : ''}>${esc(x.nombre)}</option>`).join('')}</select>` : ''}${conCaja ? '<button class="btn gh sm" id="b-caja">Abrir la caja</button>' : ''}<button class="btn gh sm" id="b-salir">Salir</button></div></div>`;
    if (neg.fid && neg.tur) h += `<div class="ptabs"><button data-ptab="cartel" class="${tab === 'cartel' ? 'on' : ''}">🏷️ Cartel</button><button data-ptab="reservas" class="${tab === 'reservas' ? 'on' : ''}">📅 Reservas</button></div>`;
    return h;
  }
  function enlazarComun() {
    $('#b-salir').onclick = () => A.salir();
    const pk = $('#pick'); if (pk) pk.onchange = async () => { neg = negs.find(x => x.id === pk.value); store.set('fid-dueno-local', neg.id); await cargar(); };
    $$('[data-ptab]', v).forEach(b => b.onclick = async () => { tab = b.dataset.ptab; store.set('fid-dueno-tab', tab); await cargar(); window.scrollTo(0, 0); });
  }

  function avisos() {
    const out = [], hace7 = Date.now() - 7 * 864e5;
    const cs = D.cargas.filter(x => (x.tipo === 'sello' || x.tipo === 'puntos') && new Date(x.t) > hace7).sort((a, b) => new Date(a.t) - new Date(b.t));
    const porCli = {}; cs.forEach(x => (porCli[x.cid || x.cliente] = porCli[x.cid || x.cliente] || []).push(x));
    Object.values(porCli).forEach(a => { for (let i = 0; i + 2 < a.length; i++) if (new Date(a[i + 2].t) - new Date(a[i].t) < 864e5) { out.push(`<b>${esc(a[i].cliente)}</b> tuvo ${Math.max(3, a.length)} cargas en menos de 24 h (cargó ${esc([...new Set(a.map(x => x.empleado))].join(', '))}).`); break; } });
    const porEmp = {}; cs.forEach(x => porEmp[x.empleado] = (porEmp[x.empleado] || 0) + 1); const ks = Object.keys(porEmp);
    if (ks.length > 1) { const avg = cs.length / ks.length; ks.forEach(k => { if (porEmp[k] >= avg * 1.8 && porEmp[k] >= 4) out.push(`<b>${esc(k)}</b> cargó ${porEmp[k]} veces esta semana, mucho más que el resto.`); }); }
    D.cargas.filter(x => x.tipo === 'rechazo' && new Date(x.t) > hace7).forEach(x => out.push(`<b>${esc(x.cliente)}</b> rechazó una carga de ${esc(x.empleado)} (${esc(x.det)}): dijo que no fue él.`));
    return out;
  }

  const premRow = p => `<div class="prow"><input placeholder="Puntos" inputmode="numeric" value="${esc(p.pts)}" aria-label="Puntos"><input placeholder="Premio (ej: 10% off)" maxlength="50" value="${esc(p.txt)}" aria-label="Premio"><button type="button" class="rm" aria-label="Quitar">×</button></div>`;
  const srvRow = x => `<div class="prow" style="grid-template-columns:1fr 110px 40px"><input placeholder="Servicio (ej: Corte)" maxlength="30" value="${esc(x.n)}" aria-label="Servicio"><input placeholder="Puntos" inputmode="numeric" value="${esc(x.pts)}" aria-label="Puntos"><button type="button" class="rm" aria-label="Quitar">×</button></div>`;

  function pintar() {
    const l = D.local, E = D.eventos || {}, s = l.modo === 'sellos', conPts = l.modo !== 'ninguno', B = l.btn || {};
    setColor(v, l.color); document.title = l.nombre + ' · Panel';
    const mx = Math.max(1, ...D.semana.map(d => d.n));
    const dia = d => new Date(d + 'T12:00:00').toLocaleDateString('es-AR', { weekday: 'short' }).slice(0, 3);
    let h = cabecera({ nombre: l.nombre, logo: FID.img(l.logo), emoji: l.emoji });
    if (!l.activo) h += `<div class="paused">⏸ El servicio está pausado: tus clientes no ven la página. Hablá con Alephia para reactivarlo.</div>`;
    // Recordatorio de la mensualidad: desde 3 días antes. Nunca se corta solo.
    if (l.activo && +l.precio > 0 && l.vence) {
      const [yy, mm, dd0] = String(l.vence).split('-').map(Number), hoy = new Date(); hoy.setHours(0, 0, 0, 0);
      const dd = Math.round((new Date(yy, mm - 1, dd0) - hoy) / 864e5), fe = new Date(yy, mm - 1, dd0).toLocaleDateString('es-AR', { day: 'numeric', month: 'long' });
      if (dd < 0) h += `<div class="pago late">💳 Tu mensualidad venció el ${fe}. Alephia se va a comunicar con vos para coordinar el pago.</div>`;
      else if (dd <= 3) h += `<div class="pago">📅 Recordatorio: tu mensualidad de ${money(l.precio)} vence ${dd === 0 ? 'hoy' : dd === 1 ? 'mañana' : 'el ' + fe}. Así tu cartel sigue funcionando sin cortes.</div>`;
    }
    const av = conPts ? avisos() : [];
    if (av.length) h += `<div class="sec-t">⚠️ Para revisar</div>` + av.map(x => `<div class="av2">⚠️<div>${x}</div></div>`).join('');
    h += `<div class="sec-t">🎨 Cómo se ve tu página</div><div class="cfg"><div id="imgs"></div><p class="sub" style="margin-top:10px;font-size:13px"><a href="${esc(linkCartel(l.slug))}" target="_blank" rel="noopener">Ver mi página como la ven mis clientes ↗</a></p></div>`;
    h += `<div class="kpis"><div class="kpi"><b>${E.scan || 0}</b><span>Toques y escaneos (30 días)</span></div>`;
    if (B.google && B.google.on) h += `<div class="kpi"><b>${E.review || 0}</b><span>Fueron a dejar reseña</span></div>`;
    [['ig', 'Fueron a Instagram'], ['wa', 'Abrieron WhatsApp'], ['wifi', 'Pidieron el Wi-Fi']].forEach(([k, t]) => { if (B[k] && B[k].on) h += `<div class="kpi"><b>${E[k] || 0}</b><span>${t}</span></div>`; });
    if (neg.tur || (B.turnos && B.turnos.on)) h += `<div class="kpi"><b>${E.turnos || 0}</b><span>Fueron a sacar turno</span></div>`;
    if (conPts) h += `<div class="kpi"><b>${D.clientes}</b><span>Clientes con tarjeta</span></div><div class="kpi"><b>${D.volvieron}</b><span>Volvieron más de una vez</span></div><div class="kpi"><b>${D.dados}</b><span>${s ? 'Sellos dados' : 'Puntos dados'} (30 días)</span></div><div class="kpi"><b>${D.premios}</b><span>Premios entregados</span></div>`;
    h += `</div><div class="sec-t">Toques y escaneos de la semana</div><div class="bars">${D.semana.map(d => `<div style="height:${d.n / mx * 100}%"><em>${d.n}</em><span>${dia(d.dia)}</span></div>`).join('')}</div>`;
    if (conPts) {
      h += `<div class="sec-t">👥 Empleados de la caja</div><div class="cfg"><div>${D.empleados.map(e => `<div class="emp"><b>${esc(e.nombre)}</b><button class="btn gh sm" data-del="${esc(e.id)}" style="color:var(--bad)">Quitar</button></div>`).join('') || '<p class="sub">Todavía no cargaste empleados. Sin empleados, la caja la abrís vos desde “Abrir la caja”.</p>'}</div>
       <form id="f-emp" class="two" style="margin-top:12px;grid-template-columns:1fr 120px auto;align-items:end" novalidate><label class="fld" style="margin:0"><span>Nombre</span><input name="n" maxlength="30"></label><label class="fld" style="margin:0"><span>PIN (4 números)</span><input name="p" inputmode="numeric" maxlength="4" autocomplete="off"></label><button class="btn dk">Agregar</button></form>
       <p class="sub" style="margin-top:10px;font-size:13px">Cada empleado entra a la caja con su PIN una sola vez y queda abierta en su celu. Si alguien deja de trabajar, tocá “Quitar” y su caja se cierra al instante. Link de la caja: <b>${esc(FID.C.sitio.replace(/^https:\/\//, ''))}/caja/${esc(l.slug)}</b></p></div>`;
      h += `<div class="sec-t">${s ? '🎟️ Tu tarjeta de sellos' : '💎 Puntos y premios'}</div><form class="cfg" id="f-cfg" novalidate>`;
      if (s) h += `<div class="two"><label class="fld"><span>Sellos para el premio</span><select name="meta">${[5, 6, 8, 10, 12].map(n => `<option ${n === l.sellos.meta ? 'selected' : ''}>${n}</option>`).join('')}</select></label><label class="fld"><span>Premio</span><input name="premio" maxlength="60" value="${esc(l.sellos.premio)}"></label></div>`;
      else {
        const P = l.puntos;
        h += `<label class="fld"><span>¿Cómo se suman?</span><select name="tipo"><option value="servicios" ${P.tipo === 'servicios' ? 'selected' : ''}>Por servicio o producto (el empleado toca lo que hizo)</option><option value="monto" ${P.tipo === 'monto' ? 'selected' : ''}>Por monto de la compra</option></select></label>
         <div id="cf-srv" ${P.tipo === 'servicios' ? '' : 'hidden'}><span class="lbl">Servicios y cuántos puntos dan</span><div id="srvs" style="margin-top:6px">${P.servicios.map(srvRow).join('')}</div><button type="button" class="btn gh sm" id="b-adds" style="margin:4px 0 14px">+ Agregar servicio</button></div>
         <label class="fld" id="cf-monto" ${P.tipo === 'monto' ? '' : 'hidden'}><span>1 punto cada (pesos de compra)</span><input name="cada" inputmode="numeric" value="${P.cada}"></label>
         <span class="lbl">Premios</span><div id="prems" style="margin-top:6px">${P.premios.map(premRow).join('')}</div><button type="button" class="btn gh sm" id="b-addp" style="margin:4px 0 14px">+ Agregar premio</button>`;
      }
      h += `<span class="lbl" style="display:block;margin:6px 0">Topes (para que nadie sume de más)</span><div class="two">${s ? `<label class="fld"><span>1 sello cada</span><select name="horas">${[3, 6, 12, 24, 48].map(n => `<option value="${n}" ${n === l.topes.horas ? 'selected' : ''}>${n} horas</option>`).join('')}</select></label>` : `<label class="fld"><span>Máximo de puntos por carga</span><input name="maxPts" inputmode="numeric" value="${l.topes.maxPts}"></label>`}<label class="fld"><span>Cargas por día por cliente</span><select name="dia">${[1, 2, 3, 5].map(n => `<option ${n === l.topes.dia ? 'selected' : ''}>${n}</option>`).join('')}</select></label></div><button class="btn dk">Guardar</button></form>`;
      h += `<div class="sec-t">🧾 Historial de cargas (30 días)</div><div style="overflow-x:auto"><table class="tbl"><tr><th>Cuándo</th><th>Cliente</th><th>Qué</th><th>Cargó</th></tr>${D.cargas.slice(0, 60).map(x => `<tr><td>${fecha(x.t)}</td><td><b>${esc(x.cliente)}</b></td><td>${x.tipo === 'canje' ? '🎁 ' : x.tipo === 'rechazo' ? '🚫 No fue él: ' : ''}${esc(x.det)}${x.tipo === 'puntos' ? ' · +' + x.n : ''}</td><td>${esc(x.empleado)}</td></tr>`).join('') || '<tr><td colspan="4">Todavía no hay cargas.</td></tr>'}</table></div>`;
      h += `<div class="sec-t">👤 Clientes</div><div class="cfg"><div class="srch"><input id="cl-q" placeholder="Buscar por nombre o celular" aria-label="Buscar cliente"></div><div id="cl-res" style="margin-top:10px"></div><p class="sub" style="margin-top:8px;font-size:13px">Podés corregir el nombre o el celular, o borrar la tarjeta si el cliente lo pide. Los ${s ? 'sellos' : 'puntos'} solo se suman desde la caja.</p></div>`;
      if (D.top.length) h += `<div class="sec-t">Clientes que más vienen</div><div style="overflow-x:auto"><table class="tbl"><tr><th>Cliente</th><th>Visitas</th><th>${s ? 'Sellos' : 'Puntos'}</th><th>Última vez</th></tr>${D.top.map(c => `<tr><td><b>${esc(c.nombre)}</b></td><td>${c.visitas}</td><td>${s ? c.sellos + '/' + l.sellos.meta : c.puntos}</td><td>${c.ultima ? fecha(c.ultima, { day: 'numeric', month: 'short' }) : '—'}</td></tr>`).join('')}</table></div>`;
    }
    h += `<p class="gnote">ℹ️ Los sellos y puntos se dan por comprar, nunca por dejar reseña, y el botón de reseña lo ven todos tus clientes por igual. Así lo pide Google para que tus reseñas no se borren.<br>Los botones del cartel y a dónde lleva los cambia Alephia: escribinos si querés modificar algo.</p></div>`;
    v.innerHTML = h;
    enlazar();
  }

  let editando = null;
  async function buscarClientes() {
    const l = D.local, box = $('#cl-res'); if (!box) return;
    let L;
    try { L = await rpc('fid_dueno_clientes', { p_local: l.id, p_q: $('#cl-q').value }); } catch (e) { return toast(e.message); }
    const s = l.modo === 'sellos';
    box.innerHTML = L.length ? L.map(c => editando === c.id
      ? `<div class="cl" style="border-color:var(--c)"><form class="cl-ed" data-id="${esc(c.id)}" style="width:100%" novalidate><div class="two"><label class="fld" style="margin:0"><span>Nombre</span><input name="n" maxlength="40" value="${esc(c.nombre)}"></label><label class="fld" style="margin:0"><span>Celular</span><input name="t" inputmode="tel" maxlength="20" value="${esc(c.telefono)}"></label></div><div class="mact"><button type="button" class="btn gh sm" data-borrar="${esc(c.id)}" style="margin-right:auto;color:var(--bad)">Borrar tarjeta</button><button type="button" class="btn gh sm" data-cancel>Cancelar</button><button class="btn dk sm">Guardar</button></div></form></div>`
      : `<div class="cl"><div class="ini">${esc(c.nombre[0] || '?')}</div><div class="who"><b>${esc(c.nombre)}</b><small>${esc(c.telefono)} · ${s ? c.sellos + '/' + l.sellos.meta + ' sellos' : c.puntos + ' puntos'} · ${c.visitas} ${c.visitas === 1 ? 'visita' : 'visitas'}</small></div><button class="btn gh sm" data-editar="${esc(c.id)}">Editar</button></div>`).join('')
      : `<div class="empty">${$('#cl-q').value ? 'No encontramos a nadie con eso.' : 'Todavía no hay clientes con tarjeta.'}</div>`;
    box.querySelectorAll('[data-editar]').forEach(b => b.onclick = () => { editando = b.dataset.editar; buscarClientes(); });
    box.querySelectorAll('[data-cancel]').forEach(b => b.onclick = () => { editando = null; buscarClientes(); });
    box.querySelectorAll('form.cl-ed').forEach(fm => fm.onsubmit = async e => {
      e.preventDefault();
      if (!fm.n.value.trim()) return toast('Escribí el nombre');
      if (fm.t.value.replace(/\D/g, '').length < 8) return toast('Revisá el número de celular');
      try { await rpc('fid_dueno_cliente_editar', { p_local: l.id, p_cliente: fm.dataset.id, p_nombre: fm.n.value, p_tel: fm.t.value }); editando = null; toast('Datos guardados ✔'); buscarClientes(); }
      catch (x) { toast(x.message); }
    });
    box.querySelectorAll('[data-borrar]').forEach(b => b.onclick = async () => {
      if (!b.dataset.sure) { b.dataset.sure = 1; b.textContent = '¿Seguro? Se pierden sus ' + (s ? 'sellos' : 'puntos') + '. Tocá de nuevo'; return; }
      try { await rpc('fid_dueno_cliente_borrar', { p_local: l.id, p_cliente: b.dataset.borrar }); editando = null; toast('Tarjeta borrada'); await cargar(); } catch (x) { toast(x.message); }
    });
  }

  function enlazar() {
    const l = D.local;
    FID.editorImagenes($('#imgs'), l, () => pintar());
    enlazarComun();
    const bc = $('#b-caja');
    if (bc) bc.onclick = async () => { try { const r = await rpc('fid_dueno_caja', { p_local: l.id }); store.set('fid-caja-' + l.slug, r.token); location.href = '/caja/' + l.slug; } catch (e) { toast(e.message); } };
    $$('[data-del]', v).forEach(b => b.onclick = async () => {
      if (!b.dataset.sure) { b.dataset.sure = 1; b.textContent = '¿Seguro?'; return; }
      try { await rpc('fid_dueno_empleado_quitar', { p_local: l.id, p_empleado: b.dataset.del }); toast('Empleado quitado: su caja ya se cerró'); await cargar(); } catch (e) { toast(e.message); }
    });
    const fe = $('#f-emp');
    if (fe) fe.onsubmit = async e => {
      e.preventDefault(); const n = fe.n.value.trim(), p = fe.p.value.trim();
      if (!n) return toast('Escribí el nombre'); if (!/^\d{4}$/.test(p)) return toast('El PIN son 4 números');
      try { await rpc('fid_dueno_empleado', { p_local: l.id, p_nombre: n, p_pin: p }); toast(n + ' ya puede usar la caja con su PIN'); await cargar(); } catch (x) { toast(x.message); }
    };
    const q = $('#cl-q');
    if (q) { let t; q.oninput = () => { clearTimeout(t); t = setTimeout(buscarClientes, 300); }; buscarClientes(); }
    const f = $('#f-cfg'); if (!f) return;
    const bindRm = () => $$('.rm', f).forEach(b => b.onclick = () => b.parentElement.remove()); bindRm();
    const ap = $('#b-addp'); if (ap) ap.onclick = () => { $('#prems').insertAdjacentHTML('beforeend', premRow({ pts: '', txt: '' })); bindRm(); };
    const as = $('#b-adds'); if (as) as.onclick = () => { $('#srvs').insertAdjacentHTML('beforeend', srvRow({ n: '', pts: '' })); bindRm(); };
    if (f.tipo) f.tipo.onchange = () => { $('#cf-srv').hidden = f.tipo.value !== 'servicios'; $('#cf-monto').hidden = f.tipo.value !== 'monto'; };
    f.onsubmit = async e => {
      e.preventDefault(); const p = { tope_dia: +f.dia.value };
      if (l.modo === 'sellos') { p.sellos_meta = +f.meta.value; p.sellos_premio = f.premio.value; p.tope_horas = +f.horas.value; }
      else {
        const num = x => +String(x).replace(/\D/g, '');
        p.puntos_tipo = f.tipo.value;
        p.servicios = $$('#srvs .prow', f).map(r => ({ n: r.children[0].value.trim(), pts: num(r.children[1].value) })).filter(x => x.n || x.pts);
        p.premios = $$('#prems .prow', f).map(r => ({ pts: num(r.children[0].value), txt: r.children[1].value.trim() })).filter(x => x.txt || x.pts);
        if (p.puntos_tipo === 'monto') { const c = num(f.cada.value); if (!c) return toast('Poné cada cuántos pesos se suma 1 punto'); p.puntos_cada = c; }
        else if (!p.servicios.length) return toast('Cargá al menos un servicio con sus puntos');
        const mp = num(f.maxPts.value); if (!mp) return toast('Poné el máximo de puntos por carga'); p.tope_max_pts = mp;
      }
      const b = f.querySelector('button.dk'); b.disabled = true;
      try { await rpc('fid_dueno_cfg', { p_local: l.id, p }); toast('Guardado ✔'); await cargar(); } catch (x) { toast(x.message); b.disabled = false; }
    };
  }
})();
