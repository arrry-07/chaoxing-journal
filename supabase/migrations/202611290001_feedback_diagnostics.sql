begin;

alter table public.feedback_reports
  add column diagnostics text not null default '' check (char_length(diagnostics) <= 4500);

grant insert (diagnostics) on public.feedback_reports to anon;

-- Diagnostic exports strip complete HTTP(S) URLs and mask contact details.
-- Keep the ordinary feedback rules for the user's free text and contact.
create function feedback_private.has_sensitive_diagnostics(raw_text text)
returns boolean language sql immutable set search_path = '' as $$
  select feedback_private.has_sensitive_text(raw_text)
      or raw_text collate "C" ~ $re$[A-Za-z0-9.!#$%&*+/=?^_{}|~-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$re$
      or raw_text collate "C" ~ $re$(?<![0-9])1[3-9][0-9]{9}(?![0-9])$re$
      or raw_text collate "C" ~* $re$(JSESSIONID|vc3|_d|UID|FID|password|passwd|authorization|cookie|bearer|access[_-]?token|refresh[_-]?token|token|api[_-]?key|session([_-]?id)?|secret|student[_-]?id|account|credential|密码|学号|账号|凭据|口令)["']?[ \t\n]*[:=：][ \t\n]*[^ \t\n,;}\]]$re$
      or raw_text collate "C" ~* $re$(^|[^a-z0-9_])Bearer[ \t\n]+[A-Za-z0-9._~+/-]+$re$
      or raw_text collate "C" ~* $re$https?://[^[:space:]<>"'\\]+$re$
      or raw_text collate "C" ~* $re$[?&#]([^[:space:]<>"'\\=&#?]*%[0-9a-f]{2}[^[:space:]<>"'\\=&#?]*|enc|sign(ature)?|sig|token|access[_-]?token|refresh[_-]?token|api[_-]?key|session([_-]?id)?|secret|credential|authorization|bearer|cookie|password|passwd|jsessionid|_d|vc3|uid|fid|x-amz-[a-z0-9-]+|x-goog-[a-z0-9-]+)=$re$
      or raw_text ~ U&'[\200B\200E\200F\202A-\202E\2060-\206F\FEFF]';
$$;

revoke all on function feedback_private.has_sensitive_diagnostics(text)
  from public, anon, authenticated, service_role;

create or replace function feedback_private.guard_insert()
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
     or new.diagnostics is null or char_length(new.diagnostics) > 4500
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
     or feedback_private.has_sensitive_text(new.os_version)
     or feedback_private.has_sensitive_diagnostics(new.diagnostics) then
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
           old_report.platform, old_report.os_version, old_report.channel, old_report.diagnostics)
       is not distinct from
       row(new.report_id, new.category, new.problem, new.steps,
           new.contact, new.app_version, new.build_code,
           new.platform, new.os_version, new.channel, new.diagnostics) then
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

create or replace function public.feedback_claim_notification(p_report_id text)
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
    'channel', r.channel, 'created_at', r.created_at,
    'diagnostics_length', char_length(r.diagnostics)
  );
end;
$$;

commit;
