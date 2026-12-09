-- Timsauti Training: details for the social media certificate, available straight after the review step.
create or replace function public.training_my_certificate(p_slug text, p_phone text) returns json
language plpgsql stable security definer set search_path = public as $$
declare p training_participants; c training_certificates; s training_sessions; e training_events; card json;
begin
  select * into s from training_sessions where slug = p_slug;
  select * into e from training_events where id = s.event_id;
  select * into p from training_participants where session_id = s.id and phone = training_phone(p_phone);
  if p.id is null then return json_build_object('status', 'not_registered'); end if;
  select * into c from training_certificates where participant_id = p.id;
  if c.participant_id is null then return json_build_object('status', 'no_evaluation'); end if;
  if p.review_opened_at is null and e.review_url <> '' then return json_build_object('status', 'no_review', 'review_url', e.review_url); end if;
  card := json_build_object('name', p.full_name, 'title', s.title, 'client', e.client, 'starts_on', s.starts_on, 'ends_on', s.ends_on);
  if not c.approved then return json_build_object('status', 'pending', 'card', card); end if;
  return json_build_object('status', 'ready', 'code', c.code, 'card', card);
end $$;
