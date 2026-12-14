-- Canje solo en el local (14/12/2026, pedido de Santiago).
-- El cliente puede pedir su premio cuando quiera, pero tiene que estar en el local:
-- apoyar el celu en el cartel (NFC) o escanear el QR. El link del cartel lleva un código
-- secreto del local (?k=...). La página lo guarda un rato y lo borra de la barra de
-- direcciones, así que abrir la página guardada desde la casa no sirve para canjear.
-- Locales que ya existían (sticker grabado sin código) quedan sin código = sin esta regla.

alter table fid.locales add column if not exists toque text;
-- El código por defecto para locales nuevos va en 09 (se aplica después de publicar la página nueva).

drop function if exists public.fid_pedir_canje(text, text, int);
create or replace function public.fid_pedir_canje(p_slug text, p_disp text, p_idx int default 0, p_k text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare l fid.locales; c fid.clientes; v_premio text; v_pts int := 0;
begin
  l := fid._local(p_slug);
  if l.id is null or not l.activo or l.modo = 'ninguno' then return jsonb_build_object('error', 'Este local no tiene tarjeta'); end if;
  c := fid._cliente(l.id, p_disp);
  if c.id is null then return jsonb_build_object('error', 'No encontramos tu tarjeta'); end if;
  if l.toque is not null and (p_k is null or p_k <> l.toque) then
    return jsonb_build_object('error', 'Para pedir tu premio, apoyá el celu en el cartel del local', 'en_local', false);
  end if;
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
revoke all on function public.fid_pedir_canje(text, text, int, text) from public;
grant execute on function public.fid_pedir_canje(text, text, int, text) to anon, authenticated;

-- La página sabe si el local exige el código (no el código en sí)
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
  return jsonb_build_object('local', fid._publico(l) || jsonb_build_object('canje_en_local', l.toque is not null),
    'tarjeta', case when c.id is null then null else fid._tarjeta(l, c) end);
end $$;

-- Alephia ve el código para armar el link del sticker y del QR
create or replace function public.fid_admin() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform fid._exigir_admin();
  return coalesce((select jsonb_agg(fid._publico(l) || jsonb_build_object(
      'id', l.id, 'plan', l.plan, 'activo', l.activo, 'precio', l.precio, 'vence', l.vence, 'destino', l.destino, 'destino_url', l.destino_url, 'wa_dueno', l.wa_dueno, 'notas', l.notas,
      'toque', l.toque,
      'clientes', (select count(*) from fid.clientes c where c.local_id = l.id),
      'duenos', coalesce((select jsonb_agg(u.email) from fid.miembros m join auth.users u on u.id = m.user_id where m.local_id = l.id), '[]'::jsonb),
      'invitados', coalesce((select jsonb_agg(i.email) from fid.invitaciones i where i.local_id = l.id), '[]'::jsonb))
    order by l.creado) from fid.locales l), '[]'::jsonb);
end $$;
