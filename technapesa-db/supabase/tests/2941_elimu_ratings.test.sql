-- Lesson ratings: valid stars only, one per rater, admin board hidden from the public.
do $$
declare lid bigint; n int;
begin
  select id into lid from public.elimu_lessons order by id limit 1;
  if lid is null then raise notice 'no lessons, skipped'; return; end if;
  perform public.elimu_rate_lesson(lid, 'device-test-1', 4, 'Clear');
  perform public.elimu_rate_lesson(lid, 'device-test-1', 2, null);
  select count(*) into n from public.elimu_lesson_ratings where lesson_id = lid and rater = 'device:device-test-1' and stars = 2 and note = 'Clear';
  if n <> 1 then raise exception 'rating not updated in place'; end if;
  begin perform public.elimu_rate_lesson(lid, 'device-test-1', 6, null); raise exception 'six stars accepted'; exception when others then if sqlerrm = 'six stars accepted' then raise; end if; end;
  begin perform public.elimu_rate_lesson(lid, 'short', 3, null); raise exception 'short rater accepted'; exception when others then if sqlerrm = 'short rater accepted' then raise; end if; end;
  begin perform public.elimu_lesson_board(); raise exception 'board open to public'; exception when others then if sqlerrm = 'board open to public' then raise; end if; end;
  perform public.elimu_track('notes_gate', '/elimu/notes/x.pdf');
  if not exists (select 1 from public.elimu_events_daily where kind = 'notes_gate') then raise exception 'gate not counted'; end if;
  delete from public.elimu_lesson_ratings where rater like 'device:device-test%';
end $$;
