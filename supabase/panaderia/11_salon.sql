-- 11 · Plano del salón: la dueña lo dibuja en el panel y el mostrador lo ve en 3D.
-- El servidor no guarda lo que le mandan tal cual: arma de nuevo el plano solo con
-- los campos conocidos, con números dentro de rango y textos de una lista cerrada.

create or replace function pan._num(v jsonb, lo numeric, hi numeric, def numeric)
returns numeric language plpgsql immutable set search_path = '' as $$
declare n numeric;
begin
  if v is null or jsonb_typeof(v) <> 'number' then return def; end if;
  n := (v #>> '{}')::numeric;
  if n < lo or n > hi then raise exception 'Hay un valor del plano fuera de rango'; end if;
  return trim_scale(round(n, 2));
end $$;

create or replace function public.pan_salon_guardar(p_sucursal uuid, p_salon jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  s pan.sucursales;
  v_out jsonb;
  v_floors jsonb := '[]'::jsonb;
  f jsonb; t jsonb; it jsonb;
  v_tables jsonb; v_items jsonb;
  v_nums int[] := '{}';
  v_n int; v_total int := 0;
  v_glass jsonb := '[]'::jsonb;
  g text;
  v_cut text; v_outk text; v_side text;
begin
  select * into s from pan.sucursales where id = p_sucursal;
  if not found then raise exception 'No encontramos esa sucursal'; end if;
  perform pan._exigir_duena(s.negocio_id);

  -- Borrar el plano: el mostrador vuelve a la lista de mesas.
  if p_salon is null or p_salon = 'null'::jsonb then
    update pan.sucursales set salon = null where id = s.id;
    perform pan._log(s.negocio_id, s.id, coalesce(auth.jwt()->>'email','Dueña'), 'ajustes', 'Borró el plano del salón de ' || s.nombre);
    return jsonb_build_object('ok', true, 'salon', null);
  end if;

  if jsonb_typeof(p_salon) <> 'object' or octet_length(p_salon::text) > 60000 then
    raise exception 'El plano no es válido';
  end if;
  if jsonb_typeof(p_salon->'floors') <> 'array'
     or jsonb_array_length(p_salon->'floors') not between 1 and 3 then
    raise exception 'El plano tiene que tener de 1 a 3 pisos';
  end if;

  v_cut := p_salon #>> '{cut,c}';
  if v_cut is not null and v_cut not in ('nw','ne','sw','se') then raise exception 'Forma del salón no válida'; end if;
  v_outk := p_salon #>> '{out,k}';
  if v_outk is not null and v_outk not in ('vereda','patio') then raise exception 'Parte de afuera no válida'; end if;
  v_side := coalesce(p_salon #>> '{out,side}', 's');
  if v_side not in ('n','s','e','w') then raise exception 'Lado no válido'; end if;

  if jsonb_typeof(p_salon->'glass') = 'array' then
    for g in select distinct x from jsonb_array_elements_text(p_salon->'glass') x loop
      if g not in ('n','s','e','w') then raise exception 'Vidriera no válida'; end if;
      v_glass := v_glass || to_jsonb(g);
    end loop;
  end if;

  for f in select value from jsonb_array_elements(p_salon->'floors') loop
    v_tables := '[]'::jsonb; v_items := '[]'::jsonb;
    if jsonb_typeof(f->'tables') = 'array' then
      if jsonb_array_length(f->'tables') > 80 then raise exception 'Demasiadas mesas en un piso'; end if;
      for t in select value from jsonb_array_elements(f->'tables') loop
        v_n := pan._num(t->'n', 1, 99, null)::int;
        if v_n is null or (t->>'n')::numeric <> v_n then raise exception 'Cada mesa necesita un número del 1 al 99'; end if;
        if v_n = any(v_nums) then raise exception 'La mesa % está repetida', v_n; end if;
        if coalesce(t->>'k','') not in ('r','s','b','w') then raise exception 'Forma de mesa no válida'; end if;
        v_nums := v_nums || v_n;
        v_tables := v_tables || jsonb_build_object('n', v_n, 'k', t->>'k',
          'x', pan._num(t->'x', -40, 40, 0), 'z', pan._num(t->'z', -40, 40, 0), 'r', pan._num(t->'r', 0, 359, 0));
      end loop;
    end if;
    if jsonb_typeof(f->'items') = 'array' then
      if jsonb_array_length(f->'items') > 60 then raise exception 'Demasiados elementos en un piso'; end if;
      for it in select value from jsonb_array_elements(f->'items') loop
        if coalesce(it->>'t','') not in ('wall','col','stairs','plant') then raise exception 'Elemento no válido'; end if;
        v_items := v_items || jsonb_build_object('t', it->>'t',
          'x', pan._num(it->'x', -40, 40, 0), 'z', pan._num(it->'z', -40, 40, 0), 'r', pan._num(it->'r', 0, 359, 0),
          'L', pan._num(it->'L', 1, 40, 3.2));
      end loop;
    end if;
    v_total := v_total + jsonb_array_length(v_tables);
    v_floors := v_floors || jsonb_build_object('tables', v_tables, 'items', v_items);
  end loop;
  if v_total > 150 then raise exception 'Demasiadas mesas'; end if;

  v_out := jsonb_build_object(
    'w', pan._num(p_salon->'w', 12, 36, 26),
    'd', pan._num(p_salon->'d', 8, 26, 17),
    'cut', jsonb_build_object('c', v_cut, 'w', pan._num(p_salon #> '{cut,w}', 2, 32, 7), 'd', pan._num(p_salon #> '{cut,d}', 2, 22, 5)),
    'glass', v_glass,
    'out', jsonb_build_object('k', v_outk, 'side', v_side, 'd', pan._num(p_salon #> '{out,d}', 2, 9, 4)),
    'counter', jsonb_build_object('x', pan._num(p_salon #> '{counter,x}', -40, 40, 0), 'z', pan._num(p_salon #> '{counter,z}', -40, 40, 0),
                                  'r', pan._num(p_salon #> '{counter,r}', 0, 359, 0), 'L', pan._num(p_salon #> '{counter,L}', 2, 36, 8)),
    'door', jsonb_build_object('side', case when p_salon #>> '{door,side}' in ('n','s','e','w') then p_salon #>> '{door,side}' else 's' end,
                               'p', pan._num(p_salon #> '{door,p}', -40, 40, 0)),
    'floors', v_floors);

  update pan.sucursales set salon = v_out where id = s.id;
  perform pan._log(s.negocio_id, s.id, coalesce(auth.jwt()->>'email','Dueña'), 'ajustes', 'Cambió el plano del salón de ' || s.nombre);
  return jsonb_build_object('ok', true, 'salon', v_out);
end $$;

revoke all on function pan._num(jsonb, numeric, numeric, numeric) from public, anon, authenticated;
revoke all on function public.pan_salon_guardar(uuid, jsonb) from public, anon;
grant execute on function public.pan_salon_guardar(uuid, jsonb) to authenticated;
