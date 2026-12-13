-- Sauti ya Elimu (owner, 13 Dec 2026): notes downloads need an account; lessons get a rating and a per lesson board for the admin.

-- 1. Count how many people meet the sign up gate on a notes download.
create or replace function public.elimu_track(p_kind text, p_ref text default '') returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_kind not in ('visit', 'lesson_open', 'quiz_done', 'pdf_download', 'print', 'offline_save', 'exam_open', 'exam_attempt', 'revise', 'notes_gate') then return; end if;
  perform public.elimu_bump(p_kind, case when p_kind in ('pdf_download', 'offline_save', 'lesson_open', 'exam_open', 'notes_gate') then p_ref else '' end);
end $$;
grant execute on function public.elimu_track(text, text) to anon, authenticated;

-- 2. Lesson ratings: one rating per phone (or account) per lesson, changeable.
create table if not exists public.elimu_lesson_ratings (
  lesson_id bigint not null references public.elimu_lessons(id) on delete cascade,
  rater text not null check (length(rater) between 8 and 80),
  stars smallint not null check (stars between 1 and 5),
  note text check (note is null or length(note) <= 300),
  updated_at timestamptz not null default now(),
  primary key (lesson_id, rater)
);
alter table public.elimu_lesson_ratings enable row level security; -- no policies: only the functions below use it

create or replace function public.elimu_rate_lesson(p_lesson bigint, p_rater text, p_stars int, p_note text default null) returns boolean
language plpgsql security definer set search_path = public as $$
declare who text := coalesce(auth.uid()::text, 'device:' || left(coalesce(p_rater, ''), 70));
begin
  if p_stars is null or p_stars not between 1 and 5 then raise exception 'Choose 1 to 5 stars.'; end if;
  if auth.uid() is null and length(coalesce(p_rater, '')) < 8 then raise exception 'Rating could not be saved.'; end if;
  if not exists (select 1 from public.elimu_lessons where id = p_lesson) then raise exception 'Lesson not found.'; end if;
  insert into public.elimu_lesson_ratings (lesson_id, rater, stars, note, updated_at)
  values (p_lesson, who, p_stars, nullif(left(btrim(coalesce(p_note, '')), 300), ''), now())
  on conflict (lesson_id, rater) do update set stars = excluded.stars, note = coalesce(excluded.note, elimu_lesson_ratings.note), updated_at = now();
  return true;
end $$;
revoke all on function public.elimu_rate_lesson(bigint, text, int, text) from public;
grant execute on function public.elimu_rate_lesson(bigint, text, int, text) to anon, authenticated;

-- 3. The admin's lesson board: opens, quiz use and ratings for every lesson.
create or replace function public.elimu_lesson_board() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.has_permission('content.manage') then raise exception 'not allowed'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object(
      'id', l.id, 'grade', s.grade, 'subject', s.name, 'number', l.number, 'title', l.title,
      'opens_7', coalesce(o.w, 0), 'opens_30', coalesce(o.m, 0), 'opens_all', coalesce(o.a, 0),
      'rating', r.avg, 'ratings', coalesce(r.n, 0), 'low', coalesce(r.low, 0), 'notes', coalesce(r.notes, '[]'::jsonb))
    order by s.grade, s.name, l.number), '[]'::jsonb)
  from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id
  left join (select ref::bigint id, sum(count) filter (where day > current_date - 7) w, sum(count) filter (where day > current_date - 30) m, sum(count) a
             from public.elimu_events_daily where kind = 'lesson_open' and ref ~ '^[0-9]+$' group by ref) o on o.id = l.id
  left join (select lesson_id, round(avg(stars)::numeric, 1) avg, count(*) n, count(*) filter (where stars <= 2) low,
                    (select coalesce(jsonb_agg(x.note order by x.updated_at desc), '[]'::jsonb) from (select note, updated_at from public.elimu_lesson_ratings r2
                       where r2.lesson_id = r1.lesson_id and note is not null order by updated_at desc limit 3) x) notes
             from public.elimu_lesson_ratings r1 group by lesson_id) r on r.lesson_id = l.id);
end $$;
revoke all on function public.elimu_lesson_board() from public, anon;
grant execute on function public.elimu_lesson_board() to authenticated;
