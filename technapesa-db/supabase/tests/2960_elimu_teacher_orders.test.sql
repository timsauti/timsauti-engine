-- Paid teacher documents (26 Dec 2026): server prices, codes, pack limit of 5, school licence, and no direct access for visitors
\set QUIET on
create or replace function pg_temp.expect(cond boolean, what text) returns void language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'FAILED: %', what; else raise notice 'ok: %', what; end if; end $$;
create or replace function pg_temp.fails(sql text, what text) returns void language plpgsql as $$
begin
  begin execute sql; exception when others then raise notice 'ok: %', what; return; end;
  raise exception 'FAILED: %', what;
end $$;
select pg_temp.expect((select amount_kes from public.elimu_prices where product = 'teacher_word') = 50, 'one subject costs 50');
select pg_temp.expect((select amount_kes from public.elimu_prices where product = 'teacher_pack') = 200, 'teacher pack costs 200');
select pg_temp.expect((select amount_kes from public.elimu_prices where product = 'teacher_school') = 1500, 'school licence costs 1500');
create temp table t_o as select (public.elimu_teacher_order('teacher_pack', null, null)->>'ref') as p, (public.elimu_teacher_order('teacher_word', 'grade-7-mathematics', null)->>'ref') as w, (public.elimu_teacher_order('teacher_school', null, 'Sauti ya Elimu Academy')->>'ref') as s;
select pg_temp.expect((public.elimu_teacher_access((select p from t_o), 'grade-7-english')->>'why') = 'unpaid', 'an unpaid code opens nothing');
select pg_temp.expect(public.elimu_teacher_paid((select p from t_o), 'success', 10000, 'KES', 'x1') = 'unpaid', 'paying less than the price does not unlock');
select pg_temp.expect(public.elimu_teacher_paid((select p from t_o), 'success', 20000, 'KES', 'x2') = 'paid', 'the full price unlocks');
select pg_temp.expect((select count(*) from generate_series(1, 5) g where (public.elimu_teacher_access((select p from t_o), 'subject-' || g)->>'ok')::boolean) = 5, 'a pack takes 5 subjects');
select pg_temp.expect((public.elimu_teacher_access((select p from t_o), 'subject-6')->>'ok')::boolean = false, 'a pack refuses a sixth subject');
select pg_temp.expect((public.elimu_teacher_access((select p from t_o), 'subject-2')->>'ok')::boolean, 'a pack subject downloads again');
select public.elimu_teacher_paid((select w from t_o), 'success', 5000, 'KES', 'x3');
select pg_temp.expect((public.elimu_teacher_access((select w from t_o), 'grade-8-science')->>'ok')::boolean = false, 'a one subject code is only for its subject');
select pg_temp.expect((public.elimu_teacher_access((select w from t_o), 'grade-7-mathematics')->>'ok')::boolean, 'a one subject code opens its subject');
select public.elimu_teacher_paid((select s from t_o), 'success', 150000, 'KES', 'x4');
select pg_temp.expect((public.elimu_teacher_access((select s from t_o), 'any-subject')->>'ok')::boolean, 'a school licence opens every subject');
select pg_temp.fails($$select public.elimu_teacher_order('teacher_school', null, '')$$, 'a school licence needs the school name');
set role anon;
select pg_temp.fails($$select public.elimu_teacher_order('teacher_word', 'grade-7-mathematics', null)$$, 'visitors cannot call the order function directly');
select pg_temp.fails($$select count(*) from public.elimu_teacher_orders$$, 'visitors cannot read orders');
reset role;
delete from public.elimu_teacher_orders where ref in (select p from t_o union select w from t_o union select s from t_o);
-- staff sales view is for staff only
set role anon;
select pg_temp.fails($$select public.elimu_admin_teacher_sales()$$, 'visitors cannot see teacher sales');
reset role;
-- teacher usage counts (27 Dec)
select public.elimu_track('teacher_pdf', 'grade-7-mathematics');
select pg_temp.expect((select sum(count) from public.elimu_events_daily where kind = 'teacher_pdf' and ref = 'grade-7-mathematics') >= 1, 'teacher PDF downloads are counted per subject');
set role anon;
select pg_temp.fails($$select public.elimu_admin_teacher_usage()$$, 'visitors cannot see teacher usage');
reset role;
