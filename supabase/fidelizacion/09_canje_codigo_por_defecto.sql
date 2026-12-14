-- Se aplica DESPUÉS de publicar en alephia.dev la página que manda el código (?k=) al canjear.
-- Desde acá, cada local nuevo nace con su código secreto: el link del sticker y del QR lo lleva.
alter table fid.locales alter column toque set default substr(replace(gen_random_uuid()::text, '-', ''), 1, 10);
