-- Timsauti Training website: "Book a Training" requests (owner, 10 Dec 2026: no decorative buttons, every form must work).
-- Anyone can send a request; only staff with training.manage can read and update them. Staff are notified at once.
create table public.training_bookings (
  id bigint generated always as identity primary key,
  organisation text not null check (char_length(organisation) between 2 and 120),
  contact_name text not null check (char_length(contact_name) between 2 and 80),
  phone text not null check (phone ~ '^\+254[17][0-9]{8}$'),
  email text check (email is null or email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
  topic text not null check (char_length(topic) between 2 and 120),
  preferred_date date,
  participants int check (participants is null or participants between 1 and 5000),
  message text check (message is null or char_length(message) <= 1000),
  status text not null default 'new' check (status in ('new', 'contacted', 'booked', 'closed', 'spam')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.training_bookings enable row level security;
create index training_bookings_recent on public.training_bookings (created_at desc);

create or replace function public.training_book(p_organisation text, p_name text, p_phone text, p_email text, p_topic text, p_date date, p_participants int, p_message text)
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
  if p_date is not null and p_date < (now() at time zone 'Africa/Nairobi')::date then raise exception 'The preferred date has already passed'; end if;
  if (select count(*) from training_bookings where phone = ph and created_at > now() - interval '1 day') >= 3 then
    raise exception 'We have already received your request. We will call you shortly';
  end if;
  insert into training_bookings (organisation, contact_name, phone, email, topic, preferred_date, participants, message)
  values (left(trim(p_organisation), 120), left(trim(p_name), 80), ph, nullif(lower(trim(coalesce(p_email, ''))), ''), left(trim(p_topic), 120), p_date, p_participants, nullif(left(trim(coalesce(p_message, '')), 1000), ''))
  returning id into bid;
  for u in select distinct ur.user_id from user_roles ur join role_permissions rp on rp.role = ur.role where rp.permission = 'training.manage' loop
    begin
      perform public.notify(u, 'enquiries', 'Training request: ' || left(trim(p_organisation), 60), left(trim(p_topic) || ', ' || trim(p_name) || ' ' || ph, 200), '/admin/training/?v=bookings');
    exception when others then null;   -- a failed alert never loses the request
    end;
  end loop;
  return json_build_object('ok', true, 'id', bid);
end $$;
grant execute on function public.training_book(text, text, text, text, text, date, int, text) to anon, authenticated;

create or replace function public.training_admin_bookings() returns json
language plpgsql stable security definer set search_path = public as $$
begin
  perform training_guard();
  return coalesce((select json_agg(b order by b.created_at desc) from (select * from training_bookings order by created_at desc limit 300) b), '[]'::json);
end $$;

create or replace function public.training_admin_booking_status(p_id bigint, p_status text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform training_guard();
  update training_bookings set status = p_status, updated_at = now() where id = p_id;
end $$;
grant execute on function public.training_admin_bookings() to authenticated;
grant execute on function public.training_admin_booking_status(bigint, text) to authenticated;

-- Verify box on the new home page: accept the certificate number (TT-2026-0012) as well as the verification code (AB12-CD34).
create or replace function public.training_certificate(p_code text) returns json
language sql stable security definer set search_path = public as $$
  select training_cert_json(c) from training_certificates c where (c.code = upper(btrim(p_code)) or c.number = upper(btrim(p_code))) and c.approved limit 1
$$;
