-- Mathematics: 15 full lessons, each with notes, a quiz and a booklet link.
\set QUIET on
create or replace function pg_temp.expect(cond boolean, what text) returns void language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'FAILED: %', what; else raise notice 'ok: %', what; end if; end $$;
set role anon;
select pg_temp.expect((select count(*) from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'form-4-mathematics' and l.content is not null) = 15, 'Mathematics has 15 full lessons');
select pg_temp.expect((select count(*) from public.elimu_subjects where slug = 'form-4-mathematics' and notes_url is not null) = 1, 'Mathematics has a notes booklet');
reset role;
