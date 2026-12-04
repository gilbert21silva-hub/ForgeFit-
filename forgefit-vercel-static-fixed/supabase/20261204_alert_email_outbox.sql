begin;

create table public.alert_email_outbox (
  id uuid primary key default gen_random_uuid(),
  recipient uuid not null references auth.users(id) on delete cascade,
  audience text not null check (audience in ('client', 'professional')),
  tab text not null check (tab in ('messages', 'sessions', 'schedule', 'programs', 'billing', 'clients')),
  created_at timestamptz not null default now(),
  available_at timestamptz not null default now(),
  lease uuid,
  attempts integer not null default 0,
  sent_at timestamptz
);

alter table public.alert_email_outbox enable row level security;
revoke all on public.alert_email_outbox from public, anon, authenticated;
create index alert_email_outbox_ready on public.alert_email_outbox (available_at, id)
  where sent_at is null and attempts < 5;

-- Triggers queue events in the same transaction as the alert-producing write.
create function public.queue_alert_email()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  row_data jsonb := to_jsonb(new);
  previous jsonb;
  recipient_id uuid;
  audience_name text := 'client';
  tab_name text;
  connection public.message_connections%rowtype;
  status_name text := row_data->>'status';
begin
  if tg_op = 'UPDATE' then
    previous := to_jsonb(old);
    if row_data = previous then return new; end if;
  end if;

  case tg_table_name
    when 'message_connections' then
      tab_name := 'messages';
      if status_name is not distinct from (previous->>'status') then return new; end if;
      if row_data->>'connection_type' = 'professional_client' then
        case status_name
          when 'service_requested' then
            recipient_id := new.professional_id;
            audience_name := 'professional';
          when 'terms_sent' then recipient_id := new.client_id;
          when 'ended' then recipient_id := new.client_id;
          else return new;
        end case;
      elsif status_name = 'pending' then
        recipient_id := new.other_client_id;
      end if;

    when 'direct_messages' then
      tab_name := 'messages';
      select * into connection from public.message_connections
      where id = new.connection_id and status = 'active';
      if not found then return new; end if;
      if connection.connection_type = 'professional_client' then
        if new.sender_id = connection.client_id then
          recipient_id := connection.professional_id;
          audience_name := 'professional';
        else
          recipient_id := connection.client_id;
        end if;
      elsif new.sender_id = connection.client_id then
        recipient_id := connection.other_client_id;
      else
        recipient_id := connection.client_id;
      end if;

    when 'session_requests' then
      if tg_op = 'UPDATE'
        and status_name is not distinct from (previous->>'status')
        and row_data->>'requested_start_at' is not distinct from previous->>'requested_start_at'
      then return new; end if;
      case status_name
        when 'pending' then
          recipient_id := new.professional_id;
          audience_name := 'professional';
          tab_name := 'schedule';
        when 'client_confirmation_pending' then
          recipient_id := new.client_id;
          tab_name := 'sessions';
        when 'reschedule_proposed' then
          recipient_id := new.client_id;
          tab_name := 'sessions';
        when 'approved' then
          if new.requested_start_at <= now() then return new; end if;
          if (select auth.uid()) = new.client_id then
            recipient_id := new.professional_id;
            audience_name := 'professional';
            tab_name := 'schedule';
          else
            recipient_id := new.client_id;
            tab_name := 'sessions';
          end if;
        else return new;
      end case;

    when 'program_assignments' then
      if status_name is distinct from 'active' or status_name is not distinct from (previous->>'status') then
        return new;
      end if;
      recipient_id := new.client_id;
      tab_name := 'programs';

    when 'professional_client_attachments' then
      recipient_id := new.client_id;
      tab_name := 'programs';

    when 'client_progress_shares' then
      if new.revoked_at is not null then return new; end if;
      recipient_id := new.professional_id;
      audience_name := 'professional';
      tab_name := 'clients';

    when 'professional_client_billing', 'professional_client_payments' then
      recipient_id := new.client_id;
      tab_name := 'billing';

    else return new;
  end case;

  if recipient_id is not null and recipient_id is distinct from (select auth.uid()) then
    insert into public.alert_email_outbox (recipient, audience, tab)
    values (recipient_id, audience_name, tab_name);
  end if;
  return new;
end;
$$;

revoke all on function public.queue_alert_email() from public, anon, authenticated;

create trigger alert_email_connections after insert or update on public.message_connections
  for each row execute function public.queue_alert_email();
create trigger alert_email_messages after insert on public.direct_messages
  for each row execute function public.queue_alert_email();
create trigger alert_email_sessions after insert or update on public.session_requests
  for each row execute function public.queue_alert_email();
create trigger alert_email_programs after insert or update on public.program_assignments
  for each row execute function public.queue_alert_email();
create trigger alert_email_attachments after insert on public.professional_client_attachments
  for each row execute function public.queue_alert_email();
create trigger alert_email_progress after insert or update on public.client_progress_shares
  for each row execute function public.queue_alert_email();
create trigger alert_email_billing after insert or update on public.professional_client_billing
  for each row execute function public.queue_alert_email();
create trigger alert_email_payments after insert on public.professional_client_payments
  for each row execute function public.queue_alert_email();

create function public.claim_alert_emails()
returns table (id uuid, lease uuid, email text, audience text, tab text)
language sql security definer set search_path = ''
as $$
  with ready as (
    select o.id, u.email::text as email
    from public.alert_email_outbox o
    join auth.users u on u.id = o.recipient
    where o.sent_at is null and o.attempts < 5
      and o.available_at <= now() and o.created_at > now() - interval '23 hours'
      and u.email_confirmed_at is not null and nullif(u.email, '') is not null
    order by o.available_at, o.id
    limit 10
    for update of o skip locked
  )
  update public.alert_email_outbox o
  set lease = gen_random_uuid(), attempts = o.attempts + 1, available_at = now() + interval '5 minutes'
  from ready
  where ready.id = o.id
  returning o.id, o.lease, ready.email, o.audience, o.tab;
$$;

create function public.complete_alert_email(job_id uuid, job_lease uuid, accepted boolean)
returns void language sql security definer set search_path = ''
as $$
  update public.alert_email_outbox
  set sent_at = case when accepted then now() else null end, lease = null
  where id = job_id and lease = job_lease;
$$;

revoke all on function public.claim_alert_emails() from public, anon, authenticated;
revoke all on function public.complete_alert_email(uuid, uuid, boolean) from public, anon, authenticated;
grant execute on function public.claim_alert_emails() to service_role;
grant execute on function public.complete_alert_email(uuid, uuid, boolean) to service_role;

notify pgrst, 'reload schema';
commit;
