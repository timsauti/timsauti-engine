-- Timsauti Training: correct Google review link, and the review step before the certificate.
update public.training_events set review_url = 'https://g.page/r/CR9yu7HsXzMeEBI/review' where review_url like 'https://g.page/r/CR9yu7HsXzMeEB%';
alter table public.training_participants add column review_opened_at timestamptz;

create or replace function public.training_review_opened(p_slug text, p_phone text) returns void
language plpgsql security definer set search_path = public as $$
begin
  update training_participants p set review_opened_at = coalesce(p.review_opened_at, now())
  from training_sessions s where s.id = p.session_id and s.slug = p_slug and p.phone = training_phone(p_phone);
end $$;
grant execute on function public.training_review_opened(text, text) to anon, authenticated;

create or replace function public.training_my_certificate(p_slug text, p_phone text) returns json
language plpgsql stable security definer set search_path = public as $$
declare p training_participants; c training_certificates; url text;
begin
  select tp.* into p from training_participants tp join training_sessions s on s.id = tp.session_id
  where s.slug = p_slug and tp.phone = training_phone(p_phone);
  if p.id is null then return json_build_object('status', 'not_registered'); end if;
  select * into c from training_certificates where participant_id = p.id;
  if c.participant_id is null then return json_build_object('status', 'no_evaluation'); end if;
  select e.review_url into url from training_sessions s join training_events e on e.id = s.event_id where s.slug = p_slug;
  if p.review_opened_at is null and url <> '' then return json_build_object('status', 'no_review', 'review_url', url); end if;
  if not c.approved then return json_build_object('status', 'pending'); end if;
  return json_build_object('status', 'ready', 'code', c.code);
end $$;
