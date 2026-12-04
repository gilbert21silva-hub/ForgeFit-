begin;

create or replace function public.get_active_service_client_names(client_ids uuid[])
returns table(id uuid, display_name text)
language sql
stable
security definer
set search_path = ''
as $$
  select p.id, p.display_name
  from public.profiles p
  where p.id = any(client_ids)
    and exists (
      select 1
      from public.message_connections connection
      where connection.connection_type = 'professional_client'
        and connection.professional_id = (select auth.uid())
        and connection.client_id = p.id
        and connection.status = 'active'
    );
$$;

revoke all on function public.get_active_service_client_names(uuid[]) from public, anon;
grant execute on function public.get_active_service_client_names(uuid[]) to authenticated;

notify pgrst, 'reload schema';
commit;
