-- Sauti ya Elimu: closed until the pilot opens, parents own child profiles, results saved once, privacy between parents.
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
  ('00000000-0000-0000-0000-0000000e1001', 'parent.one@test.local', '{"full_name":"Parent One","accepted_terms":true}'),
  ('00000000-0000-0000-0000-0000000e1002', 'parent.two@test.local', '{"full_name":"Parent Two","accepted_terms":true}');

-- The test starts from a closed pilot, whatever the live setting is
update public.site_settings set value = '{"open": false}' where key = 'elimu.pilot';

-- Anyone can read published lessons and their questions
set role anon;
select pg_temp.expect((select count(*) from public.elimu_lessons) >= 4, 'visitors see the published sample lessons');
select pg_temp.expect((select count(*) from public.elimu_questions) >= 10, 'visitors see quiz questions');
reset role;

-- Closed pilot: a parent cannot register yet
set role authenticated; select pg_temp.as_user('00000000-0000-0000-0000-0000000e1001');
select pg_temp.expect(not public.elimu_can_join(), 'sign ups are closed before the pilot opens');
select pg_temp.fails($$select public.elimu_register_guardian('0712345678', true, true)$$, 'registration refused while closed');
reset role;

-- An invited tester can join
update public.site_settings set value = '{"emails": ["Parent.One@test.local"]}' where key = 'elimu.testers';
set role authenticated; select pg_temp.as_user('00000000-0000-0000-0000-0000000e1001');
select pg_temp.expect(public.elimu_can_join(), 'an invited tester can join');
select pg_temp.fails($$select public.elimu_register_guardian('0712345678', true, false)$$, 'consent is required');
select pg_temp.fails($$select public.elimu_register_guardian('12345', true, true)$$, 'a valid phone is required');
select public.elimu_register_guardian('0712 345 678', true, true);
select pg_temp.expect((select phone from public.elimu_guardians where user_id = auth.uid()) = '254712345678', 'phone stored in 2547 form');
select pg_temp.fails($$select public.elimu_add_learner('Mary Wanjiku Kamau', 'Grade 7')$$, 'full names are refused');
select pg_temp.fails($$select public.elimu_add_learner('Mary', 'Grade 99')$$, 'unknown grades are refused');
create temp table kid as select public.elimu_add_learner('wanjiku', 'Grade 7', 'Machakos') id;
select pg_temp.expect((select first_name from public.elimu_learners where id = (select id from kid)) = 'Wanjiku', 'first name stored neatly');
-- Results, including a repeat sent again after going offline
select pg_temp.expect(public.elimu_save_attempts(jsonb_build_array(
  jsonb_build_object('learner', (select id from kid), 'lesson', (select id from public.elimu_lessons where title = 'Changing fractions into decimals'), 'score', 4, 'total', 5, 'client_id', 'offline-abc-001', 'taken_at', now() - interval '1 day'),
  jsonb_build_object('learner', (select id from kid), 'lesson', (select id from public.elimu_lessons where title = 'Common and proper nouns'), 'score', 2, 'total', 4, 'client_id', 'offline-abc-002', 'taken_at', now()))) = 2, 'two results saved');
select pg_temp.expect(public.elimu_save_attempts(jsonb_build_array(
  jsonb_build_object('learner', (select id from kid), 'lesson', (select id from public.elimu_lessons where title = 'Changing fractions into decimals'), 'score', 4, 'total', 5, 'client_id', 'offline-abc-001', 'taken_at', now()))) = 0, 'a repeated result is not counted twice');
select pg_temp.fails($$select public.elimu_save_attempts(jsonb_build_array(jsonb_build_object('learner', (select id from kid), 'lesson', 1, 'score', 9, 'total', 5, 'client_id', 'offline-bad-01')))$$, 'impossible scores are refused');
select pg_temp.expect((public.elimu_overview() -> 'learners' -> 0 ->> 'week_lessons')::int = 2, 'parent sees lessons done this week');
select pg_temp.expect((public.elimu_overview() -> 'learners' -> 0 ->> 'average')::int = 67, 'parent sees the average score');
select pg_temp.expect((public.elimu_overview() -> 'learners' -> 0 ->> 'weakest') = 'English', 'parent sees the subject that needs work');
reset role;

-- Another parent sees nothing of the first family and cannot post results for their child
update public.site_settings set value = '{"open": true}' where key = 'elimu.pilot';
set role authenticated; select pg_temp.as_user('00000000-0000-0000-0000-0000000e1002');
select pg_temp.expect(public.elimu_can_join(), 'anyone can join once the pilot is open');
select public.elimu_register_guardian('0722000111', false, true);
select pg_temp.expect((select count(*) from public.elimu_learners) = 0, 'a parent cannot see other families');
select pg_temp.expect((select count(*) from public.elimu_attempts) = 0, 'a parent cannot see other children''s results');
select pg_temp.expect((select count(*) from public.elimu_guardians) = 1, 'a parent sees only their own phone');
select pg_temp.fails($$select public.elimu_save_attempts(jsonb_build_array(jsonb_build_object('learner', (select id from kid), 'lesson', 1, 'score', 1, 'total', 5, 'client_id', 'intruder-0001')))$$, 'cannot post results for someone else''s child');
select pg_temp.fails($$insert into public.elimu_learners (guardian_id, first_name, grade) values (auth.uid(), 'Sneak', 'Grade 7')$$, 'no direct writes to child profiles');
reset role;
update public.site_settings set value = '{"open": false}' where key = 'elimu.pilot';
update public.site_settings set value = '{"emails": []}' where key = 'elimu.testers';

-- Friday SMS: service only, once a week per parent, respects the parent's choice
select pg_temp.expect(public.elimu_weekly_sms(true) = 1, 'one Friday SMS queued for the parent who opted in');
select pg_temp.expect((select message from public.sms_outbox where reason = 'elimu_weekly' limit 1) like 'SAUTI YA ELIMU: Wanjiku: 2 lessons, quizzes 67%, practise English.%', 'the SMS says lessons, score and the subject to practise');
select pg_temp.expect((select char_length(message) from public.sms_outbox where reason = 'elimu_weekly' limit 1) <= 160, 'one child fits in a single SMS');
select pg_temp.expect(public.elimu_weekly_sms(true) = 0, 'not sent twice in one week');
select pg_temp.expect(public.elimu_weekly_sms(false) = 0, 'nothing is sent while the pilot is closed');
set role authenticated; select pg_temp.as_user('00000000-0000-0000-0000-0000000e1001');
select pg_temp.fails($$select public.elimu_weekly_sms(true)$$, 'parents cannot trigger the SMS run');
select public.elimu_set_sms(false);
select pg_temp.expect(not (select sms_opt_in from public.elimu_guardians where user_id = auth.uid()), 'a parent can switch the SMS off');
reset role;
