-- Panel de Alephia para todos los sistemas: cada sistema con sus clientes,
-- plan (o "Sistema completo"), mensualidad, próximo pago, contacto y notas.
-- Los carteles NFC salen de fid.locales; el resto se carga a mano (solo seguimiento).
create schema if not exists adm;
revoke all on schema adm from public, anon, authenticated;

create table if not exists adm.sistemas (
  id text primary key check (id ~ '^[a-z0-9-]{2,30}$'),
  nombre text not null check (length(nombre) between 2 and 40),
  emoji text not null default '🧩' check (length(emoji) <= 8),
  planes text[] not null default '{}',
  orden int not null default 100,
  creado timestamptz not null default now()
);
create table if not exists adm.clientes (
  id uuid primary key default gen_random_uuid(),
  sistema text not null references adm.sistemas(id) on delete restrict,
  nombre text not null check (length(nombre) between 1 and 60),
  plan text not null default '' check (length(plan) <= 30),
  precio integer not null default 0 check (precio between 0 and 100000000),
  vence date,
  activo boolean not null default true,
  whatsapp text not null default '' check (whatsapp ~ '^[0-9]{0,15}$'),
  email text not null default '' check (length(email) <= 120),
  notas text not null default '' check (length(notas) <= 1000),
  creado timestamptz not null default now()
);
create index if not exists clientes_sistema_idx on adm.clientes(sistema);
alter table adm.sistemas enable row level security;
alter table adm.clientes enable row level security;
revoke all on adm.sistemas, adm.clientes from public, anon, authenticated;

alter table fid.locales add column if not exists wa_dueno text not null default '' check (wa_dueno ~ '^[0-9]{0,15}$');
alter table fid.locales add column if not exists notas text not null default '' check (length(notas) <= 1000);

insert into adm.sistemas(id, nombre, emoji, planes, orden) values
  ('fidelizacion', 'Carteles NFC + QR', '🏷️', '{Base,Intermedio,Pro}', 1),
  ('panaderia', 'Panadería / cafetería', '🥐', '{}', 2),
  ('padelcheck', 'PadelCheck', '🎾', '{}', 3),
  ('hamburgueseria', 'Hamburguesería', '🍔', '{}', 4),
  ('talleres', 'Talleres', '🔧', '{}', 5)
on conflict (id) do nothing;

-- Todo lo que muestra el panel: sistemas y clientes de todos
create or replace function public.adm_panel() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform fid._exigir_admin();
  return jsonb_build_object(
    'sistemas', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'nombre', s.nombre, 'emoji', s.emoji, 'planes', to_jsonb(s.planes)) order by s.orden, s.creado) from adm.sistemas s), '[]'::jsonb),
    'clientes', coalesce((select jsonb_agg(x) from (
       select jsonb_build_object('id', c.id, 'sistema', c.sistema, 'nombre', c.nombre, 'plan', c.plan, 'precio', c.precio, 'vence', c.vence,
              'activo', c.activo, 'whatsapp', c.whatsapp, 'email', c.email, 'notas', c.notas, 'fid', false) x
         from adm.clientes c
       union all
       select jsonb_build_object('id', l.id, 'sistema', 'fidelizacion', 'nombre', l.nombre,
              'plan', case l.plan when 'base' then 'Base' when 'pro' then 'Pro' else 'Intermedio' end,
              'precio', l.precio, 'vence', case when l.precio > 0 then l.vence end, 'activo', l.activo,
              'whatsapp', coalesce(nullif(l.wa_dueno, ''), case when (l.btn->'wa'->>'on')::boolean then l.btn->'wa'->>'num' end, ''),
              'email', coalesce((select u.email from fid.miembros m join auth.users u on u.id = m.user_id where m.local_id = l.id limit 1),
                                (select i.email from fid.invitaciones i where i.local_id = l.id limit 1), ''),
              'notas', l.notas, 'fid', true, 'slug', l.slug)
         from fid.locales l) t), '[]'::jsonb));
end $$;

create or replace function public.adm_cliente_guardar(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  perform fid._exigir_admin();
  if coalesce(btrim(p->>'nombre'), '') = '' then return jsonb_build_object('error', 'Escribí el nombre del cliente'); end if;
  begin
    if p->>'id' is null then
      insert into adm.clientes(sistema, nombre, plan, precio, vence, activo, whatsapp, email, notas)
      values (p->>'sistema', fid._limpio(p->>'nombre', 60), fid._limpio(p->>'plan', 30), coalesce((p->>'precio')::int, 0), nullif(p->>'vence','')::date,
              coalesce((p->>'activo')::boolean, true), left(regexp_replace(coalesce(p->>'whatsapp',''), '\D', '', 'g'), 15),
              lower(left(btrim(coalesce(p->>'email','')), 120)), left(coalesce(p->>'notas',''), 1000))
      returning id into v_id;
    else
      v_id := (p->>'id')::uuid;
      update adm.clientes set nombre = fid._limpio(p->>'nombre', 60), plan = fid._limpio(p->>'plan', 30), precio = coalesce((p->>'precio')::int, 0),
        vence = nullif(p->>'vence','')::date, activo = coalesce((p->>'activo')::boolean, activo),
        whatsapp = left(regexp_replace(coalesce(p->>'whatsapp',''), '\D', '', 'g'), 15), email = lower(left(btrim(coalesce(p->>'email','')), 120)),
        notas = left(coalesce(p->>'notas',''), 1000)
      where id = v_id;
      if not found then return jsonb_build_object('error', 'No existe ese cliente'); end if;
    end if;
  exception
    when foreign_key_violation then return jsonb_build_object('error', 'Ese sistema no existe');
    when check_violation or invalid_text_representation or invalid_datetime_format or numeric_value_out_of_range then
      return jsonb_build_object('error', 'Revisá los datos del cliente');
  end;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

create or replace function public.adm_cliente_borrar(p_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform fid._exigir_admin();
  delete from adm.clientes where id = p_id;
  return jsonb_build_object('ok', true);
end $$;

-- Pagó el mes (clientes cargados a mano); los carteles usan fid_admin_pago
create or replace function public.adm_cliente_pago(p_id uuid) returns date
language plpgsql security definer set search_path = '' as $$
declare v date;
begin
  perform fid._exigir_admin();
  update adm.clientes set vence = (greatest(coalesce(vence, current_date), current_date) + interval '1 month')::date, activo = true
   where id = p_id returning vence into v;
  return v;
end $$;

-- Crear o editar un sistema (sin planes = "Sistema completo")
create or replace function public.adm_sistema_guardar(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_id text; v_planes text[];
begin
  perform fid._exigir_admin();
  if coalesce(btrim(p->>'nombre'), '') = '' then return jsonb_build_object('error', 'Escribí el nombre del sistema'); end if;
  select coalesce(array_agg(x), '{}') into v_planes
    from (select fid._limpio(value, 30) x from jsonb_array_elements_text(coalesce(p->'planes', '[]'::jsonb)) where btrim(value) <> '' limit 8) t;
  begin
    if p->>'id' is null then
      v_id := left(trim(both '-' from regexp_replace(lower(translate(p->>'nombre', 'ÁÉÍÓÚáéíóúñü', 'AEIOUaeiounu')), '[^a-z0-9]+', '-', 'g')), 30);
      if length(v_id) < 2 then return jsonb_build_object('error', 'El nombre es muy corto'); end if;
      insert into adm.sistemas(id, nombre, emoji, planes, orden)
      values (v_id, fid._limpio(p->>'nombre', 40), coalesce(nullif(fid._limpio(p->>'emoji', 8), ''), '🧩'), v_planes,
              coalesce((select max(orden) from adm.sistemas), 0) + 1);
    else
      v_id := p->>'id';
      update adm.sistemas set nombre = fid._limpio(p->>'nombre', 40), emoji = coalesce(nullif(fid._limpio(p->>'emoji', 8), ''), emoji),
        planes = case when v_id = 'fidelizacion' then planes else v_planes end
      where id = v_id;
      if not found then return jsonb_build_object('error', 'No existe ese sistema'); end if;
    end if;
  exception
    when unique_violation then return jsonb_build_object('error', 'Ya hay un sistema con ese nombre');
    when check_violation then return jsonb_build_object('error', 'Revisá el nombre del sistema');
  end;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

revoke all on function public.adm_panel(), public.adm_cliente_guardar(jsonb), public.adm_cliente_borrar(uuid),
  public.adm_cliente_pago(uuid), public.adm_sistema_guardar(jsonb) from public, anon;
grant execute on function public.adm_panel(), public.adm_cliente_guardar(jsonb), public.adm_cliente_borrar(uuid),
  public.adm_cliente_pago(uuid), public.adm_sistema_guardar(jsonb) to authenticated;

-- Carteles: WhatsApp del dueño y notas también se guardan desde "Editar"
create or replace function public.fid_admin() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform fid._exigir_admin();
  return coalesce((select jsonb_agg(fid._publico(l) || jsonb_build_object(
      'id', l.id, 'plan', l.plan, 'activo', l.activo, 'precio', l.precio, 'vence', l.vence, 'destino', l.destino, 'destino_url', l.destino_url, 'wa_dueno', l.wa_dueno, 'notas', l.notas,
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
