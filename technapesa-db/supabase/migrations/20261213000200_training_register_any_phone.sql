-- Registration never fails over the device id (owner, 13 Dec 2026: "remove this limitation very fast").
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
  -- 13 Dec 2026: an older phone or private window that cannot keep a device id is no longer turned away
  if length(d) < 16 then d := 'srv' || md5(random()::text || clock_timestamp()::text); end if;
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
