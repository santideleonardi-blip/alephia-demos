// Caja del local (queda anclada en el celu o la tablet): /caja/<local>
(function () {
  'use strict';
  const { $, $$, esc, money, rpc, toast, setColor, store, cada } = FID;
  const slug = ((location.pathname.match(/\/caja\/([a-z0-9-]{3,40})\/?$/i) || [])[1] || new URLSearchParams(location.search).get('l') || '').toLowerCase();
  const TK = 'fid-caja-' + slug;
  const v = $('#v-caja');
  let D = null, last = '', sel = {}, ocupado = false, stop = null;

  function pin() {
    if (stop) { stop(); stop = null; }
    v.innerHTML = `<div class="login"><div class="av" style="background:var(--ink)">🧾</div><h1>Caja</h1><p>Cada empleado entra con su PIN</p><div class="pinb">${'<i></i>'.repeat(4)}</div><div class="pad">${[1, 2, 3, 4, 5, 6, 7, 8, 9, '', 0, '⌫'].map(k => k === '' ? '<span></span>' : `<button data-k="${k}" aria-label="${k === '⌫' ? 'Borrar' : k}">${k}</button>`).join('')}</div><p class="hint">Una sola vez: después la caja queda abierta en este celu.<br>El PIN te lo da el dueño del local.</p></div>`;
    let p = ''; const dots = $$('.pinb i', v);
    $$('.pad button', v).forEach(b => b.onclick = async () => {
      const k = b.dataset.k; if (k === '⌫') p = p.slice(0, -1); else if (p.length < 4) p += k;
      dots.forEach((d, i) => d.classList.toggle('f', i < p.length));
      if (p.length === 4) {
        try { const r = await rpc('fid_caja_entrar', { p_slug: slug, p_pin: p }); store.set(TK, r.token); toast('Hola, ' + r.empleado); await cargar(); arrancar(); }
        catch (e) { toast(e.message); const pb = $('.pinb', v); pb.classList.add('err'); setTimeout(() => { pb.classList.remove('err'); p = ''; dots.forEach(d => d.classList.remove('f')); }, 400); }
      }
    });
  }

  async function cargar() {
    const tok = store.get(TK);
    if (!tok) return pin();
    try { D = await rpc('fid_caja', { p_token: tok }); }
    catch (e) { if (/se cerró/.test(e.message)) { store.del(TK); toast(e.message); return pin(); } throw e; }
    const k = JSON.stringify(D);
    if (k !== last) { last = k; pintar(); }
  }
  function arrancar() { if (!stop) stop = cada(3000, cargar); }

  const corto = n => String(n || '');
  function pintar() {
    const l = D.local; setColor(v, l.color); document.title = 'Caja · ' + l.nombre;
    const vals = {}; $$('input[data-mon]', v).forEach(i => vals[i.dataset.mon] = i.value);
    const foco = document.activeElement && document.activeElement.dataset ? document.activeElement.dataset.mon : null;
    const s = l.modo === 'sellos';
    let h = `<div class="pnl"><div class="pnl-hd"><div class="av">${esc(l.emoji)}</div><div><h1>Caja</h1><small>${esc(l.nombre)} · Atiende: <b>${esc(D.empleado)}</b></small></div><button class="btn gh sm sp" id="b-salir">Cambiar de empleado</button></div>`;
    if (!l.activo) h += `<div class="paused">⏸ El servicio está pausado. Hablá con el dueño.</div>`;
    if (l.modo === 'ninguno') { v.innerHTML = h + `<div class="empty">Este local no tiene sellos ni puntos: no hay nada para cargar en la caja.</div></div>`; enlazar(); return; }
    if (D.canjes.length) h += `<div class="sec-t">🎁 Quieren canjear <span class="n">${D.canjes.length}</span></div>` + D.canjes.map(x => `<div class="cl canje"><div class="ini">🎁</div><div class="who"><b>${esc(x.nombre)}</b><small>Pide: ${esc(x.premio)}</small></div><div class="do"><button class="btn gh sm" data-kno="${esc(x.id)}">No</button><button class="btn dk sm" data-ksi="${esc(x.id)}">Entregar premio</button></div></div>`).join('');
    h += `<div class="sec-t">📲 En el local ahora <span class="n">${D.presentes.length}</span></div>`;
    h += D.presentes.length ? D.presentes.map(p => {
      const min = Math.max(1, Math.ceil((5 * 60000 - (Date.now() - new Date(p.desde))) / 60000));
      let act;
      if (p.pendiente) act = `<span class="stt">⏳ Esperando que confirme en su celu</span><button class="btn gh sm" data-cxp="${esc(p.id)}">Cancelar</button>`;
      else if (p.confirmado) act = `<span class="stt okk">✔ Confirmado</span>`;
      else if (s) act = `<button class="btn pri sm" data-sello="${esc(p.id)}">+1 sello</button>`;
      else if (l.puntos.tipo === 'servicios') {
        const sl = sel[p.id] || [], tot = sl.reduce((a, i) => a + (l.puntos.servicios[i] ? l.puntos.servicios[i].pts : 0), 0);
        act = `<div class="srv">${l.puntos.servicios.map((x, i) => `<button data-srv="${esc(p.id)}" data-i="${i}" class="${sl.includes(i) ? 'on' : ''}">${esc(x.n)} · ${x.pts}</button>`).join('')}</div><button class="btn pri sm" data-pts="${esc(p.id)}" ${tot ? '' : 'disabled'}>Sumar ${tot || ''} puntos</button>`;
      } else act = `<input data-mon="${esc(p.id)}" inputmode="numeric" placeholder="Monto $" value="${esc(vals[p.id] || '')}" aria-label="Monto de la compra"><button class="btn pri sm" data-pts="${esc(p.id)}">Sumar</button><div class="prev" data-prev="${esc(p.id)}"></div>`;
      return `<div class="cl"><div class="ini">${esc(corto(p.nombre)[0] || '?')}</div><div class="who"><b>${esc(p.nombre)}</b><small>${s ? p.sellos + '/' + l.sellos.meta + ' sellos' : p.puntos + ' puntos'} · queda ${min} min</small></div><div class="do">${act}</div></div>`;
    }).join('') : `<div class="empty">Cuando un cliente apoya el celu en el cartel, aparece acá por 5 minutos.</div>`;
    h += `<p class="gnote">Lo que cargás le llega al cliente a su celu y se suma cuando él lo confirma. Topes del local: ${s ? `1 sello cada ${l.topes.horas} h` : `hasta ${l.topes.maxPts} puntos por carga`} · ${l.topes.dia} ${l.topes.dia === 1 ? 'carga' : 'cargas'} por día por cliente.</p></div>`;
    v.innerHTML = h;
    if (foco) { const i = $(`input[data-mon="${foco}"]`, v); if (i) { i.focus(); i.setSelectionRange(i.value.length, i.value.length); } }
    enlazar();
  }

  async function hacer(fn, args, okMsg) {
    if (ocupado) return; ocupado = true;
    try { await rpc(fn, Object.assign({ p_token: store.get(TK) }, args)); if (okMsg) toast(okMsg); last = ''; await cargar(); }
    catch (e) { toast(e.message); }
    finally { ocupado = false; }
  }

  function enlazar() {
    const l = D.local;
    $('#b-salir').onclick = async () => { try { await rpc('fid_caja_salir', { p_token: store.get(TK) }); } catch (e) {} store.del(TK); last = ''; pin(); };
    $$('[data-sello]', v).forEach(b => b.onclick = () => hacer('fid_caja_cargar', { p_cliente: b.dataset.sello, p: {} }, 'Le llegó al celu para que confirme'));
    $$('[data-srv]', v).forEach(b => b.onclick = () => { const k = b.dataset.srv, i = +b.dataset.i, a = sel[k] || []; sel[k] = a.includes(i) ? a.filter(x => x !== i) : a.concat(i); pintar(); });
    $$('input[data-mon]', v).forEach(i => {
      const pv = () => { const m = +i.value.replace(/\D/g, ''), p = $(`[data-prev="${i.dataset.mon}"]`, v); if (p) p.textContent = m ? `Suma ${Math.floor(m / l.puntos.cada)} puntos` : ''; };
      i.oninput = pv; pv(); i.onkeydown = e => { if (e.key === 'Enter') $(`[data-pts="${i.dataset.mon}"]`, v).click(); };
    });
    $$('[data-pts]', v).forEach(b => b.onclick = () => {
      const id = b.dataset.pts;
      if (l.puntos.tipo === 'servicios') { const sl = sel[id] || []; if (!sl.length) return; delete sel[id]; return hacer('fid_caja_cargar', { p_cliente: id, p: { srv: sl } }, 'Le llegó al celu para que confirme'); }
      const i = $(`input[data-mon="${id}"]`, v), m = +i.value.replace(/\D/g, '');
      if (!m) { i.focus(); return toast('Escribí el monto de la compra'); }
      hacer('fid_caja_cargar', { p_cliente: id, p: { monto: m } }, 'Le llegó al celu para que confirme');
    });
    $$('[data-cxp]', v).forEach(b => b.onclick = () => hacer('fid_caja_cancelar', { p_cliente: b.dataset.cxp }));
    $$('[data-ksi]', v).forEach(b => b.onclick = () => hacer('fid_caja_canje', { p_canje: b.dataset.ksi, p_entregar: true }, 'Premio entregado 🎉'));
    $$('[data-kno]', v).forEach(b => b.onclick = () => hacer('fid_caja_canje', { p_canje: b.dataset.kno, p_entregar: false }));
  }

  if (!slug) { v.innerHTML = '<div class="login"><h1>Falta el local</h1><p>Abrí la caja desde el link que te pasó el dueño.</p></div>'; return; }
  cargar().then(() => { if (store.get(TK)) arrancar(); }).catch(e => toast(e.message));
})();
