-- Post as TnP Desk (owner, 29 Nov 2026): staff with the moderation or content permission write posts that appear from
-- the official @tnpdesk account, in a county space or community, or on the desk's own profile. Photos are uploaded by
-- the staff member (their own storage folder). Every post is recorded in the audit log with who wrote it.
-- The automatic desk posts (vibe_desk_tick) are unchanged and keep their own daily limit.

create or replace function public.admin_desk_info() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare desk uuid := nullif((select value ->> 'user_id' from public.site_settings where key = 'vibe.desk'), '')::uuid;
begin
  if not (public.has_permission('moderation.manage') or public.has_permission('content.manage')) then raise exception 'not allowed'; end if;
  return jsonb_build_object(
    'ready', desk is not null and exists (select 1 from public.vibe_profiles where user_id = desk),
    'username', (select username from public.vibe_profiles where user_id = desk),
    'spaces', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'county', c.county_id is not null,
        'members', (select count(*) from public.vibe_community_members m where m.community_id = c.id and m.status = 'active'))
        order by (c.county_id is not null) desc, c.name)
      from public.vibe_communities c where c.visibility = 'public'), '[]'::jsonb),
    'recent', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'body', left(p.body, 140), 'photos', cardinality(p.media), 'at', p.created_at,
        'space', (select name from public.vibe_communities where id = p.community_id), 'likes', p.likes_count, 'comments', p.comments_count) order by p.id desc)
      from (select * from public.vibe_posts where author_id = desk and removed_at is null order by id desc limit 8) p), '[]'::jsonb));
end $$;
revoke all on function public.admin_desk_info() from public, anon;
grant execute on function public.admin_desk_info() to authenticated;

create or replace function public.admin_desk_post(p_body text, p_community bigint default null, p_media text[] default '{}', p_kind text default 'post') returns bigint
language plpgsql security definer set search_path = public as $$
declare desk uuid := nullif((select value ->> 'user_id' from public.site_settings where key = 'vibe.desk'), '')::uuid;
  me uuid := auth.uid(); m text; pid bigint; body text := trim(coalesce(p_body, ''));
begin
  if not (public.has_permission('moderation.manage') or public.has_permission('content.manage')) then raise exception 'not allowed'; end if;
  if desk is null or not exists (select 1 from public.vibe_profiles where user_id = desk) then raise exception 'TnP Desk is not set up yet'; end if;
  if char_length(body) = 0 and cardinality(coalesce(p_media, '{}')) = 0 then raise exception 'write something or add a photo'; end if;
  if char_length(body) > 3000 then raise exception 'posts can be up to 3000 characters'; end if;
  if cardinality(coalesce(p_media, '{}')) > 6 then raise exception 'up to 6 photos'; end if;
  foreach m in array coalesce(p_media, '{}') loop
    if m !~ ('^' || me::text || '/[A-Za-z0-9._/-]+$') then raise exception 'photos must be uploaded from your own account'; end if;
  end loop;
  if p_community is not null and not exists (select 1 from public.vibe_communities where id = p_community and visibility = 'public') then
    raise exception 'choose a public space';
  end if;
  if p_community is not null then
    insert into public.vibe_community_members (community_id, user_id, role, status) values (p_community, desk, 'member', 'active')
    on conflict do nothing;
  end if;
  insert into public.vibe_posts (author_id, kind, body, media, community_id)
  values (desk, case when p_kind in ('post', 'question', 'announcement', 'update') then p_kind else 'post' end, body, coalesce(p_media, '{}'), p_community)
  returning id into pid;
  perform public.log_action('vibe.desk_post', 'vibe_post', pid::text, null, null, left(body, 200));
  return pid;
end $$;
revoke all on function public.admin_desk_post(text, bigint, text[], text) from public, anon;
grant execute on function public.admin_desk_post(text, bigint, text[], text) to authenticated;
