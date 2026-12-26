-- Paid editable Word teacher documents (owner, 26 Dec 2026). The PDF stays free.
--   teacher_word   KSh 50    one subject, download again for 7 days
--   teacher_pack   KSh 200   up to 5 subjects, chosen as the teacher downloads, for one year
--   teacher_school KSh 1,500 every subject for every teacher of one school, for one year (staff share the school code)
-- Prices live in elimu_prices so staff can change them; the amount always comes from the database, never the browser.
insert into public.elimu_prices (product, label, amount_kes) values
  ('teacher_word', 'Editable Word scheme and lesson plans, one subject', 50),
  ('teacher_pack', 'Teacher pack: editable Word for up to 5 subjects, one year', 200),
  ('teacher_school', 'School licence: editable Word for all subjects and teachers, one year', 1500)
on conflict (product) do nothing;

create table public.elimu_teacher_orders (
  id bigint generated always as identity primary key,
  ref text not null unique check (ref ~ '^T[WPS]-[A-Z0-9]{6}$'),
  product text not null check (product in ('teacher_word', 'teacher_pack', 'teacher_school')),
  amount_kes int not null check (amount_kes >= 0),
  school text check (char_length(school) <= 80),
  subjects text[] not null default '{}',
  status text not null default 'unpaid' check (status in ('unpaid', 'paid')),
  paystack_ref text, paid_at timestamptz, expires_at timestamptz,
  created_at timestamptz not null default now()
);
alter table public.elimu_teacher_orders enable row level security;   -- no direct access; only the functions below
create index elimu_teacher_orders_paystack on public.elimu_teacher_orders (paystack_ref);

-- start an order: the price comes from elimu_prices
create or replace function public.elimu_teacher_order(p_product text, p_subject text, p_school text) returns json
language plpgsql security definer set search_path = public as $$
declare pr elimu_prices; r text; s text := nullif(left(trim(coalesce(p_school, '')), 80), '');
begin
  select * into pr from elimu_prices where product = p_product and active;
  if pr.product is null or p_product not like 'teacher\_%' then raise exception 'not for sale'; end if;
  if p_product = 'teacher_word' and coalesce(p_subject, '') !~ '^[a-z0-9-]{3,80}$' then raise exception 'choose a subject'; end if;
  if p_product = 'teacher_school' and s is null then raise exception 'enter the school name'; end if;
  loop
    r := 'T' || case p_product when 'teacher_word' then 'W' when 'teacher_pack' then 'P' else 'S' end || '-' || upper(substr(md5(random()::text || clock_timestamp()::text), 1, 6));
    exit when not exists (select 1 from elimu_teacher_orders where ref = r);
  end loop;
  insert into elimu_teacher_orders (ref, product, amount_kes, school, subjects)
  values (r, p_product, pr.amount_kes, s, case when p_product = 'teacher_word' then array[p_subject] else '{}' end);
  return json_build_object('ref', r, 'amount', pr.amount_kes);
end $$;

-- record Paystack's verdict (service role only); checks amount and currency
create or replace function public.elimu_teacher_paid(p_ref text, p_status text, p_amount_minor bigint, p_currency text, p_paystack_ref text) returns text
language plpgsql security definer set search_path = public as $$
declare x elimu_teacher_orders;
begin
  select * into x from elimu_teacher_orders where ref = upper(trim(p_ref)) for update;
  if x.id is null then return 'missing'; end if;
  if x.status = 'paid' then return 'paid'; end if;
  if p_status = 'success' and p_currency = 'KES' and p_amount_minor >= x.amount_kes * 100 then
    update elimu_teacher_orders set status = 'paid', paid_at = now(), paystack_ref = p_paystack_ref,
      expires_at = now() + case when x.product = 'teacher_word' then interval '7 days' else interval '1 year' end where id = x.id;
    return 'paid';
  end if;
  update elimu_teacher_orders set paystack_ref = p_paystack_ref where id = x.id; return 'unpaid';
end $$;

-- may this code download this subject in Word? A pack takes a new subject until it holds 5.
create or replace function public.elimu_teacher_access(p_ref text, p_subject text) returns json
language plpgsql security definer set search_path = public as $$
declare x elimu_teacher_orders;
begin
  select * into x from elimu_teacher_orders where ref = upper(trim(coalesce(p_ref, ''))) for update;
  if x.id is null then return json_build_object('ok', false, 'why', 'Code not found.'); end if;
  if x.status <> 'paid' then return json_build_object('ok', false, 'why', 'unpaid'); end if;
  if x.expires_at < now() then return json_build_object('ok', false, 'why', 'This code has expired.'); end if;
  if x.product = 'teacher_school' then return json_build_object('ok', true, 'product', x.product, 'school', x.school, 'until', x.expires_at); end if;
  if p_subject = any(x.subjects) then return json_build_object('ok', true, 'product', x.product, 'until', x.expires_at, 'left', 5 - cardinality(x.subjects)); end if;
  if x.product = 'teacher_pack' and cardinality(x.subjects) < 5 and coalesce(p_subject, '') ~ '^[a-z0-9-]{3,80}$' then
    update elimu_teacher_orders set subjects = subjects || p_subject where id = x.id;
    return json_build_object('ok', true, 'product', x.product, 'until', x.expires_at, 'left', 4 - cardinality(x.subjects));
  end if;
  return json_build_object('ok', false, 'why', case when x.product = 'teacher_pack' then 'Your pack already holds 5 subjects.' else 'This code is for another subject.' end);
end $$;

revoke all on function public.elimu_teacher_order(text, text, text), public.elimu_teacher_paid(text, text, bigint, text, text), public.elimu_teacher_access(text, text) from public, anon, authenticated;
grant execute on function public.elimu_teacher_order(text, text, text), public.elimu_teacher_paid(text, text, bigint, text, text), public.elimu_teacher_access(text, text) to service_role;
