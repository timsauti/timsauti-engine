-- Education Partners reports (owner, 18 Dec 2026): count views and Call, WhatsApp and Website taps per listing, so each partner gets a monthly report.
create or replace function public.elimu_track(p_kind text, p_ref text default '') returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_kind not in ('visit', 'lesson_open', 'quiz_done', 'pdf_download', 'print', 'offline_save', 'exam_open', 'exam_attempt', 'revise', 'notes_gate',
                    'listing_view', 'listing_call', 'listing_whatsapp', 'listing_web') then return; end if;
  if p_kind like 'listing_%' and (p_ref !~ '^[0-9]{1,9}$') then return; end if;
  perform public.elimu_bump(p_kind, case when p_kind in ('pdf_download', 'offline_save', 'lesson_open', 'exam_open', 'notes_gate') or p_kind like 'listing_%' then p_ref else '' end);
end $$;
grant execute on function public.elimu_track(text, text) to anon, authenticated;

create or replace function public.elimu_admin_listing_stats(p_days int default 30) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.has_permission('content.manage') then raise exception 'not allowed'; end if;
  return (select coalesce(jsonb_object_agg(ref, k), '{}'::jsonb) from (
    select ref, jsonb_object_agg(replace(kind, 'listing_', ''), n) as k from (
      select ref, kind, sum(count)::int as n from public.elimu_events_daily
      where kind like 'listing_%' and day > current_date - greatest(1, least(p_days, 400)) group by ref, kind) a group by ref) b);
end $$;
grant execute on function public.elimu_admin_listing_stats(int) to authenticated;
