-- Sponsor a Learner. Change a Future.
-- Learner profiles are private to staff until verified, consented and published. The public only ever sees
-- safe fields through elimu_sponsor_list / elimu_sponsor_profile (no schools, addresses, phones or internal notes).
-- No payments are taken here: sponsors send an expression of interest and staff follow up.

create sequence if not exists public.elimu_profile_no;

create table public.elimu_sponsor_profiles (
  id bigint generated always as identity primary key,
  profile_no text not null unique default ('SYE-' || lpad(nextval('public.elimu_profile_no')::text, 4, '0')),
  display_name text not null check (char_length(display_name) between 2 and 40),
  photo_url text check (photo_url is null or char_length(photo_url) <= 300),
  level text not null default 'junior' check (level in ('primary', 'junior', 'senior')),
  grade text not null check (char_length(grade) <= 20),
  county text not null default 'Machakos' check (char_length(county) <= 40),
  area text check (char_length(area) <= 60),
  intro text check (char_length(intro) <= 300),
  story text check (char_length(story) <= 2000),
  dream text check (char_length(dream) <= 1000),
  needs jsonb not null default '[]'::jsonb,
  category text not null default 'partial' check (category in ('full', 'partial', 'materials', 'digital', 'exam')),
  target integer not null default 0 check (target between 0 and 2000000),
  raised integer not null default 0 check (raised >= 0),
  status text not null default 'draft' check (status in ('draft', 'review', 'published', 'suspended', 'withdrawn')),
  is_demo boolean not null default false,
  consent_guardian boolean not null default false,
  consent_photo boolean not null default false,
  assent_child boolean not null default false,
  consent_date date,
  verified boolean not null default false,
  internal_notes text check (char_length(internal_notes) <= 4000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  -- a real profile can only go public once it is verified and both consents are recorded
  constraint publish_needs_consent check (status <> 'published' or is_demo or (verified and consent_guardian and consent_date is not null))
);

create table public.elimu_support_records (
  id bigint generated always as identity primary key,
  profile_id bigint references public.elimu_sponsor_profiles (id) on delete cascade,
  kind text not null check (kind in ('contribution', 'delivered')),
  amount integer not null default 0 check (amount >= 0),
  detail text not null check (char_length(detail) between 2 and 300),
  reference text check (char_length(reference) <= 60),
  happened_on date not null default current_date,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now()
);

create table public.elimu_interest (
  id bigint generated always as identity primary key,
  kind text not null check (kind in ('sponsor', 'partner')),
  profile_id bigint references public.elimu_sponsor_profiles (id) on delete set null,
  sponsor_type text check (char_length(sponsor_type) <= 40),
  support text check (char_length(support) <= 60),
  name text not null check (char_length(name) between 2 and 80),
  organisation text check (char_length(organisation) <= 120),
  email text check (char_length(email) <= 120),
  phone text check (char_length(phone) <= 20),
  country text check (char_length(country) <= 60),
  amount integer check (amount is null or amount between 0 and 10000000),
  message text check (char_length(message) <= 1500),
  status text not null default 'new' check (status in ('new', 'contacted', 'closed')),
  created_at timestamptz not null default now(),
  constraint contact_given check (coalesce(email, '') <> '' or coalesce(phone, '') <> '')
);

alter table public.elimu_sponsor_profiles enable row level security;
alter table public.elimu_support_records enable row level security;
alter table public.elimu_interest enable row level security;
create policy "staff manage profiles" on public.elimu_sponsor_profiles for all to authenticated using (public.has_permission('content.manage')) with check (public.has_permission('content.manage'));
create policy "staff manage support records" on public.elimu_support_records for all to authenticated using (public.has_permission('content.manage')) with check (public.has_permission('content.manage'));
create policy "staff read interest" on public.elimu_interest for select to authenticated using (public.has_permission('content.manage'));
create policy "staff update interest" on public.elimu_interest for update to authenticated using (public.has_permission('content.manage')) with check (public.has_permission('content.manage'));
grant select, insert, update, delete on public.elimu_sponsor_profiles, public.elimu_support_records to authenticated;
grant select, update on public.elimu_interest to authenticated;
grant usage on sequence public.elimu_profile_no to authenticated;

-- Every change to a profile or support record is written to the audit log.
create or replace function public.elimu_sponsor_audit() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'UPDATE' and tg_table_name = 'elimu_sponsor_profiles' then new.updated_at := now(); end if;
  perform public.log_action(lower(tg_op), tg_table_name, coalesce(new.id, old.id)::text,
    case when tg_op = 'INSERT' then null else to_jsonb(old) - 'internal_notes' end,
    case when tg_op = 'DELETE' then null else to_jsonb(new) - 'internal_notes' end);
  return coalesce(new, old);
end $$;
create trigger elimu_sponsor_profiles_audit before insert or update or delete on public.elimu_sponsor_profiles for each row execute function public.elimu_sponsor_audit();
create trigger elimu_support_records_audit before insert or update or delete on public.elimu_support_records for each row execute function public.elimu_sponsor_audit();

-- Keep "raised" equal to the recorded contributions.
create or replace function public.elimu_sync_raised() returns trigger language plpgsql security definer set search_path = public as $$
declare pid bigint := coalesce(new.profile_id, old.profile_id);
begin
  if pid is not null then
    update public.elimu_sponsor_profiles set raised = (select coalesce(sum(amount), 0) from public.elimu_support_records where profile_id = pid and kind = 'contribution') where id = pid;
  end if;
  return null;
end $$;
create trigger elimu_support_records_raised after insert or update or delete on public.elimu_support_records for each row execute function public.elimu_sync_raised();

-- Public views: only published profiles; demonstration profiles only while no real profile is published.
create or replace function public.elimu_sponsor_public(p jsonb) returns jsonb language sql immutable as $$
  select jsonb_build_object('id', p->'id', 'profile_no', p->'profile_no', 'name', p->'display_name', 'photo', p->'photo_url', 'level', p->'level',
    'grade', p->'grade', 'county', p->'county', 'area', p->'area', 'intro', p->'intro', 'story', p->'story', 'dream', p->'dream', 'needs', p->'needs',
    'category', p->'category', 'target', p->'target', 'raised', least((p->>'raised')::int, (p->>'target')::int), 'demo', p->'is_demo',
    'state', case when (p->>'target')::int > 0 and (p->>'raised')::int >= (p->>'target')::int then 'funded' when (p->>'raised')::int > 0 then 'partly' else 'open' end)
$$;
create or replace function public.elimu_sponsor_list() returns jsonb language sql stable security definer set search_path = public as $$
  with real as (select exists (select 1 from public.elimu_sponsor_profiles where status = 'published' and not is_demo) as any)
  select coalesce(jsonb_agg(public.elimu_sponsor_public(to_jsonb(p)) order by (p.raised >= p.target and p.target > 0), p.id), '[]'::jsonb)
  from public.elimu_sponsor_profiles p, real where p.status = 'published' and (not p.is_demo or not real.any)
$$;
create or replace function public.elimu_sponsor_profile(p_id bigint) returns jsonb language sql stable security definer set search_path = public as $$
  select public.elimu_sponsor_public(to_jsonb(p)) || jsonb_build_object('updates', (select coalesce(jsonb_agg(jsonb_build_object('on', happened_on, 'detail', detail) order by happened_on desc), '[]'::jsonb)
    from public.elimu_support_records r where r.profile_id = p.id and r.kind = 'delivered'))
  from public.elimu_sponsor_profiles p where p.id = p_id and p.status = 'published'
$$;
grant execute on function public.elimu_sponsor_list() to anon, authenticated;
grant execute on function public.elimu_sponsor_profile(bigint) to anon, authenticated;

-- Expressions of interest (sponsors and partners). Rate limited; never more than the outstanding balance.
create or replace function public.elimu_interest_submit(p jsonb) returns text language plpgsql security definer set search_path = public as $$
declare v_profile bigint := nullif(p->>'profile_id', '')::bigint; v_amount int := nullif(p->>'amount', '')::int; v_left int;
begin
  if (select count(*) from public.elimu_interest where created_at > now() - interval '1 hour') > 60 then raise exception 'Too many requests right now. Please try again later.'; end if;
  if coalesce(trim(p->>'name'), '') = '' then raise exception 'Please enter your name.'; end if;
  if coalesce(trim(p->>'email'), '') = '' and coalesce(trim(p->>'phone'), '') = '' then raise exception 'Please give an email address or phone number so we can reach you.'; end if;
  if v_profile is not null then
    select greatest(target - raised, 0) into v_left from public.elimu_sponsor_profiles where id = v_profile and status = 'published' and not is_demo;
    if not found then raise exception 'This learner profile is not open for sponsorship.'; end if;
    if v_left = 0 then raise exception 'This learner is already fully sponsored. Thank you! Please choose another learner or the general fund.'; end if;
    if v_amount is not null and v_amount > v_left then raise exception 'The amount is more than this learner still needs (KSh %). Please lower it.', v_left; end if;
  end if;
  insert into public.elimu_interest (kind, profile_id, sponsor_type, support, name, organisation, email, phone, country, amount, message)
  values (case when p->>'kind' = 'partner' then 'partner' else 'sponsor' end, v_profile, left(p->>'sponsor_type', 40), left(p->>'support', 60), left(trim(p->>'name'), 80),
    left(p->>'organisation', 120), left(trim(p->>'email'), 120), left(trim(p->>'phone'), 20), left(p->>'country', 60), v_amount, left(p->>'message', 1500));
  return 'ok';
end $$;
grant execute on function public.elimu_interest_submit(jsonb) to anon, authenticated;

-- Photos: public bucket, images only, written by staff.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('elimu-learners', 'elimu-learners', true, 2097152, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;
create policy "elimu learner photos readable" on storage.objects for select using (bucket_id = 'elimu-learners');
create policy "elimu learner photos staff write" on storage.objects for insert to authenticated with check (bucket_id = 'elimu-learners' and public.has_permission('content.manage'));
create policy "elimu learner photos staff update" on storage.objects for update to authenticated using (bucket_id = 'elimu-learners' and public.has_permission('content.manage'));
create policy "elimu learner photos staff delete" on storage.objects for delete to authenticated using (bucket_id = 'elimu-learners' and public.has_permission('content.manage'));

-- Three clearly labelled demonstration profiles (no photos, not real children). Hidden automatically once a real profile is published.
insert into public.elimu_sponsor_profiles (display_name, level, grade, county, area, intro, story, dream, needs, category, target, raised, status, is_demo) values
('Demo learner A', 'junior', 'Grade 8', 'Machakos', 'Kangundo area', 'This is a demonstration profile that shows how a learner profile will look. It is not a real learner.',
 'Demonstration text. A real profile will describe, with dignity and with the guardian''s consent, the learner''s situation and the support needed to keep learning.',
 'Demonstration text. A real profile will share the learner''s dream in their own words, for example becoming an engineer.',
 '[{"item":"Exercise books and stationery","amount":3000},{"item":"Revision books","amount":4500}]', 'materials', 7500, 2500, 'published', true),
('Demo learner B', 'junior', 'Grade 9', 'Machakos', 'Kathiani area', 'This is a demonstration profile that shows how a learner profile will look. It is not a real learner.',
 'Demonstration text. A real profile will describe, with dignity and with the guardian''s consent, the learner''s situation and the support needed to keep learning.',
 'Demonstration text. A real profile will share the learner''s dream in their own words, for example becoming a nurse.',
 '[{"item":"Examination preparation","amount":5000},{"item":"Internet and digital learning access","amount":3000}]', 'exam', 8000, 0, 'published', true),
('Demo learner C', 'senior', 'Grade 10', 'Machakos', 'Kangundo area', 'This is a demonstration profile that shows how a learner profile will look. It is not a real learner.',
 'Demonstration text. A real profile will describe, with dignity and with the guardian''s consent, the learner''s situation and the support needed to keep learning.',
 'Demonstration text. A real profile will share the learner''s dream in their own words, for example becoming a teacher.',
 '[{"item":"Digital learning device","amount":12000}]', 'digital', 12000, 12000, 'published', true);
