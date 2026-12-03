begin;

alter table public.social_posts
  add column if not exists forum_subject text;

alter table public.social_posts
  add constraint social_posts_valid_forum_topic
  check (
    forum_subject is null or (
      char_length(btrim(forum_subject)) between 1 and 120
      and nullif(btrim(body), '') is not null
      and audience = 'public'
      and media_path is null
      and media_type is null
    )
  );

create index if not exists social_posts_forum_created_idx
  on public.social_posts (created_at desc, id desc)
  where forum_subject is not null;

create policy "anonymous cannot view forum topics"
  on public.social_posts as restrictive for select to anon
  using (forum_subject is null);

notify pgrst, 'reload schema';
commit;
