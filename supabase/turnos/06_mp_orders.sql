-- Seña con Mercado Pago usando la API de Orders (reemplaza a Preferences, que se discontinúa)
alter table tur.turnos add column if not exists mp_orden text check (mp_orden ~ '^ORD[A-Z0-9]{10,40}$');

-- Guarda el id de la order de Mercado Pago del turno (para poder verificar el pago si el aviso tarda)
create or replace function public.tur_mp_orden(p_turno uuid, p_orden text) returns void
language sql security definer set search_path = '' as $$
  update tur.turnos set mp_orden = p_orden where id = p_turno and p_orden ~ '^ORD[A-Z0-9]{10,40}$'
$$;

-- Datos para verificar el pago de un turno que espera la seña (desde la página del cliente)
create or replace function public.tur_mp_verificar(p_codigo text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare t tur.turnos; k text;
begin
  if coalesce(p_codigo,'') !~ '^[a-f0-9]{32}$' then return jsonb_build_object('error', 'No encontramos ese turno'); end if;
  select * into t from tur.turnos where token_hash = tur._hash(p_codigo);
  if t.id is null or t.mp_orden is null then return jsonb_build_object('error', 'Sin pago para verificar'); end if;
  if not (t.estado = 'pendiente' or (t.estado = 'cancelado' and t.cancelado_por = 'cliente' and t.pago_vence is not null and t.cobrado = 0)) then
    return jsonb_build_object('listo', true);
  end if;
  select token into k from tur.mp where local_id = t.local_id;
  if k is null then return jsonb_build_object('error', 'Sin Mercado Pago'); end if;
  return jsonb_build_object('local_id', t.local_id, 'orden', t.mp_orden, 'token', k);
end $$;

revoke all on function public.tur_mp_orden(uuid, text), public.tur_mp_verificar(text) from public, anon, authenticated;
do $$ begin
  execute 'grant execute on function public.tur_mp_orden(uuid, text), public.tur_mp_verificar(text) to service_role';
exception when undefined_object then null; end $$;
