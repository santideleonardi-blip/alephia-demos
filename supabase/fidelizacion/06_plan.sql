-- Plan de cada local (Base / Intermedio / Pro), solo para Alephia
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
