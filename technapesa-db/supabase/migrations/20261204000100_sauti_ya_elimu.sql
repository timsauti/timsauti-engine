-- Sauti ya Elimu, by Timsauti (owner, 4 Dec 2026): free lessons and quizzes for Kenyan learners, with parents in charge.
-- Parents (guardians) hold the account and add each child as a profile with a first name and grade only: children never
-- get their own login. Sign ups stay closed until the owner opens the pilot (site setting elimu.pilot), except for staff
-- and invited testers. Lessons are readable by anyone; only published ones show. Quiz results sent from a phone that was
-- offline are saved once each (client_id), so a result is never counted twice.

create table public.elimu_subjects (
  id serial primary key,
  stage text not null check (stage in ('primary', 'junior', 'senior', 'form')),
  grade text not null check (char_length(grade) between 3 and 20),
  name text not null check (char_length(name) between 2 and 60),
  slug text not null unique check (slug ~ '^[a-z0-9-]{3,60}$'),
  sort int not null default 0
);

create table public.elimu_lessons (
  id serial primary key,
  subject_id int not null references public.elimu_subjects(id) on delete cascade,
  number int not null check (number between 1 and 500),
  title text not null check (char_length(title) between 3 and 120),
  objective text not null check (char_length(objective) between 3 and 300),
  body text not null check (char_length(body) between 20 and 8000),
  example text,
  tip text,
  minutes int not null default 6 check (minutes between 1 and 60),
  status text not null default 'draft' check (status in ('draft', 'review', 'published')),
  is_sample boolean not null default false,
  author_name text,
  reviewed_on date,
  updated_at timestamptz not null default now(),
  unique (subject_id, number)
);

create table public.elimu_questions (
  id serial primary key,
  lesson_id int not null references public.elimu_lessons(id) on delete cascade,
  sort int not null default 0,
  prompt text not null check (char_length(prompt) between 3 and 400),
  options text[] not null check (cardinality(options) between 2 and 5),
  answer int not null check (answer >= 0 and answer < 5),
  explanation text not null check (char_length(explanation) between 3 and 600)
);

create table public.elimu_guardians (
  user_id uuid primary key references auth.users(id) on delete cascade,
  phone text not null check (phone ~ '^2547[0-9]{8}$|^2541[0-9]{8}$'),
  sms_opt_in boolean not null default true,
  consent_version text not null,
  consent_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);

create table public.elimu_learners (
  id uuid primary key default gen_random_uuid(),
  guardian_id uuid not null references public.elimu_guardians(user_id) on delete cascade,
  first_name text not null check (char_length(first_name) between 2 and 30 and first_name !~ '\s.*\s'),
  grade text not null check (char_length(grade) between 3 and 20),
  county text check (char_length(county) <= 40),
  created_at timestamptz not null default now()
);
create index on public.elimu_learners (guardian_id);

create table public.elimu_attempts (
  id bigserial primary key,
  learner_id uuid not null references public.elimu_learners(id) on delete cascade,
  lesson_id int not null references public.elimu_lessons(id) on delete cascade,
  score int not null check (score >= 0),
  total int not null check (total between 1 and 50 and score <= total),
  client_id text not null unique check (char_length(client_id) between 8 and 64),
  taken_at timestamptz not null,
  synced_at timestamptz not null default now()
);
create index on public.elimu_attempts (learner_id, taken_at desc);

alter table public.elimu_subjects enable row level security;
alter table public.elimu_lessons enable row level security;
alter table public.elimu_questions enable row level security;
alter table public.elimu_guardians enable row level security;
alter table public.elimu_learners enable row level security;
alter table public.elimu_attempts enable row level security;

create policy elimu_subjects_read on public.elimu_subjects for select using (true);
create policy elimu_lessons_read on public.elimu_lessons for select using (status = 'published' or public.has_permission('content.manage'));
create policy elimu_questions_read on public.elimu_questions for select
  using (exists (select 1 from public.elimu_lessons l where l.id = lesson_id and (l.status = 'published' or public.has_permission('content.manage'))));
create policy elimu_guardians_own on public.elimu_guardians for select using (user_id = auth.uid());
create policy elimu_learners_own on public.elimu_learners for select using (guardian_id = auth.uid());
create policy elimu_attempts_own on public.elimu_attempts for select
  using (exists (select 1 from public.elimu_learners k where k.id = learner_id and k.guardian_id = auth.uid()));
grant select on public.elimu_subjects, public.elimu_lessons, public.elimu_questions to anon, authenticated;
grant select on public.elimu_guardians, public.elimu_learners, public.elimu_attempts to authenticated;

-- The pilot switch: closed until the owner opens it. Testers are listed by email in a private setting.
insert into public.site_settings (key, value, is_public) values ('elimu.pilot', '{"open": false}', true) on conflict (key) do nothing;
insert into public.site_settings (key, value, is_public) values ('elimu.testers', '{"emails": []}', false) on conflict (key) do nothing;

create or replace function public.elimu_can_join() returns boolean
language plpgsql stable security definer set search_path = public as $$
declare em text;
begin
  if auth.uid() is null then return false; end if;
  if coalesce((select (value ->> 'open')::boolean from public.site_settings where key = 'elimu.pilot'), false) then return true; end if;
  if public.has_permission('content.manage') then return true; end if;
  select lower(email) into em from auth.users where id = auth.uid();
  return em is not null and exists (select 1 from public.site_settings s, jsonb_array_elements_text(s.value -> 'emails') e
    where s.key = 'elimu.testers' and lower(e) = em);
end $$;
grant execute on function public.elimu_can_join() to authenticated;

-- A parent registers once, with consent and the phone that gets the Friday SMS (07.. or 01.. numbers accepted).
create or replace function public.elimu_register_guardian(p_phone text, p_sms boolean, p_consent boolean) returns void
language plpgsql security definer set search_path = public as $$
declare ph text := regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g');
begin
  if not public.elimu_can_join() then raise exception 'Sauti ya Elimu is not open for sign ups yet'; end if;
  if p_consent is distinct from true then raise exception 'please read and accept the parent consent'; end if;
  if ph ~ '^0[17][0-9]{8}$' then ph := '254' || substr(ph, 2); end if;
  if ph !~ '^254[17][0-9]{8}$' then raise exception 'enter a valid Kenyan phone number'; end if;
  insert into public.elimu_guardians (user_id, phone, sms_opt_in, consent_version) values (auth.uid(), ph, coalesce(p_sms, true), '2026-12-04')
  on conflict (user_id) do update set phone = excluded.phone, sms_opt_in = excluded.sms_opt_in, consent_version = excluded.consent_version, consent_at = now();
end $$;
grant execute on function public.elimu_register_guardian(text, boolean, boolean) to authenticated;

-- A child profile: first name and grade only (one word name, so no full names are stored), up to 8 per parent.
create or replace function public.elimu_add_learner(p_first_name text, p_grade text, p_county text default null) returns uuid
language plpgsql security definer set search_path = public as $$
declare nm text := initcap(trim(coalesce(p_first_name, ''))); nid uuid;
begin
  if not exists (select 1 from public.elimu_guardians where user_id = auth.uid()) then raise exception 'register as a parent first'; end if;
  if nm !~ '^[A-Za-z''-]{2,30}$' then raise exception 'use the child''s first name only'; end if;
  if not exists (select 1 from public.elimu_subjects where grade = p_grade) then raise exception 'choose a grade'; end if;
  if (select count(*) from public.elimu_learners where guardian_id = auth.uid()) >= 8 then raise exception 'up to 8 children per parent'; end if;
  insert into public.elimu_learners (guardian_id, first_name, grade, county) values (auth.uid(), nm, p_grade, nullif(trim(p_county), ''))
  returning id into nid;
  return nid;
end $$;
grant execute on function public.elimu_add_learner(text, text, text) to authenticated;

-- Quiz results, sent straight away or saved on the phone and sent later. Each has its own client_id; repeats are ignored.
create or replace function public.elimu_save_attempts(p_items jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare it jsonb; n int := 0; t timestamptz;
begin
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) > 200 then raise exception 'bad results'; end if;
  for it in select * from jsonb_array_elements(p_items) loop
    if not exists (select 1 from public.elimu_learners where id = (it ->> 'learner')::uuid and guardian_id = auth.uid()) then
      raise exception 'not your learner';
    end if;
    t := least(coalesce((it ->> 'taken_at')::timestamptz, now()), now());
    insert into public.elimu_attempts (learner_id, lesson_id, score, total, client_id, taken_at)
    values ((it ->> 'learner')::uuid, (it ->> 'lesson')::int, (it ->> 'score')::int, (it ->> 'total')::int, it ->> 'client_id', t)
    on conflict (client_id) do nothing;
    if found then n := n + 1; end if;
  end loop;
  return n;
end $$;
grant execute on function public.elimu_save_attempts(jsonb) to authenticated;

-- What a parent sees: each child with lessons done this week, average score and the subject that needs work.
create or replace function public.elimu_overview() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'guardian', (select jsonb_build_object('phone', '0' || substr(phone, 4), 'sms', sms_opt_in) from public.elimu_guardians where user_id = auth.uid()),
    'can_join', public.elimu_can_join(),
    'learners', coalesce((select jsonb_agg(jsonb_build_object(
        'id', k.id, 'name', k.first_name, 'grade', k.grade,
        'week_lessons', (select count(distinct a.lesson_id) from public.elimu_attempts a where a.learner_id = k.id and a.taken_at > now() - interval '7 days'),
        'average', (select round(100.0 * sum(a.score) / nullif(sum(a.total), 0)) from public.elimu_attempts a where a.learner_id = k.id),
        'done', coalesce((select jsonb_agg(distinct a.lesson_id) from public.elimu_attempts a where a.learner_id = k.id), '[]'::jsonb),
        'weakest', (select s.name from public.elimu_attempts a join public.elimu_lessons l on l.id = a.lesson_id join public.elimu_subjects s on s.id = l.subject_id
                    where a.learner_id = k.id group by s.name having count(*) >= 1 order by sum(a.score)::numeric / sum(a.total) asc limit 1)
      ) order by k.created_at) from public.elimu_learners k where k.guardian_id = auth.uid()), '[]'::jsonb));
$$;
grant execute on function public.elimu_overview() to authenticated;

-- Sample content so the pilot can be tried. Marked is_sample: each must be checked by a verified teacher before launch.
insert into public.elimu_subjects (stage, grade, name, slug, sort) values
  ('junior', 'Grade 7', 'Mathematics', 'grade-7-mathematics', 1),
  ('junior', 'Grade 7', 'English', 'grade-7-english', 2),
  ('junior', 'Grade 7', 'Integrated Science', 'grade-7-integrated-science', 3),
  ('primary', 'Grade 6', 'Mathematics', 'grade-6-mathematics', 4),
  ('form', 'Form 4', 'Mathematics', 'form-4-mathematics', 5);

insert into public.elimu_lessons (subject_id, number, title, objective, body, example, tip, minutes, status, is_sample, author_name) values
((select id from public.elimu_subjects where slug = 'grade-7-mathematics'), 1, 'Changing fractions into decimals',
 'Change a fraction into a decimal by dividing.',
 'A fraction is a division. The top number (numerator) is divided by the bottom number (denominator).' || chr(10) || chr(10) ||
 'To change a fraction into a decimal, divide the top number by the bottom number. If the bottom number is 10, 100 or 1000, you can write the decimal straight away: 3/10 = 0.3 and 7/100 = 0.07.',
 '3/4 means 3 divided by 4. 3 ÷ 4 = 0.75. So 3/4 = 0.75.',
 'At the market, half a kilo is 1/2 kg, which is 0.5 kg.', 6, 'published', true, 'Sauti ya Elimu sample'),
((select id from public.elimu_subjects where slug = 'grade-7-mathematics'), 2, 'Comparing fractions and decimals',
 'Decide which of two numbers is bigger by changing both to decimals.',
 'To compare a fraction and a decimal, change the fraction into a decimal first. Then compare the digits from left to right: tenths first, then hundredths.' || chr(10) || chr(10) ||
 'Example: which is bigger, 2/5 or 0.35? 2/5 = 0.40. Compare 0.40 and 0.35: 4 tenths is more than 3 tenths, so 2/5 is bigger.',
 'Is 3/4 bigger than 0.7? 3/4 = 0.75, and 0.75 is bigger than 0.70, so yes.',
 'Writing an extra zero (0.4 = 0.40) makes decimals easier to compare.', 6, 'published', true, 'Sauti ya Elimu sample'),
((select id from public.elimu_subjects where slug = 'grade-7-english'), 1, 'Common and proper nouns',
 'Tell the difference between common nouns and proper nouns.',
 'A noun is a naming word: it names a person, place, animal or thing.' || chr(10) || chr(10) ||
 'A common noun is a general name, such as town, river, teacher or market. A proper noun is the special name of one particular person, place or thing, such as Machakos, River Athi, Mwalimu Mutua or Kenya. Proper nouns always begin with a capital letter.',
 'Wambui (proper noun) walked to the market (common noun) in Kitui (proper noun).',
 'If it is a special name, give it a capital letter.', 5, 'published', true, 'Sauti ya Elimu sample'),
((select id from public.elimu_subjects where slug = 'grade-7-integrated-science'), 1, 'States of matter',
 'Name the three states of matter and describe each one.',
 'Everything around us is made of matter. Matter is anything that has mass and takes up space.' || chr(10) || chr(10) ||
 'Matter exists in three main states. A solid has a fixed shape and a fixed volume, like a stone. A liquid has a fixed volume but takes the shape of its container, like water in a jerrycan. A gas has no fixed shape or volume and spreads to fill any space, like the air we breathe.',
 'Water can be all three: ice is a solid, water is a liquid, and steam from a boiling sufuria is a gas.',
 'Heating can change a solid into a liquid (melting) and a liquid into a gas (boiling).', 6, 'published', true, 'Sauti ya Elimu sample');

insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select id from public.elimu_lessons where title = 'Changing fractions into decimals'), 1, 'Write 1/2 as a decimal.', array['0.2', '0.5', '1.2', '0.12'], 1, '1 ÷ 2 = 0.5'),
((select id from public.elimu_lessons where title = 'Changing fractions into decimals'), 2, 'Mama Ndunge sold 2/5 of her tomatoes. What is 2/5 as a decimal?', array['0.25', '0.4', '2.5', '0.52'], 1, '2 ÷ 5 = 0.4'),
((select id from public.elimu_lessons where title = 'Changing fractions into decimals'), 3, 'Write 7/100 as a decimal.', array['0.7', '7.0', '0.07', '0.007'], 2, 'Seven hundredths is written 0.07.'),
((select id from public.elimu_lessons where title = 'Changing fractions into decimals'), 4, 'What is 1/4 as a decimal?', array['0.25', '0.4', '1.4', '0.14'], 0, '1 ÷ 4 = 0.25'),
((select id from public.elimu_lessons where title = 'Changing fractions into decimals'), 5, 'A 1 kg bag of sugar is shared equally among 4 children. How many kilograms does each child get?', array['0.4 kg', '0.25 kg', '4 kg', '0.5 kg'], 1, '1 ÷ 4 = 0.25, so each child gets 0.25 kg.'),
((select id from public.elimu_lessons where title = 'Comparing fractions and decimals'), 1, 'Which is bigger: 3/4 or 0.7?', array['3/4', '0.7', 'They are equal'], 0, '3/4 = 0.75, and 0.75 is bigger than 0.70.'),
((select id from public.elimu_lessons where title = 'Comparing fractions and decimals'), 2, 'Which is smaller: 1/2 or 0.45?', array['1/2', '0.45', 'They are equal'], 1, '1/2 = 0.50, and 0.45 is smaller than 0.50.'),
((select id from public.elimu_lessons where title = 'Comparing fractions and decimals'), 3, 'Arrange from smallest to biggest: 0.6, 1/2, 3/4', array['1/2, 0.6, 3/4', '0.6, 1/2, 3/4', '3/4, 0.6, 1/2', '1/2, 3/4, 0.6'], 0, '1/2 = 0.5 and 3/4 = 0.75, so the order is 0.5, 0.6, 0.75.'),
((select id from public.elimu_lessons where title = 'Comparing fractions and decimals'), 4, 'Is 2/5 equal to 0.4?', array['Yes', 'No'], 0, '2 ÷ 5 = 0.4, so they are equal.'),
((select id from public.elimu_lessons where title = 'Common and proper nouns'), 1, 'Which word is a proper noun?', array['river', 'Kitui', 'teacher', 'market'], 1, 'Kitui is the name of a particular place, so it is a proper noun.'),
((select id from public.elimu_lessons where title = 'Common and proper nouns'), 2, 'Which word is a common noun?', array['Kenya', 'Mutua', 'school', 'Machakos'], 2, 'School is a general name, so it is a common noun.'),
((select id from public.elimu_lessons where title = 'Common and proper nouns'), 3, 'Which sentence is written correctly?', array['we visited nairobi.', 'We visited nairobi.', 'We visited Nairobi.', 'we visited Nairobi.'], 2, 'A sentence begins with a capital letter, and Nairobi is a proper noun, so it needs a capital letter too.'),
((select id from public.elimu_lessons where title = 'Common and proper nouns'), 4, 'In the sentence "Achieng fed the goat", which word is a common noun?', array['Achieng', 'fed', 'goat', 'the'], 2, 'Goat is a general name for an animal, so it is a common noun.'),
((select id from public.elimu_lessons where title = 'States of matter'), 1, 'Which of these is a liquid?', array['stone', 'milk', 'air', 'ice'], 1, 'Milk flows and takes the shape of its container, so it is a liquid.'),
((select id from public.elimu_lessons where title = 'States of matter'), 2, 'Which state of matter has a fixed shape?', array['solid', 'liquid', 'gas'], 0, 'A solid keeps its own shape.'),
((select id from public.elimu_lessons where title = 'States of matter'), 3, 'What is the change from a liquid to a gas called when water is heated?', array['melting', 'freezing', 'boiling', 'pouring'], 2, 'When water is heated until it bubbles and turns to steam, it is boiling.'),
((select id from public.elimu_lessons where title = 'States of matter'), 4, 'Steam from a sufuria is an example of which state?', array['solid', 'liquid', 'gas'], 2, 'Steam is water in the gas state.');

-- Parents switch the Friday SMS on or off themselves.
create or replace function public.elimu_set_sms(p_on boolean) returns void
language sql security definer set search_path = public as $$
  update public.elimu_guardians set sms_opt_in = coalesce(p_on, false) where user_id = auth.uid();
$$;
grant execute on function public.elimu_set_sms(boolean) to authenticated;

-- The Friday SMS (run by the engine every hour; only acts on Fridays from 4pm Nairobi time, once a week per parent, and
-- only once the pilot is open). Messages go into the existing SMS queue, which sends only while SMS sending is switched on.
create or replace function public.elimu_weekly_sms(p_force boolean default false) returns int
language plpgsql security definer set search_path = public as $$
declare g record; msg text; n int := 0; wk text := to_char(now() at time zone 'Africa/Nairobi', 'IYYY-IW'); parts text[];
  k record; eat timestamp := now() at time zone 'Africa/Nairobi';
begin
  if not public.is_service() then raise exception 'not allowed'; end if;
  if not coalesce((select (value ->> 'open')::boolean from public.site_settings where key = 'elimu.pilot'), false) and not p_force then return 0; end if;
  if not p_force and (extract(isodow from eat) <> 5 or extract(hour from eat) < 16) then return 0; end if;
  for g in select * from public.elimu_guardians where sms_opt_in and exists (select 1 from public.elimu_learners l where l.guardian_id = user_id) loop
    parts := '{}';
    for k in select l.first_name,
        (select count(distinct a.lesson_id) from public.elimu_attempts a where a.learner_id = l.id and a.taken_at > now() - interval '7 days') wl,
        (select round(100.0 * sum(a.score) / nullif(sum(a.total), 0)) from public.elimu_attempts a where a.learner_id = l.id and a.taken_at > now() - interval '7 days') av,
        (select s.name from public.elimu_attempts a join public.elimu_lessons x on x.id = a.lesson_id join public.elimu_subjects s on s.id = x.subject_id
          where a.learner_id = l.id and a.taken_at > now() - interval '7 days' group by s.name order by sum(a.score)::numeric / sum(a.total) limit 1) weak
      from public.elimu_learners l where l.guardian_id = g.user_id order by l.created_at limit 3 loop
      parts := parts || case when k.wl = 0 then k.first_name || ' did no lessons this week'
        else k.first_name || ': ' || k.wl || ' lesson' || case when k.wl > 1 then 's' else '' end || ', quizzes ' || k.av || '%' ||
          case when k.av < 70 and k.weak is not null then ', practise ' || k.weak else '' end end;
    end loop;
    msg := 'SAUTI YA ELIMU: ' || array_to_string(parts, '. ') || '. Keep encouraging! Settings: technapesa.co.ke/elimu';
    insert into public.sms_outbox (user_id, phone, message, reason, ref) values (g.user_id, '+' || g.phone, left(msg, 300), 'elimu_weekly', g.user_id::text || ':' || wk)
    on conflict (reason, ref) do nothing;
    if found then n := n + 1; end if;
  end loop;
  return n;
end $$;
revoke all on function public.elimu_weekly_sms(boolean) from public, anon, authenticated;
