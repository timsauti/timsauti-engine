-- Grade 7 English covers grammar, writing, listening and speaking, and reading: 32 full lessons.
\set QUIET on
create or replace function pg_temp.expect(cond boolean, what text) returns void language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'FAILED: %', what; else raise notice 'ok: %', what; end if; end $$;
set role anon;
select pg_temp.expect((select count(*) from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-english' and l.content is not null) = 32, 'Grade 7 English has 32 full lessons');
select pg_temp.expect((select count(*) from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-english' and l.source not like 'KICD%') = 0, 'every English lesson names its KICD sub strands');
reset role;
