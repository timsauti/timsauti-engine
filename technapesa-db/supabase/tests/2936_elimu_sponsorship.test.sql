\set QUIET on
create or replace function pg_temp.expect(cond boolean, what text) returns void language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'FAILED: %', what; else raise notice 'ok: %', what; end if; end $$;
-- a real profile cannot be published without verification and consent
do $$ begin insert into public.elimu_sponsor_profiles (display_name, grade, status) values ('Test', 'Grade 8', 'published'); raise exception 'FAILED: unconsented publish'; exception when check_violation then raise notice 'ok: consent required to publish'; end $$;
set role anon;
select pg_temp.expect(jsonb_array_length(public.elimu_sponsor_list()) = 3, 'demo profiles listed while no real profile');
select pg_temp.expect(not (public.elimu_sponsor_list()->0 ? 'internal_notes'), 'no internal notes in public list');
do $$ begin perform 1 from public.elimu_sponsor_profiles limit 1; raise exception 'FAILED: anon table read'; exception when insufficient_privilege then raise notice 'ok: anon cannot read profiles table'; end $$;
select public.elimu_interest_submit('{"kind":"partner","name":"Test Partner","email":"a@b.co","message":"hi"}');
do $$ begin perform public.elimu_interest_submit('{"kind":"sponsor","name":"X"}'); raise exception 'FAILED: no contact'; exception when raise_exception then raise notice 'ok: contact required'; end $$;
do $$ begin perform public.elimu_interest_submit(jsonb_build_object('kind','sponsor','name','X','phone','0700','profile_id',(select (x->>'id') from jsonb_array_elements(public.elimu_sponsor_list()) x limit 1))); raise exception 'FAILED: demo sponsorable'; exception when raise_exception then raise notice 'ok: demo profiles cannot be sponsored'; end $$;
reset role;
insert into public.elimu_sponsor_profiles (display_name, grade, target, status, verified, consent_guardian, consent_date) values ('Real One', 'Grade 9', 5000, 'published', true, true, current_date);
select pg_temp.expect(jsonb_array_length(public.elimu_sponsor_list()) = 1, 'demos hidden once a real profile is published');
insert into public.elimu_support_records (profile_id, kind, amount, detail) select id, 'contribution', 3000, 'test' from public.elimu_sponsor_profiles where display_name = 'Real One';
select pg_temp.expect((select raised from public.elimu_sponsor_profiles where display_name = 'Real One') = 3000, 'raised follows contributions');
set role anon;
do $$ begin perform public.elimu_interest_submit(jsonb_build_object('kind','sponsor','name','X','phone','0700','amount',5000,'profile_id',(select (x->>'id') from jsonb_array_elements(public.elimu_sponsor_list()) x limit 1))); raise exception 'FAILED: over target'; exception when raise_exception then raise notice 'ok: cannot pledge beyond outstanding'; end $$;
reset role;
select pg_temp.expect(exists (select 1 from public.audit_log where entity = 'elimu_sponsor_profiles'), 'profile changes audited');
