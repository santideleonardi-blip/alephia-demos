-- Turnero v2: categorías, fotos, adicionales, varios servicios por turno (carrito), estilo editable,
-- unión con el cartel NFC + QR (el dueño del cartel maneja las reservas desde el mismo panel).

-- ===== Tablas =====
alter table tur.locales
  add column if not exists fid_local_id uuid unique references fid.locales(id) on delete set null,
  add column if not exists eslogan text not null default 'Reservá tu turno fácil y rápido' check (length(eslogan) <= 80),
  add column if not exists tema text not null default 'suave' check (tema in ('claro','suave','oscuro')),
  add column if not exists logo text not null default ''
    check (logo = '' or logo ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/logo-[a-z0-9]{6,24}\.jpg$'),
  add column if not exists portada text not null default ''
    check (portada = '' or portada ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/portada-[a-z0-9]{6,24}\.jpg$');

alter table tur.servicios
  add column if not exists categoria text not null default '' check (length(categoria) <= 40),
  add column if not exists foto text not null default ''
    check (foto = '' or foto ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/srv-[a-z0-9]{6,24}\.jpg$');
alter table tur.servicios drop constraint if exists servicios_detalle_check;
alter table tur.servicios add constraint servicios_detalle_check check (length(detalle) <= 1000);

-- Extras opcionales de un servicio (ej: "Remoción" +20 min +$5.000)
create table if not exists tur.adicionales (
  id uuid primary key default gen_random_uuid(),
  servicio_id uuid not null references tur.servicios(id) on delete cascade,
  nombre text not null check (length(nombre) between 1 and 60),
  minutos smallint not null default 0 check (minutos between 0 and 240),
  precio integer not null default 0 check (precio between 0 and 100000000),
  orden smallint not null default 0
);
create index if not exists adicionales_servicio on tur.adicionales(servicio_id);
alter table tur.adicionales enable row level security;
revoke all on tur.adicionales from public, anon, authenticated;

-- Lo que se reservó en cada turno: [{n: nombre, min, precio, extras: [{n, min, precio}]}]
alter table tur.turnos add column if not exists items jsonb not null default '[]'::jsonb
  check (jsonb_typeof(items) = 'array' and pg_column_size(items) < 8000);
alter table tur.turnos drop constraint if exists turnos_servicio_check;
alter table tur.turnos add constraint turnos_servicio_check check (length(servicio) <= 300);

-- ===== Imágenes del turnero (logo, portada y foto de cada servicio) =====
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('tur-imagenes', 'tur-imagenes', true, 600000, array['image/jpeg'])
on conflict (id) do update set public = true, file_size_limit = 600000, allowed_mime_types = array['image/jpeg'];

-- ===== Ayudantes =====
-- Dueño: miembro del turnero, o del cartel unido a este turnero, o Alephia
create or replace function tur._es_dueno(p_local uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select (select auth.uid()) is not null and (
    exists(select 1 from tur.miembros m where m.local_id = p_local and m.user_id = (select auth.uid()))
    or exists(select 1 from tur.locales l join fid.miembros fm on fm.local_id = l.fid_local_id
               where l.id = p_local and fm.user_id = (select auth.uid()))
    or tur._es_admin())
$$;

create or replace function tur._exigir_dueno(p_local uuid) returns void
language plpgsql stable security definer set search_path = '' as $$
begin
  if not tur._es_dueno(p_local) then raise exception 'No tenés permiso para esto' using errcode = '42501'; end if;
end $$;

create or replace function public.tur_imagen_permitida(p_name text) returns boolean
language plpgsql stable security definer set search_path = '' as $$
begin
  if coalesce(p_name,'') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/(logo|portada|srv)-[a-z0-9]{6,24}\.jpg$' then return false; end if;
  return tur._es_dueno(split_part(p_name, '/', 1)::uuid);
end $$;

drop policy if exists tur_imagenes_subir on storage.objects;
drop policy if exists tur_imagenes_borrar on storage.objects;
create policy tur_imagenes_subir on storage.objects for insert to authenticated
  with check (bucket_id = 'tur-imagenes' and public.tur_imagen_permitida(name));
create policy tur_imagenes_borrar on storage.objects for delete to authenticated
  using (bucket_id = 'tur-imagenes' and public.tur_imagen_permitida(name));

-- Minutos y precio de lo que eligió el cliente. Valida que todo sea del local y que los extras sean de los servicios elegidos.
create or replace function tur._carrito(p_local uuid, p_servs uuid[], p_extras uuid[]) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_items jsonb; v_min int; v_precio int; n int;
begin
  p_servs := coalesce(p_servs, '{}'); p_extras := coalesce(p_extras, '{}');
  if cardinality(p_servs) = 0 then raise exception 'Elegí al menos un servicio'; end if;
  if cardinality(p_servs) > 5 then raise exception 'Podés elegir hasta 5 servicios por turno'; end if;
  if cardinality(p_servs) <> (select count(distinct x) from unnest(p_servs) x) then raise exception 'Revisá los servicios elegidos'; end if;
  select count(*) into n from tur.servicios s where s.id = any(p_servs) and s.local_id = p_local and s.activo;
  if n <> cardinality(p_servs) then raise exception 'Alguno de los servicios ya no está disponible'; end if;
  select count(*) into n from tur.adicionales a where a.id = any(p_extras) and a.servicio_id = any(p_servs);
  if n <> (select count(distinct x) from unnest(p_extras) x) then raise exception 'Alguno de los adicionales ya no está disponible'; end if;
  select jsonb_agg(jsonb_build_object('n', s.nombre, 'min', s.minutos, 'precio', s.precio,
           'extras', coalesce((select jsonb_agg(jsonb_build_object('n', a.nombre, 'min', a.minutos, 'precio', a.precio) order by a.orden, a.nombre)
                               from tur.adicionales a where a.servicio_id = s.id and a.id = any(p_extras)), '[]'::jsonb))
           order by array_position(p_servs, s.id)),
         sum(s.minutos) + coalesce((select sum(a.minutos) from tur.adicionales a where a.id = any(p_extras)), 0),
         sum(s.precio) + coalesce((select sum(a.precio) from tur.adicionales a where a.id = any(p_extras)), 0)
    into v_items, v_min, v_precio
    from tur.servicios s where s.id = any(p_servs);
  if v_min > 600 then raise exception 'Es demasiado para un solo turno: sacá dos turnos o escribile al local'; end if;
  return jsonb_build_object('items', v_items, 'minutos', v_min, 'precio', v_precio,
    'nombre', (select string_agg(s.nombre, ' + ' order by array_position(p_servs, s.id)) from tur.servicios s where s.id = any(p_servs)));
end $$;

-- Horarios libres para un turno de p_min minutos con todos los servicios p_servs (la misma persona los hace todos)
drop function if exists tur._libres(tur.locales, uuid, uuid, date);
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
                     and tstzrange(t.inicio, t.fin, '[)') && tstzrange(c.ini, c.fin, '[)'))
     and not exists(select 1 from tur.bloqueos b where b.local_id = l.id and (b.profesional_id is null or b.profesional_id = c.profesional_id)
                     and tstzrange(b.desde, b.hasta, '[)') && tstzrange(c.ini, c.fin, '[)'))
$$;

-- Logo y portada: los del turnero, o si no tiene, los del cartel unido
create or replace function tur._marca(l tur.locales) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'logo', case when l.logo <> '' then 'tur-imagenes/' || l.logo
                 when f.logo is not null and f.logo <> '' then 'fid-imagenes/' || f.logo else '' end,
    'portada', case when l.portada <> '' then 'tur-imagenes/' || l.portada
                    when f.portada is not null and f.portada <> '' then 'fid-imagenes/' || f.portada else '' end)
  from (select 1) x left join fid.locales f on f.id = l.fid_local_id
$$;

create or replace function tur._turno_pub(t tur.turnos) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('servicio', t.servicio, 'items', t.items, 'minutos', t.minutos, 'precio', t.precio, 'inicio', t.inicio, 'fin', t.fin,
    'nombre', t.nombre, 'estado', t.estado, 'cancelado_por', t.cancelado_por,
    'profesional', (select pr.nombre from tur.profesionales pr where pr.id = t.profesional_id),
    'puede_cancelar', t.estado = 'confirmado' and t.inicio - make_interval(hours => (select l.cancelar_horas from tur.locales l where l.id = t.local_id)) > now(),
    'local', (select jsonb_build_object('slug', l.slug, 'nombre', l.nombre, 'emoji', l.emoji, 'color', l.color, 'tema', l.tema, 'wa', l.wa,
                'direccion', l.direccion, 'cancelar_horas', l.cancelar_horas) || tur._marca(l) from tur.locales l where l.id = t.local_id))
$$;

-- ===== Página de reservas (público) =====
drop function if exists public.tur_dias(text, uuid, uuid);
drop function if exists public.tur_libres(text, uuid, uuid, date);
drop function if exists public.tur_reservar(text, uuid, uuid, timestamptz, text, text, boolean, text);

create or replace function public.tur_local(p_slug text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare l tur.locales;
begin
  l := tur._local(p_slug);
  if l.id is null then return jsonb_build_object('error', 'No encontramos este local'); end if;
  if not l.activo then return jsonb_build_object('pausado', true, 'nombre', l.nombre, 'emoji', l.emoji, 'color', l.color, 'tema', l.tema) || tur._marca(l); end if;
  return jsonb_build_object(
    'local', jsonb_build_object('slug', l.slug, 'nombre', l.nombre, 'rubro', l.rubro, 'emoji', l.emoji, 'color', l.color, 'tema', l.tema, 'eslogan', l.eslogan,
       'wa', l.wa, 'direccion', l.direccion, 'aviso', l.aviso, 'dias_max', l.dias_max, 'cancelar_horas', l.cancelar_horas) || tur._marca(l),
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

create or replace function public.tur_dias(p_slug text, p_servs uuid[], p_extras uuid[], p_prof uuid default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare l tur.locales; c jsonb;
begin
  l := tur._local(p_slug);
  if l.id is null or not l.activo then return '[]'::jsonb; end if;
  c := tur._carrito(l.id, p_servs, p_extras);
  return coalesce((select jsonb_agg(d::date order by d)
    from generate_series(tur._hoy(), tur._hoy() + l.dias_max, interval '1 day') d
    where exists(select 1 from tur._libres(l, p_servs, (c->>'minutos')::int, p_prof, d::date))), '[]'::jsonb);
end $$;

create or replace function public.tur_libres(p_slug text, p_servs uuid[], p_extras uuid[], p_prof uuid, p_fecha date) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare l tur.locales; c jsonb;
begin
  l := tur._local(p_slug);
  if l.id is null or not l.activo then return '[]'::jsonb; end if;
  c := tur._carrito(l.id, p_servs, p_extras);
  return coalesce((select jsonb_agg(jsonb_build_object('t', x.inicio, 'hora', to_char(x.inicio at time zone 'America/Argentina/Cordoba', 'HH24:MI'), 'profs', x.profs) order by x.inicio)
    from (select f.inicio, jsonb_agg(f.profesional_id) profs from tur._libres(l, p_servs, (c->>'minutos')::int, p_prof, p_fecha) f group by f.inicio) x), '[]'::jsonb);
end $$;

create or replace function public.tur_reservar(p_slug text, p_servs uuid[], p_extras uuid[], p_prof uuid, p_inicio timestamptz,
  p_nombre text, p_tel text, p_acepto boolean, p_reemplaza text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare l tur.locales; c jsonb; v_min int; v_prof uuid; v_tel text; v_nombre text; v_tok text; v_viejo tur.turnos; t tur.turnos;
begin
  l := tur._local(p_slug);
  if l.id is null or not l.activo then raise exception 'Este local no está tomando turnos por ahora'; end if;
  if not coalesce(p_acepto, false) then raise exception 'Tildá la casilla para reservar'; end if;
  v_nombre := tur._limpio(p_nombre, 40); v_tel := tur._tel(p_tel);
  if v_nombre = '' then raise exception 'Escribí tu nombre'; end if;
  if length(v_tel) < 8 then raise exception 'Revisá el número de celular'; end if;
  c := tur._carrito(l.id, p_servs, p_extras); v_min := (c->>'minutos')::int;

  if p_reemplaza is not null then
    select * into v_viejo from tur.turnos where token_hash = tur._hash(p_reemplaza) and local_id = l.id;
    if v_viejo.id is null or v_viejo.estado <> 'confirmado' then raise exception 'No encontramos el turno que querés cambiar'; end if;
    if v_viejo.inicio - make_interval(hours => l.cancelar_horas) <= now() then
      raise exception 'Ya no se puede cambiar este turno por acá: escribile al local';
    end if;
    update tur.turnos set estado = 'cancelado', cancelado_por = 'cliente' where id = v_viejo.id;
  end if;

  if (select count(*) from tur.turnos where local_id = l.id and tel = v_tel and estado = 'confirmado' and inicio > now()) >= 3 then
    raise exception 'Ya tenés 3 turnos reservados en este local. Si necesitás otro, escribile al local.';
  end if;
  if (select count(*) from tur.turnos where local_id = l.id and origen = 'web' and creado > now() - interval '10 minutes') >= 20 then
    raise exception 'Hay muchas reservas en este momento. Probá de nuevo en unos minutos.';
  end if;

  select f.profesional_id into v_prof from tur._libres(l, p_servs, v_min, p_prof, (p_inicio at time zone 'America/Argentina/Cordoba')::date) f
   where f.inicio = p_inicio order by random() limit 1;
  if v_prof is null then raise exception 'Ese horario ya no está libre. Elegí otro.'; end if;

  v_tok := encode(extensions.gen_random_bytes(16), 'hex');
  begin
    insert into tur.turnos(local_id, profesional_id, servicio_id, servicio, items, minutos, precio, inicio, fin, nombre, tel, token_hash, origen)
    values (l.id, v_prof, p_servs[1], c->>'nombre', c->'items', v_min, (c->>'precio')::int, p_inicio, p_inicio + make_interval(mins => v_min),
            v_nombre, v_tel, tur._hash(v_tok), 'web')
    returning * into t;
  exception when exclusion_violation then
    raise exception 'Ese horario ya no está libre. Elegí otro.';
  end;
  return jsonb_build_object('codigo', v_tok, 'turno', tur._turno_pub(t));
end $$;

-- ===== Panel del dueño =====
create or replace function public.tur_mis_locales() returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'slug', l.slug, 'nombre', l.nombre, 'emoji', l.emoji, 'color', l.color, 'fid_local_id', l.fid_local_id) order by l.nombre), '[]'::jsonb)
  from tur.locales l
  where exists(select 1 from tur.miembros m where m.local_id = l.id and m.user_id = (select auth.uid()))
     or exists(select 1 from fid.miembros fm where fm.local_id = l.fid_local_id and fm.user_id = (select auth.uid()))
$$;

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
      'dias_max', l.dias_max, 'cancelar_horas', l.cancelar_horas) || tur._marca(l),
    'hoy', tur._hoy(), 'desde', v_desde, 'dias', v_dias,
    'servicios', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'nombre', s.nombre, 'detalle', s.detalle, 'minutos', s.minutos, 'precio', s.precio,
         'activo', s.activo, 'orden', s.orden, 'categoria', s.categoria, 'foto', s.foto,
         'extras', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'nombre', x.nombre, 'minutos', x.minutos, 'precio', x.precio) order by x.orden, x.nombre)
                             from tur.adicionales x where x.servicio_id = s.id), '[]'::jsonb)) order by s.orden, s.nombre)
       from tur.servicios s where s.local_id = l.id), '[]'::jsonb),
    'profesionales', coalesce((select jsonb_agg(jsonb_build_object('id', pr.id, 'nombre', pr.nombre, 'detalle', pr.detalle, 'color', pr.color, 'activo', pr.activo, 'orden', pr.orden,
         'servicios', (select coalesce(jsonb_agg(ps.servicio_id), '[]'::jsonb) from tur.prof_serv ps where ps.profesional_id = pr.id),
         'horarios', (select coalesce(jsonb_agg(jsonb_build_object('dia', h.dia, 'desde', to_char(h.desde, 'HH24:MI'), 'hasta', to_char(h.hasta, 'HH24:MI')) order by h.dia, h.desde), '[]'::jsonb)
                       from tur.horarios h where h.profesional_id = pr.id)) order by pr.orden, pr.nombre)
       from tur.profesionales pr where pr.local_id = l.id), '[]'::jsonb),
    'bloqueos', coalesce((select jsonb_agg(jsonb_build_object('id', bq.id, 'profesional_id', bq.profesional_id, 'desde', bq.desde, 'hasta', bq.hasta, 'motivo', bq.motivo) order by bq.desde)
       from tur.bloqueos bq where bq.local_id = l.id and bq.hasta > now()), '[]'::jsonb),
    'turnos', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'profesional_id', t.profesional_id, 'servicio', t.servicio, 'items', t.items, 'minutos', t.minutos, 'precio', t.precio,
         'inicio', t.inicio, 'fin', t.fin, 'nombre', t.nombre, 'tel', t.tel, 'estado', t.estado, 'origen', t.origen, 'cancelado_por', t.cancelado_por,
         'recordado', t.recordado, 'creado', t.creado) order by t.inicio)
       from tur.turnos t where t.local_id = l.id and t.inicio >= a and t.inicio < b), '[]'::jsonb),
    'nuevos', (select count(*) from tur.turnos t where t.local_id = l.id and t.origen = 'web' and t.estado = 'confirmado' and t.creado > now() - interval '24 hours'),
    'proximos', (select count(*) from tur.turnos t where t.local_id = l.id and t.estado = 'confirmado' and t.inicio > now()));
end $$;

-- Servicio con categoría, foto y adicionales (los adicionales que llegan reemplazan a los de antes)
create or replace function public.tur_dueno_servicio(p_local uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_foto text := coalesce(p->>'foto',''); x jsonb; i int := 0; v_vieja text;
begin
  perform tur._exigir_dueno(p_local);
  if v_foto <> '' and split_part(v_foto, '/', 1) <> p_local::text then raise exception 'Foto inválida'; end if;
  begin
    if nullif(p->>'id','') is null then
      insert into tur.servicios(local_id, nombre, detalle, minutos, precio, activo, orden, categoria, foto)
      values (p_local, tur._limpio(p->>'nombre', 60), left(btrim(coalesce(p->>'detalle','')), 1000), (p->>'minutos')::int, coalesce((p->>'precio')::int, 0),
              coalesce((p->>'activo')::boolean, true), coalesce((select max(orden) + 1 from tur.servicios where local_id = p_local), 0),
              tur._limpio(p->>'categoria', 40), v_foto)
      returning id into v_id;
      insert into tur.prof_serv(profesional_id, servicio_id) select pr.id, v_id from tur.profesionales pr where pr.local_id = p_local and pr.activo;
    else
      v_id := (p->>'id')::uuid;
      select foto into v_vieja from tur.servicios where id = v_id and local_id = p_local;
      update tur.servicios set nombre = tur._limpio(p->>'nombre', 60), detalle = left(btrim(coalesce(p->>'detalle','')), 1000), minutos = (p->>'minutos')::int,
        precio = coalesce((p->>'precio')::int, 0), activo = coalesce((p->>'activo')::boolean, activo),
        categoria = tur._limpio(p->>'categoria', 40), foto = case when p ? 'foto' then v_foto else foto end,
        orden = coalesce((p->>'orden')::int, orden)
       where id = v_id and local_id = p_local;
      if not found then raise exception 'No encontramos ese servicio'; end if;
    end if;
    if p ? 'extras' then
      if jsonb_array_length(p->'extras') > 10 then raise exception 'Hasta 10 adicionales por servicio'; end if;
      delete from tur.adicionales where servicio_id = v_id;
      for x in select * from jsonb_array_elements(p->'extras') loop
        insert into tur.adicionales(servicio_id, nombre, minutos, precio, orden)
        values (v_id, tur._limpio(x->>'nombre', 60), coalesce((x->>'minutos')::int, 0), coalesce((x->>'precio')::int, 0), i);
        i := i + 1;
      end loop;
    end if;
  exception when check_violation or not_null_violation or invalid_text_representation or numeric_value_out_of_range then
    raise exception 'Revisá los datos: nombre, duración (5 a 480 minutos), precio y adicionales';
  end;
  return jsonb_build_object('ok', true, 'id', v_id,
    'vieja_foto', case when p ? 'foto' and coalesce(v_vieja,'') <> '' and v_vieja <> v_foto then v_vieja end);
end $$;

-- Ordenar servicios (lista de ids en el orden nuevo)
create or replace function public.tur_dueno_orden(p_local uuid, p_ids uuid[]) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform tur._exigir_dueno(p_local);
  update tur.servicios s set orden = array_position(p_ids, s.id) - 1 where s.local_id = p_local and s.id = any(p_ids);
  return jsonb_build_object('ok', true);
end $$;

-- Ajustes de la dueña, ahora también el estilo de la página
create or replace function public.tur_dueno_cfg(p_local uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform tur._exigir_dueno(p_local);
  begin
    update tur.locales set
      wa = case when p ? 'wa' then tur._tel(p->>'wa') else wa end,
      direccion = case when p ? 'direccion' then tur._limpio(p->>'direccion', 120) else direccion end,
      aviso = case when p ? 'aviso' then tur._limpio(p->>'aviso', 300) else aviso end,
      eslogan = case when p ? 'eslogan' then tur._limpio(p->>'eslogan', 80) else eslogan end,
      color = coalesce(p->>'color', color),
      tema = coalesce(p->>'tema', tema),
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

-- Logo y portada propios del turnero (null = no cambiar, '' = quitar). Devuelve los anteriores para borrarlos.
create or replace function public.tur_imagenes_guardar(p_local uuid, p_logo text default null, p_portada text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare l tur.locales;
begin
  perform tur._exigir_dueno(p_local);
  select * into l from tur.locales where id = p_local;
  if coalesce(nullif(p_logo,''), p_local::text || '/') not like p_local::text || '/%' or coalesce(nullif(p_portada,''), p_local::text || '/') not like p_local::text || '/%' then
    raise exception 'Imagen inválida';
  end if;
  begin
    update tur.locales set logo = coalesce(p_logo, logo), portada = coalesce(p_portada, portada) where id = p_local;
  exception when check_violation then raise exception 'Imagen inválida'; end;
  return jsonb_build_object('ok', true,
    'viejo_logo', case when p_logo is not null and l.logo <> '' and l.logo <> p_logo then l.logo end,
    'vieja_portada', case when p_portada is not null and l.portada <> '' and l.portada <> p_portada then l.portada end);
end $$;

-- ===== Alephia =====
create or replace function public.tur_admin() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform tur._exigir_admin();
  return jsonb_build_object(
    'locales', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'slug', l.slug, 'nombre', l.nombre, 'rubro', l.rubro, 'emoji', l.emoji, 'color', l.color, 'activo', l.activo,
       'wa', l.wa, 'direccion', l.direccion, 'fid_local_id', l.fid_local_id,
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

create or replace function public.tur_admin_guardar(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_email text; v_fid uuid := nullif(p->>'fid_local_id','')::uuid;
begin
  perform tur._exigir_admin();
  begin
    if nullif(p->>'id','') is null then
      insert into tur.locales(slug, nombre, rubro, emoji, color, activo, wa, direccion, fid_local_id)
      values (lower(coalesce(p->>'slug','')), tur._limpio(p->>'nombre', 60), tur._limpio(p->>'rubro', 40), coalesce(nullif(tur._limpio(p->>'emoji', 8),''), '✂️'),
              coalesce(p->>'color','#7c3aed'), coalesce((p->>'activo')::boolean, true), tur._tel(p->>'wa'), tur._limpio(p->>'direccion', 120), v_fid)
      returning id into v_id;
      if coalesce((p->>'ejemplo')::boolean, false) then perform tur._ejemplo(v_id); end if;
    else
      v_id := (p->>'id')::uuid;
      update tur.locales set nombre = tur._limpio(p->>'nombre', 60), rubro = tur._limpio(p->>'rubro', 40),
        emoji = coalesce(nullif(tur._limpio(p->>'emoji', 8),''), emoji), color = coalesce(p->>'color', color),
        activo = coalesce((p->>'activo')::boolean, activo),
        wa = case when p ? 'wa' then tur._tel(p->>'wa') else wa end,
        direccion = case when p ? 'direccion' then tur._limpio(p->>'direccion', 120) else direccion end,
        fid_local_id = case when p ? 'fid_local_id' then v_fid else fid_local_id end
      where id = v_id;
      if not found then return jsonb_build_object('error', 'No existe ese local'); end if;
    end if;
  exception
    when unique_violation then return jsonb_build_object('error', 'Ya hay un local con ese link, o ese cartel ya está unido a otro turnero');
    when foreign_key_violation then return jsonb_build_object('error', 'No existe ese cartel');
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

create or replace function public.tur_admin_borrar(p_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform tur._exigir_admin();
  delete from tur.locales where id = p_id;
  return jsonb_build_object('ok', true);
end $$;

-- Ejemplo con categorías y adicionales
create or replace function tur._ejemplo(p_local uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare a uuid; b uuid; s1 uuid; s2 uuid; s3 uuid; s4 uuid; s5 uuid; d int;
begin
  insert into tur.servicios(local_id, categoria, nombre, detalle, minutos, precio, orden) values
    (p_local, 'Faciales', 'Limpieza facial profunda', 'Limpieza con extracción, exfoliación e hidratación. Ideal para empezar a cuidar tu piel.', 60, 25000, 0) returning id into s1;
  insert into tur.servicios(local_id, categoria, nombre, detalle, minutos, precio, orden) values
    (p_local, 'Faciales', 'Perfilado de cejas', 'Diseño según la forma de tu cara, con pinza o cera.', 20, 8000, 1) returning id into s2;
  insert into tur.servicios(local_id, categoria, nombre, detalle, minutos, precio, orden) values
    (p_local, 'Depilación', 'Piernas completas', 'Cera descartable, para pieles sensibles.', 45, 18000, 2) returning id into s3;
  insert into tur.servicios(local_id, categoria, nombre, detalle, minutos, precio, orden) values
    (p_local, 'Uñas', 'Semipermanente en manos', 'Esmaltado semipermanente con limado y cutículas.', 60, 15000, 3) returning id into s4;
  insert into tur.servicios(local_id, categoria, nombre, detalle, minutos, precio, orden) values
    (p_local, 'Masajes', 'Masaje descontracturante', 'Espalda, cuello y hombros.', 50, 22000, 4) returning id into s5;
  insert into tur.adicionales(servicio_id, nombre, minutos, precio, orden) values
    (s4, 'Remoción de esmaltado anterior', 20, 5000, 0), (s4, 'Diseño en 2 uñas', 10, 3000, 1), (s1, 'Mascarilla de colágeno', 15, 6000, 0);
  insert into tur.profesionales(local_id, nombre, detalle, color, orden) values (p_local, 'Sofi', 'Faciales y uñas', '#a855f7', 0) returning id into a;
  insert into tur.profesionales(local_id, nombre, detalle, color, orden) values (p_local, 'Caro', 'Depilación, uñas y masajes', '#ec4899', 1) returning id into b;
  insert into tur.prof_serv values (a, s1), (a, s2), (a, s4), (b, s2), (b, s3), (b, s4), (b, s5);
  for d in 1..5 loop
    insert into tur.horarios(profesional_id, dia, desde, hasta) values (a, d, '09:00', '13:00'), (a, d, '15:00', '19:00'), (b, d, '10:00', '18:00');
  end loop;
  insert into tur.horarios(profesional_id, dia, desde, hasta) values (a, 6, '09:00', '13:00'), (b, 6, '09:00', '13:00');
end $$;

-- ===== El cartel: botón "Sacar turno" =====
-- Si el cartel está unido a un turnero activo, la página del cartel recibe su link.
alter table fid.eventos drop constraint if exists eventos_tipo_check;
alter table fid.eventos add constraint eventos_tipo_check check (tipo in ('scan','review','ig','wa','wifi','turnos'));

create or replace function public.fid_evento(p_slug text, p_tipo text) returns void
language plpgsql security definer set search_path = '' as $$
declare l fid.locales;
begin
  if p_tipo not in ('review','ig','wa','wifi','turnos') then return; end if;
  l := fid._local(p_slug);
  if l.id is null or not l.activo then return; end if;
  insert into fid.eventos(local_id, tipo) values (l.id, p_tipo);
end $$;

-- ===== Permisos =====
do $$ declare f record; begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where (n.nspname = 'public' and p.proname like 'tur\_%') or n.nspname = 'tur' loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
  end loop;
end $$;

grant execute on function public.tur_local(text), public.tur_dias(text, uuid[], uuid[], uuid), public.tur_libres(text, uuid[], uuid[], uuid, date),
  public.tur_reservar(text, uuid[], uuid[], uuid, timestamptz, text, text, boolean, text), public.tur_mi_turno(text), public.tur_cancelar(text)
  to anon, authenticated;

grant execute on function public.tur_reclamar(), public.tur_mis_locales(), public.tur_dueno(uuid, date, int),
  public.tur_dueno_estado(uuid, uuid, text), public.tur_dueno_recordado(uuid, uuid), public.tur_dueno_agregar(uuid, jsonb),
  public.tur_dueno_servicio(uuid, jsonb), public.tur_dueno_servicio_quitar(uuid, uuid), public.tur_dueno_orden(uuid, uuid[]),
  public.tur_dueno_prof(uuid, jsonb), public.tur_dueno_prof_quitar(uuid, uuid),
  public.tur_dueno_bloqueo(uuid, jsonb), public.tur_dueno_bloqueo_quitar(uuid, uuid), public.tur_dueno_cfg(uuid, jsonb),
  public.tur_imagenes_guardar(uuid, text, text), public.tur_imagen_permitida(text),
  public.tur_admin(), public.tur_admin_guardar(jsonb), public.tur_admin_borrar(uuid)
  to authenticated;
grant execute on function public.fid_evento(text, text) to anon, authenticated;

-- El cartel recibe el link del turnero unido (si está activo)
create or replace function public.fid_cartel(p_slug text, p_disp text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare l fid.locales; c fid.clientes;
begin
  l := fid._local(p_slug);
  if l.id is null then return jsonb_build_object('error', 'No encontramos este cartel'); end if;
  if not l.activo then
    return jsonb_build_object('pausado', true, 'nombre', l.nombre, 'emoji', l.emoji, 'color', l.color, 'logo', l.logo, 'portada', l.portada);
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
  return jsonb_build_object('local', fid._publico(l) || jsonb_build_object('canje_en_local', l.toque is not null,
      'turnero', (select t.slug from tur.locales t where t.fid_local_id = l.id and t.activo)),
    'tarjeta', case when c.id is null then null else fid._tarjeta(l, c) end);
end $$;
grant execute on function public.fid_cartel(text, text) to anon, authenticated;

-- El panel de Alephia guarda también el botón de turnos (link a otro sistema de turnos que ya use el local)
create or replace function public.fid_admin_guardar(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_btn jsonb; v_slug text; v_email text; b jsonb; v_turl text;
begin
  perform fid._exigir_admin();
  b := coalesce(p->'btn', '{}'::jsonb);
  v_turl := btrim(coalesce(b->'turnos'->>'url',''));
  if v_turl !~ '^https://[^\s<>"]+$' or length(v_turl) > 400 then v_turl := ''; end if;
  v_btn := jsonb_build_object(
    'google', jsonb_build_object('on', coalesce((b->'google'->>'on')::boolean, false)),
    'ig',   jsonb_build_object('on', coalesce((b->'ig'->>'on')::boolean, false), 'user', left(regexp_replace(regexp_replace(regexp_replace(btrim(coalesce(b->'ig'->>'user','')), '^(https?://)?(www\.)?instagram\.com/', '', 'i'), '[/?#].*$', ''), '[^A-Za-z0-9._]', '', 'g'), 30)),
    'wa',   jsonb_build_object('on', coalesce((b->'wa'->>'on')::boolean, false), 'num', regexp_replace(coalesce(b->'wa'->>'num',''), '\D', '', 'g')),
    'wifi', jsonb_build_object('on', coalesce((b->'wifi'->>'on')::boolean, false), 'red', fid._limpio(b->'wifi'->>'red', 32), 'clave', left(coalesce(b->'wifi'->>'clave',''), 63)),
    'turnos', jsonb_build_object('on', coalesce((b->'turnos'->>'on')::boolean, false), 'url', v_turl));
  if (v_btn->'ig'->>'on')::boolean and v_btn->'ig'->>'user' = '' then return jsonb_build_object('error', 'Falta el usuario de Instagram'); end if;
  if (v_btn->'wa'->>'on')::boolean and length(v_btn->'wa'->>'num') < 8 then return jsonb_build_object('error', 'Falta el número de WhatsApp'); end if;
  if (v_btn->'wifi'->>'on')::boolean and v_btn->'wifi'->>'red' = '' then return jsonb_build_object('error', 'Falta el nombre de la red de Wi-Fi'); end if;
  if (v_btn->'turnos'->>'on')::boolean and v_turl = '' then return jsonb_build_object('error', 'Falta el link del sistema de turnos (tiene que empezar con https://)'); end if;
  begin
    if p->>'id' is null then
      v_slug := lower(coalesce(p->>'slug',''));
      insert into fid.locales(slug, nombre, rubro, emoji, color, btn, review_url, destino, destino_url, modo, precio, vence, sellos_premio, plan, wa_dueno, notas)
      values (v_slug, fid._limpio(p->>'nombre', 60), fid._limpio(p->>'rubro', 40), coalesce(nullif(fid._limpio(p->>'emoji', 8),''), '🏪'), coalesce(p->>'color','#0f9d8a'),
              v_btn, coalesce(p->>'review',''), coalesce(p->>'destino','pagina'), coalesce(p->>'destino_url',''), coalesce(p->>'modo','ninguno'),
              coalesce((p->>'precio')::int, 0), coalesce((p->>'vence')::date, current_date + 30), coalesce(nullif(fid._limpio(p->>'sellos_premio', 60),''), 'Un regalo de la casa'), coalesce(p->>'plan','intermedio'),
              regexp_replace(coalesce(p->>'wa_dueno',''), '\D', '', 'g'), left(coalesce(p->>'notas',''), 1000))
      returning id into v_id;
    else
      v_id := (p->>'id')::uuid;
      update fid.locales set nombre = fid._limpio(p->>'nombre', 60), rubro = fid._limpio(p->>'rubro', 40),
        emoji = coalesce(nullif(fid._limpio(p->>'emoji', 8),''), emoji), color = coalesce(p->>'color', color), btn = v_btn,
        review_url = coalesce(p->>'review',''), destino = coalesce(p->>'destino','pagina'), destino_url = coalesce(p->>'destino_url',''),
        modo = coalesce(p->>'modo', modo), precio = coalesce((p->>'precio')::int, precio), vence = coalesce((p->>'vence')::date, vence),
        sellos_premio = coalesce(nullif(fid._limpio(p->>'sellos_premio', 60),''), sellos_premio), plan = coalesce(p->>'plan', plan),
        wa_dueno = coalesce(regexp_replace(p->>'wa_dueno', '\D', '', 'g'), wa_dueno), notas = coalesce(left(p->>'notas', 1000), notas)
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
revoke all on function public.fid_admin_guardar(jsonb) from public, anon;
grant execute on function public.fid_admin_guardar(jsonb) to authenticated;

-- El turnero aparece en el panel de Alephia como sistema
insert into adm.sistemas(id, nombre, emoji, planes, orden) values ('turnos', 'Turnos', '📅', '{}', 6) on conflict (id) do nothing;
