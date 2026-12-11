-- Sauti ya Elimu KJSEA guidance: preview before payment, full report only after payment or a free code.
\set QUIET on
create or replace function pg_temp.expect(cond boolean, what text) returns void language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'FAILED: %', what; else raise notice 'ok: %', what; end if; end $$;
create or replace function pg_temp.fails(q text, what text) returns void language plpgsql as $$
begin begin execute q; exception when others then raise notice 'ok: %', what; return; end; raise exception 'FAILED: %', what; end $$;
select pg_temp.expect((select count(*) from public.elimu_combinations) = 142, 'all 142 official combinations are loaded');
select pg_temp.expect((public.elimu_price_list() -> 'kjsea_report' ->> 'amount')::int = 50, 'KJSEA report price is 50 from the price table');
set role anon;
create temp table r1 as select public.elimu_kjsea_start('{"name":"Test Learner","year":2026,"levels":{"english":"ME1","kiswahili":"ME2","mathematics":"EE1","integrated_science":"EE2","agriculture":"ME1","social_studies":"ME2","pre_technical":"EE2","creative_arts":"AE1","religious":"ME2"},"pathways":{"stem":62,"social":48,"arts":31},"interests":["engineering","science_technology"],"county":"Machakos","boarding":"Boarding"}'::jsonb)::jsonb j;
select pg_temp.expect((select j #>> '{result,recommended,0}' from r1) = 'STEM', 'the highest official indicator (STEM 62) leads');
select pg_temp.expect((select jsonb_array_length(j #> '{result,recommended}') from r1) = 1, 'a pathway 14 points behind is not recommended');
select pg_temp.expect((select jsonb_array_length(j #> '{result,combinations}') from r1) = 2, 'the preview shows only two combinations');
select pg_temp.expect((select j #> '{result,schools}' from r1) is null, 'the preview hides the schools list');
select pg_temp.expect((select (j #>> '{result,counts,combinations}')::int from r1) = 8, 'the full report holds eight combinations');
select pg_temp.expect((select j #>> '{result,combinations,0,code}' from r1) like 'ST%', 'combinations come from the STEM list');
select pg_temp.fails($$select public.elimu_report_paid((select j ->> 'ref' from r1), 'success', 5000, 'KES', 'x')$$, 'visitors cannot mark a report paid');
select pg_temp.fails($$select public.elimu_kjsea_analyse('{}'::jsonb)$$, 'visitors cannot run the engine directly');
select pg_temp.fails($$select public.elimu_kjsea_start('{"name":"A B","levels":{"english":"ME1"}}'::jsonb)$$, 'too few learning areas is refused');
select pg_temp.fails($$select public.elimu_kjsea_start('{"name":"A B","levels":{"english":"ME1","kiswahili":"ME2","mathematics":"EE1","integrated_science":"EE2","agriculture":"ME1"},"pathways":{"stem":80,"social":1,"arts":1}}'::jsonb)$$, 'an indicator above 75 is refused');
reset role;
select pg_temp.expect(public.elimu_report_paid((select j ->> 'ref' from r1), 'success', 4000, 'KES', 'x') = 'unpaid', 'a short payment does not unlock');
select pg_temp.expect(public.elimu_report_paid((select j ->> 'ref' from r1), 'success', 5000, 'KES', 'x') = 'paid', 'a full payment unlocks');
set role anon;
select pg_temp.expect((select (public.elimu_report_get((select j ->> 'ref' from r1))::jsonb #> '{result,combinations}') from r1 limit 1) is not null and jsonb_array_length(public.elimu_report_get((select j ->> 'ref' from r1))::jsonb #> '{result,combinations}') = 8, 'after payment the full report is returned');
create temp table r2 as select public.elimu_kjsea_start('{"name":"No Slip","levels":{"english":"EE1","kiswahili":"EE2","mathematics":"AE1","integrated_science":"AE2","social_studies":"EE1","religious":"ME1"}}'::jsonb)::jsonb j;
select pg_temp.expect((select j #>> '{result,official_indicators}' from r2) = 'false', 'without slip indicators the report says they are unofficial');
select pg_temp.expect((select j #>> '{result,recommended,0}' from r2) = 'Social Sciences', 'language and humanities strengths point to Social Sciences');
reset role;
insert into public.elimu_free_codes (code, uses_left) values ('FREE1234', 1);
set role anon;
select pg_temp.expect((public.elimu_free_unlock((select j ->> 'ref' from r2), 'free-1234')::jsonb ->> 'status') = 'free', 'a free code unlocks the report');
select pg_temp.fails($$select public.elimu_free_unlock((select j ->> 'ref' from r1), 'FREE1234')$$, 'a used free code cannot be reused');
reset role;
delete from public.elimu_guidance_reports; delete from public.elimu_free_codes;
