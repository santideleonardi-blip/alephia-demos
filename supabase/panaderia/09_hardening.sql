-- 09 · Hardening (dic 2026)
-- Controles: SOC 2 CC6.1/CC6.6/CC7.2/C1.2 · ISO 27001 A.5.15, A.8.2, A.8.5, A.8.10, A.8.15, A.8.16 · ISO 27701 (minimización y retención)

-- 1) Bloqueo de la clave del mostrador: duración configurable y aviso en el registro
create or replace function pan._falla(p_clave text, p_max integer, p_minutos integer)
returns boolean language plpgsql security definer set search_path = '' as $$
declare v_bloq timestamptz;
begin
  insert into pan.intentos(clave, fallas, ultimo) values (p_clave, 1, now())
  on conflict (clave) do update set
    fallas = case when pan.intentos.ultimo < now() - interval '30 minutes' then 1 else pan.intentos.fallas + 1 end,
    ultimo = now(),
    bloqueado_hasta = case when (case when pan.intentos.ultimo < now() - interval '30 minutes' then 1 else pan.intentos.fallas + 1 end) >= p_max
                           then now() + make_interval(mins => p_minutos) else null end
  returning bloqueado_hasta into v_bloq;
  return v_bloq is not null;
end $$;
revoke all on function pan._falla(text, integer, integer) from public, anon, authenticated;

create or replace function public.pan_mostrador_entrar(p_negocio text, p_sucursal text, p_pin text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s pan.sucursales; v_tok text; v_base text; v_ip text; v_clave text; v_glob text;
begin
  select su.* into s from pan.sucursales su join pan.negocios n on n.id = su.negocio_id
   where n.slug = lower(coalesce(p_negocio,'')) and su.slug = lower(coalesce(p_sucursal,'')) and n.activo;
  v_base := 'mostrador:' || coalesce(s.id::text, left(lower(coalesce(p_negocio,'')) || '/' || lower(coalesce(p_sucursal,'')), 80));
  v_ip := pan._ip();
  v_clave := v_base || ':' || v_ip;
  v_glob := v_base || ':todas';
  if pan._bloqueado(v_clave) then
    return jsonb_build_object('error', 'Demasiados intentos desde este aparato. Probá de nuevo en unos minutos.');
  end if;
  if pan._bloqueado(v_glob) then
    return jsonb_build_object('error', 'Demasiados intentos. Probá de nuevo en unos minutos.');
  end if;
  if s.id is null or s.pin_hash is null or coalesce(p_pin,'') !~ '^[0-9]{4,6}$'
     or s.pin_hash <> extensions.crypt(p_pin, s.pin_hash) then
    perform pan._falla(v_clave, 8, 10);
    -- bloqueo general por sucursal: 30 fallas en 30 min frena el ingreso 30 min y queda en el registro
    if pan._falla(v_glob, 30, 30) and s.id is not null then
      perform pan._log(s.negocio_id, s.id, 'Sistema', 'seguridad',
        'Se frenó el ingreso al mostrador ' || s.nombre || ' por muchas claves incorrectas. Si no fueron ustedes, cambien la clave.');
    end if;
    return jsonb_build_object('error', 'Clave incorrecta');
  end if;
  delete from pan.intentos where clave = v_clave;
  v_tok := pan._token(24);
  insert into pan.sesiones(token_hash, sucursal_id, vence) values (pan._hash(v_tok), s.id, now() + interval '12 hours');
  perform pan._log(s.negocio_id, s.id, 'Mostrador', 'acceso', 'Se abrió el mostrador ' || s.nombre);
  return jsonb_build_object('token', v_tok, 'sucursal', s.nombre);
end $$;
revoke all on function public.pan_mostrador_entrar(text, text, text) from public;
grant execute on function public.pan_mostrador_entrar(text, text, text) to anon, authenticated;

-- 2) Claves del mostrador: rechazar secuencias fáciles (1234, 9876, 2468...)
create or replace function public.pan_set_clave(p_sucursal uuid, p_pin text)
returns void language plpgsql security definer set search_path = '' as $$
declare s pan.sucursales; i int; d int; paso_ok boolean := true;
begin
  select * into s from pan.sucursales where id = p_sucursal;
  if s.id is null then raise exception 'Sucursal no encontrada'; end if;
  perform pan._exigir_duena(s.negocio_id);
  if coalesce(p_pin,'') !~ '^[0-9]{4,6}$' then raise exception 'La clave del mostrador tiene que tener de 4 a 6 números.'; end if;
  d := substr(p_pin,2,1)::int - substr(p_pin,1,1)::int;
  for i in 2 .. length(p_pin) - 1 loop
    if substr(p_pin,i+1,1)::int - substr(p_pin,i,1)::int <> d then paso_ok := false; end if;
  end loop;
  if paso_ok or p_pin ~ '^(..)\1+$' or p_pin in ('0000','1212','2580','0852','1004','2000','1111') then
    raise exception 'Esa clave es muy fácil de adivinar. Elegí otra.'; end if;
  update pan.sucursales set pin_hash = extensions.crypt(p_pin, extensions.gen_salt('bf', 10)) where id = p_sucursal;
  delete from pan.sesiones where sucursal_id = p_sucursal;
  delete from pan.intentos where clave like 'mostrador:' || p_sucursal::text || ':%';
  perform pan._log(s.negocio_id, s.id, coalesce(auth.jwt()->>'email','Dueña'), 'ajustes', 'Cambió la clave del mostrador ' || s.nombre);
end $$;
revoke all on function public.pan_set_clave(uuid, text) from public, anon;
grant execute on function public.pan_set_clave(uuid, text) to authenticated;

-- 3) Cerrar todas las sesiones del mostrador (ante sospecha de acceso indebido)
create or replace function public.pan_cerrar_sesiones(p_negocio uuid)
returns integer language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  perform pan._exigir_duena(p_negocio);
  delete from pan.sesiones se using pan.sucursales su where su.id = se.sucursal_id and su.negocio_id = p_negocio;
  get diagnostics n = row_count;
  perform pan._log(p_negocio, null, coalesce(auth.jwt()->>'email','Dueña'), 'seguridad', 'Cerró todas las sesiones del mostrador (' || n || ')');
  return n;
end $$;
revoke all on function public.pan_cerrar_sesiones(uuid) from public, anon;
grant execute on function public.pan_cerrar_sesiones(uuid) to authenticated;

-- 4) Retención y minimización de datos (corre todos los días)
create or replace function pan.limpieza()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r jsonb := '{}'::jsonb; n int;
begin
  delete from pan.sesiones where vence < now();                                         get diagnostics n = row_count; r := r || jsonb_build_object('sesiones', n);
  delete from pan.intentos where ultimo < now() - interval '1 day'
     and (bloqueado_hasta is null or bloqueado_hasta < now());                         get diagnostics n = row_count; r := r || jsonb_build_object('intentos', n);
  delete from pan.llamados where creado < now() - interval '30 days';                   get diagnostics n = row_count; r := r || jsonb_build_object('llamados', n);
  delete from pan.club_recuperos where creado < now() - interval '30 days';             get diagnostics n = row_count; r := r || jsonb_build_object('recuperos', n);
  update pan.pedidos set nota = '' where nota <> '' and creado < now() - interval '90 days'; get diagnostics n = row_count; r := r || jsonb_build_object('notas', n);
  delete from pan.sugerencias where creado < now() - interval '365 days';               get diagnostics n = row_count; r := r || jsonb_build_object('sugerencias', n);
  delete from pan.registro where creado < now() - interval '2 years';                   get diagnostics n = row_count; r := r || jsonb_build_object('registro', n);
  return r;
end $$;
revoke all on function pan.limpieza() from public, anon, authenticated;

create extension if not exists pg_cron with schema pg_catalog;
select cron.unschedule(jobid) from cron.job where jobname = 'pan-limpieza';
select cron.schedule('pan-limpieza', '30 6 * * *', 'select pan.limpieza()');  -- 03:30 hora de Córdoba

-- 5) Mínimo privilegio en las tablas públicas del otro sistema (pedidos por teléfono)
revoke truncate, trigger, references on all tables in schema public from anon, authenticated;
revoke insert, update, delete on public.negocios, public.miembros, public.productos, public.pedidos_telefono from anon;
revoke insert, update, delete on public.miembros from authenticated;

-- 6) Seguro por defecto: las funciones nuevas no quedan abiertas a nadie hasta darles permiso a propósito
alter default privileges in schema public revoke execute on functions from public, anon, authenticated;
alter default privileges in schema pan revoke execute on functions from public, anon, authenticated;
