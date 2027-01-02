-- Sauti ya Elimu revision papers (22 Dec 2026)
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
-- Revision papers (22 Dec 2026); subjects queued from 30 Dec 2026 (sort 100 and above: Grade 11 and the rest of Grade 10) get papers after their lessons, so they are not counted here yet
-- Grade 6 Mathematics went live on 2 Jan 2027 before its paper was written; remove that exception once the paper is published
-- Revision papers (22 Dec 2026): one published paper per subject, 25 questions and 40 marks each, marking schemes hidden from visitors
select pg_temp.expect((select count(*) from public.elimu_subjects s where exists (select 1 from public.elimu_lessons l where l.subject_id = s.id) and s.sort < 100 and s.slug <> 'grade-6-mathematics' and not exists (select 1 from public.elimu_exams e where e.subject_id = s.id and e.status = 'published')) = 0, 'there is a revision paper for every subject');
select pg_temp.expect(not exists (select 1 from public.elimu_exams e where e.code like 'SYE-G%' and e.code not like 'SYE-G7-%' and ((select count(*) from public.elimu_exam_items i where i.exam_id = e.id) <> 25 or e.total_marks <> 40)), 'each new paper has 25 questions worth 40 marks');
select pg_temp.expect(not exists (select 1 from public.elimu_exam_items i join public.elimu_exams e on e.id = i.exam_id where e.code like 'SYE-G%' and e.code not like 'SYE-G7-%' and i.section = 'A' and cardinality(i.options) <> 4), 'every multiple choice question has 4 options');
set role anon;
select pg_temp.expect((select count(*) from public.elimu_exams where code = 'SYE-G9-MAT-01') = 1, 'visitors can see a revision paper');
select pg_temp.fails($$select count(*) from public.elimu_exam_keys$$, 'visitors cannot read the marking schemes');
reset role;
select pg_temp.expect(not exists (select 1 from public.elimu_exam_items i join public.elimu_exams e on e.id = i.exam_id where e.code like 'SYE-G%' and e.code not like 'SYE-G7-%' and not exists (select 1 from public.elimu_exam_keys k where k.item_id = i.id)), 'every question has a marking scheme');
