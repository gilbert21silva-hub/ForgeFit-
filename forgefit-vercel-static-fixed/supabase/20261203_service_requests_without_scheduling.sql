-- Allow service requests before appointment booking while keeping the existing terms workflow.
do $migration$
declare
  definition text := pg_get_functiondef('public.prepare_message_connection()'::regprocedure);
begin
  if strpos(definition, $old$if not exists(select 1 from public.session_requests s where s.professional_id=new.professional_id and s.client_id=new.client_id and s.status='approved') then raise exception 'Request services after an approved session relationship.'; end if;$old$) = 0
    or strpos(definition, $old$professional_role<>'professional' or client_role<>'client' or auth.uid()<>new.client_id$old$) = 0 then
    raise exception 'The deployed service-request rule differs from the expected baseline.';
  end if;
  definition := replace(definition, $old$if not exists(select 1 from public.session_requests s where s.professional_id=new.professional_id and s.client_id=new.client_id and s.status='approved') then raise exception 'Request services after an approved session relationship.'; end if;$old$, $new$if new.professional_id = new.client_id then
      raise exception 'Choose a different professional.';
    end if;
    if not exists (
      select 1 from public.session_requests s
      where s.professional_id = new.professional_id and s.client_id = new.client_id and s.status = 'approved'
    ) and not exists (
      select 1 from public.professional_profiles p
      where p.user_id = new.professional_id and p.published and p.accepting_clients
    ) then
      raise exception 'This professional is not accepting new service requests.';
    end if;
    if exists (
      select 1 from public.social_blocks b
      where (b.blocker_id = new.client_id and b.blocked_id = new.professional_id)
         or (b.blocker_id = new.professional_id and b.blocked_id = new.client_id)
    ) or exists (
      select 1 from public.message_connections c
      where c.client_id = new.client_id and c.professional_id = new.professional_id and c.status = 'blocked'
    ) then
      raise exception 'A service request is not available for this connection.';
    end if;$new$);
  definition := replace(definition, $old$professional_role<>'professional' or client_role<>'client' or auth.uid()<>new.client_id$old$, $new$professional_role is distinct from 'professional' or auth.uid() is distinct from new.client_id
      or not exists (select 1 from public.client_profiles p where p.user_id = new.client_id)$new$);
  execute definition;
end
$migration$;
