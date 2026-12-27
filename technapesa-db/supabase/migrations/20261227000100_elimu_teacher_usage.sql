-- Teacher documents usage (owner, 27 Dec 2026): count visits to the Teachers page and PDF and Word downloads per subject.
-- Counts only: nothing the teacher types (school, name) is sent or stored.
create or replace function public.elimu_track(p_kind text, p_ref text default '') returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_kind not in ('visit', 'lesson_open', 'quiz_done', 'pdf_download', 'print', 'offline_save', 'exam_open', 'exam_attempt', 'revise', 'notes_gate', 'teacher_open', 'teacher_pdf', 'teacher_word') then return; end if;
  perform public.elimu_bump(p_kind, case when p_kind in ('pdf_download', 'offline_save', 'lesson_open', 'exam_open', 'notes_gate', 'teacher_pdf', 'teacher_word') then left(coalesce(p_ref, ''), 80) else '' end);
end $$;
grant execute on function public.elimu_track(text, text) to anon, authenticated;

-- staff view: teacher downloads by subject, all time and last 7 days
create or replace function public.elimu_admin_teacher_usage() returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if not has_permission('content.manage') then raise exception 'not allowed'; end if;
  return (select coalesce(json_agg(x order by x.total desc), '[]') from (
    select ref as subject, sum(count) filter (where kind = 'teacher_pdf') as pdf, sum(count) filter (where kind = 'teacher_word') as word,
      sum(count) filter (where day > current_date - 7) as d7, sum(count) as total
    from public.elimu_events_daily where kind in ('teacher_pdf', 'teacher_word') and ref <> '' group by ref order by sum(count) desc limit 40) x);
end $$;
revoke all on function public.elimu_admin_teacher_usage() from public, anon;
grant execute on function public.elimu_admin_teacher_usage() to authenticated;
