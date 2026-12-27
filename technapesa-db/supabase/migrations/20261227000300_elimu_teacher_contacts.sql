-- Teacher contact list and WhatsApp group link (owner, 27 Dec 2026).
-- Teachers choose to leave a name, phone and school to hear about new subjects and terms. Adults only, clear consent,
-- never shown publicly, never sold or shared; a teacher can ask to be removed. The WhatsApp group link is set by staff.
create table public.elimu_teacher_contacts (
  id bigint generated always as identity primary key,
  name text not null check (char_length(name) between 2 and 60),
  phone text not null unique check (phone ~ '^\+254[17][0-9]{8}$'),
  school text check (school is null or char_length(school) <= 80),
  subjects text check (subjects is null or char_length(subjects) <= 200),
  consent_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);
alter table public.elimu_teacher_contacts enable row level security;   -- no direct access

create or replace function public.elimu_teacher_join(p_name text, p_phone text, p_school text, p_subjects text, p_consent boolean) returns jsonb
language plpgsql security definer set search_path = public as $$
declare m text[]; ph text;
begin
  if not coalesce(p_consent, false) then raise exception 'Please tick the box to agree.'; end if;
  m := regexp_match(regexp_replace(coalesce(p_phone, ''), '\D', '', 'g'), '^(?:254|0)?([17][0-9]{8})$');
  if m is null then raise exception 'Enter a Kenyan phone number, for example 0712 345 678.'; end if;
  ph := '+254' || m[1];
  if char_length(trim(coalesce(p_name, ''))) < 2 then raise exception 'Enter your name.'; end if;
  insert into public.elimu_teacher_contacts (name, phone, school, subjects)
  values (left(trim(p_name), 60), ph, nullif(left(trim(coalesce(p_school, '')), 80), ''), nullif(left(trim(coalesce(p_subjects, '')), 200), ''))
  on conflict (phone) do update set name = excluded.name, school = coalesce(excluded.school, elimu_teacher_contacts.school), subjects = coalesce(excluded.subjects, elimu_teacher_contacts.subjects), consent_at = now();
  return jsonb_build_object('ok', true);
end $$;
grant execute on function public.elimu_teacher_join(text, text, text, text, boolean) to anon, authenticated;

create or replace function public.elimu_admin_teacher_contacts() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.has_permission('content.manage') then raise exception 'not allowed'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'phone', phone, 'school', school, 'subjects', subjects, 'joined', created_at) order by created_at desc), '[]'::jsonb) from public.elimu_teacher_contacts);
end $$;
create or replace function public.elimu_admin_teacher_remove(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.has_permission('content.manage') then raise exception 'not allowed'; end if;
  delete from public.elimu_teacher_contacts where id = p_id;   -- only on the teacher's own request
  perform public.log_action('elimu.teacher_contact_removed', 'elimu_teacher_contact', p_id::text, null, null);
end $$;

-- the teachers' WhatsApp group link, shown on the Teachers page when set
insert into public.site_settings (key, value, is_public) values ('elimu.teacher_whatsapp', '""', true) on conflict (key) do nothing;
create or replace function public.elimu_admin_set_teacher_whatsapp(p_link text) returns void
language plpgsql security definer set search_path = public as $$
declare v text := trim(coalesce(p_link, ''));
begin
  if not public.has_permission('content.manage') then raise exception 'not allowed'; end if;
  if v <> '' and v !~ '^https://(chat\.whatsapp\.com|whatsapp\.com/channel)/[A-Za-z0-9]+$' then raise exception 'Paste a WhatsApp group or channel invite link, for example https://chat.whatsapp.com/...'; end if;
  update public.site_settings set value = to_jsonb(v), updated_by = auth.uid(), updated_at = now() where key = 'elimu.teacher_whatsapp';
end $$;
revoke all on function public.elimu_admin_teacher_contacts(), public.elimu_admin_teacher_remove(bigint), public.elimu_admin_set_teacher_whatsapp(text) from public, anon;
grant execute on function public.elimu_admin_teacher_contacts(), public.elimu_admin_teacher_remove(bigint), public.elimu_admin_set_teacher_whatsapp(text) to authenticated;

-- count taps on the WhatsApp group button too
create or replace function public.elimu_track(p_kind text, p_ref text default '') returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_kind not in ('visit', 'lesson_open', 'quiz_done', 'pdf_download', 'print', 'offline_save', 'exam_open', 'exam_attempt', 'revise', 'notes_gate', 'teacher_open', 'teacher_pdf', 'teacher_word', 'teacher_whatsapp') then return; end if;
  perform public.elimu_bump(p_kind, case when p_kind in ('pdf_download', 'offline_save', 'lesson_open', 'exam_open', 'notes_gate', 'teacher_pdf', 'teacher_word') then left(coalesce(p_ref, ''), 80) else '' end);
end $$;
grant execute on function public.elimu_track(text, text) to anon, authenticated;
