-- Sistema real de panaderías (Alephia) — esquema privado
-- Las tablas viven en el esquema "pan", que NO está expuesto en la API.
-- Todo acceso pasa por funciones públicas pan_* que validan quién llama.

create schema if not exists pan;
revoke all on schema pan from public, anon, authenticated;

create table pan.negocios (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique check (slug ~ '^[a-z0-9-]{3,40}$'),
  nombre text not null check (length(nombre) between 2 and 60),
  cfg jsonb not null default '{}'::jsonb check (pg_column_size(cfg) < 200000),
  activo boolean not null default true,
  creado timestamptz not null default now()
);

create table pan.sucursales (
  id uuid primary key default gen_random_uuid(),
  negocio_id uuid not null references pan.negocios(id) on delete cascade,
  slug text not null check (slug ~ '^[a-z0-9-]{2,30}$'),
  nombre text not null check (length(nombre) between 2 and 40),
  orden smallint not null default 0,
  info jsonb not null default '{}'::jsonb check (pg_column_size(info) < 20000),
  salon jsonb check (pg_column_size(salon) < 100000),
  perm jsonb not null default '{"make":true,"del":"own"}'::jsonb,
  pin_hash text,
  unique (negocio_id, slug)
);
create index on pan.sucursales(negocio_id);

create table pan.mesas (
  id uuid primary key default gen_random_uuid(),
  sucursal_id uuid not null references pan.sucursales(id) on delete cascade,
  numero smallint not null check (numero between 1 and 999),
  token text not null unique check (token ~ '^[a-z0-9]{12,40}$'),
  unique (sucursal_id, numero)
);

create table pan.productos (
  id uuid primary key default gen_random_uuid(),
  negocio_id uuid not null references pan.negocios(id) on delete cascade,
  codigo text not null check (codigo ~ '^[a-z0-9-]{1,30}$'),
  categoria text not null check (length(categoria) between 1 and 40),
  nombre text not null check (length(nombre) between 1 and 60),
  descripcion text not null default '' check (length(descripcion) <= 140),
  precio integer not null check (precio between 0 and 10000000),
  img text not null default 'cup' check (img ~ '^[a-z]{2,10}$'),
  foto_url text check (foto_url is null or foto_url ~ '^https://'),
  sin_tacc boolean not null default false,
  oculto boolean not null default false,
  opciones jsonb not null default '[]'::jsonb check (jsonb_typeof(opciones) = 'array' and pg_column_size(opciones) < 8000),
  orden smallint not null default 0,
  unique (negocio_id, codigo)
);

create table pan.promos (
  id uuid primary key default gen_random_uuid(),
  negocio_id uuid not null references pan.negocios(id) on delete cascade,
  sucursal_id uuid references pan.sucursales(id) on delete cascade, -- null = de la casa
  codigo text not null check (codigo ~ '^[a-z0-9-]{1,30}$'),
  nombre text not null check (length(nombre) between 1 and 60),
  descripcion text not null default '' check (length(descripcion) <= 140),
  precio integer not null check (precio between 0 and 10000000),
  precio_antes integer check (precio_antes is null or precio_antes between 0 and 10000000),
  img text not null default 'combo' check (img ~ '^[a-z]{2,10}$'),
  componentes jsonb not null default '{}'::jsonb check (jsonb_typeof(componentes) = 'object'),
  activa boolean not null default true,
  creada_por text not null default 'duena' check (creada_por in ('duena','mostrador')),
  creado timestamptz not null default now(),
  unique (negocio_id, codigo)
);
create index on pan.promos(sucursal_id);

create table pan.promos_ocultas (
  sucursal_id uuid not null references pan.sucursales(id) on delete cascade,
  promo_id uuid not null references pan.promos(id) on delete cascade,
  primary key (sucursal_id, promo_id)
);

create table pan.agotados (
  sucursal_id uuid not null references pan.sucursales(id) on delete cascade,
  codigo text not null,
  primary key (sucursal_id, codigo)
);

create table pan.pedidos (
  id bigint generated always as identity primary key,
  negocio_id uuid not null references pan.negocios(id) on delete cascade,
  sucursal_id uuid not null references pan.sucursales(id) on delete cascade,
  mesa_id uuid not null references pan.mesas(id) on delete cascade,
  items jsonb not null check (jsonb_typeof(items) = 'array'),
  total integer not null check (total >= 0),
  nota text not null default '' check (length(nota) <= 200),
  estado smallint not null default 0 check (estado between 0 and 3),
  cancelado boolean not null default false,
  motivo text check (length(motivo) <= 120),
  pagado boolean not null default false,
  medio text,
  creado timestamptz not null default now(),
  cambiado timestamptz not null default now()
);
create index on pan.pedidos(sucursal_id, creado desc);
create index on pan.pedidos(mesa_id, creado desc);

create table pan.cuentas (
  id bigint generated always as identity primary key,
  sucursal_id uuid not null references pan.sucursales(id) on delete cascade,
  mesa_id uuid not null references pan.mesas(id) on delete cascade,
  medio text not null check (medio in ('Efectivo','Tarjeta','Mercado Pago','Transferencia')),
  total integer not null default 0,
  propina integer not null default 0 check (propina between 0 and 10000000),
  cobrada boolean not null default false,
  creado timestamptz not null default now(),
  cobrada_at timestamptz
);
create index on pan.cuentas(sucursal_id, creado desc);
create index on pan.cuentas(mesa_id);

create table pan.llamados (
  id bigint generated always as identity primary key,
  sucursal_id uuid not null references pan.sucursales(id) on delete cascade,
  mesa_id uuid not null references pan.mesas(id) on delete cascade,
  motivo text not null default '' check (length(motivo) <= 60),
  atendido boolean not null default false,
  creado timestamptz not null default now()
);
create index on pan.llamados(sucursal_id, creado desc);
create index on pan.llamados(mesa_id);

-- Personas del negocio. El rol "duena" solo lo asigna Alephia.
create table pan.miembros (
  negocio_id uuid not null references pan.negocios(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  rol text not null check (rol in ('duena')),
  primary key (negocio_id, user_id)
);
create index on pan.miembros(user_id);

create table pan.invitaciones (
  email text not null check (email = lower(email)),
  negocio_id uuid not null references pan.negocios(id) on delete cascade,
  rol text not null default 'duena' check (rol in ('duena')),
  creado timestamptz not null default now(),
  primary key (email, negocio_id)
);
create index on pan.invitaciones(negocio_id);

-- Sesiones de los mostradores (entran con la clave de su sucursal)
create table pan.sesiones (
  token_hash text primary key,
  sucursal_id uuid not null references pan.sucursales(id) on delete cascade,
  creado timestamptz not null default now(),
  vence timestamptz not null
);
create index on pan.sesiones(sucursal_id);

-- Freno a quien prueba claves
create table pan.intentos (
  clave text primary key,
  fallas smallint not null default 0,
  bloqueado_hasta timestamptz,
  ultimo timestamptz not null default now()
);

-- Club (tarjeta de sellos) y sugerencias: datos personales
create table pan.club (
  id uuid primary key default gen_random_uuid(),
  negocio_id uuid not null references pan.negocios(id) on delete cascade,
  telefono text not null check (telefono ~ '^[0-9]{8,15}$'),
  nombre text not null check (length(nombre) between 1 and 40),
  cumple text check (cumple ~ '^[0-9]{2}-[0-9]{2}$'),
  optin_whatsapp boolean not null default false,
  consentimiento_at timestamptz not null,
  visitas integer not null default 0,
  sellos integer not null default 0,
  canjes integer not null default 0,
  primera timestamptz not null default now(),
  ultima timestamptz not null default now(),
  unique (negocio_id, telefono)
);

create table pan.sugerencias (
  id bigint generated always as identity primary key,
  sucursal_id uuid not null references pan.sucursales(id) on delete cascade,
  mesa_id uuid references pan.mesas(id) on delete set null,
  texto text not null check (length(texto) between 1 and 500),
  leida boolean not null default false,
  creado timestamptz not null default now()
);
create index on pan.sugerencias(sucursal_id, creado desc);

create table pan.registro (
  id bigint generated always as identity primary key,
  negocio_id uuid not null references pan.negocios(id) on delete cascade,
  sucursal_id uuid references pan.sucursales(id) on delete set null,
  quien text not null,
  tipo text not null,
  texto text not null check (length(texto) <= 300),
  creado timestamptz not null default now()
);
create index on pan.registro(negocio_id, creado desc);

-- Candado extra: RLS prendido en todas y sin políticas = nadie entra directo
do $$ declare t text; begin
  for t in select tablename from pg_tables where schemaname = 'pan' loop
    execute format('alter table pan.%I enable row level security', t);
    execute format('revoke all on pan.%I from public, anon, authenticated', t);
  end loop;
end $$;
