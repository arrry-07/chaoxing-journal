begin;
create extension if not exists pgcrypto with schema extensions;
create schema feedback_private;
revoke all on schema feedback_private from public, anon, authenticated, service_role;

create table feedback_private.ingress (
  singleton boolean primary key default true check (singleton),
  enabled boolean not null default false
);
insert into feedback_private.ingress default values;
create table feedback_private.accepted (
  accepted_at timestamptz not null,
  bucket bytea not null
);
create index on feedback_private.accepted (accepted_at);

create table public.feedback_reports (
  report_id text primary key
    check (report_id ~ '^RPT-[0-9]{6}-[A-HJ-NP-Z2-9]{8}$'),
  category text not null check (category in ('bug','sync','reminder','feature','other')),
  problem text not null check (char_length(problem) between 1 and 2000),
  steps text not null default '' check (char_length(steps) <= 2000),
  contact text not null default '' check (char_length(contact) <= 120),
  app_version text not null check (
    char_length(app_version) between 1 and 32 and
    app_version ~ '^[0-9]+\.[0-9]+\.[0-9]+$'
  ),
  build_code integer not null check (build_code between 1 and 999999),
  platform text not null check (platform in ('android','ios','windows','macos','linux','unknown')),
  os_version text not null check (char_length(os_version) between 1 and 160),
  channel text not null default 'in_app' check (channel = 'in_app'),
  submission_key_hash bytea not null unique check (octet_length(submission_key_hash) = 32),
  status text not null default 'new'
    check (status in ('new','triaged','planned','resolved','ignored')),
  fb_ref text check (fb_ref ~ '^FB-[0-9]{3,9}$'),
  maintainer_note text not null default '' check (char_length(maintainer_note) <= 2000),
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp(),
  notification_state text not null default 'pending'
    check (notification_state in ('pending','sending','sent','failed','unknown')),
  notification_updated_at timestamptz not null default clock_timestamp()
);
create index on public.feedback_reports (status, created_at desc);

create function feedback_private.has_sensitive_text(raw_text text)
returns boolean language sql immutable set search_path = '' as $$
  select raw_text collate "C" ~* '(JSESSIONID|vc3|_d|UID|FID|password|passwd|Authorization|Cookie|密码|学号|账号)[ \t\n]*[:=：][ \t\n]*[^ \t\n]'
      or raw_text collate "C" ~* '(^|[^a-z0-9_])Bearer[ \t\n]+[A-Za-z0-9._~+/-]{12,}=*'
      or raw_text collate "C" ~* '(^|[^a-z0-9./@-])(?:https?://)?([a-z0-9-]+\.)*(chaoxing\.com|xueyinonline\.com)(:[0-9]{1,5})?(/[^ \t\n]*)?[?&](enc|token|sign|_d|vc3)='
      or translate(raw_text, E'\t\n', '') collate "C" ~ '[[:cntrl:]]'
      or raw_text ~ U&'[\0080-\009F]';
$$;

create function feedback_private.guard_insert()
returns trigger language plpgsql volatile security definer set search_path = '' as $$
declare
  headers jsonb := coalesce(nullif(current_setting('request.headers', true), ''), '{}')::jsonb;
  key_hex text := headers->>'x-feedback-submission-key';
  ip_header text := headers->>'cf-connecting-ip';
  source_ip inet;
  source_bucket bytea;
  salt text;
  old_report record;
  accepted_time timestamptz;
  total_min bigint; total_hour bigint; source_min bigint; source_hour bigint;
begin
  if key_hex is null or key_hex !~ '^[0-9a-f]{64}$' then
    raise sqlstate 'PT422' using message = 'feedback_invalid_key';
  end if;
  if new.report_id is null or new.report_id !~ '^RPT-[0-9]{6}-[A-HJ-NP-Z2-9]{8}$'
     or new.category is null or new.category not in ('bug','sync','reminder','feature','other')
     or new.platform is null or new.platform not in ('android','ios','windows','macos','linux','unknown')
     or new.channel is distinct from 'in_app'
     or new.app_version is null or char_length(new.app_version) > 32
     or new.app_version !~ '^[0-9]+\.[0-9]+\.[0-9]+$'
     or new.build_code is null or new.build_code not between 1 and 999999
     or new.problem is null or char_length(new.problem) not between 1 and 2000
     or new.steps is null or char_length(new.steps) > 2000
     or new.contact is null or char_length(new.contact) > 120
     or new.os_version is null or char_length(new.os_version) not between 1 and 160
     or new.problem <> btrim(new.problem, E' \t\n')
     or new.steps <> btrim(new.steps, E' \t\n')
     or new.contact <> btrim(new.contact, E' \t\n')
     or new.os_version <> btrim(new.os_version, E' \t\n')
     or new.os_version ~ E'[\r\n\t]' then
    raise sqlstate 'PT422' using message = 'feedback_invalid_fields';
  end if;
  if feedback_private.has_sensitive_text(new.problem)
     or feedback_private.has_sensitive_text(new.steps)
     or feedback_private.has_sensitive_text(new.contact)
     or feedback_private.has_sensitive_text(new.os_version) then
    raise sqlstate 'PT422' using message = 'feedback_sensitive_content';
  end if;
  if current_setting('transaction_isolation') <> 'read committed'
     or ip_header is null or ip_header !~ '^[0-9A-Fa-f:.]+$' then
    raise sqlstate 'PT503' using message = 'feedback_unavailable';
  end if;
  begin
    source_ip := ip_header::inet;
  exception when invalid_text_representation then
    raise sqlstate 'PT503' using message = 'feedback_unavailable';
  end;

  perform pg_advisory_xact_lock(73017, 1);
  if (select enabled from feedback_private.ingress where singleton) is distinct from true then
    raise sqlstate 'PT503' using message = 'feedback_unavailable';
  end if;

  new.submission_key_hash := extensions.digest(decode(key_hex, 'hex'), 'sha256');
  select r.*, r.xmin as row_xid into old_report from public.feedback_reports r
    where r.submission_key_hash = new.submission_key_hash;
  if found then
    -- A preceding row in a bulk INSERT is visible here but can still roll back.
    if old_report.row_xid = pg_current_xact_id_if_assigned()::xid then
      raise sqlstate 'PT409' using message = 'feedback_submission_conflict';
    end if;
    if row(old_report.report_id, old_report.category, old_report.problem, old_report.steps,
           old_report.contact, old_report.app_version, old_report.build_code,
           old_report.platform, old_report.os_version, old_report.channel)
       is not distinct from
       row(new.report_id, new.category, new.problem, new.steps,
           new.contact, new.app_version, new.build_code,
           new.platform, new.os_version, new.channel) then
      raise sqlstate 'PT409' using message = 'feedback_already_received';
    end if;
    raise sqlstate 'PT409' using message = 'feedback_submission_conflict';
  end if;
  if exists (select 1 from public.feedback_reports where report_id = new.report_id) then
    raise sqlstate 'PT409' using message = 'feedback_report_id_conflict';
  end if;

  select decrypted_secret into salt from vault.decrypted_secrets where name = 'feedback_rate_hmac';
  if salt is null or salt !~ '^[0-9a-f]{64}$' then
    raise sqlstate 'PT503' using message = 'feedback_unavailable';
  end if;
  source_bucket := extensions.hmac(
    convert_to(network(set_masklen(source_ip, case family(source_ip) when 4 then 32 else 64 end))::text, 'UTF8'),
    decode(salt, 'hex'), 'sha256'
  );
  accepted_time := clock_timestamp();
  delete from feedback_private.accepted where accepted_at <= accepted_time - interval '1 hour';
  select count(*) filter (where a.accepted_at > accepted_time - interval '1 minute'),
         count(*),
         count(*) filter (where a.bucket = source_bucket and a.accepted_at > accepted_time - interval '1 minute'),
         count(*) filter (where a.bucket = source_bucket)
    into total_min, total_hour, source_min, source_hour
    from feedback_private.accepted a;
  if total_min >= 20 or total_hour >= 120 or source_min >= 3 or source_hour >= 12 then
    raise sqlstate 'PT429' using message = 'feedback_rate_limited';
  end if;

  new.created_at := accepted_time;
  new.updated_at := accepted_time;
  new.notification_updated_at := accepted_time;
  insert into feedback_private.accepted values (accepted_time, source_bucket);
  return new;
end;
$$;

create function feedback_private.touch_updated_at()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.updated_at := clock_timestamp();
  return new;
end;
$$;
revoke all on all functions in schema feedback_private from public, anon, authenticated, service_role;
create trigger feedback_guard before insert on public.feedback_reports
  for each row execute function feedback_private.guard_insert();
create trigger feedback_touch before update on public.feedback_reports
  for each row execute function feedback_private.touch_updated_at();

revoke all on table public.feedback_reports from public, anon, authenticated, service_role;
alter table public.feedback_reports enable row level security;
create policy feedback_anon_insert on public.feedback_reports for insert to anon
  with check (status = 'new' and fb_ref is null and maintainer_note = ''
              and notification_state = 'pending' and channel = 'in_app');
grant insert (report_id,category,problem,steps,contact,app_version,build_code,platform,os_version,channel)
  on public.feedback_reports to anon;

create function public.keepalive_ping()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('ok', true, 'service', 'chaoxing-journal-feedback',
    'server_time_utc', to_char(now() at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'));
$$;
revoke all on function public.keepalive_ping() from public, anon, authenticated, service_role;
grant execute on function public.keepalive_ping() to anon;

create function public.feedback_claim_notification(p_report_id text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  r public.feedback_reports%rowtype;
begin
  update public.feedback_reports
    set notification_state = 'sending', notification_updated_at = clock_timestamp()
    where report_id = p_report_id and notification_state = 'pending'
    returning * into r;
  if not found then return null; end if;
  return jsonb_build_object(
    'report_id', r.report_id, 'category', r.category, 'problem', r.problem,
    'steps', r.steps, 'contact', r.contact, 'app_version', r.app_version,
    'build_code', r.build_code, 'platform', r.platform, 'os_version', r.os_version,
    'channel', r.channel, 'created_at', r.created_at
  );
end;
$$;

create function public.feedback_finish_notification(p_report_id text, p_state text)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if p_state is null or p_state not in ('sent','failed','unknown') then
    raise sqlstate 'PT422' using message = 'feedback_invalid_notification_state';
  end if;
  update public.feedback_reports
    set notification_state = p_state, notification_updated_at = clock_timestamp()
    where report_id = p_report_id and notification_state = 'sending';
  return found;
end;
$$;
revoke all on function public.feedback_claim_notification(text),
  public.feedback_finish_notification(text, text) from public, anon, authenticated, service_role;
grant execute on function public.feedback_claim_notification(text),
  public.feedback_finish_notification(text, text) to service_role;

create function feedback_private.enqueue_notification()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  edge_url text;
  signing_key text;
  issued_at text := floor(extract(epoch from clock_timestamp()))::bigint::text;
  signature text;
begin
  select decrypted_secret into edge_url from vault.decrypted_secrets where name = 'feedback_edge_url';
  select decrypted_secret into signing_key from vault.decrypted_secrets where name = 'feedback_event_hmac';
  if edge_url is null or edge_url !~ '^https://[a-z0-9]+\.supabase\.co/functions/v1/feishu-feedback-notify$'
     or signing_key is null or signing_key !~ '^[0-9a-f]{64}$' then
    return new;
  end if;
  signature := encode(extensions.hmac(
    convert_to(new.report_id || '.' || issued_at, 'UTF8'),
    decode(signing_key, 'hex'), 'sha256'
  ), 'hex');
  perform net.http_post(
    url := edge_url,
    body := '{}'::jsonb,
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-feedback-report-id', new.report_id,
      'x-feedback-issued-at', issued_at,
      'x-feedback-webhook-signature', signature
    ),
    timeout_milliseconds := 15000
  );
  return new;
exception when others then
  -- 行仍保留 pending。后台用回执号跟进，可观察入队失败。
  raise warning 'feedback_notification_enqueue_failed';
  return new;
end;
$$;
revoke all on function feedback_private.enqueue_notification() from public, anon, authenticated, service_role;
create trigger notify_feishu_on_feedback_insert after insert on public.feedback_reports
  for each row execute function feedback_private.enqueue_notification();

commit;
