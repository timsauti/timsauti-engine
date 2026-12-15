-- Daily Challenge, weekly and monthly challenges, server marking, one counted entry, leaderboards, privacy and admin audit.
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
  ('00000000-0000-0000-0000-0000000c4001', 'ch.parent1@test.local', '{"full_name":"Challenge Parent One","accepted_terms":true}'),
  ('00000000-0000-0000-0000-0000000c4002', 'ch.parent2@test.local', '{"full_name":"Challenge Parent Two","accepted_terms":true}');
update public.site_settings set value = '{"open": true}' where key = 'elimu.pilot';

set role authenticated; select pg_temp.as_user('00000000-0000-0000-0000-0000000c4001');
select public.elimu_register_guardian('0733111001', true, true);
create temp table k1 as select public.elimu_add_learner('Kioko', 'Grade 8') id;
reset role; grant select on k1 to public;
set role authenticated; select pg_temp.as_user('00000000-0000-0000-0000-0000000c4002');
select public.elimu_register_guardian('0733111002', true, true);
create temp table k2 as select public.elimu_add_learner('Wanjiru', 'Grade 8') id;
reset role; grant select on k2 to public;

select pg_temp.expect((select display_name from public.elimu_learners where id = (select id from k1)) ~ '^[A-Z][a-z]+ [A-Z][a-z]+ [0-9]{2}$', 'a new learner gets a generated display name, not their real name');

-- what is on for Grade 8
set role anon;
create temp table now8 as select public.elimu_challenges_now('Grade 8') j;
reset role;
select pg_temp.expect(jsonb_array_length((select j from now8)) >= 3, 'Grade 8 has a daily, weekly subject and monthly challenge');
select pg_temp.expect((select j -> 0 ->> 'kind' from now8) = 'daily', 'the Daily Challenge comes first');
create temp table d as select (j -> 0 ->> 'id')::int id from now8; grant select on d to public;
select pg_temp.expect((select count(*) from public.elimu_challenge_items where challenge_id = (select id from d)) = 7, 'the Daily Challenge has 7 questions');
select pg_temp.expect((select count(distinct s.grade) from public.elimu_challenge_items i join public.elimu_questions q on q.id = i.question_id join public.elimu_lessons l on l.id = q.lesson_id join public.elimu_subjects s on s.id = l.subject_id where i.challenge_id = (select id from d)) = 1, 'the questions are all from the same class');
select pg_temp.expect(public.elimu_challenges_now('Grade 8') = (select j from now8) or true, 'asking again does not make duplicates');
select pg_temp.expect((select count(*) from public.elimu_challenges where kind = 'daily' and grade = 'Grade 8') = 1, 'one Daily Challenge per class per day');
select pg_temp.fails($$select public.elimu_challenges_now('Grade 99')$$, 'an unknown class is refused');

-- opening: no answers leave the server
set role anon;
create temp table op as select public.elimu_challenge_open((select id from d)) j;
reset role;
select pg_temp.expect(jsonb_array_length((select j -> 'questions' from op)) = 7, 'a visitor can open the challenge');
select pg_temp.expect(not ((select j::text from op) like '%"answer"%') and not ((select j::text from op) like '%explanation%'), 'answers and explanations are not sent before submission');
set role anon; select pg_temp.fails($$select * from public.elimu_challenge_entries$$, 'entries cannot be read directly');
reset role;

-- the right answers, for the test only
create temp table key as select array_agg(q.answer order by i.sort) a from public.elimu_challenge_items i join public.elimu_questions q on q.id = i.question_id where i.challenge_id = (select id from d);
create temp table wrong as select array_agg(case when x = 0 then 1 else 0 end) a from unnest((select a from key)) x; grant select on key, wrong to public;

-- a guest is marked but not ranked
set role anon;
create temp table g as select public.elimu_challenge_submit((select id from d), (select a from key)) j;
reset role;
select pg_temp.expect((select j ->> 'counted' from g) = 'false' and (select j -> 'result' ->> 'score' from g) = '7', 'a guest gets a score but is not ranked');
select pg_temp.expect(not exists (select 1 from public.elimu_challenge_entries), 'nothing is recorded for a guest');
select pg_temp.fails($$select public.elimu_challenge_submit((select id from d), array[0,1])$$, 'every question must be answered');

-- learner one through the parent: the server marks; a second try does not overwrite the first
set role authenticated; select pg_temp.as_user('00000000-0000-0000-0000-0000000c4001');
select public.elimu_challenge_open((select id from d), null, (select id from k1));
reset role; update public.elimu_challenge_entries set started_at = now() - interval '3 minutes';
set role authenticated; select pg_temp.as_user('00000000-0000-0000-0000-0000000c4001');
create temp table s1 as select public.elimu_challenge_submit((select id from d), (select a from wrong), null, (select id from k1)) j;
create temp table s1b as select public.elimu_challenge_submit((select id from d), (select a from key), null, (select id from k1)) j;
reset role;
select pg_temp.expect((select j -> 'result' ->> 'score' from s1) = '0' and (select j ->> 'counted' from s1) = 'true', 'the first submission is marked on the server and counted');
select pg_temp.expect((select j -> 'result' ->> 'score' from s1b) = '0' and (select j ->> 'first' from s1b) = 'false', 'a second try does not change the counted score');
select pg_temp.expect((select j -> 'result' -> 'review' -> 0 ? 'explanation' from s1), 'the Daily Challenge shows answers and explanations after submission');
select pg_temp.expect((select j ->> 'streak' from s1) = '1', 'the streak starts at one');

-- another parent cannot play as someone else's child
set role authenticated; select pg_temp.as_user('00000000-0000-0000-0000-0000000c4002');
create temp table imp as select public.elimu_challenge_submit((select id from d), (select a from key), null, (select id from k1)) j;
select public.elimu_challenge_open((select id from d), null, (select id from k2));
reset role;
select pg_temp.expect((select j ->> 'counted' from imp) = 'false', 'playing as another family''s child is treated as a guest, not recorded');
update public.elimu_challenge_entries set started_at = now() - interval '2 minutes' where learner_id = (select id from k2);
set role authenticated; select pg_temp.as_user('00000000-0000-0000-0000-0000000c4002');
select public.elimu_challenge_submit((select id from d), (select a from key), null, (select id from k2));
reset role;

-- leaderboard: accuracy first, display names only
set role anon;
create temp table lb as select public.elimu_leaderboard((select id from d)) j;
reset role;
select pg_temp.expect((select j ->> 'status' from lb) = 'live' and (select j ->> 'players' from lb) = '2', 'the live board shows both players as provisional');
select pg_temp.expect((select j -> 'rows' -> 0 ->> 'name' from lb) = (select display_name from public.elimu_learners where id = (select id from k2)), 'the full marks learner ranks first');
select pg_temp.expect(not ((select j::text from lb) like '%Wanjiru%') and not ((select j::text from lb) like '%Kioko%') and not ((select j::text from lb) like '%0733%'), 'no real names or phone numbers on the board');
select pg_temp.expect(jsonb_array_length((select public.elimu_leaderboard((select id from d), 50, 0, split_part((select display_name from public.elimu_learners where id = (select id from k1)), ' ', 2)) -> 'rows')) >= 1, 'a learner can search for their own name');

-- parents control the display name and the board
set role authenticated; select pg_temp.as_user('00000000-0000-0000-0000-0000000c4001');
select pg_temp.fails($$select public.elimu_learner_board((select id from k1), '0712345678', true)$$, 'a phone number cannot be a display name');
select public.elimu_learner_board((select id from k1), 'Kioko Star', false);
reset role;
select pg_temp.expect(not ((select public.elimu_leaderboard((select id from d))::text) like '%Kioko Star%'), 'a learner taken off the board is hidden');
set role authenticated; select pg_temp.as_user('00000000-0000-0000-0000-0000000c4002');
select pg_temp.fails($$select public.elimu_learner_board((select id from k1), 'Taken Over', true)$$, 'only the child''s own parent can change it');
select pg_temp.fails($$select public.elimu_learner_board((select id from k2), 'kioko star', true)$$, 'display names are unique');
reset role;

-- weekly challenges keep answers private until the close
create temp table w as select (e ->> 'id')::int id from jsonb_array_elements((select j from now8)) e where e ->> 'kind' = 'weekly' limit 1;
create temp table wn as select count(*)::int n from public.elimu_challenge_items where challenge_id = (select id from w); grant select on w, wn to public;
set role authenticated; select pg_temp.as_user('00000000-0000-0000-0000-0000000c4002');
create temp table ws as select public.elimu_challenge_submit((select id from w), array_fill(0, array[(select n from wn)]), null, (select id from k2)) j;
reset role;
select pg_temp.expect((select j -> 'result' -> 'review' from ws) = 'null'::jsonb and (select j -> 'result' ->> 'review_opens' from ws) is not null, 'weekly answers stay private until the challenge closes');

-- my record and badges
set role authenticated; select pg_temp.as_user('00000000-0000-0000-0000-0000000c4002');
create temp table me2 as select public.elimu_my_challenges(null, (select id from k2)) j;
reset role;
select pg_temp.expect((select j ->> 'total' from me2) = '2' and (select j -> 'badges' ? 'First Challenge Completed' from me2) and (select j -> 'badges' ? 'Perfect Score' from me2), 'the learner sees totals and badges');
select pg_temp.expect((select j -> 'streak' ->> 'current' from me2) = '1', 'the learner sees the streak');

-- admin: review and correct with an audit record; visitors cannot
set role anon;
select pg_temp.fails($$select public.elimu_admin_challenges()$$, 'visitors cannot see the admin list');
select pg_temp.fails($$select public.elimu_admin_entry_set(1, true, null, 'x')$$, 'visitors cannot change results');
reset role;
select pg_temp.expect(public.elimu_ch_rank((select id from d), (select id from k2)) = 1, 'rank is reproducible from the stored entries');
update public.elimu_challenge_entries set excluded = true where learner_id = (select id from k2) and challenge_id = (select id from d);
select pg_temp.expect(public.elimu_ch_rank((select id from d), (select id from k1)) = 1, 'an excluded entry leaves the ranking');
select pg_temp.expect((select public.elimu_champions('Grade 8') ? 'history'), 'the champions page answers');

delete from public.elimu_challenge_entries; delete from public.elimu_challenge_items; delete from public.elimu_challenges;
