-- Shorter evaluation (owner, 9 Dec 2026): three ratings, would you recommend, one optional comment, then the Google review.
create or replace function public.training_evaluate(p_slug text, p_phone text, p_device text, p_ratings jsonb, p_learned text, p_apply text, p_improve text, p_recommend boolean)
returns json language plpgsql security definer set search_path = public as $$
declare m record; k text; v int;
begin
  select * into m from training_me(p_slug, p_phone, p_device);
  if not training_open_for(m.s, m.p) then raise exception '%', training_window_text(m.s); end if;
  if (m.p).notes_done_at is null then raise exception 'please finish reading the training notes first. Open the Notes tab'; end if;
  if training_today() < (m.s).ends_on then raise exception 'the evaluation opens on the last day of the training, %', to_char((m.s).ends_on, 'FMDay FMDD FMMonth'); end if;
  if cardinality(training_missing_days(m.s, m.p)) > 0 then raise exception 'please enter the attendance code shown on the screen for each training day first'; end if;
  if training_quiz_count((m.s).programme_id) > 0 and not exists (select 1 from training_quiz_answers where participant_id = (m.p).id and phase = 'post') then
    raise exception 'please answer the closing quiz first';
  end if;
  if jsonb_typeof(p_ratings) is distinct from 'object' then raise exception 'ratings missing'; end if;
  foreach k in array array['content', 'facilitator', 'overall'] loop
    v := (p_ratings ->> k)::int;
    if v is null or v < 1 or v > 5 then raise exception 'please rate every item from 1 to 5'; end if;
  end loop;
  if p_recommend is null then raise exception 'please say if you would recommend this training'; end if;
  insert into training_evaluations (participant_id, ratings, learned, apply_at_work, improve, recommend)
  values ((m.p).id, p_ratings, left(coalesce(p_learned, ''), 800), left(coalesce(p_apply, ''), 800), left(coalesce(p_improve, ''), 800), p_recommend)
  on conflict (participant_id) do update set ratings = excluded.ratings, learned = excluded.learned,
    apply_at_work = excluded.apply_at_work, improve = excluded.improve, recommend = excluded.recommend, created_at = now();
  insert into training_certificates (participant_id, code, approved, approved_at)
  values ((m.p).id, upper(substr(md5(gen_random_uuid()::text), 1, 4) || '-' || substr(md5(gen_random_uuid()::text), 1, 4)), (m.s).auto_certify, case when (m.s).auto_certify then now() end)
  on conflict (participant_id) do nothing;
  return json_build_object('ok', true);
end $$;
