\set QUIET on
create or replace function pg_temp.expect(cond boolean, what text) returns void language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'FAILED: %', what; else raise notice 'ok: %', what; end if; end $$;
select pg_temp.expect(public.training_phone('0712 345 678') = '254712345678', 'phone normalised');
select pg_temp.expect(public.training_phone('+254 112 345 678') = '254112345678', 'phone with code normalised');
set role anon;
select pg_temp.expect((public.training_session_public('kebirigo-mental-health') ->> 'client') = 'Kebirigo Tea Factory', 'public session readable');
select pg_temp.expect((public.training_register('kebirigo-mental-health', 'Test Person', '0700 000 001', 'Factory', '', 'female') ->> 'already') = 'false', 'can register');
select pg_temp.expect((public.training_register('kebirigo-mental-health', 'Test Person', '254700000001') ->> 'already') = 'true', 'duplicate registration detected');
do $$ begin perform public.training_register('kebirigo-mental-health', 'Bad Phone', '12345'); raise exception 'FAILED: bad phone'; exception when raise_exception then if sqlerrm like 'FAILED%' then raise; end if; raise notice 'ok: bad phone rejected'; end $$;
select pg_temp.expect((public.training_my_certificate('kebirigo-mental-health', '0700000001') ->> 'status') = 'no_evaluation', 'no certificate before evaluation');
do $$ begin perform public.training_evaluate('kebirigo-mental-health', '0799999999', '{"content":5,"facilitator":5,"methods":5,"time":5,"venue":5,"overall":5}', '', '', '', true); raise exception 'FAILED: unregistered evaluation'; exception when raise_exception then if sqlerrm like 'FAILED%' then raise; end if; raise notice 'ok: unregistered cannot evaluate'; end $$;
do $$ begin perform public.training_evaluate('kebirigo-mental-health', '0700000001', '{"content":5}', '', '', '', true); raise exception 'FAILED: partial ratings'; exception when raise_exception then if sqlerrm like 'FAILED%' then raise; end if; raise notice 'ok: every rating required'; end $$;
select pg_temp.expect((public.training_evaluate('kebirigo-mental-health', '0700000001', '{"content":5,"facilitator":4,"methods":5,"time":3,"venue":4,"overall":5}', 'a', 'b', 'c', true) ->> 'ok') = 'true', 'can evaluate');
select pg_temp.expect((public.training_my_certificate('kebirigo-mental-health', '0700000001') ->> 'status') = 'pending', 'certificate waits for approval');
do $$ begin perform public.training_admin_sessions(); raise exception 'FAILED: anon admin'; exception when insufficient_privilege or raise_exception then if sqlerrm like 'FAILED%' then raise; end if; raise notice 'ok: anon cannot use admin'; end $$;
do $$ begin perform 1 from public.training_participants; raise exception 'FAILED: anon table read'; exception when insufficient_privilege then raise notice 'ok: anon cannot read participants'; end $$;
reset role;
update public.training_certificates set approved = true;
select pg_temp.expect((public.training_my_certificate('kebirigo-mental-health', '0700000001') ->> 'status') = 'ready', 'approved certificate ready');
select pg_temp.expect((public.training_certificate((public.training_my_certificate('kebirigo-mental-health', '0700000001') ->> 'code')) ->> 'name') = 'Test Person', 'certificate verifies');
select pg_temp.expect(public.training_certificate('NOPE-NOPE') is null, 'unknown code not verified');
delete from public.training_certificates where participant_id in (select id from public.training_participants where phone = '254700000001');
delete from public.training_evaluations where participant_id in (select id from public.training_participants where phone = '254700000001');
delete from public.training_participants where phone = '254700000001';
