-- Funciones del sistema de panaderías. Todas con search_path vacío y nombres completos.


-- ===== Ayudantes internos (esquema pan, no expuestos) =====
create or replace function pan._limpio(t text, maxlen int) returns text
language sql immutable set search_path = '' as $$
  select left(btrim(regexp_replace(coalesce(t,''), '[[:cntrl:]]+', ' ', 'g')), maxlen)
$$;

create or replace function pan._token(n int default 16) returns text
language sql volatile set search_path = '' as $$
  select encode(extensions.gen_random_bytes(n), 'hex')
$$;

create or replace function pan._hash(t text) returns text
language sql immutable set search_path = '' as $$
  select encode(extensions.digest(t, 'sha256'), 'hex')
$$;

create or replace function pan._es_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists(select 1 from privado.admins where user_id = (select auth.uid()))
$$;

create or replace function pan._es_duena(p_negocio uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select (select auth.uid()) is not null and (
    exists(select 1 from pan.miembros m where m.negocio_id = p_negocio and m.user_id = (select auth.uid()) and m.rol = 'duena')
    or pan._es_admin())
$$;

create or replace function pan._exigir_duena(p_negocio uuid) returns void
language plpgsql stable security definer set search_path = '' as $$
begin
  if not pan._es_duena(p_negocio) then raise exception 'No tenés permiso para esto' using errcode = '42501'; end if;
end $$;

-- Freno de intentos: 8 fallas seguidas = 10 minutos bloqueado
create or replace function pan._bloqueado(p_clave text) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists(select 1 from pan.intentos where clave = p_clave and bloqueado_hasta > now())
$$;

create or replace function pan._falla(p_clave text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  insert into pan.intentos(clave, fallas, ultimo) values (p_clave, 1, now())
  on conflict (clave) do update set
    fallas = case when pan.intentos.ultimo < now() - interval '30 minutes' then 1 else pan.intentos.fallas + 1 end,
    ultimo = now(),
    bloqueado_hasta = case when (case when pan.intentos.ultimo < now() - interval '30 minutes' then 1 else pan.intentos.fallas + 1 end) >= 8
                           then now() + interval '10 minutes' else null end;
end $$;

-- Sesión de mostrador a partir del token
create or replace function pan._sesion(p_token text) returns pan.sucursales
language plpgsql stable security definer set search_path = '' as $$
declare s pan.sucursales;
begin
  select su.* into s from pan.sesiones se join pan.sucursales su on su.id = se.sucursal_id
   where se.token_hash = pan._hash(coalesce(p_token,'')) and se.vence > now();
  if s.id is null then raise exception 'La sesión venció. Volvé a poner la clave.' using errcode = '28000'; end if;
  return s;
end $$;

-- Mesa a partir del código del QR
create or replace function pan._mesa(p_token text) returns pan.mesas
language plpgsql stable security definer set search_path = '' as $$
declare m pan.mesas;
begin
  if coalesce(p_token,'') !~ '^[a-z0-9]{12,40}$' then raise exception 'Mesa no encontrada' using errcode = 'P0002'; end if;
  select * into m from pan.mesas where token = p_token;
  if m.id is null then raise exception 'Mesa no encontrada' using errcode = 'P0002'; end if;
  return m;
end $$;

create or replace function pan._log(p_negocio uuid, p_sucursal uuid, p_quien text, p_tipo text, p_texto text) returns void
language sql security definer set search_path = '' as $$
  insert into pan.registro(negocio_id, sucursal_id, quien, tipo, texto) values (p_negocio, p_sucursal, p_quien, p_tipo, left(p_texto, 300))
$$;

-- Carta visible de una sucursal (para la mesa y el mostrador)
create or replace function pan._carta(p_sucursal uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  with s as (select * from pan.sucursales where id = p_sucursal),
  ag as (select codigo from pan.agotados where sucursal_id = p_sucursal)
  select jsonb_build_object(
    'productos', coalesce((select jsonb_agg(jsonb_build_object('c',p.codigo,'cat',p.categoria,'n',p.nombre,'d',p.descripcion,'p',p.precio,'img',p.img,'foto',p.foto_url,'gf',p.sin_tacc,'op',p.opciones) order by p.orden, p.nombre)
                 from pan.productos p, s where p.negocio_id = s.negocio_id and not p.oculto), '[]'::jsonb),
    'promos', coalesce((select jsonb_agg(jsonb_build_object('c',pr.codigo,'n',pr.nombre,'d',pr.descripcion,'p',pr.precio,'o',pr.precio_antes,'img',pr.img,'comp',pr.componentes,'propia',pr.sucursal_id is not null) order by pr.sucursal_id nulls first, pr.creado)
                 from pan.promos pr, s where pr.negocio_id = s.negocio_id and pr.activa
                   and (pr.sucursal_id is null or pr.sucursal_id = s.id)
                   and not exists(select 1 from pan.promos_ocultas po where po.promo_id = pr.id and po.sucursal_id = s.id)), '[]'::jsonb),
    'agotados', coalesce((select jsonb_agg(codigo) from ag), '[]'::jsonb))
$$;

-- Precio de una línea del pedido calculado con la carta real
create or replace function pan._linea(p_negocio uuid, p_sucursal uuid, p_item jsonb) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_c text; v_q int; v_o jsonb; pr pan.productos; po pan.promos; v_precio int; v_lbl text := ''; g jsonb; i int; v_idx int; v_opt jsonb; k text;
begin
  v_c := p_item->>'c';
  if v_c is null or v_c !~ '^[a-z0-9-]{1,30}$' then raise exception 'Producto inválido'; end if;
  begin v_q := (p_item->>'q')::int; exception when others then raise exception 'Cantidad inválida'; end;
  if v_q is null or v_q < 1 or v_q > 30 then raise exception 'Cantidad inválida'; end if;
  v_o := coalesce(p_item->'o', '[]'::jsonb);
  if jsonb_typeof(v_o) <> 'array' or jsonb_array_length(v_o) > 6 then raise exception 'Opciones inválidas'; end if;
  if exists(select 1 from pan.agotados where sucursal_id = p_sucursal and codigo = v_c) then
    raise exception 'Se agotó un producto de tu pedido' using errcode = 'P0003'; end if;

  select * into pr from pan.productos where negocio_id = p_negocio and codigo = v_c and not oculto;
  if pr.id is not null then
    v_precio := pr.precio;
    for i in 0 .. jsonb_array_length(v_o) - 1 loop
      g := pr.opciones->i;
      if g is null then raise exception 'Opciones inválidas'; end if;
      begin v_idx := (v_o->>i)::int; exception when others then raise exception 'Opciones inválidas'; end;
      v_opt := g->'o'->v_idx;
      if v_idx is null or v_idx < 0 or v_opt is null then raise exception 'Opciones inválidas'; end if;
      v_precio := v_precio + coalesce((v_opt->>1)::int, 0);
      v_lbl := v_lbl || case when v_lbl = '' then '' else ' · ' end || (v_opt->>0);
    end loop;
    return jsonb_build_object('c', pr.codigo, 'n', pr.nombre, 'q', v_q, 'p', v_precio, 'o', v_lbl);
  end if;

  select pp.* into po from pan.promos pp where pp.negocio_id = p_negocio and pp.codigo = v_c and pp.activa
     and (pp.sucursal_id is null or pp.sucursal_id = p_sucursal)
     and not exists(select 1 from pan.promos_ocultas x where x.promo_id = pp.id and x.sucursal_id = p_sucursal);
  if po.id is null then raise exception 'Un producto ya no está en la carta' using errcode = 'P0003'; end if;
  for k in select jsonb_object_keys(po.componentes) loop
    if exists(select 1 from pan.agotados where sucursal_id = p_sucursal and codigo = k)
       or exists(select 1 from pan.productos where negocio_id = p_negocio and codigo = k and oculto) then
      raise exception 'Se agotó un producto de tu pedido' using errcode = 'P0003'; end if;
  end loop;
  return jsonb_build_object('c', po.codigo, 'n', po.nombre, 'q', v_q, 'p', po.precio, 'o', '');
end $$;

-- ===== CLIENTE EN LA MESA (sin cuenta, con el código del QR) =====
create or replace function public.pan_mesa(p_token text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare m pan.mesas; s pan.sucursales; n pan.negocios;
begin
  m := pan._mesa(p_token);
  select * into s from pan.sucursales where id = m.sucursal_id;
  select * into n from pan.negocios where id = s.negocio_id and activo;
  if n.id is null then raise exception 'Mesa no encontrada' using errcode = 'P0002'; end if;
  return jsonb_build_object(
    'negocio', jsonb_build_object('nombre', n.nombre, 'slug', n.slug, 'cfg', n.cfg - 'privado'),
    'sucursal', jsonb_build_object('slug', s.slug, 'nombre', s.nombre, 'info', s.info),
    'mesa', m.numero,
    'carta', pan._carta(s.id),
    'pedidos', coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'items',p.items,'total',p.total,'nota',p.nota,'estado',p.estado,'cancelado',p.cancelado,'motivo',p.motivo,'t',p.creado) order by p.creado)
       from pan.pedidos p where p.mesa_id = m.id and not p.pagado and p.creado > now() - interval '12 hours'), '[]'::jsonb),
    'cuenta', (select jsonb_build_object('id',c.id,'medio',c.medio,'total',c.total) from pan.cuentas c where c.mesa_id = m.id and not c.cobrada order by c.creado desc limit 1));
end $$;

create or replace function public.pan_pedir(p_token text, p_items jsonb, p_nota text default '') returns jsonb
language plpgsql security definer set search_path = '' as $$
declare m pan.mesas; s pan.sucursales; v_items jsonb := '[]'::jsonb; v_l jsonb; v_total int := 0; it jsonb; v_id bigint;
begin
  m := pan._mesa(p_token);
  select * into s from pan.sucursales where id = m.sucursal_id;
  if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items) < 1 or jsonb_array_length(p_items) > 30 then
    raise exception 'El pedido está vacío o es muy grande'; end if;
  if exists(select 1 from pan.cuentas where mesa_id = m.id and not cobrada) then
    raise exception 'Ya pediste la cuenta en esta mesa' using errcode = 'P0004'; end if;
  if (select count(*) from pan.pedidos where mesa_id = m.id and creado > now() - interval '10 minutes') >= 8 then
    raise exception 'Hiciste muchos pedidos seguidos. Esperá un momento.' using errcode = 'P0005'; end if;
  for it in select * from jsonb_array_elements(p_items) loop
    v_l := pan._linea(s.negocio_id, s.id, it);
    v_items := v_items || jsonb_build_array(v_l);
    v_total := v_total + (v_l->>'p')::int * (v_l->>'q')::int;
  end loop;
  insert into pan.pedidos(negocio_id, sucursal_id, mesa_id, items, total, nota)
  values (s.negocio_id, s.id, m.id, v_items, v_total, pan._limpio(p_nota, 200))
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'total', v_total, 'items', v_items);
end $$;

create or replace function public.pan_llamar(p_token text, p_motivo text default '') returns void
language plpgsql security definer set search_path = '' as $$
declare m pan.mesas;
begin
  m := pan._mesa(p_token);
  if exists(select 1 from pan.llamados where mesa_id = m.id and not atendido and creado > now() - interval '2 minutes') then return; end if;
  if (select count(*) from pan.llamados where mesa_id = m.id and creado > now() - interval '10 minutes') >= 6 then
    raise exception 'Ya avisamos a la moza, enseguida viene.' using errcode = 'P0005'; end if;
  insert into pan.llamados(sucursal_id, mesa_id, motivo) values (m.sucursal_id, m.id, pan._limpio(p_motivo, 60));
end $$;

create or replace function public.pan_pedir_cuenta(p_token text, p_medio text, p_propina int default 0) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare m pan.mesas; v_total int; v_id bigint;
begin
  m := pan._mesa(p_token);
  if p_medio not in ('Efectivo','Tarjeta','Mercado Pago','Transferencia') then raise exception 'Medio de pago inválido'; end if;
  if coalesce(p_propina,0) < 0 or coalesce(p_propina,0) > 1000000 then raise exception 'Propina inválida'; end if;
  select coalesce(sum(total),0) into v_total from pan.pedidos where mesa_id = m.id and not pagado and not cancelado and creado > now() - interval '12 hours';
  if v_total = 0 then raise exception 'No hay pedidos para cobrar en esta mesa'; end if;
  select id into v_id from pan.cuentas where mesa_id = m.id and not cobrada;
  if v_id is not null then
    update pan.cuentas set medio = p_medio, total = v_total, propina = coalesce(p_propina,0) where id = v_id;
  else
    insert into pan.cuentas(sucursal_id, mesa_id, medio, total, propina) values (m.sucursal_id, m.id, p_medio, v_total, coalesce(p_propina,0)) returning id into v_id;
  end if;
  return jsonb_build_object('id', v_id, 'total', v_total);
end $$;

-- ===== MOSTRADOR (entra con la clave de su sucursal) =====
create or replace function public.pan_mostrador_entrar(p_negocio text, p_sucursal text, p_pin text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare s pan.sucursales; v_tok text; v_clave text;
begin
  select su.* into s from pan.sucursales su join pan.negocios n on n.id = su.negocio_id
   where n.slug = lower(coalesce(p_negocio,'')) and su.slug = lower(coalesce(p_sucursal,'')) and n.activo;
  v_clave := 'mostrador:' || coalesce(s.id::text, lower(coalesce(p_negocio,'')) || '/' || lower(coalesce(p_sucursal,'')));
  -- Los errores se devuelven (no se lanzan) para que el conteo de fallas quede guardado
  if pan._bloqueado(v_clave) then
    return jsonb_build_object('error', 'Demasiados intentos. Probá de nuevo en unos minutos.');
  end if;
  if s.id is null or s.pin_hash is null or coalesce(p_pin,'') !~ '^[0-9]{4,6}$'
     or s.pin_hash <> extensions.crypt(p_pin, s.pin_hash) then
    perform pan._falla(v_clave);
    return jsonb_build_object('error', 'Clave incorrecta');
  end if;
  delete from pan.intentos where clave = v_clave;
  delete from pan.sesiones where vence < now();
  v_tok := pan._token(24);
  insert into pan.sesiones(token_hash, sucursal_id, vence) values (pan._hash(v_tok), s.id, now() + interval '16 hours');
  return jsonb_build_object('token', v_tok, 'sucursal', s.nombre);
end $$;

create or replace function public.pan_mostrador_salir(p_token text) returns void
language sql security definer set search_path = '' as $$
  delete from pan.sesiones where token_hash = pan._hash(coalesce(p_token,''))
$$;

create or replace function public.pan_mostrador(p_token text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare s pan.sucursales; n pan.negocios;
begin
  s := pan._sesion(p_token);
  select * into n from pan.negocios where id = s.negocio_id;
  return jsonb_build_object(
    'negocio', jsonb_build_object('nombre', n.nombre, 'cfg', n.cfg - 'privado'),
    'sucursal', jsonb_build_object('slug', s.slug, 'nombre', s.nombre, 'perm', s.perm, 'salon', s.salon),
    'carta', pan._carta(s.id),
    'mesas', coalesce((select jsonb_agg(numero order by numero) from pan.mesas where sucursal_id = s.id), '[]'::jsonb),
    'pedidos', coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'mesa',me.numero,'items',p.items,'total',p.total,'nota',p.nota,'estado',p.estado,'cancelado',p.cancelado,'motivo',p.motivo,'pagado',p.pagado,'medio',p.medio,'t',p.creado) order by p.creado)
       from pan.pedidos p join pan.mesas me on me.id = p.mesa_id where p.sucursal_id = s.id and p.creado > now() - interval '18 hours'), '[]'::jsonb),
    'cuentas', coalesce((select jsonb_agg(jsonb_build_object('id',c.id,'mesa',me.numero,'medio',c.medio,'total',c.total,'propina',c.propina,'cobrada',c.cobrada,'t',c.creado) order by c.creado)
       from pan.cuentas c join pan.mesas me on me.id = c.mesa_id where c.sucursal_id = s.id and c.creado > now() - interval '18 hours'), '[]'::jsonb),
    'llamados', coalesce((select jsonb_agg(jsonb_build_object('id',l.id,'mesa',me.numero,'motivo',l.motivo,'t',l.creado) order by l.creado)
       from pan.llamados l join pan.mesas me on me.id = l.mesa_id where l.sucursal_id = s.id and not l.atendido and l.creado > now() - interval '6 hours'), '[]'::jsonb));
end $$;

create or replace function public.pan_pedido_estado(p_token text, p_pedido bigint, p_estado smallint) returns void
language plpgsql security definer set search_path = '' as $$
declare s pan.sucursales;
begin
  s := pan._sesion(p_token);
  if p_estado < 0 or p_estado > 3 then raise exception 'Estado inválido'; end if;
  update pan.pedidos set estado = p_estado, cambiado = now() where id = p_pedido and sucursal_id = s.id and not cancelado;
  if not found then raise exception 'Pedido no encontrado'; end if;
end $$;

create or replace function public.pan_pedido_cancelar(p_token text, p_pedido bigint, p_motivo text) returns void
language plpgsql security definer set search_path = '' as $$
declare s pan.sucursales;
begin
  s := pan._sesion(p_token);
  update pan.pedidos set cancelado = true, motivo = pan._limpio(p_motivo, 120), cambiado = now()
   where id = p_pedido and sucursal_id = s.id and not pagado;
  if not found then raise exception 'Pedido no encontrado'; end if;
  perform pan._log(s.negocio_id, s.id, 'Mostrador ' || s.nombre, 'cancelar', 'Canceló el pedido #' || p_pedido || ': ' || pan._limpio(p_motivo, 120));
end $$;

create or replace function public.pan_cobrar(p_token text, p_mesa smallint, p_medio text) returns void
language plpgsql security definer set search_path = '' as $$
declare s pan.sucursales; v_mesa uuid;
begin
  s := pan._sesion(p_token);
  if p_medio not in ('Efectivo','Tarjeta','Mercado Pago','Transferencia') then raise exception 'Medio de pago inválido'; end if;
  select id into v_mesa from pan.mesas where sucursal_id = s.id and numero = p_mesa;
  if v_mesa is null then raise exception 'Mesa no encontrada'; end if;
  update pan.pedidos set pagado = true, medio = p_medio, estado = 3, cambiado = now() where mesa_id = v_mesa and not pagado and not cancelado;
  update pan.cuentas set cobrada = true, cobrada_at = now(), medio = p_medio where mesa_id = v_mesa and not cobrada;
  update pan.llamados set atendido = true where mesa_id = v_mesa and not atendido;
end $$;

create or replace function public.pan_llamado_ok(p_token text, p_llamado bigint) returns void
language plpgsql security definer set search_path = '' as $$
declare s pan.sucursales;
begin
  s := pan._sesion(p_token);
  update pan.llamados set atendido = true where id = p_llamado and sucursal_id = s.id;
end $$;

create or replace function public.pan_agotado(p_token text, p_codigo text, p_agotado boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare s pan.sucursales;
begin
  s := pan._sesion(p_token);
  if not exists(select 1 from pan.productos where negocio_id = s.negocio_id and codigo = p_codigo) then raise exception 'Producto no encontrado'; end if;
  if p_agotado then insert into pan.agotados(sucursal_id, codigo) values (s.id, p_codigo) on conflict do nothing;
  else delete from pan.agotados where sucursal_id = s.id and codigo = p_codigo; end if;
end $$;

-- ===== DUEÑA (cuenta con email) =====
create or replace function public.pan_reclamar() returns integer
language plpgsql security definer set search_path = '' as $$
declare v_email text; n integer;
begin
  select lower(email) into v_email from auth.users where id = (select auth.uid()) and email_confirmed_at is not null;
  if v_email is null then return 0; end if;
  insert into pan.miembros(negocio_id, user_id, rol)
  select negocio_id, (select auth.uid()), rol from pan.invitaciones where email = v_email on conflict do nothing;
  get diagnostics n = row_count;
  delete from pan.invitaciones where email = v_email;
  return n;
end $$;

create or replace function public.pan_mis_negocios() returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', n.id, 'slug', n.slug, 'nombre', n.nombre) order by n.nombre), '[]'::jsonb)
  from pan.negocios n
  where exists(select 1 from pan.miembros m where m.negocio_id = n.id and m.user_id = (select auth.uid()))
     or pan._es_admin()
$$;

create or replace function public.pan_duena(p_negocio uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare n pan.negocios;
begin
  perform pan._exigir_duena(p_negocio);
  select * into n from pan.negocios where id = p_negocio;
  return jsonb_build_object(
    'negocio', jsonb_build_object('id', n.id, 'slug', n.slug, 'nombre', n.nombre, 'cfg', n.cfg),
    'sucursales', coalesce((select jsonb_agg(jsonb_build_object('id',s.id,'slug',s.slug,'nombre',s.nombre,'info',s.info,'perm',s.perm,'salon',s.salon,'tiene_clave',s.pin_hash is not null,
        'mesas',(select coalesce(jsonb_agg(jsonb_build_object('n',m.numero,'token',m.token) order by m.numero),'[]'::jsonb) from pan.mesas m where m.sucursal_id = s.id),
        'agotados',(select coalesce(jsonb_agg(a.codigo),'[]'::jsonb) from pan.agotados a where a.sucursal_id = s.id)) order by s.orden, s.nombre)
       from pan.sucursales s where s.negocio_id = n.id), '[]'::jsonb),
    'productos', coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'c',p.codigo,'cat',p.categoria,'n',p.nombre,'d',p.descripcion,'p',p.precio,'img',p.img,'foto',p.foto_url,'gf',p.sin_tacc,'oculto',p.oculto,'op',p.opciones,'orden',p.orden) order by p.orden, p.nombre)
       from pan.productos p where p.negocio_id = n.id), '[]'::jsonb),
    'promos', coalesce((select jsonb_agg(jsonb_build_object('id',pr.id,'c',pr.codigo,'n',pr.nombre,'d',pr.descripcion,'p',pr.precio,'o',pr.precio_antes,'img',pr.img,'comp',pr.componentes,'activa',pr.activa,'suc',pr.sucursal_id,'por',pr.creada_por,
        'ocultaEn',(select coalesce(jsonb_agg(po.sucursal_id),'[]'::jsonb) from pan.promos_ocultas po where po.promo_id = pr.id)) order by pr.creado)
       from pan.promos pr where pr.negocio_id = n.id), '[]'::jsonb));
end $$;

create or replace function public.pan_producto_guardar(p_negocio uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_c text; v_precio int; v_op jsonb; g jsonb; o jsonb;
begin
  perform pan._exigir_duena(p_negocio);
  v_c := lower(coalesce(p->>'c',''));
  if v_c !~ '^[a-z0-9-]{1,30}$' then raise exception 'Código de producto inválido'; end if;
  begin v_precio := (p->>'p')::int; exception when others then raise exception 'Precio inválido'; end;
  if v_precio is null or v_precio < 0 or v_precio > 10000000 then raise exception 'Precio inválido'; end if;
  v_op := coalesce(p->'op','[]'::jsonb);
  if jsonb_typeof(v_op) <> 'array' or jsonb_array_length(v_op) > 6 then raise exception 'Opciones inválidas'; end if;
  for g in select * from jsonb_array_elements(v_op) loop
    if jsonb_typeof(g->'t') <> 'string' or jsonb_typeof(g->'o') <> 'array' or jsonb_array_length(g->'o') not between 1 and 8 then raise exception 'Opciones inválidas'; end if;
    for o in select * from jsonb_array_elements(g->'o') loop
      if jsonb_typeof(o) <> 'array' or jsonb_typeof(o->0) <> 'string' or jsonb_typeof(o->1) <> 'number' or (o->>1)::numeric < 0 or (o->>1)::numeric > 1000000 then raise exception 'Opciones inválidas'; end if;
    end loop;
  end loop;
  insert into pan.productos(negocio_id, codigo, categoria, nombre, descripcion, precio, img, foto_url, sin_tacc, oculto, opciones, orden)
  values (p_negocio, v_c, pan._limpio(p->>'cat',40), pan._limpio(p->>'n',60), pan._limpio(p->>'d',140), v_precio,
          coalesce(nullif(p->>'img',''),'cup'), nullif(p->>'foto',''), coalesce((p->>'gf')::boolean,false), coalesce((p->>'oculto')::boolean,false), v_op, coalesce((p->>'orden')::smallint,0))
  on conflict (negocio_id, codigo) do update set categoria = excluded.categoria, nombre = excluded.nombre, descripcion = excluded.descripcion,
     precio = excluded.precio, img = excluded.img, foto_url = excluded.foto_url, sin_tacc = excluded.sin_tacc, oculto = excluded.oculto, opciones = excluded.opciones, orden = excluded.orden
  returning id into v_id;
  perform pan._log(p_negocio, null, 'Dueña', 'carta', 'Guardó ' || pan._limpio(p->>'n',60) || ' a $' || v_precio);
  return v_id;
end $$;

create or replace function public.pan_set_clave(p_sucursal uuid, p_pin text) returns void
language plpgsql security definer set search_path = '' as $$
declare s pan.sucursales;
begin
  select * into s from pan.sucursales where id = p_sucursal;
  if s.id is null then raise exception 'Sucursal no encontrada'; end if;
  perform pan._exigir_duena(s.negocio_id);
  if coalesce(p_pin,'') !~ '^[0-9]{4,6}$' then raise exception 'La clave del mostrador tiene que tener de 4 a 6 números.'; end if;
  if p_pin ~ '^(.)\1+$' or p_pin in ('1234','12345','123456','4321','0123') then raise exception 'Esa clave es muy fácil de adivinar. Elegí otra.'; end if;
  update pan.sucursales set pin_hash = extensions.crypt(p_pin, extensions.gen_salt('bf', 8)) where id = p_sucursal;
  delete from pan.sesiones where sucursal_id = p_sucursal; -- cierra los mostradores abiertos
  perform pan._log(s.negocio_id, s.id, 'Dueña', 'ajustes', 'Cambió la clave del mostrador ' || s.nombre);
end $$;

create or replace function public.pan_set_permisos(p_sucursal uuid, p_make boolean, p_del text) returns void
language plpgsql security definer set search_path = '' as $$
declare s pan.sucursales;
begin
  select * into s from pan.sucursales where id = p_sucursal;
  if s.id is null then raise exception 'Sucursal no encontrada'; end if;
  perform pan._exigir_duena(s.negocio_id);
  if p_del not in ('no','own','all') then raise exception 'Permiso inválido'; end if;
  update pan.sucursales set perm = jsonb_build_object('make', coalesce(p_make,false), 'del', p_del) where id = p_sucursal;
  perform pan._log(s.negocio_id, s.id, 'Dueña', 'permisos', 'Cambió los permisos de ' || s.nombre);
end $$;

-- ===== ALEPHIA (administrador) =====
create or replace function public.pan_crear_negocio(p_nombre text, p_slug text, p_email_duena text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_uid uuid; v_email text;
begin
  if not pan._es_admin() then raise exception 'Solo Alephia puede crear panaderías' using errcode = '42501'; end if;
  insert into pan.negocios(slug, nombre) values (lower(btrim(p_slug)), pan._limpio(p_nombre, 60)) returning id into v_id;
  v_email := lower(btrim(coalesce(p_email_duena,'')));
  if v_email <> '' then
    select id into v_uid from auth.users where lower(email) = v_email and email_confirmed_at is not null;
    if v_uid is not null then insert into pan.miembros(negocio_id, user_id, rol) values (v_id, v_uid, 'duena');
    else insert into pan.invitaciones(email, negocio_id) values (v_email, v_id); end if;
  end if;
  return jsonb_build_object('id', v_id);
end $$;

create or replace function public.pan_crear_sucursal(p_negocio uuid, p_nombre text, p_slug text, p_mesas int) returns uuid
language plpgsql security definer set search_path = '' as $$
declare v_id uuid; i int;
begin
  perform pan._exigir_duena(p_negocio);
  if p_mesas < 1 or p_mesas > 200 then raise exception 'Cantidad de mesas inválida'; end if;
  insert into pan.sucursales(negocio_id, slug, nombre, orden)
  values (p_negocio, lower(btrim(p_slug)), pan._limpio(p_nombre, 40), (select count(*) from pan.sucursales where negocio_id = p_negocio))
  returning id into v_id;
  for i in 1 .. p_mesas loop
    insert into pan.mesas(sucursal_id, numero, token) values (v_id, i, pan._token(8));
  end loop;
  return v_id;
end $$;

-- ===== Permisos de ejecución =====
do $$ declare f record; begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
           where ns.nspname = 'pan' loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
  end loop;
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
           where ns.nspname = 'public' and p.proname like 'pan\_%' loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    if f.proname in ('pan_mesa','pan_pedir','pan_llamar','pan_pedir_cuenta','pan_mostrador_entrar','pan_mostrador_salir','pan_mostrador',
                     'pan_pedido_estado','pan_pedido_cancelar','pan_cobrar','pan_llamado_ok','pan_agotado') then
      execute format('grant execute on function %s to anon, authenticated', f.sig);
    else
      execute format('grant execute on function %s to authenticated', f.sig);
    end if;
  end loop;
end $$;
