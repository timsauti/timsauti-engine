-- Timsauti Training: official certificate system (numbering, issue date, signatory, signature kept out of public files),
-- and participant locks: 72 hour access window from day one, at most two people per phone, notes must be read
-- before the evaluation, and the evaluation opens only on the last day of the training.

create table public.training_settings (key text primary key, value text not null default '', updated_at timestamptz not null default now());
alter table public.training_settings enable row level security;
insert into public.training_settings (key, value) values ('signatory_name', 'Timothy Makasa'), ('signatory_title', 'Director, Timsauti Training'), ('signature', '')
on conflict do nothing;

alter table public.training_sessions add column min_read_minutes int not null default 10 check (min_read_minutes between 0 and 120);
alter table public.training_participants add column device_id text not null default '',
  add column notes_seconds int not null default 0, add column notes_last_beat timestamptz,
  add column notes_end_seen boolean not null default false, add column notes_done_at timestamptz;
alter table public.training_certificates add column number text unique, add column issued_on date;
create sequence public.training_cert_seq;

create or replace function public.training_cert_number() returns trigger language plpgsql as $$
begin
  if new.approved and new.number is null then
    new.issued_on := (now() at time zone 'Africa/Nairobi')::date;
    new.number := 'TT-' || to_char(new.issued_on, 'YYYY') || '-' || lpad(nextval('public.training_cert_seq')::text, 4, '0');
  end if;
  return new;
end $$;
create trigger training_cert_number before insert or update on public.training_certificates for each row execute function public.training_cert_number();
update public.training_certificates set approved = approved where approved and number is null;

-- Access window: from 00:00 Kenya time on day one, for 72 hours (or to the end of the last day, if longer).
create or replace function public.training_window_open(s public.training_sessions) returns boolean language sql stable as $$
  select now() >= (s.starts_on::timestamp at time zone 'Africa/Nairobi')
     and now() < (s.starts_on::timestamp at time zone 'Africa/Nairobi') + greatest(interval '72 hours', (s.ends_on - s.starts_on + 1) * interval '1 day')
$$;
create or replace function public.training_window_text(s public.training_sessions) returns text language sql stable as $$
  select case when now() < (s.starts_on::timestamp at time zone 'Africa/Nairobi')
    then 'this training opens on ' || to_char(s.starts_on, 'FMDay FMDD FMMonth YYYY')
    else 'the 72 hours for this training have ended. Contact Timsauti Training for help' end
$$;

create or replace function public.training_session_public(p_slug text) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('slug', s.slug, 'title', s.title, 'summary', s.summary, 'outcomes', s.outcomes,
    'starts_on', s.starts_on, 'ends_on', s.ends_on, 'status', s.status, 'materials', s.materials,
    'client', e.client, 'venue', e.venue, 'review_url', e.review_url, 'min_read_minutes', s.min_read_minutes,
    'window_open', training_window_open(s), 'window_note', training_window_text(s))
  from training_sessions s join training_events e on e.id = s.event_id where s.slug = p_slug
$$;

drop function public.training_register(text, text, text, text, text, text);
create or replace function public.training_register(p_slug text, p_name text, p_phone text, p_device text, p_department text default '', p_staff_no text default '', p_gender text default '')
returns json language plpgsql security definer set search_path = public as $$
declare s training_sessions; ph text := training_phone(p_phone); n text := btrim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g')); d text := left(coalesce(p_device, ''), 64);
begin
  select * into s from training_sessions where slug = p_slug;
  if s.id is null then raise exception 'session not found'; end if;
  if s.status <> 'open' then raise exception 'registration for this session is closed'; end if;
  if not training_window_open(s) then raise exception '%', training_window_text(s); end if;
  if ph !~ '^254[17][0-9]{8}$' then raise exception 'enter a valid Kenyan phone number, for example 0712 345 678'; end if;
  if length(n) < 3 then raise exception 'enter your full name'; end if;
  if length(d) < 16 then raise exception 'please open this page in your phone''s normal browser, not a private window'; end if;
  if exists (select 1 from training_participants where session_id = s.id and phone = ph) then
    return json_build_object('ok', true, 'already', true);
  end if;
  if (select count(*) from training_participants where session_id = s.id and device_id = d) >= 2 then
    raise exception 'this phone has already been used to register two people for this training. Each participant should use their own phone';
  end if;
  if (select count(*) from training_participants where session_id = s.id) >= 500 then raise exception 'this session is full'; end if;
  insert into training_participants (session_id, full_name, phone, department, staff_no, gender, device_id)
  values (s.id, left(n, 80), ph, left(btrim(coalesce(p_department, '')), 80), left(btrim(coalesce(p_staff_no, '')), 30),
          case when p_gender in ('female', 'male', 'other') then p_gender else '' end, d);
  return json_build_object('ok', true, 'already', false);
end $$;

-- Finds the participant for this session, phone and phone device. Raises a clear message otherwise.
create or replace function public.training_me(p_slug text, p_phone text, p_device text, out s training_sessions, out p training_participants)
language plpgsql stable security definer set search_path = public as $$
begin
  select * into s from training_sessions where slug = p_slug;
  if s.id is null then raise exception 'session not found'; end if;
  select * into p from training_participants where session_id = s.id and phone = training_phone(p_phone);
  if p.id is null then raise exception 'this phone number is not registered for this session. Register first'; end if;
  if p.device_id <> '' and p.device_id <> coalesce(p_device, '') then
    raise exception 'please continue on the same phone you used to register';
  end if;
end $$;

drop function public.training_notes_for(text, text);
create or replace function public.training_notes_for(p_slug text, p_phone text, p_device text) returns json
language plpgsql stable security definer set search_path = public as $$
declare m record;
begin
  select * into m from training_me(p_slug, p_phone, p_device);
  if not training_window_open(m.s) then raise exception '%', training_window_text(m.s); end if;
  return json_build_object('name', (m.p).full_name, 'tag', right((m.p).phone, 4),
    'full', (select body from training_notes where session_id = (m.s).id and kind = 'full'),
    'points', (select body from training_notes where session_id = (m.s).id and kind = 'points'),
    'need_seconds', (m.s).min_read_minutes * 60, 'seconds', (m.p).notes_seconds, 'end_seen', (m.p).notes_end_seen, 'done', (m.p).notes_done_at is not null);
end $$;

-- Reading time is counted from real elapsed time between calls, so it cannot be sped up.
create or replace function public.training_notes_progress(p_slug text, p_phone text, p_device text, p_end_seen boolean) returns json
language plpgsql security definer set search_path = public as $$
declare m record; add_s int; secs int; endseen boolean;
begin
  select * into m from training_me(p_slug, p_phone, p_device);
  if not training_window_open(m.s) then raise exception '%', training_window_text(m.s); end if;
  add_s := case when (m.p).notes_last_beat is null then 0 else least(45, greatest(0, extract(epoch from now() - (m.p).notes_last_beat)::int)) end;
  update training_participants set notes_seconds = notes_seconds + add_s, notes_last_beat = now(),
    notes_end_seen = notes_end_seen or coalesce(p_end_seen, false)
  where id = (m.p).id returning notes_seconds, notes_end_seen into secs, endseen;
  if secs >= (m.s).min_read_minutes * 60 and endseen then
    update training_participants set notes_done_at = coalesce(notes_done_at, now()) where id = (m.p).id;
  end if;
  return json_build_object('seconds', secs, 'end_seen', endseen, 'need_seconds', (m.s).min_read_minutes * 60,
    'done', secs >= (m.s).min_read_minutes * 60 and endseen);
end $$;

drop function public.training_evaluate(text, text, jsonb, text, text, text, boolean);
create or replace function public.training_evaluate(p_slug text, p_phone text, p_device text, p_ratings jsonb, p_learned text, p_apply text, p_improve text, p_recommend boolean)
returns json language plpgsql security definer set search_path = public as $$
declare m record; k text; v int;
begin
  select * into m from training_me(p_slug, p_phone, p_device);
  if not training_window_open(m.s) then raise exception '%', training_window_text(m.s); end if;
  if (m.p).notes_done_at is null then raise exception 'please finish reading the training notes first. Open the Notes tab'; end if;
  if (now() at time zone 'Africa/Nairobi')::date < (m.s).ends_on then
    raise exception 'the evaluation opens on the last day of the training, %', to_char((m.s).ends_on, 'FMDay FMDD FMMonth');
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

drop function public.training_review_opened(text, text);
create or replace function public.training_review_opened(p_slug text, p_phone text, p_device text) returns void
language plpgsql security definer set search_path = public as $$
declare m record;
begin
  select * into m from training_me(p_slug, p_phone, p_device);
  update training_participants set review_opened_at = coalesce(review_opened_at, now()) where id = (m.p).id;
end $$;

drop function public.training_my_certificate(text, text);
create or replace function public.training_my_certificate(p_slug text, p_phone text, p_device text) returns json
language plpgsql stable security definer set search_path = public as $$
declare s training_sessions; p training_participants; c training_certificates; e training_events; card json;
begin
  select * into s from training_sessions where slug = p_slug;
  select * into e from training_events where id = s.event_id;
  select * into p from training_participants where session_id = s.id and phone = training_phone(p_phone);
  if p.id is null then return json_build_object('status', 'not_registered'); end if;
  if p.device_id <> '' and p.device_id <> coalesce(p_device, '') then return json_build_object('status', 'wrong_device'); end if;
  select * into c from training_certificates where participant_id = p.id;
  if c.approved then
    return json_build_object('status', 'ready', 'code', c.code, 'card', json_build_object('name', p.full_name, 'title', s.title, 'client', e.client, 'starts_on', s.starts_on, 'ends_on', s.ends_on));
  end if;
  if not training_window_open(s) then return json_build_object('status', 'closed', 'note', training_window_text(s)); end if;
  if p.notes_done_at is null then return json_build_object('status', 'notes_pending', 'seconds', p.notes_seconds, 'need_seconds', s.min_read_minutes * 60, 'end_seen', p.notes_end_seen); end if;
  if (now() at time zone 'Africa/Nairobi')::date < s.ends_on then return json_build_object('status', 'eval_not_open', 'opens', s.ends_on); end if;
  if c.participant_id is null then return json_build_object('status', 'no_evaluation'); end if;
  if p.review_opened_at is null and e.review_url <> '' then return json_build_object('status', 'no_review', 'review_url', e.review_url); end if;
  card := json_build_object('name', p.full_name, 'title', s.title, 'client', e.client, 'starts_on', s.starts_on, 'ends_on', s.ends_on);
  return json_build_object('status', 'pending', 'card', card);
end $$;

-- Official certificate record, used by the certificate page and the QR verification link.
create or replace function public.training_cert_json(c training_certificates) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('code', c.code, 'number', c.number, 'issued_on', c.issued_on, 'valid', c.approved,
    'name', p.full_name, 'title', s.title, 'client', e.client, 'venue', coalesce(nullif(e.venue, ''), e.client),
    'starts_on', s.starts_on, 'ends_on', s.ends_on, 'organisation', 'Timsauti Training (Timsauti Ltd)',
    'signatory_name', (select value from training_settings where key = 'signatory_name'),
    'signatory_title', (select value from training_settings where key = 'signatory_title'),
    'signature', (select value from training_settings where key = 'signature'))
  from training_participants p join training_sessions s on s.id = p.session_id join training_events e on e.id = s.event_id
  where p.id = c.participant_id
$$;
revoke all on function public.training_cert_json(public.training_certificates) from public, anon, authenticated;

create or replace function public.training_certificate(p_code text) returns json
language sql stable security definer set search_path = public as $$
  select training_cert_json(c) from training_certificates c where c.code = upper(btrim(p_code)) and c.approved
$$;

create or replace function public.training_admin_certificates(p_session uuid) returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.has_permission('training.manage') then raise exception 'not allowed'; end if;
  return coalesce((select json_agg(training_cert_json(c) order by c.number) from training_certificates c
    join training_participants p on p.id = c.participant_id where p.session_id = p_session and c.approved), '[]'::json);
end $$;

create or replace function public.training_admin_setting(p_key text, p_value text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.has_permission('training.manage') then raise exception 'not allowed'; end if;
  if p_key not in ('signatory_name', 'signatory_title', 'signature') then raise exception 'unknown setting'; end if;
  if p_key = 'signature' and p_value <> '' and p_value !~ '^data:image/png;base64,' then raise exception 'signature must be a PNG image'; end if;
  update training_settings set value = p_value, updated_at = now() where key = p_key;
end $$;

revoke all on function public.training_admin_certificates(uuid), public.training_admin_setting(text, text) from public, anon;
grant execute on function public.training_admin_certificates(uuid), public.training_admin_setting(text, text) to authenticated;
revoke all on function public.training_me(text, text, text) from public, anon, authenticated;
grant execute on function public.training_register(text, text, text, text, text, text, text), public.training_notes_for(text, text, text),
  public.training_notes_progress(text, text, text, boolean), public.training_evaluate(text, text, text, jsonb, text, text, text, boolean),
  public.training_review_opened(text, text, text), public.training_my_certificate(text, text, text) to anon, authenticated;

-- Admin list also shows reading progress and certificate numbers.
create or replace function public.training_admin_participants(p_session uuid) returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.has_permission('training.manage') then raise exception 'not allowed'; end if;
  return coalesce((select json_agg(x order by x.created_at) from (
    select p.id, p.full_name, p.phone, p.department, p.staff_no, p.gender, p.created_at, p.notes_seconds, p.notes_done_at is not null as notes_done,
      p.review_opened_at is not null as reviewed, v.ratings, v.learned, v.apply_at_work, v.improve, v.recommend, c.code, c.number, coalesce(c.approved, false) as approved
    from training_participants p left join training_evaluations v on v.participant_id = p.id
    left join training_certificates c on c.participant_id = p.id where p.session_id = p_session) x), '[]'::json);
end $$;
