-- Teacher accounts (owner, 31 Dec 2026): downloading schemes and lesson plans needs a free teacher account, so teachers
-- are told apart from learners. A signed in adult adds a teacher profile once: name, phone, school, subjects, and the
-- TSC number if they have one (optional, so private school teachers are not shut out). Private to the teacher and staff.
create table public.elimu_teachers (
  user_id uuid primary key references auth.users (id) on delete cascade,
  name text not null check (char_length(name) between 2 and 60),
  phone text not null check (phone ~ '^\+254[17][0-9]{8}$'),
  school text not null check (char_length(school) between 2 and 80),
  subjects text check (subjects is null or char_length(subjects) <= 200),
  tsc text check (tsc is null or tsc ~ '^[0-9]{3,10}$'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.elimu_teachers enable row level security;   -- no direct access, only the functions below

-- the signed in user's own teacher profile, or null
create or replace function public.elimu_teacher_me() returns jsonb
language sql stable security definer set search_path = public as $$
  select case when auth.uid() is null then null else
    (select jsonb_build_object('name', name, 'phone', phone, 'school', school, 'subjects', subjects, 'tsc', tsc) from public.elimu_teachers where user_id = auth.uid()) end
$$;

create or replace function public.elimu_teacher_register(p_name text, p_phone text, p_school text, p_subjects text, p_tsc text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare m text[]; ph text; t text := nullif(regexp_replace(coalesce(p_tsc, ''), '\D', '', 'g'), '');
begin
  if auth.uid() is null then raise exception 'Please sign in first.'; end if;
  if char_length(trim(coalesce(p_name, ''))) < 2 then raise exception 'Enter your name.'; end if;
  if char_length(trim(coalesce(p_school, ''))) < 2 then raise exception 'Enter your school.'; end if;
  m := regexp_match(regexp_replace(coalesce(p_phone, ''), '\D', '', 'g'), '^(?:254|0)?([17][0-9]{8})$');
  if m is null then raise exception 'Enter a Kenyan phone number, for example 0712 345 678.'; end if;
  ph := '+254' || m[1];
  if t is not null and t !~ '^[0-9]{3,10}$' then raise exception 'The TSC number should be digits only. Leave it empty if you do not have one.'; end if;
  insert into public.elimu_teachers (user_id, name, phone, school, subjects, tsc)
  values (auth.uid(), left(trim(p_name), 60), ph, left(trim(p_school), 80), nullif(left(trim(coalesce(p_subjects, '')), 200), ''), t)
  on conflict (user_id) do update set name = excluded.name, phone = excluded.phone, school = excluded.school, subjects = excluded.subjects, tsc = excluded.tsc, updated_at = now();
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.elimu_teacher_me(), public.elimu_teacher_register(text, text, text, text, text) from public, anon;
grant execute on function public.elimu_teacher_me(), public.elimu_teacher_register(text, text, text, text, text) to authenticated;

-- staff: the registered teachers, newest first
create or replace function public.elimu_admin_teachers() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.has_permission('content.manage') then raise exception 'not allowed'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('name', name, 'phone', phone, 'school', school, 'subjects', subjects, 'tsc', tsc, 'joined', created_at) order by created_at desc), '[]'::jsonb) from public.elimu_teachers);
end $$;
revoke all on function public.elimu_admin_teachers() from public, anon;
grant execute on function public.elimu_admin_teachers() to authenticated;

-- count how often the sign up step is shown to a visitor who wants to download
create or replace function public.elimu_track(p_kind text, p_ref text default '') returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_kind not in ('visit', 'lesson_open', 'quiz_done', 'pdf_download', 'print', 'offline_save', 'exam_open', 'exam_attempt', 'revise', 'notes_gate', 'teacher_open', 'teacher_pdf', 'teacher_word', 'teacher_whatsapp', 'teacher_gate') then return; end if;
  perform public.elimu_bump(p_kind, case when p_kind in ('pdf_download', 'offline_save', 'lesson_open', 'exam_open', 'notes_gate', 'teacher_pdf', 'teacher_word', 'teacher_gate') then left(coalesce(p_ref, ''), 80) else '' end);
end $$;
grant execute on function public.elimu_track(text, text) to anon, authenticated;
