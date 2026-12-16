// Panel de Alephia: todos los locales, qué contrató cada uno y si pagó
(function () {
  'use strict';
  const { $, $$, esc, money, rpc, toast, linkCartel } = FID;
  const A = window.FID_ACCESO;
  const v = $('#v-adm');
  const BTNS = { google: { t: 'Reseña en Google', i: '⭐' }, ig: { t: 'Instagram', i: '📸' }, wa: { t: 'WhatsApp', i: '💬' }, wifi: { t: 'Wi-Fi', i: '📶' }, turnos: { t: 'Turnos (otro sistema)', i: '📅' } };
  const MODOS = { ninguno: { t: 'Sin puntos', i: '✖️' }, sellos: { t: 'Sellos', i: '🎟️' }, puntos: { t: 'Puntos', i: '💎' } };
  // Planes que vende Alephia: al elegir uno se cargan sus valores (después se pueden tocar)
  const PLANES = {
    base: { t: 'Base', d: 'Directo a su reseña de Google', precio: 0 },
    intermedio: { t: 'Intermedio', d: 'Página con botones', precio: 10000 },
    pro: { t: 'Pro', d: '+ sellos o puntos', precio: 20000 }
  };
  const COLORS = ['#0f9d8a', '#2E6BDB', '#8B5E3C', '#C2185B', '#E2671E', '#6D4AFF', '#1F2937', '#15803D'];
  let L = [], filt = 'todos';

  let P = { sistemas: [], clientes: [] }, tab = FID.store.get('adm-tab') || 'resumen', T = { locales: [], carteles: [] };
  const cargarT = async () => { try { T = await rpc('tur_admin'); } catch (e) { T = { locales: [], carteles: [] }; } };

  A.iniciar(async u => {
    try { [L, P] = await Promise.all([rpc('fid_admin'), rpc('adm_panel')]); }
    catch (e) { $('#none-mail').textContent = u.email; return A.show('v-none'); }
    await cargarT(); A.show('v-adm'); pintar();
  });
  async function recargar() { [L, P] = await Promise.all([rpc('fid_admin'), rpc('adm_panel')]); await cargarT(); pintar(); }

  const hoy = () => { const d = new Date(); d.setHours(0, 0, 0, 0); return d; };
  const parseD = s => { const [y, m, d] = s.split('-').map(Number); return new Date(y, m - 1, d); };
  const fmtD = s => parseD(s).toLocaleDateString('es-AR', { day: 'numeric', month: 'short' });
  function vencInfo(l) {
    if (!(+l.precio)) return { c: 'ok', t: 'Sin mensualidad', libre: true };
    if (!l.vence) return { c: 'soon', t: 'Sin fecha de pago' };
    const dd = Math.round((parseD(l.vence) - hoy()) / 864e5);
    if (dd < 0) return { c: 'late', t: 'Vencido hace ' + (-dd) + (dd === -1 ? ' día' : ' días'), late: true, dd };
    if (dd === 0) return { c: 'late', t: 'Vence hoy', late: true, dd };
    if (dd <= 3) return { c: 'soon', t: 'Vence en ' + dd + (dd === 1 ? ' día' : ' días'), pronto: true, dd };
    return { c: 'ok', t: 'Al día' };
  }
  const sisDe = id => P.sistemas.find(x => x.id === id) || { id, nombre: id, emoji: '🧩', planes: [] };
  const planTxt = c => sisDe(c.sistema).planes.length ? (c.plan || 'Sin plan') : 'Sistema completo';
  // WhatsApp para cobrarle, con el mensaje armado
  function waCobro(c) {
    let n = String(c.whatsapp || '').replace(/\D/g, ''); if (n.length < 8) return '';
    if (!n.startsWith('54')) n = '549' + n;
    const t = `¡Hola! Te escribo de Alephia por la mensualidad de ${sisDe(c.sistema).nombre} (${c.nombre})${c.vence ? ', que vence el ' + fmtD(c.vence) : ''}. ¿Cuándo te queda cómodo pagarla?`;
    return 'https://wa.me/' + n + '?text=' + encodeURIComponent(t);
  }
  const waLink = n => { n = String(n || '').replace(/\D/g, ''); if (n.length < 8) return ''; if (!n.startsWith('54')) n = '549' + n; return 'https://wa.me/' + n; };
  const btnsOn = l => Object.keys(BTNS).filter(k => l.btn && l.btn[k] && l.btn[k].on);
  const cobrar = () => P.clientes.filter(c => c.activo && (vencInfo(c).late || vencInfo(c).pronto)).sort((a, b) => vencInfo(a).dd - vencInfo(b).dd);

  function pintar() {
    if (tab !== 'resumen' && !P.sistemas.some(x => x.id === tab)) tab = 'resumen';
    const pc = cobrar();
    const nCli = id => P.clientes.filter(c => c.sistema === id).length;
    const items = `<button data-tab="resumen" class="${tab === 'resumen' ? 'on' : ''}"><span class="ni">📊</span><span class="nt">Resumen</span>${pc.length ? `<em class="warn">${pc.length}</em>` : ''}</button>
      <span class="nsec">Sistemas</span>${P.sistemas.map(x => `<button data-tab="${esc(x.id)}" class="${tab === x.id ? 'on' : ''}"><span class="ni">${esc(x.emoji)}</span><span class="nt">${esc(x.nombre)}</span><em>${nCli(x.id)}</em></button>`).join('')}
      <button class="nuevo" data-sis><span class="ni">＋</span><span class="nt">Nuevo sistema</span></button>`;
    let h = `<div class="adm-lay"><aside class="side"><div class="logo"><span>aleph<b>ia</b></span></div><small class="sdesc">Mis sistemas y clientes</small><nav class="snav">${items}</nav><button class="abtn sout" data-out>Salir</button></aside>
      <div class="drawer" id="drawer" hidden><div class="dpanel"><div class="dhd"><div class="logo"><span>aleph<b>ia</b></span></div><button class="abtn" id="b-dx" aria-label="Cerrar menú">✕</button></div><nav class="snav">${items}</nav><button class="abtn sout" data-out>Salir</button></div></div>
      <main class="amain"><div class="mtop"><button class="abtn burger" id="b-menu" aria-label="Abrir menú">☰</button><div class="logo"><span>aleph<b>ia</b></span></div><span class="mcur">${tab === 'resumen' ? '📊 Resumen' : esc(sisDe(tab).emoji + ' ' + sisDe(tab).nombre)}</span></div>`;
    h += tab === 'resumen' ? vResumen(pc) : tab === 'fidelizacion' ? vFid() : tab === 'turnos' ? vTurnos() + vSistema(sisDe(tab)) : vSistema(sisDe(tab));
    v.innerHTML = h + '</main></div>';
    const dr = $('#drawer');
    $('#b-menu').onclick = () => { dr.hidden = false; };
    $('#b-dx').onclick = () => { dr.hidden = true; };
    dr.onclick = e => { if (e.target === dr) dr.hidden = true; };
    $$('[data-out]', v).forEach(b => b.onclick = () => A.salir());
    $$('[data-sis]', v).forEach(b => b.onclick = () => { dr.hidden = true; editarSistema(null); });
    $$('[data-tab]', v).forEach(b => b.onclick = () => { tab = b.dataset.tab; FID.store.set('adm-tab', tab); pintar(); window.scrollTo(0, 0); });
    $$('[data-cpay]', v).forEach(b => b.onclick = async () => {
      const c = P.clientes.find(x => x.id === b.dataset.cpay); if (!c) return;
      try { const d = await rpc(c.fid ? 'fid_admin_pago' : 'adm_cliente_pago', c.fid ? { p_local: c.id } : { p_id: c.id }); toast('Pago registrado · próximo: ' + fmtD(d)); await recargar(); } catch (e) { toast(e.message); }
    });
    if (tab === 'fidelizacion') enlazarFid();
    else if (tab !== 'resumen') { enlazarSistema(sisDe(tab)); if (tab === 'turnos') enlazarTurnos(); }
    else $$('[data-ir]', v).forEach(b => b.onclick = () => { tab = b.dataset.ir; FID.store.set('adm-tab', tab); pintar(); window.scrollTo(0, 0); });
  }

  // ===== Resumen: lo que hay que cobrar y cómo va cada sistema =====
  function vResumen(pc) {
    const act = P.clientes.filter(c => c.activo), mes = act.reduce((a, c) => a + (+c.precio || 0), 0);
    let h = `<div class="akpis"><div class="akpi"><b>${act.length}</b><span>Clientes activos</span></div><div class="akpi"><b>${money(mes)}</b><span>Entra por mes</span></div><div class="akpi ${pc.length ? 'warn' : ''}"><b>${pc.length}</b><span>Para cobrar</span></div></div>`;
    h += pc.length ? `<div class="cobrar"><b>💸 Para cobrar</b><span class="sub2">Nada se corta solo. Escribile y, cuando pague, tocá “Pagó el mes”.</span>${pc.map(c => { const vi = vencInfo(c), w = waCobro(c), s = sisDe(c.sistema); return `<div class="cb"><div><b>${esc(c.nombre)}</b><small>${esc(s.emoji)} ${esc(s.nombre)} · ${esc(planTxt(c))}</small><small class="${vi.c}">${vi.t} · ${money(c.precio)}</small></div><div class="ac">${w ? `<a class="wa" href="${esc(w)}" target="_blank" rel="noopener">💬 Escribirle</a>` : ''}<button class="pg" data-cpay="${esc(c.id)}">💵 Pagó el mes</button></div></div>`; }).join('')}</div>`
      : `<div class="cobrar ok"><b>✅ Nadie te debe</b><span class="sub2">Cuando a alguien le falten 3 días para pagar, aparece acá.</span></div>`;
    h += `<div class="sec-h">Tus sistemas</div><div class="sgrid">${P.sistemas.map(x => {
      const cs = P.clientes.filter(c => c.sistema === x.id), a = cs.filter(c => c.activo), deben = pc.filter(c => c.sistema === x.id).length;
      return `<button class="scard" data-ir="${esc(x.id)}"><span class="se">${esc(x.emoji)}</span><b>${esc(x.nombre)}</b><small>${x.planes.length ? 'Planes: ' + x.planes.map(esc).join(' · ') : 'Sistema completo'}</small><span class="sn"><span><b>${a.length}</b> ${a.length === 1 ? 'cliente' : 'clientes'}</span><span><b>${money(a.reduce((t, c) => t + (+c.precio || 0), 0))}</b>/mes</span></span>${deben ? `<span class="sd">💸 ${deben} para cobrar</span>` : ''}</button>`;
    }).join('')}</div>`;
    return h;
  }

  // ===== Un sistema cargado a mano (solo seguimiento) =====
  function vSistema(x) {
    const cs = P.clientes.filter(c => c.sistema === x.id).sort((a, b) => (b.activo - a.activo) || a.nombre.localeCompare(b.nombre));
    let h = `<div class="stit"><h2>${esc(x.emoji)} ${esc(x.nombre)}</h2><small>${x.planes.length ? 'Planes: ' + x.planes.map(esc).join(' · ') : 'Sistema completo (un solo plan)'}</small><div class="sp"><button class="abtn" id="b-esis">✏️ Editar sistema</button><button class="abtn amb" id="b-cnew">+ Nuevo cliente</button></div></div>`;
    h += cs.map(c => { const vi = vencInfo(c), w = waLink(c.whatsapp); return `<div class="arow g ${c.activo ? '' : 'off'}">
      <div class="nm"><div><b>${esc(c.nombre)}</b><small>${[c.whatsapp ? '📱 ' + esc(c.whatsapp) : '', c.email ? esc(c.email) : ''].filter(Boolean).join(' · ') || 'Sin contacto cargado'}</small>${c.notas ? `<small class="nota">📝 ${esc(c.notas)}</small>` : ''}</div></div>
      <div class="combo"><span class="chip plan-c">${esc(planTxt(c))}</span>${c.activo ? '' : '<span class="chip off">Pausado</span>'}</div>
      <div class="pay">${vi.libre ? '<b>Sin mensualidad</b>' : `<b>${money(c.precio)}/mes</b><small class="${vi.c}">${vi.t}</small>${c.vence ? `<small style="color:#8c8a9b;display:block">Próximo pago: ${fmtD(c.vence)}</small>` : ''}`}</div>
      <div class="ac">${vi.libre ? '' : `<button class="pg" data-cpay="${esc(c.id)}">💵 Pagó el mes</button>`}${w ? `<a href="${esc(w)}" target="_blank" rel="noopener">💬 WhatsApp</a>` : ''}<button data-ced="${esc(c.id)}">Editar</button></div>
    </div>`; }).join('') || `<div class="empty" style="border-color:#33354d">Todavía no cargaste clientes de ${esc(x.nombre)}. Tocá “+ Nuevo cliente”.</div>`;
    h += `<p class="note">Acá llevás el seguimiento: quién es cliente, cuánto paga y cuándo. Para apagar el sistema de un cliente se hace desde ese sistema.</p>`;
    return h;
  }
  function enlazarSistema(x) {
    $('#b-cnew').onclick = () => editarCliente(null, x);
    $('#b-esis').onclick = () => editarSistema(x);
    $$('[data-ced]', v).forEach(b => b.onclick = () => editarCliente(P.clientes.find(c => c.id === b.dataset.ced), x));
  }
  function editarCliente(c, x) {
    const nu = !c; const d = new Date(); d.setMonth(d.getMonth() + 1);
    c = c || { nombre: '', plan: x.planes[0] || '', precio: '', vence: d.toISOString().slice(0, 10), activo: true, whatsapp: '', email: '', notas: '' };
    const m = modal(`<h2>${nu ? 'Nuevo cliente · ' + esc(x.nombre) : 'Editar ' + esc(c.nombre)}</h2><form id="f-cl" novalidate>
      <label class="fld"><span>Cliente (negocio o persona)</span><input name="nombre" maxlength="60" value="${esc(c.nombre)}"></label>
      ${x.planes.length ? `<label class="fld"><span>Plan</span><select name="plan">${x.planes.map(pl => `<option ${pl === c.plan ? 'selected' : ''}>${esc(pl)}</option>`).join('')}</select></label>` : '<p class="sub" style="margin:-4px 0 12px;font-size:13px">Plan: <b>Sistema completo</b></p>'}
      <div class="two"><label class="fld"><span>Mensualidad ($)</span><input name="precio" inputmode="numeric" value="${c.precio || ''}" placeholder="0 = sin mensualidad"></label><label class="fld"><span>Próximo pago</span><input name="vence" type="date" value="${esc(c.vence || '')}"></label></div>
      <div class="two"><label class="fld"><span>WhatsApp del dueño</span><input name="wa" inputmode="tel" maxlength="20" value="${esc(c.whatsapp)}" placeholder="351 555 1234"></label><label class="fld"><span>Email</span><input name="email" type="email" maxlength="120" value="${esc(c.email)}"></label></div>
      <label class="fld"><span>Notas</span><textarea name="notas" maxlength="1000" rows="3" placeholder="Lo que hablaron, qué le falta, etc.">${esc(c.notas)}</textarea></label>
      <label class="chk" style="color:var(--ink)"><input type="checkbox" name="activo" ${c.activo ? 'checked' : ''}> Cliente activo</label>
      <div class="mact">${nu ? '' : '<button type="button" class="btn gh" id="b-cdel" style="margin-right:auto;color:var(--bad)">Eliminar</button>'}<button type="button" class="btn gh" id="b-ccn">Cancelar</button><button class="btn dk">${nu ? 'Crear' : 'Guardar'}</button></div></form>`);
    const f = $('#f-cl', m);
    $('#b-ccn', m).onclick = () => m.remove();
    const del = $('#b-cdel', m);
    if (del) del.onclick = async () => {
      if (!del.dataset.sure) { del.dataset.sure = 1; del.textContent = '¿Seguro? Tocá de nuevo'; return; }
      try { await rpc('adm_cliente_borrar', { p_id: c.id }); m.remove(); toast('Cliente eliminado'); await recargar(); } catch (e) { toast(e.message); }
    };
    f.onsubmit = async e => {
      e.preventDefault();
      if (!f.nombre.value.trim()) return toast('Escribí el nombre del cliente');
      const p = { sistema: x.id, nombre: f.nombre.value.trim(), plan: f.plan ? f.plan.value : '', precio: +f.precio.value.replace(/\D/g, '') || 0, vence: f.vence.value || '', whatsapp: f.wa.value, email: f.email.value.trim(), notas: f.notas.value, activo: f.activo.checked };
      if (!nu) p.id = c.id;
      const b = f.querySelector('button.dk'); b.disabled = true;
      try { await rpc('adm_cliente_guardar', { p }); m.remove(); toast(nu ? 'Cliente creado ✔' : 'Guardado ✔'); await recargar(); } catch (x2) { toast(x2.message); b.disabled = false; }
    };
  }
  function editarSistema(x) {
    const nu = !x, esFid = x && x.id === 'fidelizacion';
    const m = modal(`<h2>${nu ? 'Nuevo sistema' : 'Editar ' + esc(x.nombre)}</h2><form id="f-sis" novalidate>
      <div class="two" style="grid-template-columns:1fr 90px"><label class="fld"><span>Nombre</span><input name="nombre" maxlength="40" value="${esc(x ? x.nombre : '')}" placeholder="Ej: Página web"></label><label class="fld"><span>Ícono</span><input name="emoji" maxlength="4" value="${esc(x ? x.emoji : '🧩')}"></label></div>
      ${esFid ? '<p class="sub" style="font-size:13px">Los planes de los carteles (Base, Intermedio y Pro) son fijos.</p>' : `<label class="fld"><span>Planes (separados por coma)</span><input name="planes" maxlength="200" value="${esc(x ? x.planes.join(', ') : '')}" placeholder="Vacío = Sistema completo"></label><p class="sub" style="margin:-4px 0 12px;font-size:13px">Si lo vendés como un solo sistema, dejalo vacío.</p>`}
      <div class="mact"><button type="button" class="btn gh" id="b-scn">Cancelar</button><button class="btn dk">${nu ? 'Crear' : 'Guardar'}</button></div></form>`);
    const f = $('#f-sis', m);
    $('#b-scn', m).onclick = () => m.remove();
    f.onsubmit = async e => {
      e.preventDefault();
      if (!f.nombre.value.trim()) return toast('Escribí el nombre del sistema');
      const p = { nombre: f.nombre.value.trim(), emoji: f.emoji.value.trim(), planes: f.planes ? f.planes.value.split(',').map(t => t.trim()).filter(Boolean) : [] };
      if (!nu) p.id = x.id;
      try { const r = await rpc('adm_sistema_guardar', { p }); m.remove(); toast(nu ? 'Sistema creado ✔' : 'Guardado ✔'); if (nu) { tab = r.id; FID.store.set('adm-tab', tab); } await recargar(); } catch (x2) { toast(x2.message); }
    };
  }

  // ===== Turnero: locales con página de reservas =====
  function vTurnos() {
    const ls = T.locales || [];
    return `<div class="stit"><h2>📅 Turnero · páginas de reservas</h2><small>Cada local tiene su página <b>/turnos/link</b>. Si está unido a un cartel, el dueño lo maneja desde la pestaña Reservas de su panel.</small><div class="sp"><button class="abtn amb" id="t-new">+ Nuevo turnero</button></div></div>
      <div>${ls.map(l => `<div class="arow ${l.activo ? '' : 'off'}"><div class="nm"><div class="av" style="background:${esc(FID.colorOk(l.color))}">${esc(l.emoji)}</div><div><b>${esc(l.nombre)}</b><small>${[l.rubro ? esc(l.rubro) : '', l.profesionales + ' en el equipo', l.servicios + ' servicios', l.cartel ? '🏷️ Unido a ' + esc(l.cartel) : 'Sin cartel', l.mp ? '💳 Mercado Pago' + (l.mp === 'prueba' ? ' (prueba)' : '') : '', l.duenos.length ? esc(l.duenos.join(', ')) : l.invitados.length ? 'Invitado: ' + esc(l.invitados.join(', ')) : (l.cartel ? '' : 'Sin dueño')].filter(Boolean).join(' · ')}</small></div></div>
        <div class="pay"><b>${l.proximos} por venir</b><small style="color:#8c8a9b;display:block">${l.mes} en los últimos 30 días</small></div>
        <button class="sw ${l.activo ? 'on' : ''}" data-tsw="${esc(l.id)}"><span class="t"></span>${l.activo ? 'Activo' : 'Pausado'}</button>
        <div class="ac"><button data-ted="${esc(l.id)}">Editar</button><a href="${esc(FID.C.sitio + '/turnos/' + l.slug)}" target="_blank" rel="noopener">Ver</a></div></div>`).join('') || '<div class="empty" style="border-color:#33354d">Todavía no hay turneros. Tocá “+ Nuevo turnero”.</div>'}</div>
      <p class="note">El dueño entra al mismo panel de los carteles (<b>${esc(FID.C.sitio.replace(/^https:\/\//, ''))}/fid/panel.html</b>) y carga sus servicios, equipo, horarios y estilo. Abajo podés llevar la mensualidad del turnero como cualquier sistema.</p>`;
  }
  function enlazarTurnos() {
    $('#t-new').onclick = () => editarTurnero(null);
    $$('[data-ted]', v).forEach(b => b.onclick = () => editarTurnero(T.locales.find(x => x.id === b.dataset.ted)));
    $$('[data-tsw]', v).forEach(b => b.onclick = async () => { const l = T.locales.find(x => x.id === b.dataset.tsw); try { await rpc('tur_admin_guardar', { p: { id: l.id, nombre: l.nombre, rubro: l.rubro, activo: !l.activo } }); toast(l.nombre + (l.activo ? ' pausado' : ' activado ✔')); await recargar(); } catch (e) { toast(e.message); } });
  }
  function editarTurnero(l) {
    const nu = !l; l = l || { nombre: '', rubro: '', emoji: '💅', color: '#db2777', wa: '', direccion: '', fid_local_id: null, duenos: [], invitados: [] };
    let col = l.color;
    const libres = (T.carteles || []).filter(c => c.id === l.fid_local_id || !(T.locales || []).some(x => x.fid_local_id === c.id));
    const m = modal(`<h2>${nu ? 'Nuevo turnero' : 'Editar ' + esc(l.nombre)}</h2><form id="f-t" novalidate>
      <div class="two"><label class="fld"><span>Negocio</span><input name="nombre" maxlength="60" value="${esc(l.nombre)}"></label><label class="fld"><span>Rubro</span><input name="rubro" maxlength="40" value="${esc(l.rubro)}" placeholder="Ej: Estética"></label></div>
      ${nu ? `<label class="fld"><span>Link de la página</span><input name="slug" maxlength="40" placeholder="ej: estetica-sofi"></label>` : ''}
      <div class="two"><label class="fld"><span>Emoji</span><input name="emoji" maxlength="8" value="${esc(l.emoji)}"></label><label class="fld"><span>WhatsApp del local</span><input name="wa" inputmode="tel" maxlength="20" value="${esc(l.wa)}"></label></div>
      <label class="fld"><span>Dirección</span><input name="dir" maxlength="120" value="${esc(l.direccion)}"></label>
      <span class="lbl">Color</span><div class="cols" style="margin:6px 0 14px">${COLORS.concat(['#db2777', '#a855f7']).map(c => `<button type="button" data-c="${c}" class="${c === col ? 'on' : ''}" style="background:${c}" aria-label="Color ${c}"></button>`).join('')}</div>
      <label class="fld"><span>Unir al cartel de…</span><select name="fid"><option value="">Sin cartel</option>${libres.map(c => `<option value="${esc(c.id)}" ${c.id === l.fid_local_id ? 'selected' : ''}>${esc(c.nombre)}</option>`).join('')}</select></label>
      <p class="sub" style="font-size:12.5px;margin:-6px 0 12px">Unido a un cartel: el dueño de ese cartel maneja las reservas desde su mismo panel y el cartel muestra "Sacá tu turno".</p>
      <label class="fld"><span>Email del dueño (si no tiene cartel)</span><input name="email" type="email" placeholder="dueña@mail.com"></label>
      ${l.duenos.length || l.invitados.length ? `<p class="sub" style="font-size:12.5px;margin:-6px 0 12px">Ya pueden entrar: ${esc(l.duenos.concat(l.invitados).join(', '))}</p>` : ''}
      ${nu ? '<label class="chk2" style="display:flex;gap:8px;align-items:center;font-weight:800;margin-bottom:12px"><input type="checkbox" name="ej"> Cargar servicios y equipo de ejemplo (estética)</label>' : `<label class="fld"><span>Mercado Pago del local (Access Token) ${l.mp ? '· <b style="color:#16a34a">conectado' + (l.mp === 'prueba' ? ' (prueba)' : '') + '</b>' : '· sin conectar'}</span><input name="mp" type="password" autocomplete="off" placeholder="${l.mp ? 'Dejalo vacío para no cambiarlo' : 'APP_USR-…'}"></label>${l.mp ? '<button type="button" class="btn gh sm" id="t-mpx" style="margin:-6px 0 12px;color:var(--bad)">Desconectar Mercado Pago</button>' : ''}<p class="sub" style="font-size:12.5px;margin:-4px 0 12px">Se saca de Mercado Pago → Tus integraciones → Credenciales de producción, con la cuenta del local. Las señas le entran directo a esa cuenta.</p>`}
      <div class="mact">${nu ? '' : '<button type="button" class="btn gh" id="t-del" style="margin-right:auto;color:var(--bad)">Eliminar</button>'}<button type="button" class="btn gh" id="t-cn">Cancelar</button><button class="btn dk">${nu ? 'Crear' : 'Guardar'}</button></div></form>`);
    const f = m.querySelector('form');
    if (nu) f.nombre.oninput = () => { if (!f.slug.dataset.tocado) f.slug.value = slugDe(f.nombre.value); };
    if (nu) f.slug.oninput = () => { f.slug.dataset.tocado = 1; };
    $$('[data-c]', f).forEach(b => b.onclick = () => { col = b.dataset.c; $$('[data-c]', f).forEach(x => x.classList.toggle('on', x === b)); });
    m.querySelector('#t-cn').onclick = () => m.remove();
    const mpx = m.querySelector('#t-mpx');
    if (mpx) mpx.onclick = async () => { if (!mpx.dataset.sure) { mpx.dataset.sure = 1; mpx.textContent = '¿Seguro? Tocá de nuevo'; return; } try { await rpc('tur_admin_mp', { p_local: l.id, p_token: '' }); m.remove(); toast('Mercado Pago desconectado'); await recargar(); } catch (e) { toast(e.message); } };
    const del = m.querySelector('#t-del');
    if (del) del.onclick = async () => { if (!del.dataset.sure) { del.dataset.sure = 1; del.textContent = '¿Seguro? Se borran sus turnos. Tocá de nuevo'; return; } try { await rpc('tur_admin_borrar', { p_id: l.id }); m.remove(); toast('Turnero eliminado'); await recargar(); } catch (e) { toast(e.message); } };
    f.onsubmit = async e => {
      e.preventDefault();
      if (f.nombre.value.trim().length < 2) return toast('Escribí el nombre del negocio');
      if (nu && !/^[a-z0-9-]{3,40}$/.test(f.slug.value)) return toast('El link: solo minúsculas, números y guiones (3 a 40)');
      try {
        await rpc('tur_admin_guardar', { p: { id: nu ? null : l.id, slug: nu ? f.slug.value : undefined, nombre: f.nombre.value, rubro: f.rubro.value, emoji: f.emoji.value, color: col, wa: f.wa.value, direccion: f.dir.value, fid_local_id: f.fid.value || null, email_dueno: f.email.value, ejemplo: nu && f.ej.checked } });
        if (!nu && f.mp.value.trim()) await rpc('tur_admin_mp', { p_local: l.id, p_token: f.mp.value.trim() });
        m.remove(); toast(nu ? 'Turnero creado ✔' : 'Guardado ✔'); await recargar();
      } catch (x) { toast(x.message); }
    };
  }

  // ===== Carteles NFC + QR =====
  function vFid() {
    const act = L.filter(l => l.activo), venc = L.filter(l => vencInfo(l).late);
    const n = k => k === 'todos' ? L.length : k === 'pausados' ? L.length - act.length : k === 'vencidos' ? venc.length : L.filter(l => l.plan === k).length;
    const show = L.filter(l => filt === 'todos' || (filt === 'pausados' ? !l.activo : filt === 'vencidos' ? vencInfo(l).late : l.plan === filt));
    const x = sisDe('fidelizacion');
    return `<div class="stit"><h2>${esc(x.emoji)} ${esc(x.nombre)}</h2><small>Planes: Base · Intermedio · Pro</small><div class="sp"><button class="abtn amb" id="b-new">+ Nuevo cliente</button></div></div>
     <div class="akpis"><div class="akpi"><b>${act.length}</b><span>Activos</span></div><div class="akpi"><b>${L.length - act.length}</b><span>Pausados</span></div><div class="akpi"><b>${money(act.reduce((a, l) => a + (+l.precio || 0), 0))}</b><span>Por mes (activos)</span></div><div class="akpi ${venc.length ? 'warn' : ''}"><b>${venc.length}</b><span>Con el pago vencido</span></div></div>
     <div class="filt">${[['todos', 'Todos'], ['base', 'Base'], ['intermedio', 'Intermedio'], ['pro', 'Pro'], ['vencidos', 'Pago vencido'], ['pausados', 'Pausados']].map(([k, t]) => `<button data-f="${k}" class="${filt === k ? 'on' : ''}">${t}<em>${n(k)}</em></button>`).join('')}</div>
     <div>${show.map(l => { const vi = vencInfo(l); return `<div class="arow ${l.activo ? '' : 'off'}">
       <div class="nm"><div class="av ${FID.img(l.logo) ? 'conlogo' : ''}" style="background:${esc(FID.colorOk(l.color))}">${FID.img(l.logo) ? `<img src="${esc(FID.img(l.logo))}" alt="">` : esc(l.emoji)}</div><div><b>${esc(l.nombre)}</b><small>${[l.rubro ? esc(l.rubro) : '', l.modo !== 'ninguno' ? l.clientes + ' con tarjeta' : '', l.duenos.length ? esc(l.duenos.join(', ')) : l.invitados.length ? 'Invitado: ' + esc(l.invitados.join(', ')) : 'Sin dueño'].filter(Boolean).join(' · ')}</small>${l.notas ? `<small class="nota">📝 ${esc(l.notas)}</small>` : ''}</div></div>
       <div class="combo"><span class="chip plan-${esc(l.plan || 'intermedio')}">${PLANES[l.plan] ? PLANES[l.plan].t : 'Intermedio'}</span>${btnsOn(l).map(k => `<span title="${BTNS[k].t}">${BTNS[k].i}</span>`).join('')}<span class="chip ${l.modo === 'ninguno' ? 'off' : l.modo}">${MODOS[l.modo].i} ${MODOS[l.modo].t}</span>${l.destino === 'link' ? '<span class="chip off" title="El cartel lleva a otro link">↪️ Link</span>' : ''}</div>
       <div class="pay">${vi.libre ? '<b>Pago único</b><small class="ok">Sin mensualidad</small>' : `<b>${money(l.precio)}/mes</b><small class="${vi.c}">${vi.t}</small><small style="color:#8c8a9b;display:block">Próximo pago: ${fmtD(l.vence)}</small>`}</div>
       <button class="sw ${l.activo ? 'on' : ''}" data-sw="${esc(l.id)}"><span class="t"></span>${l.activo ? 'Activo' : 'Pausado'}</button>
       <div class="ac">${vi.libre ? '' : `<button class="pg" data-cpay="${esc(l.id)}">💵 Pagó el mes</button>`}<button data-qr="${esc(l.id)}">QR / NFC</button><button data-cart="${esc(l.id)}">🖨️ Cartel</button><button data-ed="${esc(l.id)}">Editar</button><a href="${esc(linkCartel(l.slug, l.toque))}" target="_blank" rel="noopener">Ver</a></div>
     </div>`; }).join('') || `<div class="empty" style="border-color:#33354d">${L.length ? 'No hay clientes con este filtro.' : 'Todavía no tenés clientes. Tocá “+ Nuevo cliente” para cargar el primero.'}</div>`}</div>
     <p class="note">Pausar un cliente apaga su cartel: quien apoye el celu ve “¡Gracias por pasar!”, y la caja y el dueño ven el aviso. Los sellos y puntos de sus clientes quedan guardados para cuando lo reactives.</p>`;
  }
  function enlazarFid() {
    $$('[data-f]', v).forEach(b => b.onclick = () => { filt = b.dataset.f; pintar(); });
    $('#b-new').onclick = () => editar(null);
    const byId = id => L.find(x => x.id === id);
    $$('[data-ed]', v).forEach(b => b.onclick = () => editar(byId(b.dataset.ed)));
    $$('[data-qr]', v).forEach(b => b.onclick = () => qr(byId(b.dataset.qr)));
    $$('[data-cart]', v).forEach(b => b.onclick = () => cartel(byId(b.dataset.cart)));
    $$('[data-sw]', v).forEach(b => b.onclick = async () => { const l = byId(b.dataset.sw); try { await rpc('fid_admin_activo', { p_local: l.id, p_activo: !l.activo }); toast(l.nombre + (l.activo ? ' pausado' : ' activado ✔')); await recargar(); } catch (e) { toast(e.message); } });
  }

  function modal(html) { const m = document.createElement('div'); m.className = 'modal'; m.innerHTML = `<div class="in">${html}</div>`; m.onclick = e => { if (e.target === m) m.remove(); }; document.body.appendChild(m); return m; }
  const slugDe = s => s.toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '').slice(0, 40);

  function editar(l) {
    const nu = !l; const d = new Date(); d.setDate(d.getDate() + 30);
    l = l || { plan: 'intermedio', nombre: '', rubro: '', emoji: '🏪', color: COLORS[0], modo: 'ninguno', btn: { google: { on: true }, ig: { on: false, user: '' }, wa: { on: false, num: '' }, wifi: { on: false, red: '', clave: '' } }, review: '', destino: 'pagina', destino_url: '', precio: 0, vence: d.toISOString().slice(0, 10), sellos: { premio: '' }, duenos: [], invitados: [] };
    let col = l.color; const B = l.btn; const TB = B.turnos || { on: false, url: '' };
    const m = modal(`<h2>${nu ? 'Nuevo cliente' : 'Editar ' + esc(l.nombre)}</h2><form id="f-ed" novalidate>
      <div class="two"><label class="fld"><span>Negocio</span><input name="nombre" maxlength="60" value="${esc(l.nombre)}"></label><label class="fld"><span>Rubro</span><input name="rubro" maxlength="40" value="${esc(l.rubro)}" placeholder="Ej: Barbería"></label></div>
      ${nu ? `<label class="fld"><span>Link del cartel (no se puede cambiar después)</span><input name="slug" maxlength="40" placeholder="ej: barberia-navaja"><small class="sub" id="slug-prev" style="font-size:12px"></small></label>` : `<p class="sub" style="margin:-4px 0 12px">Link: ${esc(linkCartel(l.slug, l.toque))}</p>`}
      <span class="lbl">Plan</span>
      <div class="modes" style="margin-top:6px">${Object.entries(PLANES).map(([k, x]) => `<label><input type="radio" name="plan" value="${k}" ${(l.plan || 'intermedio') === k ? 'checked' : ''}><b style="display:block;font-size:15px">${x.t}</b><small style="font-weight:700;color:var(--mut)">${x.d}</small></label>`).join('')}</div>
      <p class="sub" id="pl-ayuda" style="margin:-4px 0 12px;font-size:13px"></p>
      <span class="lbl">Botones del cartel</span>
      <div style="margin:4px 0 12px">
       <div class="tog"><label><input type="checkbox" name="b_google" ${B.google.on ? 'checked' : ''}>⭐ Reseña en Google</label><div class="tf" ${B.google.on ? '' : 'hidden'}><input name="review" type="url" value="${esc(l.review)}" placeholder="Link de reseñas: https://g.page/r/…/review"></div></div>
       <div class="tog"><label><input type="checkbox" name="b_ig" ${B.ig.on ? 'checked' : ''}>📸 Instagram</label><div class="tf" ${B.ig.on ? '' : 'hidden'}><input name="ig_user" maxlength="120" value="${esc(B.ig.user)}" placeholder="usuario o link de Instagram"></div></div>
       <div class="tog"><label><input type="checkbox" name="b_wa" ${B.wa.on ? 'checked' : ''}>💬 WhatsApp</label><div class="tf" ${B.wa.on ? '' : 'hidden'}><input name="wa_num" inputmode="tel" maxlength="20" value="${esc(B.wa.num)}" placeholder="Número, ej: 351 555 1234"></div></div>
       <div class="tog"><label><input type="checkbox" name="b_wifi" ${B.wifi.on ? 'checked' : ''}>📶 Wi-Fi</label><div class="tf" ${B.wifi.on ? '' : 'hidden'}><input name="wf_red" maxlength="32" value="${esc(B.wifi.red)}" placeholder="Nombre de la red"><input name="wf_clave" maxlength="63" value="${esc(B.wifi.clave)}" placeholder="Clave"></div></div>
       <div class="tog"><label><input type="checkbox" name="b_turnos" ${TB.on ? 'checked' : ''}>📅 Turnos (otro sistema)</label><div class="tf" ${TB.on ? '' : 'hidden'}><input name="tu_url" type="url" maxlength="400" value="${esc(TB.url)}" placeholder="Link del sistema de turnos que ya usa: https://…"></div></div>
      </div><p class="sub" style="font-size:12.5px;margin:-6px 0 12px">Si el local tiene el turnero de Alephia, el botón "Sacá tu turno" aparece solo: unilo desde 📅 Turnos.</p>
      <span class="lbl">Puntos</span>
      <div class="modes" style="margin-top:6px">${Object.entries(MODOS).map(([k, x]) => `<label><input type="radio" name="modo" value="${k}" ${l.modo === k ? 'checked' : ''}><i>${x.i}</i>${k === 'puntos' ? 'Puntos' : x.t}</label>`).join('')}</div>
      <label class="fld" id="fs-premio" ${l.modo === 'sellos' ? '' : 'hidden'}><span>Premio de la tarjeta (el dueño lo puede cambiar)</span><input name="premio" maxlength="60" value="${esc(l.sellos.premio)}" placeholder="Ej: Un café gratis"></label>
      <p class="sub" id="fs-pts" style="margin:-4px 0 12px;font-size:13px" ${l.modo === 'puntos' ? '' : 'hidden'}>Los servicios, premios y topes los carga el dueño desde su panel.</p>
      <label class="fld"><span>¿A dónde lleva el cartel?</span><select name="destino"><option value="pagina" ${l.destino !== 'link' ? 'selected' : ''}>A la página del local (los botones de arriba)</option><option value="link" ${l.destino === 'link' ? 'selected' : ''}>Directo a otro link</option></select></label>
      <label class="fld" id="fs-dest" ${l.destino === 'link' ? '' : 'hidden'}><span>Link (se cambia cuando quieras, sin tocar el cartel)</span><input name="destino_url" type="url" value="${esc(l.destino_url)}" placeholder="https://…"></label>
      <div class="two"><label class="fld"><span>Mensualidad ($)</span><input name="precio" inputmode="numeric" value="${l.precio || ''}"></label><label class="fld"><span>Próximo pago</span><input name="vence" type="date" value="${esc(l.vence)}"></label></div>
      <div class="two"><label class="fld"><span>WhatsApp del dueño (para cobrarle)</span><input name="wa_dueno" inputmode="tel" maxlength="20" value="${esc(l.wa_dueno || '')}" placeholder="351 555 1234"></label><label class="fld"><span>Notas</span><input name="notas" maxlength="1000" value="${esc(l.notas || '')}" placeholder="Lo que hablaron, etc."></label></div>
      <label class="fld"><span>Email del dueño ${l.duenos.length ? '(ya unido: ' + esc(l.duenos.join(', ')) + ')' : l.invitados.length ? '(invitado: ' + esc(l.invitados.join(', ')) + ')' : ''}</span><input name="email" type="email" placeholder="Con ese email crea su cuenta en el panel del dueño"></label>
      ${nu ? '<p class="sub" style="font-size:13px;margin:-2px 0 12px">El logo y la foto de portada se suben después de crear el cliente (o los sube el dueño).</p>' : '<span class="lbl">Logo y foto de portada</span><div class="cfg" id="ed-imgs" style="padding:12px;margin:6px 0 12px;border:1.5px solid var(--line)"></div>'}
      <div class="two"><label class="fld"><span>Ícono</span><input name="emoji" maxlength="4" value="${esc(l.emoji)}"></label><div><span class="lbl" style="display:block;margin-bottom:5px">Color</span><div class="cols">${COLORS.map(c => `<button type="button" data-c="${c}" style="background:${c}" class="${c === col ? 'on' : ''}" aria-label="Color ${c}"></button>`).join('')}</div></div></div>
      <div class="mact">${nu ? '' : '<button type="button" class="btn gh" id="b-del" style="margin-right:auto;color:var(--bad)">Eliminar</button>'}<button type="button" class="btn gh" id="b-cn">Cancelar</button><button class="btn dk" id="b-ok">${nu ? 'Crear' : 'Guardar'}</button></div></form>`);
    const f = $('#f-ed', m);
    if (!nu) FID.editorImagenes($('#ed-imgs', m), l, () => { recargar().catch(() => {}); });
    $$('.tog input[type=checkbox]', f).forEach(c => c.onchange = () => { c.closest('.tog').querySelector('.tf').hidden = !c.checked; });
    f.destino.onchange = () => $('#fs-dest', f).hidden = f.destino.value !== 'link';
    const ayudaPlan = () => {
      const t = { base: 'El cartel lleva directo a su reseña de Google. Sin mensualidad.', intermedio: 'El cartel abre su página con los botones que marques.', pro: 'Su página con botones + la tarjeta de sellos o puntos y la caja.' };
      $('#pl-ayuda', f).textContent = t[f.plan.value] + ' Al cambiar de plan el sticker sigue siendo el mismo.';
    };
    ayudaPlan();
    // Al elegir un plan se cargan sus valores; todo se puede ajustar a mano después
    $$('input[name=plan]', f).forEach(r => r.onchange = () => {
      const k = f.plan.value;
      f.precio.value = PLANES[k].precio || '';
      if (k === 'base') {
        f.b_google.checked = true; f.b_google.onchange();
        f.destino.value = 'link'; f.destino.onchange();
        if (!f.destino_url.value.trim() && f.review.value.trim()) f.destino_url.value = f.review.value.trim();
        f.modo.value = 'ninguno';
      } else {
        f.destino.value = 'pagina'; f.destino.onchange();
        if (k === 'intermedio') f.modo.value = 'ninguno';
        else if (f.modo.value === 'ninguno') f.modo.value = 'sellos';
      }
      $$('input[name=modo]', f).forEach(x => x.checked = x.value === f.modo.value);
      $('#fs-premio', f).hidden = f.modo.value !== 'sellos'; $('#fs-pts', f).hidden = f.modo.value !== 'puntos';
      ayudaPlan();
    });
    $$('input[name=modo]', f).forEach(r => r.onchange = () => { $('#fs-premio', f).hidden = f.modo.value !== 'sellos'; $('#fs-pts', f).hidden = f.modo.value !== 'puntos'; });
    $$('[data-c]', f).forEach(b => b.onclick = () => { col = b.dataset.c; $$('[data-c]', f).forEach(x => x.classList.toggle('on', x === b)); });
    if (nu) { let toc = false; f.slug.oninput = () => { toc = true; prev(); }; f.nombre.oninput = () => { if (!toc) f.slug.value = slugDe(f.nombre.value); prev(); }; const prev = () => $('#slug-prev', f).textContent = f.slug.value ? linkCartel(slugDe(f.slug.value)) : ''; }
    $('#b-cn', m).onclick = () => m.remove();
    const del = $('#b-del', m);
    if (del) del.onclick = async () => {
      if (!del.dataset.sure) { del.dataset.sure = 1; del.textContent = '¿Seguro? Se borran sus clientes. Tocá de nuevo'; return; }
      try { await rpc('fid_admin_borrar', { p_local: l.id }); m.remove(); toast('Cliente eliminado'); await recargar(); } catch (e) { toast(e.message); }
    };
    f.onsubmit = async e => {
      e.preventDefault();
      const on = k => f['b_' + k].checked;
      if (!f.nombre.value.trim()) return toast('Escribí el nombre del negocio');
      if (!['google', 'ig', 'wa', 'wifi', 'turnos'].some(on) && f.modo.value === 'ninguno' && f.destino.value !== 'link') return toast('Elegí al menos un botón o los puntos');
      if (on('google') && !/^https:\/\//.test(f.review.value.trim())) return toast('Pegá el link de reseñas de Google (empieza con https://)');
      if (f.plan.value === 'base' && f.destino.value === 'link' && !f.destino_url.value.trim()) f.destino_url.value = f.review.value.trim();
      if (f.destino.value === 'link' && !/^https:\/\//.test(f.destino_url.value.trim())) return toast(f.plan.value === 'base' ? 'Pegá el link de reseñas de Google: el cartel lleva directo ahí' : 'El link tiene que empezar con https://');
      const p = {
        plan: f.plan.value, nombre: f.nombre.value.trim(), rubro: f.rubro.value.trim(), emoji: f.emoji.value.trim(), color: col, modo: f.modo.value,
        btn: { google: { on: on('google') }, ig: { on: on('ig'), user: f.ig_user.value.trim().replace(/^(https?:\/\/)?(www\.)?instagram\.com\//i, '').replace(/[/?#].*$/, '').replace(/^@/, '') }, wa: { on: on('wa'), num: f.wa_num.value }, wifi: { on: on('wifi'), red: f.wf_red.value.trim(), clave: f.wf_clave.value }, turnos: { on: on('turnos'), url: f.tu_url.value.trim() } },
        review: on('google') ? f.review.value.trim() : '', destino: f.destino.value, destino_url: f.destino.value === 'link' ? f.destino_url.value.trim() : '',
        precio: +f.precio.value.replace(/\D/g, '') || 0, vence: f.vence.value || null, sellos_premio: f.premio.value.trim(), email_dueno: f.email.value.trim(), wa_dueno: f.wa_dueno.value, notas: f.notas.value
      };
      if (nu) { p.slug = slugDe(f.slug.value || f.nombre.value); if (p.slug.length < 3) return toast('El link del cartel es muy corto'); } else p.id = l.id;
      const b = $('#b-ok', m); b.disabled = true;
      try { await rpc('fid_admin_guardar', { p }); m.remove(); toast(nu ? 'Cliente creado ✔' : 'Guardado ✔'); await recargar(); if (nu) qr(L.find(x => x.slug === p.slug)); }
      catch (x) { toast(x.message); b.disabled = false; }
    };
  }

  // ===== Cartel para imprimir (10x15) =====
  const ICS = {
    google: '<svg viewBox="0 0 24 24" fill="currentColor"><path d="M12 2.5l2.9 6 6.6.9-4.8 4.6 1.2 6.5L12 17.4 6.1 20.5l1.2-6.5L2.5 9.4l6.6-.9z"/></svg>',
    ig: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4"><rect x="3.5" y="3.5" width="17" height="17" rx="5"/><circle cx="12" cy="12" r="4"/><circle cx="17.3" cy="6.7" r=".6" fill="currentColor"/></svg>',
    wa: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linejoin="round"><path d="M4 20l1.4-4.2A8 8 0 1 1 8.4 19z"/></svg>',
    wifi: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round"><path d="M2.5 9a14 14 0 0 1 19 0M5.8 12.6a9 9 0 0 1 12.4 0M9.2 16.1a4 4 0 0 1 5.6 0"/><circle cx="12" cy="19.5" r="1" fill="currentColor"/></svg>'
  };
  const TXT = { google: 'Dejanos tu reseña en Google', ig: 'Seguinos en Instagram', wa: 'Escribinos por WhatsApp', wifi: 'Conectate al Wi-Fi' };
  const REGALO = '<svg width="8mm" height="8mm" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linejoin="round"><rect x="3" y="9" width="18" height="12" rx="1.5"/><path d="M2 9h20v-3H2zM12 6v15M12 6S9.5 1.5 7 3s1 3 5 3M12 6s2.5-4.5 5-3-1 3-5 3"/></svg>';
  function sobreColor(hex) { const n = parseInt(hex.slice(1), 16), r = n >> 16, g = n >> 8 & 255, b = n & 255; return (0.299 * r + 0.587 * g + 0.114 * b) > 150 ? '#141414' : '#ffffff'; }
  // Loguito de Alephia para el pie del cartel
  function marcaAlephia(fondo) {
    const tr = fondo === 'negro' ? '#ffffff' : '#0E0F1A', aro = fondo === 'negro' ? '#5a5c70' : '#d9d2c4', ia = fondo === 'negro' ? '#FFB547' : '#B26B00';
    return `<span class="k-marca"><svg viewBox="0 0 512 512" aria-hidden="true"><circle cx="256" cy="282" r="150" fill="none" stroke="${aro}" stroke-width="16"/><path d="M126 372 256 142l130 230" fill="none" stroke="${tr}" stroke-width="40" stroke-linecap="round" stroke-linejoin="round"/><circle cx="126" cy="372" r="38" fill="#2DD4BF"/><circle cx="256" cy="142" r="38" fill="#FF6B4A"/><circle cx="386" cy="372" r="38" fill="#C6F432"/><circle cx="256" cy="292" r="40" fill="#FFB547"/></svg><span>aleph<b style="color:${ia}">ia</b></span></span>`;
  }
  function cartelHTML(l, fondo) {
    const k = FID.colorOk(l.color), kt = sobreColor(k), logo = FID.img(l.logo);
    const on = Object.keys(TXT).filter(x => l.btn && l.btn[x] && l.btn[x].on);
    let qrsvg = ''; try { const q = qrcode(0, 'M'); q.addData(linkCartel(l.slug, l.toque)); q.make(); qrsvg = q.createSvgTag({ cellSize: 4, margin: 0, scalable: true }); } catch (e) {}
    const nfcCol = fondo === 'negro' ? k : FID.colorOk(k);
    let pts = '';
    if (l.modo === 'sellos') pts = `<b>Juntá ${l.sellos.meta} sellos</b><span>y llevate: ${esc(l.sellos.premio)}</span>`;
    else if (l.modo === 'puntos') pts = l.puntos.tipo === 'servicios' ? '<b>Sumá puntos en cada visita</b><span>y canjealos por premios</span>' : '<b>Sumá puntos con cada compra</b><span>y canjealos por premios</span>';
    return `<div class="cart ${fondo}" style="--k:${k};--kt:${kt}">
      <div class="k-logo" style="color:${kt}">${logo ? `<img src="${esc(logo)}" alt="">` : esc(l.emoji || '🏪')}</div>
      <div class="k-nom ${l.nombre.length > 18 ? 'largo' : ''}">${esc(l.nombre)}</div>
      ${l.rubro ? `<div class="k-rub">${esc(l.rubro)}</div>` : ''}
      <div class="k-nfc"><svg width="17mm" height="17mm" viewBox="0 0 64 64" fill="none" stroke="${nfcCol}" stroke-width="3.2" stroke-linecap="round" stroke-linejoin="round"><rect x="20" y="10" width="24" height="44" rx="4.5" fill="${nfcCol}" fill-opacity=".12"/><path d="M29 47h6"/><path d="M49 24c3 2.5 3 13.5 0 16"/><path d="M54 19c5.5 4.5 5.5 21.5 0 26"/><path d="M15 24c-3 2.5-3 13.5 0 16"/><path d="M10 19c-5.5 4.5-5.5 21.5 0 26"/></svg></div>
      <div class="k-t1">Apoyá tu celu acá</div><div class="k-t2">o escaneá el QR con la cámara</div>
      <div class="k-row ${on.length ? '' : 'solo'}"><div class="k-qr">${qrsvg}</div>${on.length ? `<div class="k-lst">${on.map(x => `<div class="k-it"><span class="k-ic" style="color:${kt}">${ICS[x]}</span>${TXT[x]}</div>`).join('')}</div>` : ''}</div>
      ${pts ? `<div class="k-pts">${REGALO}<div>${pts}</div></div>` : ''}
      <div class="k-pie">${marcaAlephia(fondo)}</div>
    </div>`;
  }
  function cartel(l) {
    if (!l) return;
    let fondo = 'negro';
    const m = modal(`<h2>🖨️ Cartel de ${esc(l.nombre)}</h2><p class="sub" style="margin:-8px 0 6px">10x15 cm, listo para imprimir. Atrás del círculo punteado va el sticker NFC.</p>
      <div class="k-op"><button data-f="negro" class="on">⬛ Fondo negro</button><button data-f="blanco">⬜ Fondo blanco</button></div>
      <div class="k-prev" id="k-prev"></div>
      ${!FID.img(l.logo) ? '<p class="sub" style="font-size:13px;margin-top:10px;text-align:center">Tip: si le subís el logo en “Editar”, sale en el cartel.</p>' : ''}
      <div class="mact"><button class="btn gh" id="b-cn">Cerrar</button><button class="btn dk" id="b-imp">Imprimir o guardar PDF</button></div>`);
    const pinta = () => { $('#k-prev', m).innerHTML = cartelHTML(l, fondo); $$('[data-f]', m).forEach(b => b.classList.toggle('on', b.dataset.f === fondo)); };
    $$('[data-f]', m).forEach(b => b.onclick = () => { fondo = b.dataset.f; pinta(); });
    $('#b-cn', m).onclick = () => m.remove();
    $('#b-imp', m).onclick = async () => {
      let imp = $('#imp'); if (!imp) { imp = document.createElement('div'); imp.id = 'imp'; document.body.appendChild(imp); }
      imp.innerHTML = cartelHTML(l, fondo);
      const imgs = [...imp.querySelectorAll('img')]; await Promise.all(imgs.map(i => i.complete ? 0 : new Promise(r => { i.onload = i.onerror = r; })));
      if (document.fonts && document.fonts.ready) await document.fonts.ready;
      const t = document.title; document.title = 'Cartel ' + l.nombre + ' 10x15';
      window.print(); document.title = t;
    };
    pinta();
  }

  function qr(l) {
    if (!l) return;
    const url = linkCartel(l.slug, l.toque), caja = FID.C.sitio + '/caja/' + l.slug;
    let svg = ''; try { const q = qrcode(0, 'M'); q.addData(url); q.make(); svg = q.createSvgTag({ cellSize: 4, margin: 0, scalable: true }); } catch (e) { svg = '<p>No se pudo generar el QR</p>'; }
    const m = modal(`<h2>QR y NFC · ${esc(l.nombre)}</h2><div class="qrw"><div class="q">${svg}</div><div style="flex:1;min-width:200px"><p style="font-weight:800">Este link va grabado en el sticker NFC y en el QR del cartel:</p><div class="lnk">${esc(url)}</div><div style="display:flex;gap:8px;flex-wrap:wrap"><button class="btn dk sm" id="b-cp">Copiar link</button><button class="btn gh sm" id="b-dl">Descargar QR</button></div>${l.modo !== 'ninguno' ? `<p class="sub" style="margin-top:12px;font-size:13px">Caja del local (para los empleados): <b>${esc(caja.replace(/^https:\/\//, ''))}</b></p>` : ''}</div></div>
      <div class="gnote" style="background:#f6f3ee;margin-top:14px"><b>Grabar el NFC (NFC Tools):</b><br>1. Escribir → Añadir un registro → URL → pegá el link → Escribir y apoyá el sticker.<br>2. Otros → Establecer contraseña → poné tu clave de Alephia y apoyá de nuevo. Así nadie más lo puede reprogramar.<br>Si después cambiás a dónde lleva el cartel, se cambia desde este panel: el sticker no se toca.</div><div class="mact"><button class="btn gh" id="b-cn">Cerrar</button></div>`);
    $('#b-cn', m).onclick = () => m.remove();
    $('#b-cp', m).onclick = () => { (navigator.clipboard ? navigator.clipboard.writeText(url) : Promise.reject()).then(() => toast('Link copiado'), () => toast('Copialo a mano: ' + url)); };
    $('#b-dl', m).onclick = () => { const s = $('.q svg', m); if (!s) return; const b = new Blob([s.outerHTML], { type: 'image/svg+xml' }); const a = document.createElement('a'); a.href = URL.createObjectURL(b); a.download = 'qr-' + l.slug + '.svg'; a.click(); setTimeout(() => URL.revokeObjectURL(a.href), 1000); };
  }
})();
