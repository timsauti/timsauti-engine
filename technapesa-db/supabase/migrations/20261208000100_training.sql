-- Timsauti Training: events, sessions, participants, evaluations and certificates.
-- Self contained module: every object is prefixed training_ and nothing here depends on Elimu or TECH na PESA tables,
-- apart from the shared has_permission() check, so it can be moved to its own project later (see docs/TRAINING.md).

insert into public.permissions (key, description) values ('training.manage', 'Run Timsauti Training sessions') on conflict do nothing;
insert into public.role_permissions (role, permission) values ('administrator', 'training.manage') on conflict do nothing;

create table public.training_events (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique check (slug ~ '^[a-z0-9-]{3,60}$'),
  client text not null check (length(client) between 2 and 120),
  venue text not null default '' check (length(venue) <= 160),
  review_url text not null default '' check (review_url = '' or review_url ~ '^https://'),
  created_at timestamptz not null default now()
);

create table public.training_sessions (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references public.training_events(id) on delete restrict,
  slug text not null unique check (slug ~ '^[a-z0-9-]{3,60}$'),
  title text not null check (length(title) between 3 and 160),
  summary text not null default '' check (length(summary) <= 600),
  outcomes text[] not null default '{}',
  starts_on date not null,
  ends_on date not null,
  status text not null default 'open' check (status in ('open', 'closed')),
  auto_certify boolean not null default false,
  materials jsonb not null default '[]'::jsonb,
  created_at timestamptz not null default now(),
  check (ends_on >= starts_on)
);

create table public.training_participants (
  id uuid primary key default gen_random_uuid(),
  session_id uuid not null references public.training_sessions(id) on delete restrict,
  full_name text not null check (length(full_name) between 3 and 80),
  phone text not null check (phone ~ '^254[17][0-9]{8}$'),
  department text not null default '' check (length(department) <= 80),
  staff_no text not null default '' check (length(staff_no) <= 30),
  gender text not null default '' check (gender in ('', 'female', 'male', 'other')),
  created_at timestamptz not null default now(),
  unique (session_id, phone)
);

create table public.training_evaluations (
  participant_id uuid primary key references public.training_participants(id) on delete restrict,
  ratings jsonb not null,
  learned text not null default '' check (length(learned) <= 800),
  apply_at_work text not null default '' check (length(apply_at_work) <= 800),
  improve text not null default '' check (length(improve) <= 800),
  recommend boolean,
  created_at timestamptz not null default now()
);

create table public.training_certificates (
  participant_id uuid primary key references public.training_participants(id) on delete restrict,
  code text not null unique,
  approved boolean not null default false,
  approved_at timestamptz,
  created_at timestamptz not null default now()
);

alter table public.training_events enable row level security;
alter table public.training_sessions enable row level security;
alter table public.training_participants enable row level security;
alter table public.training_evaluations enable row level security;
alter table public.training_certificates enable row level security;
-- No policies: everything goes through the functions below.

create or replace function public.training_phone(p text) returns text language sql immutable as $$
  select case
    when d ~ '^0[17][0-9]{8}$' then '254' || substr(d, 2)
    when d ~ '^[17][0-9]{8}$' then '254' || d
    else d end
  from (select regexp_replace(coalesce(p, ''), '[^0-9]', '', 'g') as d) x
$$;

create or replace function public.training_session_public(p_slug text) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('slug', s.slug, 'title', s.title, 'summary', s.summary, 'outcomes', s.outcomes,
    'starts_on', s.starts_on, 'ends_on', s.ends_on, 'status', s.status, 'materials', s.materials,
    'client', e.client, 'venue', e.venue, 'review_url', e.review_url)
  from training_sessions s join training_events e on e.id = s.event_id where s.slug = p_slug
$$;

create or replace function public.training_register(p_slug text, p_name text, p_phone text, p_department text default '', p_staff_no text default '', p_gender text default '')
returns json language plpgsql security definer set search_path = public as $$
declare s training_sessions; ph text := training_phone(p_phone); n text := btrim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g'));
begin
  select * into s from training_sessions where slug = p_slug;
  if s.id is null then raise exception 'session not found'; end if;
  if s.status <> 'open' then raise exception 'registration for this session is closed'; end if;
  if ph !~ '^254[17][0-9]{8}$' then raise exception 'enter a valid Kenyan phone number, for example 0712 345 678'; end if;
  if length(n) < 3 then raise exception 'enter your full name'; end if;
  if (select count(*) from training_participants where session_id = s.id) >= 500 then raise exception 'this session is full'; end if;
  if exists (select 1 from training_participants where session_id = s.id and phone = ph) then
    return json_build_object('ok', true, 'already', true);
  end if;
  insert into training_participants (session_id, full_name, phone, department, staff_no, gender)
  values (s.id, left(n, 80), ph, left(btrim(coalesce(p_department, '')), 80), left(btrim(coalesce(p_staff_no, '')), 30),
          case when p_gender in ('female', 'male', 'other') then p_gender else '' end);
  return json_build_object('ok', true, 'already', false);
end $$;

create or replace function public.training_evaluate(p_slug text, p_phone text, p_ratings jsonb, p_learned text, p_apply text, p_improve text, p_recommend boolean)
returns json language plpgsql security definer set search_path = public as $$
declare s training_sessions; p training_participants; k text; v int;
begin
  select * into s from training_sessions where slug = p_slug;
  if s.id is null then raise exception 'session not found'; end if;
  select * into p from training_participants where session_id = s.id and phone = training_phone(p_phone);
  if p.id is null then raise exception 'this phone number is not registered for this session. Register first'; end if;
  if jsonb_typeof(p_ratings) <> 'object' then raise exception 'ratings missing'; end if;
  foreach k in array array['content', 'facilitator', 'methods', 'time', 'venue', 'overall'] loop
    v := (p_ratings ->> k)::int;
    if v is null or v < 1 or v > 5 then raise exception 'please rate every item from 1 to 5'; end if;
  end loop;
  insert into training_evaluations (participant_id, ratings, learned, apply_at_work, improve, recommend)
  values (p.id, p_ratings, left(coalesce(p_learned, ''), 800), left(coalesce(p_apply, ''), 800), left(coalesce(p_improve, ''), 800), p_recommend)
  on conflict (participant_id) do update set ratings = excluded.ratings, learned = excluded.learned,
    apply_at_work = excluded.apply_at_work, improve = excluded.improve, recommend = excluded.recommend, created_at = now();
  insert into training_certificates (participant_id, code, approved, approved_at)
  values (p.id, upper(substr(md5(gen_random_uuid()::text), 1, 4) || '-' || substr(md5(gen_random_uuid()::text), 1, 4)), s.auto_certify, case when s.auto_certify then now() end)
  on conflict (participant_id) do nothing;
  return json_build_object('ok', true);
end $$;

create or replace function public.training_my_certificate(p_slug text, p_phone text) returns json
language plpgsql stable security definer set search_path = public as $$
declare p uuid; c training_certificates;
begin
  select tp.id into p from training_participants tp join training_sessions s on s.id = tp.session_id
  where s.slug = p_slug and tp.phone = training_phone(p_phone);
  if p is null then return json_build_object('status', 'not_registered'); end if;
  select * into c from training_certificates where participant_id = p;
  if c.participant_id is null then return json_build_object('status', 'no_evaluation'); end if;
  if not c.approved then return json_build_object('status', 'pending'); end if;
  return json_build_object('status', 'ready', 'code', c.code);
end $$;

create or replace function public.training_certificate(p_code text) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('code', c.code, 'name', p.full_name, 'title', s.title, 'client', e.client, 'venue', e.venue,
    'starts_on', s.starts_on, 'ends_on', s.ends_on)
  from training_certificates c join training_participants p on p.id = c.participant_id
  join training_sessions s on s.id = p.session_id join training_events e on e.id = s.event_id
  where c.code = upper(btrim(p_code)) and c.approved
$$;

-- Admin
create or replace function public.training_admin_sessions() returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.has_permission('training.manage') then raise exception 'not allowed'; end if;
  return coalesce((select json_agg(x order by x.starts_on desc, x.title) from (
    select s.id, s.slug, s.title, s.summary, s.outcomes, s.starts_on, s.ends_on, s.status, s.auto_certify, s.materials,
      e.id as event_id, e.slug as event_slug, e.client, e.venue, e.review_url,
      (select count(*) from training_participants p where p.session_id = s.id) as registered,
      (select count(*) from training_evaluations v join training_participants p on p.id = v.participant_id where p.session_id = s.id) as evaluated,
      (select count(*) from training_certificates c join training_participants p on p.id = c.participant_id where p.session_id = s.id and c.approved) as certified
    from training_sessions s join training_events e on e.id = s.event_id) x), '[]'::json);
end $$;

create or replace function public.training_admin_participants(p_session uuid) returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.has_permission('training.manage') then raise exception 'not allowed'; end if;
  return coalesce((select json_agg(x order by x.created_at) from (
    select p.id, p.full_name, p.phone, p.department, p.staff_no, p.gender, p.created_at,
      v.ratings, v.learned, v.apply_at_work, v.improve, v.recommend, c.code, coalesce(c.approved, false) as approved
    from training_participants p left join training_evaluations v on v.participant_id = p.id
    left join training_certificates c on c.participant_id = p.id where p.session_id = p_session) x), '[]'::json);
end $$;

create or replace function public.training_admin_approve(p_session uuid, p_participant uuid default null) returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if not public.has_permission('training.manage') then raise exception 'not allowed'; end if;
  update training_certificates c set approved = true, approved_at = now()
  from training_participants p where p.id = c.participant_id and p.session_id = p_session and not c.approved
    and (p_participant is null or p.id = p_participant);
  get diagnostics n = row_count; return n;
end $$;

create or replace function public.training_admin_save(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare ev uuid; sid uuid;
begin
  if not public.has_permission('training.manage') then raise exception 'not allowed'; end if;
  insert into training_events (slug, client, venue, review_url)
  values (p ->> 'event_slug', p ->> 'client', coalesce(p ->> 'venue', ''), coalesce(p ->> 'review_url', ''))
  on conflict (slug) do update set client = excluded.client, venue = excluded.venue, review_url = excluded.review_url
  returning id into ev;
  insert into training_sessions (event_id, slug, title, summary, outcomes, starts_on, ends_on, status, auto_certify, materials)
  values (ev, p ->> 'slug', p ->> 'title', coalesce(p ->> 'summary', ''),
    coalesce(array(select jsonb_array_elements_text(p -> 'outcomes')), '{}'),
    (p ->> 'starts_on')::date, (p ->> 'ends_on')::date, coalesce(p ->> 'status', 'open'),
    coalesce((p ->> 'auto_certify')::boolean, false), coalesce(p -> 'materials', '[]'::jsonb))
  on conflict (slug) do update set event_id = excluded.event_id, title = excluded.title, summary = excluded.summary,
    outcomes = excluded.outcomes, starts_on = excluded.starts_on, ends_on = excluded.ends_on, status = excluded.status,
    auto_certify = excluded.auto_certify, materials = excluded.materials
  returning id into sid;
  return sid;
end $$;

revoke all on function public.training_admin_sessions(), public.training_admin_participants(uuid),
  public.training_admin_approve(uuid, uuid), public.training_admin_save(jsonb) from public, anon;
grant execute on function public.training_admin_sessions(), public.training_admin_participants(uuid),
  public.training_admin_approve(uuid, uuid), public.training_admin_save(jsonb) to authenticated;
grant execute on function public.training_session_public(text), public.training_register(text, text, text, text, text, text),
  public.training_evaluate(text, text, jsonb, text, text, text, boolean), public.training_my_certificate(text, text),
  public.training_certificate(text) to anon, authenticated;

-- First event: Kebirigo Tea Factory, December 2026.
insert into public.training_events (slug, client, venue, review_url)
values ('kebirigo-2026', 'Kebirigo Tea Factory', 'Kebirigo Tea Factory', 'https://g.page/r/CR9yu7HsXzMeEBM/review');
insert into public.training_sessions (event_id, slug, title, summary, outcomes, starts_on, ends_on)
select id, 'kebirigo-mental-health', 'Mental Health and Wellbeing at Work',
  'A two day staff training on mental health, stress management and healthy coping at work and at home.',
  array['Recognise early signs of stress, anxiety and depression in yourself and others',
        'Use practical ways to manage stress at work and at home',
        'Understand how alcohol and drug use affects health, family and work',
        'Know where and how to get help, and how to support a colleague'],
  date '2026-12-10', date '2026-12-11' from public.training_events where slug = 'kebirigo-2026';
insert into public.training_sessions (event_id, slug, title, summary, outcomes, starts_on, ends_on)
select id, 'kebirigo-customer-care', 'Customer Care and Service Excellence',
  'A one day training on serving farmers, visitors and colleagues with respect, clarity and patience.',
  array['Explain who our customers are and what they expect',
        'Communicate clearly and listen actively',
        'Handle complaints and difficult customers calmly',
        'Build a team culture of excellent service'],
  date '2026-12-13', date '2026-12-13' from public.training_events where slug = 'kebirigo-2026';
