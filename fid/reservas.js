// Panel del dueño · sección Reservas (turnero). Lo usa panel.js cuando el local tiene turnero.
(function () {
  'use strict';
  const { $, $$, esc, money, rpc, toast, setColor, store, C } = FID;
  const TZ = 'America/Argentina/Cordoba';
  const DIAS = ['Domingo', 'Lunes', 'Martes', 'Miércoles', 'Jueves', 'Viernes', 'Sábado'];
  const COLORES = ['#db2777', '#a855f7', '#7c3aed', '#2563eb', '#0f9d8a', '#16a34a', '#e2671e', '#b45309', '#8b5e3c', '#1f2937'];
  const IMG_RE = /^(tur|fid)-imagenes\/[0-9a-f-]{36}\/(logo|portada|srv)-[a-z0-9]{6,24}\.jpg$/;
  const img = p => IMG_RE.test(p || '') ? C.url + '/storage/v1/object/public/' + p : '';
  const fotoSrv = f => f ? img('tur-imagenes/' + f) : '';
  const dur = m => { m = +m || 0; const h = Math.floor(m / 60), r = m % 60; return h ? h + ' h' + (r ? ' ' + r : '') : r + ' min'; };
  const hora = t => new Date(t).toLocaleTimeString('es-AR', { hour: '2-digit', minute: '2-digit', hour12: false, timeZone: TZ });
  const diaTxt = s => { const [y, m, d] = s.split('-').map(Number); const x = new Date(Date.UTC(y, m - 1, d, 12)).toLocaleDateString('es-AR', { weekday: 'long', day: 'numeric', month: 'long', timeZone: 'UTC' }); return x.charAt(0).toUpperCase() + x.slice(1); };
  const sumar = (s, n) => { const [y, m, d] = s.split('-').map(Number); return new Date(Date.UTC(y, m - 1, d + n, 12)).toISOString().slice(0, 10); };
  const diaDe = t => new Date(t).toLocaleDateString('en-CA', { timeZone: TZ });
  const iso = (dia, hh) => dia + 'T' + hh + ':00-03:00';
  const waNum = n => { n = String(n || '').replace(/\D/g, ''); if (n.length < 8) return ''; if (!n.startsWith('54')) n = '549' + n; return n; };
  const linkReservas = slug => C.sitio + '/turnos/' + slug;
  function modal(html) { const m = document.createElement('div'); m.className = 'modal rmodal'; m.innerHTML = `<div class="in">${html}</div>`; m.onclick = e => { if (e.target === m) m.remove(); }; document.body.appendChild(m); return m; }
  const seguro = (b, txt) => { if (b.dataset.sure) return true; b.dataset.sure = 1; b.textContent = txt || '¿Seguro? Tocá de nuevo'; return false; };

  let borrador = null, v = null, id = null, ctx = null, D = null, sub = store.get('tur-sub') || 'agenda', dia = null, vista = 'dia';

  async function montar(contenedor, turId, c) {
    v = contenedor; ctx = c;
    if (id !== turId) { id = turId; dia = null; }
    await cargar();
  }
  async function cargar() {
    D = await rpc('tur_dueno', { p_local: id, p_desde: dia, p_dias: vista === 'semana' ? 7 : 1 });
    dia = D.desde;
    pintar();
  }

  function pintar() {
    const l = D.local;
    setColor(v, l.color); document.title = l.nombre + ' · Reservas';
    let h = ctx.cabecera({ nombre: l.nombre, logo: img(l.logo), emoji: l.emoji });
    if (!l.activo) h += `<div class="paused">⏸ Las reservas online están pausadas: tus clientes no pueden sacar turno. Hablá con Alephia para reactivarlas.</div>`;
    const subs = [['agenda', '📅 Agenda'], ['clientes', '👤 Clientes'], ['caja', '💵 Caja'], ['reportes', '📊 Reportes'], ['paquetes', '🎁 Paquetes y gift cards'], ['servicios', '💅 Servicios'], ['equipo', '👥 Equipo y horarios'], ['bloqueos', '⛔ Días sin atención'], ['pagina', '🎨 Página y ajustes']];
    h += `<div class="rsub">${subs.map(([k, t]) => `<button data-sub="${k}" class="${sub === k ? 'on' : ''}">${t}</button>`).join('')}</div>`;
    if (!VISTAS[sub]) sub = 'agenda';
    h += VISTAS[sub][0]();
    v.innerHTML = h + '</div>';
    ctx.enlazar();
    $$('[data-sub]', v).forEach(b => b.onclick = () => { sub = b.dataset.sub; borrador = null; store.set('tur-sub', sub); pintar(); });
    VISTAS[sub][1]();
  }

  // ===================== Agenda =====================
  const profDe = pid => D.profesionales.find(p => p.id === pid) || { nombre: '—', color: '#999' };
  const ESTADOS = { pendiente: ['Esperando seña', 'c-aus'], confirmado: ['Confirmado', 'c-ok'], atendido: ['Vino', 'c-vino'], ausente: ['No vino', 'c-aus'], cancelado: ['Cancelado', 'c-can'] };
  function vAgenda() {
    const l = D.local, ts = D.turnos, act = ts.filter(t => t.estado !== 'cancelado');
    let h = `<div class="rlink"><span>Tu página de reservas: <b>${esc(linkReservas(l.slug).replace(/^https:\/\//, ''))}</b></span><div><button class="btn gh sm" id="r-copiar">Copiar link</button> <a class="btn gh sm" href="${esc(linkReservas(l.slug))}" target="_blank" rel="noopener">Ver ↗</a></div></div>`;
    if (!D.servicios.length || !D.profesionales.length) h += `<div class="gnote" style="background:#fff8e6">👋 Para empezar a recibir turnos, cargá tus <b>servicios</b> y tu <b>equipo con sus horarios</b>. Arriba tenés las pestañas.</div>`;
    h += `<div class="kpis" style="margin-top:12px"><div class="kpi"><b>${act.length}</b><span>Turnos ${vista === 'semana' ? 'en la semana' : 'del día'}</span></div><div class="kpi"><b>${money(act.reduce((a, t) => a + (+t.precio || 0), 0))}</b><span>Lo que suman</span></div><div class="kpi"><b>${D.proximos}</b><span>Turnos por venir</span></div><div class="kpi"><b>${D.nuevos}</b><span>Reservas nuevas (24 h)</span></div></div>`;
    h += `<div class="rnav"><button class="btn gh sm" data-mov="-1" aria-label="Anterior">‹</button><b>${vista === 'semana' ? 'Semana del ' + esc(diaTxt(dia).replace(/^\w+ /, '')) : esc(diaTxt(dia))}${dia === D.hoy ? ' · hoy' : ''}</b><button class="btn gh sm" data-mov="1" aria-label="Siguiente">›</button>
      <span class="sp"></span>${dia !== D.hoy ? '<button class="btn gh sm" data-hoy>Hoy</button>' : ''}<input type="date" id="r-fecha" value="${esc(dia)}" aria-label="Ir a un día" class="btn gh sm"><button class="btn gh sm" id="r-vista">${vista === 'semana' ? 'Ver día' : 'Ver semana'}</button><button class="btn dk sm" id="r-nuevo">+ Anotar turno</button></div>`;
    if (!ts.length) return h + `<div class="empty">No hay turnos ${vista === 'semana' ? 'esta semana' : 'este día'}.</div>`;
    const porDia = {}; ts.forEach(t => (porDia[diaDe(t.inicio)] = porDia[diaDe(t.inicio)] || []).push(t));
    Object.keys(porDia).sort().forEach(d => {
      if (vista === 'semana') h += `<div class="sec-t">${esc(diaTxt(d))} <span class="n">${porDia[d].filter(t => t.estado !== 'cancelado').length}</span></div>`;
      h += porDia[d].map(turno).join('');
    });
    return h;
  }
  function turno(t) {
    const p = profDe(t.profesional_id), [et, ec] = ESTADOS[t.estado], futuro = new Date(t.inicio) > Date.now(), extras = (t.items || []).flatMap(i => i.extras || []);
    return `<div class="rt ${t.estado}"><div class="rh"><b>${hora(t.inicio)}</b><small>${hora(t.fin)}</small></div><div class="rb"><div class="rn">${t.tel ? `<button class="lnk-cli" data-ficha="${esc(t.tel)}">${esc(t.nombre)}</button>` : `<b>${esc(t.nombre)}</b>`} <span class="chip ${ec}">${et}</span>${t.origen === 'web' && Date.now() - new Date(t.creado) < 864e5 && t.estado === 'confirmado' ? '<span class="chip c-new">Nuevo</span>' : ''}</div>
      <small>${esc(t.servicio)}${extras.length ? ' + ' + esc(extras.map(x => x.n).join(', ')) : ''} · ${dur(t.minutos)} · ${money(t.precio)}</small>
      <small><i class="pd" style="background:${esc(FID.colorOk(p.color))}"></i>${esc(p.nombre)}${t.tel ? ' · ' + esc(t.tel) : ''}${t.origen === 'local' ? ' · lo anotaste vos' : ''}${t.cancelado_por === 'cliente' ? ' · canceló el cliente' : ''}${t.recordado ? ' · ✓ recordado' : ''}${t.estado === 'pendiente' && t.pago_vence ? ' · se libera a las ' + hora(t.pago_vence) : ''}${t.cobrado && t.estado !== 'atendido' ? ' · 💳 pagó ' + money(t.cobrado) : ''}</small></div>
      <div class="ra">${t.estado === 'confirmado' && t.tel ? `<button class="btn gh sm" data-rec="${esc(t.id)}" title="Mandar recordatorio por WhatsApp">💬 ${t.recordado ? 'Escribir' : 'Recordar'}</button>` : ''}
      ${t.estado === 'confirmado' && (!futuro || diaDe(t.inicio) === D.hoy) ? `<button class="btn dk sm" data-cobrar="${esc(t.id)}">✓ Vino · Cobrar</button>${futuro ? '' : `<button class="btn gh sm" data-est="ausente" data-t="${esc(t.id)}">No vino</button>`}` : ''}${t.estado === 'atendido' && t.cobrado ? `<span class="chip c-vino">💵 ${money(t.cobrado)}</span>` : ''}
      ${t.estado === 'pendiente' ? `<button class="btn gh sm" data-est="confirmado" data-t="${esc(t.id)}" title="Si te pagó la seña por otro medio">✓ Confirmar</button>` : ''}
      ${t.estado === 'confirmado' && D.local.mp && futuro ? `<button class="btn gh sm" data-sena="${esc(t.id)}">💳 Pedir seña</button>` : ''}
      ${t.estado === 'confirmado' || t.estado === 'pendiente' ? `<button class="btn gh sm rojo" data-est="cancelado" data-t="${esc(t.id)}">Cancelar</button>` : `<button class="btn gh sm" data-est="confirmado" data-t="${esc(t.id)}">Deshacer</button>`}</div></div>`;
  }
  function eAgenda() {
    const l = D.local;
    const cp = $('#r-copiar'); if (cp) cp.onclick = () => (navigator.clipboard ? navigator.clipboard.writeText(linkReservas(l.slug)) : Promise.reject()).then(() => toast('Link copiado: pegalo en tu Instagram o WhatsApp'), () => toast(linkReservas(l.slug)));
    $$('[data-mov]', v).forEach(b => b.onclick = async () => { dia = sumar(dia, +b.dataset.mov * (vista === 'semana' ? 7 : 1)); await cargar(); });
    const hy = $('[data-hoy]', v); if (hy) hy.onclick = async () => { dia = D.hoy; await cargar(); };
    const fe = $('#r-fecha'); if (fe) fe.onchange = async () => { if (fe.value) { dia = fe.value; await cargar(); } };
    const vi = $('#r-vista'); if (vi) vi.onclick = async () => { vista = vista === 'semana' ? 'dia' : 'semana'; await cargar(); };
    const nu = $('#r-nuevo'); if (nu) nu.onclick = anotar;
    $$('[data-cobrar]', v).forEach(b => b.onclick = () => cobrar(D.turnos.find(x => x.id === b.dataset.cobrar)));
    $$('[data-sena]', v).forEach(b => b.onclick = () => pedirSena(D.turnos.find(x => x.id === b.dataset.sena)));
    $$('[data-ficha]', v).forEach(b => b.onclick = () => ficha(b.dataset.ficha));
    $$('[data-rec]', v).forEach(b => b.onclick = () => {
      const t = D.turnos.find(x => x.id === b.dataset.rec), n = waNum(t.tel); if (!n) return toast('Ese turno no tiene un celular válido');
      const hoyEs = diaDe(t.inicio) === D.hoy, mañana = diaDe(t.inicio) === sumar(D.hoy, 1);
      const cuando = hoyEs ? 'hoy' : mañana ? 'mañana' : 'el ' + diaTxt(diaDe(t.inicio)).toLowerCase();
      const msg = `¡Hola ${String(t.nombre).split(' ')[0]}! Te recordamos tu turno ${cuando} a las ${hora(t.inicio)} en ${l.nombre} (${t.servicio}).${l.direccion ? ' Te esperamos en ' + l.direccion + '.' : ''} Si no podés venir, avisanos respondiendo este mensaje. ¡Gracias!`;
      window.open('https://wa.me/' + n + '?text=' + encodeURIComponent(msg), '_blank', 'noopener');
      rpc('tur_dueno_recordado', { p_local: id, p_turno: t.id }).then(cargar).catch(() => {});
    });
    $$('[data-est]', v).forEach(b => b.onclick = async () => {
      if (b.dataset.est === 'cancelado' && !seguro(b, '¿Cancelar? Tocá de nuevo')) return;
      try { await rpc('tur_dueno_estado', { p_local: id, p_turno: b.dataset.t, p_estado: b.dataset.est }); toast(b.dataset.est === 'cancelado' ? 'Turno cancelado: avisale al cliente' : 'Listo'); await cargar(); } catch (e) { toast(e.message); }
    });
  }
  function anotar() {
    const ps = D.profesionales.filter(p => p.activo), ss = D.servicios.filter(s => s.activo);
    if (!ps.length || !ss.length) return toast('Primero cargá servicios y equipo');
    const m = modal(`<h2>Anotar un turno</h2><p class="sub" style="margin:-8px 0 12px;font-size:13px">Para los turnos que te piden por teléfono o en persona. Así ese horario ya no aparece libre en la página.</p><form id="f-an" novalidate>
      <label class="fld"><span>Servicio</span><select name="s">${ss.map(s => `<option value="${esc(s.id)}" data-min="${s.minutos}">${esc(s.nombre)} · ${dur(s.minutos)}</option>`).join('')}</select></label>
      <label class="fld"><span>Quién atiende</span><select name="p">${ps.map(p => `<option value="${esc(p.id)}">${esc(p.nombre)}</option>`).join('')}</select></label>
      <div class="two"><label class="fld"><span>Día</span><input type="date" name="d" value="${esc(dia)}"></label><label class="fld"><span>Hora</span><input type="time" name="h" step="300" value="10:00"></label></div>
      <div class="two"><label class="fld"><span>Nombre del cliente</span><input name="n" maxlength="40"></label><label class="fld"><span>Celular (opcional)</span><input name="t" inputmode="tel" maxlength="20"></label></div>
      <label class="fld"><span>Duración (minutos)</span><input name="m" inputmode="numeric" value="${ss[0].minutos}"></label>
      <div class="mact"><button type="button" class="btn gh" data-x>Cancelar</button><button class="btn dk">Anotar</button></div></form>`);
    const f = m.querySelector('form');
    f.s.onchange = () => { f.m.value = f.s.selectedOptions[0].dataset.min; };
    m.querySelector('[data-x]').onclick = () => m.remove();
    f.onsubmit = async e => {
      e.preventDefault();
      if (!f.n.value.trim()) return toast('Escribí el nombre del cliente');
      if (!f.d.value || !f.h.value) return toast('Elegí día y hora');
      try { await rpc('tur_dueno_agregar', { p_local: id, p: { servicio_id: f.s.value, profesional_id: f.p.value, inicio: iso(f.d.value, f.h.value), nombre: f.n.value, tel: f.t.value, minutos: +f.m.value } }); m.remove(); toast('Turno anotado ✔'); dia = f.d.value; await cargar(); }
      catch (x) { toast(x.message); }
    };
  }

  // ===================== Servicios =====================
  function vServicios() {
    const ss = D.servicios;
    let h = `<div class="sec-t">Tus servicios <span class="n">${ss.filter(s => s.activo).length}</span><span class="sp"></span><button class="btn dk sm" id="s-nuevo">+ Agregar servicio</button></div>`;
    if (!ss.length) return h + '<div class="empty">Todavía no cargaste servicios. Agregá el primero: nombre, cuánto dura y cuánto sale.</div>';
    const cats = [...new Set(ss.map(s => s.categoria || ''))];
    cats.forEach(c => {
      h += `<div class="lbl" style="margin:14px 0 6px;text-transform:uppercase">${esc(c || 'Sin categoría')}</div>`;
      h += ss.filter(s => (s.categoria || '') === c).map(s => `<div class="rs ${s.activo ? '' : 'off'}"><div class="rf">${fotoSrv(s.foto) ? `<img src="${esc(fotoSrv(s.foto))}" alt="">` : esc(D.local.emoji)}</div><div class="rb"><b>${esc(s.nombre)}</b>${s.activo ? '' : ' <span class="chip off">Oculto</span>'}<small>${dur(s.minutos)} · ${s.precio ? money(s.precio) : 'Sin precio'}${(s.extras || []).length ? ' · ' + s.extras.length + (s.extras.length === 1 ? ' adicional' : ' adicionales') : ''}</small></div>
        <div class="ra"><button class="btn gh sm" data-up="${esc(s.id)}" aria-label="Subir">↑</button><button class="btn gh sm" data-down="${esc(s.id)}" aria-label="Bajar">↓</button><button class="btn gh sm" data-ed="${esc(s.id)}">Editar</button></div></div>`).join('');
    });
    return h + `<p class="gnote">ℹ️ Los servicios nuevos los puede hacer todo tu equipo. Si alguien no hace alguno, cambialo en "Equipo y horarios".</p>`;
  }
  function eServicios() {
    const n = $('#s-nuevo'); if (n) n.onclick = () => editarServicio(null);
    $$('[data-ed]', v).forEach(b => b.onclick = () => editarServicio(D.servicios.find(s => s.id === b.dataset.ed)));
    const mover = async (sid, d) => {
      const ids = D.servicios.map(s => s.id), i = ids.indexOf(sid), j = i + d; if (j < 0 || j >= ids.length) return;
      [ids[i], ids[j]] = [ids[j], ids[i]];
      try { await rpc('tur_dueno_orden', { p_local: id, p_ids: ids }); await cargar(); } catch (e) { toast(e.message); }
    };
    $$('[data-up]', v).forEach(b => b.onclick = () => mover(b.dataset.up, -1));
    $$('[data-down]', v).forEach(b => b.onclick = () => mover(b.dataset.down, 1));
  }
  const extRow = x => `<div class="prow" style="grid-template-columns:1fr 90px 110px 40px"><input placeholder="Adicional (ej: Remoción)" maxlength="60" value="${esc(x.nombre)}" aria-label="Adicional"><input placeholder="+ min" inputmode="numeric" value="${x.minutos || ''}" aria-label="Minutos extra"><input placeholder="+ $" inputmode="numeric" value="${x.precio || ''}" aria-label="Precio extra"><button type="button" class="rm" aria-label="Quitar">×</button></div>`;
  function editarServicio(s) {
    const nu = !s; s = s || { nombre: '', categoria: '', minutos: 60, precio: 0, detalle: '', foto: '', activo: true, extras: [] };
    const cats = [...new Set(D.servicios.map(x => x.categoria).filter(Boolean))];
    let foto = s.foto;
    const m = modal(`<h2>${nu ? 'Nuevo servicio' : 'Editar servicio'}</h2><form id="f-s" novalidate>
      <div class="rfoto"><div class="rf" id="s-fprev">${fotoSrv(foto) ? `<img src="${esc(fotoSrv(foto))}" alt="">` : esc(D.local.emoji)}</div><div><b>Foto</b><small class="sub" style="display:block;font-size:12.5px">Cuadrada. Un trabajo terminado queda genial.</small><div style="display:flex;gap:6px;margin-top:6px"><label class="btn gh sm">${foto ? 'Cambiar' : 'Subir foto'}<input type="file" accept="image/*" id="s-file" hidden></label>${foto ? '<button type="button" class="btn gh sm rojo" id="s-fx">Quitar</button>' : ''}</div></div></div>
      <label class="fld"><span>Nombre</span><input name="n" maxlength="60" value="${esc(s.nombre)}" placeholder="Ej: Limpieza facial"></label>
      <div class="two"><label class="fld"><span>Categoría</span><input name="c" maxlength="40" list="cats" value="${esc(s.categoria)}" placeholder="Ej: Faciales, Uñas"><datalist id="cats">${cats.map(c => `<option value="${esc(c)}">`).join('')}</datalist></label>
      <label class="fld"><span>Precio ($)</span><input name="p" inputmode="numeric" value="${s.precio || ''}" placeholder="Ej: 15000"></label></div>
      <label class="fld"><span>Duración</span><select name="m">${[10, 15, 20, 30, 40, 45, 50, 60, 75, 90, 105, 120, 150, 180, 240].concat(s.minutos).filter((x, i, a) => a.indexOf(x) === i).sort((a, b) => a - b).map(x => `<option value="${x}" ${x === s.minutos ? 'selected' : ''}>${dur(x)}</option>`).join('')}</select></label>
      <label class="fld"><span>Descripción (qué incluye, recomendaciones)</span><textarea name="d" maxlength="1000" rows="4">${esc(s.detalle)}</textarea></label>
      <span class="lbl">Adicionales (opcionales, el cliente los suma si quiere)</span><div id="exts" style="margin-top:6px">${(s.extras || []).map(extRow).join('')}</div><button type="button" class="btn gh sm" id="b-ext" style="margin:2px 0 14px">+ Agregar adicional</button>
      <label class="chk2"><input type="checkbox" name="a" ${s.activo ? 'checked' : ''}> Se muestra en la página de reservas</label>
      <div class="mact">${nu ? '' : '<button type="button" class="btn gh rojo" id="s-del" style="margin-right:auto">Quitar</button>'}<button type="button" class="btn gh" data-x>Cancelar</button><button class="btn dk">Guardar</button></div></form>`);
    const f = m.querySelector('form');
    const bindRm = () => $$('.rm', m).forEach(b => b.onclick = () => b.parentElement.remove()); bindRm();
    m.querySelector('#b-ext').onclick = () => { m.querySelector('#exts').insertAdjacentHTML('beforeend', extRow({ nombre: '', minutos: '', precio: '' })); bindRm(); };
    m.querySelector('[data-x]').onclick = () => m.remove();
    const fi = m.querySelector('#s-file');
    fi.onchange = async () => {
      const file = fi.files && fi.files[0]; if (!file) return; fi.parentElement.classList.add('cargando');
      try { foto = await subir(file, 'srv'); m.querySelector('#s-fprev').innerHTML = `<img src="${esc(fotoSrv(foto))}" alt="">`; toast('Foto lista: tocá Guardar'); }
      catch (e) { toast(e.message); } finally { fi.parentElement.classList.remove('cargando'); }
    };
    const fx = m.querySelector('#s-fx'); if (fx) fx.onclick = () => { foto = ''; m.querySelector('#s-fprev').textContent = D.local.emoji; fx.remove(); };
    const del = m.querySelector('#s-del');
    if (del) del.onclick = async () => { if (!seguro(del, '¿Quitar el servicio? Tocá de nuevo')) return; try { await rpc('tur_dueno_servicio_quitar', { p_local: id, p_id: s.id }); m.remove(); toast('Servicio quitado'); await cargar(); } catch (e) { toast(e.message); } };
    f.onsubmit = async e => {
      e.preventDefault();
      const num = x => +String(x).replace(/\D/g, '') || 0;
      if (!f.n.value.trim()) return toast('Escribí el nombre del servicio');
      const extras = $$('#exts .prow', m).map(r => ({ nombre: r.children[0].value.trim(), minutos: num(r.children[1].value), precio: num(r.children[2].value) })).filter(x => x.nombre);
      try {
        const r = await rpc('tur_dueno_servicio', { p_local: id, p: { id: nu ? null : s.id, nombre: f.n.value, categoria: f.c.value, precio: num(f.p.value), minutos: +f.m.value, detalle: f.d.value, activo: f.a.checked, foto, extras } });
        if (r && r.vieja_foto) FID.sb.storage.from('tur-imagenes').remove([r.vieja_foto]).catch(() => {});
        m.remove(); toast('Servicio guardado ✔'); await cargar();
      } catch (x) { toast(x.message); }
    };
  }

  // Sube una imagen recortada al centro (srv y logo cuadrados, portada 2:1)
  function recortar(file, tipo) {
    return new Promise((ok, mal) => {
      if (!/^image\//.test(file.type)) return mal(new Error('Elegí una imagen'));
      const u = URL.createObjectURL(file), im = new Image();
      im.onerror = () => { URL.revokeObjectURL(u); mal(new Error('No se pudo abrir esa imagen')); };
      im.onload = () => {
        const [W, H] = tipo === 'portada' ? [1200, 600] : [600, 600], k = Math.max(W / im.width, H / im.height);
        const cv = document.createElement('canvas'); cv.width = W; cv.height = H; const cx = cv.getContext('2d');
        cx.fillStyle = '#fff'; cx.fillRect(0, 0, W, H); cx.drawImage(im, (W - im.width * k) / 2, (H - im.height * k) / 2, im.width * k, im.height * k);
        URL.revokeObjectURL(u);
        const intento = q => cv.toBlob(b => { if (!b) return mal(new Error('No se pudo leer la imagen')); if (b.size > 580000 && q > .5) return intento(q - .12); ok(b); }, 'image/jpeg', q);
        intento(.85);
      };
      im.src = u;
    });
  }
  async function subir(file, tipo) {
    const blob = await recortar(file, tipo);
    const r = [...crypto.getRandomValues(new Uint8Array(8))].map(x => (x % 36).toString(36)).join('');
    const name = id + '/' + tipo + '-' + r + '.jpg';
    const { error } = await FID.sb.storage.from('tur-imagenes').upload(name, blob, { contentType: 'image/jpeg', upsert: false });
    if (error) throw new Error('No se pudo subir la imagen');
    return name;
  }

  // ===================== Equipo y horarios =====================
  function horarioTxt(p) {
    if (!p.horarios.length) return 'Sin horario: no recibe turnos';
    const por = {}; p.horarios.forEach(h => (por[h.dia] = por[h.dia] || []).push(h.desde + '–' + h.hasta));
    return [1, 2, 3, 4, 5, 6, 0].filter(d => por[d]).map(d => DIAS[d].slice(0, 3) + ' ' + por[d].join(' y ')).join(' · ');
  }
  function vEquipo() {
    const ps = D.profesionales;
    let h = `<div class="sec-t">Quiénes atienden <span class="n">${ps.filter(p => p.activo).length}</span><span class="sp"></span><button class="btn dk sm" id="p-nuevo">+ Agregar persona</button></div>`;
    if (!ps.length) return h + '<div class="empty">Agregá a quienes atienden (o a vos, si trabajás sola), con los servicios que hace cada uno y sus horarios.</div>';
    h += ps.map(p => `<div class="rs ${p.activo ? '' : 'off'}"><div class="rf av" style="background:${esc(FID.colorOk(p.color))}">${esc((p.nombre || '?')[0].toUpperCase())}</div><div class="rb"><b>${esc(p.nombre)}</b>${p.activo ? '' : ' <span class="chip off">No atiende</span>'}<small>${esc(p.detalle || '')}${p.detalle ? ' · ' : ''}${p.servicios.length} ${p.servicios.length === 1 ? 'servicio' : 'servicios'}${p.comision ? ' · comisión ' + p.comision + '%' : ''}</small><small>🕒 ${esc(horarioTxt(p))}</small></div><div class="ra"><button class="btn gh sm" data-ed="${esc(p.id)}">Editar</button></div></div>`).join('');
    return h + `<p class="gnote">ℹ️ Si alguien se toma vacaciones o falta un día, cargalo en "Días sin atención" y esos turnos dejan de aparecer.</p>`;
  }
  function eEquipo() {
    const n = $('#p-nuevo'); if (n) n.onclick = () => editarProf(null);
    $$('[data-ed]', v).forEach(b => b.onclick = () => editarProf(D.profesionales.find(p => p.id === b.dataset.ed)));
  }
  const tramo = (d, a, b) => `<div class="tramo"><input type="time" step="900" value="${esc(a)}" aria-label="Desde"><span>a</span><input type="time" step="900" value="${esc(b)}" aria-label="Hasta"><button type="button" class="rm" aria-label="Quitar horario">×</button></div>`;
  function editarProf(p) {
    const nu = !p; p = p || { nombre: '', detalle: '', color: COLORES[D.profesionales.length % COLORES.length], activo: true, servicios: D.servicios.filter(s => s.activo).map(s => s.id), horarios: [1, 2, 3, 4, 5].flatMap(d => [{ dia: d, desde: '09:00', hasta: '13:00' }, { dia: d, desde: '15:00', hasta: '19:00' }]) };
    let col = p.color;
    const por = {}; p.horarios.forEach(h => (por[h.dia] = por[h.dia] || []).push(h));
    const m = modal(`<h2>${nu ? 'Agregar persona' : 'Editar ' + esc(p.nombre)}</h2><form id="f-p" novalidate>
      <div class="two"><label class="fld"><span>Nombre</span><input name="n" maxlength="40" value="${esc(p.nombre)}" placeholder="Ej: Sofi"></label><label class="fld"><span>Qué hace (se ve en la página)</span><input name="d" maxlength="60" value="${esc(p.detalle)}" placeholder="Ej: Faciales y cejas"></label></div>
      <span class="lbl">Color en la agenda</span><div class="rcols" style="margin:6px 0 14px">${COLORES.map(c => `<button type="button" data-c="${c}" class="${c === col ? 'on' : ''}" style="background:${c}" aria-label="Color ${c}"></button>`).join('')}</div>
      <label class="fld" style="max-width:240px"><span>Comisión (% de lo que cobra)</span><input name="com" inputmode="numeric" maxlength="3" value="${+p.comision || 0}"></label>
      <span class="lbl">Servicios que hace</span><div class="rchks">${D.servicios.map(s => `<label><input type="checkbox" value="${esc(s.id)}" ${p.servicios.includes(s.id) ? 'checked' : ''}> ${esc(s.nombre)}</label>`).join('') || '<small class="sub">Todavía no hay servicios cargados.</small>'}</div>
      <span class="lbl" style="display:block;margin-top:14px">Horario de cada día</span><p class="sub" style="font-size:12.5px;margin:2px 0 8px">Si corta al mediodía, agregá un segundo horario (ej: 9 a 13 y 15 a 19).</p>
      <div class="rsem">${[1, 2, 3, 4, 5, 6, 0].map(d => `<div class="rdia" data-dia="${d}"><label class="rdn"><input type="checkbox" ${por[d] ? 'checked' : ''}> ${DIAS[d]}</label><div class="trs">${(por[d] || []).map(h => tramo(d, h.desde, h.hasta)).join('')}</div><button type="button" class="btn gh sm" data-mas>+ horario</button></div>`).join('')}</div>
      <label class="chk2" style="margin-top:12px"><input type="checkbox" name="a" ${p.activo ? 'checked' : ''}> Atiende (recibe turnos)</label>
      <div class="mact">${nu ? '' : '<button type="button" class="btn gh rojo" id="p-del" style="margin-right:auto">Quitar</button>'}<button type="button" class="btn gh" data-x>Cancelar</button><button class="btn dk">Guardar</button></div></form>`);
    const f = m.querySelector('form');
    $$('[data-c]', m).forEach(b => b.onclick = () => { col = b.dataset.c; $$('[data-c]', m).forEach(x => x.classList.toggle('on', x === b)); });
    const bindRm = () => $$('.tramo .rm', m).forEach(b => b.onclick = () => { const d = b.closest('.rdia'); b.parentElement.remove(); if (!$$('.tramo', d).length) d.querySelector('.rdn input').checked = false; });
    bindRm();
    $$('.rdia', m).forEach(d => {
      const ck = d.querySelector('.rdn input'), trs = d.querySelector('.trs');
      ck.onchange = () => { if (ck.checked && !trs.children.length) { trs.insertAdjacentHTML('beforeend', tramo(0, '09:00', '18:00')); bindRm(); } if (!ck.checked) trs.innerHTML = ''; };
      d.querySelector('[data-mas]').onclick = () => { const ult = $$('.tramo', d).pop(); const desde = ult ? ult.children[2].value : '09:00'; trs.insertAdjacentHTML('beforeend', tramo(0, desde || '15:00', '19:00')); ck.checked = true; bindRm(); };
    });
    m.querySelector('[data-x]').onclick = () => m.remove();
    const del = m.querySelector('#p-del');
    if (del) del.onclick = async () => { if (!seguro(del, '¿Quitar a ' + p.nombre + '? Tocá de nuevo')) return; try { await rpc('tur_dueno_prof_quitar', { p_local: id, p_id: p.id }); m.remove(); toast('Listo'); await cargar(); } catch (e) { toast(e.message); } };
    f.onsubmit = async e => {
      e.preventDefault();
      if (!f.n.value.trim()) return toast('Escribí el nombre');
      const horarios = [];
      for (const d of $$('.rdia', m)) {
        if (!d.querySelector('.rdn input').checked) continue;
        for (const t of $$('.tramo', d)) {
          const a = t.children[0].value, b = t.children[2].value;
          if (!a || !b || a >= b) return toast('Revisá el horario del ' + DIAS[+d.dataset.dia].toLowerCase() + ': el "desde" va antes del "hasta"');
          horarios.push({ dia: +d.dataset.dia, desde: a, hasta: b });
        }
      }
      const servicios = $$('.rchks input:checked', m).map(i => i.value), com = +String(f.com.value).replace(/\D/g, '') || 0;
      if (com > 100) return toast('La comisión va de 0 a 100%');
      try { await rpc('tur_dueno_prof', { p_local: id, p: { id: nu ? null : p.id, nombre: f.n.value, detalle: f.d.value, color: col, activo: f.a.checked, servicios, horarios, comision: com } }); m.remove(); toast('Guardado ✔'); await cargar(); }
      catch (x) { toast(x.message); }
    };
  }

  // ===================== Días sin atención =====================
  function vBloqueos() {
    const bs = D.bloqueos;
    let h = `<div class="sec-t">Días u horas sin atención</div><form class="cfg" id="f-b" novalidate><p class="sub" style="margin-bottom:12px;font-size:13.5px">Feriados, vacaciones, un trámite. En ese rato no se pueden sacar turnos. Los turnos que ya estaban no se cancelan solos.</p>
      <div class="two"><label class="fld"><span>Quién</span><select name="p"><option value="">Todo el local</option>${D.profesionales.filter(p => p.activo).map(p => `<option value="${esc(p.id)}">${esc(p.nombre)}</option>`).join('')}</select></label><label class="fld"><span>Motivo (solo lo ves vos)</span><input name="m" maxlength="60" placeholder="Ej: Feriado, vacaciones"></label></div>
      <div class="two"><label class="fld"><span>Desde el día</span><input type="date" name="d1" value="${esc(D.hoy)}"></label><label class="fld"><span>Hasta el día</span><input type="date" name="d2" value="${esc(D.hoy)}"></label></div>
      <label class="chk2"><input type="checkbox" name="todo" checked> Todo el día</label>
      <div class="two" id="b-hs" hidden><label class="fld"><span>Desde la hora</span><input type="time" name="h1" value="09:00"></label><label class="fld"><span>Hasta la hora</span><input type="time" name="h2" value="13:00"></label></div>
      <button class="btn dk" style="margin-top:8px">Bloquear</button></form>`;
    h += `<div class="sec-t">Próximos bloqueos</div>`;
    h += bs.length ? bs.map(b => { const p = b.profesional_id ? profDe(b.profesional_id).nombre : 'Todo el local'; const d1 = diaDe(b.desde), d2 = diaDe(new Date(new Date(b.hasta) - 1)); const todo = hora(b.desde) === '00:00' && hora(b.hasta) === '00:00'; return `<div class="rs"><div class="rf">⛔</div><div class="rb"><b>${esc(p)}</b><small>${d1 === d2 ? esc(diaTxt(d1)) : esc(diaTxt(d1)) + ' al ' + esc(diaTxt(d2))}${todo ? '' : ' · ' + hora(b.desde) + ' a ' + hora(b.hasta)}${b.motivo ? ' · ' + esc(b.motivo) : ''}</small></div><div class="ra"><button class="btn gh sm rojo" data-bx="${esc(b.id)}">Quitar</button></div></div>`; }).join('') : '<div class="empty">No hay bloqueos cargados.</div>';
    return h;
  }
  function eBloqueos() {
    const f = $('#f-b'); if (!f) return;
    f.todo.onchange = () => { $('#b-hs').hidden = f.todo.checked; };
    f.d1.onchange = () => { if (f.d2.value < f.d1.value) f.d2.value = f.d1.value; };
    f.onsubmit = async e => {
      e.preventDefault();
      if (!f.d1.value || !f.d2.value || f.d2.value < f.d1.value) return toast('Revisá las fechas');
      const desde = f.todo.checked ? iso(f.d1.value, '00:00') : iso(f.d1.value, f.h1.value), hasta = f.todo.checked ? iso(sumar(f.d2.value, 1), '00:00') : iso(f.d2.value, f.h2.value);
      if (!f.todo.checked && hasta <= desde) return toast('La hora "hasta" tiene que ser después de la hora "desde"');
      try { await rpc('tur_dueno_bloqueo', { p_local: id, p: { profesional_id: f.p.value, desde, hasta, motivo: f.m.value } }); toast('Bloqueado ✔'); await cargar(); } catch (x) { toast(x.message); }
    };
    $$('[data-bx]', v).forEach(b => b.onclick = async () => { if (!seguro(b)) return; try { await rpc('tur_dueno_bloqueo_quitar', { p_local: id, p_id: b.dataset.bx }); toast('Quitado'); await cargar(); } catch (e) { toast(e.message); } });
  }

  // ===================== Página y ajustes =====================
  const opts = (arr, val, fmt) => arr.map(x => `<option value="${x}" ${x === val ? 'selected' : ''}>${fmt(x)}</option>`).join('');
  function vPagina() {
    const l = Object.assign({}, D.local, borrador || {}), logo = img(D.local.logo), por = img(D.local.portada);
    let h = `<div class="sec-t">🎨 Cómo se ve tu página</div><form class="cfg" id="f-pg" novalidate>
      <span class="lbl">Color principal</span><div class="rcols" style="margin:6px 0 4px">${COLORES.map(c => `<button type="button" data-c="${c}" class="${c === l.color ? 'on' : ''}" style="background:${c}" aria-label="Color ${c}"></button>`).join('')}<label class="rcpick" title="Otro color"><input type="color" id="pg-col" value="${esc(l.color)}"><span>Otro</span></label></div>
      <span class="lbl" style="display:block;margin-top:12px">Fondo</span><div class="rtemas">${[['claro', 'Claro', '#f7f7f8'], ['suave', 'Suave (con tu color)', ''], ['oscuro', 'Oscuro', '#121116']].map(([k, t, bg]) => `<label class="${l.tema === k ? 'on' : ''}"><input type="radio" name="tema" value="${k}" ${l.tema === k ? 'checked' : ''}><i style="background:${bg || 'color-mix(in srgb,' + esc(l.color) + ' 12%,#fff)'}"></i>${t}</label>`).join('')}</div>
      <label class="fld" style="margin-top:12px"><span>Frase de arriba</span><input name="es" maxlength="80" value="${esc(l.eslogan)}" placeholder="Ej: Reservá tu turno fácil y rápido"></label>
      <div class="rimgs"><div class="islot"><div class="iprev">${logo ? `<img src="${esc(logo)}" alt="">` : esc(l.emoji)}</div><div><b>Logo</b><small>Cuadrado.${l.fid_local_id && !l.logo_propio ? ' Ahora usa el del cartel.' : ''}</small><div class="iacts"><label class="btn gh sm">${l.logo_propio ? 'Cambiar' : 'Subir'}<input type="file" accept="image/*" data-img="logo" hidden></label>${l.logo_propio ? '<button type="button" class="btn gh sm rojo" data-imx="logo">Quitar</button>' : ''}</div></div></div>
        <div class="islot"><div class="iprev ancho">${por ? `<img src="${esc(por)}" alt="">` : 'Sin foto'}</div><div><b>Portada</b><small>Horizontal: el local o un trabajo.${l.fid_local_id && !l.portada_propia ? ' Ahora usa la del cartel.' : ''}</small><div class="iacts"><label class="btn gh sm">${l.portada_propia ? 'Cambiar' : 'Subir'}<input type="file" accept="image/*" data-img="portada" hidden></label>${l.portada_propia ? '<button type="button" class="btn gh sm rojo" data-imx="portada">Quitar</button>' : ''}</div></div></div></div>
      <div class="sec-t" style="margin-top:18px">📍 Datos del local</div>
      <div class="two"><label class="fld"><span>Dirección</span><input name="dir" maxlength="120" value="${esc(l.direccion)}"></label><label class="fld"><span>WhatsApp del local</span><input name="wa" inputmode="tel" maxlength="20" value="${esc(l.wa)}" placeholder="Ej: 351 555 1234"></label></div>
      <label class="fld"><span>Aviso arriba de los servicios (opcional)</span><input name="av" maxlength="300" value="${esc(l.aviso)}" placeholder="Ej: Del 24 al 31 cerramos por vacaciones"></label>
      <div class="sec-t" style="margin-top:18px">⚙️ Reglas de los turnos</div>
      <div class="two"><label class="fld"><span>Los turnos empiezan cada</span><select name="int">${opts([5, 10, 15, 20, 30, 60], l.intervalo, x => x + ' minutos')}</select></label>
      <label class="fld"><span>Se puede reservar hasta</span><select name="ant">${opts([0, 30, 60, 120, 180, 720, 1440, 2880], l.anticipacion_min, x => x === 0 ? 'Último momento' : x < 60 ? x + ' minutos antes' : x / 60 + (x === 60 ? ' hora antes' : ' horas antes'))}</select></label></div>
      <div class="two"><label class="fld"><span>Con cuánto tiempo a futuro</span><select name="dm">${opts([7, 14, 21, 30, 45, 60, 90], l.dias_max, x => x + ' días')}</select></label>
      <label class="fld"><span>El cliente puede cancelar hasta</span><select name="can">${opts([0, 1, 2, 3, 6, 12, 24, 48], l.cancelar_horas, x => x === 0 ? 'El último momento' : x + (x === 1 ? ' hora antes' : ' horas antes'))}</select></label></div>
      <label class="fld" style="max-width:340px"><span>Un cliente está "inactivo" si no viene hace</span><select name="ina">${opts([21, 30, 45, 60, 90, 120], l.inactivo_dias, x => x + ' días')}</select></label>
      <button class="btn dk" style="margin-top:6px">Guardar</button> <a class="btn gh" href="${esc(linkReservas(l.slug))}" target="_blank" rel="noopener">Ver mi página ↗</a></form>`;
    h += `<div class="sec-t">💳 Seña con Mercado Pago</div><form class="cfg" id="f-sena" novalidate>${l.mp
      ? `<p class="sub" style="margin-bottom:12px;font-size:13.5px">Tu Mercado Pago está conectado: las señas te entran directo a tu cuenta. Si pedís seña, el turno queda guardado unos minutos hasta que el cliente paga; si no paga, el horario se libera solo.</p>
        <div class="two"><label class="fld"><span>Pedir seña al reservar</span><select name="mo">${[['no', 'No pedir seña'], ['porcentaje', 'Un porcentaje del total'], ['fijo', 'Un monto fijo']].map(([k, t]) => `<option value="${k}" ${l.sena_modo === k ? 'selected' : ''}>${t}</option>`).join('')}</select></label>
        <label class="fld"><span id="sn-lbl">${l.sena_modo === 'fijo' ? 'Monto ($)' : 'Porcentaje (%)'}</span><input name="va" inputmode="numeric" value="${l.sena_valor || ''}" placeholder="${l.sena_modo === 'fijo' ? 'Ej: 5000' : 'Ej: 30'}"></label></div>
        <label class="fld" style="max-width:300px"><span>Tiempo para pagarla</span><select name="mi">${opts([10, 15, 20, 30, 60], l.sena_minutos, x => x + ' minutos')}</select></label><button class="btn dk">Guardar seña</button>`
      : '<p class="sub" style="font-size:13.5px">Para cobrar señas al reservar (y mandar links de pago por WhatsApp), Alephia conecta tu cuenta de Mercado Pago: la plata te llega directo a vos. Escribinos y lo dejamos andando.</p>'}</form>`;
    return h;
  }
  function ePagina() {
    const fs = $('#f-sena');
    if (fs && fs.mo) {
      fs.mo.onchange = () => { $('#sn-lbl').textContent = fs.mo.value === 'fijo' ? 'Monto ($)' : 'Porcentaje (%)'; };
      fs.onsubmit = async e => { e.preventDefault(); try { await rpc('tur_dueno_sena', { p_local: id, p: { modo: fs.mo.value, valor: +String(fs.va.value).replace(/\D/g, '') || 0, minutos: +fs.mi.value } }); toast('Seña guardada ✔'); await cargar(); } catch (x) { toast(x.message); } };
    }
    const f = $('#f-pg'), l = Object.assign({}, D.local, borrador || {}); if (!f) return;
    let col = l.color; if (borrador) setColor(v, col);
    // Lo que todavía no se guardó (para no perderlo al subir una imagen)
    const leer = () => ({ color: col, tema: f.tema.value, eslogan: f.es.value, direccion: f.dir.value, wa: f.wa.value, aviso: f.av.value, intervalo: +f.int.value, anticipacion_min: +f.ant.value, dias_max: +f.dm.value, cancelar_horas: +f.can.value, inactivo_dias: +f.ina.value });
    const pick = c => { col = c; $$('[data-c]', f).forEach(x => x.classList.toggle('on', x.dataset.c === c)); setColor(v, c); };
    $$('[data-c]', f).forEach(b => b.onclick = () => pick(b.dataset.c));
    $('#pg-col').oninput = e => pick(e.target.value);
    $$('.rtemas label', f).forEach(lb => lb.querySelector('input').onchange = () => $$('.rtemas label', f).forEach(x => x.classList.toggle('on', x === lb)));
    $$('[data-img]', f).forEach(i => i.onchange = async () => {
      const file = i.files && i.files[0]; if (!file) return; i.parentElement.classList.add('cargando');
      try {
        borrador = leer();
        const name = await subir(file, i.dataset.img);
        const r = await rpc('tur_imagenes_guardar', i.dataset.img === 'logo' ? { p_local: id, p_logo: name } : { p_local: id, p_portada: name });
        const viejo = r && (r.viejo_logo || r.vieja_portada); if (viejo) FID.sb.storage.from('tur-imagenes').remove([viejo]).catch(() => {});
        toast('Imagen guardada ✔'); await cargar();
      } catch (e) { toast(e.message); i.parentElement.classList.remove('cargando'); }
    });
    $$('[data-imx]', f).forEach(b => b.onclick = async () => {
      if (!seguro(b)) return;
      borrador = leer();
      try { const r = await rpc('tur_imagenes_guardar', b.dataset.imx === 'logo' ? { p_local: id, p_logo: '' } : { p_local: id, p_portada: '' }); const viejo = r && (r.viejo_logo || r.vieja_portada); if (viejo) FID.sb.storage.from('tur-imagenes').remove([viejo]).catch(() => {}); toast('Imagen quitada'); await cargar(); } catch (e) { toast(e.message); }
    });
    f.onsubmit = async e => {
      e.preventDefault();
      try {
        await rpc('tur_dueno_cfg', { p_local: id, p: leer() });
        borrador = null; toast('Guardado ✔'); await cargar();
      } catch (x) { toast(x.message); }
    };
  }

  // ===================== Cobrar (marca "Vino") =====================
  const MEDIOS = [['efectivo', '💵 Efectivo'], ['transferencia', '🏦 Transferencia'], ['tarjeta', '💳 Tarjeta'], ['mercadopago', '📱 Mercado Pago'], ['giftcard', '🎁 Gift card'], ['paquete', '📦 Paquete']];
  async function cobrar(t) {
    let F = null; if (t.tel) { try { F = await rpc('tur_dueno_cliente', { p_local: id, p_clave: t.tel }); } catch (e) {} }
    const paqs = (F && F.paquetes || []).filter(x => x.usadas < x.sesiones && (!x.vence || x.vence >= D.hoy) && (!x.servicio_id || x.servicio_id === t.servicio_id));
    const resta = Math.max(0, (+t.precio || 0) - (+t.cobrado || 0));
    const m = modal(`<h2>Cobrar · ${esc(t.nombre)}</h2><p class="sub" style="margin:-8px 0 12px;font-size:13.5px">${esc(t.servicio)} · ${hora(t.inicio)} · ${esc(profDe(t.profesional_id).nombre)}${t.cobrado ? ' · ya pagó ' + money(t.cobrado) : ''}</p><form id="f-co" novalidate>
      <span class="lbl">¿Cómo pagó?</span><div class="rmed">${MEDIOS.filter(([k]) => k !== 'paquete' || paqs.length).map(([k, tx], i) => `<label class="${i === 0 ? 'on' : ''}"><input type="radio" name="medio" value="${k}" ${i === 0 ? 'checked' : ''}>${tx}</label>`).join('')}</div>
      <label class="fld" id="co-monto"><span>Monto</span><input name="monto" inputmode="numeric" value="${resta}"></label>
      <label class="fld" id="co-gc" hidden><span>Código de la gift card</span><input name="gc" maxlength="8" style="text-transform:uppercase" placeholder="Ej: HREN3DYM"></label>
      <label class="fld" id="co-pq" hidden><span>Paquete</span><select name="pq">${paqs.map(x => `<option value="${esc(x.id)}">${esc(x.nombre)} · usó ${x.usadas} de ${x.sesiones}</option>`).join('')}</select></label>
      ${paqs.length ? `<p class="gnote" style="margin:0 0 12px;background:#fff8e6">📦 ${esc(t.nombre)} tiene ${paqs.length === 1 ? 'un paquete' : paqs.length + ' paquetes'} para este servicio.</p>` : ''}
      ${D.local.fidelidad && D.local.fidelidad !== 'ninguno' ? `<p class="sub" style="font-size:12.5px;margin:-4px 0 12px">🎟️ Si tiene tarjeta en el cartel con este celular, se le suma ${D.local.fidelidad === 'sellos' ? 'el sello' : 'los puntos'} solo.</p>` : ''}
      <div class="mact"><button type="button" class="btn gh" id="co-sin" style="margin-right:auto">Vino, sin cobrar</button><button type="button" class="btn gh" data-x>Cancelar</button><button class="btn dk">Cobrar</button></div></form>`);
    const f = m.querySelector('form');
    const cambio = () => { const md = f.medio.value; $$('.rmed label', m).forEach(l => l.classList.toggle('on', l.querySelector('input').checked)); m.querySelector('#co-gc').hidden = md !== 'giftcard'; m.querySelector('#co-pq').hidden = md !== 'paquete'; m.querySelector('#co-monto').hidden = md === 'paquete'; };
    $$('input[name=medio]', m).forEach(i => i.onchange = cambio);
    m.querySelector('[data-x]').onclick = () => m.remove();
    m.querySelector('#co-sin').onclick = async () => { try { await rpc('tur_dueno_estado', { p_local: id, p_turno: t.id, p_estado: 'atendido' }); m.remove(); toast('Marcado: vino'); await cargar(); } catch (e) { toast(e.message); } };
    f.onsubmit = async e => {
      e.preventDefault();
      const md = f.medio.value, monto = +String(f.monto.value).replace(/\D/g, '') || 0;
      if (md === 'giftcard' && !/^[A-Za-z0-9]{8}$/.test(f.gc.value.trim())) return toast('El código tiene 8 letras o números');
      try {
        const r = await rpc('tur_dueno_cobrar', { p_local: id, p_turno: t.id, p: { medio: md, monto: md === 'paquete' ? 0 : monto, giftcard: f.gc.value, paquete_id: md === 'paquete' ? f.pq.value : null } });
        m.remove(); toast(r && r.fidelidad ? 'Cobrado ✔ · ' + r.fidelidad : 'Cobrado ✔'); await cargar();
      } catch (x) { toast(x.message); }
    };
  }

  // ===================== Clientes =====================
  let cliQ = '', cliFiltro = 'todos';
  function vClientes() {
    return `<div class="srch" style="margin-top:4px"><input id="cl-q" placeholder="Buscar por nombre o celular" value="${esc(cliQ)}" aria-label="Buscar cliente"></div>
      <div class="rsub" style="margin-top:10px"><button data-cf="todos" class="${cliFiltro === 'todos' ? 'on' : ''}">Todos</button><button data-cf="inactivos" class="${cliFiltro === 'inactivos' ? 'on' : ''}">💤 No vienen hace +${D.local.inactivo_dias} días</button></div>
      <div id="rx"><div class="empty">Cargando…</div></div>`;
  }
  async function eClientes() {
    const box = $('#rx'), q = $('#cl-q'); let tm;
    const buscar = async () => {
      let L; try { L = await rpc('tur_dueno_clientes', { p_local: id, p_q: cliQ, p_inactivos: cliFiltro === 'inactivos' ? D.local.inactivo_dias : null }); } catch (e) { return toast(e.message); }
      if (!L.length) { box.innerHTML = `<div class="empty">${cliFiltro === 'inactivos' ? '¡Bien! No hay clientes que hayan dejado de venir.' : cliQ ? 'No encontramos a nadie con eso.' : 'Todavía no hay clientes: aparecen solos cuando sacan turno.'}</div>`; return; }
      let h = cliFiltro === 'inactivos' ? `<p class="gnote" style="margin:0 0 10px;background:#fff8e6">💤 Escribiles para que vuelvan: el botón 💬 arma el mensaje. Si querés, sumale una promo.</p>` : '';
      h += L.map(c => `<div class="rs"><div class="rf av" style="background:var(--c)">${esc((c.nombre || '?')[0].toUpperCase())}</div><div class="rb"><b>${esc(c.nombre)}</b>${c.paquetes ? ' <span class="chip c-ok">📦 paquete</span>' : ''}<small>${esc(c.tel)} · ${c.visitas} ${c.visitas === 1 ? 'visita' : 'visitas'}${c.faltas ? ' · ' + c.faltas + (c.faltas === 1 ? ' falta' : ' faltas') : ''} · gastó ${money(c.gastado)}</small><small>${c.ultima ? 'Última vez: ' + esc(diaTxt(diaDe(c.ultima))) : 'Todavía no vino'}${c.proximo ? ' · Próximo turno: ' + esc(diaTxt(diaDe(c.proximo))) : ''}</small>${c.notas ? `<small>📝 ${esc(c.notas)}</small>` : ''}</div>
        <div class="ra">${waNum(c.tel) ? `<button class="btn gh sm" data-vuelve="${esc(c.tel)}" data-n="${esc(c.nombre)}">💬</button>` : ''}<button class="btn gh sm" data-ficha="${esc(c.tel)}">Ver ficha</button></div></div>`).join('');
      box.innerHTML = h;
      $$('[data-ficha]', box).forEach(b => b.onclick = () => ficha(b.dataset.ficha));
      $$('[data-vuelve]', box).forEach(b => b.onclick = () => {
        const msg = cliFiltro === 'inactivos' ? `¡Hola ${b.dataset.n.split(' ')[0]}! Hace un tiempo que no te vemos por ${D.local.nombre} 💛 ¿Querés sacar un turno? Podés elegir día y horario acá: ${linkReservas(D.local.slug)}` : `¡Hola ${b.dataset.n.split(' ')[0]}! Te escribimos de ${D.local.nombre}. `;
        window.open('https://wa.me/' + waNum(b.dataset.vuelve) + '?text=' + encodeURIComponent(msg), '_blank', 'noopener');
      });
    };
    q.oninput = () => { clearTimeout(tm); tm = setTimeout(() => { cliQ = q.value; buscar(); }, 300); };
    $$('[data-cf]', v).forEach(b => b.onclick = () => { cliFiltro = b.dataset.cf; $$('[data-cf]', v).forEach(x => x.classList.toggle('on', x === b)); buscar(); });
    buscar();
  }
  const ESTX = { pendiente: 'Esperando seña', confirmado: 'Reservado', atendido: 'Vino', ausente: 'No vino', cancelado: 'Cancelado' };
  async function ficha(tel) {
    let F; try { F = await rpc('tur_dueno_cliente', { p_local: id, p_clave: tel }); } catch (e) { return toast(e.message); }
    const ult = F.turnos[0] || {}, nom = (F.datos && F.datos.nombre) || ult.nombre || '', telv = ult.tel || tel, n = waNum(telv);
    const vino = F.turnos.filter(t => t.estado === 'atendido').length, faltas = F.turnos.filter(t => t.estado === 'ausente').length;
    const fi = F.fidelidad;
    const m = modal(`<h2>${esc(nom || 'Cliente')}</h2><p class="sub" style="margin:-8px 0 12px">${esc(telv)} · ${vino} ${vino === 1 ? 'visita' : 'visitas'}${faltas ? ' · ' + faltas + (faltas === 1 ? ' falta' : ' faltas') : ''} · gastó ${money(F.gastado)}</p>
      ${fi ? `<div class="gnote" style="margin:0 0 12px">🎟️ Tarjeta del cartel: ${fi.modo === 'sellos' ? `<b>${fi.sellos} de ${fi.meta} sellos</b>` : `<b>${fi.puntos} puntos</b>`}</div>` : ''}
      ${F.paquetes.length ? `<span class="lbl">Paquetes</span>${F.paquetes.map(x => `<div class="emp"><b>📦 ${esc(x.nombre)}</b><span class="chip ${x.usadas < x.sesiones ? 'c-ok' : 'off'}">usó ${x.usadas} de ${x.sesiones}</span>${x.vence ? `<small class="sub" style="font-size:12px">vence ${esc(diaTxt(x.vence))}</small>` : ''}</div>`).join('')}` : ''}
      <form id="f-cl" novalidate style="margin-top:10px"><label class="fld"><span>Nombre</span><input name="n" maxlength="40" value="${esc(nom)}"></label><label class="fld"><span>Notas (solo las ves vos: alergias, gustos, tipo de piel…)</span><textarea name="no" maxlength="1000" rows="3">${esc((F.datos && F.datos.notas) || '')}</textarea></label>
      <div class="mact">${n ? `<a class="btn gh" href="https://wa.me/${n}" target="_blank" rel="noopener" style="margin-right:auto">💬 WhatsApp</a>` : ''}<button class="btn dk">Guardar</button></div></form>
      <span class="lbl" style="display:block;margin-top:12px">Historial</span><div style="max-height:260px;overflow:auto;margin-top:6px">${F.turnos.map(t => `<div class="emp"><b style="font-weight:700">${esc(diaTxt(diaDe(t.inicio)))} · ${hora(t.inicio)}</b><span class="chip ${ESTADOS[t.estado][1]}">${ESTX[t.estado]}</span></div><small class="sub" style="display:block;font-size:12.5px;margin:-6px 0 6px">${esc(t.servicio)} · ${esc(t.profesional || '')}${t.cobrado ? ' · pagó ' + money(t.cobrado) : ''}</small>`).join('') || '<small class="sub">Sin turnos.</small>'}</div>
      <div class="mact" style="margin-top:14px"><button type="button" class="btn gh rojo" id="cl-del" style="margin-right:auto">Borrar sus datos</button><button type="button" class="btn gh" data-x>Cerrar</button></div>`);
    m.querySelector('[data-x]').onclick = () => m.remove();
    const f = m.querySelector('#f-cl');
    f.onsubmit = async e => { e.preventDefault(); try { await rpc('tur_dueno_cliente_guardar', { p_local: id, p_clave: telv, p_nombre: f.n.value, p_notas: f.no.value }); toast('Guardado ✔'); m.remove(); if (sub === 'clientes') pintar(); } catch (x) { toast(x.message); } };
    const del = m.querySelector('#cl-del');
    del.onclick = async () => { if (!seguro(del, '¿Borrar nombre, celular, notas y paquetes? Tocá de nuevo')) return; try { await rpc('tur_dueno_cliente_borrar', { p_local: id, p_clave: telv }); m.remove(); toast('Datos borrados'); await cargar(); } catch (x) { toast(x.message); } };
  }

  // ===================== Caja =====================
  let cajaDia = null;
  const MTX = { efectivo: '💵 Efectivo', transferencia: '🏦 Transferencia', tarjeta: '💳 Tarjeta', mercadopago: '📱 Mercado Pago', giftcard: '🎁 Gift card', paquete: '📦 Paquete' };
  const TTX = { turno: 'Turno', sena: 'Seña', paquete: 'Venta de paquete', giftcard: 'Venta de gift card', ingreso: 'Ingreso', egreso: 'Gasto' };
  function vCaja() { return `<div id="rx"><div class="empty">Cargando…</div></div>`; }
  async function eCaja() {
    const box = $('#rx');
    let C; try { C = await rpc('tur_dueno_caja', { p_local: id, p_dia: cajaDia || D.hoy }); } catch (e) { return toast(e.message); }
    cajaDia = C.dia;
    let h = `<div class="rnav" style="margin-top:4px"><button class="btn gh sm" data-cm="-1" aria-label="Día anterior">‹</button><b>${esc(diaTxt(C.dia))}${C.dia === C.hoy ? ' · hoy' : ''}</b><button class="btn gh sm" data-cm="1" aria-label="Día siguiente">›</button><span class="sp"></span>${C.dia !== C.hoy ? '<button class="btn gh sm" data-ch>Hoy</button>' : ''}<button class="btn gh sm" data-mv="ingreso">+ Ingreso</button><button class="btn gh sm" data-mv="egreso">− Gasto</button></div>`;
    h += `<div class="kpis"><div class="kpi"><b>${money(C.entro)}</b><span>Entró</span></div><div class="kpi"><b>${money(C.salio)}</b><span>Salió (gastos)</span></div><div class="kpi"><b>${money(C.entro - C.salio)}</b><span>Quedó</span></div></div>`;
    const pm = Object.entries(C.por_medio || {});
    if (pm.length) h += `<div class="rmeds">${pm.map(([k, n]) => `<span class="chip">${MTX[k] || k}: <b>${money(n)}</b></span>`).join('')}</div>`;
    if (C.pendientes) h += `<p class="gnote" style="background:#fff8e6">⏳ ${C.pendientes} ${C.pendientes === 1 ? 'turno de este día sigue' : 'turnos de este día siguen'} sin marcar. Andá a la Agenda y tocá "Vino · Cobrar" o "No vino".</p>`;
    h += `<div class="sec-t">Movimientos</div>` + (C.movs.length ? `<div style="overflow-x:auto"><table class="tbl"><tr><th>Hora</th><th>Qué</th><th>Cómo</th><th style="text-align:right">Monto</th><th></th></tr>${C.movs.map(x => `<tr><td>${hora(x.t)}</td><td><b>${esc(TTX[x.tipo])}</b>${x.cliente ? ' · ' + esc(x.cliente) : ''}<br><small class="sub" style="font-size:12px">${esc(x.detalle)}${x.profesional ? ' · ' + esc(x.profesional) : ''}</small></td><td>${MTX[x.medio] || esc(x.medio)}</td><td style="text-align:right;font-weight:900;${x.tipo === 'egreso' ? 'color:var(--bad)' : ''}">${x.tipo === 'egreso' ? '−' : ''}${money(x.monto)}</td><td>${x.tipo === 'ingreso' || x.tipo === 'egreso' ? `<button class="btn gh sm rojo" data-mx="${x.id}">×</button>` : ''}</td></tr>`).join('')}</table></div>` : '<div class="empty">No hubo movimientos este día.</div>');
    box.innerHTML = h;
    $$('[data-cm]', box).forEach(b => b.onclick = () => { cajaDia = sumar(cajaDia, +b.dataset.cm); eCaja(); });
    const ch = $('[data-ch]', box); if (ch) ch.onclick = () => { cajaDia = null; eCaja(); };
    $$('[data-mx]', box).forEach(b => b.onclick = async () => { if (!seguro(b, '¿Borrar?')) return; try { await rpc('tur_dueno_mov_borrar', { p_local: id, p_id: +b.dataset.mx }); eCaja(); } catch (e) { toast(e.message); } });
    $$('[data-mv]', box).forEach(b => b.onclick = () => {
      const tipo = b.dataset.mv;
      const m = modal(`<h2>${tipo === 'ingreso' ? 'Ingreso' : 'Gasto'}</h2><form id="f-mv" novalidate><label class="fld"><span>Qué es</span><input name="d" maxlength="200" placeholder="${tipo === 'ingreso' ? 'Ej: venta de un esmalte' : 'Ej: compra de algodón'}"></label><div class="two"><label class="fld"><span>Monto</span><input name="m" inputmode="numeric"></label><label class="fld"><span>Cómo</span><select name="me">${['efectivo', 'transferencia', 'tarjeta', 'mercadopago'].map(k => `<option value="${k}">${MTX[k]}</option>`).join('')}</select></label></div><div class="mact"><button type="button" class="btn gh" data-x>Cancelar</button><button class="btn dk">Guardar</button></div></form>`);
      m.querySelector('[data-x]').onclick = () => m.remove();
      const f = m.querySelector('form');
      f.onsubmit = async e => { e.preventDefault(); try { await rpc('tur_dueno_mov', { p_local: id, p: { tipo, monto: +String(f.m.value).replace(/\D/g, '') || 0, medio: f.me.value, detalle: f.d.value } }); m.remove(); toast('Guardado ✔'); eCaja(); } catch (x) { toast(x.message); } };
    });
  }

  // ===================== Reportes =====================
  let rep = 'mes', repDesde = null, repHasta = null;
  function rango() {
    const h = D.hoy, [y, m] = h.split('-').map(Number), pad = n => String(n).padStart(2, '0');
    if (rep === 'mes') return [`${y}-${pad(m)}-01`, h];
    if (rep === 'pasado') { const py = m === 1 ? y - 1 : y, pm = m === 1 ? 12 : m - 1; return [`${py}-${pad(pm)}-01`, sumar(`${y}-${pad(m)}-01`, -1)]; }
    if (rep === '7') return [sumar(h, -6), h];
    return [repDesde || sumar(h, -29), repHasta || h];
  }
  function vReportes() {
    const [a, b] = rango();
    return `<div class="rsub" style="margin-top:4px">${[['mes', 'Este mes'], ['pasado', 'Mes pasado'], ['7', 'Últimos 7 días'], ['otro', 'Elegir fechas']].map(([k, t]) => `<button data-rp="${k}" class="${rep === k ? 'on' : ''}">${t}</button>`).join('')}</div>
      ${rep === 'otro' ? `<div class="rnav"><input type="date" id="rp-a" class="btn gh sm" value="${esc(a)}"><span>al</span><input type="date" id="rp-b" class="btn gh sm" value="${esc(b)}"></div>` : ''}<div id="rx"><div class="empty">Cargando…</div></div>`;
  }
  async function eReportes() {
    $$('[data-rp]', v).forEach(b => b.onclick = () => { rep = b.dataset.rp; pintar(); });
    const ia = $('#rp-a'), ib = $('#rp-b');
    if (ia) ia.onchange = ib.onchange = () => { repDesde = ia.value; repHasta = ib.value; pintar(); };
    const [a, b] = rango(), box = $('#rx');
    let R; try { R = await rpc('tur_dueno_reporte', { p_local: id, p_desde: a, p_hasta: b }); } catch (e) { return toast(e.message); }
    const T = R.turnos, tk = T.atendidos ? Math.round(R.facturado / T.atendidos) : 0, aus = T.atendidos + T.ausentes ? Math.round(T.ausentes * 100 / (T.atendidos + T.ausentes)) : 0;
    let h = `<p class="sub" style="margin:6px 0 10px">${esc(diaTxt(a))} al ${esc(diaTxt(b).toLowerCase())}</p><div class="kpis"><div class="kpi"><b>${money(R.facturado)}</b><span>Cobrado en turnos</span></div><div class="kpi"><b>${T.atendidos}</b><span>Turnos atendidos</span></div><div class="kpi"><b>${money(tk)}</b><span>Promedio por turno</span></div><div class="kpi"><b>${aus}%</b><span>No vinieron (${T.ausentes})</span></div><div class="kpi"><b>${R.clientes.total}</b><span>Clientes (${R.clientes.nuevos} nuevos)</span></div><div class="kpi"><b>${T.web}</b><span>Reservaron por la página</span></div>${R.ventas ? `<div class="kpi"><b>${money(R.ventas)}</b><span>Paquetes, gift cards y otros</span></div>` : ''}${R.gastos ? `<div class="kpi"><b>${money(R.gastos)}</b><span>Gastos</span></div>` : ''}</div>`;
    h += `<div class="sec-t">👥 Por profesional y comisiones</div><div style="overflow-x:auto"><table class="tbl"><tr><th>Quién</th><th>Atendió</th><th>No vinieron</th><th style="text-align:right">Cobrado</th><th style="text-align:right">Comisión</th></tr>${R.profesionales.map(p => `<tr><td><i class="pd" style="background:${esc(FID.colorOk(p.color))}"></i><b>${esc(p.nombre)}</b></td><td>${p.atendidos}</td><td>${p.ausentes}</td><td style="text-align:right">${money(p.facturado)}</td><td style="text-align:right;font-weight:900">${p.comision ? money(p.comision_monto) + ` <small class="sub">(${p.comision}%)</small>` : '<small class="sub">sin comisión</small>'}</td></tr>`).join('')}</table></div><p class="sub" style="font-size:12.5px;margin-top:6px">La comisión se calcula sobre lo cobrado en los turnos de cada uno. El % se cambia en "Equipo y horarios".</p>`;
    if (R.servicios.length) h += `<div class="sec-t">💅 Servicios más hechos</div><div style="overflow-x:auto"><table class="tbl"><tr><th>Servicio</th><th>Veces</th><th style="text-align:right">Cobrado</th></tr>${R.servicios.map(x => `<tr><td>${esc(x.nombre)}</td><td>${x.n}</td><td style="text-align:right">${money(x.plata)}</td></tr>`).join('')}</table></div>`;
    const pm = Object.entries(R.por_medio || {});
    if (pm.length) h += `<div class="sec-t">💵 Cómo pagaron</div><div class="rmeds">${pm.map(([k, n]) => `<span class="chip">${MTX[k] || k}: <b>${money(n)}</b></span>`).join('')}</div>`;
    box.innerHTML = h;
  }

  // ===================== Paquetes y gift cards =====================
  function vPaquetes() { return `<div id="rx"><div class="empty">Cargando…</div></div>`; }
  async function ePaquetes() {
    const box = $('#rx');
    let P; try { P = await rpc('tur_dueno_paquetes', { p_local: id }); } catch (e) { return toast(e.message); }
    const tipos = P.tipos.filter(x => x.activo);
    let h = `<div class="sec-t">📦 Paquetes de sesiones<span class="sp"></span><button class="btn gh sm" id="pq-nuevo">+ Crear paquete</button>${tipos.length ? '<button class="btn dk sm" id="pq-vender">Vender un paquete</button>' : ''}</div>`;
    h += P.tipos.length ? P.tipos.map(x => `<div class="rs ${x.activo ? '' : 'off'}"><div class="rf">📦</div><div class="rb"><b>${esc(x.nombre)}</b>${x.activo ? '' : ' <span class="chip off">No se vende</span>'}<small>${x.sesiones} sesiones de ${esc(x.servicio || '—')} · ${money(x.precio)}${x.vence_dias ? ' · vence a los ' + x.vence_dias + ' días' : ''}</small></div><div class="ra"><button class="btn gh sm" data-pt="${esc(x.id)}">Editar</button></div></div>`).join('') : '<div class="empty">Ej: "5 masajes descontracturantes" a un precio especial. El cliente paga una vez y en cada turno se le descuenta una sesión.</div>';
    if (P.activos.length) h += `<div class="lbl" style="margin:12px 0 6px">CLIENTES CON PAQUETE</div>` + P.activos.map(x => `<div class="rs"><div class="rf av" style="background:var(--c)">${esc((x.cliente || '?')[0].toUpperCase())}</div><div class="rb"><b>${esc(x.cliente)}</b><small>${esc(x.nombre)} · usó ${x.usadas} de ${x.sesiones}${x.vence ? ' · vence ' + esc(diaTxt(x.vence)) : ''}</small></div><div class="ra"><button class="btn gh sm" data-ficha="${esc(x.clave)}">Ver ficha</button></div></div>`).join('');
    h += `<div class="sec-t" style="margin-top:22px">🎁 Gift cards<span class="sp"></span><button class="btn dk sm" id="gc-nueva">Vender gift card</button></div>`;
    h += P.giftcards.length ? P.giftcards.map(g => `<div class="rs ${g.saldo ? '' : 'off'}"><div class="rf">🎁</div><div class="rb"><b>${esc(g.codigo)}</b> <span class="chip ${g.saldo ? 'c-ok' : 'off'}">queda ${money(g.saldo)} de ${money(g.monto)}</span><small>${g.para ? 'Para ' + esc(g.para) : ''}${g.de ? ' · de ' + esc(g.de) : ''}${g.vence ? ' · vence ' + esc(diaTxt(g.vence)) : ''}</small></div><div class="ra"><button class="btn gh sm" data-gcw="${esc(g.codigo)}" data-m="${g.saldo}" data-p="${esc(g.para)}">💬 Compartir</button></div></div>`).join('') : '<div class="empty">Una gift card tiene un código y un saldo. Al cobrar un turno elegís "Gift card", ponés el código y se descuenta solo.</div>';
    box.innerHTML = h;
    $$('[data-ficha]', box).forEach(b => b.onclick = () => ficha(b.dataset.ficha));
    const nn = $('#pq-nuevo'); if (nn) nn.onclick = () => tipoPaquete(null);
    $$('[data-pt]', box).forEach(b => b.onclick = () => tipoPaquete(P.tipos.find(x => x.id === b.dataset.pt)));
    const vd = $('#pq-vender'); if (vd) vd.onclick = () => venderPaquete(tipos);
    $('#gc-nueva').onclick = nuevaGift;
    $$('[data-gcw]', box).forEach(b => b.onclick = () => compartirGift(b.dataset.gcw, +b.dataset.m, b.dataset.p));
  }
  const MED4 = () => ['efectivo', 'transferencia', 'tarjeta', 'mercadopago'].map(k => `<option value="${k}">${MTX[k]}</option>`).join('');
  function tipoPaquete(x) {
    const nu = !x; x = x || { nombre: '', servicio_id: '', sesiones: 5, precio: '', vence_dias: 90, activo: true };
    const m = modal(`<h2>${nu ? 'Crear paquete' : 'Editar paquete'}</h2><form novalidate><label class="fld"><span>Nombre</span><input name="n" maxlength="60" value="${esc(x.nombre)}" placeholder="Ej: 5 masajes"></label>
      <label class="fld"><span>Servicio</span><select name="s">${D.servicios.filter(s => s.activo).map(s => `<option value="${esc(s.id)}" ${s.id === x.servicio_id ? 'selected' : ''}>${esc(s.nombre)} · ${money(s.precio)}</option>`).join('')}</select></label>
      <div class="two"><label class="fld"><span>Sesiones</span><input name="se" inputmode="numeric" value="${x.sesiones}"></label><label class="fld"><span>Precio del paquete</span><input name="p" inputmode="numeric" value="${x.precio}"></label></div>
      <label class="fld"><span>Vence</span><select name="v">${opts([0, 30, 60, 90, 180, 365], x.vence_dias, d => d ? 'A los ' + d + ' días de comprarlo' : 'No vence')}</select></label>
      ${nu ? '' : `<label class="chk2"><input type="checkbox" name="a" ${x.activo ? 'checked' : ''}> Se sigue vendiendo</label>`}
      <div class="mact"><button type="button" class="btn gh" data-x>Cancelar</button><button class="btn dk">Guardar</button></div></form>`);
    m.querySelector('[data-x]').onclick = () => m.remove();
    const f = m.querySelector('form');
    f.onsubmit = async e => { e.preventDefault(); const num = z => +String(z).replace(/\D/g, '') || 0; try { await rpc('tur_dueno_paquete_tipo', { p_local: id, p: { id: nu ? null : x.id, nombre: f.n.value, servicio_id: f.s.value, sesiones: num(f.se.value), precio: num(f.p.value), vence_dias: +f.v.value, activo: nu ? true : f.a.checked } }); m.remove(); toast('Guardado ✔'); ePaquetes(); } catch (y) { toast(y.message); } };
  }
  function venderPaquete(tipos) {
    const m = modal(`<h2>Vender un paquete</h2><form novalidate><label class="fld"><span>Paquete</span><select name="t">${tipos.map(x => `<option value="${esc(x.id)}">${esc(x.nombre)} · ${money(x.precio)}</option>`).join('')}</select></label>
      <div class="two"><label class="fld"><span>Nombre del cliente</span><input name="n" maxlength="40"></label><label class="fld"><span>Celular (con el que saca turno)</span><input name="t2" inputmode="tel" maxlength="20"></label></div>
      <label class="fld"><span>Cómo pagó</span><select name="me">${MED4()}</select></label><div class="mact"><button type="button" class="btn gh" data-x>Cancelar</button><button class="btn dk">Vender</button></div></form>`);
    m.querySelector('[data-x]').onclick = () => m.remove();
    const f = m.querySelector('form');
    f.onsubmit = async e => { e.preventDefault(); try { await rpc('tur_dueno_paquete_vender', { p_local: id, p: { tipo_id: f.t.value, nombre: f.n.value, tel: f.t2.value, medio: f.me.value } }); m.remove(); toast('Paquete vendido ✔'); ePaquetes(); } catch (y) { toast(y.message); } };
  }
  function nuevaGift() {
    const m = modal(`<h2>Vender gift card</h2><form novalidate><div class="two"><label class="fld"><span>Monto</span><input name="mo" inputmode="numeric" placeholder="Ej: 20000"></label><label class="fld"><span>Cómo pagó</span><select name="me">${MED4()}</select></label></div>
      <div class="two"><label class="fld"><span>Para (opcional)</span><input name="pa" maxlength="40"></label><label class="fld"><span>De parte de (opcional)</span><input name="de" maxlength="40"></label></div>
      <label class="fld"><span>Vence</span><select name="v">${opts([0, 90, 180, 365], 180, d => d ? 'A los ' + d + ' días' : 'No vence')}</select></label><div class="mact"><button type="button" class="btn gh" data-x>Cancelar</button><button class="btn dk">Crear</button></div></form>`);
    m.querySelector('[data-x]').onclick = () => m.remove();
    const f = m.querySelector('form');
    f.onsubmit = async e => {
      e.preventDefault(); const mo = +String(f.mo.value).replace(/\D/g, '') || 0;
      try { const r = await rpc('tur_dueno_giftcard', { p_local: id, p: { monto: mo, medio: f.me.value, para: f.pa.value, de: f.de.value, vence_dias: +f.v.value } }); m.remove(); toast('Gift card ' + r.codigo + ' creada ✔'); await ePaquetes(); compartirGift(r.codigo, mo, f.pa.value); } catch (y) { toast(y.message); }
    };
  }
  function compartirGift(cod, monto, para) {
    const txt = `🎁 ${para ? '¡' + para + ', te regalaron' : 'Te regalaron'} una gift card de ${money(monto)} en ${D.local.nombre}!\nCódigo: ${cod}\nSacá tu turno acá: ${linkReservas(D.local.slug)} y mostrá el código cuando vengas.`;
    const m = modal(`<h2>Gift card ${esc(cod)}</h2><div class="gcard" style="--c:${esc(D.local.color)}"><small>${esc(D.local.nombre)}</small><b>${money(monto)}</b><span>${esc(cod)}</span>${para ? `<em>Para ${esc(para)}</em>` : ''}</div><p class="sub" style="margin:12px 0">Mandale este mensaje a quien la regala, o sacale captura a la tarjeta.</p><div class="lnk" style="white-space:pre-line">${esc(txt)}</div>
      <div class="mact"><button type="button" class="btn gh" data-x>Cerrar</button><a class="btn dk" href="https://wa.me/?text=${encodeURIComponent(txt)}" target="_blank" rel="noopener">💬 Mandar por WhatsApp</a></div>`);
    m.querySelector('[data-x]').onclick = () => m.remove();
  }

  // ===================== Seña por Mercado Pago (link por WhatsApp) =====================
  function pedirSena(t) {
    const l = D.local, resta = Math.max(0, t.precio - t.cobrado);
    const sug = l.sena_modo === 'fijo' ? Math.min(l.sena_valor, resta) : l.sena_modo === 'porcentaje' ? Math.round(t.precio * l.sena_valor / 100) : Math.round(t.precio * .3);
    const m = modal(`<h2>Pedir seña · ${esc(t.nombre)}</h2><p class="sub" style="margin:-8px 0 12px;font-size:13.5px">Se arma un link de Mercado Pago: la plata te entra a tu cuenta y queda anotada sola en la caja.</p><form novalidate>
      <label class="fld"><span>Monto</span><input name="m" inputmode="numeric" value="${Math.max(100, sug)}"></label><div class="rmed" style="margin-top:-6px"><label><input type="radio" name="q" value="${Math.max(100, sug)}">Seña</label><label><input type="radio" name="q" value="${resta}">Todo (${money(resta)})</label></div>
      <div class="mact"><button type="button" class="btn gh" data-x>Cancelar</button><button class="btn dk">Armar link</button></div></form>`);
    const f = m.querySelector('form');
    $$('input[name=q]', m).forEach(i => i.onchange = () => { f.m.value = i.value; });
    m.querySelector('[data-x]').onclick = () => m.remove();
    f.onsubmit = async e => {
      e.preventDefault(); const monto = +String(f.m.value).replace(/\D/g, '') || 0; if (monto < 100) return toast('El mínimo es $100');
      const b = f.querySelector('.dk'); b.disabled = true; b.textContent = 'Armando…';
      try {
        const { data } = await FID.sb.auth.getSession();
        const r = await fetch(C.url + '/functions/v1/tur-pago', { method: 'POST', headers: { 'Content-Type': 'application/json', apikey: C.key, Authorization: 'Bearer ' + (data.session && data.session.access_token) }, body: JSON.stringify({ turno: t.id, monto }) });
        const j = await r.json().catch(() => ({})); if (!r.ok || !j.url) throw new Error(j.error || 'No se pudo armar el link');
        const n = waNum(t.tel), msg = `¡Hola ${String(t.nombre).split(' ')[0]}! Para confirmar tu turno del ${diaTxt(diaDe(t.inicio)).toLowerCase()} a las ${hora(t.inicio)} en ${l.nombre}, te paso el link para pagar ${monto >= resta ? 'el turno' : 'la seña'} de ${money(monto)} con Mercado Pago: ${j.url}`;
        m.querySelector('.in').innerHTML = `<h2>Link listo ✔</h2><p class="sub" style="margin-bottom:10px">Cuando pague, aparece solo en la agenda y en la caja.</p><div class="lnk">${esc(j.url)}</div><div class="mact"><button type="button" class="btn gh" data-cp>Copiar link</button>${n ? `<a class="btn dk" href="https://wa.me/${n}?text=${encodeURIComponent(msg)}" target="_blank" rel="noopener">💬 Mandar por WhatsApp</a>` : ''}</div>`;
        m.querySelector('[data-cp]').onclick = () => (navigator.clipboard ? navigator.clipboard.writeText(j.url) : Promise.reject()).then(() => toast('Link copiado'), () => toast(j.url));
      } catch (x) { toast(x.message); b.disabled = false; b.textContent = 'Armar link'; }
    };
  }

  const VISTAS = { agenda: [vAgenda, eAgenda], clientes: [vClientes, eClientes], caja: [vCaja, eCaja], reportes: [vReportes, eReportes], paquetes: [vPaquetes, ePaquetes],
    servicios: [vServicios, eServicios], equipo: [vEquipo, eEquipo], bloqueos: [vBloqueos, eBloqueos], pagina: [vPagina, ePagina] };

  window.FID_RESERVAS = { montar };
})();
