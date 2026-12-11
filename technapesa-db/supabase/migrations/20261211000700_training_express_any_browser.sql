-- Owner, 11 Dec 2026: participants who opened the link in another browser (Facebook, WhatsApp, Chrome) were told to use the same phone.
-- In one click sessions the registered phone number alone is enough to get the certificate.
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
  if p.device_id <> coalesce(p_device, '') and not s.express then return json_build_object('status', 'wrong_device'); end if;
  card := json_build_object('name', p.full_name, 'title', s.title, 'client', e.client, 'venue', coalesce(nullif(e.venue, ''), e.client), 'starts_on', s.starts_on, 'ends_on', s.ends_on);
  select * into c from training_certificates where participant_id = p.id;
  if c.approved then return json_build_object('status', 'ready', 'code', c.code, 'card', card); end if;
  -- one click mode (owner, 11 Dec 2026): skip the reading, quiz, attendance and evaluation gates for this session
  if s.express then return json_build_object('status', 'express', 'review_url', coalesce(nullif(e.review_url, ''), 'https://g.page/r/CR9yu7HsXzMeEBI/review'), 'card', card); end if;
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

create or replace function public.training_express_certificate(p_slug text, p_phone text, p_device text) returns json
language plpgsql security definer set search_path = public as $$
declare s training_sessions; p training_participants;
begin
  select * into s from training_sessions where slug = p_slug;
  if s.id is null or not s.express then raise exception 'not available for this training'; end if;
  select * into p from training_participants where session_id = s.id and phone = training_phone(p_phone);
  if p.id is null then return json_build_object('status', 'not_registered'); end if;
  update training_participants set review_opened_at = coalesce(review_opened_at, now()), notes_done_at = coalesce(notes_done_at, now()),
    device_id = case when device_id = '' and length(coalesce(p_device, '')) >= 16 then p_device else device_id end where id = p.id;
  insert into training_certificates (participant_id, code, approved, approved_at)
  values (p.id, upper(substr(md5(gen_random_uuid()::text), 1, 4) || '-' || substr(md5(gen_random_uuid()::text), 1, 4)), true, now())
  on conflict (participant_id) do update set approved = true, approved_at = coalesce(training_certificates.approved_at, now()) where training_certificates.revoked_at is null;
  return training_my_certificate(p_slug, p_phone, p_device);
end $$;
