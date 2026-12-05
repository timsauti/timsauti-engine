\set QUIET on
create or replace function pg_temp.expect(cond boolean, what text) returns void language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'FAILED: %', what; else raise notice 'ok: %', what; end if; end $$;
select pg_temp.expect(public.elimu_no_contact('How do I find the area of a triangle?'), 'normal question allowed');
select pg_temp.expect(not public.elimu_no_contact('call me on 0712 345 678 please'), 'phone number blocked');
select pg_temp.expect(not public.elimu_no_contact('email me at kid@example.com'), 'email blocked');
select pg_temp.expect(not public.elimu_no_contact('see https://bit.ly/x'), 'link blocked');
set role anon;
do $$ begin perform public.elimu_ask(null, null, null, 'What is a prime number exactly?'); raise exception 'FAILED: anonymous ask'; exception when raise_exception then raise notice 'ok: must log in to ask'; end $$;
do $$ begin perform public.elimu_teacher_queue(); raise exception 'FAILED: anon queue'; exception when insufficient_privilege or raise_exception then raise notice 'ok: anon cannot see teacher queue'; end $$;
do $$ begin perform public.elimu_child_report('00000000-0000-0000-0000-000000000000'); raise exception 'FAILED: anon child report'; exception when insufficient_privilege or raise_exception then raise notice 'ok: anon cannot read a child report'; end $$;
reset role;
select pg_temp.expect(exists (select 1 from public.role_permissions where role = 'teacher' and permission = 'elimu.answer'), 'teacher role can answer');
