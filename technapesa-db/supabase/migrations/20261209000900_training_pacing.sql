-- Pacing (owner, 9 Dec 2026): notes sections open in step with the presenter's slides.

alter table public.training_programmes add column section_slides int[] not null default '{}';

update public.training_programmes set section_slides = '{5,15,24,33,37}' where slug = 'mental-health-stress-substance-abuse';

update public.training_programmes set section_slides = '{3,12,18}' where slug = 'customer-care-conflict-resolution';

create or replace function public.training_notes_for(p_slug text, p_phone text, p_device text) returns json
language plpgsql security definer set search_path = public as $$
declare m record; secs int[]; parts text[]; nbody text; opened int; total int; seen int := 0; outp text := ''; x text; paced boolean;
begin
  select * into m from training_me(p_slug, p_phone, p_device);
  if not training_open_for(m.s, m.p) then raise exception '%', training_window_text(m.s); end if;
  if not training_is_tester((m.p).phone) and training_quiz_count((m.s).programme_id) > 0 and not exists (select 1 from training_quiz_answers where participant_id = (m.p).id and phase = 'pre') then
    raise exception 'please answer the short starting quiz first. It takes two minutes';
  end if;
  -- Pacing (owner, 9 Dec 2026): a notes section opens when the presenter reaches its first slide, so nobody reads ahead of the trainer.
  select section_slides into secs from training_programmes where id = (m.s).programme_id;
  select body into nbody from training_programme_notes where programme_id = (m.s).programme_id and kind = 'full';
  paced := coalesce(cardinality(secs), 0) > 0 and not training_is_tester((m.p).phone) and training_today() <= (m.s).ends_on;
  total := coalesce(cardinality(secs), 0);
  opened := case when paced then (select count(*) from unnest(secs) v where v <= (m.s).max_slide)::int else total end;
  if paced and nbody is not null then
    parts := regexp_split_to_array(nbody, E'\n(?=# )');
    foreach x in array parts loop
      if x ~ '^# ' then seen := seen + 1; end if;
      exit when seen > opened;
      outp := outp || case when outp = '' then '' else E'\n' end || x;
    end loop;
    nbody := outp;
  end if;
  return json_build_object('name', (m.p).full_name, 'tag', right((m.p).phone, 4), 'sections_open', opened, 'sections_total', total,
    'full', nbody,
    'points', (select body from training_programme_notes where programme_id = (m.s).programme_id and kind = 'points'),
    'need_seconds', (m.s).min_read_minutes * 60, 'seconds', (m.p).notes_seconds, 'end_seen', (m.p).notes_end_seen, 'done', (m.p).notes_done_at is not null);
end $$;

create or replace function public.training_notes_progress(p_slug text, p_phone text, p_device text, p_end_seen boolean) returns json
language plpgsql security definer set search_path = public as $$
declare m record; add_s int; secs int; endseen boolean; ss int[]; allopen boolean;
begin
  select * into m from training_me(p_slug, p_phone, p_device);
  if not training_open_for(m.s, m.p) then raise exception '%', training_window_text(m.s); end if;
  select section_slides into ss from training_programmes where id = (m.s).programme_id;
  allopen := coalesce(cardinality(ss), 0) = 0 or training_is_tester((m.p).phone) or training_today() > (m.s).ends_on or (select max(v) from unnest(ss) v) <= (m.s).max_slide;
  add_s := case when (m.p).notes_last_beat is null then 0 else least(45, greatest(0, extract(epoch from now() - (m.p).notes_last_beat)::int)) end;
  update training_participants set notes_seconds = notes_seconds + add_s, notes_last_beat = now(), notes_end_seen = notes_end_seen or (coalesce(p_end_seen, false) and allopen)
  where id = (m.p).id returning notes_seconds, notes_end_seen into secs, endseen;
  if (secs >= (m.s).min_read_minutes * 60 and endseen) or training_is_tester((m.p).phone) then
    update training_participants set notes_done_at = coalesce(notes_done_at, now()) where id = (m.p).id;
  end if;
  return json_build_object('seconds', secs, 'end_seen', endseen, 'need_seconds', (m.s).min_read_minutes * 60, 'done', (secs >= (m.s).min_read_minutes * 60 and endseen) or training_is_tester((m.p).phone));
end $$;

create or replace function public.training_admin_programme_get(p_id uuid) returns json
language plpgsql stable security definer set search_path = public as $$
begin
  perform training_guard();
  return json_build_object('section_slides', (select array_to_string(section_slides, ', ') from training_programmes where id = p_id), 'full', coalesce((select body from training_programme_notes where programme_id = p_id and kind = 'full'), ''),
    'points', coalesce((select body from training_programme_notes where programme_id = p_id and kind = 'points'), ''),
    'quiz', coalesce((select json_agg(json_build_object('prompt', prompt, 'options', options, 'answer', answer) order by n) from training_quiz where programme_id = p_id), '[]'::json));
end $$;

create or replace function public.training_admin_programme_save(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare pid uuid; q jsonb; i int := 0;
begin
  perform training_guard();
  insert into training_programmes (id, slug, title, summary, outcomes, min_read_minutes)
  values (coalesce(nullif(p ->> 'id', '')::uuid, gen_random_uuid()), coalesce(nullif(p ->> 'slug', ''), trim(both '-' from regexp_replace(lower(p ->> 'title'), '[^a-z0-9]+', '-', 'g'))),
    p ->> 'title', coalesce(p ->> 'summary', ''), coalesce(array(select jsonb_array_elements_text(p -> 'outcomes')), '{}'), coalesce((p ->> 'min_read_minutes')::int, 10))
  on conflict (id) do update set title = excluded.title, summary = excluded.summary, outcomes = excluded.outcomes, min_read_minutes = excluded.min_read_minutes
  returning id into pid;
  if p ? 'section_slides' then
    update training_programmes set section_slides = coalesce((select array_agg(v::int order by v::int) from regexp_split_to_table(p ->> 'section_slides', '[^0-9]+') v where v <> ''), '{}') where id = pid;
  end if;
  if p ? 'full' then
    insert into training_programme_notes (programme_id, kind, body) values (pid, 'full', p ->> 'full'), (pid, 'points', coalesce(p ->> 'points', ''))
    on conflict (programme_id, kind) do update set body = excluded.body, updated_at = now();
  end if;
  if p ? 'quiz' then
    delete from training_quiz where programme_id = pid;
    for q in select * from jsonb_array_elements(p -> 'quiz') loop
      i := i + 1;
      insert into training_quiz (programme_id, n, prompt, options, answer)
      values (pid, i, q ->> 'prompt', array(select jsonb_array_elements_text(q -> 'options')), (q ->> 'answer')::int);
    end loop;
  end if;
  -- Sessions that have not started keep the programme's latest title and description.
  update training_sessions set title = pr.title, summary = pr.summary, outcomes = pr.outcomes, min_read_minutes = pr.min_read_minutes
  from training_programmes pr where pr.id = pid and training_sessions.programme_id = pid and training_sessions.starts_on >= training_today();
  return pid;
end $$;
