-- Phase 4: learner progress reports (for the learner and the parent) and Ask a Teacher.
-- Child protection: teachers see only the question, subject, grade and the learner's first name. Phone numbers,
-- email addresses and links are refused in questions and answers, so no private contact can be exchanged.

-- A teacher role, granted by an administrator after verification.
insert into public.permissions (key, description) values ('elimu.answer', 'Answer Sauti ya Elimu Ask a Teacher questions') on conflict do nothing;
insert into public.roles (key, name, description, is_staff, self_service, sort) values ('teacher', 'Teacher', 'Verified teacher who answers Sauti ya Elimu questions', true, false, 85) on conflict do nothing;
insert into public.role_permissions (role, permission) values ('teacher', 'elimu.answer'), ('administrator', 'elimu.answer'), ('editor', 'elimu.answer') on conflict do nothing;

-- Detailed progress for one learner: each subject, lessons done, average, and the lessons to revise.
create or replace function public.elimu_report_for(lid uuid) returns jsonb language sql stable security definer set search_path = public as $$
  with best as (select a.lesson_id, max(a.score::numeric / a.total) b, max(a.taken_at) at from public.elimu_attempts a where a.learner_id = lid group by a.lesson_id),
  subj as (
    select s.id, s.grade, s.name, s.sort, count(l.id) total, count(b.lesson_id) done, round(100 * avg(b.b)) avg, max(b.at) last
    from public.elimu_subjects s join public.elimu_lessons l on l.subject_id = s.id and l.status = 'published' left join best b on b.lesson_id = l.id
    group by s.id having count(b.lesson_id) > 0)
  select jsonb_build_object(
    'subjects', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'grade', grade, 'name', name, 'total', total, 'done', done, 'avg', avg, 'last', last) order by last desc) from subj), '[]'::jsonb),
    'revise', coalesce((select jsonb_agg(x) from (select jsonb_build_object('lesson', l.id, 'title', l.title, 'subject', s.grade || ' ' || s.name, 'pct', round(100 * b.b)) x
        from best b join public.elimu_lessons l on l.id = b.lesson_id join public.elimu_subjects s on s.id = l.subject_id where b.b < 0.6 order by b.b, b.at desc limit 8) t), '[]'::jsonb),
    'exams', coalesce((select jsonb_agg(jsonb_build_object('code', e.code, 'title', e.title, 'best', x.best, 'total', x.total)) from
        (select exam_id, max(score) best, max(total) total from public.elimu_exam_attempts where learner_id = lid group by exam_id) x join public.elimu_exams e on e.id = x.exam_id), '[]'::jsonb),
    'days_active_30', (select count(distinct taken_at::date) from public.elimu_attempts where learner_id = lid and taken_at > now() - interval '30 days'))
$$;
revoke all on function public.elimu_report_for(uuid) from public, anon, authenticated;

create or replace function public.elimu_learner_report(p_token text) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare lid uuid := public.elimu_token_learner(p_token);
begin if lid is null then return null; end if; return public.elimu_report_for(lid); end $$;
grant execute on function public.elimu_learner_report(text) to anon, authenticated;

create or replace function public.elimu_child_report(p_learner uuid) returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not exists (select 1 from public.elimu_learners where id = p_learner and guardian_id = auth.uid()) then raise exception 'not your child'; end if;
  return public.elimu_report_for(p_learner);
end $$;
grant execute on function public.elimu_child_report(uuid) to authenticated;

-- Ask a Teacher
create table public.elimu_asks (
  id bigint generated always as identity primary key,
  learner_id uuid references public.elimu_learners (id) on delete cascade,
  guardian_id uuid references auth.users (id) on delete cascade,
  subject_id int references public.elimu_subjects (id) on delete set null,
  lesson_id int references public.elimu_lessons (id) on delete set null,
  question text not null check (char_length(question) between 10 and 600),
  answer text check (char_length(answer) <= 2000),
  status text not null default 'open' check (status in ('open', 'answered', 'hidden')),
  answered_by uuid,
  answered_at timestamptz,
  created_at timestamptz not null default now(),
  check (learner_id is not null or guardian_id is not null)
);
create index on public.elimu_asks (status, created_at);
alter table public.elimu_asks enable row level security; -- no policies: only the functions below use it

create or replace function public.elimu_no_contact(t text) returns boolean language sql immutable as $$
  select not (t ~* '([0-9][\s.]*){9,}' or t ~* '[a-z0-9._%+]+@[a-z0-9.]+\.[a-z]{2,}' or t ~* '(https?://|www\.|wa\.me|t\.me|whatsapp|telegram|instagram|facebook\.com|tiktok\.com)')
$$;

create or replace function public.elimu_ask(p_token text, p_subject int, p_lesson int, p_question text) returns bigint language plpgsql security definer set search_path = public as $$
declare lid uuid; gid uuid; nid bigint; q text := trim(coalesce(p_question, ''));
begin
  if p_token is not null and p_token <> '' then lid := public.elimu_token_learner(p_token); if lid is null then raise exception 'Please log in again.'; end if;
  else gid := auth.uid(); if gid is null or not exists (select 1 from public.elimu_guardians where user_id = gid) then raise exception 'Please log in as a learner or parent to ask a question.'; end if; end if;
  if char_length(q) < 10 then raise exception 'Please write your question in a bit more detail.'; end if;
  if char_length(q) > 600 then raise exception 'Please keep your question under 600 characters.'; end if;
  if not public.elimu_no_contact(q) then raise exception 'For your safety, do not include phone numbers, email addresses or links.'; end if;
  if (select count(*) from public.elimu_asks where (learner_id = lid or guardian_id = gid) and created_at > now() - interval '1 day') >= 5 then raise exception 'You can ask up to 5 questions a day. Please try again tomorrow.'; end if;
  insert into public.elimu_asks (learner_id, guardian_id, subject_id, lesson_id, question) values (lid, gid, p_subject, p_lesson, q) returning id into nid;
  return nid;
end $$;
grant execute on function public.elimu_ask(text, int, int, text) to anon, authenticated;

create or replace function public.elimu_my_asks(p_token text) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare lid uuid; gid uuid;
begin
  if p_token is not null and p_token <> '' then lid := public.elimu_token_learner(p_token); if lid is null then return null; end if; else gid := auth.uid(); end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'subject', s.grade || ' ' || s.name, 'question', a.question, 'answer', case when a.status = 'answered' then a.answer end,
      'status', a.status, 'asked', a.created_at, 'answered', a.answered_at) order by a.created_at desc)
    from public.elimu_asks a left join public.elimu_subjects s on s.id = a.subject_id
    where (lid is not null and a.learner_id = lid) or (gid is not null and (a.guardian_id = gid or a.learner_id in (select id from public.elimu_learners where guardian_id = gid)))), '[]'::jsonb);
end $$;
grant execute on function public.elimu_my_asks(text) to anon, authenticated;

-- Teacher queue and answers
create or replace function public.elimu_teacher_queue(p_status text default 'open') returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not (public.has_permission('elimu.answer') or public.has_permission('content.manage')) then raise exception 'not allowed'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'subject', s.grade || ' ' || s.name, 'lesson', l.title, 'question', a.question, 'answer', a.answer, 'status', a.status,
      'asker', coalesce(k.first_name || ' (' || k.grade || ')', 'A parent'), 'asked', a.created_at) order by a.created_at)
    from public.elimu_asks a left join public.elimu_subjects s on s.id = a.subject_id left join public.elimu_lessons l on l.id = a.lesson_id left join public.elimu_learners k on k.id = a.learner_id
    where a.status = p_status), '[]'::jsonb);
end $$;
grant execute on function public.elimu_teacher_queue(text) to authenticated;

create or replace function public.elimu_teacher_answer(p_id bigint, p_answer text, p_hide boolean default false) returns void language plpgsql security definer set search_path = public as $$
declare t text := trim(coalesce(p_answer, ''));
begin
  if not (public.has_permission('elimu.answer') or public.has_permission('content.manage')) then raise exception 'not allowed'; end if;
  if p_hide then update public.elimu_asks set status = 'hidden', answered_by = auth.uid(), answered_at = now() where id = p_id;
    perform public.log_action('hide', 'elimu_asks', p_id::text, null, null); return; end if;
  if char_length(t) < 5 then raise exception 'Please write an answer.'; end if;
  if not public.elimu_no_contact(t) then raise exception 'Answers cannot include phone numbers, email addresses or links.'; end if;
  update public.elimu_asks set answer = left(t, 2000), status = 'answered', answered_by = auth.uid(), answered_at = now() where id = p_id;
  perform public.log_action('answer', 'elimu_asks', p_id::text, null, jsonb_build_object('answer', left(t, 2000)));
end $$;
grant execute on function public.elimu_teacher_answer(bigint, text, boolean) to authenticated;
