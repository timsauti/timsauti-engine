-- Post as TnP Desk: staff only, posts appear from @tnpdesk, photos from the staff member's own folder, audit logged.
\set QUIET on
create or replace function pg_temp.as_user(p uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, false); end $$;
create or replace function pg_temp.expect(cond boolean, what text) returns void language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'FAILED: %', what; else raise notice 'ok: %', what; end if; end $$;
create or replace function pg_temp.fails(sql text, what text) returns void language plpgsql as $$
begin
  begin execute sql; exception when others then raise notice 'ok: %', what; return; end;
  raise exception 'FAILED: %', what;
end $$;

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-00000000d0d1', 'desk.bot@test.local', '{"full_name":"Desk","accepted_terms":true}'),
  ('00000000-0000-0000-0000-00000000d0d2', 'desk.staff@test.local', '{"full_name":"Staff Writer","accepted_terms":true}'),
  ('00000000-0000-0000-0000-00000000d0d3', 'desk.member@test.local', '{"full_name":"Plain Member","accepted_terms":true}');
insert into public.user_roles (user_id, role) values ('00000000-0000-0000-0000-00000000d0d2', 'moderator');
set role authenticated;
select pg_temp.as_user('00000000-0000-0000-0000-00000000d0d3'); select public.vibe_join('plain_member_d', true);
reset role;

-- The desk set up by an earlier test (vibe_desk_setup), or set it up now when this test runs alone
do $$ begin
  if nullif((select value ->> 'user_id' from public.site_settings where key = 'vibe.desk'), '') is null then
    perform public.vibe_desk_setup('00000000-0000-0000-0000-00000000d0d1');
    insert into public.site_settings (key, value, is_public) values ('vibe.desk', '{"user_id": "00000000-0000-0000-0000-00000000d0d1", "per_day": 2}', false)
    on conflict (key) do update set value = excluded.value;
  end if;
end $$;
create temp table desk as select (value ->> 'user_id')::uuid id from public.site_settings where key = 'vibe.desk';
grant select on desk to authenticated, anon;
insert into public.vibe_communities (slug, name, description, category, rules, visibility, created_by)
values ('desk-test-space', 'Desk Test Space', 'Test', 'local', 'Be kind', 'public', (select id from desk));

set role authenticated; select pg_temp.as_user('00000000-0000-0000-0000-00000000d0d2');
select pg_temp.expect((public.admin_desk_info()->>'ready')::boolean and (public.admin_desk_info()->>'username') = 'tnpdesk', 'staff see the desk is ready');
select pg_temp.expect(jsonb_array_length(public.admin_desk_info()->'spaces') >= 1, 'staff see the spaces they can post to');
create temp table p1 as select public.admin_desk_post('Good morning Machakos. What is happening in town today?',
  (select id from public.vibe_communities where slug = 'desk-test-space'), array['00000000-0000-0000-0000-00000000d0d2/post-1.jpg'], 'question') id;
reset role;
select pg_temp.expect((select author_id from public.vibe_posts where id = (select id from p1)) = (select id from desk), 'the post appears from TnP Desk');
select pg_temp.expect((select community_id from public.vibe_posts where id = (select id from p1)) = (select id from public.vibe_communities where slug = 'desk-test-space'), 'the post is in the chosen space');
select pg_temp.expect((select kind from public.vibe_posts where id = (select id from p1)) = 'question', 'the post type is kept');
select pg_temp.expect(exists (select 1 from public.audit_log where action = 'vibe.desk_post' and entity_id = (select id from p1)::text and actor = '00000000-0000-0000-0000-00000000d0d2'), 'the audit log records which staff member wrote it');

set role authenticated; select pg_temp.as_user('00000000-0000-0000-0000-00000000d0d2');
select pg_temp.fails($$select public.admin_desk_post('x', null, array['00000000-0000-0000-0000-00000000d0d3/post-9.jpg'])$$, 'photos must come from the staff member''s own folder');
select pg_temp.fails($$select public.admin_desk_post('   ')$$, 'an empty post is refused');
create temp table p2 as select public.admin_desk_post('A post on the desk profile itself') id;
reset role;
select pg_temp.expect((select community_id is null from public.vibe_posts where id = (select id from p2)), 'staff can post to the desk profile without a space');

set role authenticated; select pg_temp.as_user('00000000-0000-0000-0000-00000000d0d3');
select pg_temp.fails($$select public.admin_desk_post('I am pretending to be the desk')$$, 'ordinary members cannot post as TnP Desk');
select pg_temp.fails($$select public.admin_desk_info()$$, 'ordinary members cannot see the desk tools');
reset role;
set role anon; select set_config('request.jwt.claims', '{"role":"anon"}', false);
select pg_temp.fails($$select public.admin_desk_post('visitor')$$, 'visitors cannot post as TnP Desk');
reset role;
