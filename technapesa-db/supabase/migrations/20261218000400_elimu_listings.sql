-- Featured Education Partners (owner, 18 Dec 2026): paid listings for education businesses on Sauti ya Elimu.
-- Only education businesses; every listing is shown as Sponsored; no learner data is ever shared with advertisers.
create table public.elimu_listings (
  id bigint generated always as identity primary key,
  name text not null check (char_length(name) between 2 and 80),
  category text not null default 'School' check (category in ('School', 'Tuition centre', 'Bookshop', 'Uniforms', 'Stationery', 'Education services', 'Other')),
  town text check (char_length(town) <= 60),
  blurb text check (char_length(blurb) <= 200),
  phone text check (char_length(phone) <= 20),
  website text check (website is null or website ~ '^https://'),
  logo_url text check (logo_url is null or logo_url ~ '^https://'),
  plan text not null default 'listing' check (plan in ('featured', 'listing')),
  active boolean not null default true,
  starts_on date not null default current_date,
  ends_on date,
  sort int not null default 100,
  created_at timestamptz not null default now()
);
alter table public.elimu_listings enable row level security;
create policy "public reads live listings" on public.elimu_listings for select to anon, authenticated
  using (active and starts_on <= current_date and (ends_on is null or ends_on >= current_date));
create policy "staff manage listings" on public.elimu_listings for all to authenticated
  using (public.has_permission('content.manage')) with check (public.has_permission('content.manage'));
grant select on public.elimu_listings to anon, authenticated;
grant insert, update, delete on public.elimu_listings to authenticated;
