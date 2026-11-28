-- Local disposable PostgreSQL fixture. Vault and pg_net are simulated.
do $$
begin
  if current_database() <> 'feedback_test' then
    raise exception 'Run on the dedicated feedback_test database only';
  end if;
  if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated; end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then create role service_role bypassrls; end if;
end;
$$;
create schema extensions;
create schema vault;
create schema net;
create table vault.decrypted_secrets (name text primary key, decrypted_secret text not null);
insert into vault.decrypted_secrets values
  ('feedback_rate_hmac', repeat('01', 32)),
  ('feedback_event_hmac', repeat('02', 32)),
  ('feedback_edge_url', 'https://fixture.supabase.co/functions/v1/feishu-feedback-notify');
create table net.test_queue (id bigint generated always as identity, url text, body jsonb, headers jsonb);
create function net.http_post(url text, body jsonb, headers jsonb, timeout_milliseconds integer)
returns bigint language sql as $$
  insert into net.test_queue (url, body, headers) values ($1, $2, $3) returning id;
$$;
