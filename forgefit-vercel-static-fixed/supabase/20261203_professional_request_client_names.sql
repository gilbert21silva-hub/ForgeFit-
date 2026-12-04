begin;

create or replace function public.get_professional_request_client_names(client_ids uuid[])
returns table(id uuid, display_name text)
language sql
stable
security definer
set search_path = ''
as $$
  select p.id, p.display_name
  from public.profiles p
  where p.id = any(client_ids)
    and (
      exists (
        select 1
        from public.message_connections c
        where c.connection_type = 'professional_client'
          and c.professional_id = (select auth.uid())
          and c.client_id = p.id
          and c.status in ('service_requested', 'terms_sent', 'active')
      )
      or exists (
        select 1
        from public.session_requests s
        where s.professional_id = (select auth.uid())
          and s.client_id = p.id
          and s.status in ('pending', 'reschedule_proposed', 'client_confirmation_pending', 'approved')
      )
    );
$$;

revoke all on function public.get_professional_request_client_names(uuid[]) from public, anon;
grant execute on function public.get_professional_request_client_names(uuid[]) to authenticated;

notify pgrst, 'reload schema';
commit;
