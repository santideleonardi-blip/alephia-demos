-- El dueño busca a sus clientes, corrige nombre o celular y puede borrar una tarjeta.
-- Los puntos y sellos NO se editan a mano: solo se mueven por la caja.

create or replace function public.fid_dueno_clientes(p_local uuid, p_q text default '') returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_q text := fid._limpio(p_q, 40); v_dig text;
begin
  perform fid._exigir_dueno(p_local);
  v_dig := regexp_replace(v_q, '\D', '', 'g');
  return coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'nombre', c.nombre, 'telefono', c.telefono, 'sellos', c.sellos, 'puntos', c.puntos,
                                                      'visitas', c.visitas, 'ultima', c.ultima, 'alta', c.alta) order by c.ultima desc nulls last, c.alta desc)
    from (select * from fid.clientes c
           where c.local_id = p_local
             and (v_q = '' or c.nombre ilike '%' || replace(replace(v_q, '%', ''), '_', '') || '%' or (length(v_dig) >= 3 and c.telefono like '%' || v_dig || '%'))
           order by c.ultima desc nulls last, c.alta desc limit 40) c), '[]'::jsonb);
end $$;

create or replace function public.fid_dueno_cliente_editar(p_local uuid, p_cliente uuid, p_nombre text, p_tel text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_nom text := fid._limpio(p_nombre, 40); v_tel text := regexp_replace(coalesce(p_tel,''), '\D', '', 'g');
begin
  perform fid._exigir_dueno(p_local);
  if v_nom = '' then return jsonb_build_object('error', 'Escribí el nombre'); end if;
  if v_tel !~ '^[0-9]{8,15}$' then return jsonb_build_object('error', 'Revisá el número de celular'); end if;
  if exists(select 1 from fid.clientes where local_id = p_local and telefono = v_tel and id <> p_cliente) then
    return jsonb_build_object('error', 'Ese celular ya lo tiene otro cliente del local');
  end if;
  update fid.clientes set nombre = v_nom, telefono = v_tel where id = p_cliente and local_id = p_local;
  if not found then return jsonb_build_object('error', 'Ese cliente ya no existe'); end if;
  update fid.cargas set cliente_nombre = v_nom where cliente_id = p_cliente and local_id = p_local;
  return jsonb_build_object('ok', true);
end $$;

-- Borrar la tarjeta: se borran sus datos y puntos; el historial queda como "Cliente borrado"
create or replace function public.fid_dueno_cliente_borrar(p_local uuid, p_cliente uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform fid._exigir_dueno(p_local);
  update fid.cargas set cliente_nombre = 'Cliente borrado' where cliente_id = p_cliente and local_id = p_local;
  delete from fid.clientes where id = p_cliente and local_id = p_local;
  if not found then return jsonb_build_object('error', 'Ese cliente ya no existe'); end if;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.fid_dueno_clientes(uuid, text), public.fid_dueno_cliente_editar(uuid, uuid, text, text), public.fid_dueno_cliente_borrar(uuid, uuid) from public, anon, authenticated;
grant execute on function public.fid_dueno_clientes(uuid, text), public.fid_dueno_cliente_editar(uuid, uuid, text, text), public.fid_dueno_cliente_borrar(uuid, uuid) to authenticated;
