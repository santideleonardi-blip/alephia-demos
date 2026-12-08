-- Club de puntos por compra (reemplaza los sellos por visita)
-- La dueña arma escalones ("desde $30.000 → 100 puntos") y premios con su precio en puntos.
-- Avisos tildables por separado: "te extrañamos", cumpleaños y promos (todos apagados por defecto).

-- ---------- Tablas ----------
alter table pan.club rename column sellos to puntos;
alter table pan.club rename column optin_whatsapp to optin_promos;
alter table pan.club
  add column secreto_hash text unique,
  add column optin_promos_at timestamptz,
  add column optin_vuelta boolean not null default false,
  add column optin_vuelta_at timestamptz,
  add column optin_cumple boolean not null default false,
  add column optin_cumple_at timestamptz,
  add column avisado_vuelta timestamptz,
  add column avisado_cumple timestamptz,
  add constraint club_puntos_ok check (puntos >= 0);

create table pan.premios (
  id uuid primary key default gen_random_uuid(),
  negocio_id uuid not null references pan.negocios(id) on delete cascade,
  nombre text not null check (length(nombre) between 2 and 60),
  puntos integer not null check (puntos between 1 and 100000),
  activo boolean not null default true,
  orden smallint not null default 0,
  creado timestamptz not null default now()
);
create index on pan.premios(negocio_id);

create table pan.club_mov (
  id bigint generated always as identity primary key,
  club_id uuid not null references pan.club(id) on delete cascade,
  negocio_id uuid not null references pan.negocios(id) on delete cascade,
  sucursal_id uuid references pan.sucursales(id) on delete set null,
  tipo text not null check (tipo in ('suma','canje','vence','ajuste')),
  puntos integer not null,
  compra integer,
  detalle text check (length(detalle) <= 80),
  creado timestamptz not null default now()
);
create index on pan.club_mov(club_id, creado desc);

alter table pan.mesas add column club_id uuid references pan.club(id) on delete set null;

alter table pan.premios enable row level security;
alter table pan.club_mov enable row level security;
revoke all on pan.premios, pan.club_mov from anon, authenticated, public;

-- ---------- Ayudantes ----------
create or replace function pan._club_cfg(p_negocio uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(cfg->'club', '{}'::jsonb) from pan.negocios where id = p_negocio
$$;

create or replace function pan._club_activo(p_negocio uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((pan._club_cfg(p_negocio)->>'activo')::boolean, false)
$$;

-- Puntos que da una compra: el escalón más alto al que llega
create or replace function pan._club_puntos(p_negocio uuid, p_total integer) returns integer
language sql stable security definer set search_path = '' as $$
  select coalesce(max((e->>'puntos')::int) filter (where (e->>'desde')::int <= p_total), 0)
  from jsonb_array_elements(coalesce(pan._club_cfg(p_negocio)->'escalones', '[]'::jsonb)) e
$$;

-- Vence los puntos si pasaron los meses configurados sin visitas
create or replace function pan._club_vencer(p_club uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare c pan.club; v_meses int;
begin
  select * into c from pan.club where id = p_club for update;
  if c.id is null or c.puntos = 0 then return; end if;
  v_meses := coalesce((pan._club_cfg(c.negocio_id)->>'vence_meses')::int, 0);
  if v_meses > 0 and c.ultima < now() - make_interval(months => v_meses) then
    insert into pan.club_mov(club_id, negocio_id, tipo, puntos, detalle)
      values (c.id, c.negocio_id, 'vence', -c.puntos, 'Vencieron por ' || v_meses || ' meses sin visitas');
    update pan.club set puntos = 0 where id = c.id;
  end if;
end $$;

-- Busca la tarjeta del cliente por su clave secreta, dentro del negocio de esa mesa
create or replace function pan._club_mio(p_negocio uuid, p_secreto text) returns pan.club
language plpgsql stable security definer set search_path = '' as $$
declare c pan.club;
begin
  if coalesce(p_secreto,'') !~ '^[a-f0-9]{32}$' then raise exception 'Tarjeta no encontrada' using errcode = 'PN006'; end if;
  select * into c from pan.club where negocio_id = p_negocio and secreto_hash = pan._hash(p_secreto);
  if c.id is null then raise exception 'Tarjeta no encontrada' using errcode = 'PN006'; end if;
  return c;
end $$;

-- Normaliza un celular argentino a 549 + 10 dígitos (formato de wa.me)
create or replace function pan._celu(p text) returns text
language plpgsql immutable set search_path = '' as $$
declare d text := regexp_replace(coalesce(p,''), '[^0-9]', '', 'g');
begin
  d := regexp_replace(d, '^0+', '');
  if d ~ '^549[0-9]{10}$' then return d; end if;
  if d ~ '^54[0-9]{10}$' then return '549' || substr(d, 3); end if;
  if d ~ '^[0-9]{10}$' then return '549' || d; end if;
  return null;
end $$;

create or replace function pan._mesa_abierta(m pan.mesas) returns boolean
language sql stable set search_path = '' as $$
  select m.abierta_at is not null and m.abierta_at > now() - interval '14 hours'
$$;

-- Lo que ve el cliente de su tarjeta
create or replace function pan._club_vista(p_club uuid, p_mesa uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'nombre', c.nombre, 'puntos', c.puntos, 'cumple', c.cumple,
    'celu', '•••• ' || right(c.telefono, 4),
    'avisos', jsonb_build_object('vuelta', c.optin_vuelta, 'cumple', c.optin_cumple, 'promos', c.optin_promos),
    'vinculada', exists(select 1 from pan.mesas m where m.id = p_mesa and m.club_id = c.id),
    'mesa_ocupada', exists(select 1 from pan.mesas m where m.id = p_mesa and m.club_id is not null and m.club_id <> c.id),
    'movs', coalesce((select jsonb_agg(jsonb_build_object('tipo', x.tipo, 'puntos', x.puntos, 'compra', x.compra, 'detalle', x.detalle, 't', x.creado) order by x.creado desc)
              from (select * from pan.club_mov where club_id = c.id order by creado desc limit 8) x), '[]'::jsonb))
  from pan.club c where c.id = p_club
$$;

-- ---------- Cliente (desde la mesa) ----------
-- Datos públicos del club: escalones, premios y vencimiento
create or replace function public.pan_club_info(p_token text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare m pan.mesas; v_neg uuid; cfg jsonb;
begin
  m := pan._mesa(p_token);
  select negocio_id into v_neg from pan.sucursales where id = m.sucursal_id;
  cfg := pan._club_cfg(v_neg);
  return jsonb_build_object(
    'activo', coalesce((cfg->>'activo')::boolean, false),
    'escalones', coalesce(cfg->'escalones', '[]'::jsonb),
    'vence_meses', coalesce((cfg->>'vence_meses')::int, 0),
    'mesa_abierta', pan._mesa_abierta(m),
    'premios', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'nombre', p.nombre, 'puntos', p.puntos) order by p.puntos, p.orden)
                 from pan.premios p where p.negocio_id = v_neg and p.activo), '[]'::jsonb));
end $$;

create or replace function public.pan_club_activar(p_token text, p_nombre text, p_celu text, p_cumple text,
  p_vuelta boolean, p_avisa_cumple boolean, p_promos boolean, p_acepta boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare m pan.mesas; v_neg uuid; v_suc uuid; v_tel text; v_nom text; v_sec text; v_id uuid; v_cum text;
begin
  m := pan._mesa(p_token);
  select negocio_id, id into v_neg, v_suc from pan.sucursales where id = m.sucursal_id;
  if not pan._club_activo(v_neg) then raise exception 'La tarjeta de puntos no está activa en este local' using errcode = 'PN005'; end if;
  if p_acepta is not true then raise exception 'Para activar la tarjeta tenés que aceptar la política de privacidad' using errcode = 'PN005'; end if;
  if pan._bloqueado('club:' || m.id) then raise exception 'Se activaron muchas tarjetas desde esta mesa. Probá en unos minutos.' using errcode = 'PN005'; end if;
  v_nom := pan._limpio(p_nombre, 40);
  if length(v_nom) < 2 then raise exception 'Poné tu nombre' using errcode = 'PN005'; end if;
  v_tel := pan._celu(p_celu);
  if v_tel is null then raise exception 'Poné tu celular con característica, sin el 0 ni el 15. Ej.: 351 555 1234' using errcode = 'PN005'; end if;
  v_cum := nullif(btrim(coalesce(p_cumple,'')), '');
  if v_cum is not null and (v_cum !~ '^(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$') then raise exception 'Cumpleaños inválido' using errcode = 'PN005'; end if;
  perform pan._falla('club:' || m.id, 6);  -- cuenta intentos: después de 6 en 30 min, esa mesa espera 10 min
  if exists(select 1 from pan.club where negocio_id = v_neg and telefono = v_tel) then
    -- devuelve el error sin cancelar la transacción, así el intento queda contado
    return jsonb_build_object('error', 'Ese celular ya tiene una tarjeta en este local. Abrila desde el celular donde la activaste, o pedile ayuda a la moza.');
  end if;
  v_sec := pan._token(16);
  insert into pan.club(negocio_id, telefono, nombre, cumple, consentimiento_at, secreto_hash,
                       optin_promos, optin_promos_at, optin_vuelta, optin_vuelta_at, optin_cumple, optin_cumple_at, ultima)
  values (v_neg, v_tel, v_nom, v_cum, now(), pan._hash(v_sec),
          coalesce(p_promos,false), case when p_promos then now() end,
          coalesce(p_vuelta,false), case when p_vuelta then now() end,
          coalesce(p_avisa_cumple,false) and v_cum is not null, case when p_avisa_cumple and v_cum is not null then now() end,
          now())
  returning id into v_id;
  perform pan._log(v_neg, v_suc, 'cliente', 'club', 'Nueva tarjeta de puntos: ' || split_part(v_nom, ' ', 1));
  -- si la mesa ya está confirmada y libre, la vincula para sumar los puntos de esta compra
  if pan._mesa_abierta(m) and m.club_id is null then update pan.mesas set club_id = v_id where id = m.id; end if;
  return jsonb_build_object('secreto', v_sec, 'tarjeta', pan._club_vista(v_id, m.id));
end $$;

create or replace function public.pan_club_mia(p_token text, p_secreto text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare m pan.mesas; v_neg uuid; c pan.club;
begin
  m := pan._mesa(p_token);
  select negocio_id into v_neg from pan.sucursales where id = m.sucursal_id;
  c := pan._club_mio(v_neg, p_secreto);
  perform pan._club_vencer(c.id);
  return pan._club_vista(c.id, m.id);
end $$;

create or replace function public.pan_club_vincular(p_token text, p_secreto text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare m pan.mesas; v_neg uuid; c pan.club;
begin
  m := pan._mesa(p_token);
  select negocio_id into v_neg from pan.sucursales where id = m.sucursal_id;
  c := pan._club_mio(v_neg, p_secreto);
  if not pan._club_activo(v_neg) then raise exception 'La tarjeta de puntos no está activa en este local' using errcode = 'PN005'; end if;
  if not pan._mesa_abierta(m) then raise exception 'Primero la moza tiene que confirmar tu mesa' using errcode = 'PN005'; end if;
  -- una sola tarjeta por mesa: la primera que se vincula; la moza puede quitarla
  update pan.mesas set club_id = c.id where id = m.id and (club_id is null or club_id = c.id);
  if not found then raise exception 'Esta mesa ya tiene otra tarjeta. Si no es de tu mesa, avisale a la moza.' using errcode = 'PN005'; end if;
  return pan._club_vista(c.id, m.id);
end $$;

create or replace function public.pan_club_avisos(p_token text, p_secreto text, p_vuelta boolean, p_cumple boolean, p_promos boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare m pan.mesas; v_neg uuid; c pan.club;
begin
  m := pan._mesa(p_token);
  select negocio_id into v_neg from pan.sucursales where id = m.sucursal_id;
  c := pan._club_mio(v_neg, p_secreto);
  update pan.club set
    optin_vuelta = coalesce(p_vuelta,false),
    optin_vuelta_at = case when coalesce(p_vuelta,false) is distinct from optin_vuelta then now() else optin_vuelta_at end,
    optin_cumple = coalesce(p_cumple,false) and cumple is not null,
    optin_cumple_at = case when (coalesce(p_cumple,false) and cumple is not null) is distinct from optin_cumple then now() else optin_cumple_at end,
    optin_promos = coalesce(p_promos,false),
    optin_promos_at = case when coalesce(p_promos,false) is distinct from optin_promos then now() else optin_promos_at end
  where id = c.id;
  perform pan._log(v_neg, null, 'cliente', 'club', 'Cambió sus avisos: ' || split_part(c.nombre, ' ', 1));
  return pan._club_vista(c.id, m.id);
end $$;

create or replace function public.pan_club_canjear(p_token text, p_secreto text, p_premio uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare m pan.mesas; v_neg uuid; c pan.club; pr pan.premios;
begin
  m := pan._mesa(p_token);
  select negocio_id into v_neg from pan.sucursales where id = m.sucursal_id;
  c := pan._club_mio(v_neg, p_secreto);
  if not pan._club_activo(v_neg) then raise exception 'La tarjeta de puntos no está activa en este local' using errcode = 'PN005'; end if;
  if not pan._mesa_abierta(m) then raise exception 'Para canjear, primero la moza tiene que confirmar tu mesa' using errcode = 'PN005'; end if;
  perform pan._club_vencer(c.id);
  select * into pr from pan.premios where id = p_premio and negocio_id = v_neg and activo;
  if pr.id is null then raise exception 'Ese premio ya no está disponible' using errcode = 'PN005'; end if;
  -- descuenta de forma atómica: si no alcanzan los puntos, no se toca nada
  update pan.club set puntos = puntos - pr.puntos where id = c.id and puntos >= pr.puntos;
  if not found then raise exception 'Todavía no te alcanzan los puntos para ese premio' using errcode = 'PN005'; end if;
  insert into pan.club_mov(club_id, negocio_id, sucursal_id, tipo, puntos, detalle)
    values (c.id, v_neg, m.sucursal_id, 'canje', -pr.puntos, left(pr.nombre, 80));
  insert into pan.llamados(sucursal_id, mesa_id, motivo)
    values (m.sucursal_id, m.id, left('🎁 ' || pr.nombre || ' · ' || split_part(c.nombre, ' ', 1), 60));
  perform pan._log(v_neg, m.sucursal_id, 'cliente', 'club', left('Canje en mesa ' || m.numero || ': ' || pr.nombre || ' (' || pr.puntos || ' puntos)', 300));
  return pan._club_vista(c.id, m.id);
end $$;

create or replace function public.pan_club_borrar(p_token text, p_secreto text) returns void
language plpgsql security definer set search_path = '' as $$
declare m pan.mesas; v_neg uuid; c pan.club;
begin
  m := pan._mesa(p_token);
  select negocio_id into v_neg from pan.sucursales where id = m.sucursal_id;
  c := pan._club_mio(v_neg, p_secreto);
  delete from pan.club where id = c.id;
  perform pan._log(v_neg, null, 'cliente', 'club', 'Un cliente borró su tarjeta y sus datos');
end $$;

-- ---------- Mostrador ----------
-- Cobrar: además suma los puntos del escalón según el total real de la mesa
create or replace function public.pan_cobrar(p_token text, p_mesa smallint, p_medio text)
returns void language plpgsql security definer set search_path = '' as $$
declare s pan.sucursales; me pan.mesas; v_total int; v_pts int; v_hoy int;
begin
  s := pan._sesion(p_token);
  if p_medio not in ('Efectivo','Tarjeta','Mercado Pago','Transferencia') then raise exception 'Medio de pago inválido'; end if;
  select * into me from pan.mesas where sucursal_id = s.id and numero = p_mesa for update;
  if me.id is null then raise exception 'Mesa no encontrada'; end if;
  select coalesce(sum(total), 0) into v_total from pan.pedidos where mesa_id = me.id and not pagado and not cancelado;
  update pan.pedidos set pagado = true, medio = p_medio, estado = 3, cambiado = now() where mesa_id = me.id and not pagado and not cancelado;
  update pan.cuentas set cobrada = true, cobrada_at = now(), medio = p_medio where mesa_id = me.id and not cobrada;
  update pan.llamados set atendido = true where mesa_id = me.id and not atendido;
  if me.club_id is not null and v_total > 0 and pan._club_activo(s.negocio_id) then
    perform pan._club_vencer(me.club_id);
    -- tope: dos compras con puntos por tarjeta por día
    select count(*) into v_hoy from pan.club_mov where club_id = me.club_id and tipo = 'suma'
      and (creado at time zone 'America/Argentina/Cordoba')::date = (now() at time zone 'America/Argentina/Cordoba')::date;
    v_pts := case when v_hoy < 2 then pan._club_puntos(s.negocio_id, v_total) else 0 end;
    update pan.club set puntos = puntos + v_pts, visitas = visitas + 1, ultima = now() where id = me.club_id;
    insert into pan.club_mov(club_id, negocio_id, sucursal_id, tipo, puntos, compra, detalle)
      values (me.club_id, s.negocio_id, s.id, 'suma', v_pts, v_total,
              case when v_pts = 0 and v_hoy >= 2 then 'Tope de compras con puntos del día' when v_pts = 0 then 'La compra no llegó al primer escalón' else 'Compra en mesa ' || me.numero end);
  end if;
  update pan.mesas set abierta_at = null, club_id = null where id = me.id;
end $$;

create or replace function public.pan_club_quitar_mesa(p_token text, p_mesa smallint) returns void
language plpgsql security definer set search_path = '' as $$
declare s pan.sucursales;
begin
  s := pan._sesion(p_token);
  update pan.mesas set club_id = null where sucursal_id = s.id and numero = p_mesa;
end $$;

-- Mostrador: qué mesa tiene tarjeta (solo el primer nombre)
create or replace function public.pan_mostrador(p_token text)
 returns jsonb language plpgsql security definer set search_path = '' as $function$
declare s pan.sucursales; n pan.negocios;
begin
  s := pan._sesion(p_token);
  perform pan._renovar(p_token);
  select * into n from pan.negocios where id = s.negocio_id;
  return jsonb_build_object(
    'negocio', jsonb_build_object('nombre', n.nombre, 'cfg', n.cfg - 'privado'),
    'sucursal', jsonb_build_object('slug', s.slug, 'nombre', s.nombre, 'perm', s.perm, 'salon', s.salon),
    'carta', pan._carta(s.id),
    'mesas', coalesce((select jsonb_agg(numero order by numero) from pan.mesas where sucursal_id = s.id), '[]'::jsonb),
    'tarjetas', coalesce((select jsonb_agg(jsonb_build_object('mesa', me.numero, 'nombre', split_part(c.nombre, ' ', 1)))
       from pan.mesas me join pan.club c on c.id = me.club_id where me.sucursal_id = s.id), '[]'::jsonb),
    'pedidos', coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'mesa',me.numero,'items',p.items,'total',p.total,'nota',p.nota,'estado',p.estado,'cancelado',p.cancelado,'confirmado',p.confirmado,'motivo',p.motivo,'pagado',p.pagado,'medio',p.medio,'t',p.creado) order by p.creado)
       from pan.pedidos p join pan.mesas me on me.id = p.mesa_id where p.sucursal_id = s.id and p.creado > now() - interval '18 hours'), '[]'::jsonb),
    'cuentas', coalesce((select jsonb_agg(jsonb_build_object('id',c.id,'mesa',me.numero,'medio',c.medio,'total',c.total,'propina',c.propina,'cobrada',c.cobrada,'t',c.creado) order by c.creado)
       from pan.cuentas c join pan.mesas me on me.id = c.mesa_id where c.sucursal_id = s.id and c.creado > now() - interval '18 hours'), '[]'::jsonb),
    'llamados', coalesce((select jsonb_agg(jsonb_build_object('id',l.id,'mesa',me.numero,'motivo',l.motivo,'t',l.creado) order by l.creado)
       from pan.llamados l join pan.mesas me on me.id = l.mesa_id where l.sucursal_id = s.id and not l.atendido and l.creado > now() - interval '6 hours'), '[]'::jsonb));
end $function$;

-- ---------- Dueña ----------
create or replace function public.pan_club_config(p_negocio uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform pan._exigir_duena(p_negocio);
  return jsonb_build_object(
    'cfg', pan._club_cfg(p_negocio) || jsonb_build_object('mensajes', coalesce((select cfg->'privado'->'mensajes' from pan.negocios where id = p_negocio), '{}'::jsonb)),
    'premios', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'nombre', nombre, 'puntos', puntos, 'activo', activo) order by activo desc, puntos)
                 from pan.premios where negocio_id = p_negocio), '[]'::jsonb));
end $$;

create or replace function public.pan_club_guardar(p_negocio uuid, p_activo boolean, p_escalones jsonb, p_vence_meses int,
  p_dias_ausencia int, p_msg_vuelta text, p_msg_cumple text) returns void
language plpgsql security definer set search_path = '' as $$
declare e jsonb; v_prev_desde int := -1; v_prev_pts int := 0; v_d int; v_p int; v_esc jsonb := '[]'::jsonb;
begin
  perform pan._exigir_duena(p_negocio);
  if coalesce(jsonb_typeof(p_escalones),'') <> 'array' or jsonb_array_length(p_escalones) not between 1 and 8 then
    raise exception 'Poné entre 1 y 8 escalones' using errcode = 'PN005'; end if;
  for e in select x from jsonb_array_elements(p_escalones) x order by case when x->>'desde' ~ '^[0-9]{1,9}$' then (x->>'desde')::int end loop
    if coalesce(e->>'desde','') !~ '^[0-9]{1,9}$' or coalesce(e->>'puntos','') !~ '^[0-9]{1,6}$' then raise exception 'Escalón inválido' using errcode = 'PN005'; end if;
    v_d := (e->>'desde')::int; v_p := (e->>'puntos')::int;
    if v_d < 1 or v_p < 1 or v_p > 100000 then raise exception 'Escalón inválido' using errcode = 'PN005'; end if;
    if v_d = v_prev_desde then raise exception 'Hay dos escalones con el mismo monto' using errcode = 'PN005'; end if;
    if v_p <= v_prev_pts then raise exception 'Cada escalón más alto tiene que dar más puntos que el anterior' using errcode = 'PN005'; end if;
    v_esc := v_esc || jsonb_build_object('desde', v_d, 'puntos', v_p);
    v_prev_desde := v_d; v_prev_pts := v_p;
  end loop;
  if coalesce(p_vence_meses, -1) not between 0 and 36 then raise exception 'Vencimiento inválido' using errcode = 'PN005'; end if;
  if coalesce(p_dias_ausencia, 0) not between 7 and 365 then raise exception 'Los días sin venir tienen que ser entre 7 y 365' using errcode = 'PN005'; end if;
  update pan.negocios set cfg = jsonb_set(
      jsonb_set(coalesce(cfg, '{}'::jsonb), '{club}', jsonb_build_object('activo', coalesce(p_activo,false), 'escalones', v_esc,
        'vence_meses', p_vence_meses, 'dias_ausencia', p_dias_ausencia)),
      '{privado}', coalesce(cfg->'privado', '{}'::jsonb) || jsonb_build_object('mensajes',
        jsonb_build_object('vuelta', pan._limpio(p_msg_vuelta, 300), 'cumple', pan._limpio(p_msg_cumple, 300))))
  where id = p_negocio;
  perform pan._log(p_negocio, null, coalesce(auth.jwt()->>'email','dueña'), 'club', 'Cambió la configuración de la tarjeta de puntos');
end $$;

create or replace function public.pan_premio_guardar(p_negocio uuid, p_id uuid, p_nombre text, p_puntos int, p_activo boolean) returns uuid
language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_nom text := pan._limpio(p_nombre, 60);
begin
  perform pan._exigir_duena(p_negocio);
  if length(v_nom) < 2 then raise exception 'Poné el nombre del premio' using errcode = 'PN005'; end if;
  if coalesce(p_puntos, 0) not between 1 and 100000 then raise exception 'Los puntos del premio tienen que ser entre 1 y 100.000' using errcode = 'PN005'; end if;
  if p_id is null then
    if (select count(*) from pan.premios where negocio_id = p_negocio) >= 30 then raise exception 'Máximo 30 premios' using errcode = 'PN005'; end if;
    insert into pan.premios(negocio_id, nombre, puntos, activo) values (p_negocio, v_nom, p_puntos, coalesce(p_activo, true)) returning id into v_id;
  else
    update pan.premios set nombre = v_nom, puntos = p_puntos, activo = coalesce(p_activo, true)
      where id = p_id and negocio_id = p_negocio returning id into v_id;
    if v_id is null then raise exception 'Premio no encontrado' using errcode = 'PN005'; end if;
  end if;
  perform pan._log(p_negocio, null, coalesce(auth.jwt()->>'email','dueña'), 'club', left('Premio: ' || v_nom || ' = ' || p_puntos || ' puntos' || case when p_activo is false then ' (pausado)' else '' end, 300));
  return v_id;
end $$;

create or replace function public.pan_club_clientes(p_negocio uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform pan._exigir_duena(p_negocio);
  return coalesce((select jsonb_agg(jsonb_build_object('id', id, 'nombre', nombre, 'celu', telefono, 'puntos', puntos, 'visitas', visitas,
      'ultima', ultima, 'primera', primera, 'cumple', cumple, 'vuelta', optin_vuelta, 'avisa_cumple', optin_cumple, 'promos', optin_promos) order by ultima desc)
    from pan.club where negocio_id = p_negocio), '[]'::jsonb);
end $$;

-- Para mandar hoy: SOLO quienes tildaron cada aviso
create or replace function public.pan_club_para_avisar(p_negocio uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_dias int; v_hoy date := (now() at time zone 'America/Argentina/Cordoba')::date;
begin
  perform pan._exigir_duena(p_negocio);
  v_dias := coalesce((pan._club_cfg(p_negocio)->>'dias_ausencia')::int, 30);
  return jsonb_build_object(
    'dias', v_dias,
    'mensajes', coalesce((select cfg->'privado'->'mensajes' from pan.negocios where id = p_negocio), '{}'::jsonb),
    'vuelta', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'nombre', nombre, 'celu', telefono, 'puntos', puntos,
        'dias', (v_hoy - (ultima at time zone 'America/Argentina/Cordoba')::date)) order by ultima)
      from pan.club where negocio_id = p_negocio and optin_vuelta and ultima < now() - make_interval(days => v_dias)
        and (avisado_vuelta is null or avisado_vuelta < ultima)), '[]'::jsonb),
    'cumple', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'nombre', nombre, 'celu', telefono, 'puntos', puntos, 'cumple', cumple))
      from pan.club where negocio_id = p_negocio and optin_cumple and cumple = to_char(v_hoy, 'MM-DD')
        and (avisado_cumple is null or (avisado_cumple at time zone 'America/Argentina/Cordoba')::date < v_hoy)), '[]'::jsonb));
end $$;

create or replace function public.pan_club_avisado(p_negocio uuid, p_cliente uuid, p_tipo text) returns void
language plpgsql security definer set search_path = '' as $$
declare c pan.club;
begin
  perform pan._exigir_duena(p_negocio);
  select * into c from pan.club where id = p_cliente and negocio_id = p_negocio;
  if c.id is null then raise exception 'Cliente no encontrado' using errcode = 'PN005'; end if;
  if p_tipo = 'vuelta' and c.optin_vuelta then update pan.club set avisado_vuelta = now() where id = c.id;
  elsif p_tipo = 'cumple' and c.optin_cumple then update pan.club set avisado_cumple = now() where id = c.id;
  else raise exception 'Ese cliente no aceptó ese aviso' using errcode = 'PN005'; end if;
  perform pan._log(p_negocio, null, coalesce(auth.jwt()->>'email','dueña'), 'club', left('Aviso de ' || case p_tipo when 'vuelta' then '"te extrañamos"' else 'cumpleaños' end || ' a ' || split_part(c.nombre,' ',1), 300));
end $$;

create or replace function public.pan_club_quitar(p_negocio uuid, p_cliente uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare v_nom text;
begin
  perform pan._exigir_duena(p_negocio);
  delete from pan.club where id = p_cliente and negocio_id = p_negocio returning nombre into v_nom;
  if v_nom is null then raise exception 'Cliente no encontrado' using errcode = 'PN005'; end if;
  perform pan._log(p_negocio, null, coalesce(auth.jwt()->>'email','dueña'), 'club', left('Borró la tarjeta de ' || split_part(v_nom,' ',1), 300));
end $$;

-- pan_legal: el club ahora se lee de cfg.club
create or replace function public.pan_legal(p_slug text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('nombre', n.nombre, 'legal', coalesce(n.cfg->'legal', '{}'::jsonb),
         'club', coalesce((n.cfg->'club'->>'activo')::boolean, false),
         'vence_meses', coalesce((n.cfg->'club'->>'vence_meses')::int, 0))
  from pan.negocios n where n.slug = lower(coalesce(p_slug,'')) and n.activo
$$;

-- ---------- Permisos ----------
revoke all on function pan._club_cfg(uuid), pan._club_activo(uuid), pan._club_puntos(uuid,int), pan._club_vencer(uuid),
  pan._club_mio(uuid,text), pan._celu(text), pan._mesa_abierta(pan.mesas), pan._club_vista(uuid,uuid) from public, anon, authenticated;
revoke all on function public.pan_club_info(text), public.pan_club_activar(text,text,text,text,boolean,boolean,boolean,boolean),
  public.pan_club_mia(text,text), public.pan_club_vincular(text,text), public.pan_club_avisos(text,text,boolean,boolean,boolean),
  public.pan_club_canjear(text,text,uuid), public.pan_club_borrar(text,text), public.pan_club_quitar_mesa(text,smallint),
  public.pan_club_config(uuid), public.pan_club_guardar(uuid,boolean,jsonb,int,int,text,text),
  public.pan_premio_guardar(uuid,uuid,text,int,boolean), public.pan_club_clientes(uuid), public.pan_club_para_avisar(uuid),
  public.pan_club_avisado(uuid,uuid,text), public.pan_club_quitar(uuid,uuid) from public, anon, authenticated;
grant execute on function public.pan_club_info(text), public.pan_club_activar(text,text,text,text,boolean,boolean,boolean,boolean),
  public.pan_club_mia(text,text), public.pan_club_vincular(text,text), public.pan_club_avisos(text,text,boolean,boolean,boolean),
  public.pan_club_canjear(text,text,uuid), public.pan_club_borrar(text,text), public.pan_club_quitar_mesa(text,smallint) to anon, authenticated;
grant execute on function public.pan_club_config(uuid), public.pan_club_guardar(uuid,boolean,jsonb,int,int,text,text),
  public.pan_premio_guardar(uuid,uuid,text,int,boolean), public.pan_club_clientes(uuid), public.pan_club_para_avisar(uuid),
  public.pan_club_avisado(uuid,uuid,text), public.pan_club_quitar(uuid,uuid) to authenticated;

-- ---------- Datos de ejemplo para La Hornada ----------
update pan.negocios set cfg = coalesce(cfg,'{}'::jsonb)
  || jsonb_build_object('club', jsonb_build_object('activo', true,
       'escalones', '[{"desde":5000,"puntos":10},{"desde":15000,"puntos":40},{"desde":30000,"puntos":100}]'::jsonb,
       'vence_meses', 12, 'dias_ausencia', 30))
  || jsonb_build_object('privado', coalesce(cfg->'privado','{}'::jsonb) || jsonb_build_object('mensajes', jsonb_build_object(
       'vuelta', '¡Hola {nombre}! Hace bastante que no te vemos por {local} 🥐 Tenés {puntos} puntos esperándote. ¡Te esperamos esta semana!',
       'cumple', '¡Feliz cumple, {nombre}! 🎂 Todo el equipo de {local} te saluda. Pasá esta semana y festejalo con nosotros.')))
where slug = 'la-hornada';
insert into pan.premios(negocio_id, nombre, puntos, orden)
select id, x.n, x.p, x.o from pan.negocios, (values ('Medialuna de regalo', 10, 1), ('Café con leche', 40, 2), ('Docena de facturas', 150, 3)) x(n,p,o)
where slug = 'la-hornada';
