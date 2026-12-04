-- Grade 7 Integrated Science covers every sub strand of the design.
\set QUIET on
create or replace function pg_temp.expect(cond boolean, what text) returns void language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'FAILED: %', what; else raise notice 'ok: %', what; end if; end $$;
set role anon;
select pg_temp.expect((select count(*) from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.content is not null) = 15, 'Grade 7 Integrated Science has 15 full lessons');
select pg_temp.expect((select count(distinct l.source) from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.source like 'KICD%') = 9, 'all 9 sub strands of the design are covered');
reset role;
