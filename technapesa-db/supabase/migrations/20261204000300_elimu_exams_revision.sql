-- Sauti ya Elimu, step 2 (owner, 4 Dec 2026):
-- 1. Lessons written from the KICD curriculum designs are published straight away (owner's decision), each naming the
--    design and sub strand it follows; anyone can report a mistake.
-- 2. Sauti ya Elimu exams: original papers in past paper style that schools can print and learners can attempt online.
--    The marking schemes are private: only staff can read them. Online attempts are marked on the server.
-- 3. Revision Corner with a student login: the parent sets a 4 digit PIN and the child gets a student code, so the child
--    can log in on any phone without an email. Five wrong PINs lock the code for 15 minutes.

alter table public.elimu_lessons add column if not exists source text check (char_length(source) <= 200);

-- The sample lessons were written from the same designs: they become normal lessons, numbered in curriculum order.
update public.elimu_lessons set is_sample = false, author_name = 'Sauti ya Elimu',
  source = case title
    when 'Changing fractions into decimals' then 'KICD Grade 7 Mathematics curriculum design (2024), sub strand 1.3 Fractions'
    when 'Comparing fractions and decimals' then 'KICD Grade 7 Mathematics curriculum design (2024), sub strand 1.4 Decimals'
    when 'Common and proper nouns' then 'KICD Grade 7 English curriculum design (2024), sub strand 1.3.1 Word Classes: Nouns'
    else 'Grade 6 revision' end,
  number = case title
    when 'Changing fractions into decimals' then 6
    when 'Comparing fractions and decimals' then 7
    when 'States of matter' then 8
    else number end
where is_sample;

-- Mistake reports from readers (no names or contacts collected)
create table public.elimu_reports (
  id bigserial primary key,
  kind text not null check (kind in ('lesson', 'exam')),
  ref int not null,
  message text not null check (char_length(message) between 3 and 500),
  created_at timestamptz not null default now(),
  resolved boolean not null default false
);
alter table public.elimu_reports enable row level security;
create policy elimu_reports_staff on public.elimu_reports for select using (public.has_permission('content.manage'));
grant select on public.elimu_reports to authenticated;

create or replace function public.elimu_report(p_kind text, p_ref int, p_message text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from public.elimu_reports where created_at > now() - interval '1 hour') >= 60 then
    raise exception 'too many reports right now, please try again later';
  end if;
  insert into public.elimu_reports (kind, ref, message) values (p_kind, p_ref, trim(p_message));
end $$;
grant execute on function public.elimu_report(text, int, text) to anon, authenticated;

-- Exams
create table public.elimu_exams (
  id serial primary key,
  subject_id int not null references public.elimu_subjects(id) on delete cascade,
  code text not null unique check (code ~ '^[A-Z0-9-]{4,30}$'),
  title text not null check (char_length(title) between 5 and 160),
  minutes int not null check (minutes between 10 and 240),
  instructions text not null check (char_length(instructions) <= 1000),
  total_marks int not null check (total_marks between 1 and 200),
  status text not null default 'draft' check (status in ('draft', 'published')),
  source text check (char_length(source) <= 200),
  created_at timestamptz not null default now()
);
create table public.elimu_exam_items (
  id serial primary key,
  exam_id int not null references public.elimu_exams(id) on delete cascade,
  section text not null check (section in ('A', 'B')),
  number int not null check (number between 1 and 100),
  prompt text not null check (char_length(prompt) between 3 and 1500),
  options text[] check (options is null or cardinality(options) between 2 and 5),
  marks int not null check (marks between 1 and 20),
  unique (exam_id, number)
);
-- The marking scheme: never readable by the public
create table public.elimu_exam_keys (
  item_id int primary key references public.elimu_exam_items(id) on delete cascade,
  answer int check (answer >= 0 and answer < 5),
  scheme text not null check (char_length(scheme) <= 2000)
);
create table public.elimu_exam_attempts (
  id bigserial primary key,
  learner_id uuid not null references public.elimu_learners(id) on delete cascade,
  exam_id int not null references public.elimu_exams(id) on delete cascade,
  score int not null check (score >= 0),
  total int not null check (total between 1 and 200 and score <= total),
  client_id text not null unique check (char_length(client_id) between 8 and 64),
  taken_at timestamptz not null,
  synced_at timestamptz not null default now()
);
create index on public.elimu_exam_attempts (learner_id, taken_at desc);

alter table public.elimu_exams enable row level security;
alter table public.elimu_exam_items enable row level security;
alter table public.elimu_exam_keys enable row level security;
alter table public.elimu_exam_attempts enable row level security;
create policy elimu_exams_read on public.elimu_exams for select using (status = 'published' or public.has_permission('content.manage'));
create policy elimu_exam_items_read on public.elimu_exam_items for select
  using (exists (select 1 from public.elimu_exams x where x.id = exam_id and (x.status = 'published' or public.has_permission('content.manage'))));
create policy elimu_exam_keys_staff on public.elimu_exam_keys for select using (public.has_permission('content.manage'));
create policy elimu_exam_attempts_own on public.elimu_exam_attempts for select
  using (exists (select 1 from public.elimu_learners k where k.id = learner_id and k.guardian_id = auth.uid()));
grant select on public.elimu_exams, public.elimu_exam_items to anon, authenticated;
grant select on public.elimu_exam_keys, public.elimu_exam_attempts to authenticated;

-- Marks the multiple choice part of an online attempt. Returns the score and which questions were wrong, never the answers.
create or replace function public.elimu_mark_exam(p_exam int, p_answers jsonb) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare r jsonb;
begin
  if not exists (select 1 from public.elimu_exams where id = p_exam and status = 'published') then raise exception 'exam not found'; end if;
  if jsonb_typeof(p_answers) <> 'object' then raise exception 'bad answers'; end if;
  select jsonb_build_object(
      'score', coalesce(sum(i.marks) filter (where (p_answers ->> i.id::text) = k.answer::text), 0),
      'total', coalesce(sum(i.marks), 0),
      'wrong', coalesce(jsonb_agg(i.id order by i.number) filter (where (p_answers ->> i.id::text) is distinct from k.answer::text), '[]'::jsonb))
    into r
  from public.elimu_exam_items i join public.elimu_exam_keys k on k.item_id = i.id
  where i.exam_id = p_exam and i.options is not null;
  return r;
end $$;
grant execute on function public.elimu_mark_exam(int, jsonb) to anon, authenticated;

-- Student login: a code per child and a PIN the parent sets. The PIN hash is never readable by anyone.
alter table public.elimu_learners add column login_code text unique check (login_code ~ '^SYE[A-Z0-9]{5}$'),
  add column pin_hash text, add column pin_failed int not null default 0, add column locked_until timestamptz;
revoke select on public.elimu_learners from authenticated;
grant select (id, guardian_id, first_name, grade, county, created_at, login_code) on public.elimu_learners to authenticated;

create table public.elimu_learner_tokens (
  token_hash text primary key,
  learner_id uuid not null references public.elimu_learners(id) on delete cascade,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '180 days'
);
alter table public.elimu_learner_tokens enable row level security; -- no policies: only the functions below use it

create or replace function public.elimu_learner_pin(p_learner uuid, p_pin text) returns text
language plpgsql security definer set search_path = public as $$
declare cd text; b bytea; abc text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
begin
  if not exists (select 1 from public.elimu_learners where id = p_learner and guardian_id = auth.uid()) then raise exception 'not your child'; end if;
  if coalesce(p_pin, '') !~ '^[0-9]{4}$' then raise exception 'the PIN must be 4 digits'; end if;
  if p_pin ~ '^(.)\1{3}$' or p_pin in ('1234', '4321', '0123', '2580') then raise exception 'choose a PIN that is harder to guess'; end if;
  select login_code into cd from public.elimu_learners where id = p_learner;
  if cd is null then
    loop
      b := extensions.gen_random_bytes(5); cd := 'SYE';
      for i in 0..4 loop cd := cd || substr(abc, (get_byte(b, i) % 31) + 1, 1); end loop;
      exit when not exists (select 1 from public.elimu_learners where login_code = cd);
    end loop;
  end if;
  update public.elimu_learners set login_code = cd, pin_hash = extensions.crypt(p_pin, extensions.gen_salt('bf', 8)), pin_failed = 0, locked_until = null
  where id = p_learner;
  delete from public.elimu_learner_tokens where learner_id = p_learner; -- a new PIN signs the child out everywhere
  return cd;
end $$;
grant execute on function public.elimu_learner_pin(uuid, text) to authenticated;

-- Returns {token, id, name, grade} or {error}. Errors are returned, not raised, so wrong tries are counted.
create or replace function public.elimu_learner_login(p_code text, p_pin text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare cd text := upper(regexp_replace(coalesce(p_code, ''), '[^A-Za-z0-9]', '', 'g')); k record; tok text;
begin
  select * into k from public.elimu_learners where login_code = cd for update;
  if not found or k.pin_hash is null then return jsonb_build_object('error', 'Check the student code and PIN.'); end if;
  if k.locked_until is not null and k.locked_until > now() then
    return jsonb_build_object('error', 'Too many wrong tries. Wait 15 minutes, or ask your parent to set a new PIN.');
  end if;
  if extensions.crypt(coalesce(p_pin, ''), k.pin_hash) <> k.pin_hash then
    update public.elimu_learners set pin_failed = case when pin_failed + 1 >= 5 then 0 else pin_failed + 1 end,
      locked_until = case when pin_failed + 1 >= 5 then now() + interval '15 minutes' else locked_until end where id = k.id;
    return jsonb_build_object('error', 'Check the student code and PIN.');
  end if;
  update public.elimu_learners set pin_failed = 0, locked_until = null where id = k.id;
  delete from public.elimu_learner_tokens where expires_at < now();
  tok := encode(extensions.gen_random_bytes(24), 'hex');
  insert into public.elimu_learner_tokens (token_hash, learner_id) values (encode(extensions.digest(tok, 'sha256'), 'hex'), k.id);
  return jsonb_build_object('token', tok, 'id', k.id, 'name', k.first_name, 'grade', k.grade);
end $$;
grant execute on function public.elimu_learner_login(text, text) to anon, authenticated;

create or replace function public.elimu_token_learner(p_token text) returns uuid
language sql stable security definer set search_path = public as $$
  select learner_id from public.elimu_learner_tokens
  where token_hash = encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex') and expires_at > now();
$$;
revoke all on function public.elimu_token_learner(text) from public, anon, authenticated;

create or replace function public.elimu_learner_logout(p_token text) returns void
language sql security definer set search_path = public as $$
  delete from public.elimu_learner_tokens where token_hash = encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex');
$$;
grant execute on function public.elimu_learner_logout(text) to anon, authenticated;

-- One result (lesson quiz or exam) for a learner already checked by the caller. Repeats are ignored.
create or replace function public.elimu_put_attempt(p_learner uuid, it jsonb) returns boolean
language plpgsql security definer set search_path = public as $$
declare t timestamptz := least(coalesce((it ->> 'taken_at')::timestamptz, now()), now());
begin
  if it ? 'exam' then
    insert into public.elimu_exam_attempts (learner_id, exam_id, score, total, client_id, taken_at)
    values (p_learner, (it ->> 'exam')::int, (it ->> 'score')::int, (it ->> 'total')::int, it ->> 'client_id', t)
    on conflict (client_id) do nothing;
  else
    insert into public.elimu_attempts (learner_id, lesson_id, score, total, client_id, taken_at)
    values (p_learner, (it ->> 'lesson')::int, (it ->> 'score')::int, (it ->> 'total')::int, it ->> 'client_id', t)
    on conflict (client_id) do nothing;
  end if;
  return found;
end $$;
revoke all on function public.elimu_put_attempt(uuid, jsonb) from public, anon, authenticated;

-- Parents' path (now also takes exam results)
create or replace function public.elimu_save_attempts(p_items jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare it jsonb; n int := 0;
begin
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) > 200 then raise exception 'bad results'; end if;
  for it in select * from jsonb_array_elements(p_items) loop
    if not exists (select 1 from public.elimu_learners where id = (it ->> 'learner')::uuid and guardian_id = auth.uid()) then
      raise exception 'not your learner';
    end if;
    if public.elimu_put_attempt((it ->> 'learner')::uuid, it) then n := n + 1; end if;
  end loop;
  return n;
end $$;

-- Students' path: the token says who the learner is
create or replace function public.elimu_learner_save(p_token text, p_items jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare lid uuid := public.elimu_token_learner(p_token); it jsonb; n int := 0;
begin
  if lid is null then raise exception 'please log in again'; end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) > 200 then raise exception 'bad results'; end if;
  for it in select * from jsonb_array_elements(p_items) loop
    if public.elimu_put_attempt(lid, it) then n := n + 1; end if;
  end loop;
  return n;
end $$;
grant execute on function public.elimu_learner_save(text, jsonb) to anon, authenticated;

-- What a logged in student sees in the Revision Corner
create or replace function public.elimu_learner_progress(p_token text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare lid uuid := public.elimu_token_learner(p_token);
begin
  if lid is null then return null; end if;
  return (select jsonb_build_object(
    'id', k.id, 'name', k.first_name, 'grade', k.grade,
    'week_lessons', (select count(distinct a.lesson_id) from public.elimu_attempts a where a.learner_id = k.id and a.taken_at > now() - interval '7 days'),
    'average', (select round(100.0 * sum(a.score) / nullif(sum(a.total), 0)) from public.elimu_attempts a where a.learner_id = k.id),
    'done', coalesce((select jsonb_agg(distinct a.lesson_id) from public.elimu_attempts a where a.learner_id = k.id), '[]'::jsonb),
    'weakest', (select s.name from public.elimu_attempts a join public.elimu_lessons l on l.id = a.lesson_id join public.elimu_subjects s on s.id = l.subject_id
                where a.learner_id = k.id group by s.name order by sum(a.score)::numeric / sum(a.total) asc limit 1),
    'exams', coalesce((select jsonb_agg(jsonb_build_object('exam', e.exam_id, 'best', e.best, 'total', e.total)) from
                (select exam_id, max(score) best, max(total) total from public.elimu_exam_attempts where learner_id = k.id group by exam_id) e), '[]'::jsonb))
    from public.elimu_learners k where k.id = lid);
end $$;
grant execute on function public.elimu_learner_progress(text) to anon, authenticated;

-- The parent page now shows each child's student code and if a PIN is set
create or replace function public.elimu_overview() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'guardian', (select jsonb_build_object('phone', '0' || substr(phone, 4), 'sms', sms_opt_in) from public.elimu_guardians where user_id = auth.uid()),
    'can_join', public.elimu_can_join(),
    'learners', coalesce((select jsonb_agg(jsonb_build_object(
        'id', k.id, 'name', k.first_name, 'grade', k.grade, 'code', k.login_code, 'has_pin', k.pin_hash is not null,
        'week_lessons', (select count(distinct a.lesson_id) from public.elimu_attempts a where a.learner_id = k.id and a.taken_at > now() - interval '7 days'),
        'average', (select round(100.0 * sum(a.score) / nullif(sum(a.total), 0)) from public.elimu_attempts a where a.learner_id = k.id),
        'done', coalesce((select jsonb_agg(distinct a.lesson_id) from public.elimu_attempts a where a.learner_id = k.id), '[]'::jsonb),
        'weakest', (select s.name from public.elimu_attempts a join public.elimu_lessons l on l.id = a.lesson_id join public.elimu_subjects s on s.id = l.subject_id
                    where a.learner_id = k.id group by s.name having count(*) >= 1 order by sum(a.score)::numeric / sum(a.total) asc limit 1),
        'exams', (select count(*) from public.elimu_exam_attempts e where e.learner_id = k.id)
      ) order by k.created_at) from public.elimu_learners k where k.guardian_id = auth.uid()), '[]'::jsonb));
$$;

-- Content written by Sauti ya Elimu against the KICD Grade 7 curriculum designs (revised 2024)
insert into public.elimu_lessons (subject_id, number, title, objective, body, example, tip, minutes, status, is_sample, author_name, source) values
((select id from public.elimu_subjects where slug = 'grade-7-mathematics'), 1, $t$Place value and total value$t$, $t$Find the place value and total value of digits in numbers up to hundreds of millions.$t$, $t$Every digit in a number sits in a place. Starting from the right, the places are ones, tens, hundreds, thousands, ten thousands, hundred thousands, millions, ten millions and hundred millions.

The place value tells you which place a digit is in. The total value is the digit multiplied by its place value. In 345,678,912 the digit 3 is in the hundred millions place, so its total value is 3 × 100,000,000 = 300,000,000.

To read a big number, split it into groups of three digits from the right. 345,678,912 is read as three hundred and forty five million, six hundred and seventy eight thousand, nine hundred and twelve.$t$, $t$In 52,407,316 the digit 4 is in the hundred thousands place. Its total value is 4 × 100,000 = 400,000.$t$, $t$Groups of three make big numbers easy: millions, then thousands, then ones.$t$, 7, 'published', false, 'Sauti ya Elimu', $t$KICD Grade 7 Mathematics curriculum design (2024), sub strand 1.1 Whole Numbers$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 1), 1, $t$In 864,125,309, what is the place value of the digit 6?$t$, array[$t$Ten millions$t$, $t$Millions$t$, $t$Hundred millions$t$, $t$Hundred thousands$t$]::text[], 0, $t$8 is in the hundred millions place, 6 is in the ten millions place and 4 is in the millions place.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 1), 2, $t$What is the total value of 7 in 27,450,000?$t$, array[$t$70,000,000$t$, $t$7,000,000$t$, $t$700,000$t$, $t$7,450,000$t$]::text[], 1, $t$7 is in the millions place, so its total value is 7 × 1,000,000 = 7,000,000.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 1), 3, $t$Write forty million, three hundred and five thousand and twenty in symbols.$t$, array[$t$40,305,020$t$, $t$40,350,020$t$, $t$4,305,020$t$, $t$40,305,200$t$]::text[], 0, $t$Forty million is 40,000,000, three hundred and five thousand is 305,000 and twenty is 20. Together: 40,305,020.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 1), 4, $t$A county has 1,421,932 people. Which digit is in the ten thousands place?$t$, array[$t$4$t$, $t$2$t$, $t$1$t$, $t$9$t$]::text[], 1, $t$From the right: 2 ones, 3 tens, 9 hundreds, 1 thousand, 2 ten thousands.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 1), 5, $t$What is the total value of 9 in 390,000,000?$t$, array[$t$9,000,000$t$, $t$90,000,000$t$, $t$900,000,000$t$, $t$900,000$t$]::text[], 1, $t$9 is in the ten millions place, so its total value is 90,000,000.$t$);
insert into public.elimu_lessons (subject_id, number, title, objective, body, example, tip, minutes, status, is_sample, author_name, source) values
((select id from public.elimu_subjects where slug = 'grade-7-mathematics'), 2, $t$Rounding off whole numbers$t$, $t$Round off numbers to the nearest ten, hundred, thousand, million and hundred million.$t$, $t$Rounding off gives a number that is close to the real one and easier to use.

Look at the digit just to the right of the place you are rounding to. If that digit is 5 or more, add 1 to the place digit. If it is 4 or less, keep the place digit as it is. Then change every digit after it to zero.

Example: round 3,462,817 to the nearest million. The millions digit is 3. The digit to its right is 4, which is less than 5, so 3 stays. The answer is 3,000,000.$t$, $t$Round 48,650 to the nearest thousand. The thousands digit is 8 and the next digit is 6, so 8 becomes 9. The answer is 49,000.$t$, $t$5 or more, add one. 4 or less, let it rest.$t$, 6, 'published', false, 'Sauti ya Elimu', $t$KICD Grade 7 Mathematics curriculum design (2024), sub strand 1.1 Whole Numbers$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 2), 1, $t$Round 7,348 to the nearest hundred.$t$, array[$t$7,300$t$, $t$7,400$t$, $t$7,000$t$, $t$7,350$t$]::text[], 0, $t$The hundreds digit is 3 and the next digit is 4, so 3 stays: 7,300.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 2), 2, $t$Round 2,561,000 to the nearest million.$t$, array[$t$2,000,000$t$, $t$2,600,000$t$, $t$3,000,000$t$, $t$2,500,000$t$]::text[], 2, $t$The digit after the millions digit is 5, so 2 becomes 3: 3,000,000.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 2), 3, $t$A school raised KSh 184,750. What is this to the nearest ten thousand?$t$, array[$t$190,000$t$, $t$180,000$t$, $t$185,000$t$, $t$200,000$t$]::text[], 1, $t$The ten thousands digit is 8 and the next digit is 4, so 8 stays: 180,000.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 2), 4, $t$Round 649,999,999 to the nearest hundred million.$t$, array[$t$700,000,000$t$, $t$650,000,000$t$, $t$600,000,000$t$, $t$640,000,000$t$]::text[], 2, $t$The hundred millions digit is 6 and the next digit is 4, so 6 stays: 600,000,000.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 2), 5, $t$Round 95 to the nearest ten.$t$, array[$t$90$t$, $t$100$t$, $t$95$t$, $t$110$t$]::text[], 1, $t$The ones digit is 5, so 9 tens become 10 tens: 100.$t$);
insert into public.elimu_lessons (subject_id, number, title, objective, body, example, tip, minutes, status, is_sample, author_name, source) values
((select id from public.elimu_subjects where slug = 'grade-7-mathematics'), 3, $t$Even, odd and prime numbers$t$, $t$Classify natural numbers as even, odd or prime.$t$, $t$Natural numbers are the counting numbers: 1, 2, 3, 4 and so on.

An even number can be divided by 2 with nothing left over. It ends in 0, 2, 4, 6 or 8. An odd number leaves 1 when divided by 2. It ends in 1, 3, 5, 7 or 9.

A prime number has exactly two factors: 1 and itself. The prime numbers below 30 are 2, 3, 5, 7, 11, 13, 17, 19, 23 and 29. The number 1 is not prime because it has only one factor. 2 is the only even prime number.$t$, $t$15 is odd but not prime, because 15 = 3 × 5. 13 is odd and prime, because only 1 and 13 divide it exactly.$t$, $t$For a number below 121, try dividing it by 2, 3, 5 and 7. If none of them divides it exactly, the number is prime.$t$, 6, 'published', false, 'Sauti ya Elimu', $t$KICD Grade 7 Mathematics curriculum design (2024), sub strand 1.1 Whole Numbers$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 3), 1, $t$Which of these numbers is prime?$t$, array[$t$21$t$, $t$27$t$, $t$29$t$, $t$33$t$]::text[], 2, $t$21 = 3 × 7, 27 = 3 × 9 and 33 = 3 × 11. Only 1 and 29 divide 29.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 3), 2, $t$Which is the only even prime number?$t$, array[$t$0$t$, $t$2$t$, $t$4$t$, $t$1$t$]::text[], 1, $t$2 has exactly two factors, 1 and 2. Every other even number can also be divided by 2.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 3), 3, $t$How many prime numbers are there between 10 and 20?$t$, array[$t$3$t$, $t$4$t$, $t$5$t$, $t$6$t$]::text[], 1, $t$They are 11, 13, 17 and 19.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 3), 4, $t$Which statement is true?$t$, array[$t$1 is a prime number$t$, $t$All odd numbers are prime$t$, $t$9 is odd but not prime$t$, $t$2 is an odd number$t$]::text[], 2, $t$9 = 3 × 3, so it has more than two factors.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 3), 5, $t$Mutua wants to share 37 bottle tops equally among 2 to 10 friends with none left over. Can he?$t$, array[$t$Yes, among 3 friends$t$, $t$Yes, among 7 friends$t$, $t$No, because 37 is a prime number$t$]::text[], 2, $t$37 is prime, so no number from 2 to 10 divides it exactly.$t$);
insert into public.elimu_lessons (subject_id, number, title, objective, body, example, tip, minutes, status, is_sample, author_name, source) values
((select id from public.elimu_subjects where slug = 'grade-7-mathematics'), 4, $t$Tests of divisibility$t$, $t$Test if a number can be divided exactly by 2, 3, 4, 5, 6, 8, 9, 10 and 11.$t$, $t$A divisibility test tells you if a number can be divided exactly, without doing the whole division.

By 2: the last digit is even. By 3: the sum of the digits can be divided by 3. By 4: the last two digits make a number that can be divided by 4. By 5: the last digit is 0 or 5. By 6: the number passes the tests for both 2 and 3.

By 8: the last three digits make a number that can be divided by 8. By 9: the sum of the digits can be divided by 9. By 10: the last digit is 0.

By 11: add the digits in the odd places (1st, 3rd, 5th from the right) and the digits in the even places (2nd, 4th). If the difference between the two sums is 0 or can be divided by 11, the number can be divided by 11.$t$, $t$Is 2,574 divisible by 11? Odd places from the right: 4 + 5 = 9. Even places: 7 + 2 = 9. The difference is 0, so yes: 2,574 ÷ 11 = 234.$t$, $t$The tests for 3 and 9 use the sum of the digits. The tests for 2, 4 and 8 use the last one, two or three digits.$t$, 8, 'published', false, 'Sauti ya Elimu', $t$KICD Grade 7 Mathematics curriculum design (2024), sub strand 1.2 Factors$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 4), 1, $t$Which number is divisible by 3?$t$, array[$t$412$t$, $t$523$t$, $t$621$t$, $t$734$t$]::text[], 2, $t$6 + 2 + 1 = 9, and 9 can be divided by 3.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 4), 2, $t$Which number is divisible by 4?$t$, array[$t$1,318$t$, $t$2,436$t$, $t$3,102$t$, $t$5,550$t$]::text[], 1, $t$The last two digits of 2,436 are 36, and 36 ÷ 4 = 9.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 4), 3, $t$Which number is divisible by 9?$t$, array[$t$4,815$t$, $t$3,761$t$, $t$2,507$t$, $t$6,112$t$]::text[], 0, $t$4 + 8 + 1 + 5 = 18, and 18 can be divided by 9.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 4), 4, $t$A number is divisible by 6 if:$t$, array[$t$it ends in 6$t$, $t$it is divisible by both 2 and 3$t$, $t$its digits add up to 6$t$, $t$it is divisible by 2 or 3$t$]::text[], 1, $t$6 = 2 × 3, so the number must pass both tests.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 4), 5, $t$Is 7,128 divisible by 8?$t$, array[$t$Yes, because 128 ÷ 8 = 16$t$, $t$No, because 7,128 is odd$t$, $t$No, because 8 does not divide 28$t$]::text[], 0, $t$For 8, check the last three digits: 128 ÷ 8 = 16 exactly.$t$);
insert into public.elimu_lessons (subject_id, number, title, objective, body, example, tip, minutes, status, is_sample, author_name, source) values
((select id from public.elimu_subjects where slug = 'grade-7-mathematics'), 5, $t$GCD and LCM by the factor method$t$, $t$Work out the Greatest Common Divisor and the Least Common Multiple of numbers and use them in real life.$t$, $t$A factor of a number divides it exactly. A multiple of a number is that number multiplied by 1, 2, 3 and so on.

To find the GCD and the LCM by the factor method, first write each number as a product of prime factors: 12 = 2 × 2 × 3 and 18 = 2 × 3 × 3.

The Greatest Common Divisor (GCD) is the product of the prime factors the numbers share: 2 × 3 = 6.

The Least Common Multiple (LCM) uses every prime factor, each taken the greatest number of times it appears in any one of the numbers: 2 × 2 × 3 × 3 = 36.$t$, $t$Two matatus leave Machakos stage together. One is back every 12 minutes and the other every 18 minutes. They will next be at the stage together after the LCM of 12 and 18, which is 36 minutes.$t$, $t$GCD is for sharing into the biggest equal groups. LCM is for finding when things happen together again.$t$, 8, 'published', false, 'Sauti ya Elimu', $t$KICD Grade 7 Mathematics curriculum design (2024), sub strand 1.2 Factors$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 5), 1, $t$What is the GCD of 16 and 24?$t$, array[$t$4$t$, $t$8$t$, $t$16$t$, $t$48$t$]::text[], 1, $t$16 = 2 × 2 × 2 × 2 and 24 = 2 × 2 × 2 × 3. They share 2 × 2 × 2 = 8.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 5), 2, $t$What is the LCM of 4 and 6?$t$, array[$t$2$t$, $t$10$t$, $t$12$t$, $t$24$t$]::text[], 2, $t$4 = 2 × 2 and 6 = 2 × 3. LCM = 2 × 2 × 3 = 12.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 5), 3, $t$Express 60 as a product of prime factors.$t$, array[$t$2 × 30$t$, $t$2 × 2 × 3 × 5$t$, $t$4 × 15$t$, $t$2 × 3 × 10$t$]::text[], 1, $t$Every factor must be prime: 60 = 2 × 2 × 3 × 5.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 5), 4, $t$A teacher shares 24 exercise books and 36 pencils into equal packs with nothing left over. What is the greatest number of packs she can make?$t$, array[$t$6$t$, $t$12$t$, $t$24$t$, $t$72$t$]::text[], 1, $t$The GCD of 24 and 36 is 12, so she can make 12 packs of 2 books and 3 pencils each.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 5), 5, $t$Two bells ring every 6 and 8 minutes. They ring together now. After how many minutes will they ring together again?$t$, array[$t$14$t$, $t$24$t$, $t$48$t$, $t$12$t$]::text[], 1, $t$The LCM of 6 and 8 is 24.$t$);
insert into public.elimu_lessons (subject_id, number, title, objective, body, example, tip, minutes, status, is_sample, author_name, source) values
((select id from public.elimu_subjects where slug = 'grade-7-mathematics'), 8, $t$Squares and square roots$t$, $t$Find squares and square roots of whole numbers, fractions and decimals.$t$, $t$The square of a number is the number multiplied by itself. The square of 7 is 7 × 7 = 49, written as 7².

Fractions and decimals are squared in the same way: (2/3)² = 2/3 × 2/3 = 4/9, and 0.3² = 0.3 × 0.3 = 0.09.

The square root is the opposite of squaring. The square root of 49 is 7, because 7 × 7 = 49. We write √49 = 7. Numbers with whole number square roots are called perfect squares: 1, 4, 9, 16, 25, 36, 49, 64, 81 and 100.

For a fraction, find the square root of the top and of the bottom: √(9/25) = 3/5. For a big number, write it as a product of prime factors and take one from each pair: 144 = 2 × 2 × 2 × 2 × 3 × 3, so √144 = 2 × 2 × 3 = 12.$t$, $t$A square shamba has an area of 81 m². Each side is √81 = 9 m long.$t$, $t$When you square a decimal, the answer has twice as many decimal places: 0.3² = 0.09.$t$, 7, 'published', false, 'Sauti ya Elimu', $t$KICD Grade 7 Mathematics curriculum design (2024), sub strand 1.5 Squares and Square Roots$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 8), 1, $t$What is 12²?$t$, array[$t$24$t$, $t$124$t$, $t$144$t$, $t$122$t$]::text[], 2, $t$12 × 12 = 144.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 8), 2, $t$What is √64?$t$, array[$t$6$t$, $t$8$t$, $t$16$t$, $t$32$t$]::text[], 1, $t$8 × 8 = 64.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 8), 3, $t$What is 0.4²?$t$, array[$t$0.8$t$, $t$0.16$t$, $t$1.6$t$, $t$0.016$t$]::text[], 1, $t$0.4 × 0.4 = 0.16. One decimal place becomes two.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 8), 4, $t$What is √(16/49)?$t$, array[$t$4/7$t$, $t$8/49$t$, $t$16/7$t$, $t$2/7$t$]::text[], 0, $t$√16 = 4 and √49 = 7, so the answer is 4/7.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 8), 5, $t$A square classroom floor has an area of 36 m². How long is one side?$t$, array[$t$9 m$t$, $t$6 m$t$, $t$18 m$t$, $t$12 m$t$]::text[], 1, $t$√36 = 6, so each side is 6 m.$t$);
insert into public.elimu_lessons (subject_id, number, title, objective, body, example, tip, minutes, status, is_sample, author_name, source) values
((select id from public.elimu_subjects where slug = 'grade-7-mathematics'), 9, $t$Forming and simplifying algebraic expressions$t$, $t$Form algebraic expressions from real life situations and simplify them.$t$, $t$In algebra, a letter stands for a number we do not know yet. If one pen costs x shillings, then 3 pens cost 3x shillings.

An algebraic expression is made of terms, such as 3x + 2y − 5. Like terms have the same letter: 3x and 5x are like terms, but 3x and 2y are not.

To simplify an expression, bring the like terms together and add or subtract them: 4a + 3b + 2a − b = 4a + 2a + 3b − b = 6a + 2b.$t$, $t$Wanjiru bought 2 books at y shillings each and 3 rulers at r shillings each. The total cost is 2y + 3r shillings.$t$, $t$Only like terms can be added. 3x + 2y stays as it is.$t$, 7, 'published', false, 'Sauti ya Elimu', $t$KICD Grade 7 Mathematics curriculum design (2024), sub strand 2.1 Algebraic Expressions$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 9), 1, $t$Simplify 5x + 3x.$t$, array[$t$8x$t$, $t$15x$t$, $t$8x²$t$, $t$53x$t$]::text[], 0, $t$5 x plus 3 x is 8 x.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 9), 2, $t$Simplify 7a + 2b − 3a + 4b.$t$, array[$t$4a + 6b$t$, $t$10a + 6b$t$, $t$4a + 2b$t$, $t$10ab$t$]::text[], 0, $t$7a − 3a = 4a and 2b + 4b = 6b.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 9), 3, $t$A mango costs m shillings. What is the cost of 6 mangoes?$t$, array[$t$m + 6$t$, $t$6m$t$, $t$m ÷ 6$t$, $t$6 + m$t$]::text[], 1, $t$6 mangoes at m shillings each cost 6 × m = 6m shillings.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 9), 4, $t$Kamau is k years old. His sister is 4 years older. What is her age?$t$, array[$t$4k$t$, $t$k − 4$t$, $t$k + 4$t$, $t$k ÷ 4$t$]::text[], 2, $t$Older by 4 years means add 4: k + 4.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 9), 5, $t$Simplify 9p − 4p + q.$t$, array[$t$5p + q$t$, $t$13p + q$t$, $t$5pq$t$, $t$6pq$t$]::text[], 0, $t$9p − 4p = 5p. q is not a like term, so it stays: 5p + q.$t$);
insert into public.elimu_lessons (subject_id, number, title, objective, body, example, tip, minutes, status, is_sample, author_name, source) values
((select id from public.elimu_subjects where slug = 'grade-7-mathematics'), 10, $t$Solving linear equations$t$, $t$Form and solve linear equations in one unknown.$t$, $t$A linear equation has an equals sign and one unknown, such as x + 5 = 12.

To solve it, find the value of the unknown that makes both sides equal. Whatever you do to one side, do the same to the other side so that it stays balanced.

x + 5 = 12. Subtract 5 from both sides: x = 7.

3y = 21. Divide both sides by 3: y = 7.

2m − 4 = 10. Add 4 to both sides: 2m = 14. Divide both sides by 2: m = 7.

Always check by putting your answer back: 2 × 7 − 4 = 10. Correct.$t$, $t$Achieng thought of a number, multiplied it by 4 and added 3. She got 31. So 4n + 3 = 31, then 4n = 28, and n = 7.$t$, $t$An equation is like a weighing balance: keep both sides equal at every step.$t$, 8, 'published', false, 'Sauti ya Elimu', $t$KICD Grade 7 Mathematics curriculum design (2024), sub strand 2.2 Linear Equations$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 10), 1, $t$Solve x + 9 = 15.$t$, array[$t$24$t$, $t$6$t$, $t$9$t$, $t$15$t$]::text[], 1, $t$Subtract 9 from both sides: x = 6.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 10), 2, $t$Solve 5y = 35.$t$, array[$t$30$t$, $t$40$t$, $t$7$t$, $t$175$t$]::text[], 2, $t$Divide both sides by 5: y = 7.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 10), 3, $t$Solve 3m − 2 = 13.$t$, array[$t$5$t$, $t$11/3$t$, $t$15$t$, $t$3$t$]::text[], 0, $t$Add 2: 3m = 15. Divide by 3: m = 5.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 10), 4, $t$A trader had some eggs. She sold 12 and remained with 18. Which equation shows this?$t$, array[$t$e + 12 = 18$t$, $t$e − 12 = 18$t$, $t$12e = 18$t$, $t$e ÷ 12 = 18$t$]::text[], 1, $t$She started with e eggs and took away 12, leaving 18.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-mathematics' and l.number = 10), 5, $t$Solve n ÷ 4 = 6.$t$, array[$t$1.5$t$, $t$10$t$, $t$24$t$, $t$2$t$]::text[], 2, $t$Multiply both sides by 4: n = 24.$t$);
insert into public.elimu_lessons (subject_id, number, title, objective, body, example, tip, minutes, status, is_sample, author_name, source) values
((select id from public.elimu_subjects where slug = 'grade-7-english'), 2, $t$Count and non count nouns$t$, $t$Identify count and non count nouns and use singular and plural forms correctly.$t$, $t$Count nouns name things we can count one by one: one book, two books; a goat, five goats. They have a singular form (one) and a plural form (more than one).

Non count nouns name things we cannot count one by one, such as water, sugar, milk, advice, information and furniture. They do not take s, and we do not use a or an with them. We say some water, a lot of sugar or a piece of advice.

We use many with count nouns (many books) and much with non count nouns (much water). Few goes with count nouns and little goes with non count nouns.$t$, $t$There are many children in the class, but there is little water in the tank.$t$, $t$If you can put a number in front of it, it is a count noun.$t$, 6, 'published', false, 'Sauti ya Elimu', $t$KICD Grade 7 English curriculum design (2024), sub strand 2.3.1 Word Classes: Nouns$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-english' and l.number = 2), 1, $t$Which of these is a non count noun?$t$, array[$t$chair$t$, $t$pencil$t$, $t$milk$t$, $t$cow$t$]::text[], 2, $t$We cannot count milk one by one. We say some milk or a cup of milk.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-english' and l.number = 2), 2, $t$Choose the correct sentence.$t$, array[$t$She gave me an advice.$t$, $t$She gave me some advice.$t$, $t$She gave me advices.$t$]::text[], 1, $t$Advice is a non count noun, so it takes some, not an, and has no s.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-english' and l.number = 2), 3, $t$How ___ sugar do we need?$t$, array[$t$many$t$, $t$much$t$, $t$few$t$]::text[], 1, $t$Sugar is a non count noun, so we use much.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-english' and l.number = 2), 4, $t$What is the plural of child?$t$, array[$t$childs$t$, $t$children$t$, $t$childrens$t$]::text[], 1, $t$Child is irregular: one child, two children.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-english' and l.number = 2), 5, $t$There are very ___ matatus on the road today.$t$, array[$t$few$t$, $t$little$t$, $t$much$t$]::text[], 0, $t$Matatus can be counted, so we use few.$t$);
insert into public.elimu_lessons (subject_id, number, title, objective, body, example, tip, minutes, status, is_sample, author_name, source) values
((select id from public.elimu_subjects where slug = 'grade-7-english'), 3, $t$Regular and irregular verbs$t$, $t$Use regular and irregular verbs to talk about the past, present and future.$t$, $t$A verb is a doing word. It tells us what someone or something does: run, write, eat.

Verbs change to show time, which we call tense. Regular verbs form the past tense by adding d or ed: walk becomes walked, dance becomes danced, carry becomes carried.

Irregular verbs change in their own way and must be learnt: go becomes went, eat becomes ate, write becomes wrote, see becomes saw and buy becomes bought. Some do not change at all: cut, put and hit.

For the future, we use will before the verb: I will walk, she will write.$t$, $t$Today I wash my uniform. Yesterday I washed it. Tomorrow I will wash it again. Today I go to school. Yesterday I went to school.$t$, $t$Say your sentence with "yesterday" in front to check the past tense.$t$, 6, 'published', false, 'Sauti ya Elimu', $t$KICD Grade 7 English curriculum design (2024), sub strand 3.3.1 Verbs and Tense$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-english' and l.number = 3), 1, $t$What is the past tense of play?$t$, array[$t$plaied$t$, $t$played$t$, $t$plays$t$, $t$playing$t$]::text[], 1, $t$Play is regular, so we add ed: played.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-english' and l.number = 3), 2, $t$Which verb is irregular?$t$, array[$t$jump$t$, $t$cook$t$, $t$swim$t$, $t$clean$t$]::text[], 2, $t$Swim becomes swam in the past, not swimmed.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-english' and l.number = 3), 3, $t$Choose the correct sentence.$t$, array[$t$Yesterday we goed to the market.$t$, $t$Yesterday we went to the market.$t$, $t$Yesterday we go to the market.$t$]::text[], 1, $t$Go is irregular. Its past tense is went.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-english' and l.number = 3), 4, $t$What is the past tense of buy?$t$, array[$t$buyed$t$, $t$bought$t$, $t$brought$t$, $t$buys$t$]::text[], 1, $t$Buy becomes bought. Brought is the past tense of bring.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-english' and l.number = 3), 5, $t$Tomorrow, Otieno ___ the goats.$t$, array[$t$fed$t$, $t$feeds$t$, $t$will feed$t$]::text[], 2, $t$Tomorrow is the future, so we use will feed.$t$);
insert into public.elimu_lessons (subject_id, number, title, objective, body, example, tip, minutes, status, is_sample, author_name, source) values
((select id from public.elimu_subjects where slug = 'grade-7-english'), 4, $t$Comparative and superlative adjectives$t$, $t$Use comparative and superlative adjectives to compare people and things.$t$, $t$An adjective describes a noun: a tall tree, a kind teacher.

We use the comparative form to compare two things. For short adjectives, add er: tall becomes taller. For long adjectives, use more: beautiful becomes more beautiful. We often use than: Mutua is taller than Musyoka.

We use the superlative form to compare three or more things. Add est or use most, together with the: Mutua is the tallest boy in the class. This is the most beautiful garden.

Some adjectives are irregular: good, better, best; bad, worse, worst.

Watch the spelling: big becomes bigger and biggest, and happy becomes happier and happiest.$t$, $t$Nairobi is bigger than Machakos. Mount Kenya is the highest mountain in Kenya.$t$, $t$Two things: er or more. Three or more: the est or the most.$t$, 6, 'published', false, 'Sauti ya Elimu', $t$KICD Grade 7 English curriculum design (2024), sub strand 5.3.1 Comparative and Superlative Adjectives$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-english' and l.number = 4), 1, $t$What is the comparative form of fast?$t$, array[$t$fastest$t$, $t$faster$t$, $t$more fast$t$]::text[], 1, $t$Fast is short, so we add er to compare two things.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-english' and l.number = 4), 2, $t$Lake Victoria is the ___ lake in Africa.$t$, array[$t$larger$t$, $t$largest$t$, $t$most large$t$]::text[], 1, $t$We are comparing it with all the lakes in Africa, so we use the superlative.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-english' and l.number = 4), 3, $t$What is the superlative form of good?$t$, array[$t$goodest$t$, $t$better$t$, $t$best$t$]::text[], 2, $t$Good is irregular: good, better, best.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-english' and l.number = 4), 4, $t$Choose the correct sentence.$t$, array[$t$This book is more interesting than that one.$t$, $t$This book is interestinger than that one.$t$, $t$This book is most interesting than that one.$t$]::text[], 0, $t$Interesting is a long adjective, so we use more ... than.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-english' and l.number = 4), 5, $t$What is the comparative form of happy?$t$, array[$t$happyer$t$, $t$happier$t$, $t$happiest$t$]::text[], 1, $t$Change y to i and add er: happier.$t$);
insert into public.elimu_lessons (subject_id, number, title, objective, body, example, tip, minutes, status, is_sample, author_name, source) values
((select id from public.elimu_subjects where slug = 'grade-7-english'), 5, $t$Adverbs of time, place and manner$t$, $t$Identify and use adverbs of time, place and manner.$t$, $t$An adverb tells us more about a verb.

Adverbs of manner tell us how something is done: slowly, quickly, carefully, loudly. Many of them end in ly.

Adverbs of time tell us when something happens: today, yesterday, now, soon, early, later.

Adverbs of place tell us where something happens: here, there, outside, inside, everywhere, nearby.$t$, $t$The pupils sang loudly (how) outside (where) yesterday (when).$t$, $t$Ask how, when or where about the verb. The answer is the adverb.$t$, 5, 'published', false, 'Sauti ya Elimu', $t$KICD Grade 7 English curriculum design (2024), sub strand 6.3.1 Word Classes: Adverbs$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-english' and l.number = 5), 1, $t$"Kamene wrote her composition carefully." Carefully is an adverb of:$t$, array[$t$time$t$, $t$place$t$, $t$manner$t$]::text[], 2, $t$Carefully tells us how she wrote.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-english' and l.number = 5), 2, $t$Which word is an adverb of time?$t$, array[$t$quickly$t$, $t$tomorrow$t$, $t$upstairs$t$, $t$slowly$t$]::text[], 1, $t$Tomorrow tells us when.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-english' and l.number = 5), 3, $t$"The children are playing outside." Which word is the adverb?$t$, array[$t$children$t$, $t$playing$t$, $t$outside$t$, $t$are$t$]::text[], 2, $t$Outside tells us where they are playing.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-english' and l.number = 5), 4, $t$The old man walked ___ up the hill.$t$, array[$t$slowly$t$, $t$yesterday$t$, $t$there$t$]::text[], 0, $t$Slowly tells us how he walked.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-english' and l.number = 5), 5, $t$Which word is an adverb of place?$t$, array[$t$here$t$, $t$soon$t$, $t$happily$t$, $t$early$t$]::text[], 0, $t$Here tells us where.$t$);
insert into public.elimu_lessons (subject_id, number, title, objective, body, example, tip, minutes, status, is_sample, author_name, source) values
((select id from public.elimu_subjects where slug = 'grade-7-english'), 6, $t$Personal and possessive pronouns$t$, $t$Tell personal pronouns from possessive pronouns and use them correctly.$t$, $t$A pronoun takes the place of a noun, so we do not repeat the noun.

Personal pronouns stand for people or things. As the subject we use I, you, he, she, it, we and they. As the object we use me, you, him, her, it, us and them. Example: Juma is late. He missed the bus. The teacher called him.

Possessive pronouns show ownership and stand alone: mine, yours, his, hers, ours, theirs. Example: This bag is mine. That one is hers.

Do not mix them up with possessive adjectives, which come before a noun: my bag, her book, their house. Possessive pronouns never take an apostrophe: write yours, not your's.$t$, $t$Wanza and I cleaned the classroom. We were praised. The clean classroom is ours.$t$, $t$If the word stands alone and shows who owns something, it is a possessive pronoun.$t$, 6, 'published', false, 'Sauti ya Elimu', $t$KICD Grade 7 English curriculum design (2024), sub strand 7.3.1 Personal and Possessive Pronouns$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-english' and l.number = 6), 1, $t$Akinyi lost ___ pen.$t$, array[$t$her$t$, $t$hers$t$, $t$she$t$]::text[], 0, $t$Her comes before the noun pen.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-english' and l.number = 6), 2, $t$This pencil is not mine. It is ___.$t$, array[$t$your$t$, $t$yours$t$, $t$your's$t$]::text[], 1, $t$Yours stands alone and never takes an apostrophe.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-english' and l.number = 6), 3, $t$Which of these is a possessive pronoun?$t$, array[$t$they$t$, $t$theirs$t$, $t$them$t$, $t$their$t$]::text[], 1, $t$Theirs stands alone and shows ownership.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-english' and l.number = 6), 4, $t$Choose the correct sentence.$t$, array[$t$Me and Otieno went home.$t$, $t$Otieno and I went home.$t$, $t$Otieno and me went home.$t$]::text[], 1, $t$As the subject we use I, and it is polite to name the other person first.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-english' and l.number = 6), 5, $t$"The goats are ours." The pronoun ours shows:$t$, array[$t$who owns the goats$t$, $t$where the goats are$t$, $t$how many goats there are$t$]::text[], 0, $t$Possessive pronouns show ownership.$t$);
insert into public.elimu_lessons (subject_id, number, title, objective, body, example, tip, minutes, status, is_sample, author_name, source) values
((select id from public.elimu_subjects where slug = 'grade-7-integrated-science'), 1, $t$Introduction to Integrated Science$t$, $t$Name the components of Integrated Science and explain why science matters in daily life.$t$, $t$Integrated Science brings together three branches of science, studied as one subject.

Biology is the study of living things, such as plants, animals and the human body. Chemistry is the study of substances, what they are made of and how they change. Physics is the study of matter, energy and forces, such as light, heat, electricity and motion.

Science helps us every day. In health, it gives us medicines and vaccines. In agriculture, it helps farmers choose good seeds and fertilisers. At home, it explains cooking, cleaning and saving energy. In industry and transport, it gives us machines, phones and vehicles. It also helps us look after the environment.$t$, $t$A solar water heater uses physics (heat from the sun). Knowing that boiling water kills germs uses biology.$t$, $t$Biology is about life, chemistry is about substances, and physics is about energy and forces.$t$, 6, 'published', false, 'Sauti ya Elimu', $t$KICD Grade 7 Integrated Science curriculum design (2024), sub strand 1.1 Introduction to Integrated Science$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 1), 1, $t$Which branch of science studies living things?$t$, array[$t$Physics$t$, $t$Chemistry$t$, $t$Biology$t$]::text[], 2, $t$Biology is the study of living things.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 1), 2, $t$The study of electricity and light belongs to:$t$, array[$t$Physics$t$, $t$Biology$t$, $t$Chemistry$t$]::text[], 0, $t$Physics studies energy and forces, including electricity and light.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 1), 3, $t$Which is a use of science in agriculture?$t$, array[$t$Making music$t$, $t$Developing better seeds$t$, $t$Writing stories$t$]::text[], 1, $t$Scientists develop seeds that grow well and resist disease.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 1), 4, $t$Chemistry is the study of:$t$, array[$t$stars$t$, $t$substances and how they change$t$, $t$plants only$t$]::text[], 1, $t$Chemistry studies what substances are made of and how they change.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 1), 5, $t$Vaccines that protect children from disease are an example of science in:$t$, array[$t$health$t$, $t$transport$t$, $t$sports$t$]::text[], 0, $t$Vaccines are a medical use of science.$t$);
insert into public.elimu_lessons (subject_id, number, title, objective, body, example, tip, minutes, status, is_sample, author_name, source) values
((select id from public.elimu_subjects where slug = 'grade-7-integrated-science'), 2, $t$Laboratory hazards and their symbols$t$, $t$Identify common hazards and their symbols in the laboratory and explain causes of accidents.$t$, $t$A laboratory is a room where scientific experiments are done. Some substances and apparatus in it can cause harm. These are called hazards.

Containers carry hazard symbols to warn us. Flammable (a flame): catches fire easily, such as methylated spirit, so keep it away from flames. Corrosive (liquid dropping onto a hand and a surface): burns skin and eats into materials, such as concentrated acids. Toxic (a skull and crossbones): can kill or cause serious harm if swallowed, breathed in or touched. Harmful or irritant (an exclamation mark): can irritate the skin, eyes or breathing. Oxidising (a flame over a circle): makes other substances burn more fiercely. Radioactive (a symbol with three blades): gives off harmful radiation.

Common causes of accidents are running in the laboratory, eating or drinking there, tasting or smelling chemicals directly, not reading labels, and touching hot apparatus with bare hands.$t$, $t$A bottle of methylated spirit shows the flame symbol, so it must never be opened near a lit Bunsen burner.$t$, $t$Read the label and its symbol before you touch any container.$t$, 7, 'published', false, 'Sauti ya Elimu', $t$KICD Grade 7 Integrated Science curriculum design (2024), sub strand 1.2 Laboratory Safety$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 2), 1, $t$A skull and crossbones on a bottle means the substance is:$t$, array[$t$flammable$t$, $t$toxic$t$, $t$corrosive$t$, $t$radioactive$t$]::text[], 1, $t$The skull and crossbones warns of a toxic, poisonous substance.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 2), 2, $t$Methylated spirit catches fire easily. Which symbol does its bottle carry?$t$, array[$t$flammable$t$, $t$corrosive$t$, $t$toxic$t$]::text[], 0, $t$Substances that catch fire easily are flammable.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 2), 3, $t$A substance that burns skin and eats into materials is:$t$, array[$t$oxidising$t$, $t$corrosive$t$, $t$harmful$t$]::text[], 1, $t$Corrosive substances destroy skin and materials.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 2), 4, $t$Which of these can cause an accident in the laboratory?$t$, array[$t$Reading labels before use$t$, $t$Eating food in the laboratory$t$, $t$Wearing a lab coat$t$]::text[], 1, $t$Food can pick up chemicals and be swallowed with them.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 2), 5, $t$The safest way to smell a gas in the laboratory is to:$t$, array[$t$put your nose right at the mouth of the container$t$, $t$wave the gas gently towards your nose with your hand$t$, $t$taste it first$t$]::text[], 1, $t$Wafting lets you smell a small amount safely.$t$);
insert into public.elimu_lessons (subject_id, number, title, objective, body, example, tip, minutes, status, is_sample, author_name, source) values
((select id from public.elimu_subjects where slug = 'grade-7-integrated-science'), 3, $t$First aid in the laboratory$t$, $t$Describe first aid measures for common laboratory accidents.$t$, $t$First aid is the help given to an injured person before they get full medical care. Always tell the teacher at once.

Burns and scalds: cool the area under clean, cold running water for at least 10 minutes. Do not apply butter, oil or toothpaste. Cover it loosely with a clean cloth.

Chemicals on the skin: wash the area with plenty of clean running water and remove any splashed clothing.

Chemicals in the eye: wash the eye gently with plenty of clean running water for several minutes, keeping it open. Do not rub it.

Cuts: press on the cut with a clean cloth to stop the bleeding, then cover it with a clean dressing.

Swallowed chemicals: do not make the person vomit. Rinse the mouth with water and get medical help at once.

Every laboratory should have a first aid kit with bandages, cotton wool, gloves, scissors, a clean towel and an antiseptic.$t$, $t$Kioko spilled a little dilute acid on his hand. He washed it at once under the tap with plenty of water and told the teacher.$t$, $t$For burns and chemical splashes: water first, then the teacher.$t$, 6, 'published', false, 'Sauti ya Elimu', $t$KICD Grade 7 Integrated Science curriculum design (2024), sub strand 1.2 Laboratory Safety$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 3), 1, $t$What should you do first for a small burn?$t$, array[$t$Apply butter$t$, $t$Cool it under cold running water$t$, $t$Cover it with toothpaste$t$]::text[], 1, $t$Cold running water cools the skin and reduces the damage.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 3), 2, $t$A chemical splashes into a learner's eye. What should be done?$t$, array[$t$Rub the eye hard$t$, $t$Wash the eye with plenty of clean water$t$, $t$Close the eye and wait$t$]::text[], 1, $t$Plenty of clean running water washes the chemical out.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 3), 3, $t$A learner swallows a chemical. What is the right first aid?$t$, array[$t$Make the learner vomit$t$, $t$Rinse the mouth with water and get medical help$t$, $t$Give the learner food$t$]::text[], 1, $t$Vomiting can burn the throat again. Rinse and get help quickly.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 3), 4, $t$How do you stop bleeding from a cut?$t$, array[$t$Press on it with a clean cloth$t$, $t$Wash it with acid$t$, $t$Leave it open$t$]::text[], 0, $t$Pressure with a clean cloth slows and stops bleeding.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 3), 5, $t$Which item belongs in a first aid kit?$t$, array[$t$Bandage$t$, $t$Bunsen burner$t$, $t$Test tube rack$t$]::text[], 0, $t$Bandages are used to cover wounds.$t$);
insert into public.elimu_lessons (subject_id, number, title, objective, body, example, tip, minutes, status, is_sample, author_name, source) values
((select id from public.elimu_subjects where slug = 'grade-7-integrated-science'), 4, $t$Laboratory apparatus and their uses$t$, $t$Use and care for common apparatus in the laboratory.$t$, $t$Apparatus are the tools we use in the laboratory. Each one has a special use.

For measuring: a measuring cylinder measures the volume of liquids, a thermometer measures temperature, a beam balance or electronic balance measures mass, a stopwatch measures time and a metre rule measures length. A beaker holds liquids and gives only a rough volume.

For heating: a Bunsen burner gives a flame, a tripod stand with a wire gauze holds a beaker over the flame, tongs hold hot objects and a test tube holder holds a test tube while it is heated.

For holding and mixing: test tubes, a test tube rack, a conical flask, a funnel and a glass rod for stirring.

Care: wash and dry apparatus after use, put them back in their place, never heat a measuring cylinder, and report anything broken. When reading a measuring cylinder, keep your eye level with the bottom of the curved surface of the water, called the meniscus.$t$, $t$To find the volume of water in a bottle, Mwende pours it into a measuring cylinder and reads 250 cm³ with her eye level with the meniscus.$t$, $t$Measure with cylinders, heat with burners, hold hot things with tongs.$t$, 7, 'published', false, 'Sauti ya Elimu', $t$KICD Grade 7 Integrated Science curriculum design (2024), sub strand 1.3 Laboratory Apparatus and Instruments$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 4), 1, $t$Which apparatus measures the volume of a liquid accurately?$t$, array[$t$Beaker$t$, $t$Measuring cylinder$t$, $t$Tripod stand$t$]::text[], 1, $t$A measuring cylinder has fine markings for accurate volume.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 4), 2, $t$Which instrument measures temperature?$t$, array[$t$Thermometer$t$, $t$Balance$t$, $t$Stopwatch$t$]::text[], 0, $t$A thermometer measures how hot or cold something is.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 4), 3, $t$Which apparatus is used to hold a hot crucible?$t$, array[$t$Tongs$t$, $t$Funnel$t$, $t$Glass rod$t$]::text[], 0, $t$Tongs keep your fingers away from hot objects.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 4), 4, $t$When reading a measuring cylinder, your eye should be:$t$, array[$t$above the liquid$t$, $t$level with the bottom of the meniscus$t$, $t$below the cylinder$t$]::text[], 1, $t$Reading at eye level avoids a wrong reading.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 4), 5, $t$Which apparatus should never be heated?$t$, array[$t$Test tube$t$, $t$Measuring cylinder$t$, $t$Beaker$t$]::text[], 1, $t$Heat spoils the markings and can crack a measuring cylinder.$t$);
insert into public.elimu_lessons (subject_id, number, title, objective, body, example, tip, minutes, status, is_sample, author_name, source) values
((select id from public.elimu_subjects where slug = 'grade-7-integrated-science'), 5, $t$SI units for basic and derived quantities$t$, $t$Use SI units for basic and derived quantities in science.$t$, $t$Scientists all over the world use the same units, called SI units (the International System of Units).

Basic quantities and their SI units: length in metres (m), mass in kilograms (kg), time in seconds (s), temperature in kelvin (K) and electric current in amperes (A).

Derived quantities are worked out from basic ones. Area is length × length, in square metres (m²). Volume is length × length × length, in cubic metres (m³). Density is mass ÷ volume, in kilograms per cubic metre (kg/m³). Speed is distance ÷ time, in metres per second (m/s).

Smaller and bigger units help with everyday sizes: 1 kilometre = 1,000 metres, 1 metre = 100 centimetres, 1 kilogram = 1,000 grams and 1 litre = 1,000 cm³.$t$, $t$A boda boda covers 100 metres in 10 seconds. Its speed is 100 ÷ 10 = 10 m/s.$t$, $t$The five basic units to remember: metre, kilogram, second, kelvin, ampere.$t$, 6, 'published', false, 'Sauti ya Elimu', $t$KICD Grade 7 Integrated Science curriculum design (2024), sub strand 1.3 Laboratory Apparatus and Instruments$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 5), 1, $t$What is the SI unit of mass?$t$, array[$t$Gram$t$, $t$Kilogram$t$, $t$Pound$t$]::text[], 1, $t$The SI unit of mass is the kilogram.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 5), 2, $t$What is the SI unit of time?$t$, array[$t$Minute$t$, $t$Hour$t$, $t$Second$t$]::text[], 2, $t$The SI unit of time is the second.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 5), 3, $t$Area is measured in:$t$, array[$t$m$t$, $t$m²$t$, $t$m³$t$]::text[], 1, $t$Area is length × length, so square metres.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 5), 4, $t$Which of these is a derived quantity?$t$, array[$t$Length$t$, $t$Mass$t$, $t$Speed$t$, $t$Time$t$]::text[], 2, $t$Speed is worked out from distance and time.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 5), 5, $t$How many grams are there in 2.5 kg?$t$, array[$t$250$t$, $t$2,500$t$, $t$25,000$t$, $t$25$t$]::text[], 1, $t$2.5 × 1,000 = 2,500 grams.$t$);
insert into public.elimu_lessons (subject_id, number, title, objective, body, example, tip, minutes, status, is_sample, author_name, source) values
((select id from public.elimu_subjects where slug = 'grade-7-integrated-science'), 6, $t$Separating homogeneous mixtures$t$, $t$Separate homogeneous mixtures using the right methods and name their uses in daily life.$t$, $t$A mixture is made of two or more substances that are not joined chemically. A homogeneous mixture looks the same all through, like salt dissolved in water. A solution is a homogeneous mixture.

Evaporation: heat salty water until all the water goes off as vapour. The salt is left behind. Salt is obtained from sea water this way at the salt works near Malindi.

Crystallisation: heat the solution until it is concentrated, then leave it to cool. Crystals form, such as sugar or copper(II) sulphate crystals.

Simple distillation: boil the solution and cool the vapour in a condenser. Pure water, called the distillate, is collected and the solid stays behind. Distilled water is used in car batteries and hospitals.

Fractional distillation: separates liquids that mix, such as ethanol and water, because they boil at different temperatures. Oil refineries use it to separate crude oil into petrol, kerosene and diesel.

Chromatography: separates the colours in an ink or dye. A spot of ink on filter paper is dipped in water, and the colours move up the paper at different speeds.$t$, $t$To get clean drinking water from salty water, boil it and collect the steam on a cold surface. The drops are pure water and the salt stays behind. This is simple distillation.$t$, $t$To keep the solid, evaporate. To keep the liquid, distil.$t$, 8, 'published', false, 'Sauti ya Elimu', $t$KICD Grade 7 Integrated Science curriculum design (2024), sub strand 2.1 Mixtures$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 6), 1, $t$Which method gets salt back from a salt solution?$t$, array[$t$Evaporation$t$, $t$Filtration$t$, $t$Chromatography$t$]::text[], 0, $t$Evaporation drives off the water and leaves the salt.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 6), 2, $t$Which method separates the colours in an ink?$t$, array[$t$Distillation$t$, $t$Chromatography$t$, $t$Evaporation$t$]::text[], 1, $t$In chromatography the colours travel up the paper at different speeds.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 6), 3, $t$Which method collects pure water from salty water?$t$, array[$t$Evaporation$t$, $t$Simple distillation$t$, $t$Crystallisation$t$]::text[], 1, $t$Distillation cools the vapour back into pure water.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 6), 4, $t$Ethanol and water can be separated by fractional distillation because:$t$, array[$t$they have different colours$t$, $t$they boil at different temperatures$t$, $t$one of them is a solid$t$]::text[], 1, $t$The liquid with the lower boiling point turns to vapour first.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 6), 5, $t$Which of these is a homogeneous mixture?$t$, array[$t$Sand and water$t$, $t$Sugar dissolved in water$t$, $t$Beans and maize$t$]::text[], 1, $t$Dissolved sugar looks the same all through the water.$t$);
insert into public.elimu_lessons (subject_id, number, title, objective, body, example, tip, minutes, status, is_sample, author_name, source) values
((select id from public.elimu_subjects where slug = 'grade-7-integrated-science'), 7, $t$Acids, bases and indicators$t$, $t$Use indicators to classify substances as acidic, basic or neutral and state their uses.$t$, $t$Many substances at home are acids or bases. Acids taste sour, such as lemon juice, vinegar and sour milk. Bases feel slippery, such as soap, toothpaste, baking soda and wood ash solution. Never taste laboratory chemicals.

An indicator changes colour to show if a substance is an acid or a base. Litmus paper is a common indicator: an acid turns blue litmus red, and a base turns red litmus blue. A neutral substance, such as pure water, changes neither.

You can make a plant extract indicator by crushing coloured flowers or red cabbage in water and filtering it. It shows one colour in acids and another in bases.

The pH scale runs from 0 to 14. Below 7 is acidic, 7 is neutral and above 7 is basic. Universal indicator shows the pH by its colour.

Uses: farmers add lime to soil that is too acidic, antacid tablets (bases) ease stomach acidity, and vinegar is used to preserve food.$t$, $t$Wairimu dipped red litmus paper into soapy water. It turned blue, so the soapy water is a base.$t$, $t$B for base, B for blue: a base turns red litmus blue.$t$, 8, 'published', false, 'Sauti ya Elimu', $t$KICD Grade 7 Integrated Science curriculum design (2024), sub strand 2.2 Acids, Bases and Indicators$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 7), 1, $t$Lemon juice is:$t$, array[$t$an acid$t$, $t$a base$t$, $t$neutral$t$]::text[], 0, $t$Lemon juice tastes sour and turns blue litmus red.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 7), 2, $t$A base turns red litmus paper:$t$, array[$t$blue$t$, $t$red$t$, $t$yellow$t$]::text[], 0, $t$Bases turn red litmus blue.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 7), 3, $t$A substance with pH 7 is:$t$, array[$t$acidic$t$, $t$neutral$t$, $t$basic$t$]::text[], 1, $t$pH 7 is the middle of the scale: neutral.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 7), 4, $t$Which of these is a base?$t$, array[$t$Vinegar$t$, $t$Toothpaste$t$, $t$Lemon juice$t$]::text[], 1, $t$Toothpaste is a mild base. Vinegar and lemon juice are acids.$t$);
insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-7-integrated-science' and l.number = 7), 5, $t$Farmers add lime to soil to:$t$, array[$t$make it more acidic$t$, $t$reduce its acidity$t$, $t$change its colour$t$]::text[], 1, $t$Lime is a base, so it neutralises acid in the soil.$t$);
insert into public.elimu_exams (subject_id, code, title, minutes, instructions, total_marks, status, source) values
((select id from public.elimu_subjects where slug = 'grade-7-mathematics'), $t$SYE-G7-MAT-01$t$, $t$Grade 7 Mathematics Revision Paper 1: Numbers and Algebra$t$, 75, $t$Answer all the questions. Section A: choose the correct answer. Section B: show all your working in the spaces provided. Calculators are not allowed.$t$, 40, 'published', $t$KICD Grade 7 Mathematics curriculum design (2024), strands 1.0 Numbers and 2.0 Algebra$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-MAT-01$t$), 'A', 1, $t$What is the total value of the digit 6 in 462,031,875?$t$, array[$t$6,000,000$t$, $t$60,000,000$t$, $t$600,000$t$, $t$600,000,000$t$]::text[], 1);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-MAT-01$t$ and i.number = 1), 1, $t$60,000,000 (6 is in the ten millions place).$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-MAT-01$t$), 'A', 2, $t$How is 38,000,407 written in words?$t$, array[$t$Thirty eight million, four hundred and seven$t$, $t$Thirty eight million, forty seven$t$, $t$Thirty eight thousand, four hundred and seven$t$, $t$Three hundred and eight million, four hundred and seven$t$]::text[], 1);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-MAT-01$t$ and i.number = 2), 0, $t$Thirty eight million, four hundred and seven.$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-MAT-01$t$), 'A', 3, $t$Round 5,749,621 to the nearest hundred thousand.$t$, array[$t$5,800,000$t$, $t$5,700,000$t$, $t$5,750,000$t$, $t$6,000,000$t$]::text[], 1);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-MAT-01$t$ and i.number = 3), 1, $t$5,700,000 (the digit after 7 is 4).$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-MAT-01$t$), 'A', 4, $t$Which of these numbers is prime?$t$, array[$t$51$t$, $t$57$t$, $t$59$t$, $t$63$t$]::text[], 1);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-MAT-01$t$ and i.number = 4), 2, $t$59. (51 = 3 × 17, 57 = 3 × 19, 63 = 7 × 9.)$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-MAT-01$t$), 'A', 5, $t$What is the next number in the sequence 3, 7, 11, 15, ...?$t$, array[$t$18$t$, $t$19$t$, $t$20$t$, $t$21$t$]::text[], 1);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-MAT-01$t$ and i.number = 5), 1, $t$19 (add 4 each time).$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-MAT-01$t$), 'A', 6, $t$Which number is divisible by 11?$t$, array[$t$3,421$t$, $t$4,335$t$, $t$5,265$t$, $t$6,117$t$]::text[], 1);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-MAT-01$t$ and i.number = 6), 0, $t$3,421: (1 + 4) − (2 + 3) = 0.$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-MAT-01$t$), 'A', 7, $t$What is the GCD of 18 and 30?$t$, array[$t$3$t$, $t$6$t$, $t$9$t$, $t$90$t$]::text[], 1);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-MAT-01$t$ and i.number = 7), 1, $t$6.$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-MAT-01$t$), 'A', 8, $t$What is the LCM of 8 and 12?$t$, array[$t$4$t$, $t$24$t$, $t$48$t$, $t$96$t$]::text[], 1);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-MAT-01$t$ and i.number = 8), 1, $t$24.$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-MAT-01$t$), 'A', 9, $t$Work out 2/3 + 1/4.$t$, array[$t$3/7$t$, $t$3/12$t$, $t$11/12$t$, $t$2/12$t$]::text[], 1);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-MAT-01$t$ and i.number = 9), 2, $t$8/12 + 3/12 = 11/12.$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-MAT-01$t$), 'A', 10, $t$Work out 3/5 × 15.$t$, array[$t$9$t$, $t$3$t$, $t$25$t$, $t$45$t$]::text[], 1);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-MAT-01$t$ and i.number = 10), 0, $t$9.$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-MAT-01$t$), 'A', 11, $t$What is the reciprocal of 4/7?$t$, array[$t$4/7$t$, $t$7/4$t$, $t$1/7$t$, $t$28$t$]::text[], 1);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-MAT-01$t$ and i.number = 11), 1, $t$7/4.$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-MAT-01$t$), 'A', 12, $t$Work out 2.4 × 0.3.$t$, array[$t$7.2$t$, $t$0.72$t$, $t$0.072$t$, $t$72$t$]::text[], 1);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-MAT-01$t$ and i.number = 12), 1, $t$0.72.$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-MAT-01$t$), 'A', 13, $t$What is √0.81?$t$, array[$t$0.09$t$, $t$0.9$t$, $t$9$t$, $t$0.081$t$]::text[], 1);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-MAT-01$t$ and i.number = 13), 1, $t$0.9, because 0.9 × 0.9 = 0.81.$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-MAT-01$t$), 'A', 14, $t$Simplify 6x + 4y − 2x + y.$t$, array[$t$8x + 5y$t$, $t$4x + 5y$t$, $t$4x + 3y$t$, $t$9xy$t$]::text[], 1);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-MAT-01$t$ and i.number = 14), 1, $t$4x + 5y.$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-MAT-01$t$), 'A', 15, $t$Solve 4k + 7 = 35.$t$, array[$t$7$t$, $t$10.5$t$, $t$28$t$, $t$8$t$]::text[], 1);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-MAT-01$t$ and i.number = 15), 0, $t$k = 7.$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-MAT-01$t$), 'B', 16, $t$The number of registered voters in a region is 507,230,048.
(a) Write the number in words. (2 marks)
(b) What is the total value of the digit 7? (1 mark)
(c) Round the number to the nearest million. (1 mark)$t$, null, 4);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-MAT-01$t$ and i.number = 16), null, $t$(a) Five hundred and seven million, two hundred and thirty thousand and forty eight. Award 1 mark for "five hundred and seven million" and 1 mark for the rest.
(b) 7,000,000 (1 mark).
(c) 507,000,000 (1 mark).$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-MAT-01$t$), 'B', 17, $t$Express 324 as a product of its prime factors. Hence find √324. (4 marks)$t$, null, 4);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-MAT-01$t$ and i.number = 17), null, $t$324 = 2 × 2 × 3 × 3 × 3 × 3 (2 marks: 1 mark for a correct factor method, 1 mark for the correct product).
Pairs: (2 × 2)(3 × 3)(3 × 3), so √324 = 2 × 3 × 3 (1 mark) = 18 (1 mark).$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-MAT-01$t$), 'B', 18, $t$Three buses leave Machakos bus park together at 6.00 a.m. One returns every 20 minutes, another every 30 minutes and the third every 45 minutes. At what time will the three buses next be at the bus park together? (4 marks)$t$, null, 4);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-MAT-01$t$ and i.number = 18), null, $t$20 = 2 × 2 × 5, 30 = 2 × 3 × 5, 45 = 3 × 3 × 5 (1 mark).
LCM = 2 × 2 × 3 × 3 × 5 = 180 minutes (2 marks).
180 minutes = 3 hours, so they meet again at 9.00 a.m. (1 mark).$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-MAT-01$t$), 'B', 19, $t$Mama Mutheu had 3 1/2 kg of sugar. She used 1 3/4 kg and shared the rest equally among 7 children. How many kilograms of sugar did each child get? (5 marks)$t$, null, 5);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-MAT-01$t$ and i.number = 19), null, $t$3 1/2 − 1 3/4 = 7/2 − 7/4 (1 mark for changing to improper fractions)
= 14/4 − 7/4 = 7/4 kg remained (2 marks).
7/4 ÷ 7 = 7/4 × 1/7 = 1/4 kg each (2 marks: 1 mark for using the reciprocal, 1 mark for the answer).$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-MAT-01$t$), 'B', 20, $t$Njeri bought 3 exercise books at x shillings each and a pen that cost 20 shillings. She paid 170 shillings in total.
(a) Form an equation in x. (2 marks)
(b) Solve the equation to find the price of one exercise book. (2 marks)$t$, null, 4);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-MAT-01$t$ and i.number = 20), null, $t$(a) 3x + 20 = 170 (2 marks; award 1 mark for 3x seen).
(b) 3x = 150 (1 mark), x = 50 shillings (1 mark).$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-MAT-01$t$), 'B', 21, $t$A square vegetable garden has an area of 196 m².
(a) Find the length of one side. (2 marks)
(b) The farmer fences the garden with 3 rounds of wire. How many metres of wire does he need? (2 marks)$t$, null, 4);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-MAT-01$t$ and i.number = 21), null, $t$(a) √196 = 14 m (2 marks; 1 mark for the method, for example 196 = 2 × 2 × 7 × 7).
(b) Perimeter = 4 × 14 = 56 m (1 mark); 3 rounds = 3 × 56 = 168 m (1 mark).$t$);
insert into public.elimu_exams (subject_id, code, title, minutes, instructions, total_marks, status, source) values
((select id from public.elimu_subjects where slug = 'grade-7-integrated-science'), $t$SYE-G7-SCI-01$t$, $t$Grade 7 Integrated Science Revision Paper 1: Scientific Investigation and Mixtures$t$, 60, $t$Answer all the questions. Section A: choose the correct answer. Section B: write your answers in the spaces provided.$t$, 34, 'published', $t$KICD Grade 7 Integrated Science curriculum design (2024), strands 1.0 Scientific Investigation and 2.0 Mixtures, Elements and Compounds$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-SCI-01$t$), 'A', 1, $t$Which branch of science studies forces and energy?$t$, array[$t$Biology$t$, $t$Chemistry$t$, $t$Physics$t$, $t$Agriculture$t$]::text[], 1);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-SCI-01$t$ and i.number = 1), 2, $t$Physics.$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-SCI-01$t$), 'A', 2, $t$A container shows a skull and crossbones. The substance inside is:$t$, array[$t$flammable$t$, $t$toxic$t$, $t$oxidising$t$, $t$harmless$t$]::text[], 1);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-SCI-01$t$ and i.number = 2), 1, $t$Toxic.$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-SCI-01$t$), 'A', 3, $t$Which symbol warns that a substance catches fire easily?$t$, array[$t$A flame$t$, $t$A skull$t$, $t$Three blades$t$, $t$An exclamation mark$t$]::text[], 1);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-SCI-01$t$ and i.number = 3), 0, $t$A flame (flammable).$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-SCI-01$t$), 'A', 4, $t$What is the correct first aid when an acid splashes on the skin?$t$, array[$t$Wipe it with a dry cloth$t$, $t$Wash it with plenty of running water$t$, $t$Apply oil$t$, $t$Cover it with a bandage at once$t$]::text[], 1);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-SCI-01$t$ and i.number = 4), 1, $t$Wash with plenty of running water.$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-SCI-01$t$), 'A', 5, $t$Which apparatus measures 25 cm³ of water accurately?$t$, array[$t$Beaker$t$, $t$Conical flask$t$, $t$Measuring cylinder$t$, $t$Test tube$t$]::text[], 1);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-SCI-01$t$ and i.number = 5), 2, $t$Measuring cylinder.$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-SCI-01$t$), 'A', 6, $t$What is the SI unit of length?$t$, array[$t$Centimetre$t$, $t$Kilometre$t$, $t$Metre$t$, $t$Inch$t$]::text[], 1);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-SCI-01$t$ and i.number = 6), 2, $t$Metre.$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-SCI-01$t$), 'A', 7, $t$Which of these is a derived quantity?$t$, array[$t$Mass$t$, $t$Time$t$, $t$Density$t$, $t$Length$t$]::text[], 1);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-SCI-01$t$ and i.number = 7), 2, $t$Density (mass ÷ volume).$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-SCI-01$t$), 'A', 8, $t$A stone has a mass of 600 g. What is its mass in kilograms?$t$, array[$t$6$t$, $t$0.6$t$, $t$60$t$, $t$0.06$t$]::text[], 1);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-SCI-01$t$ and i.number = 8), 1, $t$0.6 kg.$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-SCI-01$t$), 'A', 9, $t$Which apparatus holds a beaker over a Bunsen burner?$t$, array[$t$Tripod stand and wire gauze$t$, $t$Test tube holder$t$, $t$Funnel$t$, $t$Tongs$t$]::text[], 1);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-SCI-01$t$ and i.number = 9), 0, $t$Tripod stand and wire gauze.$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-SCI-01$t$), 'A', 10, $t$Which of these is a homogeneous mixture?$t$, array[$t$Soil and water$t$, $t$Salt solution$t$, $t$Oil and water$t$, $t$Sand and iron filings$t$]::text[], 1);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-SCI-01$t$ and i.number = 10), 1, $t$Salt solution.$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-SCI-01$t$), 'A', 11, $t$Which method is used to obtain sugar crystals from a sugar solution?$t$, array[$t$Crystallisation$t$, $t$Filtration$t$, $t$Chromatography$t$, $t$Decanting$t$]::text[], 1);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-SCI-01$t$ and i.number = 11), 0, $t$Crystallisation.$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-SCI-01$t$), 'A', 12, $t$Which method separates crude oil into petrol, kerosene and diesel?$t$, array[$t$Evaporation$t$, $t$Fractional distillation$t$, $t$Chromatography$t$, $t$Sieving$t$]::text[], 1);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-SCI-01$t$ and i.number = 12), 1, $t$Fractional distillation.$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-SCI-01$t$), 'A', 13, $t$Blue litmus paper turns red in:$t$, array[$t$soap solution$t$, $t$lemon juice$t$, $t$pure water$t$, $t$wood ash solution$t$]::text[], 1);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-SCI-01$t$ and i.number = 13), 1, $t$Lemon juice (an acid).$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-SCI-01$t$), 'A', 14, $t$A solution has a pH of 11. It is:$t$, array[$t$strongly acidic$t$, $t$neutral$t$, $t$basic$t$, $t$weakly acidic$t$]::text[], 1);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-SCI-01$t$ and i.number = 14), 2, $t$Basic (above 7).$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-SCI-01$t$), 'A', 15, $t$Antacid tablets ease stomach upset because they are:$t$, array[$t$acids$t$, $t$bases$t$, $t$neutral$t$, $t$indicators$t$]::text[], 1);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-SCI-01$t$ and i.number = 15), 1, $t$Bases (they neutralise excess stomach acid).$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-SCI-01$t$), 'B', 16, $t$(a) Name the three branches of science that make up Integrated Science. (3 marks)
(b) Give two ways in which science is useful in daily life. (2 marks)$t$, null, 5);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-SCI-01$t$ and i.number = 16), null, $t$(a) Biology, Chemistry, Physics (1 mark each).
(b) Any two, 1 mark each: medicines and vaccines; better seeds and fertilisers; machines and transport; phones and communication; conserving the environment; cooking and food preservation.$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-SCI-01$t$), 'B', 17, $t$(a) State three causes of accidents in the laboratory. (3 marks)
(b) Describe the first aid for a minor burn. (2 marks)$t$, null, 5);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-SCI-01$t$ and i.number = 17), null, $t$(a) Any three, 1 mark each: running; eating or drinking; tasting or smelling chemicals directly; not reading labels; touching hot apparatus with bare hands; spilled liquids on the floor; not following instructions.
(b) Cool under clean cold running water for at least 10 minutes (1 mark); cover loosely with a clean cloth, no butter, oil or toothpaste (1 mark).$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-SCI-01$t$), 'B', 18, $t$A learner wants to obtain pure drinking water from salty water.
(a) Name the method the learner should use. (1 mark)
(b) Name the part of the apparatus where the vapour is cooled. (1 mark)
(c) Explain why evaporation is not suitable if the learner wants to keep the water. (2 marks)$t$, null, 4);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-SCI-01$t$ and i.number = 18), null, $t$(a) Simple distillation (1 mark).
(b) Condenser (1 mark).
(c) In evaporation the water escapes into the air as vapour (1 mark) and is lost; only the salt remains (1 mark).$t$);
insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values
((select id from public.elimu_exams where code = $t$SYE-G7-SCI-01$t$), 'B', 19, $t$Wanjiku tested three substances with litmus paper. A turned blue litmus red. B turned red litmus blue. C did not change either litmus paper.
(a) Classify A, B and C as acidic, basic or neutral. (3 marks)
(b) Name one substance found at home that could be B. (1 mark)
(c) How can a farmer correct soil that is too acidic? (1 mark)$t$, null, 5);
insert into public.elimu_exam_keys (item_id, answer, scheme) values
((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = $t$SYE-G7-SCI-01$t$ and i.number = 19), null, $t$(a) A: acidic, B: basic, C: neutral (1 mark each).
(b) Any one: soap, toothpaste, baking soda, wood ash solution (1 mark).
(c) Add lime to the soil (1 mark).$t$);
