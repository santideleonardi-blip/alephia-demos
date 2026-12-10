-- Logo y foto de portada de cada local (se ven arriba en la página del cartel).
-- Se guardan en el almacenamiento público "fid-imagenes": cualquiera las ve, solo Alephia o el dueño del local suben o borran.
-- En la base queda solo el nombre del archivo: <id del local>/logo-xxxx.jpg o <id del local>/portada-xxxx.jpg

alter table fid.locales add column if not exists logo text not null default ''
  check (logo = '' or logo ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/logo-[a-z0-9]{6,24}\.jpg$');
alter table fid.locales add column if not exists portada text not null default ''
  check (portada = '' or portada ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/portada-[a-z0-9]{6,24}\.jpg$');

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('fid-imagenes', 'fid-imagenes', true, 600000, array['image/jpeg'])
on conflict (id) do update set public = true, file_size_limit = 600000, allowed_mime_types = array['image/jpeg'];

-- ¿Puede subir o borrar este archivo? Solo dentro de la carpeta de un local suyo y con el nombre esperado.
create or replace function public.fid_imagen_permitida(p_name text) returns boolean
language plpgsql stable security definer set search_path = '' as $$
begin
  if coalesce(p_name,'') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/(logo|portada)-[a-z0-9]{6,24}\.jpg$' then return false; end if;
  return fid._es_dueno(split_part(p_name, '/', 1)::uuid);
end $$;

drop policy if exists fid_imagenes_subir on storage.objects;
drop policy if exists fid_imagenes_borrar on storage.objects;
create policy fid_imagenes_subir on storage.objects for insert to authenticated
  with check (bucket_id = 'fid-imagenes' and public.fid_imagen_permitida(name));
create policy fid_imagenes_borrar on storage.objects for delete to authenticated
  using (bucket_id = 'fid-imagenes' and public.fid_imagen_permitida(name));

-- Guardar cuál es el logo y la portada (null = no cambiar, '' = quitar). Devuelve los anteriores para borrarlos.
create or replace function public.fid_imagenes_guardar(p_local uuid, p_logo text default null, p_portada text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare l fid.locales;
begin
  perform fid._exigir_dueno(p_local);
  select * into l from fid.locales where id = p_local;
  if p_logo is not null and p_logo <> '' and split_part(p_logo, '/', 1) <> p_local::text then return jsonb_build_object('error', 'Imagen inválida'); end if;
  if p_portada is not null and p_portada <> '' and split_part(p_portada, '/', 1) <> p_local::text then return jsonb_build_object('error', 'Imagen inválida'); end if;
  begin
    update fid.locales set logo = coalesce(p_logo, logo), portada = coalesce(p_portada, portada) where id = p_local;
  exception when check_violation then return jsonb_build_object('error', 'Imagen inválida'); end;
  return jsonb_build_object('ok', true,
    'viejo_logo', case when p_logo is not null and l.logo <> '' and l.logo <> p_logo then l.logo end,
    'vieja_portada', case when p_portada is not null and l.portada <> '' and l.portada <> p_portada then l.portada end);
end $$;

-- Lo público del local ahora incluye logo y portada
create or replace function fid._publico(l fid.locales) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object('slug', l.slug, 'nombre', l.nombre, 'rubro', l.rubro, 'emoji', l.emoji, 'color', l.color,
    'logo', l.logo, 'portada', l.portada,
    'btn', l.btn, 'review', l.review_url, 'modo', l.modo,
    'sellos', jsonb_build_object('meta', l.sellos_meta, 'premio', l.sellos_premio),
    'puntos', jsonb_build_object('tipo', l.puntos_tipo, 'cada', l.puntos_cada, 'servicios', l.servicios, 'premios', l.premios))
$$;

-- El cartel pausado también muestra el logo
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
  return jsonb_build_object('local', fid._publico(l), 'tarjeta', case when c.id is null then null else fid._tarjeta(l, c) end);
end $$;

-- El dueño ve también el id del local (lo necesita para subir imágenes): ya lo tiene en fid_dueno.
-- Lista de Alephia: fid_admin usa _publico, así que ya trae logo y portada.

revoke all on function public.fid_imagen_permitida(text), public.fid_imagenes_guardar(uuid, text, text) from public, anon, authenticated;
grant execute on function public.fid_imagen_permitida(text), public.fid_imagenes_guardar(uuid, text, text) to authenticated;
grant execute on function public.fid_cartel(text, text) to anon, authenticated;
