begin;

create schema if not exists cloud_sync_private;
revoke all on schema cloud_sync_private from public, anon, authenticated, service_role;

create table if not exists cloud_sync_private.vaults (
  vault_id text primary key check (vault_id collate "C" ~ '^[0-9a-f]{64}$'),
  auth_hash bytea not null check (octet_length(auth_hash) = 32),
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp()
);
create table if not exists cloud_sync_private.manual_items (
  vault_id text not null references cloud_sync_private.vaults (vault_id) on delete cascade,
  entry_id text not null,
  version integer not null check (version > 0),
  seq bigint generated always as identity (cache 1),
  deleted boolean not null,
  envelope jsonb not null,
  updated_at timestamptz not null default clock_timestamp(),
  primary key (vault_id, entry_id)
);
create unique index if not exists manual_items_vault_seq_idx
  on cloud_sync_private.manual_items (vault_id, seq);

create table if not exists cloud_sync_private.rate_secret (
  singleton boolean primary key default true check (singleton),
  secret bytea not null default decode(replace(gen_random_uuid()::text, '-', ''), 'hex')
);
insert into cloud_sync_private.rate_secret default values on conflict do nothing;
create table if not exists cloud_sync_private.rate_events (
  requested_at timestamptz not null,
  source_bucket bytea not null,
  vault_id text
);
create index if not exists cloud_sync_rate_time_idx on cloud_sync_private.rate_events (requested_at);
create index if not exists cloud_sync_rate_ip_idx on cloud_sync_private.rate_events (source_bucket, requested_at);
create index if not exists cloud_sync_rate_vault_idx on cloud_sync_private.rate_events (vault_id, requested_at);

alter table cloud_sync_private.vaults enable row level security;
alter table cloud_sync_private.manual_items enable row level security;
alter table cloud_sync_private.rate_secret enable row level security;
alter table cloud_sync_private.rate_events enable row level security;

create or replace function cloud_sync_private.reject_request(http_status integer, error_code text)
returns jsonb language plpgsql volatile set search_path = '' as $$
begin
  -- PostgREST commits a normal RPC result even when its HTTP status is non-2xx.
  perform set_config('response.status', http_status::text, true);
  return jsonb_build_object('error', error_code);
end;
$$;

create or replace function cloud_sync_private.request_context(
  p_vault_id text, out proof_hash bytea, out vault_exists boolean, out error jsonb
)
language plpgsql volatile set search_path = '' as $$
declare
  headers jsonb := coalesce(nullif(current_setting('request.headers', true), ''), '{}')::jsonb;
  proof text := headers->>'x-sync-auth';
  ip_header text := headers->>'cf-connecting-ip';
  source_ip inet;
  source_key bytea;
  valid_vault boolean := coalesce(p_vault_id collate "C" ~ '^[0-9a-f]{64}$', false);
  request_time timestamptz;
  cutoff timestamptz;
  vault_limited boolean := false;
  stored_hash bytea;
  difference integer := 0;
begin
  -- Trust the same edge-supplied client IP as feedback. Never trust X-Forwarded-For.
  if current_setting('transaction_isolation') <> 'read committed'
     or ip_header is null or ip_header collate "C" !~ '^[0-9A-Fa-f:.]{1,45}$' then
    error := cloud_sync_private.reject_request(503, 'cloud_sync_unavailable');
    return;
  end if;
  begin
    source_ip := ip_header::inet;
  exception when invalid_text_representation then
    error := cloud_sync_private.reject_request(503, 'cloud_sync_unavailable');
    return;
  end;

  select sha256(secret || convert_to(
    network(set_masklen(source_ip, case family(source_ip) when 4 then 32 else 64 end))::text, 'UTF8'
  )) into strict source_key from cloud_sync_private.rate_secret;
  perform pg_advisory_xact_lock(73015, hashtext(encode(source_key, 'hex')));
  if valid_vault then
    -- This lock covers registration, validation, seq allocation and commit. CACHE 1
    -- ensures another session cannot later allocate a lower seq for this vault.
    perform pg_advisory_xact_lock(73016, hashtext(p_vault_id));
  end if;

  request_time := clock_timestamp();
  cutoff := request_time - interval '1 minute';
  delete from cloud_sync_private.rate_events where requested_at <= cutoff;
  if (select count(*) from cloud_sync_private.rate_events
      where source_bucket = source_key and requested_at > cutoff) >= 120 then
    perform set_config('response.headers', '[{"Retry-After":"60"}]', true);
    error := cloud_sync_private.reject_request(429, 'cloud_sync_rate_limited');
    return;
  end if;
  if valid_vault then
    select count(*) >= 60 into vault_limited from cloud_sync_private.rate_events
      where vault_id = p_vault_id and requested_at > cutoff;
  end if;

  -- A vault-level rejection still consumes the source budget. An exhausted
  -- bucket stays bounded and resumes as earlier attempts expire.
  insert into cloud_sync_private.rate_events values (
    request_time, source_key, case when valid_vault and not vault_limited then p_vault_id end
  );
  if vault_limited then
    perform set_config('response.headers', '[{"Retry-After":"60"}]', true);
    error := cloud_sync_private.reject_request(429, 'cloud_sync_rate_limited');
    return;
  end if;
  if not valid_vault then
    error := cloud_sync_private.reject_request(422, 'cloud_sync_invalid_request');
    return;
  end if;
  if proof is null or proof collate "C" !~ '^[0-9a-f]{64}$' then
    error := cloud_sync_private.reject_request(401, 'cloud_sync_unauthorized');
    return;
  end if;

  proof_hash := sha256(decode(proof, 'hex'));
  select v.auth_hash into stored_hash from cloud_sync_private.vaults v where v.vault_id = p_vault_id;
  vault_exists := found;
  if vault_exists then
    -- Compare all 32 bytes so the first mismatching byte doesn't change the loop.
    for offset_index in 0..31 loop
      difference := difference | (get_byte(stored_hash, offset_index) # get_byte(proof_hash, offset_index));
    end loop;
    if difference <> 0 then
      error := cloud_sync_private.reject_request(401, 'cloud_sync_unauthorized');
    end if;
  end if;
end;
$$;

create or replace function public.cloud_sync_pull(
  p_vault_id text, p_since_seq bigint default 0, p_limit integer default 100
)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  ctx record;
  page jsonb;
  next_seq bigint;
  more boolean;
begin
  select * into ctx from cloud_sync_private.request_context(p_vault_id);
  if ctx.error is not null then return ctx.error; end if;
  if p_since_seq is null or p_since_seq < 0 or p_limit is null or p_limit not between 1 and 100 then
    return cloud_sync_private.reject_request(422, 'cloud_sync_invalid_request');
  end if;

  -- One snapshot for the page and lookahead. A missing vault naturally has zero rows.
  with candidates as (
    select entry_id, version, seq, deleted, envelope
    from cloud_sync_private.manual_items
    where vault_id = p_vault_id and seq > p_since_seq
    order by seq limit p_limit + 1
  ), page_items as (
    select * from candidates order by seq limit p_limit
  )
  select coalesce(jsonb_agg(to_jsonb(page_items) order by seq), '[]'::jsonb),
         coalesce(max(seq), p_since_seq), (select count(*) > p_limit from candidates)
    into page, next_seq, more from page_items;
  return jsonb_build_object('items', page, 'next_since_seq', next_seq, 'has_more', more);
end;
$$;

create or replace function public.cloud_sync_push(p_vault_id text, p_ops jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  ctx record;
  raw_op jsonb;
  enc jsonb;
  entry_ids text[] := '{}';
  entry text;
  expected text;
  item record;
  previous cloud_sync_private.manual_items%rowtype;
  version_now integer;
  seq_now bigint;
  existing_count integer;
  new_count integer;
  applied jsonb := '[]';
  conflicts jsonb := '[]';
  current_item jsonb;
begin
  select * into ctx from cloud_sync_private.request_context(p_vault_id);
  if ctx.error is not null then return ctx.error; end if;
  if jsonb_typeof(p_ops) is distinct from 'array' then
    return cloud_sync_private.reject_request(422, 'cloud_sync_invalid_request');
  end if;
  if jsonb_array_length(p_ops) not between 1 and 50 then
    return cloud_sync_private.reject_request(422, 'cloud_sync_invalid_request');
  end if;

  -- Validate the complete batch before touching any vault or item.
  for raw_op in select value from jsonb_array_elements(p_ops) loop
    if jsonb_typeof(raw_op) is distinct from 'object' then
      return cloud_sync_private.reject_request(422, 'cloud_sync_invalid_request');
    end if;
    entry := raw_op->>'entry_id';
    expected := raw_op->>'expected_version';
    enc := raw_op->'envelope';
    if raw_op - array['entry_id', 'expected_version', 'deleted', 'envelope'] <> '{}'::jsonb
       or jsonb_typeof(raw_op->'entry_id') is distinct from 'string'
       or char_length(entry) not between 1 and 100
       or entry collate "C" !~ '[^[:space:]]'
       or entry = any(entry_ids)
       or jsonb_typeof(raw_op->'expected_version') is distinct from 'number'
       or expected collate "C" !~ '^(0|[1-9][0-9]{0,9})$'
       or jsonb_typeof(raw_op->'deleted') is distinct from 'boolean'
       or jsonb_typeof(enc) is distinct from 'object' then
      return cloud_sync_private.reject_request(422, 'cloud_sync_invalid_request');
    end if;
    if expected::bigint > 2147483646
       or enc - array['v', 'alg', 'n', 'c', 't'] <> '{}'::jsonb
       or enc->'v' is distinct from '1'::jsonb or enc->>'v' is distinct from '1'
       or enc->>'alg' is distinct from 'AES-256-GCM'
       or jsonb_typeof(enc->'n') is distinct from 'string'
       or jsonb_typeof(enc->'c') is distinct from 'string'
       or jsonb_typeof(enc->'t') is distinct from 'string' then
      return cloud_sync_private.reject_request(422, 'cloud_sync_invalid_request');
    end if;
    -- Compact JSON bytes: the fixed envelope keys and validated ASCII base64 values.
    if octet_length('{"v":1,"alg":"AES-256-GCM","n":"","c":"","t":""}')
       + octet_length(enc->>'n') + octet_length(enc->>'c') + octet_length(enc->>'t') > 32768 then
      return cloud_sync_private.reject_request(413, 'cloud_sync_envelope_too_large');
    end if;
    if (enc->>'n') collate "C" !~ '^[A-Za-z0-9+/]{16}$'
       or (enc->>'t') collate "C" !~ '^[A-Za-z0-9+/]{22}==$'
       or length(enc->>'c') % 4 <> 0
       or (enc->>'c') collate "C" !~ '^[A-Za-z0-9+/]+={0,2}$' then
      return cloud_sync_private.reject_request(422, 'cloud_sync_invalid_request');
    end if;
    entry_ids := array_append(entry_ids, entry);
  end loop;

  select count(*) into existing_count from cloud_sync_private.manual_items where vault_id = p_vault_id;
  select count(*) into new_count from jsonb_to_recordset(p_ops) as op(entry_id text, expected_version integer)
    where op.expected_version = 0 and not exists (
      select from cloud_sync_private.manual_items m where m.vault_id = p_vault_id and m.entry_id = op.entry_id
    );
  if existing_count + new_count > 1000 then
    return cloud_sync_private.reject_request(422, 'cloud_sync_vault_capacity');
  end if;
  if not ctx.vault_exists and new_count > 0 then
    insert into cloud_sync_private.vaults (vault_id, auth_hash) values (p_vault_id, ctx.proof_hash);
  end if;

  for item in
    select * from jsonb_to_recordset(p_ops)
      as op(entry_id text, expected_version integer, deleted boolean, envelope jsonb)
  loop
    select * into previous from cloud_sync_private.manual_items m
      where m.vault_id = p_vault_id and m.entry_id = item.entry_id;
    if previous.version = item.expected_version::bigint + 1
       and previous.deleted = item.deleted and previous.envelope = item.envelope then
      version_now := previous.version;
      seq_now := previous.seq;
    elsif coalesce(previous.version, 0) <> item.expected_version or (previous.deleted and not item.deleted) then
      current_item := case when previous.version is not null then jsonb_build_object(
        'entry_id', previous.entry_id, 'version', previous.version, 'seq', previous.seq,
        'deleted', previous.deleted, 'envelope', previous.envelope
      ) end;
      conflicts := conflicts || jsonb_build_array(jsonb_build_object('entry_id', item.entry_id, 'current', current_item));
      continue;
    else
      insert into cloud_sync_private.manual_items as m (vault_id, entry_id, version, deleted, envelope)
        values (p_vault_id, item.entry_id, item.expected_version + 1, item.deleted, item.envelope)
        on conflict (vault_id, entry_id) do update set version = excluded.version, seq = default,
          deleted = excluded.deleted, envelope = excluded.envelope, updated_at = clock_timestamp()
        returning m.version, m.seq into version_now, seq_now;
      update cloud_sync_private.vaults set updated_at = clock_timestamp() where vault_id = p_vault_id;
    end if;
    applied := applied || jsonb_build_array(jsonb_build_object(
      'entry_id', item.entry_id, 'version', version_now, 'seq', seq_now
    ));
  end loop;

  if conflicts <> '[]'::jsonb then
    perform set_config('response.status', '409', true);
  end if;
  return jsonb_build_object('applied', applied, 'conflicts', conflicts);
end;
$$;

revoke all on all tables in schema cloud_sync_private
  from public, anon, authenticated, service_role;
revoke all on all sequences in schema cloud_sync_private
  from public, anon, authenticated, service_role;
revoke all on all functions in schema cloud_sync_private
  from public, anon, authenticated, service_role;
revoke all on function public.cloud_sync_pull(text, bigint, integer)
  from public, anon, authenticated, service_role;
revoke all on function public.cloud_sync_push(text, jsonb)
  from public, anon, authenticated, service_role;
grant execute on function public.cloud_sync_pull(text, bigint, integer) to anon;
grant execute on function public.cloud_sync_push(text, jsonb) to anon;

notify pgrst, 'reload schema';
commit;
