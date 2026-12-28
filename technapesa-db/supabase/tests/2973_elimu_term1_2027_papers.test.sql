do $$ declare c int; i int; begin
  select count(*) into c from public.elimu_exams where code like '%-T127' and status = 'published';
  if c < 61 then raise exception 'expected 61 Term 1 2027 papers, found %', c; end if;
  select count(*) into i from public.elimu_exam_items it join public.elimu_exams x on x.id = it.exam_id where x.code like '%-T127';
  if i <> c * 25 then raise exception 'each Term 1 paper needs 25 items, found % for % papers', i, c; end if;
end $$;
