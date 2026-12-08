-- Timsauti Training: short links per client, and protected notes (full notes read only; key points downloadable).
update public.training_events set slug = 'kebirigo' where slug = 'kebirigo-2026';
update public.training_sessions set title = 'Mental Health, Stress Management and Substance Abuse',
  summary = 'A two day staff training on mental health, managing stress and depression, and the effects of alcohol and drug use at work and at home.'
  where slug = 'kebirigo-mental-health';

create table public.training_notes (
  session_id uuid not null references public.training_sessions(id) on delete restrict,
  kind text not null check (kind in ('full', 'points')),
  body text not null default '' check (length(body) <= 60000),
  updated_at timestamptz not null default now(),
  primary key (session_id, kind)
);
alter table public.training_notes enable row level security;

create or replace function public.training_event_public(p_slug text) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('client', e.client, 'venue', e.venue, 'sessions', coalesce((select json_agg(json_build_object(
    'slug', s.slug, 'title', s.title, 'starts_on', s.starts_on, 'ends_on', s.ends_on, 'status', s.status) order by s.starts_on, s.title)
    from training_sessions s where s.event_id = e.id), '[]'::json))
  from training_events e where e.slug = lower(btrim(p_slug))
$$;

-- Notes only for people registered for that session.
create or replace function public.training_notes_for(p_slug text, p_phone text) returns json
language plpgsql stable security definer set search_path = public as $$
declare p training_participants; sid uuid;
begin
  select id into sid from training_sessions where slug = p_slug;
  if sid is null then raise exception 'session not found'; end if;
  select * into p from training_participants where session_id = sid and phone = training_phone(p_phone);
  if p.id is null then raise exception 'this phone number is not registered for this session. Register first'; end if;
  return json_build_object('name', p.full_name, 'tag', right(p.phone, 4),
    'full', (select body from training_notes where session_id = sid and kind = 'full'),
    'points', (select body from training_notes where session_id = sid and kind = 'points'));
end $$;

create or replace function public.training_admin_notes(p_session uuid) returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.has_permission('training.manage') then raise exception 'not allowed'; end if;
  return json_build_object('full', coalesce((select body from training_notes where session_id = p_session and kind = 'full'), ''),
                           'points', coalesce((select body from training_notes where session_id = p_session and kind = 'points'), ''));
end $$;

create or replace function public.training_admin_notes_save(p_session uuid, p_full text, p_points text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.has_permission('training.manage') then raise exception 'not allowed'; end if;
  insert into training_notes (session_id, kind, body) values (p_session, 'full', coalesce(p_full, '')), (p_session, 'points', coalesce(p_points, ''))
  on conflict (session_id, kind) do update set body = excluded.body, updated_at = now();
end $$;

revoke all on function public.training_admin_notes(uuid), public.training_admin_notes_save(uuid, text, text) from public, anon;
grant execute on function public.training_admin_notes(uuid), public.training_admin_notes_save(uuid, text, text) to authenticated;
grant execute on function public.training_event_public(text), public.training_notes_for(text, text) to anon, authenticated;
