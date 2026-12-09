-- Timsauti Training upgrade: a reusable programme library (notes, slides, quiz), daily attendance codes,
-- pre and post quiz, live slides for participants, facilitator controls, factory report data and optional SMS.

create table public.training_programmes (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique check (slug ~ '^[a-z0-9-]{3,80}$'),
  title text not null check (length(title) between 3 and 160),
  summary text not null default '' check (length(summary) <= 600),
  outcomes text[] not null default '{}',
  min_read_minutes int not null default 10 check (min_read_minutes between 0 and 120),
  created_at timestamptz not null default now()
);
create table public.training_programme_notes (
  programme_id uuid not null references public.training_programmes(id) on delete cascade,
  kind text not null check (kind in ('full', 'points')),
  body text not null default '' check (length(body) <= 100000),
  updated_at timestamptz not null default now(),
  primary key (programme_id, kind)
);
create table public.training_slides (
  programme_id uuid not null references public.training_programmes(id) on delete cascade,
  n int not null check (n between 1 and 300),
  image text not null check (image ~ '^data:image/(jpeg|png|webp);base64,'),
  primary key (programme_id, n)
);
create table public.training_quiz (
  programme_id uuid not null references public.training_programmes(id) on delete cascade,
  n int not null check (n between 1 and 30),
  prompt text not null check (length(prompt) between 3 and 400),
  options text[] not null check (array_length(options, 1) between 2 and 5),
  answer int not null check (answer >= 1),
  primary key (programme_id, n)
);
create table public.training_days (
  session_id uuid not null references public.training_sessions(id) on delete cascade,
  day date not null,
  code text not null check (code ~ '^[0-9]{4}$'),
  primary key (session_id, day)
);
create table public.training_attendance (
  participant_id uuid not null references public.training_participants(id) on delete cascade,
  day date not null,
  how text not null default 'code' check (how in ('code', 'admin')),
  at timestamptz not null default now(),
  primary key (participant_id, day)
);
create table public.training_quiz_answers (
  participant_id uuid not null references public.training_participants(id) on delete cascade,
  phase text not null check (phase in ('pre', 'post')),
  answers int[] not null,
  score int not null,
  total int not null,
  at timestamptz not null default now(),
  primary key (participant_id, phase)
);
alter table public.training_programmes enable row level security;
alter table public.training_programme_notes enable row level security;
alter table public.training_slides enable row level security;
alter table public.training_quiz enable row level security;
alter table public.training_days enable row level security;
alter table public.training_attendance enable row level security;
alter table public.training_quiz_answers enable row level security;

alter table public.training_sessions add column programme_id uuid references public.training_programmes(id) on delete restrict,
  add column current_slide int not null default 1, add column max_slide int not null default 1,
  add column require_attendance boolean not null default true, add column is_test boolean not null default false,
  add column sms_on_certificate boolean not null default false;
alter table public.training_participants add column window_until timestamptz, add column review_skipped boolean not null default false;

-- Allow participants and their records to be removed by the facilitator (test or mistaken entries).
alter table public.training_evaluations drop constraint training_evaluations_participant_id_fkey,
  add constraint training_evaluations_participant_id_fkey foreign key (participant_id) references public.training_participants(id) on delete cascade;
alter table public.training_certificates drop constraint training_certificates_participant_id_fkey,
  add constraint training_certificates_participant_id_fkey foreign key (participant_id) references public.training_participants(id) on delete cascade;

-- Programmes for the existing sessions, carrying over their notes.
insert into public.training_programmes (slug, title, summary, outcomes)
select 'mental-health-stress-substance-abuse', 'Mental Health, Stress Management and Substance Abuse',
  'A staff training on mental health, managing stress and depression, and the effects of alcohol and drug use at work and at home.', outcomes
from public.training_sessions where slug = 'kebirigo-mental-health';
insert into public.training_programmes (slug, title, summary, outcomes)
select 'customer-care-conflict-resolution', 'Customer Care and Conflict Resolution',
  'A staff training on serving farmers and colleagues with respect, handling complaints and resolving conflict calmly.', outcomes
from public.training_sessions where slug = 'kebirigo-customer-care';
update public.training_sessions s set programme_id = p.id from public.training_programmes p
where (s.slug = 'kebirigo-mental-health' and p.slug = 'mental-health-stress-substance-abuse') or (s.slug = 'kebirigo-customer-care' and p.slug = 'customer-care-conflict-resolution');
insert into public.training_programme_notes (programme_id, kind, body)
select s.programme_id, n.kind, n.body from public.training_notes n join public.training_sessions s on s.id = n.session_id where s.programme_id is not null
on conflict do nothing;

-- Test run for the facilitator (hidden from short links), open from today.
insert into public.training_events (slug, client, venue, review_url) values ('timsauti-test', 'Timsauti Training Test', 'Test venue', 'https://g.page/r/CR9yu7HsXzMeEBI/review');
insert into public.training_sessions (event_id, slug, title, summary, outcomes, starts_on, ends_on, programme_id, is_test, min_read_minutes)
select e.id, 'test-run', p.title, p.summary, p.outcomes, date '2026-12-09', date '2026-12-09', p.id, true, 2
from public.training_events e, public.training_programmes p where e.slug = 'timsauti-test' and p.slug = 'mental-health-stress-substance-abuse';

-- ---------- helpers ----------
create or replace function public.training_today() returns date language sql stable as $$ select (now() at time zone 'Africa/Nairobi')::date $$;
create or replace function public.training_start(s public.training_sessions) returns timestamptz language sql stable as $$ select s.starts_on::timestamp at time zone 'Africa/Nairobi' $$;
create or replace function public.training_end(s public.training_sessions) returns timestamptz language sql stable as $$
  select training_start(s) + greatest(interval '72 hours', (s.ends_on - s.starts_on + 1) * interval '1 day') $$;
create or replace function public.training_open_for(s public.training_sessions, p public.training_participants) returns boolean language sql stable as $$
  select now() >= training_start(s) and now() < greatest(training_end(s), coalesce(p.window_until, training_end(s))) $$;
create or replace function public.training_quiz_count(pid uuid) returns int language sql stable security definer set search_path = public as $$ select count(*)::int from training_quiz where programme_id = pid $$;

-- Participant lookup; a participant added by the facilitator (no phone yet) is claimed by the first phone used.
drop function public.training_me(text, text, text);
create or replace function public.training_me(p_slug text, p_phone text, p_device text, out s training_sessions, out p training_participants)
language plpgsql security definer set search_path = public as $$
begin
  select * into s from training_sessions where slug = p_slug;
  if s.id is null then raise exception 'session not found'; end if;
  select * into p from training_participants where session_id = s.id and phone = training_phone(p_phone);
  if p.id is null then raise exception 'this phone number is not registered for this session. Register first'; end if;
  if p.device_id = '' and length(coalesce(p_device, '')) >= 16 then
    update training_participants set device_id = p_device where id = p.id returning * into p;
  elsif p.device_id <> coalesce(p_device, '') then
    raise exception 'please continue on the same phone you used to register';
  end if;
end $$;
revoke all on function public.training_me(text, text, text) from public, anon, authenticated;

create or replace function public.training_missing_days(s public.training_sessions, p public.training_participants) returns date[]
language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(d::date order by d), '{}') from generate_series(s.starts_on, least(s.ends_on, training_today()), interval '1 day') d
  where s.require_attendance and not exists (select 1 from training_attendance a where a.participant_id = p.id and a.day = d::date)
$$;

-- ---------- participant functions ----------
create or replace function public.training_session_public(p_slug text) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('slug', s.slug, 'title', s.title, 'summary', s.summary, 'outcomes', s.outcomes,
    'starts_on', s.starts_on, 'ends_on', s.ends_on, 'status', s.status, 'materials', s.materials,
    'client', e.client, 'venue', e.venue, 'review_url', e.review_url, 'min_read_minutes', s.min_read_minutes,
    'window_open', now() >= training_start(s) and now() < training_end(s), 'window_note', training_window_text(s),
    'has_slides', exists (select 1 from training_slides x where x.programme_id = s.programme_id),
    'has_quiz', training_quiz_count(s.programme_id) > 0, 'require_attendance', s.require_attendance)
  from training_sessions s join training_events e on e.id = s.event_id where s.slug = p_slug
$$;

create or replace function public.training_event_public(p_slug text) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('client', e.client, 'venue', e.venue, 'sessions', coalesce((select json_agg(json_build_object(
    'slug', s.slug, 'title', s.title, 'starts_on', s.starts_on, 'ends_on', s.ends_on, 'status', s.status) order by s.starts_on, s.title)
    from training_sessions s where s.event_id = e.id and (not s.is_test or e.slug = 'timsauti-test')), '[]'::json))
  from training_events e where e.slug = lower(btrim(p_slug))
$$;

create or replace function public.training_checkin(p_slug text, p_phone text, p_device text, p_code text) returns json
language plpgsql security definer set search_path = public as $$
declare m record; d training_days;
begin
  select * into m from training_me(p_slug, p_phone, p_device);
  if not training_open_for(m.s, m.p) then raise exception '%', training_window_text(m.s); end if;
  select * into d from training_days where session_id = (m.s).id and day = training_today();
  if d.code is null or d.code <> btrim(coalesce(p_code, '')) then raise exception 'that code is not correct for today. Check the code on the screen'; end if;
  insert into training_attendance (participant_id, day, how) values ((m.p).id, training_today(), 'code') on conflict do nothing;
  return json_build_object('ok', true, 'day', training_today());
end $$;

drop function public.training_notes_for(text, text, text);
create or replace function public.training_notes_for(p_slug text, p_phone text, p_device text) returns json
language plpgsql security definer set search_path = public as $$
declare m record;
begin
  select * into m from training_me(p_slug, p_phone, p_device);
  if not training_open_for(m.s, m.p) then raise exception '%', training_window_text(m.s); end if;
  if training_quiz_count((m.s).programme_id) > 0 and not exists (select 1 from training_quiz_answers where participant_id = (m.p).id and phase = 'pre') then
    raise exception 'please answer the short starting quiz first. It takes two minutes';
  end if;
  return json_build_object('name', (m.p).full_name, 'tag', right((m.p).phone, 4),
    'full', (select body from training_programme_notes where programme_id = (m.s).programme_id and kind = 'full'),
    'points', (select body from training_programme_notes where programme_id = (m.s).programme_id and kind = 'points'),
    'need_seconds', (m.s).min_read_minutes * 60, 'seconds', (m.p).notes_seconds, 'end_seen', (m.p).notes_end_seen, 'done', (m.p).notes_done_at is not null);
end $$;

create or replace function public.training_notes_progress(p_slug text, p_phone text, p_device text, p_end_seen boolean) returns json
language plpgsql security definer set search_path = public as $$
declare m record; add_s int; secs int; endseen boolean;
begin
  select * into m from training_me(p_slug, p_phone, p_device);
  if not training_open_for(m.s, m.p) then raise exception '%', training_window_text(m.s); end if;
  add_s := case when (m.p).notes_last_beat is null then 0 else least(45, greatest(0, extract(epoch from now() - (m.p).notes_last_beat)::int)) end;
  update training_participants set notes_seconds = notes_seconds + add_s, notes_last_beat = now(), notes_end_seen = notes_end_seen or coalesce(p_end_seen, false)
  where id = (m.p).id returning notes_seconds, notes_end_seen into secs, endseen;
  if secs >= (m.s).min_read_minutes * 60 and endseen then
    update training_participants set notes_done_at = coalesce(notes_done_at, now()) where id = (m.p).id;
  end if;
  return json_build_object('seconds', secs, 'end_seen', endseen, 'need_seconds', (m.s).min_read_minutes * 60, 'done', secs >= (m.s).min_read_minutes * 60 and endseen);
end $$;

create or replace function public.training_quiz_for(p_slug text, p_phone text, p_device text, p_phase text) returns json
language plpgsql security definer set search_path = public as $$
declare m record; done training_quiz_answers;
begin
  select * into m from training_me(p_slug, p_phone, p_device);
  if not training_open_for(m.s, m.p) then raise exception '%', training_window_text(m.s); end if;
  select * into done from training_quiz_answers where participant_id = (m.p).id and phase = p_phase;
  return json_build_object('done', done.participant_id is not null, 'score', done.score, 'total', done.total,
    'questions', coalesce((select json_agg(json_build_object('n', n, 'prompt', prompt, 'options', options) order by n) from training_quiz where programme_id = (m.s).programme_id), '[]'::json));
end $$;

create or replace function public.training_quiz_submit(p_slug text, p_phone text, p_device text, p_phase text, p_answers int[]) returns json
language plpgsql security definer set search_path = public as $$
declare m record; sc int; tot int;
begin
  select * into m from training_me(p_slug, p_phone, p_device);
  if not training_open_for(m.s, m.p) then raise exception '%', training_window_text(m.s); end if;
  if p_phase not in ('pre', 'post') then raise exception 'unknown quiz'; end if;
  if p_phase = 'post' then
    if (m.p).notes_done_at is null then raise exception 'please finish reading the training notes first'; end if;
    if training_today() < (m.s).ends_on then raise exception 'the closing quiz opens on the last day of the training'; end if;
  end if;
  select count(*), count(*) filter (where q.answer = p_answers[q.n]) into tot, sc from training_quiz q where q.programme_id = (m.s).programme_id;
  if tot = 0 then raise exception 'this training has no quiz'; end if;
  if coalesce(array_length(p_answers, 1), 0) < tot then raise exception 'please answer every question'; end if;
  insert into training_quiz_answers (participant_id, phase, answers, score, total) values ((m.p).id, p_phase, p_answers, sc, tot)
  on conflict (participant_id, phase) do nothing;
  return json_build_object('ok', true, 'score', sc, 'total', tot);
end $$;

create or replace function public.training_slides_meta(p_slug text, p_phone text, p_device text) returns json
language plpgsql security definer set search_path = public as $$
declare m record;
begin
  select * into m from training_me(p_slug, p_phone, p_device);
  if not training_open_for(m.s, m.p) then raise exception '%', training_window_text(m.s); end if;
  return json_build_object('count', (select count(*) from training_slides where programme_id = (m.s).programme_id),
    'current', (m.s).current_slide, 'max', case when training_today() > (m.s).ends_on then 999 else (m.s).max_slide end,
    'name', (m.p).full_name, 'tag', right((m.p).phone, 4));
end $$;

create or replace function public.training_slide(p_slug text, p_phone text, p_device text, p_n int) returns text
language plpgsql security definer set search_path = public as $$
declare m record;
begin
  select * into m from training_me(p_slug, p_phone, p_device);
  if not training_open_for(m.s, m.p) then raise exception '%', training_window_text(m.s); end if;
  if p_n > (m.s).max_slide and training_today() <= (m.s).ends_on then raise exception 'this slide has not been presented yet'; end if;
  return (select image from training_slides where programme_id = (m.s).programme_id and n = p_n);
end $$;

drop function public.training_evaluate(text, text, text, jsonb, text, text, text, boolean);
create or replace function public.training_evaluate(p_slug text, p_phone text, p_device text, p_ratings jsonb, p_learned text, p_apply text, p_improve text, p_recommend boolean)
returns json language plpgsql security definer set search_path = public as $$
declare m record; k text; v int;
begin
  select * into m from training_me(p_slug, p_phone, p_device);
  if not training_open_for(m.s, m.p) then raise exception '%', training_window_text(m.s); end if;
  if (m.p).notes_done_at is null then raise exception 'please finish reading the training notes first. Open the Notes tab'; end if;
  if training_today() < (m.s).ends_on then raise exception 'the evaluation opens on the last day of the training, %', to_char((m.s).ends_on, 'FMDay FMDD FMMonth'); end if;
  if cardinality(training_missing_days(m.s, m.p)) > 0 then raise exception 'please enter the attendance code shown on the screen for each training day first'; end if;
  if training_quiz_count((m.s).programme_id) > 0 and not exists (select 1 from training_quiz_answers where participant_id = (m.p).id and phase = 'post') then
    raise exception 'please answer the closing quiz first';
  end if;
  if jsonb_typeof(p_ratings) is distinct from 'object' then raise exception 'ratings missing'; end if;
  foreach k in array array['content', 'facilitator', 'methods', 'time', 'venue', 'overall'] loop
    v := (p_ratings ->> k)::int;
    if v is null or v < 1 or v > 5 then raise exception 'please rate every item from 1 to 5'; end if;
  end loop;
  insert into training_evaluations (participant_id, ratings, learned, apply_at_work, improve, recommend)
  values ((m.p).id, p_ratings, left(coalesce(p_learned, ''), 800), left(coalesce(p_apply, ''), 800), left(coalesce(p_improve, ''), 800), p_recommend)
  on conflict (participant_id) do update set ratings = excluded.ratings, learned = excluded.learned,
    apply_at_work = excluded.apply_at_work, improve = excluded.improve, recommend = excluded.recommend, created_at = now();
  insert into training_certificates (participant_id, code, approved, approved_at)
  values ((m.p).id, upper(substr(md5(gen_random_uuid()::text), 1, 4) || '-' || substr(md5(gen_random_uuid()::text), 1, 4)), (m.s).auto_certify, case when (m.s).auto_certify then now() end)
  on conflict (participant_id) do nothing;
  return json_build_object('ok', true);
end $$;

drop function public.training_review_opened(text, text, text);
create or replace function public.training_review_opened(p_slug text, p_phone text, p_device text, p_skipped boolean default false) returns void
language plpgsql security definer set search_path = public as $$
declare m record;
begin
  select * into m from training_me(p_slug, p_phone, p_device);
  update training_participants set review_opened_at = coalesce(review_opened_at, now()), review_skipped = review_opened_at is null and coalesce(p_skipped, false)
  where id = (m.p).id;
end $$;

drop function public.training_my_certificate(text, text, text);
create or replace function public.training_my_certificate(p_slug text, p_phone text, p_device text) returns json
language plpgsql security definer set search_path = public as $$
declare s training_sessions; p training_participants; c training_certificates; e training_events; missing date[]; card json; hasq boolean;
begin
  select * into s from training_sessions where slug = p_slug;
  select * into e from training_events where id = s.event_id;
  select * into p from training_participants where session_id = s.id and phone = training_phone(p_phone);
  if p.id is null then return json_build_object('status', 'not_registered'); end if;
  if p.device_id = '' and length(coalesce(p_device, '')) >= 16 then update training_participants set device_id = p_device where id = p.id returning * into p; end if;
  if p.device_id <> coalesce(p_device, '') then return json_build_object('status', 'wrong_device'); end if;
  card := json_build_object('name', p.full_name, 'title', s.title, 'client', e.client, 'starts_on', s.starts_on, 'ends_on', s.ends_on);
  select * into c from training_certificates where participant_id = p.id;
  if c.approved then return json_build_object('status', 'ready', 'code', c.code, 'card', card); end if;
  if not training_open_for(s, p) then return json_build_object('status', 'closed', 'note', training_window_text(s)); end if;
  hasq := training_quiz_count(s.programme_id) > 0;
  if hasq and not exists (select 1 from training_quiz_answers where participant_id = p.id and phase = 'pre') then return json_build_object('status', 'pre_quiz'); end if;
  if p.notes_done_at is null then return json_build_object('status', 'notes_pending', 'seconds', p.notes_seconds, 'need_seconds', s.min_read_minutes * 60, 'end_seen', p.notes_end_seen); end if;
  missing := training_missing_days(s, p);
  if cardinality(missing) > 0 then return json_build_object('status', 'attendance', 'missing', missing); end if;
  if training_today() < s.ends_on then return json_build_object('status', 'eval_not_open', 'opens', s.ends_on); end if;
  if hasq and not exists (select 1 from training_quiz_answers where participant_id = p.id and phase = 'post') then return json_build_object('status', 'post_quiz'); end if;
  if c.participant_id is null then return json_build_object('status', 'no_evaluation'); end if;
  if p.review_opened_at is null and e.review_url <> '' then return json_build_object('status', 'no_review', 'review_url', e.review_url); end if;
  return json_build_object('status', 'pending', 'card', card);
end $$;

grant execute on function public.training_checkin(text, text, text, text), public.training_notes_for(text, text, text), public.training_notes_progress(text, text, text, boolean),
  public.training_quiz_for(text, text, text, text), public.training_quiz_submit(text, text, text, text, int[]), public.training_slides_meta(text, text, text),
  public.training_slide(text, text, text, int), public.training_evaluate(text, text, text, jsonb, text, text, text, boolean),
  public.training_review_opened(text, text, text, boolean), public.training_my_certificate(text, text, text) to anon, authenticated;

-- ---------- admin functions ----------
create or replace function public.training_guard() returns void language plpgsql stable as $$
begin if not public.has_permission('training.manage') then raise exception 'not allowed'; end if; end $$;

create or replace function public.training_admin_sessions() returns json
language plpgsql stable security definer set search_path = public as $$
begin
  perform training_guard();
  return coalesce((select json_agg(x order by x.is_test, x.starts_on desc, x.title) from (
    select s.id, s.slug, s.title, s.starts_on, s.ends_on, s.status, s.auto_certify, s.require_attendance, s.is_test, s.sms_on_certificate,
      s.programme_id, s.current_slide, s.min_read_minutes, e.id as event_id, e.slug as event_slug, e.client, e.venue, e.review_url,
      (select count(*) from training_participants p where p.session_id = s.id) as registered,
      (select count(*) from training_evaluations v join training_participants p on p.id = v.participant_id where p.session_id = s.id) as evaluated,
      (select count(*) from training_certificates c join training_participants p on p.id = c.participant_id where p.session_id = s.id and c.approved) as certified,
      (select count(*) from training_slides x where x.programme_id = s.programme_id) as slides
    from training_sessions s join training_events e on e.id = s.event_id) x), '[]'::json);
end $$;

-- Create or update a session: pick a programme, then organisation, venue and dates.
create or replace function public.training_admin_session_save(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare ev uuid; prog training_programmes; sid uuid; org text := btrim(p ->> 'client'); oslug text; sslug text;
begin
  perform training_guard();
  select * into prog from training_programmes where id = (p ->> 'programme_id')::uuid;
  if prog.id is null then raise exception 'choose a training programme'; end if;
  if length(coalesce(org, '')) < 2 then raise exception 'enter the organisation name'; end if;
  oslug := coalesce(nullif(p ->> 'event_slug', ''), trim(both '-' from regexp_replace(lower(regexp_replace(org, '\m(tea factory|factory|ltd|limited|company)\M', '', 'gi')), '[^a-z0-9]+', '-', 'g')));
  insert into training_events (slug, client, venue, review_url) values (oslug, org, coalesce(p ->> 'venue', ''), coalesce(nullif(p ->> 'review_url', ''), 'https://g.page/r/CR9yu7HsXzMeEBI/review'))
  on conflict (slug) do update set client = excluded.client, venue = excluded.venue returning id into ev;
  sslug := coalesce(nullif(p ->> 'slug', ''), oslug || '-' || left(prog.slug, 30) || '-' || to_char((p ->> 'starts_on')::date, 'YYMMDD'));
  insert into training_sessions (event_id, slug, title, summary, outcomes, starts_on, ends_on, programme_id, min_read_minutes, status, auto_certify, require_attendance, is_test, sms_on_certificate)
  values (ev, sslug, prog.title, prog.summary, prog.outcomes, (p ->> 'starts_on')::date, coalesce(nullif(p ->> 'ends_on', '')::date, (p ->> 'starts_on')::date), prog.id, prog.min_read_minutes,
    coalesce(p ->> 'status', 'open'), coalesce((p ->> 'auto_certify')::boolean, false), coalesce((p ->> 'require_attendance')::boolean, true),
    coalesce((p ->> 'is_test')::boolean, false), coalesce((p ->> 'sms_on_certificate')::boolean, false))
  on conflict (slug) do update set event_id = excluded.event_id, title = excluded.title, summary = excluded.summary, outcomes = excluded.outcomes,
    starts_on = excluded.starts_on, ends_on = excluded.ends_on, programme_id = excluded.programme_id, min_read_minutes = excluded.min_read_minutes, status = excluded.status,
    auto_certify = excluded.auto_certify, require_attendance = excluded.require_attendance, is_test = excluded.is_test, sms_on_certificate = excluded.sms_on_certificate
  returning id into sid;
  return sid;
end $$;

create or replace function public.training_admin_programmes() returns json
language plpgsql stable security definer set search_path = public as $$
begin
  perform training_guard();
  return coalesce((select json_agg(json_build_object('id', p.id, 'slug', p.slug, 'title', p.title, 'summary', p.summary, 'outcomes', p.outcomes, 'min_read_minutes', p.min_read_minutes,
    'slides', (select count(*) from training_slides x where x.programme_id = p.id), 'quiz', (select count(*) from training_quiz q where q.programme_id = p.id),
    'notes', coalesce((select length(body) from training_programme_notes n where n.programme_id = p.id and kind = 'full'), 0),
    'sessions', (select count(*) from training_sessions s where s.programme_id = p.id)) order by p.title) from training_programmes p), '[]'::json);
end $$;

create or replace function public.training_admin_programme_get(p_id uuid) returns json
language plpgsql stable security definer set search_path = public as $$
begin
  perform training_guard();
  return json_build_object('full', coalesce((select body from training_programme_notes where programme_id = p_id and kind = 'full'), ''),
    'points', coalesce((select body from training_programme_notes where programme_id = p_id and kind = 'points'), ''),
    'quiz', coalesce((select json_agg(json_build_object('prompt', prompt, 'options', options, 'answer', answer) order by n) from training_quiz where programme_id = p_id), '[]'::json));
end $$;

create or replace function public.training_admin_programme_save(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare pid uuid; q jsonb; i int := 0;
begin
  perform training_guard();
  insert into training_programmes (id, slug, title, summary, outcomes, min_read_minutes)
  values (coalesce(nullif(p ->> 'id', '')::uuid, gen_random_uuid()), coalesce(nullif(p ->> 'slug', ''), trim(both '-' from regexp_replace(lower(p ->> 'title'), '[^a-z0-9]+', '-', 'g'))),
    p ->> 'title', coalesce(p ->> 'summary', ''), coalesce(array(select jsonb_array_elements_text(p -> 'outcomes')), '{}'), coalesce((p ->> 'min_read_minutes')::int, 10))
  on conflict (id) do update set title = excluded.title, summary = excluded.summary, outcomes = excluded.outcomes, min_read_minutes = excluded.min_read_minutes
  returning id into pid;
  if p ? 'full' then
    insert into training_programme_notes (programme_id, kind, body) values (pid, 'full', p ->> 'full'), (pid, 'points', coalesce(p ->> 'points', ''))
    on conflict (programme_id, kind) do update set body = excluded.body, updated_at = now();
  end if;
  if p ? 'quiz' then
    delete from training_quiz where programme_id = pid;
    for q in select * from jsonb_array_elements(p -> 'quiz') loop
      i := i + 1;
      insert into training_quiz (programme_id, n, prompt, options, answer)
      values (pid, i, q ->> 'prompt', array(select jsonb_array_elements_text(q -> 'options')), (q ->> 'answer')::int);
    end loop;
  end if;
  -- Sessions that have not started keep the programme's latest title and description.
  update training_sessions set title = pr.title, summary = pr.summary, outcomes = pr.outcomes, min_read_minutes = pr.min_read_minutes
  from training_programmes pr where pr.id = pid and training_sessions.programme_id = pid and training_sessions.starts_on >= training_today();
  return pid;
end $$;

create or replace function public.training_admin_slide_save(p_programme uuid, p_n int, p_image text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform training_guard();
  insert into training_slides (programme_id, n, image) values (p_programme, p_n, p_image) on conflict (programme_id, n) do update set image = excluded.image;
end $$;
create or replace function public.training_admin_slides_trim(p_programme uuid, p_count int) returns void
language plpgsql security definer set search_path = public as $$
begin perform training_guard(); delete from training_slides where programme_id = p_programme and n > p_count; end $$;
create or replace function public.training_admin_slide_get(p_session uuid, p_n int) returns text
language plpgsql stable security definer set search_path = public as $$
begin
  perform training_guard();
  return (select x.image from training_slides x join training_sessions s on s.programme_id = x.programme_id where s.id = p_session and x.n = p_n);
end $$;

-- Presenter: moves the live slide for everyone following on their phones.
create or replace function public.training_admin_present(p_session uuid, p_n int) returns json
language plpgsql security definer set search_path = public as $$
declare s training_sessions; total int;
begin
  perform training_guard();
  select * into s from training_sessions where id = p_session;
  select count(*) into total from training_slides where programme_id = s.programme_id;
  update training_sessions set current_slide = greatest(1, least(p_n, greatest(total, 1))), max_slide = greatest(max_slide, least(p_n, greatest(total, 1))) where id = p_session;
  return json_build_object('current', greatest(1, least(p_n, greatest(total, 1))), 'count', total);
end $$;

-- Today's attendance code (created on first request).
create or replace function public.training_admin_day_code(p_session uuid) returns json
language plpgsql security definer set search_path = public as $$
declare c text;
begin
  perform training_guard();
  insert into training_days (session_id, day, code) values (p_session, training_today(), lpad((floor(random() * 9000) + 1000)::int::text, 4, '0'))
  on conflict (session_id, day) do nothing;
  select code into c from training_days where session_id = p_session and day = training_today();
  return json_build_object('day', training_today(), 'code', c);
end $$;

create or replace function public.training_admin_participants(p_session uuid) returns json
language plpgsql stable security definer set search_path = public as $$
begin
  perform training_guard();
  return coalesce((select json_agg(x order by x.created_at) from (
    select p.id, p.full_name, p.phone, p.department, p.staff_no, p.gender, p.created_at, p.notes_seconds, p.notes_done_at is not null as notes_done,
      p.review_opened_at is not null as reviewed, p.review_skipped, p.device_id <> '' as has_device, p.window_until,
      (select array_agg(a.day order by a.day) from training_attendance a where a.participant_id = p.id) as days,
      (select score from training_quiz_answers q where q.participant_id = p.id and phase = 'pre') as pre_score,
      (select score from training_quiz_answers q where q.participant_id = p.id and phase = 'post') as post_score,
      v.ratings, v.learned, v.apply_at_work, v.improve, v.recommend, c.code, c.number, coalesce(c.approved, false) as approved
    from training_participants p left join training_evaluations v on v.participant_id = p.id
    left join training_certificates c on c.participant_id = p.id where p.session_id = p_session) x), '[]'::json);
end $$;

create or replace function public.training_admin_add_participant(p_session uuid, p_name text, p_phone text, p_department text default '') returns uuid
language plpgsql security definer set search_path = public as $$
declare pid uuid; ph text := training_phone(p_phone);
begin
  perform training_guard();
  if ph !~ '^254[17][0-9]{8}$' then raise exception 'enter a valid Kenyan phone number'; end if;
  insert into training_participants (session_id, full_name, phone, department, device_id) values (p_session, btrim(p_name), ph, coalesce(p_department, ''), '')
  returning id into pid;
  return pid;
end $$;

create or replace function public.training_admin_participant_action(p_participant uuid, p_action text, p_value text default null) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform training_guard();
  if p_action = 'reset_device' then update training_participants set device_id = '' where id = p_participant;
  elsif p_action = 'extend' then update training_participants set window_until = greatest(coalesce(window_until, now()), now()) + make_interval(hours => coalesce(p_value::int, 24)) where id = p_participant;
  elsif p_action = 'attend' then insert into training_attendance (participant_id, day, how) values (p_participant, p_value::date, 'admin') on conflict do nothing;
  elsif p_action = 'unattend' then delete from training_attendance where participant_id = p_participant and day = p_value::date;
  elsif p_action = 'notes_done' then update training_participants set notes_done_at = coalesce(notes_done_at, now()) where id = p_participant;
  elsif p_action = 'delete' then delete from training_participants where id = p_participant;
  else raise exception 'unknown action'; end if;
end $$;

-- Data for the factory report.
create or replace function public.training_admin_report(p_session uuid) returns json
language plpgsql stable security definer set search_path = public as $$
declare s training_sessions; e training_events;
begin
  perform training_guard();
  select * into s from training_sessions where id = p_session; select * into e from training_events where id = s.event_id;
  return json_build_object('title', s.title, 'client', e.client, 'venue', e.venue, 'starts_on', s.starts_on, 'ends_on', s.ends_on,
    'outcomes', s.outcomes, 'is_test', s.is_test,
    'registered', (select count(*) from training_participants where session_id = s.id),
    'female', (select count(*) from training_participants where session_id = s.id and gender = 'female'),
    'male', (select count(*) from training_participants where session_id = s.id and gender = 'male'),
    'days', (select coalesce(json_agg(json_build_object('day', d::date, 'present', (select count(*) from training_attendance a join training_participants p on p.id = a.participant_id where p.session_id = s.id and a.day = d::date)) order by d), '[]'::json)
             from generate_series(s.starts_on, s.ends_on, interval '1 day') d),
    'departments', (select coalesce(json_agg(json_build_object('name', dep, 'count', n) order by n desc), '[]'::json) from (select coalesce(nullif(btrim(department), ''), 'Not stated') dep, count(*) n from training_participants where session_id = s.id group by 1) d),
    'evaluated', (select count(*) from training_evaluations v join training_participants p on p.id = v.participant_id where p.session_id = s.id),
    'ratings', (select json_object_agg(k, round(av, 2)) from (select k, avg((v.ratings ->> k)::numeric) av from training_evaluations v join training_participants p on p.id = v.participant_id, unnest(array['content','facilitator','methods','time','venue','overall']) k where p.session_id = s.id group by k) r),
    'recommend', (select count(*) filter (where recommend) from training_evaluations v join training_participants p on p.id = v.participant_id where p.session_id = s.id),
    'quiz_total', training_quiz_count(s.programme_id),
    'pre_avg', (select round(avg(score::numeric / nullif(total, 0)) * 100) from training_quiz_answers q join training_participants p on p.id = q.participant_id where p.session_id = s.id and phase = 'pre'),
    'post_avg', (select round(avg(score::numeric / nullif(total, 0)) * 100) from training_quiz_answers q join training_participants p on p.id = q.participant_id where p.session_id = s.id and phase = 'post'),
    'pre_n', (select count(*) from training_quiz_answers q join training_participants p on p.id = q.participant_id where p.session_id = s.id and phase = 'pre'),
    'post_n', (select count(*) from training_quiz_answers q join training_participants p on p.id = q.participant_id where p.session_id = s.id and phase = 'post'),
    'certified', (select count(*) from training_certificates c join training_participants p on p.id = c.participant_id where p.session_id = s.id and c.approved),
    'learned', (select coalesce(json_agg(t), '[]'::json) from (select v.learned t from training_evaluations v join training_participants p on p.id = v.participant_id where p.session_id = s.id and length(btrim(v.learned)) > 15 order by length(v.learned) desc limit 8) a),
    'apply', (select coalesce(json_agg(t), '[]'::json) from (select v.apply_at_work t from training_evaluations v join training_participants p on p.id = v.participant_id where p.session_id = s.id and length(btrim(v.apply_at_work)) > 15 order by length(v.apply_at_work) desc limit 8) a),
    'improve', (select coalesce(json_agg(t), '[]'::json) from (select v.improve t from training_evaluations v join training_participants p on p.id = v.participant_id where p.session_id = s.id and length(btrim(v.improve)) > 10 order by length(v.improve) desc limit 8) a),
    'signatory_name', (select value from training_settings where key = 'signatory_name'), 'signatory_title', (select value from training_settings where key = 'signatory_title'),
    'signature', (select value from training_settings where key = 'signature'));
end $$;

-- Optional SMS when a certificate is approved (uses the existing SMS outbox and sender; each SMS costs a little).
create or replace function public.training_cert_sms() returns trigger language plpgsql security definer set search_path = public as $$
declare p training_participants; s training_sessions;
begin
  if new.approved and (tg_op = 'INSERT' or not old.approved) then
    select * into p from training_participants where id = new.participant_id;
    select * into s from training_sessions where id = p.session_id;
    if s.sms_on_certificate then
      insert into sms_outbox (phone, message, reason, ref)
      values ('+' || p.phone, left('Hello ' || split_part(p.full_name, ' ', 1) || ', your Timsauti Training certificate for ' || s.title || ' is ready. Open https://technapesa.co.ke/training/certificate/?c=' || new.code, 300), 'training_certificate', new.code)
      on conflict (reason, ref) do nothing;
    end if;
  end if;
  return new;
end $$;
create trigger training_cert_sms after insert or update on public.training_certificates for each row execute function public.training_cert_sms();

revoke all on function public.training_admin_session_save(jsonb), public.training_admin_programmes(), public.training_admin_programme_get(uuid), public.training_admin_programme_save(jsonb),
  public.training_admin_slide_save(uuid, int, text), public.training_admin_slides_trim(uuid, int), public.training_admin_slide_get(uuid, int), public.training_admin_present(uuid, int),
  public.training_admin_day_code(uuid), public.training_admin_add_participant(uuid, text, text, text), public.training_admin_participant_action(uuid, text, text), public.training_admin_report(uuid) from public, anon;
grant execute on function public.training_admin_session_save(jsonb), public.training_admin_programmes(), public.training_admin_programme_get(uuid), public.training_admin_programme_save(jsonb),
  public.training_admin_slide_save(uuid, int, text), public.training_admin_slides_trim(uuid, int), public.training_admin_slide_get(uuid, int), public.training_admin_present(uuid, int),
  public.training_admin_day_code(uuid), public.training_admin_add_participant(uuid, text, text, text), public.training_admin_participant_action(uuid, text, text), public.training_admin_report(uuid) to authenticated;
