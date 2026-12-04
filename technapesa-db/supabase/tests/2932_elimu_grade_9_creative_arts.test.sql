-- Creative Arts and Sports: 17 full lessons, each with notes, a quiz and a booklet link.
\set QUIET on
create or replace function pg_temp.expect(cond boolean, what text) returns void language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'FAILED: %', what; else raise notice 'ok: %', what; end if; end $$;
set role anon;
select pg_temp.expect((select count(*) from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-9-creative-arts' and l.content is not null) = 17, 'Creative Arts and Sports has 17 full lessons');
select pg_temp.expect((select count(*) from public.elimu_subjects where slug = 'grade-9-creative-arts' and notes_url is not null) = 1, 'Creative Arts and Sports has a notes booklet');
reset role;
