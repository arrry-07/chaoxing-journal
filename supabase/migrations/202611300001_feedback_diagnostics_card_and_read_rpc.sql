begin;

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
  ) || case
    -- Earlier builds promised that Feishu would receive only the diagnostic length.
    when r.build_code >= 151 then jsonb_build_object('diagnostics', r.diagnostics)
    else '{}'::jsonb
  end;
end;
$$;

create function public.feedback_read_reports(
  p_report_id text default null, p_status text default null, p_limit integer default 10
)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if p_report_id is not null and p_report_id !~ '^RPT-[0-9]{6}-[A-HJ-NP-Z2-9]{8}$' then
    raise sqlstate 'PT422' using message = 'feedback_invalid_report_id';
  end if;
  if p_status is not null and p_status not in ('new','triaged','planned','resolved','ignored') then
    raise sqlstate 'PT422' using message = 'feedback_invalid_status';
  end if;
  if p_limit is null or p_limit not between 1 and 50 then
    raise sqlstate 'PT422' using message = 'feedback_invalid_limit';
  end if;

  return (
    select coalesce(jsonb_agg(to_jsonb(r) order by r.created_at desc, r.report_id desc), '[]'::jsonb)
    from (
      select report_id, category, status, fb_ref, maintainer_note, problem, steps,
        app_version, build_code, platform, os_version, channel, diagnostics,
        char_length(diagnostics) as diagnostics_length, notification_state, created_at, updated_at
      from public.feedback_reports
      where (p_report_id is null or report_id = p_report_id)
        and (p_status is null or status = p_status)
      order by created_at desc, report_id desc
      limit p_limit
    ) r
  );
end;
$$;

revoke all on function public.feedback_read_reports(text, text, integer)
  from public, anon, authenticated, service_role;
grant execute on function public.feedback_read_reports(text, text, integer) to service_role;

commit;
