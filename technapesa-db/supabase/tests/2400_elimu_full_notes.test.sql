-- Sauti ya Elimu full notes: every Grade 7 Mathematics lesson carries full notes, and the booklet link is public.
\set QUIET on
create or replace function pg_temp.expect(cond boolean, what text) returns void language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'FAILED: %', what; else raise notice 'ok: %', what; end if; end $$;
set role anon;
select pg_temp.expect((select count(*) from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id
  where s.slug = 'grade-7-mathematics' and jsonb_array_length(l.content) >= 12) = 10, 'all 10 Maths lessons have full notes');
select pg_temp.expect((select count(*) from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id, jsonb_array_elements(l.content) b
  where s.slug = 'grade-7-mathematics' and b ->> 't' = 'ex') >= 30, 'the Maths notes have at least 30 worked examples');
select pg_temp.expect((select count(*) from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id, jsonb_array_elements(l.content) b
  where s.slug = 'grade-7-mathematics' and b ->> 't' = 'fig') = 10, 'every Maths lesson has a diagram');
select pg_temp.expect((select notes_url from public.elimu_subjects where slug = 'grade-7-mathematics') = '/elimu/notes/grade-7-mathematics.pdf', 'the notes booklet link is public');
reset role;
