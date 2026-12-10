-- Timsauti Training master brief, phase 1 (owner, 10 Dec 2026):
-- 1. Programme catalogue the admin edits without code, with categories, publish and unpublish.
-- 2. Certificates: completion or participation, revoke and reissue, VALID / REVOKED / NOT FOUND on verification.
-- 3. Booking requests: location, delivery format and the brief's statuses. 4. Contact number editable from the admin.

-- ---------- 1. Programme catalogue ----------
create table public.training_catalogue (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique check (slug ~ '^[a-z0-9-]{3,80}$'),
  title text not null check (char_length(title) between 3 and 120),
  category text not null check (char_length(category) between 3 and 60),
  summary text not null default '' check (char_length(summary) <= 300),
  intro text not null default '' check (char_length(intro) <= 3000),
  objectives text[] not null default '{}',
  outcomes text[] not null default '{}',
  topics text[] not null default '{}',
  audience text not null default '' check (char_length(audience) <= 500),
  duration text not null default '' check (char_length(duration) <= 120),
  approach text not null default '' check (char_length(approach) <= 1500),
  formats text[] not null default '{}' check (formats <@ array['Physical', 'Virtual', 'Customised']::text[]),
  photo text not null default '' check (photo = '' or photo ~ '^/training/img/[a-z0-9-]+\.webp$'),
  published boolean not null default true,
  sort int not null default 100,
  updated_at timestamptz not null default now()
);
alter table public.training_catalogue enable row level security;

create or replace function public.training_site() returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'phone', coalesce((select value from training_settings where key = 'contact_phone'), '0733566667'),
    'programmes', coalesce((select json_agg(json_build_object('slug', slug, 'title', title, 'category', category, 'summary', summary, 'intro', intro,
      'objectives', objectives, 'outcomes', outcomes, 'topics', topics, 'audience', audience, 'duration', duration, 'approach', approach,
      'formats', formats, 'photo', photo) order by sort, title) from training_catalogue where published), '[]'::json))
$$;
grant execute on function public.training_site() to anon, authenticated;

create or replace function public.training_admin_catalogue() returns json
language plpgsql stable security definer set search_path = public as $$
begin
  perform training_guard();
  return coalesce((select json_agg(c order by c.sort, c.title) from training_catalogue c), '[]'::json);
end $$;

create or replace function public.training_admin_catalogue_save(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare cid uuid; arr text[];
begin
  perform training_guard();
  insert into training_catalogue (id, slug, title, category, summary, intro, objectives, outcomes, topics, audience, duration, approach, formats, photo, published, sort)
  values (coalesce(nullif(p ->> 'id', '')::uuid, gen_random_uuid()), lower(trim(p ->> 'slug')), trim(p ->> 'title'), trim(p ->> 'category'),
    coalesce(trim(p ->> 'summary'), ''), coalesce(trim(p ->> 'intro'), ''),
    coalesce(array(select trim(x) from jsonb_array_elements_text(p -> 'objectives') x where trim(x) <> ''), '{}'),
    coalesce(array(select trim(x) from jsonb_array_elements_text(p -> 'outcomes') x where trim(x) <> ''), '{}'),
    coalesce(array(select trim(x) from jsonb_array_elements_text(p -> 'topics') x where trim(x) <> ''), '{}'),
    coalesce(trim(p ->> 'audience'), ''), coalesce(trim(p ->> 'duration'), ''), coalesce(trim(p ->> 'approach'), ''),
    coalesce(array(select x from jsonb_array_elements_text(p -> 'formats') x), '{}'), coalesce(p ->> 'photo', ''),
    coalesce((p ->> 'published')::boolean, true), coalesce((p ->> 'sort')::int, 100))
  on conflict (id) do update set slug = excluded.slug, title = excluded.title, category = excluded.category, summary = excluded.summary, intro = excluded.intro,
    objectives = excluded.objectives, outcomes = excluded.outcomes, topics = excluded.topics, audience = excluded.audience, duration = excluded.duration,
    approach = excluded.approach, formats = excluded.formats, photo = excluded.photo, published = excluded.published, sort = excluded.sort, updated_at = now()
  returning id into cid;
  return cid;
end $$;

create or replace function public.training_admin_catalogue_delete(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin perform training_guard(); delete from training_catalogue where id = p_id; end $$;
grant execute on function public.training_admin_catalogue(), public.training_admin_catalogue_save(jsonb), public.training_admin_catalogue_delete(uuid) to authenticated;

-- ---------- 2. Certificates ----------
alter table public.training_certificates
  add column category text not null default 'completion' check (category in ('completion', 'participation')),
  add column revoked_at timestamptz,
  add column revoked_reason text check (revoked_reason is null or char_length(revoked_reason) <= 200);

create or replace function public.training_cert_json(c training_certificates) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('code', c.code, 'number', c.number, 'issued_on', c.issued_on, 'valid', c.approved and c.revoked_at is null,
    'status', case when c.revoked_at is not null then 'REVOKED' else 'VALID' end, 'category', c.category,
    'name', p.full_name, 'title', s.title, 'client', e.client, 'venue', coalesce(nullif(e.venue, ''), e.client),
    'starts_on', s.starts_on, 'ends_on', s.ends_on, 'organisation', 'Timsauti Training (Timsauti Ltd)',
    'signatory_name', (select value from training_settings where key = 'signatory_name'),
    'signatory_title', (select value from training_settings where key = 'signatory_title'),
    'signature', case when c.revoked_at is null then (select value from training_settings where key = 'signature') end)
  from training_participants p join training_sessions s on s.id = p.session_id join training_events e on e.id = s.event_id
  where p.id = c.participant_id
$$;
revoke all on function public.training_cert_json(public.training_certificates) from public, anon, authenticated;

-- Public check: an approved certificate is VALID; a revoked one says REVOKED with only its number, name and programme.
create or replace function public.training_certificate(p_code text) returns json
language sql stable security definer set search_path = public as $$
  select case when c.revoked_at is null then training_cert_json(c)
    else json_build_object('status', 'REVOKED', 'valid', false, 'number', c.number, 'code', c.code, 'name', p.full_name, 'title', s.title,
      'starts_on', s.starts_on, 'ends_on', s.ends_on, 'organisation', 'Timsauti Training (Timsauti Ltd)') end
  from training_certificates c join training_participants p on p.id = c.participant_id join training_sessions s on s.id = p.session_id
  where (c.code = upper(btrim(p_code)) or c.number = upper(btrim(p_code))) and (c.approved or c.revoked_at is not null) limit 1
$$;

-- Approve all never brings back a revoked certificate; approving one person on purpose reissues it.
create or replace function public.training_admin_approve(p_session uuid, p_participant uuid default null) returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if not public.has_permission('training.manage') then raise exception 'not allowed'; end if;
  update training_certificates c set approved = true, approved_at = now(), revoked_at = null, revoked_reason = null
  from training_participants p where p.id = c.participant_id and p.session_id = p_session and not c.approved
    and ((p_participant is null and c.revoked_at is null) or p.id = p_participant);
  get diagnostics n = row_count; return n;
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
  elsif p_action = 'revoke' then update training_certificates set approved = false, revoked_at = now(), revoked_reason = left(nullif(trim(coalesce(p_value, '')), ''), 200) where participant_id = p_participant and approved;
  elsif p_action = 'category' then
    if p_value not in ('completion', 'participation') then raise exception 'unknown certificate type'; end if;
    update training_certificates set category = p_value where participant_id = p_participant;
  elsif p_action = 'delete' then delete from training_participants where id = p_participant;
  else raise exception 'unknown action'; end if;
end $$;

-- ---------- 3. Booking requests ----------
alter table public.training_bookings add column location text check (location is null or char_length(location) <= 120),
  add column delivery_format text check (delivery_format is null or delivery_format in ('Physical', 'Virtual', 'Customised'));
alter table public.training_bookings drop constraint training_bookings_status_check;
update public.training_bookings set status = case status when 'booked' then 'confirmed' else status end;
alter table public.training_bookings add constraint training_bookings_status_check check (status in ('new', 'contacted', 'proposal_sent', 'follow_up', 'confirmed', 'closed', 'spam'));

drop function public.training_book(text, text, text, text, text, date, int, text);
create or replace function public.training_book(p_organisation text, p_name text, p_phone text, p_email text, p_topic text, p_date date, p_participants int, p_message text,
  p_location text default null, p_format text default null)
returns json language plpgsql security definer set search_path = public as $$
declare ph text; bid bigint; u uuid;
begin
  ph := regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g');
  if ph ~ '^0[17][0-9]{8}$' then ph := '254' || substr(ph, 2); end if;
  if ph !~ '^254[17][0-9]{8}$' then raise exception 'Please enter a valid Kenyan phone number, for example 0712 345 678'; end if;
  ph := '+' || ph;
  if char_length(trim(coalesce(p_organisation, ''))) < 2 then raise exception 'Please enter your organisation name'; end if;
  if char_length(trim(coalesce(p_name, ''))) < 2 then raise exception 'Please enter the contact person'; end if;
  if char_length(trim(coalesce(p_topic, ''))) < 2 then raise exception 'Please choose a training topic'; end if;
  if nullif(trim(coalesce(p_email, '')), '') is not null and trim(p_email) !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Please check the email address'; end if;
  if p_format is not null and p_format not in ('Physical', 'Virtual', 'Customised') then raise exception 'Please choose a delivery format'; end if;
  if p_date is not null and p_date < (now() at time zone 'Africa/Nairobi')::date then raise exception 'The preferred date has already passed'; end if;
  if (select count(*) from training_bookings where phone = ph and created_at > now() - interval '1 day') >= 3 then
    raise exception 'We have already received your request. We will call you shortly';
  end if;
  insert into training_bookings (organisation, contact_name, phone, email, topic, preferred_date, participants, message, location, delivery_format)
  values (left(trim(p_organisation), 120), left(trim(p_name), 80), ph, nullif(lower(trim(coalesce(p_email, ''))), ''), left(trim(p_topic), 120), p_date, p_participants,
    nullif(left(trim(coalesce(p_message, '')), 1000), ''), nullif(left(trim(coalesce(p_location, '')), 120), ''), p_format)
  returning id into bid;
  for u in select distinct ur.user_id from user_roles ur join role_permissions rp on rp.role = ur.role where rp.permission = 'training.manage' loop
    begin
      perform public.notify(u, 'enquiries', 'Training request: ' || left(trim(p_organisation), 60), left(trim(p_topic) || ', ' || trim(p_name) || ' ' || ph, 200), '/admin/training/?v=bookings');
    exception when others then null;
    end;
  end loop;
  return json_build_object('ok', true, 'id', bid);
end $$;
grant execute on function public.training_book(text, text, text, text, text, date, int, text, text, text) to anon, authenticated;

-- ---------- 4. Contact number, editable from the admin ----------
insert into public.training_settings (key, value) values ('contact_phone', '0733566667') on conflict (key) do nothing;
create or replace function public.training_admin_setting(p_key text, p_value text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.has_permission('training.manage') then raise exception 'not allowed'; end if;
  if p_key not in ('signatory_name', 'signatory_title', 'signature', 'contact_phone') then raise exception 'unknown setting'; end if;
  if p_key = 'signature' and p_value <> '' and p_value !~ '^data:image/png;base64,' then raise exception 'signature must be a PNG image'; end if;
  if p_key = 'contact_phone' and regexp_replace(p_value, '[^0-9]', '', 'g') !~ '^(0|254)[17][0-9]{8}$' then raise exception 'Please enter a valid Kenyan phone number'; end if;
  if p_key = 'contact_phone' then p_value := '0' || right(regexp_replace(p_value, '[^0-9]', '', 'g'), 9); end if;
  update training_settings set value = p_value, updated_at = now() where key = p_key;
end $$;


-- Admin participant list also shows revoked certificates and the certificate type.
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
      v.ratings, v.learned, v.apply_at_work, v.improve, v.recommend, c.code, c.number, coalesce(c.approved, false) as approved, c.revoked_at is not null as revoked, c.category
    from training_participants p left join training_evaluations v on v.participant_id = p.id
    left join training_certificates c on c.participant_id = p.id where p.session_id = p_session) x), '[]'::json);
end $$;
