-- Panel v2: recuperar tarjeta, renovar QR, opciones validadas, promos y fotos

-- ---------- 2. Recuperar la tarjeta en un celular nuevo ----------
create table pan.club_recuperos (
  id bigint generated always as identity primary key,
  club_id uuid not null references pan.club(id) on delete cascade,
  sucursal_id uuid not null references pan.sucursales(id) on delete cascade,
  mesa_id uuid not null references pan.mesas(id) on delete cascade,
  nuevo_hash text not null check (nuevo_hash ~ '^[a-f0-9]{64}$'),
  estado text not null default 'pendiente' check (estado in ('pendiente','ok','rechazado','vencido')),
  creado timestamptz not null default now()
);
create index on pan.club_recuperos(sucursal_id, estado);
alter table pan.club_recuperos enable row level security;
revoke all on pan.club_recuperos from anon, authenticated, public;

-- El celular nuevo genera su propia clave y manda solo el hash: el servidor nunca la ve.
create or replace function public.pan_club_recuperar_pedir(p_token text, p_celu text, p_hash text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare m pan.mesas; v_neg uuid; v_tel text; c pan.club;
begin
  m := pan._mesa(p_token);
  select negocio_id into v_neg from pan.sucursales where id = m.sucursal_id;
  if not pan._club_activo(v_neg) then raise exception 'La tarjeta de puntos no está activa en este local' using errcode = 'PN005'; end if;
  if not pan._mesa_abierta(m) then raise exception 'Primero la moza tiene que confirmar tu mesa' using errcode = 'PN005'; end if;
  if coalesce(p_hash,'') !~ '^[a-f0-9]{64}$' then raise exception 'Pedido inválido' using errcode = 'PN005'; end if;
  if pan._bloqueado('clubrec:' || m.id) then raise exception 'Hubo muchos intentos desde esta mesa. Probá en unos minutos.' using errcode = 'PN005'; end if;
  perform pan._falla('clubrec:' || m.id, 5);  -- cuenta cada intento (también los que no encuentran nada)
  v_tel := pan._celu(p_celu);
  if v_tel is null then return jsonb_build_object('error', 'Poné tu celular con característica, sin el 0 ni el 15. Ej.: 351 555 1234'); end if;
  select * into c from pan.club where negocio_id = v_neg and telefono = v_tel;
  if c.id is null then return jsonb_build_object('error', 'No encontramos una tarjeta con ese celular en este local.'); end if;
  update pan.club_recuperos set estado = 'vencido' where mesa_id = m.id and estado = 'pendiente';
  insert into pan.club_recuperos(club_id, sucursal_id, mesa_id, nuevo_hash) values (c.id, m.sucursal_id, m.id, p_hash);
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.pan_club_recuperar_estado(p_token text, p_hash text) returns text
language plpgsql security definer set search_path = '' as $$
declare m pan.mesas; r pan.club_recuperos;
begin
  m := pan._mesa(p_token);
  if coalesce(p_hash,'') !~ '^[a-f0-9]{64}$' then return 'nada'; end if;
  select * into r from pan.club_recuperos where mesa_id = m.id and nuevo_hash = p_hash order by id desc limit 1;
  if r.id is null then return 'nada'; end if;
  if r.estado = 'pendiente' and r.creado < now() - interval '15 minutes' then return 'vencido'; end if;
  return r.estado;
end $$;

create or replace function public.pan_club_recuperar_resolver(p_token text, p_id bigint, p_ok boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare s pan.sucursales; r pan.club_recuperos; v_nom text;
begin
  s := pan._sesion(p_token);
  select * into r from pan.club_recuperos where id = p_id and sucursal_id = s.id and estado = 'pendiente' and creado > now() - interval '15 minutes' for update;
  if r.id is null then raise exception 'Ese pedido ya no está vigente' using errcode = 'PN005'; end if;
  select nombre into v_nom from pan.club where id = r.club_id;
  if p_ok then
    update pan.club set secreto_hash = r.nuevo_hash where id = r.club_id;  -- el celular viejo deja de funcionar
    update pan.club_recuperos set estado = 'ok' where id = r.id;
    update pan.mesas set club_id = r.club_id where id = r.mesa_id and club_id is null;
    perform pan._log(s.negocio_id, s.id, 'Mostrador', 'club', left('Pasó la tarjeta de ' || split_part(v_nom,' ',1) || ' a un celular nuevo', 300));
  else
    update pan.club_recuperos set estado = 'rechazado' where id = r.id;
    perform pan._log(s.negocio_id, s.id, 'Mostrador', 'club', left('Rechazó pasar la tarjeta de ' || split_part(v_nom,' ',1) || ' a otro celular', 300));
  end if;
end $$;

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
    'recuperos', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'mesa', me.numero, 'nombre', c.nombre, 'celu', right(c.telefono, 4), 'cumple', c.cumple, 't', r.creado) order by r.id)
       from pan.club_recuperos r join pan.mesas me on me.id = r.mesa_id join pan.club c on c.id = r.club_id
       where r.sucursal_id = s.id and r.estado = 'pendiente' and r.creado > now() - interval '15 minutes'), '[]'::jsonb),
    'pedidos', coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'mesa',me.numero,'items',p.items,'total',p.total,'nota',p.nota,'estado',p.estado,'cancelado',p.cancelado,'confirmado',p.confirmado,'motivo',p.motivo,'pagado',p.pagado,'medio',p.medio,'t',p.creado) order by p.creado)
       from pan.pedidos p join pan.mesas me on me.id = p.mesa_id where p.sucursal_id = s.id and p.creado > now() - interval '18 hours'), '[]'::jsonb),
    'cuentas', coalesce((select jsonb_agg(jsonb_build_object('id',c.id,'mesa',me.numero,'medio',c.medio,'total',c.total,'propina',c.propina,'cobrada',c.cobrada,'t',c.creado) order by c.creado)
       from pan.cuentas c join pan.mesas me on me.id = c.mesa_id where c.sucursal_id = s.id and c.creado > now() - interval '18 hours'), '[]'::jsonb),
    'llamados', coalesce((select jsonb_agg(jsonb_build_object('id',l.id,'mesa',me.numero,'motivo',l.motivo,'t',l.creado) order by l.creado)
       from pan.llamados l join pan.mesas me on me.id = l.mesa_id where l.sucursal_id = s.id and not l.atendido and l.creado > now() - interval '6 hours'), '[]'::jsonb));
end $function$;

-- ---------- 11. Renovar los QR ----------
create or replace function public.pan_mesa_renovar(p_negocio uuid, p_sucursal uuid, p_numero smallint) returns int
language plpgsql security definer set search_path = '' as $$
declare v_n int; v_suc text;
begin
  perform pan._exigir_duena(p_negocio);
  select nombre into v_suc from pan.sucursales where id = p_sucursal and negocio_id = p_negocio;
  if v_suc is null then raise exception 'Sucursal no encontrada' using errcode = 'PN005'; end if;
  update pan.mesas set token = pan._token(8), abierta_at = null, club_id = null
   where sucursal_id = p_sucursal and (p_numero is null or numero = p_numero);
  get diagnostics v_n = row_count;
  if v_n = 0 then raise exception 'Mesa no encontrada' using errcode = 'PN005'; end if;
  perform pan._log(p_negocio, p_sucursal, coalesce(auth.jwt()->>'email','dueña'), 'qr',
    case when p_numero is null then 'Renovó los QR de todas las mesas de ' || v_suc else 'Renovó el QR de la mesa ' || p_numero || ' de ' || v_suc end);
  return v_n;
end $$;

-- ---------- 8 y 9. Productos: opciones validadas y limpias, foto solo de nuestro almacenamiento ----------
create or replace function public.pan_producto_guardar(p_negocio uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_c text; v_precio int; v_in jsonb; v_op jsonb := '[]'::jsonb; g jsonb; o jsonb; v_g jsonb; v_t text; v_l text; v_x numeric; v_foto text; v_nom text;
begin
  perform pan._exigir_duena(p_negocio);
  v_c := lower(coalesce(p->>'c',''));
  if v_c !~ '^[a-z0-9-]{1,30}$' then raise exception 'Código de producto inválido'; end if;
  begin v_precio := (p->>'p')::int; exception when others then raise exception 'Precio inválido'; end;
  if v_precio is null or v_precio < 0 or v_precio > 10000000 then raise exception 'Precio inválido'; end if;
  v_nom := pan._limpio(p->>'n',60);
  if length(v_nom) < 1 then raise exception 'El producto necesita un nombre' using errcode = 'PN005'; end if;
  v_in := coalesce(p->'op','[]'::jsonb);
  if jsonb_typeof(v_in) <> 'array' or jsonb_array_length(v_in) > 6 then raise exception 'Hasta 6 grupos de opciones' using errcode = 'PN005'; end if;
  for g in select * from jsonb_array_elements(v_in) loop
    if jsonb_typeof(g->'t') is distinct from 'string' or jsonb_typeof(g->'o') is distinct from 'array' or jsonb_array_length(g->'o') not between 1 and 8 then
      raise exception 'Cada grupo de opciones necesita un título y entre 1 y 8 opciones' using errcode = 'PN005'; end if;
    v_t := pan._limpio(g->>'t', 30);
    if length(v_t) < 1 then raise exception 'Cada grupo de opciones necesita un título' using errcode = 'PN005'; end if;
    v_g := '[]'::jsonb;
    for o in select * from jsonb_array_elements(g->'o') loop
      if jsonb_typeof(o) is distinct from 'array' or jsonb_typeof(o->0) is distinct from 'string' or jsonb_typeof(o->1) is distinct from 'number' then raise exception 'Opciones inválidas' using errcode = 'PN005'; end if;
      v_l := pan._limpio(o->>0, 40); v_x := (o->>1)::numeric;
      if length(v_l) < 1 then raise exception 'Cada opción necesita un nombre' using errcode = 'PN005'; end if;
      if v_x < 0 or v_x > 1000000 or v_x <> trunc(v_x) then raise exception 'El precio extra de una opción tiene que ser entre $0 y $1.000.000, sin centavos' using errcode = 'PN005'; end if;
      v_g := v_g || jsonb_build_array(jsonb_build_array(v_l, v_x::int));
    end loop;
    v_op := v_op || jsonb_build_object('t', v_t, 'o', v_g);
  end loop;
  v_foto := nullif(p->>'foto','');
  if v_foto is not null and v_foto !~ ('^https://xgawrnhjuuzzaqsiujdb\.supabase\.co/storage/v1/object/public/pan-fotos/' || p_negocio::text || '/[a-z0-9-]{1,60}\.(jpg|webp)$') then
    raise exception 'Foto inválida' using errcode = 'PN005'; end if;
  insert into pan.productos(negocio_id, codigo, categoria, nombre, descripcion, precio, img, foto_url, sin_tacc, oculto, opciones, orden)
  values (p_negocio, v_c, pan._limpio(p->>'cat',40), v_nom, pan._limpio(p->>'d',140), v_precio,
          case when coalesce(p->>'img','') ~ '^[a-z]{2,12}$' then p->>'img' else 'cup' end, v_foto, coalesce((p->>'gf')::boolean,false), coalesce((p->>'oculto')::boolean,false), v_op, coalesce((p->>'orden')::smallint,0))
  on conflict (negocio_id, codigo) do update set categoria = excluded.categoria, nombre = excluded.nombre, descripcion = excluded.descripcion,
     precio = excluded.precio, img = excluded.img, foto_url = excluded.foto_url, sin_tacc = excluded.sin_tacc, oculto = excluded.oculto, opciones = excluded.opciones, orden = excluded.orden
  returning id into v_id;
  perform pan._log(p_negocio, null, coalesce(auth.jwt()->>'email','Dueña'), 'carta', left('Guardó ' || v_nom || ' a $' || v_precio, 300));
  return v_id;
end $$;

-- ---------- 7. Promos ----------
create or replace function public.pan_promo_guardar(p_negocio uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_nom text; v_precio int; v_antes int; v_comp jsonb := '{}'::jsonb; k text; v_q int; v_n int := 0; v_ocu jsonb; s text; pr pan.promos;
begin
  perform pan._exigir_duena(p_negocio);
  v_nom := pan._limpio(p->>'n', 60);
  if length(v_nom) < 2 then raise exception 'Poné el nombre de la promo' using errcode = 'PN005'; end if;
  begin v_precio := (p->>'p')::int; exception when others then raise exception 'Precio inválido' using errcode = 'PN005'; end;
  if v_precio is null or v_precio < 1 or v_precio > 10000000 then raise exception 'Precio inválido' using errcode = 'PN005'; end if;
  begin v_antes := nullif(p->>'o','')::int; exception when others then raise exception 'Precio anterior inválido' using errcode = 'PN005'; end;
  if v_antes is not null and (v_antes <= v_precio or v_antes > 10000000) then raise exception 'El precio "antes" tiene que ser mayor que el de la promo' using errcode = 'PN005'; end if;
  if jsonb_typeof(p->'comp') is distinct from 'object' then raise exception 'Elegí los productos de la promo' using errcode = 'PN005'; end if;
  for k in select jsonb_object_keys(p->'comp') loop
    v_n := v_n + 1;
    if v_n > 8 then raise exception 'Hasta 8 productos distintos por promo' using errcode = 'PN005'; end if;
    if not exists(select 1 from pan.productos where negocio_id = p_negocio and codigo = k) then raise exception 'Un producto de la promo no existe' using errcode = 'PN005'; end if;
    begin v_q := (p->'comp'->>k)::int; exception when others then raise exception 'Cantidad inválida' using errcode = 'PN005'; end;
    if v_q is null or v_q < 1 or v_q > 10 then raise exception 'Cada producto puede ir de 1 a 10 veces' using errcode = 'PN005'; end if;
    v_comp := v_comp || jsonb_build_object(k, v_q);
  end loop;
  if v_n = 0 then raise exception 'Elegí los productos de la promo' using errcode = 'PN005'; end if;
  v_ocu := coalesce(p->'ocultaEn', '[]'::jsonb);
  if jsonb_typeof(v_ocu) <> 'array' then raise exception 'Sucursales inválidas' using errcode = 'PN005'; end if;
  for s in select jsonb_array_elements_text(v_ocu) loop
    if s !~ '^[0-9a-f-]{36}$' or not exists(select 1 from pan.sucursales where id = s::uuid and negocio_id = p_negocio) then raise exception 'Sucursal inválida' using errcode = 'PN005'; end if;
  end loop;
  if nullif(p->>'id','') is null then
    if (select count(*) from pan.promos where negocio_id = p_negocio) >= 40 then raise exception 'Máximo 40 promos' using errcode = 'PN005'; end if;
    insert into pan.promos(negocio_id, sucursal_id, codigo, nombre, descripcion, precio, precio_antes, img, componentes, activa, creada_por)
    values (p_negocio, null, 'promo-' || pan._token(4), v_nom, pan._limpio(p->>'d', 140), v_precio, v_antes, 'combo', v_comp, coalesce((p->>'activa')::boolean, true), 'duena')
    returning id into v_id;
  else
    if (p->>'id') !~ '^[0-9a-f-]{36}$' then raise exception 'Promo inválida' using errcode = 'PN005'; end if;
    update pan.promos set nombre = v_nom, descripcion = pan._limpio(p->>'d', 140), precio = v_precio, precio_antes = v_antes, componentes = v_comp,
      activa = coalesce((p->>'activa')::boolean, true)
     where id = (p->>'id')::uuid and negocio_id = p_negocio returning id into v_id;
    if v_id is null then raise exception 'Promo no encontrada' using errcode = 'PN005'; end if;
  end if;
  delete from pan.promos_ocultas where promo_id = v_id;
  insert into pan.promos_ocultas(promo_id, sucursal_id) select v_id, x::uuid from jsonb_array_elements_text(v_ocu) x on conflict do nothing;
  perform pan._log(p_negocio, null, coalesce(auth.jwt()->>'email','dueña'), 'promo', left('Guardó la promo ' || v_nom || ' a $' || v_precio || case when coalesce((p->>'activa')::boolean, true) then '' else ' (pausada)' end, 300));
  return v_id;
end $$;

create or replace function public.pan_promo_borrar(p_negocio uuid, p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare v_nom text;
begin
  perform pan._exigir_duena(p_negocio);
  delete from pan.promos where id = p_id and negocio_id = p_negocio returning nombre into v_nom;
  if v_nom is null then raise exception 'Promo no encontrada' using errcode = 'PN005'; end if;
  perform pan._log(p_negocio, null, coalesce(auth.jwt()->>'email','dueña'), 'promo', left('Borró la promo ' || v_nom, 300));
end $$;

-- ---------- 9. Fotos: almacenamiento público para leer, solo la dueña sube ----------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('pan-fotos', 'pan-fotos', true, 400000, array['image/jpeg','image/webp'])
on conflict (id) do update set public = true, file_size_limit = 400000, allowed_mime_types = array['image/jpeg','image/webp'];

create or replace function public.pan_foto_permitida(p_name text) returns boolean
language plpgsql stable security definer set search_path = '' as $$
begin
  if coalesce(p_name,'') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[a-z0-9-]{1,60}\.(jpg|webp)$' then return false; end if;
  return pan._es_duena(split_part(p_name, '/', 1)::uuid);
end $$;

create policy pan_fotos_subir on storage.objects for insert to authenticated
  with check (bucket_id = 'pan-fotos' and public.pan_foto_permitida(name));
create policy pan_fotos_borrar on storage.objects for delete to authenticated
  using (bucket_id = 'pan-fotos' and public.pan_foto_permitida(name));

-- ---------- Permisos ----------
revoke all on function public.pan_club_recuperar_pedir(text,text,text), public.pan_club_recuperar_estado(text,text), public.pan_club_recuperar_resolver(text,bigint,boolean),
  public.pan_mesa_renovar(uuid,uuid,smallint), public.pan_promo_guardar(uuid,jsonb), public.pan_promo_borrar(uuid,uuid), public.pan_foto_permitida(text) from public, anon, authenticated;
grant execute on function public.pan_club_recuperar_pedir(text,text,text), public.pan_club_recuperar_estado(text,text), public.pan_club_recuperar_resolver(text,bigint,boolean) to anon, authenticated;
grant execute on function public.pan_mesa_renovar(uuid,uuid,smallint), public.pan_promo_guardar(uuid,jsonb), public.pan_promo_borrar(uuid,uuid), public.pan_foto_permitida(text) to authenticated;
