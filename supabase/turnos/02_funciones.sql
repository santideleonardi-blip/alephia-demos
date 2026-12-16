-- Funciones del turnero. Todas con search_path vacío y nombres completos.
-- Públicas (página de reservas): reciben el link del local o el código secreto del turno.
-- Dueña y Alephia: usan la cuenta de Supabase Auth.

-- ===== Ayudantes internos (no expuestos) =====
create or replace function tur._limpio(t text, maxlen int) returns text
language sql immutable set search_path = '' as $$
  select left(btrim(regexp_replace(coalesce(t,''), '[[:cntrl:]]+', ' ', 'g')), maxlen)
$$;

create or replace function tur._hash(t text) returns text
language sql immutable set search_path = '' as $$
  select encode(extensions.digest(coalesce(t,''), 'sha256'), 'hex')
$$;

create or replace function tur._tel(t text) returns text
language sql immutable set search_path = '' as $$
  select left(regexp_replace(coalesce(t,''), '\D', '', 'g'), 15)
$$;

create or replace function tur._es_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select (select auth.uid()) is not null and exists(select 1 from privado.admins where user_id = (select auth.uid()))
$$;

create or replace function tur._exigir_admin() returns void
language plpgsql stable security definer set search_path = '' as $$
begin
  if not tur._es_admin() then raise exception 'No tenés permiso para esto' using errcode = '42501'; end if;
end $$;

create or replace function tur._exigir_dueno(p_local uuid) returns void
language plpgsql stable security definer set search_path = '' as $$
begin
  if not ((select auth.uid()) is not null and (
      exists(select 1 from tur.miembros m where m.local_id = p_local and m.user_id = (select auth.uid())) or tur._es_admin())) then
    raise exception 'No tenés permiso para esto' using errcode = '42501';
  end if;
end $$;

create or replace function tur._local(p_slug text) returns tur.locales
language sql stable security definer set search_path = '' as $$
  select * from tur.locales where slug = lower(coalesce(p_slug,''))
$$;

-- Hoy en Córdoba
create or replace function tur._hoy() returns date
language sql stable set search_path = '' as $$
  select (now() at time zone 'America/Argentina/Cordoba')::date
$$;

-- Horarios libres de un servicio en un día. Devuelve cada inicio posible con el profesional que lo puede tomar.
create or replace function tur._libres(l tur.locales, p_serv uuid, p_prof uuid, p_fecha date)
returns table(inicio timestamptz, profesional_id uuid)
language sql stable security definer set search_path = '' as $$
  with s as (
    select sv.minutos from tur.servicios sv where sv.id = p_serv and sv.local_id = l.id and sv.activo
  ), p as (
    select pr.id from tur.profesionales pr
      join tur.prof_serv ps on ps.profesional_id = pr.id and ps.servicio_id = p_serv
     where pr.local_id = l.id and pr.activo and (p_prof is null or pr.id = p_prof)
  ), h as (
    select hz.profesional_id,
           (p_fecha + hz.desde) at time zone 'America/Argentina/Cordoba' as d,
           (p_fecha + hz.hasta) at time zone 'America/Argentina/Cordoba' as hh
      from tur.horarios hz join p on p.id = hz.profesional_id
     where hz.dia = extract(dow from p_fecha)::int
  ), c as (
    select h.profesional_id, g.ini, g.ini + make_interval(mins => s.minutos) as fin
      from h cross join s
      cross join lateral generate_series(h.d, h.hh - make_interval(mins => s.minutos), make_interval(mins => l.intervalo)) as g(ini)
  )
  select distinct c.ini, c.profesional_id from c
   where p_fecha between tur._hoy() and tur._hoy() + l.dias_max
     and c.ini >= now() + make_interval(mins => l.anticipacion_min)
     and not exists(select 1 from tur.turnos t where t.profesional_id = c.profesional_id and t.estado <> 'cancelado'
                     and tstzrange(t.inicio, t.fin, '[)') && tstzrange(c.ini, c.fin, '[)'))
     and not exists(select 1 from tur.bloqueos b where b.local_id = l.id and (b.profesional_id is null or b.profesional_id = c.profesional_id)
                     and tstzrange(b.desde, b.hasta, '[)') && tstzrange(c.ini, c.fin, '[)'))
$$;

-- Lo que el público puede ver de un turno
create or replace function tur._turno_pub(t tur.turnos) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('servicio', t.servicio, 'minutos', t.minutos, 'precio', t.precio, 'inicio', t.inicio, 'fin', t.fin,
    'nombre', t.nombre, 'estado', t.estado, 'cancelado_por', t.cancelado_por,
    'profesional', (select pr.nombre from tur.profesionales pr where pr.id = t.profesional_id),
    'puede_cancelar', t.estado = 'confirmado' and t.inicio - make_interval(hours => (select l.cancelar_horas from tur.locales l where l.id = t.local_id)) > now(),
    'local', (select jsonb_build_object('slug', l.slug, 'nombre', l.nombre, 'emoji', l.emoji, 'color', l.color, 'wa', l.wa,
                'direccion', l.direccion, 'cancelar_horas', l.cancelar_horas) from tur.locales l where l.id = t.local_id))
$$;

-- ===== Página de reservas (público) =====

-- Datos del local, servicios y profesionales
create or replace function public.tur_local(p_slug text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare l tur.locales;
begin
  l := tur._local(p_slug);
  if l.id is null then return jsonb_build_object('error', 'No encontramos este local'); end if;
  if not l.activo then return jsonb_build_object('pausado', true, 'nombre', l.nombre, 'emoji', l.emoji, 'color', l.color); end if;
  return jsonb_build_object(
    'local', jsonb_build_object('slug', l.slug, 'nombre', l.nombre, 'rubro', l.rubro, 'emoji', l.emoji, 'color', l.color,
       'wa', l.wa, 'direccion', l.direccion, 'aviso', l.aviso, 'dias_max', l.dias_max, 'cancelar_horas', l.cancelar_horas),
    'servicios', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'nombre', s.nombre, 'detalle', s.detalle, 'minutos', s.minutos, 'precio', s.precio) order by s.orden, s.nombre)
       from tur.servicios s where s.local_id = l.id and s.activo
        and exists(select 1 from tur.prof_serv ps join tur.profesionales pr on pr.id = ps.profesional_id where ps.servicio_id = s.id and pr.activo)), '[]'::jsonb),
    'profesionales', coalesce((select jsonb_agg(jsonb_build_object('id', pr.id, 'nombre', pr.nombre, 'detalle', pr.detalle, 'color', pr.color,
         'servicios', (select coalesce(jsonb_agg(ps.servicio_id), '[]'::jsonb) from tur.prof_serv ps where ps.profesional_id = pr.id)) order by pr.orden, pr.nombre)
       from tur.profesionales pr where pr.local_id = l.id and pr.activo), '[]'::jsonb));
end $$;

-- Días con al menos un horario libre (para pintar el calendario)
create or replace function public.tur_dias(p_slug text, p_serv uuid, p_prof uuid default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare l tur.locales;
begin
  l := tur._local(p_slug);
  if l.id is null or not l.activo then return '[]'::jsonb; end if;
  return coalesce((select jsonb_agg(d::date order by d)
    from generate_series(tur._hoy(), tur._hoy() + l.dias_max, interval '1 day') d
    where exists(select 1 from tur._libres(l, p_serv, p_prof, d::date))), '[]'::jsonb);
end $$;

-- Horarios libres de un día. "cualquiera" = sin elegir profesional.
create or replace function public.tur_libres(p_slug text, p_serv uuid, p_prof uuid, p_fecha date) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare l tur.locales;
begin
  l := tur._local(p_slug);
  if l.id is null or not l.activo then return '[]'::jsonb; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('t', x.inicio, 'hora', to_char(x.inicio at time zone 'America/Argentina/Cordoba', 'HH24:MI'), 'profs', x.profs) order by x.inicio)
    from (select f.inicio, jsonb_agg(f.profesional_id) profs from tur._libres(l, p_serv, p_prof, p_fecha) f group by f.inicio) x), '[]'::jsonb);
end $$;

-- Reservar (o cambiar un turno: p_reemplaza = código del turno anterior)
create or replace function public.tur_reservar(p_slug text, p_serv uuid, p_prof uuid, p_inicio timestamptz,
  p_nombre text, p_tel text, p_acepto boolean, p_reemplaza text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare l tur.locales; s tur.servicios; v_prof uuid; v_tel text; v_nombre text; v_tok text; v_viejo tur.turnos; t tur.turnos;
begin
  l := tur._local(p_slug);
  if l.id is null or not l.activo then raise exception 'Este local no está tomando turnos por ahora'; end if;
  if not coalesce(p_acepto, false) then raise exception 'Tildá la casilla para reservar'; end if;
  v_nombre := tur._limpio(p_nombre, 40); v_tel := tur._tel(p_tel);
  if v_nombre = '' then raise exception 'Escribí tu nombre'; end if;
  if length(v_tel) < 8 then raise exception 'Revisá el número de celular'; end if;
  select * into s from tur.servicios where id = p_serv and local_id = l.id and activo;
  if s.id is null then raise exception 'Ese servicio ya no está disponible'; end if;

  if p_reemplaza is not null then
    select * into v_viejo from tur.turnos where token_hash = tur._hash(p_reemplaza) and local_id = l.id;
    if v_viejo.id is null or v_viejo.estado <> 'confirmado' then raise exception 'No encontramos el turno que querés cambiar'; end if;
    if v_viejo.inicio - make_interval(hours => l.cancelar_horas) <= now() then
      raise exception 'Ya no se puede cambiar este turno por acá: escribile al local';
    end if;
    update tur.turnos set estado = 'cancelado', cancelado_por = 'cliente' where id = v_viejo.id;
  end if;

  -- Frenos: hasta 3 turnos por venir con el mismo celular, y no más de 20 reservas web en 10 minutos por local
  if (select count(*) from tur.turnos where local_id = l.id and tel = v_tel and estado = 'confirmado' and inicio > now()) >= 3 then
    raise exception 'Ya tenés 3 turnos reservados en este local. Si necesitás otro, escribile al local.';
  end if;
  if (select count(*) from tur.turnos where local_id = l.id and origen = 'web' and creado > now() - interval '10 minutes') >= 20 then
    raise exception 'Hay muchas reservas en este momento. Probá de nuevo en unos minutos.';
  end if;

  select f.profesional_id into v_prof from tur._libres(l, p_serv, p_prof, (p_inicio at time zone 'America/Argentina/Cordoba')::date) f
   where f.inicio = p_inicio order by random() limit 1;
  if v_prof is null then raise exception 'Ese horario ya no está libre. Elegí otro.'; end if;

  v_tok := encode(extensions.gen_random_bytes(16), 'hex');
  begin
    insert into tur.turnos(local_id, profesional_id, servicio_id, servicio, minutos, precio, inicio, fin, nombre, tel, token_hash, origen)
    values (l.id, v_prof, s.id, s.nombre, s.minutos, s.precio, p_inicio, p_inicio + make_interval(mins => s.minutos), v_nombre, v_tel, tur._hash(v_tok), 'web')
    returning * into t;
  exception when exclusion_violation then
    raise exception 'Ese horario ya no está libre. Elegí otro.';
  end;
  return jsonb_build_object('codigo', v_tok, 'turno', tur._turno_pub(t));
end $$;

-- Mi turno (con el código secreto que quedó en el celu)
create or replace function public.tur_mi_turno(p_codigo text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare t tur.turnos;
begin
  if coalesce(p_codigo,'') !~ '^[a-f0-9]{32}$' then return null; end if;
  select * into t from tur.turnos where token_hash = tur._hash(p_codigo);
  if t.id is null then return null; end if;
  return tur._turno_pub(t);
end $$;

create or replace function public.tur_cancelar(p_codigo text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare t tur.turnos;
begin
  if coalesce(p_codigo,'') !~ '^[a-f0-9]{32}$' then raise exception 'No encontramos ese turno'; end if;
  select * into t from tur.turnos where token_hash = tur._hash(p_codigo);
  if t.id is null then raise exception 'No encontramos ese turno'; end if;
  if t.estado <> 'confirmado' then return tur._turno_pub(t); end if;
  if not (tur._turno_pub(t)->>'puede_cancelar')::boolean then raise exception 'Ya no se puede cancelar por acá: escribile al local'; end if;
  update tur.turnos set estado = 'cancelado', cancelado_por = 'cliente' where id = t.id returning * into t;
  return tur._turno_pub(t);
end $$;

-- ===== Panel de la dueña =====
create or replace function public.tur_reclamar() returns integer
language plpgsql security definer set search_path = '' as $$
declare v_email text; n integer;
begin
  select lower(email) into v_email from auth.users where id = (select auth.uid()) and email_confirmed_at is not null;
  if v_email is null then return 0; end if;
  insert into tur.miembros(local_id, user_id) select local_id, (select auth.uid()) from tur.invitaciones where email = v_email on conflict do nothing;
  get diagnostics n = row_count;
  delete from tur.invitaciones where email = v_email;
  return n;
end $$;

create or replace function public.tur_mis_locales() returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'slug', l.slug, 'nombre', l.nombre, 'emoji', l.emoji, 'color', l.color) order by l.nombre), '[]'::jsonb)
  from tur.locales l
  where exists(select 1 from tur.miembros m where m.local_id = l.id and m.user_id = (select auth.uid()))
     or tur._es_admin()
$$;

-- Todo lo del local y los turnos de p_dias días desde p_desde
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
      'wa', l.wa, 'direccion', l.direccion, 'aviso', l.aviso, 'intervalo', l.intervalo, 'anticipacion_min', l.anticipacion_min,
      'dias_max', l.dias_max, 'cancelar_horas', l.cancelar_horas),
    'hoy', tur._hoy(), 'desde', v_desde, 'dias', v_dias,
    'servicios', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'nombre', s.nombre, 'detalle', s.detalle, 'minutos', s.minutos, 'precio', s.precio, 'activo', s.activo, 'orden', s.orden) order by s.orden, s.nombre)
       from tur.servicios s where s.local_id = l.id), '[]'::jsonb),
    'profesionales', coalesce((select jsonb_agg(jsonb_build_object('id', pr.id, 'nombre', pr.nombre, 'detalle', pr.detalle, 'color', pr.color, 'activo', pr.activo, 'orden', pr.orden,
         'servicios', (select coalesce(jsonb_agg(ps.servicio_id), '[]'::jsonb) from tur.prof_serv ps where ps.profesional_id = pr.id),
         'horarios', (select coalesce(jsonb_agg(jsonb_build_object('dia', h.dia, 'desde', to_char(h.desde, 'HH24:MI'), 'hasta', to_char(h.hasta, 'HH24:MI')) order by h.dia, h.desde), '[]'::jsonb)
                       from tur.horarios h where h.profesional_id = pr.id)) order by pr.orden, pr.nombre)
       from tur.profesionales pr where pr.local_id = l.id), '[]'::jsonb),
    'bloqueos', coalesce((select jsonb_agg(jsonb_build_object('id', bq.id, 'profesional_id', bq.profesional_id, 'desde', bq.desde, 'hasta', bq.hasta, 'motivo', bq.motivo) order by bq.desde)
       from tur.bloqueos bq where bq.local_id = l.id and bq.hasta > now()), '[]'::jsonb),
    'turnos', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'profesional_id', t.profesional_id, 'servicio', t.servicio, 'minutos', t.minutos, 'precio', t.precio,
         'inicio', t.inicio, 'fin', t.fin, 'nombre', t.nombre, 'tel', t.tel, 'estado', t.estado, 'origen', t.origen, 'cancelado_por', t.cancelado_por,
         'recordado', t.recordado, 'creado', t.creado) order by t.inicio)
       from tur.turnos t where t.local_id = l.id and t.inicio >= a and t.inicio < b), '[]'::jsonb),
    'nuevos', (select count(*) from tur.turnos t where t.local_id = l.id and t.origen = 'web' and t.estado = 'confirmado' and t.creado > now() - interval '24 hours'),
    'proximos', (select count(*) from tur.turnos t where t.local_id = l.id and t.estado = 'confirmado' and t.inicio > now()));
end $$;

-- Cambiar el estado de un turno (cancelar, vino, no vino, volver a confirmado)
create or replace function public.tur_dueno_estado(p_local uuid, p_turno uuid, p_estado text) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform tur._exigir_dueno(p_local);
  if p_estado not in ('confirmado','cancelado','ausente','atendido') then raise exception 'Estado no válido'; end if;
  begin
    update tur.turnos set estado = p_estado, cancelado_por = case when p_estado = 'cancelado' then 'local' else null end
     where id = p_turno and local_id = p_local;
  exception when exclusion_violation then
    raise exception 'No se puede: ese horario ya lo ocupa otro turno';
  end;
  if not found then raise exception 'No encontramos ese turno'; end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.tur_dueno_recordado(p_local uuid, p_turno uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform tur._exigir_dueno(p_local);
  update tur.turnos set recordado = now() where id = p_turno and local_id = p_local;
  return jsonb_build_object('ok', true);
end $$;

-- La dueña anota un turno (por teléfono o en persona). Puede ser fuera de horario, pero no encima de otro turno.
create or replace function public.tur_dueno_agregar(p_local uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare s tur.servicios; v_prof uuid; v_ini timestamptz; v_min int; v_nombre text;
begin
  perform tur._exigir_dueno(p_local);
  v_prof := (p->>'profesional_id')::uuid;
  if not exists(select 1 from tur.profesionales where id = v_prof and local_id = p_local) then raise exception 'Elegí quién atiende'; end if;
  select * into s from tur.servicios where id = (p->>'servicio_id')::uuid and local_id = p_local;
  if s.id is null then raise exception 'Elegí el servicio'; end if;
  v_ini := (p->>'inicio')::timestamptz;
  if v_ini is null then raise exception 'Elegí día y hora'; end if;
  v_min := coalesce(nullif(p->>'minutos','')::int, s.minutos);
  if v_min not between 5 and 480 then raise exception 'Revisá la duración'; end if;
  v_nombre := tur._limpio(p->>'nombre', 40);
  if v_nombre = '' then raise exception 'Escribí el nombre del cliente'; end if;
  begin
    insert into tur.turnos(local_id, profesional_id, servicio_id, servicio, minutos, precio, inicio, fin, nombre, tel, origen)
    values (p_local, v_prof, s.id, s.nombre, v_min, s.precio, v_ini, v_ini + make_interval(mins => v_min), v_nombre, tur._tel(p->>'tel'), 'local');
  exception when exclusion_violation then
    raise exception 'Ese horario se pisa con otro turno de la misma persona';
  end;
  return jsonb_build_object('ok', true);
end $$;

-- Guardar un servicio (nuevo o existente). Uno nuevo lo hacen todos los profesionales activos.
create or replace function public.tur_dueno_servicio(p_local uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  perform tur._exigir_dueno(p_local);
  begin
    if nullif(p->>'id','') is null then
      insert into tur.servicios(local_id, nombre, detalle, minutos, precio, activo, orden)
      values (p_local, tur._limpio(p->>'nombre', 60), tur._limpio(p->>'detalle', 120), (p->>'minutos')::int, coalesce((p->>'precio')::int, 0),
              coalesce((p->>'activo')::boolean, true), coalesce((select max(orden) + 1 from tur.servicios where local_id = p_local), 0))
      returning id into v_id;
      insert into tur.prof_serv(profesional_id, servicio_id) select pr.id, v_id from tur.profesionales pr where pr.local_id = p_local and pr.activo;
    else
      v_id := (p->>'id')::uuid;
      update tur.servicios set nombre = tur._limpio(p->>'nombre', 60), detalle = tur._limpio(p->>'detalle', 120), minutos = (p->>'minutos')::int,
        precio = coalesce((p->>'precio')::int, 0), activo = coalesce((p->>'activo')::boolean, activo)
       where id = v_id and local_id = p_local;
      if not found then raise exception 'No encontramos ese servicio'; end if;
    end if;
  exception when check_violation or not_null_violation or invalid_text_representation or numeric_value_out_of_range then
    raise exception 'Revisá los datos: nombre, duración (5 a 480 minutos) y precio';
  end;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

-- Quitar un servicio: si ya tuvo turnos queda oculto (para el historial)
create or replace function public.tur_dueno_servicio_quitar(p_local uuid, p_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform tur._exigir_dueno(p_local);
  if exists(select 1 from tur.turnos where servicio_id = p_id) then
    update tur.servicios set activo = false where id = p_id and local_id = p_local;
  else
    delete from tur.servicios where id = p_id and local_id = p_local;
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- Guardar un profesional con sus servicios y su horario semanal
create or replace function public.tur_dueno_prof(p_local uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_id uuid; h jsonb;
begin
  perform tur._exigir_dueno(p_local);
  begin
    if nullif(p->>'id','') is null then
      insert into tur.profesionales(local_id, nombre, detalle, color, activo, orden)
      values (p_local, tur._limpio(p->>'nombre', 40), tur._limpio(p->>'detalle', 60), coalesce(p->>'color', '#7c3aed'), coalesce((p->>'activo')::boolean, true),
              coalesce((select max(orden) + 1 from tur.profesionales where local_id = p_local), 0))
      returning id into v_id;
    else
      v_id := (p->>'id')::uuid;
      update tur.profesionales set nombre = tur._limpio(p->>'nombre', 40), detalle = tur._limpio(p->>'detalle', 60),
        color = coalesce(p->>'color', color), activo = coalesce((p->>'activo')::boolean, activo)
       where id = v_id and local_id = p_local;
      if not found then raise exception 'No encontramos a esa persona'; end if;
    end if;
    if p ? 'servicios' then
      delete from tur.prof_serv where profesional_id = v_id;
      insert into tur.prof_serv(profesional_id, servicio_id)
      select v_id, s.id from tur.servicios s where s.local_id = p_local
         and s.id in (select (x #>> '{}')::uuid from jsonb_array_elements(coalesce(p->'servicios','[]'::jsonb)) x);
    end if;
    if p ? 'horarios' then
      if jsonb_array_length(p->'horarios') > 30 then raise exception 'Demasiados tramos de horario'; end if;
      delete from tur.horarios where profesional_id = v_id;
      for h in select * from jsonb_array_elements(p->'horarios') loop
        insert into tur.horarios(profesional_id, dia, desde, hasta) values (v_id, (h->>'dia')::int, (h->>'desde')::time, (h->>'hasta')::time);
      end loop;
    end if;
  exception when check_violation or not_null_violation or invalid_text_representation or invalid_datetime_format or datetime_field_overflow then
    raise exception 'Revisá los datos: nombre, color y horarios (el "desde" tiene que ser antes del "hasta")';
  end;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

-- Quitar a alguien: no se puede si tiene turnos por venir
create or replace function public.tur_dueno_prof_quitar(p_local uuid, p_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform tur._exigir_dueno(p_local);
  if exists(select 1 from tur.turnos where profesional_id = p_id and estado = 'confirmado' and inicio > now()) then
    raise exception 'Tiene turnos por venir: cancelalos o pasalos a otra persona antes de quitarla';
  end if;
  if exists(select 1 from tur.turnos where profesional_id = p_id) then
    update tur.profesionales set activo = false where id = p_id and local_id = p_local;
  else
    delete from tur.profesionales where id = p_id and local_id = p_local;
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- Bloquear días u horas (feriado, vacaciones). Sin profesional = todo el local.
create or replace function public.tur_dueno_bloqueo(p_local uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_prof uuid := nullif(p->>'profesional_id','')::uuid;
begin
  perform tur._exigir_dueno(p_local);
  if v_prof is not null and not exists(select 1 from tur.profesionales where id = v_prof and local_id = p_local) then raise exception 'No encontramos a esa persona'; end if;
  begin
    insert into tur.bloqueos(local_id, profesional_id, desde, hasta, motivo)
    values (p_local, v_prof, (p->>'desde')::timestamptz, (p->>'hasta')::timestamptz, tur._limpio(p->>'motivo', 60));
  exception when check_violation or not_null_violation or invalid_datetime_format or datetime_field_overflow then
    raise exception 'Revisá las fechas: el "desde" tiene que ser antes del "hasta"';
  end;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.tur_dueno_bloqueo_quitar(p_local uuid, p_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform tur._exigir_dueno(p_local);
  delete from tur.bloqueos where id = p_id and local_id = p_local;
  return jsonb_build_object('ok', true);
end $$;

-- Ajustes de la dueña
create or replace function public.tur_dueno_cfg(p_local uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform tur._exigir_dueno(p_local);
  begin
    update tur.locales set
      wa = case when p ? 'wa' then tur._tel(p->>'wa') else wa end,
      direccion = case when p ? 'direccion' then tur._limpio(p->>'direccion', 120) else direccion end,
      aviso = case when p ? 'aviso' then tur._limpio(p->>'aviso', 300) else aviso end,
      intervalo = coalesce((p->>'intervalo')::int, intervalo),
      anticipacion_min = coalesce((p->>'anticipacion_min')::int, anticipacion_min),
      dias_max = coalesce((p->>'dias_max')::int, dias_max),
      cancelar_horas = coalesce((p->>'cancelar_horas')::int, cancelar_horas)
    where id = p_local;
  exception when check_violation or invalid_text_representation or numeric_value_out_of_range then
    raise exception 'Revisá los valores de los ajustes';
  end;
  return jsonb_build_object('ok', true);
end $$;

-- ===== Panel de Alephia =====
create or replace function public.tur_admin() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform tur._exigir_admin();
  return coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'slug', l.slug, 'nombre', l.nombre, 'rubro', l.rubro, 'emoji', l.emoji, 'color', l.color, 'activo', l.activo,
     'profesionales', (select count(*) from tur.profesionales p where p.local_id = l.id and p.activo),
     'servicios', (select count(*) from tur.servicios s where s.local_id = l.id and s.activo),
     'proximos', (select count(*) from tur.turnos t where t.local_id = l.id and t.estado = 'confirmado' and t.inicio > now()),
     'mes', (select count(*) from tur.turnos t where t.local_id = l.id and t.estado <> 'cancelado' and t.inicio > now() - interval '30 days' and t.inicio <= now()),
     'duenos', (select coalesce(jsonb_agg(u.email), '[]'::jsonb) from tur.miembros m join auth.users u on u.id = m.user_id where m.local_id = l.id),
     'invitados', (select coalesce(jsonb_agg(i.email), '[]'::jsonb) from tur.invitaciones i where i.local_id = l.id)) order by l.creado desc)
    from tur.locales l), '[]'::jsonb);
end $$;

create or replace function public.tur_admin_guardar(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_email text;
begin
  perform tur._exigir_admin();
  begin
    if nullif(p->>'id','') is null then
      insert into tur.locales(slug, nombre, rubro, emoji, color, activo, wa, direccion)
      values (lower(coalesce(p->>'slug','')), tur._limpio(p->>'nombre', 60), tur._limpio(p->>'rubro', 40), coalesce(nullif(tur._limpio(p->>'emoji', 8),''), '✂️'),
              coalesce(p->>'color','#7c3aed'), coalesce((p->>'activo')::boolean, true), tur._tel(p->>'wa'), tur._limpio(p->>'direccion', 120))
      returning id into v_id;
      if coalesce((p->>'ejemplo')::boolean, false) then perform tur._ejemplo(v_id); end if;
    else
      v_id := (p->>'id')::uuid;
      update tur.locales set nombre = tur._limpio(p->>'nombre', 60), rubro = tur._limpio(p->>'rubro', 40),
        emoji = coalesce(nullif(tur._limpio(p->>'emoji', 8),''), emoji), color = coalesce(p->>'color', color),
        activo = coalesce((p->>'activo')::boolean, activo),
        wa = case when p ? 'wa' then tur._tel(p->>'wa') else wa end,
        direccion = case when p ? 'direccion' then tur._limpio(p->>'direccion', 120) else direccion end
      where id = v_id;
      if not found then return jsonb_build_object('error', 'No existe ese local'); end if;
    end if;
  exception
    when unique_violation then return jsonb_build_object('error', 'Ya hay un local con ese link');
    when check_violation or not_null_violation or invalid_text_representation then
      return jsonb_build_object('error', 'Revisá los datos: nombre, link (solo minúsculas, números y guiones) y color');
  end;
  v_email := lower(btrim(coalesce(p->>'email_dueno','')));
  if v_email <> '' then
    if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then return jsonb_build_object('error', 'Revisá el email de la dueña'); end if;
    if exists(select 1 from auth.users u where lower(u.email) = v_email and u.email_confirmed_at is not null) then
      insert into tur.miembros(local_id, user_id) select v_id, u.id from auth.users u where lower(u.email) = v_email on conflict do nothing;
    else
      insert into tur.invitaciones(email, local_id) values (v_email, v_id) on conflict do nothing;
    end if;
  end if;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

-- Datos de ejemplo para un local de muestra (estética)
create or replace function tur._ejemplo(p_local uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare a uuid; b uuid; s1 uuid; s2 uuid; s3 uuid; s4 uuid; d int;
begin
  insert into tur.servicios(local_id, nombre, detalle, minutos, precio, orden) values (p_local, 'Limpieza facial profunda', 'Con extracción e hidratación', 60, 25000, 0) returning id into s1;
  insert into tur.servicios(local_id, nombre, detalle, minutos, precio, orden) values (p_local, 'Perfilado de cejas', 'Con pinza o cera', 20, 8000, 1) returning id into s2;
  insert into tur.servicios(local_id, nombre, detalle, minutos, precio, orden) values (p_local, 'Depilación piernas completas', 'Cera descartable', 45, 18000, 2) returning id into s3;
  insert into tur.servicios(local_id, nombre, detalle, minutos, precio, orden) values (p_local, 'Masaje descontracturante', 'Espalda y cuello', 50, 22000, 3) returning id into s4;
  insert into tur.profesionales(local_id, nombre, detalle, color, orden) values (p_local, 'Sofi', 'Faciales y cejas', '#a855f7', 0) returning id into a;
  insert into tur.profesionales(local_id, nombre, detalle, color, orden) values (p_local, 'Caro', 'Depilación y masajes', '#ec4899', 1) returning id into b;
  insert into tur.prof_serv values (a, s1), (a, s2), (b, s2), (b, s3), (b, s4);
  for d in 1..5 loop
    insert into tur.horarios(profesional_id, dia, desde, hasta) values (a, d, '09:00', '13:00'), (a, d, '15:00', '19:00'), (b, d, '10:00', '18:00');
  end loop;
  insert into tur.horarios(profesional_id, dia, desde, hasta) values (a, 6, '09:00', '13:00'), (b, 6, '09:00', '13:00');
end $$;

-- ===== Permisos =====
do $$ declare f record; begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where (n.nspname = 'public' and p.proname like 'tur\_%') or n.nspname = 'tur' loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
  end loop;
end $$;

grant execute on function public.tur_local(text), public.tur_dias(text, uuid, uuid), public.tur_libres(text, uuid, uuid, date),
  public.tur_reservar(text, uuid, uuid, timestamptz, text, text, boolean, text), public.tur_mi_turno(text), public.tur_cancelar(text)
  to anon, authenticated;

grant execute on function public.tur_reclamar(), public.tur_mis_locales(), public.tur_dueno(uuid, date, int),
  public.tur_dueno_estado(uuid, uuid, text), public.tur_dueno_recordado(uuid, uuid), public.tur_dueno_agregar(uuid, jsonb),
  public.tur_dueno_servicio(uuid, jsonb), public.tur_dueno_servicio_quitar(uuid, uuid),
  public.tur_dueno_prof(uuid, jsonb), public.tur_dueno_prof_quitar(uuid, uuid),
  public.tur_dueno_bloqueo(uuid, jsonb), public.tur_dueno_bloqueo_quitar(uuid, uuid), public.tur_dueno_cfg(uuid, jsonb),
  public.tur_admin(), public.tur_admin_guardar(jsonb)
  to authenticated;
