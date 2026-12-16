-- Turnero de Alephia (barberías, estéticas, peluquerías, uñas) — esquema privado "tur"
-- Las tablas no están expuestas en la API: todo pasa por funciones públicas tur_* que revisan quién llama.
-- Usa privado.admins (la cuenta de Alephia), extensions.pgcrypto y extensions.btree_gist.

create extension if not exists btree_gist with schema extensions;

create schema if not exists tur;
revoke all on schema tur from public, anon, authenticated;

create table tur.locales (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique check (slug ~ '^[a-z0-9-]{3,40}$'),
  nombre text not null check (length(nombre) between 2 and 60),
  rubro text not null default '' check (length(rubro) <= 40),
  emoji text not null default '✂️' check (length(emoji) <= 8),
  color text not null default '#7c3aed' check (color ~ '^#[0-9a-fA-F]{6}$'),
  activo boolean not null default true,
  wa text not null default '' check (wa ~ '^[0-9]{0,15}$'),
  direccion text not null default '' check (length(direccion) <= 120),
  aviso text not null default '' check (length(aviso) <= 300),
  intervalo smallint not null default 15 check (intervalo between 5 and 120),
  anticipacion_min integer not null default 60 check (anticipacion_min between 0 and 10080),
  dias_max smallint not null default 30 check (dias_max between 1 and 120),
  cancelar_horas smallint not null default 2 check (cancelar_horas between 0 and 168),
  creado timestamptz not null default now()
);

create table tur.miembros (
  local_id uuid not null references tur.locales(id) on delete cascade,
  user_id uuid not null,
  primary key (local_id, user_id)
);
create index on tur.miembros(user_id);

create table tur.invitaciones (
  email text not null check (email = lower(email) and email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
  local_id uuid not null references tur.locales(id) on delete cascade,
  primary key (email, local_id)
);

-- Quienes atienden (profesionales, cabinas, sillones)
create table tur.profesionales (
  id uuid primary key default gen_random_uuid(),
  local_id uuid not null references tur.locales(id) on delete cascade,
  nombre text not null check (length(nombre) between 1 and 40),
  detalle text not null default '' check (length(detalle) <= 60),
  color text not null default '#7c3aed' check (color ~ '^#[0-9a-fA-F]{6}$'),
  activo boolean not null default true,
  orden smallint not null default 0,
  creado timestamptz not null default now()
);
create index on tur.profesionales(local_id);

create table tur.servicios (
  id uuid primary key default gen_random_uuid(),
  local_id uuid not null references tur.locales(id) on delete cascade,
  nombre text not null check (length(nombre) between 1 and 60),
  detalle text not null default '' check (length(detalle) <= 120),
  minutos smallint not null check (minutos between 5 and 480),
  precio integer not null default 0 check (precio between 0 and 100000000),
  activo boolean not null default true,
  orden smallint not null default 0,
  creado timestamptz not null default now()
);
create index on tur.servicios(local_id);

-- Qué servicio hace cada profesional
create table tur.prof_serv (
  profesional_id uuid not null references tur.profesionales(id) on delete cascade,
  servicio_id uuid not null references tur.servicios(id) on delete cascade,
  primary key (profesional_id, servicio_id)
);
create index on tur.prof_serv(servicio_id);

-- Horario de cada profesional por día de la semana (0 = domingo). Puede tener varios tramos por día.
create table tur.horarios (
  id bigint generated always as identity primary key,
  profesional_id uuid not null references tur.profesionales(id) on delete cascade,
  dia smallint not null check (dia between 0 and 6),
  desde time not null,
  hasta time not null,
  check (desde < hasta)
);
create index on tur.horarios(profesional_id, dia);

-- Días u horas sin atención (feriados, vacaciones, trámites). Sin profesional = todo el local.
create table tur.bloqueos (
  id uuid primary key default gen_random_uuid(),
  local_id uuid not null references tur.locales(id) on delete cascade,
  profesional_id uuid references tur.profesionales(id) on delete cascade,
  desde timestamptz not null,
  hasta timestamptz not null,
  motivo text not null default '' check (length(motivo) <= 60),
  check (desde < hasta)
);
create index on tur.bloqueos(local_id, hasta);

create table tur.turnos (
  id uuid primary key default gen_random_uuid(),
  local_id uuid not null references tur.locales(id) on delete cascade,
  profesional_id uuid not null references tur.profesionales(id) on delete cascade,
  servicio_id uuid references tur.servicios(id) on delete set null,
  servicio text not null,
  minutos smallint not null,
  precio integer not null default 0,
  inicio timestamptz not null,
  fin timestamptz not null,
  nombre text not null check (length(nombre) between 1 and 40),
  tel text not null default '' check (tel ~ '^[0-9]{0,15}$'),
  token_hash text unique,
  estado text not null default 'confirmado' check (estado in ('confirmado','cancelado','ausente','atendido')),
  origen text not null default 'web' check (origen in ('web','local')),
  cancelado_por text check (cancelado_por in ('cliente','local')),
  recordado timestamptz,
  creado timestamptz not null default now(),
  check (inicio < fin),
  -- Un profesional no puede tener dos turnos que se pisen
  constraint turnos_sin_superponer exclude using gist (profesional_id with =, tstzrange(inicio, fin, '[)') with &&)
    where (estado <> 'cancelado')
);
create index on tur.turnos(local_id, inicio);
create index on tur.turnos(local_id, tel, inicio);

-- Nadie entra directo a las tablas
do $$ declare t text; begin
  for t in select tablename from pg_tables where schemaname = 'tur' loop
    execute format('alter table tur.%I enable row level security', t);
    execute format('revoke all on tur.%I from public, anon, authenticated', t);
  end loop;
end $$;
