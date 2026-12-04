-- Grade 7 Mathematics covers every sub strand of the design: 23 lessons, each with full notes and a quiz.
\set QUIET on
create or replace function pg_temp.expect(cond boolean, what text) returns void language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'FAILED: %', what; else raise notice 'ok: %', what; end if; end $$;
set role anon;
select pg_temp.expect((select count(*) from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.content is not null) = 23, 'Grade 7 Mathematics has 23 full lessons');
select pg_temp.expect((select count(distinct l.source) from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics') = 18, 'all 18 sub strands of the design are covered');
select pg_temp.expect((select min(c) from (select count(q.id) c from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id left join public.elimu_questions q on q.lesson_id = l.id where s.slug = 'grade-7-mathematics' group by l.id) x) >= 4, 'every Maths lesson has a quiz');
reset role;
