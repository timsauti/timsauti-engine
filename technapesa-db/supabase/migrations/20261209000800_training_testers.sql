-- Tester phones (owner, 9 Dec 2026): numbers listed in the private setting test_phones are not limited by the 72 hour window,

-- the phone lock, the two people per phone rule, reading time, attendance codes, quiz order or the last day rule. The numbers are

-- loaded from the private vault (training/test_phones.txt) and never stored in this repository.

insert into public.training_settings (key, value) values ('test_phones', '') on conflict do nothing;

create or replace function public.training_is_tester(p_phone text) returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(public.training_phone(p_phone) = any (string_to_array(replace((select value from training_settings where key = 'test_phones'), ' ', ''), ',')), false) $$;
revoke all on function public.training_is_tester(text) from public, anon, authenticated;

create or replace function public.training_open_for(s public.training_sessions, p public.training_participants) returns boolean language sql stable as $$
  select training_is_tester(p.phone) or (now() >= training_start(s) and now() < greatest(training_end(s), coalesce(p.window_until, training_end(s)))) $$;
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

create or replace function public.training_missing_days(s public.training_sessions, p public.training_participants) returns date[]
language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(d::date order by d), '{}') from generate_series(s.starts_on, least(s.ends_on, training_today()), interval '1 day') d
  where s.require_attendance and not training_is_tester(p.phone) and not exists (select 1 from training_attendance a where a.participant_id = p.id and a.day = d::date)
$$;

create or replace function public.training_me(p_slug text, p_phone text, p_device text, out s training_sessions, out p training_participants)
language plpgsql security definer set search_path = public as $$
begin
  select * into s from training_sessions where slug = p_slug;
  if s.id is null then raise exception 'session not found'; end if;
  select * into p from training_participants where session_id = s.id and phone = training_phone(p_phone);
  if p.id is null then raise exception 'this phone number is not registered for this session. Register first'; end if;
  if p.device_id = '' and length(coalesce(p_device, '')) >= 16 then
    update training_participants set device_id = p_device where id = p.id returning * into p;
  elsif p.device_id <> coalesce(p_device, '') and training_is_tester(p.phone) and length(coalesce(p_device, '')) >= 16 then
    update training_participants set device_id = p_device where id = p.id returning * into p;
  elsif p.device_id <> coalesce(p_device, '') then
    raise exception 'please continue on the same phone you used to register';
  end if;
end $$;

create or replace function public.training_notes_for(p_slug text, p_phone text, p_device text) returns json
language plpgsql security definer set search_path = public as $$
declare m record;
begin
  select * into m from training_me(p_slug, p_phone, p_device);
  if not training_open_for(m.s, m.p) then raise exception '%', training_window_text(m.s); end if;
  if not training_is_tester((m.p).phone) and training_quiz_count((m.s).programme_id) > 0 and not exists (select 1 from training_quiz_answers where participant_id = (m.p).id and phase = 'pre') then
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
  if (secs >= (m.s).min_read_minutes * 60 and endseen) or training_is_tester((m.p).phone) then
    update training_participants set notes_done_at = coalesce(notes_done_at, now()) where id = (m.p).id;
  end if;
  return json_build_object('seconds', secs, 'end_seen', endseen, 'need_seconds', (m.s).min_read_minutes * 60, 'done', (secs >= (m.s).min_read_minutes * 60 and endseen) or training_is_tester((m.p).phone));
end $$;

create or replace function public.training_quiz_submit(p_slug text, p_phone text, p_device text, p_phase text, p_answers int[]) returns json
language plpgsql security definer set search_path = public as $$
declare m record; sc int; tot int;
begin
  select * into m from training_me(p_slug, p_phone, p_device);
  if not training_open_for(m.s, m.p) then raise exception '%', training_window_text(m.s); end if;
  if p_phase not in ('pre', 'post') then raise exception 'unknown quiz'; end if;
  if p_phase = 'post' and not training_is_tester((m.p).phone) then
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

create or replace function public.training_slide(p_slug text, p_phone text, p_device text, p_n int) returns text
language plpgsql security definer set search_path = public as $$
declare m record;
begin
  select * into m from training_me(p_slug, p_phone, p_device);
  if not training_open_for(m.s, m.p) then raise exception '%', training_window_text(m.s); end if;
  if not training_is_tester((m.p).phone) and p_n > (m.s).max_slide and training_today() <= (m.s).ends_on then raise exception 'this slide has not been presented yet'; end if;
  return (select image from training_slides where programme_id = (m.s).programme_id and n = p_n);
end $$;

create or replace function public.training_evaluate(p_slug text, p_phone text, p_device text, p_ratings jsonb, p_learned text, p_apply text, p_improve text, p_recommend boolean)
returns json language plpgsql security definer set search_path = public as $$
declare m record; k text; v int;
begin
  select * into m from training_me(p_slug, p_phone, p_device);
  if not training_open_for(m.s, m.p) then raise exception '%', training_window_text(m.s); end if;
  if not training_is_tester((m.p).phone) then
  if (m.p).notes_done_at is null then raise exception 'please finish reading the training notes first. Open the Notes tab'; end if;
  if training_today() < (m.s).ends_on then raise exception 'the evaluation opens on the last day of the training, %', to_char((m.s).ends_on, 'FMDay FMDD FMMonth'); end if;
  if cardinality(training_missing_days(m.s, m.p)) > 0 then raise exception 'please enter the attendance code shown on the screen for each training day first'; end if;
  if training_quiz_count((m.s).programme_id) > 0 and not exists (select 1 from training_quiz_answers where participant_id = (m.p).id and phase = 'post') then
    raise exception 'please answer the closing quiz first';
  end if;
  end if;
  if jsonb_typeof(p_ratings) is distinct from 'object' then raise exception 'ratings missing'; end if;
  foreach k in array array['content', 'facilitator', 'overall'] loop
    v := (p_ratings ->> k)::int;
    if v is null or v < 1 or v > 5 then raise exception 'please rate every item from 1 to 5'; end if;
  end loop;
  if p_recommend is null then raise exception 'please say if you would recommend this training'; end if;
  insert into training_evaluations (participant_id, ratings, learned, apply_at_work, improve, recommend)
  values ((m.p).id, p_ratings, left(coalesce(p_learned, ''), 800), left(coalesce(p_apply, ''), 800), left(coalesce(p_improve, ''), 800), p_recommend)
  on conflict (participant_id) do update set ratings = excluded.ratings, learned = excluded.learned,
    apply_at_work = excluded.apply_at_work, improve = excluded.improve, recommend = excluded.recommend, created_at = now();
  insert into training_certificates (participant_id, code, approved, approved_at)
  values ((m.p).id, upper(substr(md5(gen_random_uuid()::text), 1, 4) || '-' || substr(md5(gen_random_uuid()::text), 1, 4)), (m.s).auto_certify, case when (m.s).auto_certify then now() end)
  on conflict (participant_id) do nothing;
  return json_build_object('ok', true);
end $$;

create or replace function public.training_register(p_slug text, p_name text, p_phone text, p_device text, p_department text default '', p_staff_no text default '', p_gender text default '')
returns json language plpgsql security definer set search_path = public as $$
declare s training_sessions; ph text := training_phone(p_phone); n text := btrim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g')); d text := left(coalesce(p_device, ''), 64);
begin
  select * into s from training_sessions where slug = p_slug;
  if s.id is null then raise exception 'session not found'; end if;
  if s.status <> 'open' then raise exception 'registration for this session is closed'; end if;
  if not training_window_open(s) and not training_is_tester(ph) then raise exception '%', training_window_text(s); end if;
  if ph !~ '^254[17][0-9]{8}$' then raise exception 'enter a valid Kenyan phone number, for example 0712 345 678'; end if;
  if length(n) < 3 then raise exception 'enter your full name'; end if;
  if length(d) < 16 then raise exception 'please open this page in your phone''s normal browser, not a private window'; end if;
  if exists (select 1 from training_participants where session_id = s.id and phone = ph) then
    return json_build_object('ok', true, 'already', true);
  end if;
  if not training_is_tester(ph) and (select count(*) from training_participants where session_id = s.id and device_id = d) >= 2 then
    raise exception 'this phone has already been used to register two people for this training. Each participant should use their own phone';
  end if;
  if (select count(*) from training_participants where session_id = s.id) >= 500 then raise exception 'this session is full'; end if;
  insert into training_participants (session_id, full_name, phone, department, staff_no, gender, device_id)
  values (s.id, left(n, 80), ph, left(btrim(coalesce(p_department, '')), 80), left(btrim(coalesce(p_staff_no, '')), 30),
          case when p_gender in ('female', 'male', 'other') then p_gender else '' end, d);
  return json_build_object('ok', true, 'already', false);
end $$;

create or replace function public.training_my_certificate(p_slug text, p_phone text, p_device text) returns json
language plpgsql security definer set search_path = public as $$
declare s training_sessions; p training_participants; c training_certificates; e training_events; missing date[]; card json; hasq boolean;
begin
  select * into s from training_sessions where slug = p_slug;
  select * into e from training_events where id = s.event_id;
  select * into p from training_participants where session_id = s.id and phone = training_phone(p_phone);
  if p.id is null then return json_build_object('status', 'not_registered'); end if;
  if p.device_id = '' and length(coalesce(p_device, '')) >= 16 then update training_participants set device_id = p_device where id = p.id returning * into p; end if;
  if p.device_id <> coalesce(p_device, '') and training_is_tester(p.phone) and length(coalesce(p_device, '')) >= 16 then update training_participants set device_id = p_device where id = p.id returning * into p; end if;
  if p.device_id <> coalesce(p_device, '') then return json_build_object('status', 'wrong_device'); end if;
  card := json_build_object('name', p.full_name, 'title', s.title, 'client', e.client, 'starts_on', s.starts_on, 'ends_on', s.ends_on);
  select * into c from training_certificates where participant_id = p.id;
  if c.approved then return json_build_object('status', 'ready', 'code', c.code, 'card', card); end if;
  if not training_open_for(s, p) then return json_build_object('status', 'closed', 'note', training_window_text(s)); end if;
  hasq := training_quiz_count(s.programme_id) > 0 and not training_is_tester(p.phone);
  if hasq and not exists (select 1 from training_quiz_answers where participant_id = p.id and phase = 'pre') then return json_build_object('status', 'pre_quiz'); end if;
  if p.notes_done_at is null and not training_is_tester(p.phone) then return json_build_object('status', 'notes_pending', 'seconds', p.notes_seconds, 'need_seconds', s.min_read_minutes * 60, 'end_seen', p.notes_end_seen); end if;
  missing := training_missing_days(s, p);
  if cardinality(missing) > 0 then return json_build_object('status', 'attendance', 'missing', missing); end if;
  if training_today() < s.ends_on and not training_is_tester(p.phone) then return json_build_object('status', 'eval_not_open', 'opens', s.ends_on); end if;
  if hasq and not exists (select 1 from training_quiz_answers where participant_id = p.id and phase = 'post') then return json_build_object('status', 'post_quiz'); end if;
  if c.participant_id is null then return json_build_object('status', 'no_evaluation'); end if;
  if p.review_opened_at is null and e.review_url <> '' then return json_build_object('status', 'no_review', 'review_url', e.review_url); end if;
  return json_build_object('status', 'pending', 'card', card);
end $$;

grant execute on function public.training_register(text, text, text, text, text, text, text) to anon, authenticated;
