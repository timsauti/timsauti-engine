-- Teacher accounts (31 Dec 2026): sign in required, phone and TSC checked, one profile per user, private to staff
\set QUIET on
create or replace function pg_temp.expect(cond boolean, what text) returns void language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'FAILED: %', what; else raise notice 'ok: %', what; end if; end $$;
create or replace function pg_temp.fails(sql text, what text) returns void language plpgsql as $$
begin
  begin execute sql; exception when others then raise notice 'ok: %', what; return; end;
  raise exception 'FAILED: %', what;
end $$;
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000007e1', 'teacher@test.local', '{"full_name":"Teacher Test","accepted_terms":true,"terms_version":"2026-11-16"}');
select set_config('request.jwt.claims', '{"role":"anon"}', false);
select pg_temp.fails($$select public.elimu_teacher_register('Mr Test', '0712345678', 'Sauti ya Elimu Academy', 'Mathematics', '')$$, 'signing in is required');
select set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-0000000007e1', 'role', 'authenticated')::text, false);
select pg_temp.expect(public.elimu_teacher_me() is null, 'no profile before registering');
select pg_temp.fails($$select public.elimu_teacher_register('Mr Test', '12345', 'Sauti ya Elimu Academy', null, '')$$, 'a Kenyan phone is required');
select pg_temp.fails($$select public.elimu_teacher_register('Mr Test', '0712345678', '', null, '')$$, 'a school is required');
select public.elimu_teacher_register('Mr Test', '0712 345 678', 'Sauti ya Elimu Academy', 'Mathematics', '');
select pg_temp.expect(public.elimu_teacher_me() ->> 'phone' = '+254712345678', 'phone is stored in one format');
select pg_temp.expect(public.elimu_teacher_me() ->> 'tsc' is null, 'the TSC number is optional');
select public.elimu_teacher_register('Mr Test', '0712345678', 'Sauti ya Elimu Academy', 'Mathematics, Science', 'TSC 123456');
select pg_temp.expect((select count(*) from public.elimu_teachers where user_id = '00000000-0000-0000-0000-0000000007e1') = 1, 'one profile per user');
select pg_temp.expect(public.elimu_teacher_me() ->> 'tsc' = '123456', 'TSC number kept as digits');
select pg_temp.fails($$select public.elimu_admin_teachers()$$, 'teachers cannot list other teachers');
select set_config('request.jwt.claims', '{"role":"anon"}', false);
set role anon;
select pg_temp.fails($$select count(*) from public.elimu_teachers$$, 'visitors cannot read teacher profiles');
reset role;
delete from auth.users where id = '00000000-0000-0000-0000-0000000007e1';
select pg_temp.expect((select count(*) from public.elimu_teachers where user_id = '00000000-0000-0000-0000-0000000007e1') = 0, 'deleting the account removes the profile');
