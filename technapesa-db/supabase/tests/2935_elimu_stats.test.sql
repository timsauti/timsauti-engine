-- Usage counters: anyone can count, nobody but staff can read.
\set QUIET on
create or replace function pg_temp.expect(cond boolean, what text) returns void language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'FAILED: %', what; else raise notice 'ok: %', what; end if; end $$;
set role anon;
select public.elimu_track('pdf_download', '/elimu/notes/grade-7-cre.pdf');
select public.elimu_track('pdf_download', '/elimu/notes/grade-7-cre.pdf');
select public.elimu_track('bogus', 'x');
do $$ begin perform 1 from public.elimu_events_daily; raise exception 'FAILED: anon read events'; exception when insufficient_privilege then raise notice 'ok: anon cannot read events'; end $$;
do $$ begin perform public.elimu_stats(); raise exception 'FAILED: anon stats'; exception when insufficient_privilege then raise notice 'ok: anon cannot run stats'; end $$;
reset role;
select pg_temp.expect((select count from public.elimu_events_daily where kind = 'pdf_download' and ref = '/elimu/notes/grade-7-cre.pdf' and day = current_date) = 2, 'downloads counted');
select pg_temp.expect(not exists (select 1 from public.elimu_events_daily where kind = 'bogus'), 'unknown kinds ignored');
