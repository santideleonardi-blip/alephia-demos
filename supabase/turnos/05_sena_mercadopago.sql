-- Turnero v4: seña con Mercado Pago.
-- La plata va directo a la cuenta de Mercado Pago del local (Alephia guarda su Access Token, que nunca sale de la base
-- salvo hacia las funciones del servidor). El turno queda "pendiente" unos minutos hasta que se paga la seña.

alter table tur.locales
  add column if not exists sena_modo text not null default 'no' check (sena_modo in ('no','fijo','porcentaje')),
  add column if not exists sena_valor integer not null default 0 check (sena_valor between 0 and 100000000),
  add column if not exists sena_minutos smallint not null default 20 check (sena_minutos between 5 and 120);

alter table tur.turnos
  add column if not exists sena integer not null default 0 check (sena >= 0),
  add column if not exists pago_vence timestamptz;
alter table tur.turnos drop constraint if exists turnos_estado_check;
alter table tur.turnos add constraint turnos_estado_check check (estado in ('pendiente','confirmado','cancelado','ausente','atendido'));

-- Access Token de Mercado Pago de cada local (solo lo leen las funciones del servidor)
create table if not exists tur.mp (
  local_id uuid primary key references tur.locales(id) on delete cascade,
  token text not null check (token ~ '^(APP_USR|TEST)-[A-Za-z0-9_-]{20,250}$'),
  actualizado timestamptz not null default now()
);
-- Pagos recibidos (para no contar dos veces el mismo aviso de Mercado Pago)
create table if not exists tur.pagos (
  payment_id text primary key,
  local_id uuid not null references tur.locales(id) on delete cascade,
  turno_id uuid references tur.turnos(id) on delete set null,
  monto integer not null,
  estado text not null,
  t timestamptz not null default now()
);
do $$ declare t text; begin
  for t in select tablename from pg_tables where schemaname = 'tur' loop
    execute format('alter table tur.%I enable row level security', t);
    execute format('revoke all on tur.%I from public, anon, authenticated', t);
  end loop;
end $$;

-- Libera los turnos que esperaban la seña y no se pagaron a tiempo
create or replace function tur._expirar(p_local uuid default null) returns integer
language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  update tur.turnos set estado = 'cancelado', cancelado_por = 'cliente'
   where estado = 'pendiente' and pago_vence < now() and (p_local is null or local_id = p_local);
  get diagnostics n = row_count; return n;
end $$;

create or replace function tur._sena(l tur.locales, p_precio int) returns integer
language sql stable security definer set search_path = '' as $$
  select case when l.sena_modo = 'no' or not exists(select 1 from tur.mp where local_id = l.id) then 0
              when l.sena_modo = 'fijo' then least(l.sena_valor, greatest(p_precio, 0))
              else round(greatest(p_precio, 0) * least(l.sena_valor, 100) / 100.0)::int end
$$;

-- Horarios libres: un turno pendiente vencido ya no ocupa lugar
create or replace function tur._libres(l tur.locales, p_servs uuid[], p_min int, p_prof uuid, p_fecha date)
returns table(inicio timestamptz, profesional_id uuid)
language sql stable security definer set search_path = '' as $$
  with p as (
    select pr.id from tur.profesionales pr
     where pr.local_id = l.id and pr.activo and (p_prof is null or pr.id = p_prof)
       and (select count(*) from tur.prof_serv ps where ps.profesional_id = pr.id and ps.servicio_id = any(p_servs)) = cardinality(p_servs)
  ), h as (
    select hz.profesional_id,
           (p_fecha + hz.desde) at time zone 'America/Argentina/Cordoba' as d,
           (p_fecha + hz.hasta) at time zone 'America/Argentina/Cordoba' as hh
      from tur.horarios hz join p on p.id = hz.profesional_id
     where hz.dia = extract(dow from p_fecha)::int
  ), c as (
    select h.profesional_id, g.ini, g.ini + make_interval(mins => p_min) as fin
      from h cross join lateral generate_series(h.d, h.hh - make_interval(mins => p_min), make_interval(mins => l.intervalo)) as g(ini)
  )
  select distinct c.ini, c.profesional_id from c
   where p_min between 5 and 600
     and p_fecha between tur._hoy() and tur._hoy() + l.dias_max
     and c.ini >= now() + make_interval(mins => l.anticipacion_min)
     and not exists(select 1 from tur.turnos t where t.profesional_id = c.profesional_id and t.estado <> 'cancelado'
                     and not (t.estado = 'pendiente' and t.pago_vence < now())
                     and tstzrange(t.inicio, t.fin, '[)') && tstzrange(c.ini, c.fin, '[)'))
     and not exists(select 1 from tur.bloqueos b where b.local_id = l.id and (b.profesional_id is null or b.profesional_id = c.profesional_id)
                     and tstzrange(b.desde, b.hasta, '[)') && tstzrange(c.ini, c.fin, '[)'))
$$;

create or replace function tur._turno_pub(t tur.turnos) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('servicio', t.servicio, 'items', t.items, 'minutos', t.minutos, 'precio', t.precio, 'inicio', t.inicio, 'fin', t.fin,
    'nombre', t.nombre, 'estado', case when t.estado = 'pendiente' and t.pago_vence < now() then 'cancelado' else t.estado end,
    'cancelado_por', t.cancelado_por, 'sena', t.sena, 'pago_vence', t.pago_vence, 'cobrado', t.cobrado,
    'profesional', (select pr.nombre from tur.profesionales pr where pr.id = t.profesional_id),
    'puede_cancelar', (t.estado = 'pendiente' and t.pago_vence > now())
       or (t.estado = 'confirmado' and t.inicio - make_interval(hours => (select l.cancelar_horas from tur.locales l where l.id = t.local_id)) > now()),
    'local', (select jsonb_build_object('slug', l.slug, 'nombre', l.nombre, 'emoji', l.emoji, 'color', l.color, 'tema', l.tema, 'wa', l.wa,
                'direccion', l.direccion, 'cancelar_horas', l.cancelar_horas) || tur._marca(l) from tur.locales l where l.id = t.local_id))
$$;

create or replace function public.tur_local(p_slug text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare l tur.locales;
begin
  l := tur._local(p_slug);
  if l.id is null then return jsonb_build_object('error', 'No encontramos este local'); end if;
  if not l.activo then return jsonb_build_object('pausado', true, 'nombre', l.nombre, 'emoji', l.emoji, 'color', l.color, 'tema', l.tema) || tur._marca(l); end if;
  return jsonb_build_object(
    'local', jsonb_build_object('slug', l.slug, 'nombre', l.nombre, 'rubro', l.rubro, 'emoji', l.emoji, 'color', l.color, 'tema', l.tema, 'eslogan', l.eslogan,
       'wa', l.wa, 'direccion', l.direccion, 'aviso', l.aviso, 'dias_max', l.dias_max, 'cancelar_horas', l.cancelar_horas,
       'sena', case when l.sena_modo <> 'no' and exists(select 1 from tur.mp where local_id = l.id) then jsonb_build_object('modo', l.sena_modo, 'valor', l.sena_valor, 'minutos', l.sena_minutos) end) || tur._marca(l),
    'servicios', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'nombre', s.nombre, 'detalle', s.detalle, 'minutos', s.minutos, 'precio', s.precio,
         'categoria', s.categoria, 'foto', s.foto,
         'extras', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'nombre', a.nombre, 'minutos', a.minutos, 'precio', a.precio) order by a.orden, a.nombre)
                             from tur.adicionales a where a.servicio_id = s.id), '[]'::jsonb)) order by s.orden, s.nombre)
       from tur.servicios s where s.local_id = l.id and s.activo
        and exists(select 1 from tur.prof_serv ps join tur.profesionales pr on pr.id = ps.profesional_id where ps.servicio_id = s.id and pr.activo)), '[]'::jsonb),
    'profesionales', coalesce((select jsonb_agg(jsonb_build_object('id', pr.id, 'nombre', pr.nombre, 'detalle', pr.detalle, 'color', pr.color,
         'servicios', (select coalesce(jsonb_agg(ps.servicio_id), '[]'::jsonb) from tur.prof_serv ps where ps.profesional_id = pr.id)) order by pr.orden, pr.nombre)
       from tur.profesionales pr where pr.local_id = l.id and pr.activo), '[]'::jsonb));
end $$;

create or replace function public.tur_reservar(p_slug text, p_servs uuid[], p_extras uuid[], p_prof uuid, p_inicio timestamptz,
  p_nombre text, p_tel text, p_acepto boolean, p_reemplaza text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare l tur.locales; c jsonb; v_min int; v_prof uuid; v_tel text; v_nombre text; v_tok text; v_viejo tur.turnos; t tur.turnos; v_sena int;
begin
  l := tur._local(p_slug);
  if l.id is null or not l.activo then raise exception 'Este local no está tomando turnos por ahora'; end if;
  if not coalesce(p_acepto, false) then raise exception 'Tildá la casilla para reservar'; end if;
  v_nombre := tur._limpio(p_nombre, 40); v_tel := tur._tel(p_tel);
  if v_nombre = '' then raise exception 'Escribí tu nombre'; end if;
  if length(v_tel) < 8 then raise exception 'Revisá el número de celular'; end if;
  c := tur._carrito(l.id, p_servs, p_extras); v_min := (c->>'minutos')::int;
  perform tur._expirar(l.id);

  if p_reemplaza is not null then
    select * into v_viejo from tur.turnos where token_hash = tur._hash(p_reemplaza) and local_id = l.id;
    if v_viejo.id is null or v_viejo.estado not in ('confirmado','pendiente') then raise exception 'No encontramos el turno que querés cambiar'; end if;
    if v_viejo.estado = 'confirmado' and v_viejo.inicio - make_interval(hours => l.cancelar_horas) <= now() then
      raise exception 'Ya no se puede cambiar este turno por acá: escribile al local';
    end if;
    update tur.turnos set estado = 'cancelado', cancelado_por = 'cliente' where id = v_viejo.id;
  end if;

  if (select count(*) from tur.turnos where local_id = l.id and tel = v_tel and estado in ('confirmado','pendiente') and inicio > now()) >= 3 then
    raise exception 'Ya tenés 3 turnos reservados en este local. Si necesitás otro, escribile al local.';
  end if;
  if (select count(*) from tur.turnos where local_id = l.id and origen = 'web' and creado > now() - interval '10 minutes') >= 20 then
    raise exception 'Hay muchas reservas en este momento. Probá de nuevo en unos minutos.';
  end if;

  select f.profesional_id into v_prof from tur._libres(l, p_servs, v_min, p_prof, (p_inicio at time zone 'America/Argentina/Cordoba')::date) f
   where f.inicio = p_inicio order by random() limit 1;
  if v_prof is null then raise exception 'Ese horario ya no está libre. Elegí otro.'; end if;

  -- Si cambia un turno que ya tenía la seña pagada, la seña pasa al nuevo
  v_sena := case when v_viejo.id is not null and v_viejo.cobrado > 0 then 0 else tur._sena(l, (c->>'precio')::int) end;
  v_tok := encode(extensions.gen_random_bytes(16), 'hex');
  begin
    insert into tur.turnos(local_id, profesional_id, servicio_id, servicio, items, minutos, precio, inicio, fin, nombre, tel, token_hash, origen, estado, sena, pago_vence, cobrado)
    values (l.id, v_prof, p_servs[1], c->>'nombre', c->'items', v_min, (c->>'precio')::int, p_inicio, p_inicio + make_interval(mins => v_min),
            v_nombre, v_tel, tur._hash(v_tok), 'web', case when v_sena > 0 then 'pendiente' else 'confirmado' end, coalesce(v_viejo.sena, 0) + v_sena,
            case when v_sena > 0 then now() + make_interval(mins => l.sena_minutos) end, coalesce(v_viejo.cobrado, 0))
    returning * into t;
  exception when exclusion_violation then
    raise exception 'Ese horario ya no está libre. Elegí otro.';
  end;
  if v_viejo.id is not null and v_viejo.cobrado > 0 then
    update tur.cobros set turno_id = t.id where turno_id = v_viejo.id;
    update tur.turnos set cobrado = 0 where id = v_viejo.id;
  end if;
  return jsonb_build_object('codigo', v_tok, 'turno', tur._turno_pub(t));
end $$;

create or replace function public.tur_cancelar(p_codigo text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare t tur.turnos;
begin
  if coalesce(p_codigo,'') !~ '^[a-f0-9]{32}$' then raise exception 'No encontramos ese turno'; end if;
  select * into t from tur.turnos where token_hash = tur._hash(p_codigo);
  if t.id is null then raise exception 'No encontramos ese turno'; end if;
  if t.estado not in ('confirmado','pendiente') then return tur._turno_pub(t); end if;
  if not (tur._turno_pub(t)->>'puede_cancelar')::boolean then raise exception 'Ya no se puede cancelar por acá: escribile al local'; end if;
  update tur.turnos set estado = 'cancelado', cancelado_por = 'cliente' where id = t.id returning * into t;
  return tur._turno_pub(t);
end $$;

-- ===== Dueña: configuración de la seña =====
create or replace function public.tur_dueno_sena(p_local uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform tur._exigir_dueno(p_local);
  begin
    update tur.locales set sena_modo = coalesce(p->>'modo', sena_modo), sena_valor = coalesce((p->>'valor')::int, sena_valor),
      sena_minutos = coalesce((p->>'minutos')::int, sena_minutos) where id = p_local;
  exception when check_violation or invalid_text_representation or numeric_value_out_of_range then
    raise exception 'Revisá la seña: monto o porcentaje y los minutos para pagar';
  end;
  if (select sena_modo = 'porcentaje' and sena_valor not between 1 and 100 from tur.locales where id = p_local) then raise exception 'El porcentaje va de 1 a 100'; end if;
  return jsonb_build_object('ok', true);
end $$;

-- tur_dueno con la seña y si Mercado Pago está conectado
create or replace function public.tur_dueno_mp(p_local uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare l tur.locales;
begin
  perform tur._exigir_dueno(p_local);
  select * into l from tur.locales where id = p_local;
  return jsonb_build_object('conectado', exists(select 1 from tur.mp where local_id = p_local),
    'prueba', exists(select 1 from tur.mp where local_id = p_local and token like 'TEST-%'),
    'modo', l.sena_modo, 'valor', l.sena_valor, 'minutos', l.sena_minutos);
end $$;

-- ===== Alephia: conectar el Mercado Pago de un local ('' = desconectar) =====
create or replace function public.tur_admin_mp(p_local uuid, p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform tur._exigir_admin();
  if coalesce(btrim(p_token),'') = '' then
    delete from tur.mp where local_id = p_local;
    return jsonb_build_object('ok', true, 'conectado', false);
  end if;
  begin
    insert into tur.mp(local_id, token) values (p_local, btrim(p_token))
    on conflict (local_id) do update set token = excluded.token, actualizado = now();
  exception when check_violation then raise exception 'Ese no parece un Access Token de Mercado Pago (empieza con APP_USR- o TEST-)';
  end;
  return jsonb_build_object('ok', true, 'conectado', true);
end $$;

-- ===== Funciones del servidor (solo las usan las funciones de Supabase con la clave de servicio) =====
-- Datos para crear el link de pago de la seña (cliente, con el código de su turno)
create or replace function public.tur_mp_cliente(p_codigo text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare t tur.turnos; l tur.locales; k text;
begin
  if coalesce(p_codigo,'') !~ '^[a-f0-9]{32}$' then return jsonb_build_object('error', 'No encontramos ese turno'); end if;
  select * into t from tur.turnos where token_hash = tur._hash(p_codigo);
  if t.id is null then return jsonb_build_object('error', 'No encontramos ese turno'); end if;
  if t.estado <> 'pendiente' or t.pago_vence < now() then return jsonb_build_object('error', 'Este turno ya no espera la seña'); end if;
  select * into l from tur.locales where id = t.local_id;
  select token into k from tur.mp where local_id = l.id;
  if k is null then return jsonb_build_object('error', 'El local no tiene Mercado Pago conectado'); end if;
  return jsonb_build_object('turno_id', t.id, 'local_id', l.id, 'slug', l.slug, 'local', l.nombre, 'servicio', t.servicio, 'inicio', t.inicio,
    'monto', t.sena, 'vence', t.pago_vence, 'token', k);
end $$;

-- Datos para que la dueña pida una seña o el pago de un turno por WhatsApp
create or replace function public.tur_mp_dueno(p_user uuid, p_turno uuid, p_monto int) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare t tur.turnos; l tur.locales; k text;
begin
  select * into t from tur.turnos where id = p_turno;
  if t.id is null then return jsonb_build_object('error', 'No encontramos ese turno'); end if;
  if not (exists(select 1 from tur.miembros m where m.local_id = t.local_id and m.user_id = p_user)
       or exists(select 1 from tur.locales tl join fid.miembros fm on fm.local_id = tl.fid_local_id where tl.id = t.local_id and fm.user_id = p_user)
       or exists(select 1 from privado.admins where user_id = p_user)) then
    return jsonb_build_object('error', 'No tenés permiso para esto');
  end if;
  if t.estado not in ('confirmado','pendiente') then return jsonb_build_object('error', 'Ese turno no está activo'); end if;
  if coalesce(p_monto, 0) < 100 then return jsonb_build_object('error', 'El monto mínimo es $100'); end if;
  select * into l from tur.locales where id = t.local_id;
  select token into k from tur.mp where local_id = l.id;
  if k is null then return jsonb_build_object('error', 'Tu Mercado Pago todavía no está conectado: pedíselo a Alephia'); end if;
  return jsonb_build_object('turno_id', t.id, 'local_id', l.id, 'slug', l.slug, 'local', l.nombre, 'servicio', t.servicio, 'inicio', t.inicio,
    'monto', p_monto, 'token', k, 'nombre', t.nombre, 'tel', t.tel);
end $$;

create or replace function public.tur_mp_token(p_local uuid) returns text
language sql stable security definer set search_path = '' as $$
  select token from tur.mp where local_id = p_local
$$;

-- Aviso de pago de Mercado Pago (ya verificado contra su API por la función del servidor)
create or replace function public.tur_mp_pago(p_local uuid, p_payment text, p_turno uuid, p_monto int, p_estado text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare t tur.turnos; v_nota text := 'Mercado Pago #' || p_payment;
begin
  insert into tur.pagos(payment_id, local_id, turno_id, monto, estado) values (p_payment, p_local, p_turno, p_monto, p_estado)
  on conflict (payment_id) do nothing;
  if not found then
    -- ya lo habíamos recibido: solo actualizamos el estado si cambió a aprobado
    if p_estado <> 'approved' or exists(select 1 from tur.pagos where payment_id = p_payment and estado = 'approved') then return jsonb_build_object('ok', true, 'repetido', true); end if;
    update tur.pagos set estado = p_estado where payment_id = p_payment;
  end if;
  if p_estado <> 'approved' then return jsonb_build_object('ok', true); end if;
  select * into t from tur.turnos where id = p_turno and local_id = p_local for update;
  if t.id is null then return jsonb_build_object('ok', false, 'error', 'turno'); end if;
  if t.estado = 'pendiente' or (t.estado = 'cancelado' and t.cancelado_por = 'cliente' and t.pago_vence is not null) then
    begin
      update tur.turnos set estado = 'confirmado', cancelado_por = null where id = t.id;
    exception when exclusion_violation then
      v_nota := 'Pagó tarde y el horario ya estaba tomado: devolvé la seña o reprogramá · ' || v_nota;
    end;
  end if;
  update tur.turnos set cobrado = cobrado + p_monto where id = t.id;
  insert into tur.cobros(local_id, turno_id, profesional_id, clave, cliente, tipo, medio, monto, detalle)
  values (p_local, t.id, t.profesional_id, tur._clave(t.tel), t.nombre, 'sena', 'mercadopago', p_monto, left(v_nota, 200));
  insert into tur.clientes(local_id, clave, nombre) select p_local, tur._clave(t.tel), t.nombre where t.tel <> '' on conflict (local_id, clave) do nothing;
  return jsonb_build_object('ok', true);
end $$;

-- tur_dueno con seña, vencimiento y Mercado Pago
create or replace function public.tur_dueno(p_local uuid, p_desde date default null, p_dias int default 1) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare l tur.locales; v_desde date := coalesce(p_desde, tur._hoy()); v_dias int := least(greatest(coalesce(p_dias,1),1),31);
  a timestamptz; b timestamptz;
begin
  perform tur._exigir_dueno(p_local);
  select * into l from tur.locales where id = p_local;
  a := v_desde::timestamp at time zone 'America/Argentina/Cordoba';
  b := (v_desde + v_dias)::timestamp at time zone 'America/Argentina/Cordoba';
  return jsonb_build_object(
    'local', jsonb_build_object('id', l.id, 'slug', l.slug, 'nombre', l.nombre, 'rubro', l.rubro, 'emoji', l.emoji, 'color', l.color, 'activo', l.activo,
      'tema', l.tema, 'eslogan', l.eslogan, 'logo_propio', l.logo, 'portada_propia', l.portada, 'fid_local_id', l.fid_local_id,
      'wa', l.wa, 'direccion', l.direccion, 'aviso', l.aviso, 'intervalo', l.intervalo, 'anticipacion_min', l.anticipacion_min,
      'dias_max', l.dias_max, 'cancelar_horas', l.cancelar_horas, 'inactivo_dias', l.inactivo_dias,
      'sena_modo', l.sena_modo, 'sena_valor', l.sena_valor, 'sena_minutos', l.sena_minutos, 'mp', exists(select 1 from tur.mp where local_id = l.id),
      'fidelidad', (select f.modo from fid.locales f where f.id = l.fid_local_id and f.activo)) || tur._marca(l),
    'hoy', tur._hoy(), 'desde', v_desde, 'dias', v_dias,
    'servicios', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'nombre', s.nombre, 'detalle', s.detalle, 'minutos', s.minutos, 'precio', s.precio,
         'activo', s.activo, 'orden', s.orden, 'categoria', s.categoria, 'foto', s.foto,
         'extras', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'nombre', x.nombre, 'minutos', x.minutos, 'precio', x.precio) order by x.orden, x.nombre)
                             from tur.adicionales x where x.servicio_id = s.id), '[]'::jsonb)) order by s.orden, s.nombre)
       from tur.servicios s where s.local_id = l.id), '[]'::jsonb),
    'profesionales', coalesce((select jsonb_agg(jsonb_build_object('id', pr.id, 'nombre', pr.nombre, 'detalle', pr.detalle, 'color', pr.color, 'activo', pr.activo, 'orden', pr.orden, 'comision', pr.comision,
         'servicios', (select coalesce(jsonb_agg(ps.servicio_id), '[]'::jsonb) from tur.prof_serv ps where ps.profesional_id = pr.id),
         'horarios', (select coalesce(jsonb_agg(jsonb_build_object('dia', h.dia, 'desde', to_char(h.desde, 'HH24:MI'), 'hasta', to_char(h.hasta, 'HH24:MI')) order by h.dia, h.desde), '[]'::jsonb)
                       from tur.horarios h where h.profesional_id = pr.id)) order by pr.orden, pr.nombre)
       from tur.profesionales pr where pr.local_id = l.id), '[]'::jsonb),
    'bloqueos', coalesce((select jsonb_agg(jsonb_build_object('id', bq.id, 'profesional_id', bq.profesional_id, 'desde', bq.desde, 'hasta', bq.hasta, 'motivo', bq.motivo) order by bq.desde)
       from tur.bloqueos bq where bq.local_id = l.id and bq.hasta > now()), '[]'::jsonb),
    'turnos', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'profesional_id', t.profesional_id, 'servicio', t.servicio, 'servicio_id', t.servicio_id, 'items', t.items, 'minutos', t.minutos, 'precio', t.precio,
         'cobrado', t.cobrado, 'sena', t.sena, 'pago_vence', t.pago_vence, 'inicio', t.inicio, 'fin', t.fin, 'nombre', t.nombre, 'tel', t.tel,
         'estado', case when t.estado = 'pendiente' and t.pago_vence < now() then 'cancelado' else t.estado end, 'origen', t.origen,
         'cancelado_por', case when t.estado = 'pendiente' and t.pago_vence < now() then 'cliente' else t.cancelado_por end,
         'recordado', t.recordado, 'creado', t.creado) order by t.inicio)
       from tur.turnos t where t.local_id = l.id and t.inicio >= a and t.inicio < b), '[]'::jsonb),
    'nuevos', (select count(*) from tur.turnos t where t.local_id = l.id and t.origen = 'web' and t.estado = 'confirmado' and t.creado > now() - interval '24 hours'),
    'proximos', (select count(*) from tur.turnos t where t.local_id = l.id and t.estado = 'confirmado' and t.inicio > now()));
end $$;

-- La dueña puede confirmar a mano un turno que esperaba la seña (si se la pagaron por transferencia)
create or replace function public.tur_dueno_estado(p_local uuid, p_turno uuid, p_estado text) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform tur._exigir_dueno(p_local);
  if p_estado not in ('confirmado','cancelado','ausente','atendido') then raise exception 'Estado no válido'; end if;
  begin
    update tur.turnos set estado = p_estado, cancelado_por = case when p_estado = 'cancelado' then 'local' else null end,
      pago_vence = case when p_estado = 'confirmado' then null else pago_vence end
     where id = p_turno and local_id = p_local;
  exception when exclusion_violation then
    raise exception 'No se puede: ese horario ya lo ocupa otro turno';
  end;
  if not found then raise exception 'No encontramos ese turno'; end if;
  return jsonb_build_object('ok', true);
end $$;

-- tur_admin con el estado de Mercado Pago
create or replace function public.tur_admin() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform tur._exigir_admin();
  return jsonb_build_object(
    'locales', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'slug', l.slug, 'nombre', l.nombre, 'rubro', l.rubro, 'emoji', l.emoji, 'color', l.color, 'activo', l.activo,
       'wa', l.wa, 'direccion', l.direccion, 'fid_local_id', l.fid_local_id,
       'mp', (select case when m.token like 'TEST-%' then 'prueba' else 'real' end from tur.mp m where m.local_id = l.id),
       'cartel', (select f.nombre from fid.locales f where f.id = l.fid_local_id),
       'profesionales', (select count(*) from tur.profesionales p where p.local_id = l.id and p.activo),
       'servicios', (select count(*) from tur.servicios s where s.local_id = l.id and s.activo),
       'proximos', (select count(*) from tur.turnos t where t.local_id = l.id and t.estado = 'confirmado' and t.inicio > now()),
       'mes', (select count(*) from tur.turnos t where t.local_id = l.id and t.estado <> 'cancelado' and t.inicio > now() - interval '30 days' and t.inicio <= now()),
       'duenos', (select coalesce(jsonb_agg(u.email), '[]'::jsonb) from tur.miembros m join auth.users u on u.id = m.user_id where m.local_id = l.id),
       'invitados', (select coalesce(jsonb_agg(i.email), '[]'::jsonb) from tur.invitaciones i where i.local_id = l.id)) order by l.creado desc)
      from tur.locales l), '[]'::jsonb),
    'carteles', coalesce((select jsonb_agg(jsonb_build_object('id', f.id, 'nombre', f.nombre, 'slug', f.slug) order by f.nombre) from fid.locales f), '[]'::jsonb));
end $$;

-- ===== Permisos =====
do $$ declare f record; begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'tur' or (n.nspname = 'public' and p.proname in ('tur_local','tur_reservar','tur_cancelar','tur_dueno_sena','tur_dueno_mp','tur_admin_mp',
             'tur_mp_cliente','tur_mp_dueno','tur_mp_token','tur_mp_pago','tur_dueno','tur_dueno_estado','tur_admin')) loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
  end loop;
end $$;
grant execute on function public.tur_local(text), public.tur_reservar(text, uuid[], uuid[], uuid, timestamptz, text, text, boolean, text), public.tur_cancelar(text)
  to anon, authenticated;
grant execute on function public.tur_dueno_sena(uuid, jsonb), public.tur_dueno_mp(uuid), public.tur_admin_mp(uuid, text),
  public.tur_dueno(uuid, date, int), public.tur_dueno_estado(uuid, uuid, text), public.tur_admin() to authenticated;
do $$ begin
  execute 'grant execute on function public.tur_mp_cliente(text), public.tur_mp_dueno(uuid, uuid, int), public.tur_mp_token(uuid), public.tur_mp_pago(uuid, text, uuid, int, text) to service_role';
exception when undefined_object then null; end $$;

-- Cada 5 minutos se liberan los turnos que no pagaron la seña a tiempo
do $$ begin
  if exists(select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'tur-expirar-senas';
    perform cron.schedule('tur-expirar-senas', '*/5 * * * *', 'select tur._expirar()');
  end if;
end $$;

-- (aplicada aparte como tur_mp_no_public_key) No aceptar la Public Key ni tokens cortados
create or replace function public.tur_admin_mp(p_local uuid, p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare k text := btrim(coalesce(p_token,''));
begin
  perform tur._exigir_admin();
  if k = '' then
    delete from tur.mp where local_id = p_local;
    return jsonb_build_object('ok', true, 'conectado', false);
  end if;
  if k ~* '^(APP_USR|TEST)-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    raise exception 'Eso es la Public Key. Copiá el Access Token (es más largo, termina en números)';
  end if;
  if length(k) < 60 then raise exception 'Ese no parece un Access Token completo de Mercado Pago'; end if;
  begin
    insert into tur.mp(local_id, token) values (p_local, k)
    on conflict (local_id) do update set token = excluded.token, actualizado = now();
  exception when check_violation then raise exception 'Ese no parece un Access Token de Mercado Pago (empieza con APP_USR- o TEST-)';
  end;
  return jsonb_build_object('ok', true, 'conectado', true);
end $$;
revoke all on function public.tur_admin_mp(uuid, text) from public, anon;
grant execute on function public.tur_admin_mp(uuid, text) to authenticated;
