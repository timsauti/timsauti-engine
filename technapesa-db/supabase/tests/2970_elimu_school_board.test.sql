-- School leaderboard (27 Dec 2026): staff list, server scoring, once per phone per challenge, visitors read only the table
\set QUIET on
create or replace function pg_temp.expect(cond boolean, what text) returns void language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'FAILED: %', what; else raise notice 'ok: %', what; end if; end $$;
create or replace function pg_temp.fails(sql text, what text) returns void language plpgsql as $$
begin
  begin execute sql; exception when others then raise notice 'ok: %', what; return; end;
  raise exception 'FAILED: %', what;
end $$;
select pg_temp.expect(public.elimu_school_list()::text like '%Kyandu Bright Academy%', 'the first pilot school is listed');
create temp table t_c as select public.elimu_ch_ensure('daily', 'Grade 7') as id;
create temp table t_a as select array_agg(q.answer order by i.sort)::int[] as good, array_agg(((q.answer + 1) % 4) order by i.sort)::int[] as bad
  from public.elimu_challenge_items i join public.elimu_questions q on q.id = i.question_id where i.challenge_id = (select id from t_c);
create temp table t_s as select id from public.elimu_board_schools where name = 'Kyandu Bright Academy';
select pg_temp.expect((public.elimu_school_record((select id from t_c), (select id from t_s), (select good from t_a), 'test-phone-code-000001')->>'counted')::boolean, 'a full score counts for the school');
select pg_temp.expect(not (public.elimu_school_record((select id from t_c), (select id from t_s), (select good from t_a), 'test-phone-code-000001')->>'counted')::boolean, 'the same phone counts once per challenge');
select pg_temp.expect((public.elimu_school_record((select id from t_c), (select id from t_s), (select bad from t_a), 'test-phone-code-000002')->>'score')::int = 0, 'the score is worked out on the server');
select pg_temp.expect(not (public.elimu_school_record((select id from t_c), 999999, (select good from t_a), 'test-phone-code-000003')->>'counted')::boolean, 'an unknown school does not count');
select pg_temp.expect((select (x->>'points')::int from jsonb_array_elements(public.elimu_school_board('week', null)) x where x->>'name' = 'Kyandu Bright Academy') >= cardinality((select good from t_a)), 'the weekly table adds the points');
set role anon;
select pg_temp.expect(jsonb_typeof(public.elimu_school_board('month', 'Grade 7')) = 'array', 'visitors can read the table');
select pg_temp.fails($$select public.elimu_admin_schools()$$, 'visitors cannot manage schools');
select pg_temp.fails($$select count(*) from public.elimu_school_points$$, 'visitors cannot read the raw points');
reset role;
delete from public.elimu_school_points where player like 'test-phone-code-%';
