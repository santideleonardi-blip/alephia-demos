# Pruebas del cartel NFC + QR (sin tocar Supabase real)

- `stub.sql`: imita lo mínimo de Supabase (roles, auth.users, privado.admins, pgcrypto) en un Postgres local.
- `server.py`: sirve las páginas y simula la API de Supabase (rpc y login) contra ese Postgres. Contraseña de prueba de todos los usuarios: `Prueba1234`.
- `ui.py`: recorre todo con Playwright (Alephia crea locales, la dueña configura y crea empleados, el cliente se da de alta, la caja carga, el cliente confirma, canje, pausa, borrar datos).

Esta carpeta no se publica.
