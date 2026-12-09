-- Info del local y wifi por sucursal (9/12/2026)
-- La dueña carga dirección, horarios, wifi, WhatsApp, Instagram y link de reseñas
-- desde el panel (Sucursales). La carta los muestra solo si la dueña prende cada parte.
-- Se guarda en pan.sucursales.info (ya existía, vacío). pan_mesa ya lo devuelve a la mesa.

create or replace function public.pan_info_guardar(p_sucursal uuid, p_info jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare s pan.sucursales; v jsonb;
  v_dir text; v_hor text; v_red text; v_clave text; v_wa text; v_wa_in text; v_ig text; v_res text;
  v_mw boolean; v_mi boolean;
begin
  select * into s from pan.sucursales where id = p_sucursal;
  if s.id is null then raise exception 'Sucursal no encontrada'; end if;
  perform pan._exigir_duena(s.negocio_id);
  if p_info is null or jsonb_typeof(p_info) <> 'object' then raise exception 'Datos inválidos'; end if;

  v_dir   := pan._limpio(p_info->>'direccion', 120);
  v_hor   := pan._limpio(p_info->>'horarios', 160);
  v_red   := pan._limpio(p_info->>'wifi_red', 32);
  v_clave := coalesce(p_info->>'wifi_clave', '');
  v_wa_in := btrim(coalesce(p_info->>'whatsapp', ''));
  v_ig    := lower(btrim(coalesce(p_info->>'instagram', '')));
  v_res   := btrim(coalesce(p_info->>'resenas', ''));
  v_mw    := coalesce((p_info->'mostrar_wifi') = 'true'::jsonb, false);
  v_mi    := coalesce((p_info->'mostrar_info') = 'true'::jsonb, false);

  -- Wifi: la clave va tal cual (puede tener espacios), sin caracteres de control. Vacía = red abierta.
  if v_clave ~ '[[:cntrl:]]' then raise exception 'La clave del wifi tiene caracteres inválidos'; end if;
  if v_clave <> '' and length(v_clave) not between 8 and 63 then raise exception 'La clave del wifi tiene que tener entre 8 y 63 caracteres (o dejala vacía si la red es abierta)'; end if;
  if v_mw and v_red = '' then raise exception 'Para mostrar el wifi falta el nombre de la red'; end if;

  -- WhatsApp del local
  if v_wa_in <> '' then
    v_wa := pan._celu(v_wa_in);
    if v_wa is null then raise exception 'Revisá el WhatsApp: poné la característica y el número (ej.: 351 555-1234)'; end if;
  else v_wa := ''; end if;

  -- Instagram: acepta @usuario o el link del perfil
  v_ig := regexp_replace(v_ig, '^(https?://)?(www\.)?instagram\.com/', '');
  v_ig := regexp_replace(v_ig, '^@', '');
  v_ig := regexp_replace(v_ig, '[/?#].*$', '');
  if v_ig <> '' and v_ig !~ '^[a-z0-9._]{1,30}$' then raise exception 'Revisá el Instagram: poné solo el usuario (ej.: lahornada.panaderia)'; end if;

  -- Reseñas: solo links de Google
  if v_res <> '' and (v_res !~ '^https://(g\.page|maps\.app\.goo\.gl|(www\.)?google\.com(\.ar)?|search\.google\.com|maps\.google\.com|g\.co)/[^[:space:]"''<>\\]*$' or length(v_res) > 320) then
    raise exception 'El link de reseñas tiene que ser de Google (copialo desde tu perfil de Google Maps)'; end if;

  if v_mi and v_dir = '' and v_hor = '' and v_wa = '' and v_ig = '' then
    raise exception 'Para mostrar la info del local cargá al menos la dirección o los horarios'; end if;

  v := jsonb_build_object('direccion', v_dir, 'horarios', v_hor, 'wifi_red', v_red, 'wifi_clave', v_clave,
         'whatsapp', v_wa, 'instagram', v_ig, 'resenas', v_res, 'mostrar_wifi', v_mw, 'mostrar_info', v_mi);
  update pan.sucursales set info = v where id = s.id;
  perform pan._log(s.negocio_id, s.id, coalesce(auth.jwt()->>'email','Dueña'), 'ajustes', 'Actualizó la info del local y el wifi de ' || s.nombre);
  return v;
end $$;

revoke all on function public.pan_info_guardar(uuid, jsonb) from public, anon;
grant execute on function public.pan_info_guardar(uuid, jsonb) to authenticated;
