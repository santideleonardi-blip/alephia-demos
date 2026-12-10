// Panel de Alephia: todos los locales, qué contrató cada uno y si pagó
(function () {
  'use strict';
  const { $, $$, esc, money, rpc, toast, linkCartel } = FID;
  const A = window.FID_ACCESO;
  const v = $('#v-adm');
  const BTNS = { google: { t: 'Reseña en Google', i: '⭐' }, ig: { t: 'Instagram', i: '📸' }, wa: { t: 'WhatsApp', i: '💬' }, wifi: { t: 'Wi-Fi', i: '📶' } };
  const MODOS = { ninguno: { t: 'Sin puntos', i: '✖️' }, sellos: { t: 'Sellos', i: '🎟️' }, puntos: { t: 'Puntos', i: '💎' } };
  const COLORS = ['#0f9d8a', '#2E6BDB', '#8B5E3C', '#C2185B', '#E2671E', '#6D4AFF', '#1F2937', '#15803D'];
  let L = [], filt = 'todos';

  A.iniciar(async u => {
    try { L = await rpc('fid_admin'); }
    catch (e) { $('#none-mail').textContent = u.email; return A.show('v-none'); }
    A.show('v-adm'); pintar();
  });
  async function recargar() { L = await rpc('fid_admin'); pintar(); }

  const hoy = () => { const d = new Date(); d.setHours(0, 0, 0, 0); return d; };
  const parseD = s => { const [y, m, d] = s.split('-').map(Number); return new Date(y, m - 1, d); };
  const fmtD = s => parseD(s).toLocaleDateString('es-AR', { day: 'numeric', month: 'short' });
  function vencInfo(l) {
    const dd = Math.round((parseD(l.vence) - hoy()) / 864e5);
    if (dd < 0) return { c: 'late', t: 'Vencido hace ' + (-dd) + (dd === -1 ? ' día' : ' días'), late: true };
    if (dd === 0) return { c: 'soon', t: 'Vence hoy' };
    if (dd <= 5) return { c: 'soon', t: 'Vence en ' + dd + (dd === 1 ? ' día' : ' días') };
    return { c: 'ok', t: 'Al día' };
  }
  const btnsOn = l => Object.keys(BTNS).filter(k => l.btn && l.btn[k] && l.btn[k].on);

  function pintar() {
    const act = L.filter(l => l.activo), venc = L.filter(l => vencInfo(l).late);
    const n = k => k === 'todos' ? L.length : k === 'pausados' ? L.length - act.length : k === 'vencidos' ? venc.length : L.filter(l => l.modo === k).length;
    const show = L.filter(l => filt === 'todos' || (filt === 'pausados' ? !l.activo : filt === 'vencidos' ? vencInfo(l).late : l.modo === filt));
    v.innerHTML = `<div class="pnl"><div class="adm-hd"><div class="logo"><span>aleph<b>ia</b></span></div><small>Carteles NFC + QR · mis clientes</small><div class="sp"><button class="abtn amb" id="b-new">+ Nuevo cliente</button><button class="abtn" id="b-out">Salir</button></div></div>
     <div class="akpis"><div class="akpi"><b>${act.length}</b><span>Activos</span></div><div class="akpi"><b>${L.length - act.length}</b><span>Pausados</span></div><div class="akpi"><b>${money(act.reduce((a, l) => a + (+l.precio || 0), 0))}</b><span>Por mes (activos)</span></div><div class="akpi ${venc.length ? 'warn' : ''}"><b>${venc.length}</b><span>Con el pago vencido</span></div></div>
     <div class="filt">${[['todos', 'Todos'], ['puntos', '💎 Puntos'], ['sellos', '🎟️ Sellos'], ['ninguno', 'Sin puntos'], ['vencidos', 'Pago vencido'], ['pausados', 'Pausados']].map(([k, t]) => `<button data-f="${k}" class="${filt === k ? 'on' : ''}">${t}<em>${n(k)}</em></button>`).join('')}</div>
     <div>${show.map(l => { const vi = vencInfo(l); return `<div class="arow ${l.activo ? '' : 'off'}">
       <div class="nm"><div class="av ${FID.img(l.logo) ? 'conlogo' : ''}" style="background:${esc(FID.colorOk(l.color))}">${FID.img(l.logo) ? `<img src="${esc(FID.img(l.logo))}" alt="">` : esc(l.emoji)}</div><div><b>${esc(l.nombre)}</b><small>${[l.rubro ? esc(l.rubro) : '', l.modo !== 'ninguno' ? l.clientes + ' con tarjeta' : '', l.duenos.length ? esc(l.duenos.join(', ')) : l.invitados.length ? 'Invitado: ' + esc(l.invitados.join(', ')) : 'Sin dueño'].filter(Boolean).join(' · ')}</small></div></div>
       <div class="combo">${btnsOn(l).map(k => `<span title="${BTNS[k].t}">${BTNS[k].i}</span>`).join('')}<span class="chip ${l.modo === 'ninguno' ? 'off' : l.modo}">${MODOS[l.modo].i} ${MODOS[l.modo].t}</span>${l.destino === 'link' ? '<span class="chip off" title="El cartel lleva a otro link">↪️ Link</span>' : ''}</div>
       <div class="pay"><b>${money(l.precio)}/mes</b><small class="${vi.c}">${vi.t}</small><small style="color:#8c8a9b;display:block">Próximo pago: ${fmtD(l.vence)}</small></div>
       <button class="sw ${l.activo ? 'on' : ''}" data-sw="${esc(l.id)}"><span class="t"></span>${l.activo ? 'Activo' : 'Pausado'}</button>
       <div class="ac"><button class="pg" data-pay="${esc(l.id)}">💵 Pagó el mes</button><button data-qr="${esc(l.id)}">QR / NFC</button><button data-ed="${esc(l.id)}">Editar</button><a href="${esc(linkCartel(l.slug))}" target="_blank" rel="noopener">Ver</a></div>
     </div>`; }).join('') || `<div class="empty" style="border-color:#33354d">${L.length ? 'No hay clientes con este filtro.' : 'Todavía no tenés clientes. Tocá “+ Nuevo cliente” para cargar el primero.'}</div>`}</div>
     <p class="note">Pausar un cliente apaga su cartel: quien apoye el celu ve “¡Gracias por pasar!”, y la caja y el dueño ven el aviso. Los sellos y puntos de sus clientes quedan guardados para cuando lo reactives.</p></div>`;
    $$('[data-f]', v).forEach(b => b.onclick = () => { filt = b.dataset.f; pintar(); });
    $('#b-out').onclick = () => A.salir();
    $('#b-new').onclick = () => editar(null);
    const byId = id => L.find(x => x.id === id);
    $$('[data-ed]', v).forEach(b => b.onclick = () => editar(byId(b.dataset.ed)));
    $$('[data-qr]', v).forEach(b => b.onclick = () => qr(byId(b.dataset.qr)));
    $$('[data-sw]', v).forEach(b => b.onclick = async () => { const l = byId(b.dataset.sw); try { await rpc('fid_admin_activo', { p_local: l.id, p_activo: !l.activo }); toast(l.nombre + (l.activo ? ' pausado' : ' activado ✔')); await recargar(); } catch (e) { toast(e.message); } });
    $$('[data-pay]', v).forEach(b => b.onclick = async () => { const l = byId(b.dataset.pay); try { const d = await rpc('fid_admin_pago', { p_local: l.id }); toast('Pago registrado · próximo: ' + fmtD(d) + (l.activo ? '' : ' · reactivado')); await recargar(); } catch (e) { toast(e.message); } });
  }

  function modal(html) { const m = document.createElement('div'); m.className = 'modal'; m.innerHTML = `<div class="in">${html}</div>`; m.onclick = e => { if (e.target === m) m.remove(); }; document.body.appendChild(m); return m; }
  const slugDe = s => s.toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '').slice(0, 40);

  function editar(l) {
    const nu = !l; const d = new Date(); d.setDate(d.getDate() + 30);
    l = l || { nombre: '', rubro: '', emoji: '🏪', color: COLORS[0], modo: 'ninguno', btn: { google: { on: true }, ig: { on: false, user: '' }, wa: { on: false, num: '' }, wifi: { on: false, red: '', clave: '' } }, review: '', destino: 'pagina', destino_url: '', precio: 0, vence: d.toISOString().slice(0, 10), sellos: { premio: '' }, duenos: [], invitados: [] };
    let col = l.color; const B = l.btn;
    const m = modal(`<h2>${nu ? 'Nuevo cliente' : 'Editar ' + esc(l.nombre)}</h2><form id="f-ed" novalidate>
      <div class="two"><label class="fld"><span>Negocio</span><input name="nombre" maxlength="60" value="${esc(l.nombre)}"></label><label class="fld"><span>Rubro</span><input name="rubro" maxlength="40" value="${esc(l.rubro)}" placeholder="Ej: Barbería"></label></div>
      ${nu ? `<label class="fld"><span>Link del cartel (no se puede cambiar después)</span><input name="slug" maxlength="40" placeholder="ej: barberia-navaja"><small class="sub" id="slug-prev" style="font-size:12px"></small></label>` : `<p class="sub" style="margin:-4px 0 12px">Link: ${esc(linkCartel(l.slug))}</p>`}
      <span class="lbl">Botones del cartel</span>
      <div style="margin:4px 0 12px">
       <div class="tog"><label><input type="checkbox" name="b_google" ${B.google.on ? 'checked' : ''}>⭐ Reseña en Google</label><div class="tf" ${B.google.on ? '' : 'hidden'}><input name="review" type="url" value="${esc(l.review)}" placeholder="Link de reseñas: https://g.page/r/…/review"></div></div>
       <div class="tog"><label><input type="checkbox" name="b_ig" ${B.ig.on ? 'checked' : ''}>📸 Instagram</label><div class="tf" ${B.ig.on ? '' : 'hidden'}><input name="ig_user" maxlength="30" value="${esc(B.ig.user)}" placeholder="usuario (sin @)"></div></div>
       <div class="tog"><label><input type="checkbox" name="b_wa" ${B.wa.on ? 'checked' : ''}>💬 WhatsApp</label><div class="tf" ${B.wa.on ? '' : 'hidden'}><input name="wa_num" inputmode="tel" maxlength="20" value="${esc(B.wa.num)}" placeholder="Número, ej: 351 555 1234"></div></div>
       <div class="tog"><label><input type="checkbox" name="b_wifi" ${B.wifi.on ? 'checked' : ''}>📶 Wi-Fi</label><div class="tf" ${B.wifi.on ? '' : 'hidden'}><input name="wf_red" maxlength="32" value="${esc(B.wifi.red)}" placeholder="Nombre de la red"><input name="wf_clave" maxlength="63" value="${esc(B.wifi.clave)}" placeholder="Clave"></div></div>
      </div>
      <span class="lbl">Puntos</span>
      <div class="modes" style="margin-top:6px">${Object.entries(MODOS).map(([k, x]) => `<label><input type="radio" name="modo" value="${k}" ${l.modo === k ? 'checked' : ''}><i>${x.i}</i>${k === 'puntos' ? 'Puntos' : x.t}</label>`).join('')}</div>
      <label class="fld" id="fs-premio" ${l.modo === 'sellos' ? '' : 'hidden'}><span>Premio de la tarjeta (el dueño lo puede cambiar)</span><input name="premio" maxlength="60" value="${esc(l.sellos.premio)}" placeholder="Ej: Un café gratis"></label>
      <p class="sub" id="fs-pts" style="margin:-4px 0 12px;font-size:13px" ${l.modo === 'puntos' ? '' : 'hidden'}>Los servicios, premios y topes los carga el dueño desde su panel.</p>
      <label class="fld"><span>¿A dónde lleva el cartel?</span><select name="destino"><option value="pagina" ${l.destino !== 'link' ? 'selected' : ''}>A la página del local (los botones de arriba)</option><option value="link" ${l.destino === 'link' ? 'selected' : ''}>Directo a otro link</option></select></label>
      <label class="fld" id="fs-dest" ${l.destino === 'link' ? '' : 'hidden'}><span>Link (se cambia cuando quieras, sin tocar el cartel)</span><input name="destino_url" type="url" value="${esc(l.destino_url)}" placeholder="https://…"></label>
      <div class="two"><label class="fld"><span>Mensualidad ($)</span><input name="precio" inputmode="numeric" value="${l.precio || ''}"></label><label class="fld"><span>Próximo pago</span><input name="vence" type="date" value="${esc(l.vence)}"></label></div>
      <label class="fld"><span>Email del dueño ${l.duenos.length ? '(ya unido: ' + esc(l.duenos.join(', ')) + ')' : l.invitados.length ? '(invitado: ' + esc(l.invitados.join(', ')) + ')' : ''}</span><input name="email" type="email" placeholder="Con ese email crea su cuenta en el panel del dueño"></label>
      ${nu ? '<p class="sub" style="font-size:13px;margin:-2px 0 12px">El logo y la foto de portada se suben después de crear el cliente (o los sube el dueño).</p>' : '<span class="lbl">Logo y foto de portada</span><div class="cfg" id="ed-imgs" style="padding:12px;margin:6px 0 12px;border:1.5px solid var(--line)"></div>'}
      <div class="two"><label class="fld"><span>Ícono</span><input name="emoji" maxlength="4" value="${esc(l.emoji)}"></label><div><span class="lbl" style="display:block;margin-bottom:5px">Color</span><div class="cols">${COLORS.map(c => `<button type="button" data-c="${c}" style="background:${c}" class="${c === col ? 'on' : ''}" aria-label="Color ${c}"></button>`).join('')}</div></div></div>
      <div class="mact">${nu ? '' : '<button type="button" class="btn gh" id="b-del" style="margin-right:auto;color:var(--bad)">Eliminar</button>'}<button type="button" class="btn gh" id="b-cn">Cancelar</button><button class="btn dk" id="b-ok">${nu ? 'Crear' : 'Guardar'}</button></div></form>`);
    const f = $('#f-ed', m);
    if (!nu) FID.editorImagenes($('#ed-imgs', m), l, () => { recargar().catch(() => {}); });
    $$('.tog input[type=checkbox]', f).forEach(c => c.onchange = () => { c.closest('.tog').querySelector('.tf').hidden = !c.checked; });
    f.destino.onchange = () => $('#fs-dest', f).hidden = f.destino.value !== 'link';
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
      if (!['google', 'ig', 'wa', 'wifi'].some(on) && f.modo.value === 'ninguno' && f.destino.value !== 'link') return toast('Elegí al menos un botón o los puntos');
      if (on('google') && !/^https:\/\//.test(f.review.value.trim())) return toast('Pegá el link de reseñas de Google (empieza con https://)');
      if (f.destino.value === 'link' && !/^https:\/\//.test(f.destino_url.value.trim())) return toast('El link tiene que empezar con https://');
      const p = {
        nombre: f.nombre.value.trim(), rubro: f.rubro.value.trim(), emoji: f.emoji.value.trim(), color: col, modo: f.modo.value,
        btn: { google: { on: on('google') }, ig: { on: on('ig'), user: f.ig_user.value.trim().replace(/^@/, '') }, wa: { on: on('wa'), num: f.wa_num.value }, wifi: { on: on('wifi'), red: f.wf_red.value.trim(), clave: f.wf_clave.value } },
        review: on('google') ? f.review.value.trim() : '', destino: f.destino.value, destino_url: f.destino.value === 'link' ? f.destino_url.value.trim() : '',
        precio: +f.precio.value.replace(/\D/g, '') || 0, vence: f.vence.value || null, sellos_premio: f.premio.value.trim(), email_dueno: f.email.value.trim()
      };
      if (nu) { p.slug = slugDe(f.slug.value || f.nombre.value); if (p.slug.length < 3) return toast('El link del cartel es muy corto'); } else p.id = l.id;
      const b = $('#b-ok', m); b.disabled = true;
      try { await rpc('fid_admin_guardar', { p }); m.remove(); toast(nu ? 'Cliente creado ✔' : 'Guardado ✔'); await recargar(); if (nu) qr(L.find(x => x.slug === p.slug)); }
      catch (x) { toast(x.message); b.disabled = false; }
    };
  }

  function qr(l) {
    if (!l) return;
    const url = linkCartel(l.slug), caja = FID.C.sitio + '/caja/' + l.slug;
    let svg = ''; try { const q = qrcode(0, 'M'); q.addData(url); q.make(); svg = q.createSvgTag({ cellSize: 4, margin: 0, scalable: true }); } catch (e) { svg = '<p>No se pudo generar el QR</p>'; }
    const m = modal(`<h2>QR y NFC · ${esc(l.nombre)}</h2><div class="qrw"><div class="q">${svg}</div><div style="flex:1;min-width:200px"><p style="font-weight:800">Este link va grabado en el sticker NFC y en el QR del cartel:</p><div class="lnk">${esc(url)}</div><div style="display:flex;gap:8px;flex-wrap:wrap"><button class="btn dk sm" id="b-cp">Copiar link</button><button class="btn gh sm" id="b-dl">Descargar QR</button></div>${l.modo !== 'ninguno' ? `<p class="sub" style="margin-top:12px;font-size:13px">Caja del local (para los empleados): <b>${esc(caja.replace(/^https:\/\//, ''))}</b></p>` : ''}</div></div>
      <div class="gnote" style="background:#f6f3ee;margin-top:14px"><b>Grabar el NFC (NFC Tools):</b><br>1. Escribir → Añadir un registro → URL → pegá el link → Escribir y apoyá el sticker.<br>2. Otros → Establecer contraseña → poné tu clave de Alephia y apoyá de nuevo. Así nadie más lo puede reprogramar.<br>Si después cambiás a dónde lleva el cartel, se cambia desde este panel: el sticker no se toca.</div><div class="mact"><button class="btn gh" id="b-cn">Cerrar</button></div>`);
    $('#b-cn', m).onclick = () => m.remove();
    $('#b-cp', m).onclick = () => { (navigator.clipboard ? navigator.clipboard.writeText(url) : Promise.reject()).then(() => toast('Link copiado'), () => toast('Copialo a mano: ' + url)); };
    $('#b-dl', m).onclick = () => { const s = $('.q svg', m); if (!s) return; const b = new Blob([s.outerHTML], { type: 'image/svg+xml' }); const a = document.createElement('a'); a.href = URL.createObjectURL(b); a.download = 'qr-' + l.slug + '.svg'; a.click(); setTimeout(() => URL.revokeObjectURL(a.href), 1000); };
  }
})();
