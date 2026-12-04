begin;

-- Keep the approved-session policy and recognize active service connections as well.
create policy "professionals manage own notes for active service clients"
on public.professional_client_notes
for all to authenticated
using (
  professional_id = (select auth.uid())
  and exists (
    select 1
    from public.message_connections connection
    where connection.connection_type = 'professional_client'
      and connection.professional_id = professional_client_notes.professional_id
      and connection.client_id = professional_client_notes.client_id
      and connection.status = 'active'
  )
);

commit;
