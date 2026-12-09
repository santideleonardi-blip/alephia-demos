-- Baja de avisos pedida por el cliente fuera del local (por ejemplo, respondiendo "BAJA" al WhatsApp).
-- Ley 25.326 art. 27 inc. 3: el titular puede pedir en cualquier momento el retiro o bloqueo.
-- La dueña la registra desde el panel; apaga los tres avisos y guarda la fecha.

create or replace function public.pan_club_baja_avisos(p_negocio uuid, p_cliente uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare c pan.club;
begin
  perform pan._exigir_duena(p_negocio);
  select * into c from pan.club where id = p_cliente and negocio_id = p_negocio;
  if c.id is null then raise exception 'Cliente no encontrado' using errcode = 'PN005'; end if;
  update pan.club set
    optin_vuelta = false, optin_vuelta_at = case when optin_vuelta then now() else optin_vuelta_at end,
    optin_cumple = false, optin_cumple_at = case when optin_cumple then now() else optin_cumple_at end,
    optin_promos = false, optin_promos_at = case when optin_promos then now() else optin_promos_at end
  where id = c.id;
  perform pan._log(p_negocio, null, coalesce(auth.jwt()->>'email','dueña'), 'club',
    left('Baja de avisos por WhatsApp a pedido de ' || split_part(c.nombre,' ',1), 300));
end $$;

revoke all on function public.pan_club_baja_avisos(uuid,uuid) from public, anon, authenticated;
grant execute on function public.pan_club_baja_avisos(uuid,uuid) to authenticated;
