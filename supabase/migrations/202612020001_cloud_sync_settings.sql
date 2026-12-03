begin;

create table if not exists cloud_sync_private.setting_items (
  vault_id text not null references cloud_sync_private.vaults (vault_id) on delete cascade,
  entry_id text not null check (entry_id collate "C" ~ '^(pins(-([1-9]|[12][0-9]|3[0-8]))?|c-[0-9a-f]{40})$'),
  version integer not null check (version > 0),
  seq bigint generated always as identity (cache 1),
  deleted boolean not null check (not deleted),
  envelope jsonb not null,
  updated_at timestamptz not null default clock_timestamp(),
  primary key (vault_id, entry_id)
);
create unique index if not exists setting_items_vault_seq_idx
  on cloud_sync_private.setting_items (vault_id, seq);

alter table cloud_sync_private.setting_items enable row level security;

create or replace function public.cloud_sync_settings_pull(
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
    from cloud_sync_private.setting_items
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

create or replace function public.cloud_sync_settings_push(p_vault_id text, p_ops jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  ctx record;
  raw_op jsonb;
  enc jsonb;
  entry_ids text[] := '{}';
  entry text;
  expected text;
  item record;
  previous cloud_sync_private.setting_items%rowtype;
  version_now integer;
  seq_now bigint;
  existing_count integer;
  new_count integer;
  pin_count integer := 0;
  pin_version integer;
  group_writable boolean;
  group_replay boolean;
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
       or entry collate "C" !~ '^(pins(-([1-9]|[12][0-9]|3[0-8]))?|c-[0-9a-f]{40})$'
       or entry = any(entry_ids)
       or jsonb_typeof(raw_op->'expected_version') is distinct from 'number'
       or expected collate "C" !~ '^(0|[1-9][0-9]{0,9})$'
       or raw_op->'deleted' is distinct from 'false'::jsonb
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
    if starts_with(entry, 'pins') then
      if pin_version is not null and pin_version <> expected::integer then
        return cloud_sync_private.reject_request(422, 'cloud_sync_invalid_request');
      end if;
      pin_version := expected::integer;
      pin_count := pin_count + 1;
    end if;
    entry_ids := array_append(entry_ids, entry);
  end loop;

  if pin_count > 0 then
    -- IDs are already distinct and canonical, so 39 pin IDs cover every slot.
    if pin_count <> 39 or cardinality(entry_ids) <> 39 then
      return cloud_sync_private.reject_request(422, 'cloud_sync_invalid_request');
    end if;

    -- request_context holds the vault lock through commit. Check the whole
    -- revision before using the shared per-row write/replay path below.
    select bool_and(coalesce(m.version, 0) = pin_version),
           bool_and(coalesce(m.version = pin_version + 1 and m.envelope = op.envelope, false))
      into group_writable, group_replay
      from jsonb_to_recordset(p_ops) as op(entry_id text, envelope jsonb)
      left join cloud_sync_private.setting_items m on m.vault_id = p_vault_id and m.entry_id = op.entry_id;
    if not group_writable and not group_replay then
      select jsonb_agg(jsonb_build_object('entry_id', op.entry_id, 'current',
        case when m.version is not null then jsonb_build_object(
          'entry_id', m.entry_id, 'version', m.version, 'seq', m.seq,
          'deleted', m.deleted, 'envelope', m.envelope
        ) end) order by op.position)
        into conflicts from unnest(entry_ids) with ordinality as op(entry_id, position)
        left join cloud_sync_private.setting_items m on m.vault_id = p_vault_id and m.entry_id = op.entry_id;
      perform set_config('response.status', '409', true);
      return jsonb_build_object('applied', applied, 'conflicts', conflicts);
    end if;
    new_count := case when group_writable and pin_version = 0 then 39 else 0 end;
  else
    -- Even an encrypted empty override retains its course slot.
    select count(*) into existing_count from cloud_sync_private.setting_items
      where vault_id = p_vault_id and starts_with(entry_id, 'c-');
    select count(*) into new_count
      from jsonb_to_recordset(p_ops) as op(entry_id text, expected_version integer)
      where op.expected_version = 0 and not exists (
        select from cloud_sync_private.setting_items m where m.vault_id = p_vault_id and m.entry_id = op.entry_id
      );
    if existing_count + new_count > 2000 then
      return cloud_sync_private.reject_request(422, 'cloud_sync_vault_capacity');
    end if;
  end if;
  if not ctx.vault_exists and new_count > 0 then
    insert into cloud_sync_private.vaults (vault_id, auth_hash) values (p_vault_id, ctx.proof_hash);
  end if;

  for item in
    select * from jsonb_to_recordset(p_ops)
      as op(entry_id text, expected_version integer, deleted boolean, envelope jsonb)
  loop
    select * into previous from cloud_sync_private.setting_items m
      where m.vault_id = p_vault_id and m.entry_id = item.entry_id;
    if previous.version = item.expected_version::bigint + 1
       and previous.deleted = item.deleted and previous.envelope = item.envelope then
      version_now := previous.version;
      seq_now := previous.seq;
    elsif coalesce(previous.version, 0) <> item.expected_version then
      current_item := case when previous.version is not null then jsonb_build_object(
        'entry_id', previous.entry_id, 'version', previous.version, 'seq', previous.seq,
        'deleted', previous.deleted, 'envelope', previous.envelope
      ) end;
      conflicts := conflicts || jsonb_build_array(jsonb_build_object('entry_id', item.entry_id, 'current', current_item));
      continue;
    else
      insert into cloud_sync_private.setting_items as m (vault_id, entry_id, version, deleted, envelope)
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

revoke all on table cloud_sync_private.setting_items from public, anon, authenticated, service_role;
revoke all on sequence cloud_sync_private.setting_items_seq_seq from public, anon, authenticated, service_role;
revoke all on function public.cloud_sync_settings_pull(text, bigint, integer)
  from public, anon, authenticated, service_role;
revoke all on function public.cloud_sync_settings_push(text, jsonb)
  from public, anon, authenticated, service_role;
grant execute on function public.cloud_sync_settings_pull(text, bigint, integer) to anon;
grant execute on function public.cloud_sync_settings_push(text, jsonb) to anon;

notify pgrst, 'reload schema';
commit;
