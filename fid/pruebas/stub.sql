do $$ begin create role anon; exception when others then null; end $$; do $$ begin create role authenticated; exception when others then null; end $$;
create schema extensions; create extension pgcrypto with schema extensions;
create schema auth;
create table auth.users(id uuid primary key, email text, email_confirmed_at timestamptz);
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('t.uid',true),'')::uuid $$;
create schema privado; create table privado.admins(user_id uuid primary key);
insert into auth.users values ('00000000-0000-0000-0000-00000000000a','santi@alephia.dev',now()),('00000000-0000-0000-0000-00000000000b','duena@barberia.com',now()),('00000000-0000-0000-0000-00000000000c','otro@x.com',now());
insert into privado.admins values ('00000000-0000-0000-0000-00000000000a');
