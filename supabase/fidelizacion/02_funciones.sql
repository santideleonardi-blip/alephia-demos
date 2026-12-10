-- Funciones del cartel NFC + QR. Todas con search_path vacío y nombres completos.
-- Públicas (cartel y caja): reciben una llave o un token y revisan todo adentro.
-- Dueño y Alephia: usan la cuenta de Supabase Auth.

-- ===== Ayudantes internos (no expuestos) =====
create or replace function fid._limpio(t text, maxlen int) returns text
language sql immutable set search_path = '' as $$
  select left(btrim(regexp_replace(coalesce(t,''), '[[:cntrl:]]+', ' ', 'g')), maxlen)
$$;

create or replace function fid._token(n int default 24) returns text
language sql volatile set search_path = '' as $$
  select encode(extensions.gen_random_bytes(n), 'hex')
$$;

create or replace function fid._hash(t text) returns text
language sql immutable set search_path = '' as $$
  select encode(extensions.digest(coalesce(t,''), 'sha256'), 'hex')
$$;

create or replace function fid._es_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select (select auth.uid()) is not null and exists(select 1 from privado.admins where user_id = (select auth.uid()))
$$;

create or replace function fid._es_dueno(p_local uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select (select auth.uid()) is not null and (
    exists(select 1 from fid.miembros m where m.local_id = p_local and m.user_id = (select auth.uid()))
    or fid._es_admin())
$$;

create or replace function fid._exigir_dueno(p_local uuid) returns void
language plpgsql stable security definer set search_path = '' as $$
begin
  if not fid._es_dueno(p_local) then raise exception 'No tenés permiso para esto' using errcode = '42501'; end if;
end $$;

create or replace function fid._exigir_admin() returns void
language plpgsql stable security definer set search_path = '' as $$
begin
  if not fid._es_admin() then raise exception 'No tenés permiso para esto' using errcode = '42501'; end if;
end $$;

create or replace function fid._bloqueado(p_clave text) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists(select 1 from fid.intentos where clave = p_clave and bloqueado_hasta > now())
$$;

-- 8 fallas seguidas = 10 minutos bloqueado
create or replace function fid._falla(p_clave text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  insert into fid.intentos(clave, fallas, ultimo) values (p_clave, 1, now())
  on conflict (clave) do update set
    fallas = case when fid.intentos.ultimo < now() - interval '30 minutes' then 1 else fid.intentos.fallas + 1 end,
    ultimo = now(),
    bloqueado_hasta = case when (case when fid.intentos.ultimo < now() - interval '30 minutes' then 1 else fid.intentos.fallas + 1 end) >= 8
                           then now() + interval '10 minutes' else null end;
end $$;

-- Local activo por su link (los pausados no existen para el público)
create or replace function fid._local(p_slug text) returns fid.locales
language sql stable security definer set search_path = '' as $$
  select * from fid.locales where slug = lower(coalesce(p_slug,''))
$$;

-- Cliente a partir de la llave de su celu (y que sea de ese local)
create or replace function fid._cliente(p_local uuid, p_disp text) returns fid.clientes
language sql stable security definer set search_path = '' as $$
  select c.* from fid.dispositivos d join fid.clientes c on c.id = d.cliente_id
   where d.token_hash = fid._hash(p_disp) and c.local_id = p_local
$$;

-- Sesión de la caja
create or replace function fid._sesion(p_token text) returns fid.sesiones
language plpgsql stable security definer set search_path = '' as $$
declare s fid.sesiones;
begin
  select * into s from fid.sesiones where token_hash = fid._hash(p_token) and vence > now();
  if s.token_hash is null then raise exception 'La caja se cerró. Entrá de nuevo con tu PIN.' using errcode = '28000'; end if;
  return s;
end $$;

-- Hoy en Córdoba
create or replace function fid._hoy() returns timestamptz
language sql stable set search_path = '' as $$
  select (date_trunc('day', now() at time zone 'America/Argentina/Cordoba')) at time zone 'America/Argentina/Cordoba'
$$;

-- Topes del local. Devuelve el motivo o null si se puede.
create or replace function fid._tope(l fid.locales, p_cliente uuid, p_n int) returns text
language plpgsql stable security definer set search_path = '' as $$
declare v_hoy int; v_ult timestamptz;
begin
  select count(*) into v_hoy from fid.cargas where cliente_id = p_cliente and tipo in ('sello','puntos') and t >= fid._hoy();
  if v_hoy >= l.tope_dia then
    return format('Ya tuvo %s %s hoy (es el tope del local)', l.tope_dia, case when l.tope_dia = 1 then 'carga' else 'cargas' end);
  end if;
  if l.modo = 'sellos' then
    select max(t) into v_ult from fid.cargas where cliente_id = p_cliente and tipo = 'sello';
    if v_ult is not null and v_ult > now() - make_interval(hours => l.tope_horas) then
      return format('Ya sumó un sello hace poco (tope: 1 cada %s h)', l.tope_horas);
    end if;
  elsif p_n > l.tope_max_pts then
    return format('Son más de %s puntos en una carga: es el tope del local', l.tope_max_pts);
  end if;
  return null;
end $$;

-- Lo que el público puede ver del local
create or replace function fid._publico(l fid.locales) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object('slug', l.slug, 'nombre', l.nombre, 'rubro', l.rubro, 'emoji', l.emoji, 'color', l.color,
    'btn', l.btn, 'review', l.review_url, 'modo', l.modo,
    'sellos', jsonb_build_object('meta', l.sellos_meta, 'premio', l.sellos_premio),
    'puntos', jsonb_build_object('tipo', l.puntos_tipo, 'cada', l.puntos_cada, 'servicios', l.servicios, 'premios', l.premios))
$$;

-- La tarjeta del cliente
create or replace function fid._tarjeta(l fid.locales, c fid.clientes) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'nombre', c.nombre, 'sellos', c.sellos, 'puntos', c.puntos, 'visitas', c.visitas,
    'presente', exists(select 1 from fid.presentes p where p.cliente_id = c.id and p.t > now() - interval '5 minutes'),
    'pendiente', (select jsonb_build_object('n', p.n, 'det', p.det, 'empleado', p.empleado, 't', p.t)
                    from fid.pendientes p where p.cliente_id = c.id and p.t > now() - interval '5 minutes'),
    'canje', (select jsonb_build_object('id', k.id, 'premio', k.premio, 'estado', k.estado, 't', coalesce(k.resuelto, k.t))
                from fid.canjes k where k.cliente_id = c.id
                 and (k.estado = 'pendiente' or (k.estado = 'entregado' and k.resuelto > now() - interval '2 minutes'))
               order by k.t desc limit 1))
$$;

-- ===== Cartel (público) =====

-- Se llama una vez cuando el cliente apoya el celu o escanea. Cuenta el toque y lo marca presente.
create or replace function public.fid_cartel(p_slug text, p_disp text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare l fid.locales; c fid.clientes;
begin
  l := fid._local(p_slug);
  if l.id is null then return jsonb_build_object('error', 'No encontramos este cartel'); end if;
  if not l.activo then
    return jsonb_build_object('pausado', true, 'nombre', l.nombre, 'emoji', l.emoji, 'color', l.color);
  end if;
  insert into fid.eventos(local_id, tipo) values (l.id, 'scan');
  if l.destino = 'link' and l.destino_url <> '' then return jsonb_build_object('link', l.destino_url); end if;
  if l.modo <> 'ninguno' and p_disp is not null then
    c := fid._cliente(l.id, p_disp);
    if c.id is not null then
      insert into fid.presentes(cliente_id, local_id, t) values (c.id, l.id, now())
      on conflict (cliente_id) do update set t = now();
    end if;
  end if;
  return jsonb_build_object('local', fid._publico(l), 'tarjeta', case when c.id is null then null else fid._tarjeta(l, c) end);
end $$;

-- Para refrescar la tarjeta mientras la página está abierta (no cuenta toques)
create or replace function public.fid_mi_tarjeta(p_slug text, p_disp text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare l fid.locales; c fid.clientes;
begin
  l := fid._local(p_slug);
  if l.id is null or not l.activo or l.modo = 'ninguno' then return null; end if;
  c := fid._cliente(l.id, p_disp);
  if c.id is null then return null; end if;
  return fid._tarjeta(l, c);
end $$;

create or replace function public.fid_evento(p_slug text, p_tipo text) returns void
language plpgsql security definer set search_path = '' as $$
declare l fid.locales;
begin
  if p_tipo not in ('review','ig','wa','wifi') then return; end if;
  l := fid._local(p_slug);
  if l.id is null or not l.activo then return; end if;
  insert into fid.eventos(local_id, tipo) values (l.id, p_tipo);
end $$;

-- Crear la tarjeta (o sumar este celu a una que ya existe con el mismo número y nombre)
create or replace function public.fid_alta(p_slug text, p_nombre text, p_tel text, p_acepto boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare l fid.locales; c fid.clientes; v_tel text; v_nom text; v_tok text; v_clave text;
begin
  l := fid._local(p_slug);
  if l.id is null or not l.activo or l.modo = 'ninguno' then return jsonb_build_object('error', 'Este local no tiene tarjeta'); end if;
  if p_acepto is not true then return jsonb_build_object('error', 'Tenés que aceptar para crear la tarjeta'); end if;
  v_tel := regexp_replace(coalesce(p_tel,''), '\D', '', 'g');
  v_nom := fid._limpio(p_nombre, 40);
  if v_tel !~ '^[0-9]{8,15}$' then return jsonb_build_object('error', 'Revisá el número de celular'); end if;
  if v_nom = '' then return jsonb_build_object('error', 'Escribí tu nombre'); end if;
  v_clave := 'alta:' || l.id || ':' || v_tel;
  if fid._bloqueado(v_clave) then return jsonb_build_object('error', 'Demasiados intentos. Probá de nuevo en unos minutos.'); end if;
  select * into c from fid.clientes where local_id = l.id and telefono = v_tel;
  if c.id is null then
    insert into fid.clientes(local_id, telefono, nombre, consentimiento_at) values (l.id, v_tel, v_nom, now()) returning * into c;
  elsif lower(split_part(c.nombre, ' ', 1)) <> lower(split_part(v_nom, ' ', 1)) then
    -- Ese número ya tiene tarjeta con otro nombre: no se la mostramos a cualquiera
    perform fid._falla(v_clave);
    return jsonb_build_object('error', 'Ese número ya tiene tarjeta con otro nombre. Escribí tu nombre como la primera vez.');
  end if;
  v_tok := fid._token(24);
  insert into fid.dispositivos(token_hash, cliente_id) values (fid._hash(v_tok), c.id);
  insert into fid.presentes(cliente_id, local_id, t) values (c.id, l.id, now()) on conflict (cliente_id) do update set t = now();
  return jsonb_build_object('disp', v_tok, 'tarjeta', fid._tarjeta(l, c));
end $$;

-- El cliente confirma (o rechaza) lo que le quiere cargar la caja
create or replace function public.fid_confirmar(p_slug text, p_disp text, p_si boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare l fid.locales; c fid.clientes; p fid.pendientes; v_motivo text;
begin
  l := fid._local(p_slug);
  if l.id is null or not l.activo or l.modo = 'ninguno' then return jsonb_build_object('error', 'Este local no tiene tarjeta'); end if;
  c := fid._cliente(l.id, p_disp);
  if c.id is null then return jsonb_build_object('error', 'No encontramos tu tarjeta'); end if;
  delete from fid.pendientes where cliente_id = c.id returning * into p;
  if p.cliente_id is null or p.t < now() - interval '5 minutes' then
    return jsonb_build_object('error', 'Pasaron más de 5 minutos: pedí que te lo carguen de nuevo');
  end if;
  if not p_si then
    insert into fid.cargas(local_id, cliente_id, cliente_nombre, empleado, tipo, n, det) values (l.id, c.id, c.nombre, p.empleado, 'rechazo', 0, p.det);
    return jsonb_build_object('ok', true, 'tarjeta', fid._tarjeta(l, c));
  end if;
  v_motivo := fid._tope(l, c.id, p.n);
  if v_motivo is not null then return jsonb_build_object('error', v_motivo); end if;
  if l.modo = 'sellos' then
    update fid.clientes set sellos = least(l.sellos_meta, sellos + 1), visitas = visitas + 1, ultima = now() where id = c.id returning * into c;
    insert into fid.cargas(local_id, cliente_id, cliente_nombre, empleado, tipo, n, det) values (l.id, c.id, c.nombre, p.empleado, 'sello', 1, p.det);
  else
    update fid.clientes set puntos = puntos + p.n, visitas = visitas + 1, ultima = now() where id = c.id returning * into c;
    insert into fid.cargas(local_id, cliente_id, cliente_nombre, empleado, tipo, n, det) values (l.id, c.id, c.nombre, p.empleado, 'puntos', p.n, p.det);
  end if;
  return jsonb_build_object('ok', true, 'tarjeta', fid._tarjeta(l, c));
end $$;

-- Pedir un premio (p_idx: posición del premio en la lista; con sellos se ignora)
create or replace function public.fid_pedir_canje(p_slug text, p_disp text, p_idx int default 0) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare l fid.locales; c fid.clientes; v_premio text; v_pts int := 0;
begin
  l := fid._local(p_slug);
  if l.id is null or not l.activo or l.modo = 'ninguno' then return jsonb_build_object('error', 'Este local no tiene tarjeta'); end if;
  c := fid._cliente(l.id, p_disp);
  if c.id is null then return jsonb_build_object('error', 'No encontramos tu tarjeta'); end if;
  if l.modo = 'sellos' then
    if c.sellos < l.sellos_meta then return jsonb_build_object('error', 'Todavía no completaste la tarjeta'); end if;
    v_premio := l.sellos_premio;
  else
    if p_idx is null or p_idx < 0 or p_idx >= jsonb_array_length(l.premios) then return jsonb_build_object('error', 'Ese premio no existe'); end if;
    v_premio := l.premios->p_idx->>'txt';
    v_pts := (l.premios->p_idx->>'pts')::int;
    if c.puntos < v_pts then return jsonb_build_object('error', 'Todavía no te alcanzan los puntos'); end if;
  end if;
  update fid.canjes set estado = 'cancelado', resuelto = now() where cliente_id = c.id and estado = 'pendiente';
  insert into fid.canjes(local_id, cliente_id, premio, pts) values (l.id, c.id, v_premio, v_pts);
  insert into fid.presentes(cliente_id, local_id, t) values (c.id, l.id, now()) on conflict (cliente_id) do update set t = now();
  return jsonb_build_object('ok', true, 'tarjeta', fid._tarjeta(l, c));
end $$;

create or replace function public.fid_cancelar_canje(p_slug text, p_disp text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare l fid.locales; c fid.clientes;
begin
  l := fid._local(p_slug);
  c := fid._cliente(l.id, p_disp);
  if c.id is null then return jsonb_build_object('error', 'No encontramos tu tarjeta'); end if;
  update fid.canjes set estado = 'cancelado', resuelto = now() where cliente_id = c.id and estado = 'pendiente';
  return jsonb_build_object('ok', true, 'tarjeta', fid._tarjeta(l, c));
end $$;

-- "Borrar mis datos": se borra la tarjeta y su historial queda sin nombre
create or replace function public.fid_borrar_mis_datos(p_slug text, p_disp text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare l fid.locales; c fid.clientes;
begin
  l := fid._local(p_slug);
  c := fid._cliente(l.id, p_disp);
  if c.id is null then return jsonb_build_object('error', 'No encontramos tu tarjeta'); end if;
  update fid.cargas set cliente_nombre = 'Cliente borrado' where cliente_id = c.id;
  delete from fid.clientes where id = c.id;
  return jsonb_build_object('ok', true);
end $$;

-- ===== Caja (anclada, con PIN de cada empleado) =====

create or replace function public.fid_caja_entrar(p_slug text, p_pin text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare l fid.locales; e fid.empleados; v_clave text; v_tok text;
begin
  l := fid._local(p_slug);
  v_clave := 'caja:' || coalesce(l.id::text, lower(coalesce(p_slug,'')));
  if fid._bloqueado(v_clave) then return jsonb_build_object('error', 'Demasiados intentos. Probá de nuevo en unos minutos.'); end if;
  if l.id is not null and coalesce(p_pin,'') ~ '^[0-9]{4}$' then
    select * into e from fid.empleados where local_id = l.id and pin_hash = extensions.crypt(p_pin, pin_hash) limit 1;
  end if;
  if e.id is null then
    perform fid._falla(v_clave);
    return jsonb_build_object('error', 'PIN incorrecto');
  end if;
  delete from fid.intentos where clave = v_clave;
  delete from fid.sesiones where vence < now();
  v_tok := fid._token(24);
  insert into fid.sesiones(token_hash, local_id, empleado_id, nombre, vence) values (fid._hash(v_tok), l.id, e.id, e.nombre, now() + interval '120 days');
  return jsonb_build_object('token', v_tok, 'empleado', e.nombre);
end $$;

create or replace function public.fid_caja_salir(p_token text) returns void
language sql security definer set search_path = '' as $$
  delete from fid.sesiones where token_hash = fid._hash(coalesce(p_token,''))
$$;

create or replace function public.fid_caja(p_token text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare s fid.sesiones; l fid.locales;
begin
  s := fid._sesion(p_token);
  select * into l from fid.locales where id = s.local_id;
  return jsonb_build_object(
    'empleado', s.nombre,
    'local', fid._publico(l) || jsonb_build_object('activo', l.activo,
             'topes', jsonb_build_object('horas', l.tope_horas, 'maxPts', l.tope_max_pts, 'dia', l.tope_dia)),
    -- Solo nombre e inicial del apellido: la caja no ve celulares
    'presentes', coalesce((select jsonb_agg(jsonb_build_object(
         'id', c.id,
         'nombre', split_part(c.nombre,' ',1) || coalesce(' ' || nullif(left(split_part(c.nombre,' ',2),1),'') || '.', ''),
         'sellos', c.sellos, 'puntos', c.puntos, 'desde', p.t,
         'pendiente', exists(select 1 from fid.pendientes q where q.cliente_id = c.id and q.t > now() - interval '5 minutes'),
         'confirmado', exists(select 1 from fid.cargas g where g.cliente_id = c.id and g.tipo in ('sello','puntos') and g.t > now() - interval '15 seconds'))
       order by p.t desc)
       from fid.presentes p join fid.clientes c on c.id = p.cliente_id
       where p.local_id = l.id and p.t > now() - interval '5 minutes' and l.activo), '[]'::jsonb),
    'canjes', coalesce((select jsonb_agg(jsonb_build_object('id', k.id, 'nombre', split_part(c.nombre,' ',1), 'premio', k.premio) order by k.t)
       from fid.canjes k join fid.clientes c on c.id = k.cliente_id
       where k.local_id = l.id and k.estado = 'pendiente' and l.activo), '[]'::jsonb));
end $$;

-- Cargar: sellos {} · por servicio {"srv":[0,2]} · por monto {"monto":57500}
create or replace function public.fid_caja_cargar(p_token text, p_cliente uuid, p jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare s fid.sesiones; l fid.locales; c fid.clientes; v_n int := 0; v_det text := ''; v_i int; v_monto bigint; v_motivo text; v_nombres text[] := '{}';
begin
  s := fid._sesion(p_token);
  select * into l from fid.locales where id = s.local_id;
  if not l.activo then return jsonb_build_object('error', 'El servicio está pausado'); end if;
  if l.modo = 'ninguno' then return jsonb_build_object('error', 'Este local no tiene sellos ni puntos'); end if;
  select c2.* into c from fid.clientes c2 join fid.presentes pr on pr.cliente_id = c2.id
   where c2.id = p_cliente and c2.local_id = l.id and pr.t > now() - interval '5 minutes';
  if c.id is null then return jsonb_build_object('error', 'El cliente tiene que apoyar el celu en el cartel (vale 5 minutos)'); end if;
  if l.modo = 'sellos' then
    if c.sellos >= l.sellos_meta then return jsonb_build_object('error', 'Ya completó la tarjeta: que pida el premio'); end if;
    v_n := 1; v_det := '+1 sello';
  elsif l.puntos_tipo = 'servicios' then
    if jsonb_typeof(p->'srv') <> 'array' or jsonb_array_length(p->'srv') = 0 or jsonb_array_length(p->'srv') > 10 then
      return jsonb_build_object('error', 'Elegí los servicios');
    end if;
    for v_i in select (x)::int from jsonb_array_elements_text(p->'srv') x loop
      if v_i < 0 or v_i >= jsonb_array_length(l.servicios) then return jsonb_build_object('error', 'Ese servicio no existe'); end if;
      v_n := v_n + (l.servicios->v_i->>'pts')::int;
      v_nombres := v_nombres || (l.servicios->v_i->>'n');
    end loop;
    v_det := array_to_string(v_nombres, ' + ');
  else
    begin v_monto := (p->>'monto')::bigint; exception when others then v_monto := null; end;
    if v_monto is null or v_monto <= 0 or v_monto > 100000000 then return jsonb_build_object('error', 'Escribí el monto de la compra'); end if;
    v_n := (v_monto / l.puntos_cada)::int;
    if v_n < 1 then return jsonb_build_object('error', 'La compra no llega a 1 punto'); end if;
    v_det := 'Compra de $' || v_monto;
  end if;
  v_motivo := fid._tope(l, c.id, v_n);
  if v_motivo is not null then return jsonb_build_object('error', v_motivo); end if;
  insert into fid.pendientes(cliente_id, local_id, empleado, n, det, t) values (c.id, l.id, s.nombre, v_n, left(v_det,200), now())
  on conflict (cliente_id) do update set empleado = excluded.empleado, n = excluded.n, det = excluded.det, t = now();
  return jsonb_build_object('ok', true, 'n', v_n);
end $$;

create or replace function public.fid_caja_cancelar(p_token text, p_cliente uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare s fid.sesiones;
begin
  s := fid._sesion(p_token);
  delete from fid.pendientes where cliente_id = p_cliente and local_id = s.local_id;
end $$;

create or replace function public.fid_caja_canje(p_token text, p_canje uuid, p_entregar boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare s fid.sesiones; l fid.locales; k fid.canjes; c fid.clientes;
begin
  s := fid._sesion(p_token);
  select * into l from fid.locales where id = s.local_id;
  select * into k from fid.canjes where id = p_canje and local_id = s.local_id and estado = 'pendiente' for update;
  if k.id is null then return jsonb_build_object('error', 'Ese pedido ya no está'); end if;
  if not p_entregar then
    update fid.canjes set estado = 'rechazado', resuelto = now() where id = k.id;
    return jsonb_build_object('ok', true);
  end if;
  select * into c from fid.clientes where id = k.cliente_id for update;
  if l.modo = 'sellos' then
    if c.sellos < l.sellos_meta then return jsonb_build_object('error', 'No completó la tarjeta'); end if;
    update fid.clientes set sellos = sellos - l.sellos_meta where id = c.id;
  else
    if c.puntos < k.pts then return jsonb_build_object('error', 'No le alcanzan los puntos'); end if;
    update fid.clientes set puntos = puntos - k.pts where id = c.id;
  end if;
  update fid.canjes set estado = 'entregado', resuelto = now() where id = k.id;
  insert into fid.cargas(local_id, cliente_id, cliente_nombre, empleado, tipo, n, det) values (l.id, c.id, c.nombre, s.nombre, 'canje', k.pts, 'Premio: ' || k.premio);
  return jsonb_build_object('ok', true);
end $$;

-- ===== Dueño =====

create or replace function public.fid_reclamar() returns integer
language plpgsql security definer set search_path = '' as $$
declare v_email text; n integer;
begin
  select lower(email) into v_email from auth.users where id = (select auth.uid()) and email_confirmed_at is not null;
  if v_email is null then return 0; end if;
  insert into fid.miembros(local_id, user_id) select local_id, (select auth.uid()) from fid.invitaciones where email = v_email on conflict do nothing;
  get diagnostics n = row_count;
  delete from fid.invitaciones where email = v_email;
  return n;
end $$;

create or replace function public.fid_mis_locales() returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'slug', l.slug, 'nombre', l.nombre, 'emoji', l.emoji, 'color', l.color) order by l.nombre), '[]'::jsonb)
  from fid.locales l
  where exists(select 1 from fid.miembros m where m.local_id = l.id and m.user_id = (select auth.uid()))
$$;

create or replace function public.fid_dueno(p_local uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare l fid.locales; v_desde timestamptz := now() - interval '30 days';
begin
  perform fid._exigir_dueno(p_local);
  select * into l from fid.locales where id = p_local;
  return jsonb_build_object(
    'local', fid._publico(l) || jsonb_build_object('id', l.id, 'activo', l.activo, 'destino', l.destino,
             'topes', jsonb_build_object('horas', l.tope_horas, 'maxPts', l.tope_max_pts, 'dia', l.tope_dia)),
    'eventos', (select coalesce(jsonb_object_agg(tipo, n), '{}'::jsonb) from (select tipo, count(*) n from fid.eventos where local_id = l.id and t > v_desde group by tipo) x),
    'semana', (select coalesce(jsonb_agg(jsonb_build_object('dia', d::date, 'n',
                 (select count(*) from fid.eventos e where e.local_id = l.id and e.tipo = 'scan'
                   and e.t >= (d at time zone 'America/Argentina/Cordoba') and e.t < ((d + interval '1 day') at time zone 'America/Argentina/Cordoba'))) order by d), '[]'::jsonb)
               from generate_series(date_trunc('day', now() at time zone 'America/Argentina/Cordoba') - interval '6 days',
                                    date_trunc('day', now() at time zone 'America/Argentina/Cordoba'), interval '1 day') d),
    'clientes', (select count(*) from fid.clientes where local_id = l.id),
    'volvieron', (select count(*) from fid.clientes where local_id = l.id and visitas > 1),
    'dados', (select coalesce(sum(n), 0) from fid.cargas where local_id = l.id and tipo in ('sello','puntos') and t > v_desde),
    'premios', (select count(*) from fid.cargas where local_id = l.id and tipo = 'canje' and t > v_desde),
    'empleados', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'nombre', e.nombre) order by e.creado) from fid.empleados e where e.local_id = l.id), '[]'::jsonb),
    'cargas', coalesce((select jsonb_agg(jsonb_build_object('t', g.t, 'cliente', g.cliente_nombre, 'cid', g.cliente_id, 'empleado', g.empleado, 'tipo', g.tipo, 'n', g.n, 'det', g.det) order by g.t desc)
                from (select * from fid.cargas where local_id = l.id and t > v_desde order by t desc limit 300) g), '[]'::jsonb),
    'top', coalesce((select jsonb_agg(jsonb_build_object('nombre', c.nombre, 'visitas', c.visitas, 'sellos', c.sellos, 'puntos', c.puntos, 'ultima', c.ultima) order by c.visitas desc)
                from (select * from fid.clientes where local_id = l.id order by visitas desc limit 10) c), '[]'::jsonb));
end $$;

create or replace function public.fid_dueno_empleado(p_local uuid, p_nombre text, p_pin text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_nom text;
begin
  perform fid._exigir_dueno(p_local);
  v_nom := fid._limpio(p_nombre, 30);
  if v_nom = '' then return jsonb_build_object('error', 'Escribí el nombre'); end if;
  if coalesce(p_pin,'') !~ '^[0-9]{4}$' then return jsonb_build_object('error', 'El PIN son 4 números'); end if;
  if (select count(*) from fid.empleados where local_id = p_local) >= 30 then return jsonb_build_object('error', 'Llegaste al máximo de empleados'); end if;
  if exists(select 1 from fid.empleados where local_id = p_local and pin_hash = extensions.crypt(p_pin, pin_hash)) then
    return jsonb_build_object('error', 'Ese PIN ya lo usa otro empleado');
  end if;
  insert into fid.empleados(local_id, nombre, pin_hash) values (p_local, v_nom, extensions.crypt(p_pin, extensions.gen_salt('bf', 10)));
  return jsonb_build_object('ok', true);
end $$;

-- Quitar empleado: su PIN deja de servir y se cierra su caja al instante (cascade en sesiones)
create or replace function public.fid_dueno_empleado_quitar(p_local uuid, p_empleado uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform fid._exigir_dueno(p_local);
  delete from fid.empleados where id = p_empleado and local_id = p_local;
end $$;

-- El dueño abre la caja él mismo
create or replace function public.fid_dueno_caja(p_local uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_tok text;
begin
  perform fid._exigir_dueno(p_local);
  v_tok := fid._token(24);
  insert into fid.sesiones(token_hash, local_id, empleado_id, nombre, vence) values (fid._hash(v_tok), p_local, null, 'Dueño', now() + interval '120 days');
  return jsonb_build_object('token', v_tok, 'empleado', 'Dueño');
end $$;

-- Lo que el dueño puede cambiar: premios, servicios, valor del punto y topes
create or replace function public.fid_dueno_cfg(p_local uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare l fid.locales; v_srv jsonb := '[]'::jsonb; v_pre jsonb := '[]'::jsonb; x jsonb; v_pts int;
begin
  perform fid._exigir_dueno(p_local);
  select * into l from fid.locales where id = p_local;
  if p ? 'servicios' then
    if jsonb_typeof(p->'servicios') <> 'array' or jsonb_array_length(p->'servicios') > 40 then return jsonb_build_object('error', 'Servicios inválidos'); end if;
    for x in select * from jsonb_array_elements(p->'servicios') loop
      begin v_pts := (x->>'pts')::int; exception when others then v_pts := null; end;
      if fid._limpio(x->>'n', 30) = '' or v_pts is null or v_pts < 1 or v_pts > 100000 then return jsonb_build_object('error', 'Revisá los servicios: cada uno con nombre y puntos'); end if;
      v_srv := v_srv || jsonb_build_array(jsonb_build_object('n', fid._limpio(x->>'n', 30), 'pts', v_pts));
    end loop;
  else v_srv := l.servicios; end if;
  if p ? 'premios' then
    if jsonb_typeof(p->'premios') <> 'array' or jsonb_array_length(p->'premios') > 20 then return jsonb_build_object('error', 'Premios inválidos'); end if;
    for x in select * from jsonb_array_elements(p->'premios') loop
      begin v_pts := (x->>'pts')::int; exception when others then v_pts := null; end;
      if fid._limpio(x->>'txt', 50) = '' or v_pts is null or v_pts < 1 or v_pts > 10000000 then return jsonb_build_object('error', 'Revisá los premios: cada uno con puntos y nombre'); end if;
      v_pre := v_pre || jsonb_build_array(jsonb_build_object('pts', v_pts, 'txt', fid._limpio(x->>'txt', 50)));
    end loop;
    select coalesce(jsonb_agg(e order by (e->>'pts')::int), '[]'::jsonb) into v_pre from jsonb_array_elements(v_pre) e;
  else v_pre := l.premios; end if;
  begin
    update fid.locales set
      sellos_meta  = coalesce((p->>'sellos_meta')::smallint, sellos_meta),
      sellos_premio = coalesce(nullif(fid._limpio(p->>'sellos_premio', 60), ''), sellos_premio),
      puntos_tipo  = coalesce(p->>'puntos_tipo', puntos_tipo),
      puntos_cada  = coalesce((p->>'puntos_cada')::int, puntos_cada),
      servicios = v_srv, premios = v_pre,
      tope_horas   = coalesce((p->>'tope_horas')::smallint, tope_horas),
      tope_max_pts = coalesce((p->>'tope_max_pts')::int, tope_max_pts),
      tope_dia     = coalesce((p->>'tope_dia')::smallint, tope_dia)
    where id = p_local;
  exception when check_violation or invalid_text_representation or numeric_value_out_of_range then
    return jsonb_build_object('error', 'Algún valor no es válido');
  end;
  if (select puntos_tipo = 'servicios' and modo = 'puntos' and jsonb_array_length(servicios) = 0 from fid.locales where id = p_local) then
    raise exception 'Cargá al menos un servicio con sus puntos';
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- ===== Alephia (admin) =====

create or replace function public.fid_admin() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform fid._exigir_admin();
  return coalesce((select jsonb_agg(fid._publico(l) || jsonb_build_object(
      'id', l.id, 'activo', l.activo, 'precio', l.precio, 'vence', l.vence, 'destino', l.destino, 'destino_url', l.destino_url,
      'clientes', (select count(*) from fid.clientes c where c.local_id = l.id),
      'duenos', coalesce((select jsonb_agg(u.email) from fid.miembros m join auth.users u on u.id = m.user_id where m.local_id = l.id), '[]'::jsonb),
      'invitados', coalesce((select jsonb_agg(i.email) from fid.invitaciones i where i.local_id = l.id), '[]'::jsonb))
    order by l.creado) from fid.locales l), '[]'::jsonb);
end $$;

-- Crear o editar un local (lo que contrató, botones, destino, mensualidad, email del dueño)
create or replace function public.fid_admin_guardar(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_btn jsonb; v_slug text; v_email text; b jsonb;
begin
  perform fid._exigir_admin();
  b := coalesce(p->'btn', '{}'::jsonb);
  v_btn := jsonb_build_object(
    'google', jsonb_build_object('on', coalesce((b->'google'->>'on')::boolean, false)),
    'ig',   jsonb_build_object('on', coalesce((b->'ig'->>'on')::boolean, false), 'user', regexp_replace(fid._limpio(b->'ig'->>'user', 30), '[^A-Za-z0-9._]', '', 'g')),
    'wa',   jsonb_build_object('on', coalesce((b->'wa'->>'on')::boolean, false), 'num', regexp_replace(coalesce(b->'wa'->>'num',''), '\D', '', 'g')),
    'wifi', jsonb_build_object('on', coalesce((b->'wifi'->>'on')::boolean, false), 'red', fid._limpio(b->'wifi'->>'red', 32), 'clave', left(coalesce(b->'wifi'->>'clave',''), 63)));
  if (v_btn->'ig'->>'on')::boolean and v_btn->'ig'->>'user' = '' then return jsonb_build_object('error', 'Falta el usuario de Instagram'); end if;
  if (v_btn->'wa'->>'on')::boolean and length(v_btn->'wa'->>'num') < 8 then return jsonb_build_object('error', 'Falta el número de WhatsApp'); end if;
  if (v_btn->'wifi'->>'on')::boolean and v_btn->'wifi'->>'red' = '' then return jsonb_build_object('error', 'Falta el nombre de la red de Wi-Fi'); end if;
  begin
    if p->>'id' is null then
      v_slug := lower(coalesce(p->>'slug',''));
      insert into fid.locales(slug, nombre, rubro, emoji, color, btn, review_url, destino, destino_url, modo, precio, vence, sellos_premio)
      values (v_slug, fid._limpio(p->>'nombre', 60), fid._limpio(p->>'rubro', 40), coalesce(nullif(fid._limpio(p->>'emoji', 8),''), '🏪'), coalesce(p->>'color','#0f9d8a'),
              v_btn, coalesce(p->>'review',''), coalesce(p->>'destino','pagina'), coalesce(p->>'destino_url',''), coalesce(p->>'modo','ninguno'),
              coalesce((p->>'precio')::int, 0), coalesce((p->>'vence')::date, current_date + 30), coalesce(nullif(fid._limpio(p->>'sellos_premio', 60),''), 'Un regalo de la casa'))
      returning id into v_id;
    else
      v_id := (p->>'id')::uuid;
      update fid.locales set nombre = fid._limpio(p->>'nombre', 60), rubro = fid._limpio(p->>'rubro', 40),
        emoji = coalesce(nullif(fid._limpio(p->>'emoji', 8),''), emoji), color = coalesce(p->>'color', color), btn = v_btn,
        review_url = coalesce(p->>'review',''), destino = coalesce(p->>'destino','pagina'), destino_url = coalesce(p->>'destino_url',''),
        modo = coalesce(p->>'modo', modo), precio = coalesce((p->>'precio')::int, precio), vence = coalesce((p->>'vence')::date, vence),
        sellos_premio = coalesce(nullif(fid._limpio(p->>'sellos_premio', 60),''), sellos_premio)
      where id = v_id;
      if not found then return jsonb_build_object('error', 'No existe ese local'); end if;
    end if;
  exception
    when unique_violation then return jsonb_build_object('error', 'Ya hay un local con ese link');
    when check_violation or invalid_text_representation or invalid_datetime_format or numeric_value_out_of_range then
      return jsonb_build_object('error', 'Revisá los datos: link, colores, links de Google o del destino (tienen que empezar con https://)');
  end;
  if (select destino = 'link' and destino_url = '' from fid.locales where id = v_id) then
    raise exception 'Falta el link a donde lleva el cartel';
  end if;
  v_email := lower(btrim(coalesce(p->>'email_dueno','')));
  if v_email <> '' then
    if exists(select 1 from auth.users u where lower(u.email) = v_email and u.email_confirmed_at is not null) then
      insert into fid.miembros(local_id, user_id) select v_id, u.id from auth.users u where lower(u.email) = v_email on conflict do nothing;
    else
      insert into fid.invitaciones(email, local_id) values (v_email, v_id) on conflict do nothing;
    end if;
  end if;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

create or replace function public.fid_admin_activo(p_local uuid, p_activo boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform fid._exigir_admin();
  update fid.locales set activo = p_activo where id = p_local;
end $$;

-- Pagó el mes: corre el próximo pago un mes (desde hoy si estaba vencido) y lo reactiva
create or replace function public.fid_admin_pago(p_local uuid) returns date
language plpgsql security definer set search_path = '' as $$
declare v date;
begin
  perform fid._exigir_admin();
  update fid.locales set vence = (greatest(vence, current_date) + interval '1 month')::date, activo = true where id = p_local returning vence into v;
  return v;
end $$;

create or replace function public.fid_admin_borrar(p_local uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform fid._exigir_admin();
  delete from fid.locales where id = p_local;
end $$;

-- ===== Permisos =====
do $$ declare f record; begin
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where (n.nspname = 'public' and p.proname like 'fid\_%') or n.nspname = 'fid' loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
  end loop;
end $$;

-- Cartel y caja: cualquiera (con su llave o token)
grant execute on function public.fid_cartel(text, text), public.fid_mi_tarjeta(text, text), public.fid_evento(text, text),
  public.fid_alta(text, text, text, boolean), public.fid_confirmar(text, text, boolean), public.fid_pedir_canje(text, text, int),
  public.fid_cancelar_canje(text, text), public.fid_borrar_mis_datos(text, text),
  public.fid_caja_entrar(text, text), public.fid_caja_salir(text), public.fid_caja(text), public.fid_caja_cargar(text, uuid, jsonb),
  public.fid_caja_cancelar(text, uuid), public.fid_caja_canje(text, uuid, boolean)
  to anon, authenticated;

-- Dueño y Alephia: solo con cuenta
grant execute on function public.fid_reclamar(), public.fid_mis_locales(), public.fid_dueno(uuid),
  public.fid_dueno_empleado(uuid, text, text), public.fid_dueno_empleado_quitar(uuid, uuid), public.fid_dueno_caja(uuid),
  public.fid_dueno_cfg(uuid, jsonb),
  public.fid_admin(), public.fid_admin_guardar(jsonb), public.fid_admin_activo(uuid, boolean), public.fid_admin_pago(uuid), public.fid_admin_borrar(uuid)
  to authenticated;
