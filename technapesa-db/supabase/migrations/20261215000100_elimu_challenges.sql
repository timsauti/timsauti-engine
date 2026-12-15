-- Sauti ya Elimu Daily Challenge, weekly subject challenges, monthly challenge and leaderboards (owner brief, 15 Dec 2026).
-- Rules: questions come from the existing question bank; marking happens here on the server, never in the browser;
-- one counted entry per learner per challenge (the first submission); learners appear only under a display name their parent controls;
-- competitions are per class, so different levels never compete; accuracy ranks first, time only breaks ties; every admin change is logged.

-- 1. Display names and leaderboard consent on the existing learner profiles
alter table public.elimu_learners add column if not exists display_name text;
alter table public.elimu_learners add column if not exists on_board boolean not null default true;
create unique index if not exists elimu_learners_display_name on public.elimu_learners (lower(display_name)) where display_name is not null;

create or replace function public.elimu_new_display_name() returns text
language plpgsql volatile set search_path = public as $$
declare a text[] := array['Bright','Brave','Clever','Swift','Keen','Bold','Calm','Sharp','Kind','Wise','Eager','Steady','Smart','Quick','Noble'];
        b text[] := array['Lion','Eagle','Cheetah','Falcon','Zebra','Giraffe','Rhino','Leopard','Hawk','Gazelle','Elephant','Buffalo','Heron','Impala','Owl'];
        n text; i int := 0;
begin
  loop
    n := a[1 + floor(random() * array_length(a, 1))::int] || ' ' || b[1 + floor(random() * array_length(b, 1))::int] || ' ' || (10 + floor(random() * 90))::int;
    exit when not exists (select 1 from public.elimu_learners where lower(display_name) = lower(n)) or i > 30;
    i := i + 1;
  end loop;
  return n;
end $$;
revoke all on function public.elimu_new_display_name() from public, anon, authenticated;

update public.elimu_learners set display_name = public.elimu_new_display_name() where display_name is null;

create or replace function public.elimu_learner_display_default() returns trigger
language plpgsql set search_path = public as $$
begin
  if new.display_name is null then new.display_name := public.elimu_new_display_name(); end if;
  return new;
end $$;
drop trigger if exists elimu_learner_display_default on public.elimu_learners;
create trigger elimu_learner_display_default before insert on public.elimu_learners for each row execute function public.elimu_learner_display_default();

-- 2. Challenges, their questions, entries and the audit trail
create table if not exists public.elimu_challenges (
  id serial primary key,
  kind text not null check (kind in ('daily', 'weekly', 'monthly', 'special')),
  grade text not null check (char_length(grade) between 3 and 20),
  subject text check (subject is null or char_length(subject) between 2 and 60),
  title text not null check (char_length(title) between 3 and 120),
  opens_at timestamptz not null,
  closes_at timestamptz not null check (closes_at > opens_at),
  n int not null check (n between 3 and 30),
  note text check (note is null or char_length(note) <= 400),
  hidden boolean not null default false,
  created_by uuid,
  created_at timestamptz not null default now()
);
create unique index if not exists elimu_challenges_period on public.elimu_challenges (kind, grade, coalesce(subject, ''), opens_at) where kind <> 'special';
create index if not exists elimu_challenges_grade on public.elimu_challenges (grade, closes_at desc);

create table if not exists public.elimu_challenge_items (
  challenge_id int not null references public.elimu_challenges(id) on delete cascade,
  sort int not null,
  question_id int not null references public.elimu_questions(id) on delete restrict,
  primary key (challenge_id, sort)
);

create table if not exists public.elimu_challenge_entries (
  id bigserial primary key,
  challenge_id int not null references public.elimu_challenges(id) on delete cascade,
  learner_id uuid not null references public.elimu_learners(id) on delete cascade,
  started_at timestamptz not null default now(),
  submitted_at timestamptz,
  answers smallint[],
  score int check (score >= 0),
  total int check (total >= 1),
  seconds int,
  flagged boolean not null default false,
  excluded boolean not null default false,
  admin_note text,
  unique (challenge_id, learner_id)
);
create index if not exists elimu_challenge_entries_rank on public.elimu_challenge_entries (challenge_id, score desc, seconds) where submitted_at is not null;
create index if not exists elimu_challenge_entries_learner on public.elimu_challenge_entries (learner_id, submitted_at desc);

create table if not exists public.elimu_challenge_audit (
  id bigserial primary key,
  at timestamptz not null default now(),
  actor uuid,
  action text not null,
  challenge_id int,
  entry_id bigint,
  detail jsonb not null default '{}'::jsonb
);

alter table public.elimu_challenges enable row level security;
alter table public.elimu_challenge_items enable row level security;
alter table public.elimu_challenge_entries enable row level security;
alter table public.elimu_challenge_audit enable row level security;
-- no policies: everything goes through the functions below

-- 3. Helpers
create or replace function public.elimu_ke_start(p_kind text, p_at timestamptz default now()) returns timestamptz
language sql stable as $$
  select (date_trunc(case p_kind when 'daily' then 'day' when 'weekly' then 'week' else 'month' end, p_at at time zone 'Africa/Nairobi')) at time zone 'Africa/Nairobi';
$$;

-- who is playing: a learner signed in with their PIN, or a parent's own child
create or replace function public.elimu_ch_who(p_token text, p_learner uuid) returns uuid
language plpgsql stable security definer set search_path = public as $$
declare l uuid;
begin
  if coalesce(p_token, '') <> '' then l := public.elimu_token_learner(p_token); if l is not null then return l; end if; end if;
  if p_learner is not null and auth.uid() is not null and exists (select 1 from public.elimu_learners where id = p_learner and guardian_id = auth.uid()) then return p_learner; end if;
  return null;
end $$;
revoke all on function public.elimu_ch_who(text, uuid) from public, anon, authenticated;

create or replace function public.elimu_ch_status(c public.elimu_challenges) returns text
language sql stable as $$
  select case when now() < c.opens_at then 'upcoming' when now() < c.closes_at then 'live' else 'final' end;
$$;

-- make (once) the challenge for a period, drawing questions from the bank for that class (and subject)
create or replace function public.elimu_ch_ensure(p_kind text, p_grade text, p_subject text default null) returns int
language plpgsql security definer set search_path = public as $$
declare st timestamptz := public.elimu_ke_start(p_kind); en timestamptz; cid int; n int; ttl text; have int;
begin
  en := st + case p_kind when 'daily' then interval '1 day' when 'weekly' then interval '7 days' else interval '1 month' end;
  select id into cid from public.elimu_challenges where kind = p_kind and grade = p_grade and coalesce(subject, '') = coalesce(p_subject, '') and opens_at = st;
  if cid is not null then return cid; end if;
  n := case p_kind when 'daily' then 7 when 'weekly' then 10 else 15 end;
  select count(*) into have from public.elimu_questions q join public.elimu_lessons l on l.id = q.lesson_id join public.elimu_subjects s on s.id = l.subject_id
   where s.grade = p_grade and (p_subject is null or s.name = p_subject);
  if have < n then return null; end if;
  ttl := case p_kind when 'daily' then p_grade || ' Daily Challenge, ' || to_char(st at time zone 'Africa/Nairobi', 'FMDD Mon YYYY')
                     when 'weekly' then p_grade || ' ' || p_subject || ' Challenge of the Week'
                     else p_grade || ' Monthly Academic Challenge, ' || to_char(st at time zone 'Africa/Nairobi', 'FMMonth YYYY') end;
  insert into public.elimu_challenges (kind, grade, subject, title, opens_at, closes_at, n)
  values (p_kind, p_grade, p_subject, ttl, st, en, n)
  on conflict (kind, grade, coalesce(subject, ''), opens_at) where kind <> 'special' do nothing returning id into cid;
  if cid is null then
    select id into cid from public.elimu_challenges where kind = p_kind and grade = p_grade and coalesce(subject, '') = coalesce(p_subject, '') and opens_at = st;
    return cid;
  end if;
  -- spread across subjects for daily and monthly: rank questions per subject, then interleave
  insert into public.elimu_challenge_items (challenge_id, sort, question_id)
  select cid, row_number() over (order by rk, h), qid from (
    select q.id qid, md5(q.id::text || cid::text) h,
           row_number() over (partition by s.name order by md5(q.id::text || cid::text)) rk
    from public.elimu_questions q join public.elimu_lessons l on l.id = q.lesson_id join public.elimu_subjects s on s.id = l.subject_id
    where s.grade = p_grade and (p_subject is null or s.name = p_subject)
  ) x order by rk, h limit n;
  return cid;
end $$;
revoke all on function public.elimu_ch_ensure(text, text, text) from public, anon, authenticated;

-- 4. What is on for a class right now (also makes today's, this week's and this month's challenges)
create or replace function public.elimu_challenges_now(p_grade text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare subj text;
begin
  if not exists (select 1 from public.elimu_subjects where grade = p_grade) then raise exception 'Choose a class.'; end if;
  perform public.elimu_ch_ensure('daily', p_grade);
  perform public.elimu_ch_ensure('monthly', p_grade);
  for subj in select s.name from public.elimu_subjects s where s.grade = p_grade
              and s.name in ('Mathematics', 'English', 'Integrated Science', 'Science', 'Social Studies', 'Science and Technology', 'Biology', 'Chemistry', 'Physics') loop
    perform public.elimu_ch_ensure('weekly', p_grade, subj);
  end loop;
  return (select coalesce(jsonb_agg(jsonb_build_object(
      'id', c.id, 'kind', c.kind, 'title', c.title, 'subject', c.subject, 'grade', c.grade, 'opens_at', c.opens_at, 'closes_at', c.closes_at,
      'n', c.n, 'note', c.note, 'status', public.elimu_ch_status(c),
      'players', (select count(*) from public.elimu_challenge_entries e where e.challenge_id = c.id and e.submitted_at is not null))
    order by case c.kind when 'daily' then 0 when 'special' then 1 when 'weekly' then 2 else 3 end, c.subject nulls first, c.opens_at), '[]'::jsonb)
    from public.elimu_challenges c
    where c.grade = p_grade and not c.hidden and c.closes_at > now() and c.opens_at < now() + interval '14 days');
end $$;
grant execute on function public.elimu_challenges_now(text) to anon, authenticated;

-- 5. Open a challenge: the questions without answers, and the learner's result if they already took it
create or replace function public.elimu_challenge_open(p_id int, p_token text default null, p_learner uuid default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare c public.elimu_challenges; me uuid := public.elimu_ch_who(p_token, p_learner); e public.elimu_challenge_entries; st text;
begin
  select * into c from public.elimu_challenges where id = p_id and not hidden;
  if c.id is null then raise exception 'Challenge not found.'; end if;
  st := public.elimu_ch_status(c);
  if st = 'upcoming' then return jsonb_build_object('status', st, 'title', c.title, 'opens_at', c.opens_at); end if;
  if me is not null then
    select * into e from public.elimu_challenge_entries where challenge_id = c.id and learner_id = me;
    if e.submitted_at is not null then return jsonb_build_object('status', st, 'done', true, 'title', c.title, 'result', public.elimu_ch_result(c.id, me, false)); end if;
    if st = 'live' and e.id is null then
      insert into public.elimu_challenge_entries (challenge_id, learner_id) values (c.id, me) on conflict do nothing;
    end if;
  end if;
  return jsonb_build_object('status', st, 'id', c.id, 'kind', c.kind, 'title', c.title, 'grade', c.grade, 'subject', c.subject, 'closes_at', c.closes_at,
    'counted', me is not null and st = 'live',
    'questions', (select jsonb_agg(jsonb_build_object('n', i.sort, 'prompt', q.prompt, 'options', q.options, 'subject', s.name) order by i.sort)
                  from public.elimu_challenge_items i join public.elimu_questions q on q.id = i.question_id
                  join public.elimu_lessons l on l.id = q.lesson_id join public.elimu_subjects s on s.id = l.subject_id where i.challenge_id = c.id));
end $$;
grant execute on function public.elimu_challenge_open(int, text, uuid) to anon, authenticated;

-- rank of one learner in a challenge: accuracy first, then fewer seconds, then earlier submission
create or replace function public.elimu_ch_rank(p_id int, p_learner uuid) returns int
language sql stable security definer set search_path = public as $$
  select r from (select learner_id, rank() over (order by score desc, seconds asc, submitted_at asc) r
                 from public.elimu_challenge_entries where challenge_id = p_id and submitted_at is not null and not excluded) x
  where learner_id = p_learner;
$$;
revoke all on function public.elimu_ch_rank(int, uuid) from public, anon, authenticated;

-- a learner's result, with the answers and explanations once they may see them
create or replace function public.elimu_ch_result(p_id int, p_learner uuid, p_force_review boolean) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare c public.elimu_challenges; e public.elimu_challenge_entries; show boolean;
begin
  select * into c from public.elimu_challenges where id = p_id;
  select * into e from public.elimu_challenge_entries where challenge_id = p_id and learner_id = p_learner;
  if e.submitted_at is null then return null; end if;
  show := p_force_review or c.kind = 'daily' or now() >= c.closes_at;
  return jsonb_build_object('score', e.score, 'total', e.total, 'pct', round(100.0 * e.score / e.total), 'seconds', e.seconds,
    'rank', public.elimu_ch_rank(p_id, p_learner), 'players', (select count(*) from public.elimu_challenge_entries where challenge_id = p_id and submitted_at is not null and not excluded),
    'final', now() >= c.closes_at, 'excluded', e.excluded,
    'review', case when show then (select jsonb_agg(jsonb_build_object('prompt', q.prompt, 'options', q.options, 'answer', q.answer,
                 'chosen', e.answers[i.sort], 'explanation', q.explanation) order by i.sort)
               from public.elimu_challenge_items i join public.elimu_questions q on q.id = i.question_id where i.challenge_id = p_id) end,
    'review_opens', case when show then null else c.closes_at end);
end $$;
revoke all on function public.elimu_ch_result(int, uuid, boolean) from public, anon, authenticated;

-- 6. Submit answers. Marked here. Only the first submission counts. Guests get their score but are not ranked.
create or replace function public.elimu_challenge_submit(p_id int, p_answers int[], p_token text default null, p_learner uuid default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare c public.elimu_challenges; me uuid := public.elimu_ch_who(p_token, p_learner); e public.elimu_challenge_entries;
        n int; sc int := 0; ans smallint[]; secs int; it record; rev jsonb := '[]'::jsonb;
begin
  select * into c from public.elimu_challenges where id = p_id and not hidden;
  if c.id is null then raise exception 'Challenge not found.'; end if;
  if now() < c.opens_at then raise exception 'This challenge has not opened yet.'; end if;
  select count(*) into n from public.elimu_challenge_items where challenge_id = c.id;
  if p_answers is null or cardinality(p_answers) <> n then raise exception 'Answer every question before you submit.'; end if;
  ans := p_answers::smallint[];
  for it in select i.sort, q.answer, q.prompt, q.options, q.explanation from public.elimu_challenge_items i join public.elimu_questions q on q.id = i.question_id
            where i.challenge_id = c.id order by i.sort loop
    if ans[it.sort] = it.answer then sc := sc + 1; end if;
    rev := rev || jsonb_build_object('prompt', it.prompt, 'options', it.options, 'answer', it.answer, 'chosen', ans[it.sort], 'explanation', it.explanation);
  end loop;
  -- a learner, while the challenge is live: record the first submission only
  if me is not null and now() < c.closes_at + interval '2 minutes' then
    select * into e from public.elimu_challenge_entries where challenge_id = c.id and learner_id = me for update;
    if e.id is null then
      insert into public.elimu_challenge_entries (challenge_id, learner_id, started_at) values (c.id, me, now()) returning * into e;
    end if;
    if e.submitted_at is null then
      secs := greatest(1, extract(epoch from now() - e.started_at)::int);
      update public.elimu_challenge_entries set submitted_at = now(), answers = ans, score = sc, total = n, seconds = secs,
        flagged = secs < n * 2   -- under two seconds a question: kept, but marked for an admin to look at
      where id = e.id;
    end if;
    return jsonb_build_object('counted', true, 'first', e.submitted_at is null, 'result', public.elimu_ch_result(c.id, me, false),
                              'streak', (public.elimu_ch_streak(me) ->> 'current')::int);
  end if;
  -- a guest, or after the close: the score and, where allowed, the answers; nothing is recorded
  return jsonb_build_object('counted', false, 'result', jsonb_build_object('score', sc, 'total', n, 'pct', round(100.0 * sc / n), 'final', now() >= c.closes_at,
    'review', case when c.kind = 'daily' or now() >= c.closes_at then rev end, 'review_opens', case when c.kind = 'daily' or now() >= c.closes_at then null else c.closes_at end));
end $$;
grant execute on function public.elimu_challenge_submit(int, int[], text, uuid) to anon, authenticated;

-- 7. Streaks: consecutive Kenyan days with a Daily Challenge submitted. Missing a day only resets the count; nothing is taken away.
create or replace function public.elimu_ch_streak(p_learner uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  with d as (select distinct (c.opens_at at time zone 'Africa/Nairobi')::date as dy
             from public.elimu_challenge_entries e join public.elimu_challenges c on c.id = e.challenge_id
             where e.learner_id = p_learner and e.submitted_at is not null and c.kind = 'daily'),
       g as (select dy, dy - (row_number() over (order by dy))::int grp from d),
       runs as (select min(dy) a, max(dy) b, count(*) len from g group by grp)
  select jsonb_build_object(
    'current', coalesce((select len from runs where b >= (now() at time zone 'Africa/Nairobi')::date - 1 order by b desc limit 1), 0),
    'longest', coalesce((select max(len) from runs), 0),
    'days', (select count(*) from d));
$$;
revoke all on function public.elimu_ch_streak(uuid) from public, anon, authenticated;

-- 8. Leaderboard for one challenge (provisional while live, final after the close). No ids, names or contacts leave here.
create or replace function public.elimu_leaderboard(p_id int, p_limit int default 50, p_offset int default 0, p_find text default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare c public.elimu_challenges;
begin
  select * into c from public.elimu_challenges where id = p_id and not hidden;
  if c.id is null then raise exception 'Challenge not found.'; end if;
  return jsonb_build_object('id', c.id, 'kind', c.kind, 'title', c.title, 'grade', c.grade, 'subject', c.subject, 'opens_at', c.opens_at, 'closes_at', c.closes_at,
    'status', public.elimu_ch_status(c), 'n', c.n, 'note', c.note,
    'players', (select count(*) from public.elimu_challenge_entries where challenge_id = c.id and submitted_at is not null and not excluded),
    'rows', (select coalesce(jsonb_agg(r order by (r ->> 'rank')::int, r ->> 'name'), '[]'::jsonb) from (
       select jsonb_build_object('rank', rk, 'name', name, 'grade', grade, 'score', score, 'total', total, 'pct', round(100.0 * score / total)) r, rk, name
       from (select rank() over (order by e.score desc, e.seconds asc, e.submitted_at asc) rk,
                    case when l.on_board then l.display_name else 'Hidden learner' end name, l.grade, e.score, e.total, l.on_board
             from public.elimu_challenge_entries e join public.elimu_learners l on l.id = e.learner_id
             where e.challenge_id = c.id and e.submitted_at is not null and not e.excluded) x
       where (p_find is null or btrim(p_find) = '' or (on_board and lower(name) like '%' || lower(btrim(p_find)) || '%'))
       order by rk limit least(greatest(coalesce(p_limit, 50), 1), 100) offset greatest(coalesce(p_offset, 0), 0)) y));
end $$;
grant execute on function public.elimu_leaderboard(int, int, int, text) to anon, authenticated;

-- 9. Champions and recognition for a class over the last 30 days: overall, most consistent, most improved; plus the history of winners
create or replace function public.elimu_champions(p_grade text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  return jsonb_build_object('grade', p_grade,
    'overall', (select coalesce(jsonb_agg(x order by (x ->> 'rank')::int), '[]'::jsonb) from (
       select jsonb_build_object('rank', rank() over (order by round(1000.0 * sum(e.score) / sum(e.total)) desc, sum(e.score) desc), 'name', l.display_name,
              'pct', round(100.0 * sum(e.score) / sum(e.total)), 'points', sum(e.score), 'possible', sum(e.total), 'entries', count(*)) x
       from public.elimu_challenge_entries e join public.elimu_challenges c on c.id = e.challenge_id join public.elimu_learners l on l.id = e.learner_id
       where c.grade = p_grade and e.submitted_at > now() - interval '30 days' and e.submitted_at is not null and not e.excluded and l.on_board
       group by l.id, l.display_name having count(*) >= 3
       order by round(1000.0 * sum(e.score) / sum(e.total)) desc, sum(e.score) desc limit 10) t),
    'consistent', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
       select jsonb_build_object('name', l.display_name, 'days', count(distinct (c.opens_at at time zone 'Africa/Nairobi')::date)) x
       from public.elimu_challenge_entries e join public.elimu_challenges c on c.id = e.challenge_id join public.elimu_learners l on l.id = e.learner_id
       where c.grade = p_grade and c.kind = 'daily' and e.submitted_at > now() - interval '30 days' and not e.excluded and l.on_board
       group by l.id, l.display_name having count(*) >= 3 order by count(distinct (c.opens_at at time zone 'Africa/Nairobi')::date) desc limit 5) t),
    'improved', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
       select jsonb_build_object('name', name, 'before', before, 'now', after, 'gain', after - before) x from (
         select l.display_name name,
                round(avg(100.0 * e.score / e.total) filter (where e.submitted_at <= now() - interval '14 days')) before,
                round(avg(100.0 * e.score / e.total) filter (where e.submitted_at > now() - interval '14 days')) after,
                count(*) filter (where e.submitted_at <= now() - interval '14 days') nb, count(*) filter (where e.submitted_at > now() - interval '14 days') na
         from public.elimu_challenge_entries e join public.elimu_challenges c on c.id = e.challenge_id join public.elimu_learners l on l.id = e.learner_id
         where c.grade = p_grade and e.submitted_at > now() - interval '28 days' and e.submitted_at is not null and not e.excluded and l.on_board
         group by l.id, l.display_name) s
       where nb >= 2 and na >= 2 and after > before order by after - before desc limit 5) t),
    'history', (select coalesce(jsonb_agg(h order by (h ->> 'closes_at') desc), '[]'::jsonb) from (
       select jsonb_build_object('id', c.id, 'kind', c.kind, 'title', c.title, 'subject', c.subject, 'closes_at', c.closes_at,
         'top', (select coalesce(jsonb_agg(jsonb_build_object('rank', rk, 'name', nm, 'pct', pct) order by rk), '[]'::jsonb) from (
                  select rank() over (order by e.score desc, e.seconds asc, e.submitted_at asc) rk,
                         case when l.on_board then l.display_name else 'Hidden learner' end nm, round(100.0 * e.score / e.total) pct
                  from public.elimu_challenge_entries e join public.elimu_learners l on l.id = e.learner_id
                  where e.challenge_id = c.id and e.submitted_at is not null and not e.excluded) w where rk <= 3)) h
       from public.elimu_challenges c
       where c.grade = p_grade and not c.hidden and c.closes_at <= now() and c.closes_at > now() - interval '120 days'
         and exists (select 1 from public.elimu_challenge_entries e where e.challenge_id = c.id and e.submitted_at is not null)
       order by c.closes_at desc limit 40) t));
end $$;
grant execute on function public.elimu_champions(text) to anon, authenticated;

-- 10. A learner's own challenge record: streak, totals, badges, recent results
create or replace function public.elimu_my_challenges(p_token text default null, p_learner uuid default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare me uuid := public.elimu_ch_who(p_token, p_learner); l public.elimu_learners; s jsonb; badges jsonb := '[]'::jsonb; t record;
begin
  if me is null then return null; end if;
  select * into l from public.elimu_learners where id = me;
  s := public.elimu_ch_streak(me);
  select count(*) n, round(avg(100.0 * score / total)) avg, max(round(100.0 * score / total)) best,
         count(*) filter (where score = total) perfect from public.elimu_challenge_entries where learner_id = me and submitted_at is not null into t;
  if t.n >= 1 then badges := badges || '"First Challenge Completed"'::jsonb; end if;
  if (s ->> 'days')::int >= 5 then badges := badges || '"Daily Challenge Participant"'::jsonb; end if;
  if (s ->> 'longest')::int >= 7 then badges := badges || '"Seven Day Learning Streak"'::jsonb; end if;
  if t.perfect >= 1 then badges := badges || '"Perfect Score"'::jsonb; end if;
  badges := badges || coalesce((select jsonb_agg(distinct b) from (
      select case c.kind when 'weekly' then c.subject || ' Champion' when 'monthly' then 'Monthly Champion' when 'daily' then 'Daily Challenge Winner' else 'Special Challenge Winner' end b
      from public.elimu_challenges c where c.closes_at <= now() and public.elimu_ch_rank(c.id, me) = 1
        and exists (select 1 from public.elimu_challenge_entries e where e.challenge_id = c.id and e.learner_id = me)) z), '[]'::jsonb);
  return jsonb_build_object('name', l.first_name, 'display_name', l.display_name, 'on_board', l.on_board, 'grade', l.grade, 'streak', s,
    'total', t.n, 'average', t.avg, 'best', t.best, 'badges', badges,
    'subjects', (select coalesce(jsonb_agg(jsonb_build_object('subject', subject, 'pct', pct, 'entries', n) order by pct), '[]'::jsonb) from (
       select c.subject, round(100.0 * sum(e.score) / sum(e.total)) pct, count(*) n from public.elimu_challenge_entries e join public.elimu_challenges c on c.id = e.challenge_id
       where e.learner_id = me and e.submitted_at is not null and c.subject is not null group by c.subject) z),
    'recent', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'title', c.title, 'kind', c.kind, 'score', e.score, 'total', e.total,
                 'rank', public.elimu_ch_rank(c.id, me), 'final', now() >= c.closes_at, 'at', e.submitted_at) order by e.submitted_at desc), '[]'::jsonb)
               from (select * from public.elimu_challenge_entries where learner_id = me and submitted_at is not null order by submitted_at desc limit 10) e
               join public.elimu_challenges c on c.id = e.challenge_id));
end $$;
grant execute on function public.elimu_my_challenges(text, uuid) to anon, authenticated;

-- 11. Parents choose their child's public display name and whether the child appears on leaderboards
create or replace function public.elimu_learner_board(p_learner uuid, p_display text, p_on_board boolean) returns jsonb
language plpgsql security definer set search_path = public as $$
declare d text := btrim(regexp_replace(coalesce(p_display, ''), '\s+', ' ', 'g'));
begin
  if not exists (select 1 from public.elimu_learners where id = p_learner and guardian_id = auth.uid()) then raise exception 'Only the parent can change this.'; end if;
  if d !~ '^[A-Za-z][A-Za-z0-9 ]{2,19}$' then raise exception 'Use 3 to 20 letters, numbers and spaces, starting with a letter.'; end if;
  if d ~ '[0-9]{4,}' then raise exception 'Please do not use long numbers, such as a phone number.'; end if;
  if exists (select 1 from public.elimu_learners where lower(display_name) = lower(d) and id <> p_learner) then raise exception 'That display name is taken. Try another.'; end if;
  update public.elimu_learners set display_name = d, on_board = coalesce(p_on_board, true) where id = p_learner;
  return jsonb_build_object('display_name', d, 'on_board', coalesce(p_on_board, true));
end $$;
grant execute on function public.elimu_learner_board(uuid, text, boolean) to authenticated;

-- 12. Administration: schedule competitions, review entries, correct with an audit record
create or replace function public.elimu_admin_challenges(p_grade text default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.has_permission('content.manage') then raise exception 'not allowed'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'kind', c.kind, 'title', c.title, 'grade', c.grade, 'subject', c.subject,
      'opens_at', c.opens_at, 'closes_at', c.closes_at, 'n', c.n, 'note', c.note, 'hidden', c.hidden, 'status', public.elimu_ch_status(c),
      'players', (select count(*) from public.elimu_challenge_entries e where e.challenge_id = c.id and e.submitted_at is not null),
      'flagged', (select count(*) from public.elimu_challenge_entries e where e.challenge_id = c.id and e.flagged and not e.excluded),
      'average', (select round(avg(100.0 * e.score / e.total)) from public.elimu_challenge_entries e where e.challenge_id = c.id and e.submitted_at is not null))
    order by c.opens_at desc), '[]'::jsonb)
    from (select * from public.elimu_challenges where (p_grade is null or grade = p_grade) order by opens_at desc limit 200) c);
end $$;
grant execute on function public.elimu_admin_challenges(text) to authenticated;

create or replace function public.elimu_admin_challenge_save(p jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare cid int; n int := coalesce((p ->> 'n')::int, 10); g text := p ->> 'grade'; sb text := nullif(p ->> 'subject', ''); have int;
begin
  if not public.has_permission('content.manage') then raise exception 'not allowed'; end if;
  if not exists (select 1 from public.elimu_subjects where grade = g) then raise exception 'Choose a class.'; end if;
  select count(*) into have from public.elimu_questions q join public.elimu_lessons l on l.id = q.lesson_id join public.elimu_subjects s on s.id = l.subject_id
   where s.grade = g and (sb is null or s.name = sb);
  if have < n then raise exception 'Only % questions exist for that class and subject.', have; end if;
  insert into public.elimu_challenges (kind, grade, subject, title, opens_at, closes_at, n, note, created_by)
  values ('special', g, sb, btrim(p ->> 'title'), (p ->> 'opens_at')::timestamptz, (p ->> 'closes_at')::timestamptz, n, nullif(btrim(coalesce(p ->> 'note', '')), ''), auth.uid())
  returning id into cid;
  insert into public.elimu_challenge_items (challenge_id, sort, question_id)
  select cid, row_number() over (order by rk, h), qid from (
    select q.id qid, md5(q.id::text || cid::text) h, row_number() over (partition by s.name order by md5(q.id::text || cid::text)) rk
    from public.elimu_questions q join public.elimu_lessons l on l.id = q.lesson_id join public.elimu_subjects s on s.id = l.subject_id
    where s.grade = g and (sb is null or s.name = sb)) x order by rk, h limit n;
  insert into public.elimu_challenge_audit (actor, action, challenge_id, detail) values (auth.uid(), 'create', cid, p);
  return cid;
end $$;
grant execute on function public.elimu_admin_challenge_save(jsonb) to authenticated;

create or replace function public.elimu_admin_challenge_hide(p_id int, p_hidden boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.has_permission('content.manage') then raise exception 'not allowed'; end if;
  update public.elimu_challenges set hidden = p_hidden where id = p_id;
  insert into public.elimu_challenge_audit (actor, action, challenge_id, detail) values (auth.uid(), case when p_hidden then 'hide' else 'show' end, p_id, '{}'::jsonb);
end $$;
grant execute on function public.elimu_admin_challenge_hide(int, boolean) to authenticated;

create or replace function public.elimu_admin_entries(p_id int) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.has_permission('content.manage') then raise exception 'not allowed'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('entry', e.id, 'learner', l.first_name, 'display_name', l.display_name, 'grade', l.grade,
      'score', e.score, 'total', e.total, 'seconds', e.seconds, 'submitted_at', e.submitted_at, 'flagged', e.flagged, 'excluded', e.excluded, 'note', e.admin_note,
      'same_parent', (select count(*) from public.elimu_challenge_entries e2 join public.elimu_learners l2 on l2.id = e2.learner_id
                      where e2.challenge_id = e.challenge_id and l2.guardian_id = l.guardian_id and e2.submitted_at is not null))
    order by e.score desc nulls last, e.seconds), '[]'::jsonb)
    from public.elimu_challenge_entries e join public.elimu_learners l on l.id = e.learner_id where e.challenge_id = p_id);
end $$;
grant execute on function public.elimu_admin_entries(int) to authenticated;

create or replace function public.elimu_admin_entry_set(p_entry bigint, p_excluded boolean, p_score int, p_note text) returns void
language plpgsql security definer set search_path = public as $$
declare e public.elimu_challenge_entries;
begin
  if not public.has_permission('content.manage') then raise exception 'not allowed'; end if;
  select * into e from public.elimu_challenge_entries where id = p_entry for update;
  if e.id is null then raise exception 'Entry not found.'; end if;
  if p_score is not null and (p_score < 0 or p_score > e.total) then raise exception 'Score must be between 0 and %.', e.total; end if;
  if coalesce(btrim(p_note), '') = '' then raise exception 'Give a reason; it is kept in the audit record.'; end if;
  update public.elimu_challenge_entries set excluded = coalesce(p_excluded, excluded), score = coalesce(p_score, score), admin_note = left(btrim(p_note), 300) where id = p_entry;
  insert into public.elimu_challenge_audit (actor, action, challenge_id, entry_id, detail)
  values (auth.uid(), 'entry_change', e.challenge_id, e.id, jsonb_build_object('before', jsonb_build_object('score', e.score, 'excluded', e.excluded),
          'after', jsonb_build_object('score', coalesce(p_score, e.score), 'excluded', coalesce(p_excluded, e.excluded)), 'reason', btrim(p_note)));
end $$;
grant execute on function public.elimu_admin_entry_set(bigint, boolean, int, text) to authenticated;

revoke all on function public.elimu_ke_start(text, timestamptz) from public, anon, authenticated;
revoke all on function public.elimu_ch_status(public.elimu_challenges) from public, anon, authenticated;
