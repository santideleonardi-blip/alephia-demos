-- "Escaneá y sumá": el cliente muestra su QR (código de 6 números) y la caja le carga directo.
-- El código cambia cada minuto, vence a los 3 minutos y sirve para una sola carga.

create table if not exists fid.codigos (
  codigo text not null check (codigo ~ '^[0-9]{6}$'),
  local_id uuid not null references fid.locales(id) on delete cascade,
  cliente_id uuid not null references fid.clientes(id) on delete cascade,
  vence timestamptz not null,
  primary key (local_id, codigo)
);
create index if not exists codigos_cliente on fid.codigos(cliente_id);
alter table fid.codigos enable row level security;
revoke all on fid.codigos from public, anon, authenticated;

-- El cliente pide su código (uno nuevo cada vez; los anteriores dejan de servir)
create or replace function public.fid_mi_codigo(p_slug text, p_disp text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare l fid.locales; c fid.clientes; v_cod text; i int := 0;
begin
  l := fid._local(p_slug);
  if l.id is null or not l.activo or l.modo = 'ninguno' then return jsonb_build_object('error', 'Este local no tiene tarjeta'); end if;
  c := fid._cliente(l.id, p_disp);
  if c.id is null then return jsonb_build_object('error', 'No encontramos tu tarjeta'); end if;
  delete from fid.codigos where cliente_id = c.id or vence < now();
  loop
    v_cod := lpad(((('x' || encode(extensions.gen_random_bytes(4), 'hex'))::bit(32)::bigint % 1000000))::text, 6, '0');
    begin
      insert into fid.codigos(codigo, local_id, cliente_id, vence) values (v_cod, l.id, c.id, now() + interval '3 minutes');
      exit;
    exception when unique_violation then
      i := i + 1; if i > 20 then return jsonb_build_object('error', 'Probá de nuevo en un momento'); end if;
    end;
  end loop;
  insert into fid.presentes(cliente_id, local_id, t) values (c.id, l.id, now()) on conflict (cliente_id) do update set t = now();
  return jsonb_build_object('codigo', v_cod, 'vence', now() + interval '3 minutes');
end $$;

-- Cliente del código (sin gastarlo). Con freno de intentos para que no se prueben códigos al azar.
create or replace function fid._por_codigo(s fid.sesiones, p_codigo text) returns fid.clientes
language plpgsql security definer set search_path = '' as $$
declare c fid.clientes; v_clave text := 'codigo:' || s.token_hash;  -- el freno es por caja, así un empleado no bloquea a los demás
begin
  if fid._bloqueado(v_clave) then raise exception 'Demasiados códigos equivocados. Esperá unos minutos.' using errcode = 'P0001'; end if;
  select cl.* into c from fid.codigos k join fid.clientes cl on cl.id = k.cliente_id
   where k.local_id = s.local_id and k.codigo = regexp_replace(coalesce(p_codigo,''), '\D', '', 'g') and k.vence > now();
  if c.id is null then perform fid._falla(v_clave); end if;
  return c;
end $$;

-- La caja escaneó: muestra a quién (no gasta el código)
create or replace function public.fid_caja_ver_codigo(p_token text, p_codigo text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare s fid.sesiones; l fid.locales; c fid.clientes;
begin
  s := fid._sesion(p_token);
  select * into l from fid.locales where id = s.local_id;
  if not l.activo then return jsonb_build_object('error', 'El servicio está pausado'); end if;
  begin c := fid._por_codigo(s, p_codigo); exception when raise_exception then return jsonb_build_object('error', sqlerrm); end;
  if c.id is null then return jsonb_build_object('error', 'Código vencido o incorrecto. Pedile que toque “Mostrar mi QR” de nuevo.'); end if;
  return jsonb_build_object('nombre', split_part(c.nombre,' ',1) || coalesce(' ' || nullif(left(split_part(c.nombre,' ',2),1),'') || '.', ''),
                            'sellos', c.sellos, 'puntos', c.puntos);
end $$;

-- La caja carga con el código: se suma directo (el cliente mostró su QR en persona) y el código se gasta
create or replace function public.fid_caja_cargar_qr(p_token text, p_codigo text, p jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare s fid.sesiones; l fid.locales; c fid.clientes; v_n int := 0; v_det text := ''; v_i int; v_monto bigint; v_motivo text; v_nombres text[] := '{}';
begin
  s := fid._sesion(p_token);
  select * into l from fid.locales where id = s.local_id;
  if not l.activo then return jsonb_build_object('error', 'El servicio está pausado'); end if;
  if l.modo = 'ninguno' then return jsonb_build_object('error', 'Este local no tiene sellos ni puntos'); end if;
  begin c := fid._por_codigo(s, p_codigo); exception when raise_exception then return jsonb_build_object('error', sqlerrm); end;
  if c.id is null then return jsonb_build_object('error', 'Código vencido o incorrecto. Pedile que toque “Mostrar mi QR” de nuevo.'); end if;
  if l.modo = 'sellos' then
    if c.sellos >= l.sellos_meta then return jsonb_build_object('error', 'Ya completó la tarjeta: que pida el premio'); end if;
    v_n := 1; v_det := '+1 sello (QR)';
  elsif l.puntos_tipo = 'servicios' then
    if jsonb_typeof(p->'srv') <> 'array' or jsonb_array_length(p->'srv') = 0 or jsonb_array_length(p->'srv') > 10 then
      return jsonb_build_object('error', 'Elegí los servicios');
    end if;
    for v_i in select (x)::int from jsonb_array_elements_text(p->'srv') x loop
      if v_i < 0 or v_i >= jsonb_array_length(l.servicios) then return jsonb_build_object('error', 'Ese servicio no existe'); end if;
      v_n := v_n + (l.servicios->v_i->>'pts')::int;
      v_nombres := v_nombres || (l.servicios->v_i->>'n');
    end loop;
    v_det := array_to_string(v_nombres, ' + ') || ' (QR)';
  else
    begin v_monto := (p->>'monto')::bigint; exception when others then v_monto := null; end;
    if v_monto is null or v_monto <= 0 or v_monto > 100000000 then return jsonb_build_object('error', 'Escribí el monto de la compra'); end if;
    v_n := (v_monto / l.puntos_cada)::int;
    if v_n < 1 then return jsonb_build_object('error', 'La compra no llega a 1 punto'); end if;
    v_det := 'Compra de $' || v_monto || ' (QR)';
  end if;
  v_motivo := fid._tope(l, c.id, v_n);
  if v_motivo is not null then return jsonb_build_object('error', v_motivo); end if;
  delete from fid.codigos where cliente_id = c.id;   -- una sola carga por código
  delete from fid.pendientes where cliente_id = c.id;
  if l.modo = 'sellos' then
    update fid.clientes set sellos = least(l.sellos_meta, sellos + 1), visitas = visitas + 1, ultima = now() where id = c.id returning * into c;
    insert into fid.cargas(local_id, cliente_id, cliente_nombre, empleado, tipo, n, det) values (l.id, c.id, c.nombre, s.nombre, 'sello', 1, left(v_det,200));
  else
    update fid.clientes set puntos = puntos + v_n, visitas = visitas + 1, ultima = now() where id = c.id returning * into c;
    insert into fid.cargas(local_id, cliente_id, cliente_nombre, empleado, tipo, n, det) values (l.id, c.id, c.nombre, s.nombre, 'puntos', v_n, left(v_det,200));
  end if;
  return jsonb_build_object('ok', true, 'n', v_n, 'nombre', split_part(c.nombre,' ',1), 'sellos', c.sellos, 'puntos', c.puntos);
end $$;

-- Al borrar sus datos o quitar la tarjeta, los códigos se van solos (cascade)

revoke all on function public.fid_mi_codigo(text, text), fid._por_codigo(fid.sesiones, text),
  public.fid_caja_ver_codigo(text, text), public.fid_caja_cargar_qr(text, text, jsonb) from public, anon, authenticated;
grant execute on function public.fid_mi_codigo(text, text), public.fid_caja_ver_codigo(text, text), public.fid_caja_cargar_qr(text, text, jsonb)
  to anon, authenticated;
