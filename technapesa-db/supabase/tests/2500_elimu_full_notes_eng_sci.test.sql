-- Sauti ya Elimu: every Grade 7 lesson in all three subjects carries full notes, a diagram and a practice exercise, and every subject has a booklet.
\set QUIET on
create or replace function pg_temp.expect(cond boolean, what text) returns void language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'FAILED: %', what; else raise notice 'ok: %', what; end if; end $$;
set role anon;
select pg_temp.expect((select count(*) from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.grade = 'Grade 7' and l.content is null) = 0, 'no Grade 7 lesson is left without full notes');
select pg_temp.expect((select count(*) from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.grade = 'Grade 7'
  and exists (select 1 from jsonb_array_elements(l.content) b where b ->> 't' = 'fig') and exists (select 1 from jsonb_array_elements(l.content) b where b ->> 't' = 'practice')) = 24, 'all 24 Grade 7 lessons have a diagram and a practice exercise');
select pg_temp.expect((select count(*) from public.elimu_subjects where grade = 'Grade 7' and notes_url is not null and notes_pages > 10) = 3, 'all three Grade 7 subjects have a notes booklet');
reset role;
