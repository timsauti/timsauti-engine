-- Sauti ya Elimu usage counters: anonymous daily counts only (no names, no devices, no IP addresses),
-- plus a staff only summary for the admin dashboard.
create table public.elimu_events_daily (
  day date not null default current_date,
  kind text not null,
  ref text not null default '',
  count integer not null default 0,
  primary key (day, kind, ref)
);
alter table public.elimu_events_daily enable row level security; -- no policies: only the functions below use it

create or replace function public.elimu_bump(p_kind text, p_ref text default '') returns void
language sql security definer set search_path = public as $$
  insert into public.elimu_events_daily (day, kind, ref, count) values (current_date, p_kind, left(coalesce(p_ref, ''), 60), 1)
  on conflict (day, kind, ref) do update set count = elimu_events_daily.count + 1;
$$;
revoke all on function public.elimu_bump(text, text) from public, anon, authenticated;

create or replace function public.elimu_track(p_kind text, p_ref text default '') returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_kind not in ('visit', 'lesson_open', 'quiz_done', 'pdf_download', 'print', 'offline_save', 'exam_open', 'exam_attempt', 'revise') then return; end if;
  perform public.elimu_bump(p_kind, case when p_kind in ('pdf_download', 'offline_save', 'lesson_open', 'exam_open') then p_ref else '' end);
end $$;
grant execute on function public.elimu_track(text, text) to anon, authenticated;

create or replace function public.elimu_token_events() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then perform public.elimu_bump('learner_login');
  elsif old.expires_at > now() then perform public.elimu_bump('learner_logout'); end if;
  return null;
end $$;
create trigger elimu_token_events after insert or delete on public.elimu_learner_tokens for each row execute function public.elimu_token_events();

create or replace function public.elimu_stats() returns jsonb
language plpgsql security definer set search_path = public as $$
declare r jsonb;
begin
  if not public.has_permission('content.manage') then raise exception 'not allowed'; end if;
  select jsonb_build_object(
    'guardians', (select count(*) from public.elimu_guardians),
    'learners', (select count(*) from public.elimu_learners),
    'learners_with_pin', (select count(*) from public.elimu_learners where pin_hash is not null),
    'signed_in_now', (select count(distinct learner_id) from public.elimu_learner_tokens where expires_at > now()),
    'active_7d', (select count(distinct learner_id) from public.elimu_learner_tokens where created_at > now() - interval '7 days'),
    'attempts', (select count(*) from public.elimu_attempts),
    'kinds', (select coalesce(jsonb_object_agg(kind, jsonb_build_object('today', t, 'd7', w, 'd30', m, 'all', a)), '{}'::jsonb) from (
       select kind, sum(count) filter (where day = current_date) t, sum(count) filter (where day > current_date - 7) w,
              sum(count) filter (where day > current_date - 30) m, sum(count) a from public.elimu_events_daily group by kind) k),
    'top_pdfs', (select coalesce(jsonb_agg(x order by x.n desc), '[]'::jsonb) from (select ref, sum(count) n from public.elimu_events_daily where kind = 'pdf_download' group by ref order by n desc limit 30) x),
    'top_lessons', (select coalesce(jsonb_agg(jsonb_build_object('ref', y.ref, 'n', y.n, 'title', l.title, 'subject', s.name, 'grade', s.grade) order by y.n desc), '[]'::jsonb)
       from (select ref, sum(count) n from public.elimu_events_daily where kind = 'lesson_open' and ref ~ '^[0-9]+$' group by ref order by n desc limit 15) y
       left join public.elimu_lessons l on l.id = y.ref::bigint left join public.elimu_subjects s on s.id = l.subject_id),
    'daily', (select coalesce(jsonb_agg(jsonb_build_object('day', d, 'visits', v, 'downloads', dl, 'logins', lg) order by d), '[]'::jsonb) from (
       select day d, sum(count) filter (where kind = 'visit') v, sum(count) filter (where kind = 'pdf_download') dl, sum(count) filter (where kind = 'learner_login') lg
       from public.elimu_events_daily where day > current_date - 30 group by day) dd)
  ) into r;
  return r;
end $$;
revoke all on function public.elimu_stats() from public, anon;
grant execute on function public.elimu_stats() to authenticated;
