-- School leaderboard for the Daily Challenge (owner, 25 and 27 Dec 2026).
-- Schools are added by staff only (no names typed by children). A player picks a school once; every challenge answered
-- adds its correct answers to that school's weekly and monthly totals. Guests count too, once per phone per challenge,
-- and nothing personal is stored: only a random phone code. Prizes stay manual (Academic Challenge Awards).

create table public.elimu_board_schools (
  id serial primary key,
  name text not null check (char_length(name) between 3 and 80),
  place text check (place is null or char_length(place) <= 60),
  pilot boolean not null default false,
  hidden boolean not null default false,
  created_at timestamptz not null default now(),
  unique (name)
);
alter table public.elimu_board_schools enable row level security;

create table public.elimu_school_points (
  id bigserial primary key,
  challenge_id int not null references public.elimu_challenges(id) on delete cascade,
  school_id int not null references public.elimu_board_schools(id) on delete cascade,
  player text not null check (char_length(player) between 16 and 64),   -- a learner id or a random phone code, never a name
  grade text not null,
  score int not null check (score >= 0),
  total int not null check (total >= 1),
  created_at timestamptz not null default now(),
  unique (challenge_id, player)
);
alter table public.elimu_school_points enable row level security;
create index elimu_school_points_when on public.elimu_school_points (created_at, school_id);

-- the school list for the picker
create or replace function public.elimu_school_list() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'place', place, 'pilot', pilot) order by pilot desc, name), '[]'::jsonb)
  from public.elimu_board_schools where not hidden;
$$;
grant execute on function public.elimu_school_list() to anon, authenticated;

-- count a submitted challenge for a school; the score is worked out here, never taken from the phone
create or replace function public.elimu_school_record(p_id int, p_school int, p_answers int[], p_player text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare c public.elimu_challenges; n int; sc int := 0; it record; s public.elimu_board_schools;
begin
  select * into c from public.elimu_challenges where id = p_id and not hidden;
  if c.id is null or now() < c.opens_at or now() > c.closes_at + interval '2 minutes' then return jsonb_build_object('counted', false); end if;
  select * into s from public.elimu_board_schools where id = p_school and not hidden;
  if s.id is null or coalesce(p_player, '') !~ '^[A-Za-z0-9-]{16,64}$' then return jsonb_build_object('counted', false); end if;
  select count(*) into n from public.elimu_challenge_items where challenge_id = c.id;
  if p_answers is null or cardinality(p_answers) <> n then return jsonb_build_object('counted', false); end if;
  for it in select i.sort, q.answer from public.elimu_challenge_items i join public.elimu_questions q on q.id = i.question_id where i.challenge_id = c.id loop
    if p_answers[it.sort] = it.answer then sc := sc + 1; end if;
  end loop;
  insert into public.elimu_school_points (challenge_id, school_id, player, grade, score, total) values (c.id, s.id, p_player, c.grade, sc, n)
  on conflict (challenge_id, player) do nothing;
  return jsonb_build_object('counted', found, 'school', s.name, 'score', sc);
end $$;
grant execute on function public.elimu_school_record(int, int, int[], text) to anon, authenticated;

-- the table: this week or this month (Kenyan time), all classes or one class
create or replace function public.elimu_school_board(p_period text default 'week', p_grade text default null) returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(x order by x.points desc, x.players desc, x.name), '[]'::jsonb) from (
    select s.name, s.place, s.pilot, sum(p.score)::int as points, count(distinct p.player)::int as players, count(*)::int as plays,
      round(100.0 * sum(p.score) / nullif(sum(p.total), 0))::int as pct
    from public.elimu_school_points p join public.elimu_board_schools s on s.id = p.school_id and not s.hidden
    where p.created_at >= public.elimu_ke_start(case when p_period = 'month' then 'monthly' else 'weekly' end)
      and (p_grade is null or p.grade = p_grade)
    group by s.id limit 50) x;
$$;
grant execute on function public.elimu_school_board(text, text) to anon, authenticated;

-- staff: add, rename, mark as pilot or hide a school
create or replace function public.elimu_admin_school_save(p_id int, p_name text, p_place text, p_pilot boolean, p_hidden boolean) returns int
language plpgsql security definer set search_path = public as $$
declare r int;
begin
  if not public.has_permission('content.manage') then raise exception 'not allowed'; end if;
  if p_id is null then
    insert into public.elimu_board_schools (name, place, pilot, hidden) values (trim(p_name), nullif(trim(coalesce(p_place, '')), ''), coalesce(p_pilot, false), coalesce(p_hidden, false)) returning id into r;
  else
    update public.elimu_board_schools set name = trim(p_name), place = nullif(trim(coalesce(p_place, '')), ''), pilot = coalesce(p_pilot, false), hidden = coalesce(p_hidden, false) where id = p_id returning id into r;
  end if;
  return r;
end $$;
create or replace function public.elimu_admin_schools() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.has_permission('content.manage') then raise exception 'not allowed'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'place', s.place, 'pilot', s.pilot, 'hidden', s.hidden,
    'players', (select count(distinct player) from public.elimu_school_points where school_id = s.id),
    'points', (select coalesce(sum(score), 0) from public.elimu_school_points where school_id = s.id)) order by s.pilot desc, s.name), '[]'::jsonb) from public.elimu_board_schools s);
end $$;
revoke all on function public.elimu_admin_school_save(int, text, text, boolean, boolean), public.elimu_admin_schools() from public, anon;
grant execute on function public.elimu_admin_school_save(int, text, text, boolean, boolean), public.elimu_admin_schools() to authenticated;

-- the first pilot school (owner: Kyandu first)
insert into public.elimu_board_schools (name, place, pilot) values ('Kyandu Bright Academy', 'Kathiani, Machakos', true) on conflict (name) do nothing;
