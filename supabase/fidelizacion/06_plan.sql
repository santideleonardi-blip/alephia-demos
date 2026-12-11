-- Plan de cada local (Base / Intermedio / Pro), solo para Alephia,
-- y el dueño ve cuándo vence su mensualidad (para el aviso de 3 días antes)
alter table fid.locales add column if not exists plan text not null default 'intermedio'
  check (plan in ('base','intermedio','pro'));
update fid.locales set plan = case when modo <> 'ninguno' then 'pro' when destino = 'link' and precio = 0 then 'base' else 'intermedio' end;

create or replace function public.fid_admin() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform fid._exigir_admin();
  return coalesce((select jsonb_agg(fid._publico(l) || jsonb_build_object(
      'id', l.id, 'plan', l.plan, 'activo', l.activo, 'precio', l.precio, 'vence', l.vence, 'destino', l.destino, 'destino_url', l.destino_url,
      'clientes', (select count(*) from fid.clientes c where c.local_id = l.id),
      'duenos', coalesce((select jsonb_agg(u.email) from fid.miembros m join auth.users u on u.id = m.user_id where m.local_id = l.id), '[]'::jsonb),
      'invitados', coalesce((select jsonb_agg(i.email) from fid.invitaciones i where i.local_id = l.id), '[]'::jsonb))
    order by l.creado) from fid.locales l), '[]'::jsonb);
end $$;

create or replace function public.fid_admin_guardar(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_btn jsonb; v_slug text; v_email text; b jsonb;
begin
  perform fid._exigir_admin();
  b := coalesce(p->'btn', '{}'::jsonb);
  v_btn := jsonb_build_object(
    'google', jsonb_build_object('on', coalesce((b->'google'->>'on')::boolean, false)),
    'ig',   jsonb_build_object('on', coalesce((b->'ig'->>'on')::boolean, false), 'user', left(regexp_replace(regexp_replace(regexp_replace(btrim(coalesce(b->'ig'->>'user','')), '^(https?://)?(www\.)?instagram\.com/', '', 'i'), '[/?#].*$', ''), '[^A-Za-z0-9._]', '', 'g'), 30)),
    'wa',   jsonb_build_object('on', coalesce((b->'wa'->>'on')::boolean, false), 'num', regexp_replace(coalesce(b->'wa'->>'num',''), '\D', '', 'g')),
    'wifi', jsonb_build_object('on', coalesce((b->'wifi'->>'on')::boolean, false), 'red', fid._limpio(b->'wifi'->>'red', 32), 'clave', left(coalesce(b->'wifi'->>'clave',''), 63)));
  if (v_btn->'ig'->>'on')::boolean and v_btn->'ig'->>'user' = '' then return jsonb_build_object('error', 'Falta el usuario de Instagram'); end if;
  if (v_btn->'wa'->>'on')::boolean and length(v_btn->'wa'->>'num') < 8 then return jsonb_build_object('error', 'Falta el número de WhatsApp'); end if;
  if (v_btn->'wifi'->>'on')::boolean and v_btn->'wifi'->>'red' = '' then return jsonb_build_object('error', 'Falta el nombre de la red de Wi-Fi'); end if;
  begin
    if p->>'id' is null then
      v_slug := lower(coalesce(p->>'slug',''));
      insert into fid.locales(slug, nombre, rubro, emoji, color, btn, review_url, destino, destino_url, modo, precio, vence, sellos_premio, plan)
      values (v_slug, fid._limpio(p->>'nombre', 60), fid._limpio(p->>'rubro', 40), coalesce(nullif(fid._limpio(p->>'emoji', 8),''), '🏪'), coalesce(p->>'color','#0f9d8a'),
              v_btn, coalesce(p->>'review',''), coalesce(p->>'destino','pagina'), coalesce(p->>'destino_url',''), coalesce(p->>'modo','ninguno'),
              coalesce((p->>'precio')::int, 0), coalesce((p->>'vence')::date, current_date + 30), coalesce(nullif(fid._limpio(p->>'sellos_premio', 60),''), 'Un regalo de la casa'), coalesce(p->>'plan','intermedio'))
      returning id into v_id;
    else
      v_id := (p->>'id')::uuid;
      update fid.locales set nombre = fid._limpio(p->>'nombre', 60), rubro = fid._limpio(p->>'rubro', 40),
        emoji = coalesce(nullif(fid._limpio(p->>'emoji', 8),''), emoji), color = coalesce(p->>'color', color), btn = v_btn,
        review_url = coalesce(p->>'review',''), destino = coalesce(p->>'destino','pagina'), destino_url = coalesce(p->>'destino_url',''),
        modo = coalesce(p->>'modo', modo), precio = coalesce((p->>'precio')::int, precio), vence = coalesce((p->>'vence')::date, vence),
        sellos_premio = coalesce(nullif(fid._limpio(p->>'sellos_premio', 60),''), sellos_premio), plan = coalesce(p->>'plan', plan)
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

-- El dueño recibe la mensualidad y el próximo pago (para el recordatorio)
create or replace function public.fid_dueno(p_local uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare l fid.locales; v_desde timestamptz := now() - interval '30 days';
begin
  perform fid._exigir_dueno(p_local);
  select * into l from fid.locales where id = p_local;
  return jsonb_build_object(
    'local', fid._publico(l) || jsonb_build_object('id', l.id, 'activo', l.activo, 'destino', l.destino, 'precio', l.precio, 'vence', l.vence,
             'topes', jsonb_build_object('horas', l.tope_horas, 'maxPts', l.tope_max_pts, 'dia', l.tope_dia)),
    'eventos', (select coalesce(jsonb_object_agg(tipo, n), '{}'::jsonb) from (select tipo, count(*) n from fid.eventos where local_id = l.id and t > v_desde group by tipo) x),
    'semana', (select coalesce(jsonb_agg(jsonb_build_object('dia', d::date, 'n',
                 (select count(*) from fid.eventos e where e.local_id = l.id and e.tipo = 'scan'
                   and e.t >= (d at time zone 'America/Argentina/Cordoba') and e.t < ((d + interval '1 day') at time zone 'America/Argentina/Cordoba'))) order by d), '[]'::jsonb)
               from generate_series(date_trunc('day', now() at time zone 'America/Argentina/Cordoba') - interval '6 days',
                                    date_trunc('day', now() at time zone 'America/Argentina/Cordoba'), interval '1 day') d),
    'clientes', (select count(*) from fid.clientes where local_id = l.id),
    'volvieron', (select count(*) from fid.clientes where local_id = l.id and visitas > 1),
    'dados', (select coalesce(sum(n), 0) from fid.cargas where local_id = l.id and tipo in ('sello','puntos') and t > v_desde),
    'premios', (select count(*) from fid.cargas where local_id = l.id and tipo = 'canje' and t > v_desde),
    'empleados', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'nombre', e.nombre) order by e.creado) from fid.empleados e where e.local_id = l.id), '[]'::jsonb),
    'cargas', coalesce((select jsonb_agg(jsonb_build_object('t', g.t, 'cliente', g.cliente_nombre, 'cid', g.cliente_id, 'empleado', g.empleado, 'tipo', g.tipo, 'n', g.n, 'det', g.det) order by g.t desc)
                from (select * from fid.cargas where local_id = l.id and t > v_desde order by t desc limit 300) g), '[]'::jsonb),
    'top', coalesce((select jsonb_agg(jsonb_build_object('nombre', c.nombre, 'visitas', c.visitas, 'sellos', c.sellos, 'puntos', c.puntos, 'ultima', c.ultima) order by c.visitas desc)
                from (select * from fid.clientes where local_id = l.id order by visitas desc limit 10) c), '[]'::jsonb));
end $$;
