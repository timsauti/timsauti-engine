-- Academic Challenge Awards: eligibility, candidates, administrator approval, publication, consent, prize tracking and access control.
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

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000a5001', 'aw.parent1@test.local', '{"full_name":"Award Parent One","accepted_terms":true}'),
  ('00000000-0000-0000-0000-0000000a5002', 'aw.parent2@test.local', '{"full_name":"Award Parent Two","accepted_terms":true}'),
  ('00000000-0000-0000-0000-0000000a5009', 'aw.admin@test.local', '{"full_name":"Award Admin","accepted_terms":true}');
insert into public.user_roles (user_id, role) values ('00000000-0000-0000-0000-0000000a5009', 'administrator');
update public.site_settings set value = '{"open": true}' where key = 'elimu.pilot';

set role authenticated; select pg_temp.as_user('00000000-0000-0000-0000-0000000a5001');
select public.elimu_register_guardian('0733222001', true, true);
create temp table a1 as select public.elimu_add_learner('Mutua', 'Grade 6') id;
reset role; grant select on a1 to public;
set role authenticated; select pg_temp.as_user('00000000-0000-0000-0000-0000000a5002');
select public.elimu_register_guardian('0733222002', true, true);
create temp table a2 as select public.elimu_add_learner('Achieng', 'Grade 6') id;
reset role; grant select on a2 to public;

-- a weekly competition that closed yesterday, with five daily challenges inside it
insert into public.elimu_challenges (kind, grade, title, opens_at, closes_at, n) values ('weekly', 'Grade 6', 'Test week', now() - interval '8 days', now() - interval '1 day', 5);
create temp table wk as select id from public.elimu_challenges where title = 'Test week'; grant select on wk to public;
insert into public.elimu_challenges (kind, grade, title, opens_at, closes_at, n)
  select 'daily', 'Grade 6', 'Test day ' || g, now() - interval '8 days' + g * interval '1 day', now() - interval '8 days' + (g + 1) * interval '1 day', 5 from generate_series(0, 4) g;
-- Mutua plays all five days (eligible); Achieng plays two (not eligible for the weekly award)
insert into public.elimu_challenge_entries (challenge_id, learner_id, submitted_at, score, total, seconds)
  select c.id, (select id from a1), c.opens_at + interval '1 hour', 4, 5, 90 from public.elimu_challenges c where c.title like 'Test day %';
insert into public.elimu_challenge_entries (challenge_id, learner_id, submitted_at, score, total, seconds)
  select c.id, (select id from a2), c.opens_at + interval '1 hour', 5, 5, 60 from public.elimu_challenges c where c.title in ('Test day 0', 'Test day 1');
insert into public.elimu_challenge_entries (challenge_id, learner_id, submitted_at, score, total, seconds) values
  ((select id from wk), (select id from a1), now() - interval '2 days', 4, 5, 200), ((select id from wk), (select id from a2), now() - interval '2 days', 5, 5, 100);

-- visitors and parents cannot reach any administrator function or the winners table
set role anon;
select pg_temp.fails($$select public.elimu_award_candidates((select id from wk))$$, 'visitors cannot propose winners');
select pg_temp.expect(public.elimu_award_champions() = '[]'::jsonb, 'the champions list starts empty');
set role authenticated; select pg_temp.as_user('00000000-0000-0000-0000-0000000a5001');
select pg_temp.fails($$select public.elimu_award_candidates((select id from wk))$$, 'a parent cannot propose winners');
select pg_temp.fails($$select public.elimu_admin_awards((select id from wk))$$, 'a parent cannot open the awards dashboard');
select pg_temp.expect((select count(*) from public.elimu_award_winners) = 0, 'a parent cannot read the winners table');
select pg_temp.fails($$insert into public.elimu_prizes (name) values ('Free calculator')$$, 'a parent cannot create prizes');

-- the administrator sets a prize and two categories, then asks for candidates
reset role; set role authenticated; select pg_temp.as_user('00000000-0000-0000-0000-0000000a5009');
insert into public.elimu_prizes (name, description) values ('Geometry set', 'A full geometry set');
insert into public.elimu_competition_awards (challenge_id, category_id, prize_id)
  select (select id from wk), k.id, (select id from public.elimu_prizes where name = 'Geometry set') from public.elimu_award_categories k where k.code in ('overall', 'consistency');
create temp table res as select public.elimu_award_candidates((select id from wk)) j;
reset role; grant select on res to public;
select pg_temp.expect((select count(*) from public.elimu_award_winners where status = 'proposed') = 2, 'two candidates are proposed (overall and consistency)');
select pg_temp.expect(not exists (select 1 from public.elimu_award_winners where learner_id = (select id from a2)), 'a learner below the minimum daily challenges is not proposed, even with the top weekly score');
select pg_temp.expect((select (metric ->> 'played')::int from public.elimu_award_winners limit 1) = 5, 'the candidate record shows the challenges played');
set role authenticated; select pg_temp.as_user('00000000-0000-0000-0000-0000000a5009');
select public.elimu_award_candidates((select id from wk));
reset role;
select pg_temp.expect((select count(*) from public.elimu_award_winners) = 2, 'running candidates again does not duplicate');
select pg_temp.expect(public.elimu_award_champions() = '[]'::jsonb, 'nothing is public before approval');

-- approval rules
set role authenticated; select pg_temp.as_user('00000000-0000-0000-0000-0000000a5009');
select pg_temp.fails($$select public.elimu_award_decide((select id from public.elimu_award_winners order by id limit 1), false, '')$$, 'a rejection needs a reason');
select public.elimu_award_decide((select id from public.elimu_award_winners order by id limit 1), true, null);
select public.elimu_award_decide((select id from public.elimu_award_winners order by id desc limit 1), false, 'Test rejection');
select pg_temp.expect(public.elimu_award_publish((select id from wk)) = 1, 'only the approved winner is published');
select pg_temp.fails($$select public.elimu_award_decide((select id from public.elimu_award_winners order by id limit 1), false, 'late')$$, 'a published award cannot be changed by decide');
select public.elimu_award_fulfil((select id from public.elimu_award_winners order by id limit 1), 'collected', 'Collected at the office');
select pg_temp.fails($$select public.elimu_award_fulfil((select id from public.elimu_award_winners order by id desc limit 1), 'delivered', null)$$, 'a rejected candidate gets no prize');
reset role;
select pg_temp.expect((select fulfilment from public.elimu_award_winners order by id limit 1) = 'collected', 'prize collection is recorded');
select pg_temp.expect((select count(*) from public.elimu_challenge_audit where action like 'award_%') >= 5, 'every award step is in the audit record');

-- the public page shows the nickname until the guardian allows the first name; never a phone number
create temp table nick as select display_name from public.elimu_learners where id = (select id from a1); grant select on nick to public;
set role anon;
select pg_temp.expect((select (public.elimu_award_champions() -> 0 ->> 'name')) = (select display_name from nick), 'the winner shows by nickname by default');
select pg_temp.expect(position('0733' in public.elimu_award_champions()::text) = 0 and position('2547' in public.elimu_award_champions()::text) = 0, 'no phone number is ever public');
set role authenticated; select pg_temp.as_user('00000000-0000-0000-0000-0000000a5002');
select pg_temp.fails($$select public.elimu_learner_publish_name((select id from a1), true)$$, 'another parent cannot change the consent');
select pg_temp.as_user('00000000-0000-0000-0000-0000000a5001');
select public.elimu_learner_publish_name((select id from a1), true);
set role anon;
select pg_temp.expect((public.elimu_award_champions() -> 0 ->> 'name') = 'Mutua', 'with consent the first name shows');
reset role;

delete from public.elimu_award_winners; delete from public.elimu_competition_awards; delete from public.elimu_prizes;
delete from public.elimu_challenge_entries; delete from public.elimu_challenges where title like 'Test %';
