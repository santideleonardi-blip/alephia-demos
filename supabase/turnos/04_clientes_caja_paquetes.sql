-- Turnero v3: clientes, cobros y caja, reportes, comisiones, paquetes de sesiones, gift cards
-- y sellos/puntos del cartel unido cuando el cliente viene.

-- ===== Tablas =====
alter table tur.profesionales add column if not exists comision smallint not null default 0 check (comision between 0 and 100);
alter table tur.locales add column if not exists inactivo_dias smallint not null default 45 check (inactivo_dias between 7 and 365);
alter table tur.turnos add column if not exists cobrado integer not null default 0 check (cobrado >= 0);

-- Datos que la dueña agrega de cada cliente (la clave son los últimos 10 números del celular)
create table if not exists tur.clientes (
  local_id uuid not null references tur.locales(id) on delete cascade,
  clave text not null check (clave ~ '^[0-9]{6,10}$'),
  nombre text not null default '' check (length(nombre) <= 40),
  notas text not null default '' check (length(notas) <= 1000),
  creado timestamptz not null default now(),
  primary key (local_id, clave)
);

-- Plata que entra o sale: cobros de turnos, ventas de paquetes y gift cards, movimientos a mano
create table if not exists tur.cobros (
  id bigint generated always as identity primary key,
  local_id uuid not null references tur.locales(id) on delete cascade,
  turno_id uuid references tur.turnos(id) on delete set null,
  profesional_id uuid references tur.profesionales(id) on delete set null,
  clave text not null default '',
  cliente text not null default '' check (length(cliente) <= 40),
  tipo text not null check (tipo in ('turno','sena','paquete','giftcard','ingreso','egreso')),
  medio text not null check (medio in ('efectivo','transferencia','tarjeta','mercadopago','giftcard','paquete')),
  monto integer not null check (monto between 0 and 100000000),
  detalle text not null default '' check (length(detalle) <= 200),
  t timestamptz not null default now()
);
create index if not exists cobros_local_t on tur.cobros(local_id, t);
create index if not exists cobros_clave on tur.cobros(local_id, clave);

-- Paquetes de sesiones que vende el local (ej: "5 masajes")
create table if not exists tur.paquetes_tipos (
  id uuid primary key default gen_random_uuid(),
  local_id uuid not null references tur.locales(id) on delete cascade,
  servicio_id uuid references tur.servicios(id) on delete cascade,
  nombre text not null check (length(nombre) between 1 and 60),
  sesiones smallint not null check (sesiones between 2 and 50),
  precio integer not null default 0 check (precio between 0 and 100000000),
  vence_dias smallint not null default 0 check (vence_dias between 0 and 730),
  activo boolean not null default true
);
create table if not exists tur.paquetes (
  id uuid primary key default gen_random_uuid(),
  local_id uuid not null references tur.locales(id) on delete cascade,
  tipo_id uuid references tur.paquetes_tipos(id) on delete set null,
  servicio_id uuid references tur.servicios(id) on delete set null,
  nombre text not null,
  clave text not null,
  cliente text not null default '',
  sesiones smallint not null,
  usadas smallint not null default 0 check (usadas >= 0),
  vence date,
  creado timestamptz not null default now(),
  check (usadas <= sesiones)
);
create index if not exists paquetes_cliente on tur.paquetes(local_id, clave);

create table if not exists tur.giftcards (
  id uuid primary key default gen_random_uuid(),
  local_id uuid not null references tur.locales(id) on delete cascade,
  codigo text not null check (codigo ~ '^[A-Z0-9]{8}$'),
  monto integer not null check (monto between 1 and 100000000),
  saldo integer not null check (saldo >= 0),
  para text not null default '' check (length(para) <= 40),
  de text not null default '' check (length(de) <= 40),
  vence date,
  creado timestamptz not null default now(),
  unique (local_id, codigo),
  check (saldo <= monto)
);

do $$ declare t text; begin
  for t in select tablename from pg_tables where schemaname = 'tur' loop
    execute format('alter table tur.%I enable row level security', t);
    execute format('revoke all on tur.%I from public, anon, authenticated', t);
  end loop;
end $$;

-- ===== Ayudantes =====
create or replace function tur._clave(t text) returns text
language sql immutable set search_path = '' as $$
  select right(regexp_replace(coalesce(t,''), '\D', '', 'g'), 10)
$$;

-- Suma el sello o los puntos en el cartel unido (si el cliente tiene tarjeta con ese celular)
create or replace function tur._fidelidad(p_local uuid, p_clave text, p_monto int, p_quien text) returns text
language plpgsql security definer set search_path = '' as $$
declare f fid.locales; c fid.clientes; n int;
begin
  if coalesce(p_clave,'') = '' then return null; end if;
  select fl.* into f from fid.locales fl join tur.locales tl on tl.fid_local_id = fl.id where tl.id = p_local;
  if f.id is null or not f.activo or f.modo = 'ninguno' then return null; end if;
  select * into c from fid.clientes where local_id = f.id and right(telefono, 10) = p_clave;
  if c.id is null then return null; end if;
  if f.modo = 'sellos' then
    if exists(select 1 from fid.cargas where cliente_id = c.id and tipo = 'sello' and t > now() - make_interval(hours => f.tope_horas)) then return null; end if;
    update fid.clientes set sellos = least(f.sellos_meta, sellos + 1), visitas = visitas + 1, ultima = now() where id = c.id returning * into c;
    insert into fid.cargas(local_id, cliente_id, cliente_nombre, empleado, tipo, n, det) values (f.id, c.id, c.nombre, p_quien, 'sello', 1, 'Turno');
    return format('%s sumó un sello (%s de %s)', c.nombre, c.sellos, f.sellos_meta);
  elsif f.puntos_tipo = 'monto' and p_monto > 0 then
    n := least(p_monto / greatest(f.puntos_cada, 1), f.tope_max_pts);
    if n <= 0 then return null; end if;
    update fid.clientes set puntos = puntos + n, visitas = visitas + 1, ultima = now() where id = c.id returning * into c;
    insert into fid.cargas(local_id, cliente_id, cliente_nombre, empleado, tipo, n, det) values (f.id, c.id, c.nombre, p_quien, 'puntos', n, 'Turno');
    return format('%s sumó %s puntos (tiene %s)', c.nombre, n, c.puntos);
  end if;
  return null;
end $$;

-- ===== Cobrar un turno (y marcarlo "Vino") =====
-- p: {medio, monto, paquete_id, giftcard, detalle}
create or replace function public.tur_dueno_cobrar(p_local uuid, p_turno uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare t tur.turnos; v_medio text := coalesce(p->>'medio','efectivo'); v_monto int := coalesce((p->>'monto')::int, 0);
  pq tur.paquetes; g tur.giftcards; v_fid text; v_quien text;
begin
  perform tur._exigir_dueno(p_local);
  select * into t from tur.turnos where id = p_turno and local_id = p_local for update;
  if t.id is null then raise exception 'No encontramos ese turno'; end if;
  if t.estado = 'cancelado' then raise exception 'Ese turno está cancelado'; end if;
  if v_medio not in ('efectivo','transferencia','tarjeta','mercadopago','giftcard','paquete') then raise exception 'Elegí cómo pagó'; end if;
  if v_monto < 0 then raise exception 'Revisá el monto'; end if;
  select pr.nombre into v_quien from tur.profesionales pr where pr.id = t.profesional_id;
  if v_medio = 'paquete' then
    select * into pq from tur.paquetes where id = (p->>'paquete_id')::uuid and local_id = p_local and clave = tur._clave(t.tel) for update;
    if pq.id is null then raise exception 'Elegí el paquete'; end if;
    if pq.usadas >= pq.sesiones then raise exception 'Ese paquete ya no tiene sesiones'; end if;
    if pq.vence is not null and pq.vence < tur._hoy() then raise exception 'Ese paquete venció'; end if;
    update tur.paquetes set usadas = usadas + 1 where id = pq.id;
    insert into tur.cobros(local_id, turno_id, profesional_id, clave, cliente, tipo, medio, monto, detalle)
    values (p_local, t.id, t.profesional_id, tur._clave(t.tel), t.nombre, 'turno', 'paquete', 0, 'Sesión ' || (pq.usadas + 1) || ' de ' || pq.sesiones || ' · ' || pq.nombre);
  elsif v_medio = 'giftcard' then
    select * into g from tur.giftcards where local_id = p_local and codigo = upper(btrim(coalesce(p->>'giftcard',''))) for update;
    if g.id is null then raise exception 'No existe esa gift card'; end if;
    if g.vence is not null and g.vence < tur._hoy() then raise exception 'Esa gift card venció'; end if;
    if g.saldo < v_monto then raise exception 'A la gift card le quedan $% : cobrá el resto aparte', g.saldo; end if;
    update tur.giftcards set saldo = saldo - v_monto where id = g.id;
    insert into tur.cobros(local_id, turno_id, profesional_id, clave, cliente, tipo, medio, monto, detalle)
    values (p_local, t.id, t.profesional_id, tur._clave(t.tel), t.nombre, 'turno', 'giftcard', v_monto, 'Gift card ' || g.codigo || ' · queda $' || (g.saldo - v_monto));
  elsif v_monto > 0 then
    insert into tur.cobros(local_id, turno_id, profesional_id, clave, cliente, tipo, medio, monto, detalle)
    values (p_local, t.id, t.profesional_id, tur._clave(t.tel), t.nombre, 'turno', v_medio, v_monto, left(coalesce(p->>'detalle', t.servicio), 200));
  end if;
  update tur.turnos set estado = 'atendido', cobrado = cobrado + case when v_medio = 'paquete' then 0 else v_monto end where id = t.id;
  if t.tel <> '' then
    insert into tur.clientes(local_id, clave, nombre) values (p_local, tur._clave(t.tel), t.nombre) on conflict (local_id, clave) do nothing;
  end if;
  v_fid := tur._fidelidad(p_local, tur._clave(t.tel), v_monto, coalesce(v_quien, 'Turnos'));
  return jsonb_build_object('ok', true, 'fidelidad', v_fid);
end $$;

-- Ingreso o gasto a mano (ej: venta de un producto, pago de luz)
create or replace function public.tur_dueno_mov(p_local uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform tur._exigir_dueno(p_local);
  if coalesce(p->>'tipo','') not in ('ingreso','egreso') then raise exception 'Elegí si es ingreso o gasto'; end if;
  if coalesce((p->>'monto')::int, 0) <= 0 then raise exception 'Poné el monto'; end if;
  insert into tur.cobros(local_id, tipo, medio, monto, detalle)
  values (p_local, p->>'tipo', coalesce(p->>'medio','efectivo'), (p->>'monto')::int, tur._limpio(p->>'detalle', 200));
  return jsonb_build_object('ok', true);
exception when check_violation or invalid_text_representation or numeric_value_out_of_range then
  raise exception 'Revisá el monto y cómo se pagó';
end $$;

create or replace function public.tur_dueno_mov_borrar(p_local uuid, p_id bigint) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform tur._exigir_dueno(p_local);
  delete from tur.cobros where id = p_id and local_id = p_local and tipo in ('ingreso','egreso');
  if not found then raise exception 'Solo se pueden borrar los movimientos cargados a mano'; end if;
  return jsonb_build_object('ok', true);
end $$;

-- Caja de un día
create or replace function public.tur_dueno_caja(p_local uuid, p_dia date default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare d date := coalesce(p_dia, tur._hoy()); a timestamptz; b timestamptz;
begin
  perform tur._exigir_dueno(p_local);
  a := d::timestamp at time zone 'America/Argentina/Cordoba'; b := (d + 1)::timestamp at time zone 'America/Argentina/Cordoba';
  return jsonb_build_object('dia', d, 'hoy', tur._hoy(),
    'movs', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 't', c.t, 'tipo', c.tipo, 'medio', c.medio, 'monto', c.monto, 'detalle', c.detalle, 'cliente', c.cliente,
              'profesional', (select pr.nombre from tur.profesionales pr where pr.id = c.profesional_id)) order by c.t desc)
            from tur.cobros c where c.local_id = p_local and c.t >= a and c.t < b), '[]'::jsonb),
    'por_medio', coalesce((select jsonb_object_agg(medio, n) from (select medio, sum(case when tipo = 'egreso' then -monto else monto end) n
            from tur.cobros where local_id = p_local and t >= a and t < b and medio not in ('paquete','giftcard') group by medio) x), '{}'::jsonb),
    'entro', (select coalesce(sum(monto), 0) from tur.cobros where local_id = p_local and t >= a and t < b and tipo <> 'egreso' and medio not in ('giftcard','paquete')),
    'salio', (select coalesce(sum(monto), 0) from tur.cobros where local_id = p_local and t >= a and t < b and tipo = 'egreso'),
    'pendientes', (select count(*) from tur.turnos where local_id = p_local and estado = 'confirmado' and inicio >= a and inicio < least(b, now())));
end $$;

-- Reportes de un período: totales, por profesional (con comisión), por servicio y por medio de pago
create or replace function public.tur_dueno_reporte(p_local uuid, p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare a timestamptz; b timestamptz;
begin
  perform tur._exigir_dueno(p_local);
  a := p_desde::timestamp at time zone 'America/Argentina/Cordoba'; b := (p_hasta + 1)::timestamp at time zone 'America/Argentina/Cordoba';
  return jsonb_build_object('desde', p_desde, 'hasta', p_hasta,
    'turnos', (select jsonb_build_object('total', count(*) filter (where estado <> 'cancelado'), 'atendidos', count(*) filter (where estado = 'atendido'),
        'ausentes', count(*) filter (where estado = 'ausente'), 'cancelados', count(*) filter (where estado = 'cancelado'),
        'web', count(*) filter (where origen = 'web' and estado <> 'cancelado'))
        from tur.turnos where local_id = p_local and inicio >= a and inicio < b),
    'facturado', (select coalesce(sum(monto), 0) from tur.cobros where local_id = p_local and t >= a and t < b and tipo in ('turno','sena') and medio <> 'giftcard'),
    'ventas', (select coalesce(sum(monto), 0) from tur.cobros where local_id = p_local and t >= a and t < b and tipo in ('paquete','giftcard','ingreso')),
    'gastos', (select coalesce(sum(monto), 0) from tur.cobros where local_id = p_local and t >= a and t < b and tipo = 'egreso'),
    'por_medio', coalesce((select jsonb_object_agg(medio, n) from (select medio, sum(monto) n from tur.cobros where local_id = p_local and t >= a and t < b and tipo <> 'egreso' group by medio) x), '{}'::jsonb),
    'profesionales', coalesce((select jsonb_agg(x order by x->>'nombre') from (
        select jsonb_build_object('id', pr.id, 'nombre', pr.nombre, 'color', pr.color, 'comision', pr.comision,
          'atendidos', (select count(*) from tur.turnos t where t.profesional_id = pr.id and t.estado = 'atendido' and t.inicio >= a and t.inicio < b),
          'ausentes', (select count(*) from tur.turnos t where t.profesional_id = pr.id and t.estado = 'ausente' and t.inicio >= a and t.inicio < b),
          'facturado', (select coalesce(sum(c.monto), 0) from tur.cobros c where c.profesional_id = pr.id and c.tipo in ('turno','sena') and c.t >= a and c.t < b),
          'comision_monto', (select coalesce(sum(c.monto), 0) from tur.cobros c where c.profesional_id = pr.id and c.tipo in ('turno','sena') and c.t >= a and c.t < b) * pr.comision / 100) x
        from tur.profesionales pr where pr.local_id = p_local) y(x)), '[]'::jsonb),
    'servicios', coalesce((select jsonb_agg(jsonb_build_object('nombre', servicio, 'n', n, 'plata', plata) order by n desc) from (
        select t.servicio, count(*) n, coalesce(sum(t.cobrado), 0) plata from tur.turnos t where t.local_id = p_local and t.estado = 'atendido' and t.inicio >= a and t.inicio < b
        group by t.servicio order by count(*) desc limit 10) s), '[]'::jsonb),
    'clientes', (select jsonb_build_object('total', count(distinct tur._clave(t.tel)),
        'nuevos', count(distinct tur._clave(t.tel)) filter (where not exists(select 1 from tur.turnos o where o.local_id = p_local and tur._clave(o.tel) = tur._clave(t.tel) and o.estado = 'atendido' and o.inicio < a)))
        from tur.turnos t where t.local_id = p_local and t.estado = 'atendido' and t.inicio >= a and t.inicio < b and t.tel <> ''));
end $$;

-- ===== Clientes =====
-- Lista: busca por nombre o celular. Con p_inactivos = N, solo los que no vienen hace N días y no tienen turno por venir.
create or replace function public.tur_dueno_clientes(p_local uuid, p_q text default '', p_inactivos int default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare q text := lower(btrim(coalesce(p_q,'')));
begin
  perform tur._exigir_dueno(p_local);
  return coalesce((select jsonb_agg(x order by x->>'ultima' desc nulls last) from (
    select jsonb_build_object('clave', k.clave, 'tel', k.tel, 'nombre', coalesce(nullif(c.nombre,''), k.nombre), 'notas', coalesce(c.notas, ''),
      'visitas', k.visitas, 'faltas', k.faltas, 'ultima', k.ultima, 'proximo', k.proximo,
      'gastado', (select coalesce(sum(co.monto), 0) from tur.cobros co where co.local_id = p_local and co.clave = k.clave and co.tipo <> 'egreso'),
      'paquetes', (select count(*) from tur.paquetes pq where pq.local_id = p_local and pq.clave = k.clave and pq.usadas < pq.sesiones and (pq.vence is null or pq.vence >= tur._hoy()))) x
    from (
      select tur._clave(t.tel) clave, (array_agg(t.tel order by t.inicio desc))[1] tel, (array_agg(t.nombre order by t.inicio desc))[1] nombre,
        count(*) filter (where t.estado = 'atendido') visitas, count(*) filter (where t.estado = 'ausente') faltas,
        max(t.inicio) filter (where t.estado = 'atendido') ultima, min(t.inicio) filter (where t.estado = 'confirmado' and t.inicio > now()) proximo
      from tur.turnos t where t.local_id = p_local and t.tel <> '' group by tur._clave(t.tel)
    ) k left join tur.clientes c on c.local_id = p_local and c.clave = k.clave
    where (q = '' or lower(coalesce(nullif(c.nombre,''), k.nombre)) like '%' || q || '%' or k.tel like '%' || regexp_replace(q, '\D', '', 'g') || '%' and regexp_replace(q, '\D', '', 'g') <> '')
      and (p_inactivos is null or (k.ultima < now() - make_interval(days => p_inactivos) and k.proximo is null))
    limit 300) y), '[]'::jsonb);
end $$;

create or replace function public.tur_dueno_cliente(p_local uuid, p_clave text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare k text := tur._clave(p_clave); f fid.locales; fc fid.clientes;
begin
  perform tur._exigir_dueno(p_local);
  select fl.* into f from fid.locales fl join tur.locales tl on tl.fid_local_id = fl.id where tl.id = p_local;
  if f.id is not null then select * into fc from fid.clientes where local_id = f.id and right(telefono, 10) = k; end if;
  return jsonb_build_object('clave', k,
    'datos', (select jsonb_build_object('nombre', c.nombre, 'notas', c.notas) from tur.clientes c where c.local_id = p_local and c.clave = k),
    'turnos', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'inicio', t.inicio, 'servicio', t.servicio, 'estado', t.estado, 'precio', t.precio, 'cobrado', t.cobrado, 'nombre', t.nombre, 'tel', t.tel,
        'profesional', (select pr.nombre from tur.profesionales pr where pr.id = t.profesional_id)) order by t.inicio desc)
        from (select * from tur.turnos where local_id = p_local and tur._clave(tel) = k order by inicio desc limit 60) t), '[]'::jsonb),
    'paquetes', coalesce((select jsonb_agg(jsonb_build_object('id', pq.id, 'nombre', pq.nombre, 'servicio_id', pq.servicio_id, 'sesiones', pq.sesiones, 'usadas', pq.usadas, 'vence', pq.vence) order by pq.creado desc)
        from tur.paquetes pq where pq.local_id = p_local and pq.clave = k), '[]'::jsonb),
    'gastado', (select coalesce(sum(co.monto), 0) from tur.cobros co where co.local_id = p_local and co.clave = k and co.tipo <> 'egreso'),
    'fidelidad', case when fc.id is null then null else jsonb_build_object('modo', f.modo, 'sellos', fc.sellos, 'meta', f.sellos_meta, 'puntos', fc.puntos) end);
end $$;

create or replace function public.tur_dueno_cliente_guardar(p_local uuid, p_clave text, p_nombre text, p_notas text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare k text := tur._clave(p_clave);
begin
  perform tur._exigir_dueno(p_local);
  if length(k) < 6 then raise exception 'Celular inválido'; end if;
  insert into tur.clientes(local_id, clave, nombre, notas) values (p_local, k, tur._limpio(p_nombre, 40), left(btrim(coalesce(p_notas,'')), 1000))
  on conflict (local_id, clave) do update set nombre = excluded.nombre, notas = excluded.notas;
  return jsonb_build_object('ok', true);
end $$;

-- Borrar los datos de un cliente (si lo pide): sus turnos quedan sin nombre ni celular para no romper la caja
create or replace function public.tur_dueno_cliente_borrar(p_local uuid, p_clave text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare k text := tur._clave(p_clave);
begin
  perform tur._exigir_dueno(p_local);
  if length(k) < 6 then raise exception 'Celular inválido'; end if;
  update tur.turnos set nombre = 'Cliente borrado', tel = '' where local_id = p_local and tur._clave(tel) = k;
  update tur.cobros set cliente = 'Cliente borrado', clave = '' where local_id = p_local and clave = k;
  delete from tur.paquetes where local_id = p_local and clave = k;
  delete from tur.clientes where local_id = p_local and clave = k;
  return jsonb_build_object('ok', true);
end $$;

-- ===== Paquetes =====
create or replace function public.tur_dueno_paquetes(p_local uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform tur._exigir_dueno(p_local);
  return jsonb_build_object(
    'tipos', coalesce((select jsonb_agg(jsonb_build_object('id', pt.id, 'nombre', pt.nombre, 'servicio_id', pt.servicio_id, 'sesiones', pt.sesiones, 'precio', pt.precio, 'vence_dias', pt.vence_dias, 'activo', pt.activo,
        'servicio', (select s.nombre from tur.servicios s where s.id = pt.servicio_id)) order by pt.nombre) from tur.paquetes_tipos pt where pt.local_id = p_local), '[]'::jsonb),
    'activos', coalesce((select jsonb_agg(jsonb_build_object('id', pq.id, 'nombre', pq.nombre, 'cliente', pq.cliente, 'clave', pq.clave, 'sesiones', pq.sesiones, 'usadas', pq.usadas, 'vence', pq.vence, 'creado', pq.creado) order by pq.creado desc)
        from tur.paquetes pq where pq.local_id = p_local and pq.usadas < pq.sesiones and (pq.vence is null or pq.vence >= tur._hoy())), '[]'::jsonb),
    'giftcards', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'codigo', g.codigo, 'monto', g.monto, 'saldo', g.saldo, 'para', g.para, 'de', g.de, 'vence', g.vence, 'creado', g.creado) order by g.creado desc)
        from tur.giftcards g where g.local_id = p_local and g.creado > now() - interval '400 days'), '[]'::jsonb));
end $$;

create or replace function public.tur_dueno_paquete_tipo(p_local uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_serv uuid := nullif(p->>'servicio_id','')::uuid;
begin
  perform tur._exigir_dueno(p_local);
  if v_serv is null or not exists(select 1 from tur.servicios where id = v_serv and local_id = p_local) then raise exception 'Elegí el servicio del paquete'; end if;
  begin
    if nullif(p->>'id','') is null then
      insert into tur.paquetes_tipos(local_id, servicio_id, nombre, sesiones, precio, vence_dias)
      values (p_local, v_serv, tur._limpio(p->>'nombre', 60), (p->>'sesiones')::int, coalesce((p->>'precio')::int, 0), coalesce((p->>'vence_dias')::int, 0));
    else
      update tur.paquetes_tipos set servicio_id = v_serv, nombre = tur._limpio(p->>'nombre', 60), sesiones = (p->>'sesiones')::int,
        precio = coalesce((p->>'precio')::int, 0), vence_dias = coalesce((p->>'vence_dias')::int, 0), activo = coalesce((p->>'activo')::boolean, activo)
       where id = (p->>'id')::uuid and local_id = p_local;
    end if;
  exception when check_violation or not_null_violation or invalid_text_representation or numeric_value_out_of_range then
    raise exception 'Revisá los datos: nombre, sesiones (2 a 50), precio y vencimiento';
  end;
  return jsonb_build_object('ok', true);
end $$;

-- Vender un paquete a un cliente (registra el cobro)
create or replace function public.tur_dueno_paquete_vender(p_local uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare pt tur.paquetes_tipos; k text := tur._clave(p->>'tel'); v_nom text := tur._limpio(p->>'nombre', 40); v_medio text := coalesce(p->>'medio','efectivo');
begin
  perform tur._exigir_dueno(p_local);
  select * into pt from tur.paquetes_tipos where id = (p->>'tipo_id')::uuid and local_id = p_local and activo;
  if pt.id is null then raise exception 'Elegí el paquete'; end if;
  if length(k) < 8 then raise exception 'Poné el celular del cliente (así lo reconoce cuando saca turno)'; end if;
  if v_nom = '' then raise exception 'Poné el nombre del cliente'; end if;
  if v_medio not in ('efectivo','transferencia','tarjeta','mercadopago') then raise exception 'Elegí cómo pagó'; end if;
  insert into tur.paquetes(local_id, tipo_id, servicio_id, nombre, clave, cliente, sesiones, vence)
  values (p_local, pt.id, pt.servicio_id, pt.nombre, k, v_nom, pt.sesiones, case when pt.vence_dias > 0 then tur._hoy() + pt.vence_dias end);
  if pt.precio > 0 then
    insert into tur.cobros(local_id, clave, cliente, tipo, medio, monto, detalle) values (p_local, k, v_nom, 'paquete', v_medio, pt.precio, 'Paquete ' || pt.nombre);
  end if;
  insert into tur.clientes(local_id, clave, nombre) values (p_local, k, v_nom) on conflict (local_id, clave) do nothing;
  return jsonb_build_object('ok', true);
end $$;

-- ===== Gift cards =====
create or replace function public.tur_dueno_giftcard(p_local uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_cod text; v_monto int := coalesce((p->>'monto')::int, 0); v_medio text := coalesce(p->>'medio','efectivo'); v_dias int := coalesce((p->>'vence_dias')::int, 0); i int := 0;
begin
  perform tur._exigir_dueno(p_local);
  if v_monto <= 0 then raise exception 'Poné el monto de la gift card'; end if;
  if v_medio not in ('efectivo','transferencia','tarjeta','mercadopago') then raise exception 'Elegí cómo pagó'; end if;
  loop
    v_cod := upper(substr(translate(encode(extensions.gen_random_bytes(12), 'base64'), '+/=01OIl', ''), 1, 8));
    exit when length(v_cod) = 8 and not exists(select 1 from tur.giftcards where local_id = p_local and codigo = v_cod);
    i := i + 1; if i > 20 then raise exception 'No se pudo crear el código, probá de nuevo'; end if;
  end loop;
  insert into tur.giftcards(local_id, codigo, monto, saldo, para, de, vence)
  values (p_local, v_cod, v_monto, v_monto, tur._limpio(p->>'para', 40), tur._limpio(p->>'de', 40), case when v_dias > 0 then tur._hoy() + v_dias end);
  insert into tur.cobros(local_id, tipo, medio, monto, detalle) values (p_local, 'giftcard', v_medio, v_monto, 'Gift card ' || v_cod || coalesce(' para ' || nullif(tur._limpio(p->>'para', 40), ''), ''));
  return jsonb_build_object('ok', true, 'codigo', v_cod);
exception when numeric_value_out_of_range or invalid_text_representation then
  raise exception 'Revisá el monto';
end $$;

-- ===== Lo que ya existía, con los datos nuevos =====
create or replace function public.tur_dueno_prof(p_local uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_id uuid; h jsonb;
begin
  perform tur._exigir_dueno(p_local);
  begin
    if nullif(p->>'id','') is null then
      insert into tur.profesionales(local_id, nombre, detalle, color, activo, orden, comision)
      values (p_local, tur._limpio(p->>'nombre', 40), tur._limpio(p->>'detalle', 60), coalesce(p->>'color', '#7c3aed'), coalesce((p->>'activo')::boolean, true),
              coalesce((select max(orden) + 1 from tur.profesionales where local_id = p_local), 0), coalesce((p->>'comision')::int, 0))
      returning id into v_id;
    else
      v_id := (p->>'id')::uuid;
      update tur.profesionales set nombre = tur._limpio(p->>'nombre', 40), detalle = tur._limpio(p->>'detalle', 60),
        color = coalesce(p->>'color', color), activo = coalesce((p->>'activo')::boolean, activo), comision = coalesce((p->>'comision')::int, comision)
       where id = v_id and local_id = p_local;
      if not found then raise exception 'No encontramos a esa persona'; end if;
    end if;
    if p ? 'servicios' then
      delete from tur.prof_serv where profesional_id = v_id;
      insert into tur.prof_serv(profesional_id, servicio_id)
      select v_id, s.id from tur.servicios s where s.local_id = p_local
         and s.id in (select (x #>> '{}')::uuid from jsonb_array_elements(coalesce(p->'servicios','[]'::jsonb)) x);
    end if;
    if p ? 'horarios' then
      if jsonb_array_length(p->'horarios') > 30 then raise exception 'Demasiados tramos de horario'; end if;
      delete from tur.horarios where profesional_id = v_id;
      for h in select * from jsonb_array_elements(p->'horarios') loop
        insert into tur.horarios(profesional_id, dia, desde, hasta) values (v_id, (h->>'dia')::int, (h->>'desde')::time, (h->>'hasta')::time);
      end loop;
    end if;
  exception when check_violation or not_null_violation or invalid_text_representation or invalid_datetime_format or datetime_field_overflow then
    raise exception 'Revisá los datos: nombre, color, comisión (0 a 100) y horarios (el "desde" tiene que ser antes del "hasta")';
  end;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

create or replace function public.tur_dueno_cfg(p_local uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform tur._exigir_dueno(p_local);
  begin
    update tur.locales set
      wa = case when p ? 'wa' then tur._tel(p->>'wa') else wa end,
      direccion = case when p ? 'direccion' then tur._limpio(p->>'direccion', 120) else direccion end,
      aviso = case when p ? 'aviso' then tur._limpio(p->>'aviso', 300) else aviso end,
      eslogan = case when p ? 'eslogan' then tur._limpio(p->>'eslogan', 80) else eslogan end,
      color = coalesce(p->>'color', color),
      tema = coalesce(p->>'tema', tema),
      intervalo = coalesce((p->>'intervalo')::int, intervalo),
      anticipacion_min = coalesce((p->>'anticipacion_min')::int, anticipacion_min),
      dias_max = coalesce((p->>'dias_max')::int, dias_max),
      cancelar_horas = coalesce((p->>'cancelar_horas')::int, cancelar_horas),
      inactivo_dias = coalesce((p->>'inactivo_dias')::int, inactivo_dias)
    where id = p_local;
  exception when check_violation or invalid_text_representation or numeric_value_out_of_range then
    raise exception 'Revisá los valores de los ajustes';
  end;
  return jsonb_build_object('ok', true);
end $$;

-- tur_dueno: suma comisión, cobrado, días de inactividad y si el cartel unido da sellos o puntos
create or replace function public.tur_dueno(p_local uuid, p_desde date default null, p_dias int default 1) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare l tur.locales; v_desde date := coalesce(p_desde, tur._hoy()); v_dias int := least(greatest(coalesce(p_dias,1),1),31);
  a timestamptz; b timestamptz;
begin
  perform tur._exigir_dueno(p_local);
  select * into l from tur.locales where id = p_local;
  a := v_desde::timestamp at time zone 'America/Argentina/Cordoba';
  b := (v_desde + v_dias)::timestamp at time zone 'America/Argentina/Cordoba';
  return jsonb_build_object(
    'local', jsonb_build_object('id', l.id, 'slug', l.slug, 'nombre', l.nombre, 'rubro', l.rubro, 'emoji', l.emoji, 'color', l.color, 'activo', l.activo,
      'tema', l.tema, 'eslogan', l.eslogan, 'logo_propio', l.logo, 'portada_propia', l.portada, 'fid_local_id', l.fid_local_id,
      'wa', l.wa, 'direccion', l.direccion, 'aviso', l.aviso, 'intervalo', l.intervalo, 'anticipacion_min', l.anticipacion_min,
      'dias_max', l.dias_max, 'cancelar_horas', l.cancelar_horas, 'inactivo_dias', l.inactivo_dias,
      'fidelidad', (select f.modo from fid.locales f where f.id = l.fid_local_id and f.activo)) || tur._marca(l),
    'hoy', tur._hoy(), 'desde', v_desde, 'dias', v_dias,
    'servicios', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'nombre', s.nombre, 'detalle', s.detalle, 'minutos', s.minutos, 'precio', s.precio,
         'activo', s.activo, 'orden', s.orden, 'categoria', s.categoria, 'foto', s.foto,
         'extras', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'nombre', x.nombre, 'minutos', x.minutos, 'precio', x.precio) order by x.orden, x.nombre)
                             from tur.adicionales x where x.servicio_id = s.id), '[]'::jsonb)) order by s.orden, s.nombre)
       from tur.servicios s where s.local_id = l.id), '[]'::jsonb),
    'profesionales', coalesce((select jsonb_agg(jsonb_build_object('id', pr.id, 'nombre', pr.nombre, 'detalle', pr.detalle, 'color', pr.color, 'activo', pr.activo, 'orden', pr.orden, 'comision', pr.comision,
         'servicios', (select coalesce(jsonb_agg(ps.servicio_id), '[]'::jsonb) from tur.prof_serv ps where ps.profesional_id = pr.id),
         'horarios', (select coalesce(jsonb_agg(jsonb_build_object('dia', h.dia, 'desde', to_char(h.desde, 'HH24:MI'), 'hasta', to_char(h.hasta, 'HH24:MI')) order by h.dia, h.desde), '[]'::jsonb)
                       from tur.horarios h where h.profesional_id = pr.id)) order by pr.orden, pr.nombre)
       from tur.profesionales pr where pr.local_id = l.id), '[]'::jsonb),
    'bloqueos', coalesce((select jsonb_agg(jsonb_build_object('id', bq.id, 'profesional_id', bq.profesional_id, 'desde', bq.desde, 'hasta', bq.hasta, 'motivo', bq.motivo) order by bq.desde)
       from tur.bloqueos bq where bq.local_id = l.id and bq.hasta > now()), '[]'::jsonb),
    'turnos', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'profesional_id', t.profesional_id, 'servicio', t.servicio, 'servicio_id', t.servicio_id, 'items', t.items, 'minutos', t.minutos, 'precio', t.precio,
         'cobrado', t.cobrado, 'inicio', t.inicio, 'fin', t.fin, 'nombre', t.nombre, 'tel', t.tel, 'estado', t.estado, 'origen', t.origen, 'cancelado_por', t.cancelado_por,
         'recordado', t.recordado, 'creado', t.creado) order by t.inicio)
       from tur.turnos t where t.local_id = l.id and t.inicio >= a and t.inicio < b), '[]'::jsonb),
    'nuevos', (select count(*) from tur.turnos t where t.local_id = l.id and t.origen = 'web' and t.estado = 'confirmado' and t.creado > now() - interval '24 hours'),
    'proximos', (select count(*) from tur.turnos t where t.local_id = l.id and t.estado = 'confirmado' and t.inicio > now()));
end $$;

-- ===== Permisos =====
do $$ declare f record; begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'tur' or (n.nspname = 'public' and p.proname in ('tur_dueno_cobrar','tur_dueno_mov','tur_dueno_mov_borrar','tur_dueno_caja','tur_dueno_reporte',
             'tur_dueno_clientes','tur_dueno_cliente','tur_dueno_cliente_guardar','tur_dueno_cliente_borrar','tur_dueno_paquetes','tur_dueno_paquete_tipo',
             'tur_dueno_paquete_vender','tur_dueno_giftcard','tur_dueno_prof','tur_dueno_cfg','tur_dueno')) loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
  end loop;
end $$;
grant execute on function public.tur_dueno_cobrar(uuid, uuid, jsonb), public.tur_dueno_mov(uuid, jsonb), public.tur_dueno_mov_borrar(uuid, bigint),
  public.tur_dueno_caja(uuid, date), public.tur_dueno_reporte(uuid, date, date), public.tur_dueno_clientes(uuid, text, int), public.tur_dueno_cliente(uuid, text),
  public.tur_dueno_cliente_guardar(uuid, text, text, text), public.tur_dueno_cliente_borrar(uuid, text), public.tur_dueno_paquetes(uuid),
  public.tur_dueno_paquete_tipo(uuid, jsonb), public.tur_dueno_paquete_vender(uuid, jsonb), public.tur_dueno_giftcard(uuid, jsonb),
  public.tur_dueno_prof(uuid, jsonb), public.tur_dueno_cfg(uuid, jsonb), public.tur_dueno(uuid, date, int)
  to authenticated;
