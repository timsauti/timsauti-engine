-- Sauti ya Elimu paid guidance tools, product 1: KJSEA Pathway and Senior School Guidance (owner's master brief, 11 Dec 2026).
-- Learning stays free. Personalised reports cost a small fee set centrally in elimu_prices (never hardcoded).
-- The tool reads the OFFICIAL pathway indicators (0 to 75) from the KJSEA results slip as the main evidence; it never invents a pathway score.

-- ---------- Prices (one place, editable by staff) ----------
create table public.elimu_prices (
  product text primary key check (product ~ '^[a-z0-9_]{3,40}$'),
  label text not null, amount_kes int not null check (amount_kes between 0 and 100000), active boolean not null default true, updated_at timestamptz not null default now()
);
alter table public.elimu_prices enable row level security;
insert into public.elimu_prices (product, label, amount_kes) values
  ('kjsea_report', 'KJSEA Pathway and Senior School Guidance report', 50),
  ('kcse_report', 'KCSE Course Eligibility and KUCCPS Guidance report', 50),
  ('cv_basic', 'Professional CV, created or improved', 50),
  ('cv_job', 'Job specific CV and cover letter for one advertised position', 50);
create or replace function public.elimu_price_list() returns json language sql stable security definer set search_path = public as $$
  select coalesce(json_object_agg(product, json_build_object('label', label, 'amount', amount_kes, 'active', active)), '{}'::json) from elimu_prices $$;
grant execute on function public.elimu_price_list() to anon, authenticated;

-- ---------- Official subject combinations (Ministry of Education codes) ----------
create table public.elimu_combinations (
  code text primary key check (code ~ '^(ST|SS|AS)[0-9]{4}$'),
  pathway text not null check (pathway in ('STEM', 'Social Sciences', 'Arts and Sports Science')),
  track text not null, subjects text[] not null check (array_length(subjects, 1) = 3),
  source text not null default 'Ministry of Education list of Senior School pathways, tracks and subject combinations (copy published by Education News Hub, September 2026)',
  verified_on date not null default date '2026-12-11', active boolean not null default true
);
alter table public.elimu_combinations enable row level security;
insert into public.elimu_combinations (code, pathway, track, subjects) values
('AS1001', 'Arts and Sports Science', 'Arts', array['Arabic', 'Fine Arts', 'Theatre & Film']),
('AS1004', 'Arts and Sports Science', 'Arts', array['Computer Studies', 'Fine Arts', 'Theatre & Film']),
('AS1005', 'Arts and Sports Science', 'Arts', array['Christian Religious Education', 'Fine Arts', 'Theatre & Film']),
('AS1006', 'Arts and Sports Science', 'Arts', array['Fine Arts', 'Islamic Religious Education', 'Theatre & Film']),
('AS1007', 'Arts and Sports Science', 'Arts', array['Fine Arts', 'Hindu Religious Education', 'Theatre & Film']),
('AS1008', 'Arts and Sports Science', 'Arts', array['Fasihi ya Kiswahili', 'Fine Arts', 'Theatre & Film']),
('AS1009', 'Arts and Sports Science', 'Arts', array['Fine Arts', 'French', 'Theatre & Film']),
('AS1010', 'Arts and Sports Science', 'Arts', array['Fine Arts', 'General Science', 'Theatre & Film']),
('AS1012', 'Arts and Sports Science', 'Arts', array['Fine Arts', 'German', 'Theatre & Film']),
('AS1013', 'Arts and Sports Science', 'Arts', array['Fine Arts', 'History & Citizenship', 'Theatre & Film']),
('AS1014', 'Arts and Sports Science', 'Arts', array['Fine Arts', 'Literature in English', 'Theatre & Film']),
('AS1015', 'Arts and Sports Science', 'Arts', array['Fine Arts', 'Mandarin Chinese', 'Theatre & Film']),
('AS1018', 'Arts and Sports Science', 'Arts', array['Arabic', 'Fine Arts', 'Music & Dance']),
('AS1020', 'Arts and Sports Science', 'Arts', array['Business Studies', 'Fine Arts', 'Music & Dance']),
('AS1021', 'Arts and Sports Science', 'Arts', array['Computer Studies', 'Fine Arts', 'Music & Dance']),
('AS1022', 'Arts and Sports Science', 'Arts', array['Christian Religious Education', 'Fine Arts', 'Music & Dance']),
('AS1023', 'Arts and Sports Science', 'Arts', array['Fine Arts', 'Islamic Religious Education', 'Music & Dance']),
('AS1024', 'Arts and Sports Science', 'Arts', array['Fine Arts', 'Hindu Religious Education', 'Music & Dance']),
('AS1026', 'Arts and Sports Science', 'Arts', array['Fine Arts', 'French', 'Music & Dance']),
('AS1027', 'Arts and Sports Science', 'Arts', array['Fine Arts', 'General Science', 'Music & Dance']),
('AS1029', 'Arts and Sports Science', 'Arts', array['Fine Arts', 'German', 'Music & Dance']),
('AS1030', 'Arts and Sports Science', 'Arts', array['Fine Arts', 'History & Citizenship', 'Music & Dance']),
('AS1032', 'Arts and Sports Science', 'Arts', array['Fine Arts', 'Mandarin Chinese', 'Music & Dance']),
('AS2031', 'Arts and Sports Science', 'Sports', array['Fasihi ya Kiswahili', 'Sports & Recreation', 'Theatre & Film']),
('AS2032', 'Arts and Sports Science', 'Sports', array['Arabic', 'Sports & Recreation', 'Theatre & Film']),
('AS2033', 'Arts and Sports Science', 'Sports', array['Mandarin Chinese', 'Sports & Recreation', 'Theatre & Film']),
('AS2034', 'Arts and Sports Science', 'Sports', array['French', 'Sports & Recreation', 'Theatre & Film']),
('AS2035', 'Arts and Sports Science', 'Sports', array['German', 'Sports & Recreation', 'Theatre & Film']),
('AS2036', 'Arts and Sports Science', 'Sports', array['Media Technology', 'Sports & Recreation', 'Theatre & Film']),
('AS2037', 'Arts and Sports Science', 'Sports', array['Marine & Fisheries', 'Sports & Recreation', 'Theatre & Film']),
('AS2038', 'Arts and Sports Science', 'Sports', array['General Science', 'Sports & Recreation', 'Theatre & Film']),
('AS2039', 'Arts and Sports Science', 'Sports', array['Computer Studies', 'Fine Arts', 'Sports & Recreation']),
('AS2040', 'Arts and Sports Science', 'Sports', array['Fine Arts', 'Marine & Fisheries', 'Sports & Recreation']),
('AS2041', 'Arts and Sports Science', 'Sports', array['Fine Arts', 'Geography', 'Sports & Recreation']),
('AS2042', 'Arts and Sports Science', 'Sports', array['Fine Arts', 'History & Citizenship', 'Sports & Recreation']),
('AS2043', 'Arts and Sports Science', 'Sports', array['Business Studies', 'Fine Arts', 'Sports & Recreation']),
('AS2044', 'Arts and Sports Science', 'Sports', array['Fine Arts', 'General Science', 'Sports & Recreation']),
('AS2045', 'Arts and Sports Science', 'Sports', array['Fine Arts', 'Home Science', 'Sports & Recreation']),
('AS2046', 'Arts and Sports Science', 'Sports', array['General Science', 'Music & Dance', 'Sports & Recreation']),
('AS2047', 'Arts and Sports Science', 'Sports', array['Literature in English', 'Music & Dance', 'Sports & Recreation']),
('AS2048', 'Arts and Sports Science', 'Sports', array['Fasihi ya Kiswahili', 'Music & Dance', 'Sports & Recreation']),
('AS2049', 'Arts and Sports Science', 'Sports', array['Arabic', 'Music & Dance', 'Sports & Recreation']),
('AS2050', 'Arts and Sports Science', 'Sports', array['Mandarin Chinese', 'Music & Dance', 'Sports & Recreation']),
('AS2051', 'Arts and Sports Science', 'Sports', array['French', 'Music & Dance', 'Sports & Recreation']),
('AS2052', 'Arts and Sports Science', 'Sports', array['German', 'Music & Dance', 'Sports & Recreation']),
('AS2055', 'Arts and Sports Science', 'Sports', array['Home Science', 'Music & Dance', 'Sports & Recreation']),
('SS1001', 'Social Sciences', 'Languages and Literature', array['French', 'Indigenous Language', 'Literature in English']),
('SS1002', 'Social Sciences', 'Languages and Literature', array['Fasihi ya Kiswahili', 'Indigenous Language', 'Literature in English']),
('SS1006', 'Social Sciences', 'Languages and Literature', array['Arabic', 'Computer Studies', 'French']),
('SS1007', 'Social Sciences', 'Languages and Literature', array['Indigenous Language', 'Islamic Religious Education', 'Literature in English']),
('SS1011', 'Social Sciences', 'Languages and Literature', array['Arabic', 'French', 'Hindu Religious Education']),
('SS1014', 'Social Sciences', 'Languages and Literature', array['Arabic', 'French', 'General Science']),
('SS1022', 'Social Sciences', 'Languages and Literature', array['Fasihi ya Kiswahili', 'Indigenous Language', 'Mandarin Chinese']),
('SS1025', 'Social Sciences', 'Languages and Literature', array['Fasihi ya Kiswahili', 'German', 'Indigenous Language']),
('SS1029', 'Social Sciences', 'Languages and Literature', array['Fasihi ya Kiswahili', 'General Science', 'Indigenous Language']),
('SS1036', 'Social Sciences', 'Languages and Literature', array['Fasihi ya Kiswahili', 'Hindu Religious Education', 'Indigenous Language']),
('SS1038', 'Social Sciences', 'Languages and Literature', array['Fasihi ya Kiswahili', 'Indigenous Language', 'Islamic Religious Education']),
('SS1040', 'Social Sciences', 'Languages and Literature', array['Computer Studies', 'Fasihi ya Kiswahili', 'Indigenous Language']),
('SS1043', 'Social Sciences', 'Languages and Literature', array['Arabic', 'Fasihi ya Kiswahili', 'Indigenous Language']),
('SS1050', 'Social Sciences', 'Languages and Literature', array['French', 'German', 'Islamic Religious Education']),
('SS1051', 'Social Sciences', 'Languages and Literature', array['French', 'Geography', 'German']),
('SS1055', 'Social Sciences', 'Languages and Literature', array['French', 'Geography', 'Mandarin Chinese']),
('SS1060', 'Social Sciences', 'Languages and Literature', array['General Science', 'Indigenous Language', 'Literature in English']),
('SS1065', 'Social Sciences', 'Languages and Literature', array['German', 'Indigenous Language', 'Literature in English']),
('SS1068', 'Social Sciences', 'Languages and Literature', array['Indigenous Language', 'Literature in English', 'Mandarin Chinese']),
('SS1077', 'Social Sciences', 'Languages and Literature', array['Christian Religious Education', 'French', 'Mandarin Chinese']),
('SS1079', 'Social Sciences', 'Languages and Literature', array['French', 'Hindu Religious Education', 'Mandarin Chinese']),
('SS1080', 'Social Sciences', 'Languages and Literature', array['Business Studies', 'Fasihi ya Kiswahili', 'Literature in English']),
('SS2002', 'Social Sciences', 'Humanities and Business Studies', array['Business Studies', 'German', 'Hindu Religious Education']),
('SS2003', 'Social Sciences', 'Humanities and Business Studies', array['Business Studies', 'German', 'Islamic Religious Education']),
('SS2004', 'Social Sciences', 'Humanities and Business Studies', array['Geography', 'History & Citizenship', 'Literature in English']),
('SS2013', 'Social Sciences', 'Humanities and Business Studies', array['General Science', 'Geography', 'History & Citizenship']),
('SS2019', 'Social Sciences', 'Humanities and Business Studies', array['Christian Religious Education', 'Geography', 'History & Citizenship']),
('SS2024', 'Social Sciences', 'Humanities and Business Studies', array['Computer Studies', 'Geography', 'History & Citizenship']),
('SS2033', 'Social Sciences', 'Humanities and Business Studies', array['Computer Studies', 'Geography', 'Islamic Religious Education']),
('SS2041', 'Social Sciences', 'Humanities and Business Studies', array['General Science', 'Geography', 'Hindu Religious Education']),
('SS2042', 'Social Sciences', 'Humanities and Business Studies', array['General Science', 'Geography', 'Islamic Religious Education']),
('SS2050', 'Social Sciences', 'Humanities and Business Studies', array['Christian Religious Education', 'Geography', 'Mandarin Chinese']),
('SS2057', 'Social Sciences', 'Humanities and Business Studies', array['Arabic', 'Christian Religious Education', 'History & Citizenship']),
('SS2061', 'Social Sciences', 'Humanities and Business Studies', array['Business Studies', 'Geography', 'Literature in English']),
('SS2065', 'Social Sciences', 'Humanities and Business Studies', array['Business Studies', 'Geography', 'Indigenous Language']),
('SS2071', 'Social Sciences', 'Humanities and Business Studies', array['Fasihi ya Kiswahili', 'Hindu Religious Education', 'History & Citizenship']),
('SS2092', 'Social Sciences', 'Humanities and Business Studies', array['Geography', 'History & Citizenship', 'Mandarin Chinese']),
('SS2099', 'Social Sciences', 'Humanities and Business Studies', array['Business Studies', 'German', 'History & Citizenship']),
('SS2100', 'Social Sciences', 'Humanities and Business Studies', array['Business Studies', 'History & Citizenship', 'Literature in English']),
('SS2101', 'Social Sciences', 'Humanities and Business Studies', array['Business Studies', 'History & Citizenship', 'Mandarin Chinese']),
('SS2110', 'Social Sciences', 'Humanities and Business Studies', array['Business Studies', 'Fasihi ya Kiswahili', 'Islamic Religious Education']),
('SS2112', 'Social Sciences', 'Humanities and Business Studies', array['Business Studies', 'Christian Religious Education', 'French']),
('SS2115', 'Social Sciences', 'Humanities and Business Studies', array['Business Studies', 'Christian Religious Education', 'General Science']),
('ST1042', 'STEM', 'Pure Sciences', array['Agriculture', 'Biology', 'Chemistry']),
('ST1043', 'STEM', 'Pure Sciences', array['Aviation', 'Biology', 'Chemistry']),
('ST1044', 'STEM', 'Pure Sciences', array['Biology', 'Building & Construction', 'Chemistry']),
('ST1045', 'STEM', 'Pure Sciences', array['Biology', 'Business Studies', 'Chemistry']),
('ST1046', 'STEM', 'Pure Sciences', array['Biology', 'Chemistry', 'Computer Studies']),
('ST1048', 'STEM', 'Pure Sciences', array['Biology', 'Chemistry', 'Physics']),
('ST1049', 'STEM', 'Pure Sciences', array['Chemistry', 'Physics', 'Wood Work']),
('ST2007', 'STEM', 'Applied Sciences', array['Business Studies', 'Computer Studies', 'Physics']),
('ST2009', 'STEM', 'Applied Sciences', array['Business Studies', 'Computer Studies', 'Wood Work']),
('ST2017', 'STEM', 'Applied Sciences', array['Computer Studies', 'Geography', 'Metal Work']),
('ST2019', 'STEM', 'Applied Sciences', array['Computer Studies', 'Home Science', 'Wood Work']),
('ST2020', 'STEM', 'Applied Sciences', array['Aviation', 'Computer Studies', 'Home Science']),
('ST2024', 'STEM', 'Applied Sciences', array['Chemistry', 'Computer Studies', 'Home Science']),
('ST2045', 'STEM', 'Applied Sciences', array['Agriculture', 'Building & Construction', 'Business Studies']),
('ST2047', 'STEM', 'Applied Sciences', array['Agriculture', 'Business Studies', 'Computer Studies']),
('ST2048', 'STEM', 'Applied Sciences', array['Agriculture', 'Business Studies', 'Electricity']),
('ST2049', 'STEM', 'Applied Sciences', array['Agriculture', 'Business Studies', 'General Science']),
('ST2056', 'STEM', 'Applied Sciences', array['Agriculture', 'Aviation', 'Computer Studies']),
('ST2058', 'STEM', 'Applied Sciences', array['Agriculture', 'Building & Construction', 'Computer Studies']),
('ST2059', 'STEM', 'Applied Sciences', array['Agriculture', 'Chemistry', 'Computer Studies']),
('ST2060', 'STEM', 'Applied Sciences', array['Agriculture', 'Computer Studies', 'Electricity']),
('ST2067', 'STEM', 'Applied Sciences', array['Agriculture', 'Computer Studies', 'Physics']),
('ST2070', 'STEM', 'Applied Sciences', array['Agriculture', 'Aviation', 'Geography']),
('ST2075', 'STEM', 'Applied Sciences', array['Agriculture', 'Geography', 'Physics']),
('ST2083', 'STEM', 'Applied Sciences', array['Agriculture', 'Building & Construction', 'Home Science']),
('ST2090', 'STEM', 'Applied Sciences', array['Agriculture', 'Home Science', 'Marine & Fisheries']),
('ST2092', 'STEM', 'Applied Sciences', array['Agriculture', 'Home Science', 'Metal Work']),
('ST2095', 'STEM', 'Applied Sciences', array['Agriculture', 'Home Science', 'Wood Work']),
('ST2096', 'STEM', 'Applied Sciences', array['Aviation', 'Business Studies', 'Computer Studies']),
('ST2097', 'STEM', 'Applied Sciences', array['Biology', 'Business Studies', 'Computer Studies']),
('ST3006', 'STEM', 'Technical Studies', array['Computer Studies', 'Electricity', 'Geography']),
('ST3008', 'STEM', 'Technical Studies', array['Electricity', 'General Science', 'Home Science']),
('ST3011', 'STEM', 'Technical Studies', array['General Science', 'Media Technology', 'Power Mechanics']),
('ST3013', 'STEM', 'Technical Studies', array['Biology', 'Geography', 'Power Mechanics']),
('ST3015', 'STEM', 'Technical Studies', array['Chemistry', 'Geography', 'Power Mechanics']),
('ST3022', 'STEM', 'Technical Studies', array['Electricity', 'Geography', 'Marine & Fisheries']),
('ST3038', 'STEM', 'Technical Studies', array['Business Studies', 'Physics', 'Wood Work']),
('ST3044', 'STEM', 'Technical Studies', array['Computer Studies', 'General Science', 'Marine & Fisheries']),
('ST3050', 'STEM', 'Technical Studies', array['General Science', 'Marine & Fisheries', 'Media Technology']),
('ST3053', 'STEM', 'Technical Studies', array['General Science', 'Media Technology', 'Wood Work']),
('ST3054', 'STEM', 'Technical Studies', array['Chemistry', 'Geography', 'Marine & Fisheries']),
('ST3065', 'STEM', 'Technical Studies', array['Biology', 'Business Studies', 'Media Technology']),
('ST3068', 'STEM', 'Technical Studies', array['Business Studies', 'Geography', 'Media Technology']),
('ST3074', 'STEM', 'Technical Studies', array['Computer Studies', 'General Science', 'Media Technology']),
('ST3082', 'STEM', 'Technical Studies', array['Geography', 'Media Technology', 'Physics']),
('ST3084', 'STEM', 'Technical Studies', array['Biology', 'Business Studies', 'Metal Work']),
('ST3089', 'STEM', 'Technical Studies', array['Business Studies', 'Marine & Fisheries', 'Metal Work']),
('ST3091', 'STEM', 'Technical Studies', array['Business Studies', 'Media Technology', 'Metal Work']),
('ST3105', 'STEM', 'Technical Studies', array['Geography', 'Metal Work', 'Physics']),
('ST3107', 'STEM', 'Technical Studies', array['Business Studies', 'Chemistry', 'Power Mechanics']),
('ST3118', 'STEM', 'Technical Studies', array['General Science', 'Marine & Fisheries', 'Power Mechanics']),
('ST3120', 'STEM', 'Technical Studies', array['Aviation', 'Geography', 'Media Technology']),
('ST3121', 'STEM', 'Technical Studies', array['Aviation', 'Geography', 'Physics']);

-- ---------- Senior schools (staff load verified data; nothing is guessed) ----------
create table public.elimu_schools (
  id bigint generated always as identity primary key,
  name text not null, code text, county text not null, subcounty text, category text, gender text, boarding text check (boarding is null or boarding in ('Day', 'Boarding', 'Day and Boarding')),
  ownership text check (ownership is null or ownership in ('Public', 'Private')), pathways text[] not null default '{}', combinations text[] not null default '{}',
  facilities text, accessibility text, source text not null, verified_on date not null, active boolean not null default true
);
alter table public.elimu_schools enable row level security;
create index elimu_schools_county on public.elimu_schools (lower(county));

-- ---------- Reports and free codes ----------
create table public.elimu_guidance_reports (
  id bigint generated always as identity primary key,
  ref text not null unique, product text not null references public.elimu_prices (product),
  inputs jsonb not null, result jsonb not null, amount_kes int not null,
  status text not null default 'unpaid' check (status in ('unpaid', 'paid', 'free')),
  paystack_ref text, paid_at timestamptz, free_code text, created_at timestamptz not null default now()
);
alter table public.elimu_guidance_reports enable row level security;
create table public.elimu_free_codes (
  code text primary key check (code ~ '^[A-Z0-9]{6,12}$'), note text, uses_left int not null default 1 check (uses_left >= 0), created_at timestamptz not null default now()
);
alter table public.elimu_free_codes enable row level security;

-- ---------- The analysis ----------
-- Transparent rules, shown to the family in the report:
-- 1. Pathways are ranked by the OFFICIAL pathway indicators from the results slip (0 to 75, higher is stronger). If they were not
--    entered, the report says so and gives only an indication from subject levels, clearly labelled as unofficial.
-- 2. A subject combination's fit = the average KJSEA points (1 to 8) of the Grade 9 learning areas each of its subjects builds on,
--    plus 1 for each subject linked to an interest the learner chose. Only combinations in the recommended pathways are listed.
-- 3. Schools come only from verified records: offering a recommended combination (3), the recommended pathway (2), preferred county (2),
--    day or boarding preference (1). Records show the date they were verified.
create or replace function public.elimu_kjsea_analyse(p jsonb) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  lv constant jsonb := '{"EE1":8,"EE2":7,"ME1":6,"ME2":5,"AE1":4,"AE2":3,"BE1":2,"BE2":1}';
  areas constant jsonb := '{"english":"English","kiswahili":"Kiswahili or Kenya Sign Language","mathematics":"Mathematics","integrated_science":"Integrated Science","agriculture":"Agriculture","social_studies":"Social Studies","pre_technical":"Pre-Technical Studies","creative_arts":"Creative Arts and Sports","religious":"Religious Education"}';
  -- which Grade 9 learning areas each senior school subject builds on
  base constant jsonb := '{"Biology":["integrated_science","agriculture"],"Chemistry":["integrated_science","mathematics"],"Physics":["integrated_science","mathematics"],"General Science":["integrated_science"],
    "Agriculture":["agriculture","integrated_science"],"Home Science":["agriculture","integrated_science"],"Computer Studies":["pre_technical","mathematics"],"Aviation":["pre_technical","mathematics","integrated_science"],
    "Electricity":["pre_technical","mathematics","integrated_science"],"Power Mechanics":["pre_technical","mathematics"],"Metal Work":["pre_technical"],"Wood Work":["pre_technical"],"Building & Construction":["pre_technical","mathematics"],
    "Media Technology":["pre_technical","creative_arts"],"Marine & Fisheries":["agriculture","integrated_science"],"Business Studies":["mathematics","social_studies"],"Geography":["social_studies","integrated_science"],
    "History & Citizenship":["social_studies"],"Christian Religious Education":["religious"],"Islamic Religious Education":["religious"],"Hindu Religious Education":["religious"],
    "Literature in English":["english"],"Fasihi ya Kiswahili":["kiswahili"],"French":["english","kiswahili"],"German":["english","kiswahili"],"Arabic":["english","kiswahili"],"Mandarin Chinese":["english","kiswahili"],
    "Indigenous Language":["kiswahili","english"],"Fine Arts":["creative_arts"],"Music & Dance":["creative_arts"],"Theatre & Film":["creative_arts","english"],"Sports & Recreation":["creative_arts"]}';
  -- which senior school subjects each interest points to
  intr constant jsonb := '{"science_technology":["Physics","Chemistry","Computer Studies","General Science","Biology"],"engineering":["Physics","Electricity","Power Mechanics","Building & Construction","Metal Work","Aviation"],
    "health":["Biology","Chemistry","Home Science"],"business":["Business Studies","Computer Studies"],"law_governance":["History & Citizenship","Literature in English","Christian Religious Education","Islamic Religious Education"],
    "media":["Media Technology","Literature in English","Theatre & Film","Fasihi ya Kiswahili"],"education":["Literature in English","Fasihi ya Kiswahili","History & Citizenship","Geography"],
    "agriculture_environment":["Agriculture","Geography","Biology","Marine & Fisheries"],"arts":["Fine Arts","Music & Dance","Theatre & Film"],"sports":["Sports & Recreation"],
    "design":["Fine Arts","Wood Work","Metal Work","Building & Construction","Computer Studies"],"languages":["French","German","Arabic","Mandarin Chinese","Literature in English","Fasihi ya Kiswahili","Indigenous Language"]}';
  careers constant jsonb := '{"Pure Sciences":["Medicine, nursing, pharmacy and clinical medicine","Laboratory and research science","Engineering degrees","Veterinary medicine"],
    "Applied Sciences":["Agriculture, agribusiness and food science","Computer science and information technology","Aviation and air transport","Nutrition, hospitality and home economics"],
    "Technical Studies":["Electrical, mechanical and civil engineering technology","Building, construction and quantity surveying","Automotive and power mechanics","Media and broadcast technology"],
    "Languages and Literature":["Journalism, communication and public relations","Teaching and education","Translation, interpretation and foreign service","Writing and publishing"],
    "Humanities and Business Studies":["Law and governance","Business, accounting, banking and finance","Social work, community development and counselling","Teaching, tourism and public administration"],
    "Arts":["Fine art, graphic design and animation","Music, film, theatre and performance","Fashion, interior and product design","Creative and cultural industries"],
    "Sports":["Professional sports and coaching","Physical education teaching","Sports science, fitness and physiotherapy","Sports management and recreation"]}';
  pts jsonb := '{}'; k text; v text; lvls jsonb := '[]'; strong jsonb := '[]'; weak jsonb := '[]';
  ind jsonb := '{}'; have boolean; ranked jsonb; rec text[]; top numeric; picks text[]; ints text[];
  combos jsonb; schools jsonb; v_county text := lower(trim(coalesce(p ->> 'county', ''))); v_board text := coalesce(p ->> 'boarding', '');
begin
  for k, v in select key, upper(value #>> '{}') from jsonb_each(coalesce(p -> 'levels', '{}')) loop
    if areas ? k and lv ? v then
      pts := pts || jsonb_build_object(k, (lv ->> v)::int);
      lvls := lvls || jsonb_build_object('key', k, 'area', areas ->> k, 'level', v, 'points', (lv ->> v)::int);
    end if;
  end loop;
  if jsonb_array_length(lvls) < 5 then raise exception 'Please enter the achievement level for at least five learning areas'; end if;
  select coalesce(jsonb_agg(x order by (x ->> 'points')::int desc), '[]') into strong from jsonb_array_elements(lvls) x where (x ->> 'points')::int >= 6;
  select coalesce(jsonb_agg(x order by (x ->> 'points')::int), '[]') into weak from jsonb_array_elements(lvls) x where (x ->> 'points')::int <= 4;
  ints := array(select jsonb_array_elements_text(coalesce(p -> 'interests', '[]')) limit 4);

  -- official pathway indicators
  have := (p -> 'pathways') is not null and jsonb_typeof(p -> 'pathways') = 'object'
    and coalesce((p #>> '{pathways,stem}') ~ '^\d{1,2}(\.\d+)?$', false) and coalesce((p #>> '{pathways,social}') ~ '^\d{1,2}(\.\d+)?$', false) and coalesce((p #>> '{pathways,arts}') ~ '^\d{1,2}(\.\d+)?$', false);
  if have then
    if greatest((p #>> '{pathways,stem}')::numeric, (p #>> '{pathways,social}')::numeric, (p #>> '{pathways,arts}')::numeric) > 75 then raise exception 'Pathway indicators on the results slip are between 0 and 75'; end if;
    select jsonb_agg(jsonb_build_object('pathway', n, 'score', s) order by s desc) into ranked from (values
      ('STEM', (p #>> '{pathways,stem}')::numeric), ('Social Sciences', (p #>> '{pathways,social}')::numeric), ('Arts and Sports Science', (p #>> '{pathways,arts}')::numeric)) t(n, s);
  else
    -- unofficial indication only: the average points of the learning areas linked to each pathway
    select jsonb_agg(jsonb_build_object('pathway', n, 'score', round(s, 1)) order by s desc) into ranked from (values
      ('STEM', (coalesce((pts->>'mathematics')::numeric,0) + coalesce((pts->>'integrated_science')::numeric,0) + coalesce((pts->>'pre_technical')::numeric,0) + coalesce((pts->>'agriculture')::numeric,0)) / greatest(1, (pts ? 'mathematics')::int + (pts ? 'integrated_science')::int + (pts ? 'pre_technical')::int + (pts ? 'agriculture')::int)),
      ('Social Sciences', (coalesce((pts->>'english')::numeric,0) + coalesce((pts->>'kiswahili')::numeric,0) + coalesce((pts->>'social_studies')::numeric,0) + coalesce((pts->>'religious')::numeric,0)) / greatest(1, (pts ? 'english')::int + (pts ? 'kiswahili')::int + (pts ? 'social_studies')::int + (pts ? 'religious')::int)),
      ('Arts and Sports Science', coalesce((pts->>'creative_arts')::numeric, 0))) t(n, s);
  end if;
  top := (ranked -> 0 ->> 'score')::numeric;
  rec := array(select x ->> 'pathway' from jsonb_array_elements(ranked) x where (x ->> 'score')::numeric >= top - case when have then 8 else 0.75 end);

  -- combinations in the recommended pathways, ranked by fit
  select coalesce(jsonb_agg(c order by (c ->> 'fit')::numeric desc, c ->> 'code'), '[]') into combos from (
    select jsonb_build_object('code', ec.code, 'pathway', ec.pathway, 'track', ec.track, 'subjects', to_jsonb(ec.subjects),
      'fit', round(avg(coalesce((select avg((pts ->> a)::numeric) from jsonb_array_elements_text(base -> s) a where pts ? a), 4)) + count(*) filter (where exists (select 1 from unnest(ints) i where (intr -> i) ? s))::numeric, 2),
      'interest_match', count(*) filter (where exists (select 1 from unnest(ints) i where (intr -> i) ? s))) c, ec.pathway
    from elimu_combinations ec, unnest(ec.subjects) s
    where ec.active and ec.pathway = any (rec) group by ec.code, ec.pathway, ec.track, ec.subjects
  ) z;
  -- keep the best eight per pathway
  select coalesce(jsonb_agg(c order by array_position(rec, c ->> 'pathway'), (c ->> 'fit')::numeric desc), '[]') into combos from (
    select c, row_number() over (partition by c ->> 'pathway' order by (c ->> 'fit')::numeric desc) n from jsonb_array_elements(combos) c) y where n <= 8;
  picks := array(select c ->> 'code' from jsonb_array_elements(combos) c);

  select coalesce(jsonb_agg(sc), '[]') into schools from (
    select jsonb_build_object('name', s.name, 'code', s.code, 'county', s.county, 'subcounty', s.subcounty, 'category', s.category, 'gender', s.gender, 'boarding', s.boarding,
      'ownership', s.ownership, 'offers', to_jsonb(array(select x from unnest(s.combinations) x where x = any (picks))), 'verified_on', s.verified_on, 'source', s.source) sc
    from elimu_schools s where s.active and (s.pathways && rec or s.combinations && picks)
    order by (case when s.combinations && picks then 3 else 0 end) + (case when s.pathways && rec then 2 else 0 end) + (case when v_county <> '' and lower(s.county) = v_county then 2 else 0 end)
           + (case when v_board <> '' and (s.boarding = v_board or s.boarding = 'Day and Boarding') then 1 else 0 end) desc, s.name limit 15) q;

  return jsonb_build_object(
    'name', left(trim(coalesce(p ->> 'name', '')), 80), 'year', coalesce((p ->> 'year')::int, extract(year from now())::int),
    'levels', lvls, 'strengths', strong, 'support', weak, 'official_indicators', have, 'pathways', ranked, 'recommended', to_jsonb(rec),
    'combinations', combos, 'schools', schools, 'interests', to_jsonb(ints),
    'careers', (select coalesce(jsonb_object_agg(t, careers -> t), '{}') from (select distinct c ->> 'track' t from jsonb_array_elements(combos) c) tt),
    'preferences', jsonb_build_object('county', p ->> 'county', 'subcounty', p ->> 'subcounty', 'boarding', p ->> 'boarding', 'ownership', p ->> 'ownership'),
    'sources', jsonb_build_array('KNEC KJSEA results: achievement levels EE1 (8 points) to BE2 (1 point); three pathway indicators from 0 to 75 (60% Grade 9 KJSEA, 20% Grades 7 and 8 school based assessment, 20% KPSEA)',
      'Ministry of Education Senior School pathways, tracks and subject combinations (' || (select count(*) from elimu_combinations where active) || ' combinations, verified ' || (select to_char(max(verified_on), 'DD Mon YYYY') from elimu_combinations) || ')'),
    'generated_at', now());
end $$;
revoke all on function public.elimu_kjsea_analyse(jsonb) from public, anon, authenticated;

-- ---------- Starting, reading and paying for a report ----------
create or replace function public.elimu_kjsea_start(p_inputs jsonb) returns json
language plpgsql security definer set search_path = public as $$
declare r jsonb; ref text; price int;
begin
  if char_length(trim(coalesce(p_inputs ->> 'name', ''))) < 2 then raise exception 'Please enter the learner''s name'; end if;
  select amount_kes into price from elimu_prices where product = 'kjsea_report' and active;
  if price is null then raise exception 'This report is not available right now'; end if;
  r := elimu_kjsea_analyse(p_inputs);
  ref := 'SYE-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8));
  insert into elimu_guidance_reports (ref, product, inputs, result, amount_kes) values (ref, 'kjsea_report', p_inputs, r, price);
  return elimu_report_get(ref);
end $$;

-- the preview (before payment) shows the official indicator reading, the leading pathway and two combinations; the rest is locked
create or replace function public.elimu_report_get(p_ref text) returns json
language plpgsql stable security definer set search_path = public as $$
declare x elimu_guidance_reports; unlocked boolean;
begin
  select * into x from elimu_guidance_reports where ref = upper(trim(p_ref));
  if x.id is null then return null; end if;
  unlocked := x.status in ('paid', 'free');
  return json_build_object('ref', x.ref, 'product', x.product, 'status', x.status, 'amount', x.amount_kes, 'created_at', x.created_at,
    'result', case when unlocked then x.result else jsonb_build_object('name', x.result -> 'name', 'year', x.result -> 'year', 'official_indicators', x.result -> 'official_indicators',
      'pathways', x.result -> 'pathways', 'recommended', x.result -> 'recommended', 'levels', x.result -> 'levels',
      'combinations', coalesce((select jsonb_agg(c) from (select c from jsonb_array_elements(x.result -> 'combinations') c limit 2) t), '[]'),
      'counts', jsonb_build_object('combinations', jsonb_array_length(x.result -> 'combinations'), 'schools', jsonb_array_length(x.result -> 'schools'),
        'careers', (select count(*) from jsonb_object_keys(x.result -> 'careers')))) end);
end $$;

create or replace function public.elimu_free_unlock(p_ref text, p_code text) returns json
language plpgsql security definer set search_path = public as $$
declare c text := upper(regexp_replace(coalesce(p_code, ''), '[^A-Za-z0-9]', '', 'g'));
begin
  update elimu_free_codes set uses_left = uses_left - 1 where code = c and uses_left > 0;
  if not found then raise exception 'That free code is not valid or has been used up'; end if;
  update elimu_guidance_reports set status = 'free', free_code = c, paid_at = now() where ref = upper(trim(p_ref)) and status = 'unpaid';
  if not found then update elimu_free_codes set uses_left = uses_left + 1 where code = c; raise exception 'Report not found or already unlocked'; end if;
  return elimu_report_get(p_ref);
end $$;

-- server only: called by the payment functions after Paystack confirms the payment
create or replace function public.elimu_report_paid(p_ref text, p_status text, p_amount_minor bigint, p_currency text, p_paystack_ref text) returns text
language plpgsql security definer set search_path = public as $$
declare x elimu_guidance_reports;
begin
  select * into x from elimu_guidance_reports where ref = upper(trim(p_ref)) for update;
  if x.id is null then return 'missing'; end if;
  if x.status <> 'unpaid' then return x.status; end if;
  if p_status = 'success' and p_currency = 'KES' and p_amount_minor >= x.amount_kes * 100 then
    update elimu_guidance_reports set status = 'paid', paid_at = now(), paystack_ref = p_paystack_ref where id = x.id; return 'paid';
  end if;
  update elimu_guidance_reports set paystack_ref = p_paystack_ref where id = x.id; return 'unpaid';
end $$;
revoke all on function public.elimu_report_paid(text, text, bigint, text, text) from public, anon, authenticated;
grant execute on function public.elimu_report_paid(text, text, bigint, text, text) to service_role;
grant execute on function public.elimu_kjsea_start(jsonb), public.elimu_report_get(text), public.elimu_free_unlock(text, text) to anon, authenticated;

-- ---------- Staff: prices, free codes, schools, reports ----------
create or replace function public.elimu_admin_tools() returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if not has_permission('content.manage') then raise exception 'not allowed'; end if;
  return json_build_object('prices', (select coalesce(json_agg(p order by p.product), '[]') from elimu_prices p),
    'codes', (select coalesce(json_agg(c order by c.created_at desc), '[]') from elimu_free_codes c),
    'schools', (select count(*) from elimu_schools where active), 'combinations', (select count(*) from elimu_combinations where active),
    'reports', (select json_build_object('total', count(*), 'paid', count(*) filter (where status = 'paid'), 'free', count(*) filter (where status = 'free'),
      'kes', coalesce(sum(amount_kes) filter (where status = 'paid'), 0), 'today', count(*) filter (where status = 'paid' and paid_at > date_trunc('day', now() at time zone 'Africa/Nairobi') at time zone 'Africa/Nairobi')) from elimu_guidance_reports));
end $$;
create or replace function public.elimu_admin_price(p_product text, p_amount int, p_active boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not has_permission('content.manage') then raise exception 'not allowed'; end if;
  update elimu_prices set amount_kes = p_amount, active = p_active, updated_at = now() where product = p_product;
end $$;
create or replace function public.elimu_admin_code(p_note text, p_uses int) returns text
language plpgsql security definer set search_path = public as $$
declare c text;
begin
  if not has_permission('content.manage') then raise exception 'not allowed'; end if;
  c := upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8));
  insert into elimu_free_codes (code, note, uses_left) values (c, left(p_note, 120), greatest(1, least(coalesce(p_uses, 1), 500)));
  return c;
end $$;
-- schools are loaded as rows of verified data (for example from a spreadsheet); a school with the same name and county is updated
create or replace function public.elimu_admin_schools(p_rows jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare r jsonb; n int := 0;
begin
  if not has_permission('content.manage') then raise exception 'not allowed'; end if;
  for r in select * from jsonb_array_elements(p_rows) loop
    if coalesce(trim(r ->> 'name'), '') = '' or coalesce(trim(r ->> 'county'), '') = '' or coalesce(trim(r ->> 'source'), '') = '' then continue; end if;
    delete from elimu_schools where lower(name) = lower(trim(r ->> 'name')) and lower(county) = lower(trim(r ->> 'county'));
    insert into elimu_schools (name, code, county, subcounty, category, gender, boarding, ownership, pathways, combinations, facilities, accessibility, source, verified_on)
    values (trim(r ->> 'name'), nullif(trim(r ->> 'code'), ''), trim(r ->> 'county'), nullif(trim(r ->> 'subcounty'), ''), nullif(trim(r ->> 'category'), ''), nullif(trim(r ->> 'gender'), ''),
      nullif(trim(r ->> 'boarding'), ''), nullif(trim(r ->> 'ownership'), ''),
      coalesce(array(select trim(x) from jsonb_array_elements_text(coalesce(r -> 'pathways', '[]')) x where trim(x) <> ''), '{}'),
      coalesce(array(select upper(trim(x)) from jsonb_array_elements_text(coalesce(r -> 'combinations', '[]')) x where trim(x) <> ''), '{}'),
      nullif(trim(r ->> 'facilities'), ''), nullif(trim(r ->> 'accessibility'), ''), trim(r ->> 'source'), coalesce((r ->> 'verified_on')::date, current_date));
    n := n + 1;
  end loop;
  return n;
end $$;
grant execute on function public.elimu_admin_tools(), public.elimu_admin_price(text, int, boolean), public.elimu_admin_code(text, int), public.elimu_admin_schools(jsonb) to authenticated;
