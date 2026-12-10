-- Cartel NFC + QR de Alephia (fidelización) — esquema privado "fid"
-- Las tablas no están expuestas en la API: todo pasa por funciones públicas fid_* que revisan quién llama.
-- Usa privado.admins (ya existe, la cuenta de Alephia) y extensions.pgcrypto.

create schema if not exists fid;
revoke all on schema fid from public, anon, authenticated;

create table fid.locales (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique check (slug ~ '^[a-z0-9-]{3,40}$'),
  nombre text not null check (length(nombre) between 2 and 60),
  rubro text not null default '' check (length(rubro) <= 40),
  emoji text not null default '🏪' check (length(emoji) <= 8),
  color text not null default '#0f9d8a' check (color ~ '^#[0-9a-fA-F]{6}$'),
  activo boolean not null default true,
  precio integer not null default 0 check (precio between 0 and 100000000),
  vence date not null default (current_date + 30),
  -- botones del cartel: {google:{on}, ig:{on,user}, wa:{on,num}, wifi:{on,red,clave}}
  btn jsonb not null default '{"google":{"on":true},"ig":{"on":false,"user":""},"wa":{"on":false,"num":""},"wifi":{"on":false,"red":"","clave":""}}'::jsonb
      check (jsonb_typeof(btn) = 'object' and pg_column_size(btn) < 4000),
  review_url text not null default '' check (review_url = '' or (review_url ~ '^https://[^\s<>"]+$' and length(review_url) <= 400)),
  destino text not null default 'pagina' check (destino in ('pagina','link')),
  destino_url text not null default '' check (destino_url = '' or (destino_url ~ '^https://[^\s<>"]+$' and length(destino_url) <= 400)),
  modo text not null default 'ninguno' check (modo in ('ninguno','sellos','puntos')),
  sellos_meta smallint not null default 8 check (sellos_meta between 3 and 20),
  sellos_premio text not null default 'Un regalo de la casa' check (length(sellos_premio) between 1 and 60),
  puntos_tipo text not null default 'servicios' check (puntos_tipo in ('servicios','monto')),
  puntos_cada integer not null default 1000 check (puntos_cada between 1 and 10000000),
  servicios jsonb not null default '[]'::jsonb check (jsonb_typeof(servicios) = 'array' and jsonb_array_length(servicios) <= 40),
  premios jsonb not null default '[]'::jsonb check (jsonb_typeof(premios) = 'array' and jsonb_array_length(premios) <= 20),
  tope_horas smallint not null default 24 check (tope_horas between 1 and 168),
  tope_max_pts integer not null default 200 check (tope_max_pts between 1 and 1000000),
  tope_dia smallint not null default 2 check (tope_dia between 1 and 20),
  creado timestamptz not null default now()
);

-- Dueños: cuenta de Supabase Auth unida a su local
create table fid.miembros (
  local_id uuid not null references fid.locales(id) on delete cascade,
  user_id uuid not null,
  primary key (local_id, user_id)
);
create index on fid.miembros(user_id);

-- Email del dueño que todavía no creó su cuenta
create table fid.invitaciones (
  email text not null check (email = lower(email) and email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
  local_id uuid not null references fid.locales(id) on delete cascade,
  primary key (email, local_id)
);

-- Empleados de la caja (el PIN se guarda cifrado)
create table fid.empleados (
  id uuid primary key default gen_random_uuid(),
  local_id uuid not null references fid.locales(id) on delete cascade,
  nombre text not null check (length(nombre) between 1 and 30),
  pin_hash text not null,
  creado timestamptz not null default now()
);
create index on fid.empleados(local_id);

-- Caja anclada: sesión larga por celu/tablet. Si se quita al empleado, se borra su sesión.
create table fid.sesiones (
  token_hash text primary key,
  local_id uuid not null references fid.locales(id) on delete cascade,
  empleado_id uuid references fid.empleados(id) on delete cascade, -- null = el dueño
  nombre text not null,
  creado timestamptz not null default now(),
  vence timestamptz not null
);
create index on fid.sesiones(local_id);
create index on fid.sesiones(empleado_id);

-- Clientes del local (datos personales: solo con consentimiento)
create table fid.clientes (
  id uuid primary key default gen_random_uuid(),
  local_id uuid not null references fid.locales(id) on delete cascade,
  telefono text not null check (telefono ~ '^[0-9]{8,15}$'),
  nombre text not null check (length(nombre) between 1 and 40),
  consentimiento_at timestamptz not null,
  sellos integer not null default 0 check (sellos >= 0),
  puntos integer not null default 0 check (puntos >= 0),
  visitas integer not null default 0,
  ultima timestamptz,
  alta timestamptz not null default now(),
  unique (local_id, telefono)
);

-- Llave secreta guardada en el celu del cliente
create table fid.dispositivos (
  token_hash text primary key,
  cliente_id uuid not null references fid.clientes(id) on delete cascade,
  creado timestamptz not null default now()
);
create index on fid.dispositivos(cliente_id);

-- Quién apoyó el celu en el cartel (vale 5 minutos)
create table fid.presentes (
  cliente_id uuid primary key references fid.clientes(id) on delete cascade,
  local_id uuid not null references fid.locales(id) on delete cascade,
  t timestamptz not null default now()
);
create index on fid.presentes(local_id, t);

-- Cargas que esperan que el cliente confirme en su celu (valen 5 minutos)
create table fid.pendientes (
  cliente_id uuid primary key references fid.clientes(id) on delete cascade,
  local_id uuid not null references fid.locales(id) on delete cascade,
  empleado text not null,
  n integer not null check (n between 1 and 1000000),
  det text not null check (length(det) <= 200),
  t timestamptz not null default now()
);
create index on fid.pendientes(local_id);

-- Pedidos de premio
create table fid.canjes (
  id uuid primary key default gen_random_uuid(),
  local_id uuid not null references fid.locales(id) on delete cascade,
  cliente_id uuid not null references fid.clientes(id) on delete cascade,
  premio text not null,
  pts integer not null default 0,
  estado text not null default 'pendiente' check (estado in ('pendiente','entregado','rechazado','cancelado')),
  t timestamptz not null default now(),
  resuelto timestamptz
);
create unique index canjes_un_pendiente on fid.canjes(cliente_id) where estado = 'pendiente';
create index on fid.canjes(local_id, t);

-- Historial: sellos, puntos, premios y "No fui yo"
create table fid.cargas (
  id bigint generated always as identity primary key,
  local_id uuid not null references fid.locales(id) on delete cascade,
  cliente_id uuid references fid.clientes(id) on delete set null,
  cliente_nombre text not null,
  empleado text not null,
  tipo text not null check (tipo in ('sello','puntos','canje','rechazo')),
  n integer not null default 0,
  det text not null default '',
  t timestamptz not null default now()
);
create index on fid.cargas(local_id, t);
create index on fid.cargas(cliente_id, t);

-- Estadísticas: toques del cartel y clics en los botones
create table fid.eventos (
  id bigint generated always as identity primary key,
  local_id uuid not null references fid.locales(id) on delete cascade,
  tipo text not null check (tipo in ('scan','review','ig','wa','wifi')),
  t timestamptz not null default now()
);
create index on fid.eventos(local_id, t);

-- Freno a quien prueba PINs
create table fid.intentos (
  clave text primary key,
  fallas smallint not null default 0,
  bloqueado_hasta timestamptz,
  ultimo timestamptz not null default now()
);

-- Nadie entra directo a las tablas
do $$ declare t text; begin
  for t in select tablename from pg_tables where schemaname = 'fid' loop
    execute format('alter table fid.%I enable row level security', t);
    execute format('revoke all on fid.%I from public, anon, authenticated', t);
  end loop;
end $$;
