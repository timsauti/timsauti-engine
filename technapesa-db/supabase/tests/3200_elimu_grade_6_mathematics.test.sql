-- Grade 6 Mathematics is published, and no lesson has tables or lists the page cannot read.
\set QUIET on
create or replace function pg_temp.expect(cond boolean, what text) returns void language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'FAILED: %', what; else raise notice 'ok: %', what; end if; end $$;
set role anon;
select pg_temp.expect((select count(*) from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-6-mathematics' and l.content is not null) = 18, 'Grade 6 Mathematics has 18 lessons');
select pg_temp.expect((select count(*) from public.elimu_questions q join public.elimu_lessons l on l.id = q.lesson_id join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-6-mathematics') = 90, 'Grade 6 Mathematics has 90 quiz questions');
select pg_temp.expect(not exists (select 1 from public.elimu_lessons l, jsonb_array_elements(l.content) b where coalesce(b ->> 't', '') not in ('p','h','ul','table','ex','fig','note','words','practice','sum','lang')), 'every lesson block can be shown');
select pg_temp.expect(not exists (select 1 from public.elimu_lessons l, jsonb_array_elements(l.content) b where (b ->> 't' = 'table' and (jsonb_typeof(b -> 'head') is distinct from 'array' or jsonb_typeof(b -> 'rows') is distinct from 'array')) or (b ->> 't' in ('ul','words','practice','sum') and jsonb_typeof(b -> 'items') is distinct from 'array')), 'every table and list is complete');
select pg_temp.expect(not exists (select 1 from public.elimu_lessons l, jsonb_array_elements(l.content) b where (b ->> 't' in ('p','h','note') and jsonb_typeof(b -> 'x') is distinct from 'string') or (b ->> 't' = 'ex' and jsonb_typeof(b -> 'steps') is distinct from 'array')), 'every paragraph, heading, note and example is complete');
reset role;
