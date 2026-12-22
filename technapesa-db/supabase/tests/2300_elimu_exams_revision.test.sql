-- Sauti ya Elimu step 2: KICD lessons published, exams with private marking schemes, student code login, mistake reports.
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
  ('00000000-0000-0000-0000-0000000e2001', 'parent.three@test.local', '{"full_name":"Parent Three","accepted_terms":true}'),
  ('00000000-0000-0000-0000-0000000e2002', 'parent.four@test.local', '{"full_name":"Parent Four","accepted_terms":true}');
update public.site_settings set value = '{"open": true}' where key = 'elimu.pilot';

-- Lessons and exams for visitors
set role anon;
select pg_temp.expect((select count(*) from public.elimu_lessons where subject_id = (select id from public.elimu_subjects where slug = 'grade-7-mathematics')) >= 10, 'Grade 7 Mathematics has at least 10 lessons');
select pg_temp.expect((select count(*) from public.elimu_lessons where is_sample) = 0, 'no lesson is marked as a sample any more');
select pg_temp.expect((select count(*) from public.elimu_lessons where source is null) = 0, 'every lesson names the design it follows');
select pg_temp.expect((select count(*) from public.elimu_exams where code in ('SYE-G7-MAT-01','SYE-G7-SCI-01')) + (select count(*) from public.elimu_exams where subject_id in (select id from public.elimu_subjects where slug in ('grade-7-mathematics','grade-7-integrated-science'))) >= 2, 'visitors see the two Grade 7 exams');
select pg_temp.expect((select total_marks from public.elimu_exams where code = 'SYE-G7-MAT-01') = 40, 'the Maths paper is out of 40');
select pg_temp.expect((select count(*) from public.elimu_exam_items i join public.elimu_exams e on e.id = i.exam_id join public.elimu_subjects s on s.id = e.subject_id where s.slug in ('grade-7-mathematics','grade-7-integrated-science')) = 40, 'visitors see the Grade 7 exam questions');
select pg_temp.fails($$select count(*) from public.elimu_exam_keys$$, 'visitors cannot read marking schemes');
select pg_temp.fails($$select public.elimu_put_attempt(gen_random_uuid(), '{}'::jsonb)$$, 'the inner save function is private');
reset role;
-- answers: questions 1 to 10 right, 11 to 15 all option D (none of them has D as the answer)
create temp table ans as select jsonb_object_agg(i.id::text, case when i.number <= 10 then k.answer else 3 end) a
  from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id join public.elimu_exam_keys k on k.item_id = i.id
  where x.code = 'SYE-G7-MAT-01' and i.options is not null;
grant select on ans to anon;
set role anon;
create temp table mk as select public.elimu_mark_exam((select id from public.elimu_exams where code = 'SYE-G7-MAT-01'), (select a from ans)) r;
reset role;
select pg_temp.expect(((select r from mk) ->> 'total')::int = 15, 'online marking covers the 15 multiple choice marks');
select pg_temp.expect(((select r from mk) ->> 'score')::int = 10, 'online marking scores the attempt');
select pg_temp.expect(jsonb_array_length((select r from mk) -> 'wrong') = 5, 'online marking lists the wrong questions');
select pg_temp.expect(position('scheme' in (select r from mk)::text) = 0 and position('answer' in (select r from mk)::text) = 0, 'marking never returns the answers');

-- A parent: sets a PIN, gets a student code; a weak PIN is refused
set role authenticated; select pg_temp.as_user('00000000-0000-0000-0000-0000000e2001');
select public.elimu_register_guardian('0733000222', true, true);
create temp table kid2 as select public.elimu_add_learner('Mumbua', 'Grade 7') id;
select pg_temp.fails($$select public.elimu_learner_pin((select id from kid2), '12a4')$$, 'the PIN must be 4 digits');
select pg_temp.fails($$select public.elimu_learner_pin((select id from kid2), '1111')$$, 'an easy PIN is refused');
create temp table code2 as select public.elimu_learner_pin((select id from kid2), '4829') c;
select pg_temp.expect((select c from code2) ~ '^SYE[A-Z0-9]{5}$', 'the child gets a student code');
select pg_temp.expect((public.elimu_overview() -> 'learners' -> 0 ->> 'code') = (select c from code2), 'the parent sees the student code');
select pg_temp.fails($$select pin_hash from public.elimu_learners$$, 'the PIN hash cannot be read, even by the parent');
reset role;

-- Another parent cannot set a PIN for that child
set role authenticated; select pg_temp.as_user('00000000-0000-0000-0000-0000000e2002');
select pg_temp.fails($$select public.elimu_learner_pin((select id from kid2), '5555')$$, 'another parent cannot set the PIN');
reset role;

-- The student logs in on any phone with code and PIN
grant select on code2, kid2 to anon;
set role anon;
select pg_temp.expect((public.elimu_learner_login((select c from code2), '0000') ->> 'error') is not null, 'a wrong PIN is refused');
create temp table tok as select public.elimu_learner_login(lower((select c from code2)), '4829') j;
select pg_temp.expect(((select j from tok) ->> 'name') = 'Mumbua' and ((select j from tok) ->> 'token') is not null, 'the right PIN logs the student in');
select pg_temp.expect(public.elimu_learner_save((select j ->> 'token' from tok), jsonb_build_array(
  jsonb_build_object('lesson', (select id from public.elimu_lessons where title = 'Solving linear equations'), 'score', 3, 'total', 5, 'client_id', 'stud-0001-aaaa', 'taken_at', now()),
  jsonb_build_object('exam', (select id from public.elimu_exams where code = 'SYE-G7-MAT-01'), 'score', 12, 'total', 15, 'client_id', 'stud-0002-aaaa', 'taken_at', now()))) = 2, 'the student saves a quiz and an exam result');
select pg_temp.expect(public.elimu_learner_save((select j ->> 'token' from tok), jsonb_build_array(
  jsonb_build_object('lesson', (select id from public.elimu_lessons where title = 'Solving linear equations'), 'score', 3, 'total', 5, 'client_id', 'stud-0001-aaaa'))) = 0, 'a repeat is not counted twice');
select pg_temp.expect((public.elimu_learner_progress((select j ->> 'token' from tok)) ->> 'average')::int = 60, 'the student sees their progress');
select pg_temp.expect(jsonb_array_length(public.elimu_learner_progress((select j ->> 'token' from tok)) -> 'exams') = 1, 'the student sees their exam result');
select pg_temp.fails($$select public.elimu_learner_save('not-a-real-token', '[]'::jsonb)$$, 'a fake token cannot save results');
select pg_temp.expect(public.elimu_learner_progress('not-a-real-token') is null, 'a fake token sees nothing');
-- Five wrong PINs lock the code, even for the right PIN
select public.elimu_learner_login((select c from code2), '0001') from generate_series(1, 5);
select pg_temp.expect((public.elimu_learner_login((select c from code2), '4829') ->> 'error') like 'Too many%', 'five wrong tries lock the code');
select public.elimu_learner_logout((select j ->> 'token' from tok));
select pg_temp.expect(public.elimu_learner_progress((select j ->> 'token' from tok)) is null, 'logging out ends the session');
-- Mistake reports
select public.elimu_report('lesson', (select id from public.elimu_lessons where title = 'Solving linear equations'), 'Question 3 looks wrong');
select pg_temp.fails($$select count(*) from public.elimu_reports$$, 'visitors cannot read reports');
reset role;
select pg_temp.expect((select count(*) from public.elimu_reports) = 1, 'the report is saved for staff');

-- The parent sees the exam on the overview
set role authenticated; select pg_temp.as_user('00000000-0000-0000-0000-0000000e2001');
select pg_temp.expect((public.elimu_overview() -> 'learners' -> 0 ->> 'exams')::int = 1, 'the parent sees exams taken');
select pg_temp.expect((select count(*) from public.elimu_exam_keys) = 0, 'a parent cannot read marking schemes');
reset role;
update public.site_settings set value = '{"open": false}' where key = 'elimu.pilot';
