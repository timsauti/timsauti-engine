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
-- KCSE guidance
select pg_temp.expect((public.elimu_price_list() -> 'kcse_report' ->> 'active')::boolean = false, 'KCSE report is off until verified programmes exist');
update public.elimu_prices set active = true where product = 'kcse_report';
insert into public.elimu_kcse_programmes (code, name, institution, level, cluster, field, min_mean, subject_req, cutoffs, cycle, source, obtained_on, verified_on, approved) values
 ('T001', 'Test Bachelor of Engineering', 'Test University', 'Degree', 9, 'engineering', 'C+', '[{"subject":"Mathematics","min":"C+"},{"subject":"Physics","min":"C+"}]', '{"2025": 40.5}', '2025', 'test', current_date, current_date, true),
 ('T002', 'Test Bachelor of Arts', 'Test University', 'Degree', 3, 'education', 'C+', '[{"subject":"English","min":"B"}]', '{"2025": 30.1}', '2025', 'test', current_date, current_date, true),
 ('T003', 'Test Unapproved Diploma', 'Test College', 'Diploma', null, null, 'C-', '[]', '{}', '2025', 'test', current_date, current_date, false);
set role anon;
create temp table k1 as select public.elimu_kcse_start('{"name":"Test Candidate","year":2026,"grades":{"English":"B-","Kiswahili":"C+","Mathematics":"B","Biology":"C","Chemistry":"C+","Physics":"B-","Geography":"B","Business Studies":"C"},"cluster_points":{"9":"41.2"},"interests":["engineering"]}'::jsonb)::jsonb j;
select pg_temp.expect((select j #>> '{result,mean_grade}' from k1) = 'B-', 'KCSE mean grade from the KNEC seven subjects (54 points = B-)');
select pg_temp.expect((select (j #>> '{result,total_points}')::int from k1) = 54, 'total points use English, Kiswahili, Mathematics, two best sciences, best humanity, best other');
select pg_temp.expect((select (j #>> '{result,counts,programmes}')::int from k1) = 1, 'only approved programmes whose subject requirements are met are listed');
select pg_temp.expect((select j #>> '{result,programmes,0,compare}' from k1) = 'above', 'official cluster points above the last cut off are compared, not calculated');
select pg_temp.fails($$select public.elimu_kcse_start('{"name":"A B","grades":{"English":"A","Kiswahili":"A"}}'::jsonb)$$, 'KCSE needs the compulsory subjects');
select pg_temp.fails($$select public.elimu_kcse_start('{"name":"A B","grades":{"English":"A","Kiswahili":"A","Mathematics":"A","Biology":"A","Chemistry":"A","Physics":"A","Geography":"A"},"cluster_points":{"9":"60"}}'::jsonb)$$, 'cluster points above 48 are refused');
reset role;
delete from public.elimu_guidance_reports; delete from public.elimu_kcse_programmes;
-- CV Maker
set role anon;
create temp table c1 as select public.elimu_cv_start('{"name":"Jane Test","experience":[{"title":"Clerk","org":"Test Ltd","points":["filed things"]}],"education":[],"skills":["Excel"]}'::jsonb)::jsonb j;
select pg_temp.expect((select j ->> 'amount' from c1)::int = 50 and (select j ->> 'product' from c1) = 'cv_basic', 'a CV costs the cv_basic price');
create temp table c2 as select public.elimu_cv_start('{"name":"Jane Test","experience":[],"education":[]}'::jsonb, repeat('We are hiring an accounts assistant with Excel skills. ', 3))::jsonb j;
select pg_temp.expect((select j ->> 'amount' from c2)::int = 100, 'a new CV with a job application costs both prices');
select pg_temp.fails($$select public.elimu_cv_save((select j ->> 'ref' from c1), '{"x":1}')$$, 'visitors cannot write CV documents');
select pg_temp.fails($$select public.elimu_cv_start('{"name":"Jane"}'::jsonb, null, (select j ->> 'ref' from c1))$$, 'an unpaid CV cannot be reused');
reset role;
update public.elimu_guidance_reports set status = 'paid' where ref = (select j ->> 'ref' from c1);
set role anon;
select pg_temp.expect((public.elimu_cv_start('{}'::jsonb, repeat('We are hiring a clerk who is careful with records and filing. ', 3), (select j ->> 'ref' from c1))::jsonb ->> 'amount')::int = 50, 'a saved paid CV is reused for a new job at the add on price only');
reset role;
delete from public.elimu_guidance_reports;
-- CV preview before payment: partial only
set role anon;
create temp table c3 as select public.elimu_cv_start('{"name":"Jane Test","experience":[{"title":"Clerk","org":"Test Ltd","points":["a","b","c"]}],"education":[],"skills":["S1","S2","S3","S4","S5","S6"]}'::jsonb)::jsonb j;
reset role;
select public.elimu_cv_save((select j ->> 'ref' from c3), '{"cv":{"name":"Jane Test","experience":[{"title":"Clerk","org":"Test Ltd","points":["A one","B two","C three"]}],"skills":["S1","S2","S3","S4","S5","S6"],"referees":[{"name":"R"}]},"cover_letter":["p1","p2","p3"]}');
set role anon;
create temp table c4 as select public.elimu_report_get((select j ->> 'ref' from c3))::jsonb j;
select pg_temp.expect((select jsonb_array_length(j #> '{result,cv,experience,0,points}') from c4) = 1 and (select (j #>> '{result,cv,experience,0,hidden}')::int from c4) = 2, 'unpaid preview sends only the first duty point');
select pg_temp.expect((select jsonb_array_length(j #> '{result,cv,skills}') from c4) = 4 and (select jsonb_array_length(j #> '{result,cv,referees}') from c4) = 0, 'unpaid preview holds back skills and referees');
select pg_temp.expect((select jsonb_array_length(j #> '{result,cover_letter}') from c4) = 1 and (select (j #>> '{result,letter_hidden}')::int from c4) = 2, 'unpaid preview sends only the first cover letter paragraph');
reset role;
update public.elimu_guidance_reports set status = 'paid' where ref = (select j ->> 'ref' from c3);
select pg_temp.expect(jsonb_array_length(public.elimu_report_get((select j ->> 'ref' from c3))::jsonb #> '{result,cv,experience,0,points}') = 3, 'after payment the full CV is released');
delete from public.elimu_guidance_reports;
