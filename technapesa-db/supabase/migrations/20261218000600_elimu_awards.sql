-- Sauti ya Elimu Academic Challenge Awards (owner, 18 Dec 2026).
-- Weekly and monthly competitions can carry educational prizes in configurable categories. The site proposes candidates from
-- verified entries under published rules; an administrator approves or rejects each one with a reason, publishes, and tracks
-- prize collection. Nothing is awarded or published automatically. Learners can read only published winners, through a function
-- that never returns contacts or account details. Existing challenge tables and logic are not changed.

-- a guardian can allow a child's first name to be shown when they win (default: nickname only)
alter table public.elimu_learners add column if not exists publish_name boolean not null default false;

create table public.elimu_award_categories (
  id serial primary key,
  code text not null unique check (code ~ '^[a-z_]{3,30}$'),
  name text not null check (char_length(name) between 3 and 60),
  description text check (char_length(description) <= 240),
  auto text check (auto in ('top', 'improved', 'consistent')),   -- how the site proposes candidates; null = an administrator nominates
  active boolean not null default true,
  sort int not null default 100
);
insert into public.elimu_award_categories (code, name, description, auto, sort) values
  ('overall', 'Overall Champion', 'The highest verified score under the published rules; ties go to the faster time, then the earlier submission.', 'top', 10),
  ('improved', 'Most Improved Learner', 'The biggest rise in average score compared with the previous period of the same length.', 'improved', 20),
  ('consistency', 'Consistency Award', 'The most challenges played in the period with an average score of at least 50%.', 'consistent', 30),
  ('rising_star', 'Rising Star', 'Exceptional effort and progress, nominated by the Sauti ya Elimu team.', null, 40)
on conflict (code) do nothing;

create table public.elimu_prizes (
  id serial primary key,
  name text not null check (char_length(name) between 2 and 80),
  description text check (char_length(description) <= 200),
  sponsor_listing_id bigint references public.elimu_listings(id) on delete set null,
  sponsor_name text check (char_length(sponsor_name) <= 80),
  stock int check (stock >= 0),
  active boolean not null default true,
  created_at timestamptz not null default now()
);

-- eligibility for one weekly or monthly competition (when no row exists the defaults below apply)
create table public.elimu_competition_rules (
  challenge_id int primary key references public.elimu_challenges(id) on delete cascade,
  min_played int not null default 4 check (min_played between 0 and 31),   -- daily challenges in the week, or weekly challenges in the month
  min_previous int not null default 3 check (min_previous between 1 and 31), -- entries needed in each period to compare improvement
  note text check (char_length(note) <= 400)
);

-- which categories carry a prize in a competition, and how many places
create table public.elimu_competition_awards (
  id serial primary key,
  challenge_id int not null references public.elimu_challenges(id) on delete cascade,
  category_id int not null references public.elimu_award_categories(id) on delete restrict,
  prize_id int references public.elimu_prizes(id) on delete set null,
  places int not null default 1 check (places between 1 and 10),
  unique (challenge_id, category_id)
);

create table public.elimu_award_winners (
  id bigserial primary key,
  challenge_id int not null references public.elimu_challenges(id) on delete cascade,
  category_id int not null references public.elimu_award_categories(id) on delete restrict,
  learner_id uuid not null references public.elimu_learners(id) on delete cascade,
  place int not null default 1 check (place between 1 and 10),
  prize_id int references public.elimu_prizes(id) on delete set null,
  metric jsonb not null default '{}'::jsonb,
  status text not null default 'proposed' check (status in ('proposed', 'approved', 'rejected', 'published')),
  reason text check (char_length(reason) <= 300),
  fulfilment text not null default 'none' check (fulfilment in ('none', 'pending_collection', 'collected', 'delivered')),
  fulfil_note text check (char_length(fulfil_note) <= 300),
  decided_by uuid, decided_at timestamptz, published_at timestamptz,
  created_at timestamptz not null default now(),
  unique (challenge_id, category_id, learner_id)
);
create index elimu_award_winners_pub on public.elimu_award_winners (published_at desc) where status = 'published';

alter table public.elimu_award_categories enable row level security;
alter table public.elimu_prizes enable row level security;
alter table public.elimu_competition_rules enable row level security;
alter table public.elimu_competition_awards enable row level security;
alter table public.elimu_award_winners enable row level security;
create policy "public reads active categories" on public.elimu_award_categories for select to anon, authenticated using (active);
create policy "staff manage categories" on public.elimu_award_categories for all to authenticated using (public.has_permission('content.manage')) with check (public.has_permission('content.manage'));
create policy "staff manage prizes" on public.elimu_prizes for all to authenticated using (public.has_permission('content.manage')) with check (public.has_permission('content.manage'));
create policy "staff manage rules" on public.elimu_competition_rules for all to authenticated using (public.has_permission('content.manage')) with check (public.has_permission('content.manage'));
create policy "staff manage competition awards" on public.elimu_competition_awards for all to authenticated using (public.has_permission('content.manage')) with check (public.has_permission('content.manage'));
create policy "staff read winners" on public.elimu_award_winners for select to authenticated using (public.has_permission('content.manage'));
grant select on public.elimu_award_categories to anon, authenticated;
grant insert, update, delete on public.elimu_award_categories to authenticated;
grant select, insert, update, delete on public.elimu_prizes, public.elimu_competition_rules, public.elimu_competition_awards to authenticated;
grant select on public.elimu_award_winners to authenticated;
grant usage on sequence public.elimu_award_categories_id_seq, public.elimu_prizes_id_seq, public.elimu_competition_awards_id_seq to authenticated;

create or replace function public.elimu_award_need_admin() returns void language plpgsql stable as $$
begin if not public.has_permission('content.manage') then raise exception 'not allowed'; end if; end $$;

-- a learner's verified entries of one kind, same class, inside a time window (entries flagged or excluded never count)
create or replace function public.elimu_award_stats(p_learner uuid, p_kind text, p_grade text, p_from timestamptz, p_to timestamptz)
returns table (played int, avg_pct numeric) language sql stable security definer set search_path = public as $$
  select count(*)::int, coalesce(round(avg(100.0 * e.score / e.total), 1), 0)
  from public.elimu_challenge_entries e join public.elimu_challenges c on c.id = e.challenge_id
  where e.learner_id = p_learner and c.kind = p_kind and c.grade = p_grade and not c.hidden
    and c.opens_at >= p_from and c.opens_at < p_to and e.submitted_at is not null and not e.excluded and not e.flagged;
$$;
revoke all on function public.elimu_award_stats(uuid, text, text, timestamptz, timestamptz) from public, anon, authenticated;

-- propose candidates for a closed weekly or monthly competition (administrators only; re-running never duplicates)
create or replace function public.elimu_award_candidates(p_challenge int) returns jsonb
language plpgsql security definer set search_path = public as $$
declare c public.elimu_challenges; r public.elimu_competition_rules; sub text; span interval; aw record; made int := 0;
begin
  perform public.elimu_award_need_admin();
  select * into c from public.elimu_challenges where id = p_challenge;
  if c.id is null or c.kind not in ('weekly', 'monthly') then raise exception 'Awards are for weekly and monthly competitions.'; end if;
  if public.elimu_ch_status(c) <> 'final' then raise exception 'The competition has not closed yet.'; end if;
  select * into r from public.elimu_competition_rules where challenge_id = c.id;
  if r.challenge_id is null then r.min_played := case when c.kind = 'weekly' then 4 else 2 end; r.min_previous := case when c.kind = 'weekly' then 3 else 2 end; end if;
  sub := case when c.kind = 'weekly' then 'daily' else 'weekly' end; span := c.closes_at - c.opens_at;
  create temp table if not exists elig (learner_id uuid, score int, seconds int, submitted_at timestamptz, played int, avg_pct numeric, prev_played int, prev_pct numeric) on commit drop;
  delete from elig;
  insert into elig
    select e.learner_id, e.score, e.seconds, e.submitted_at, s.played, s.avg_pct, p.played, p.avg_pct
    from public.elimu_challenge_entries e
    cross join lateral public.elimu_award_stats(e.learner_id, sub, c.grade, c.opens_at, c.closes_at) s
    cross join lateral public.elimu_award_stats(e.learner_id, sub, c.grade, c.opens_at - span, c.opens_at) p
    where e.challenge_id = c.id and e.submitted_at is not null and not e.excluded and not e.flagged and s.played >= r.min_played;
  for aw in select a.*, k.auto from public.elimu_competition_awards a join public.elimu_award_categories k on k.id = a.category_id
            where a.challenge_id = c.id and k.active and k.auto is not null loop
    insert into public.elimu_award_winners (challenge_id, category_id, learner_id, place, prize_id, metric)
    select c.id, aw.category_id, x.learner_id, x.pl, aw.prize_id, x.metric from (
      select learner_id, row_number() over (order by key1 desc, key2 desc, key3 asc, key4 asc) pl, metric from (
        select learner_id,
          case aw.auto when 'top' then score::numeric when 'improved' then avg_pct - prev_pct else played::numeric end key1,
          case aw.auto when 'top' then 0 when 'improved' then avg_pct else avg_pct end key2,
          case aw.auto when 'top' then seconds else 0 end key3, submitted_at key4,
          jsonb_build_object('score', score, 'seconds', seconds, 'played', played, 'avg_pct', avg_pct, 'prev_played', prev_played, 'prev_pct', prev_pct,
            'possible_duplicate', exists (select 1 from public.elimu_learners a join public.elimu_learners b on b.guardian_id = a.guardian_id and b.id <> a.id
              and lower(b.first_name) = lower(a.first_name) and b.grade = a.grade where a.id = elig.learner_id)) metric
        from elig
        where aw.auto = 'top' or (aw.auto = 'improved' and prev_played >= r.min_previous and played >= r.min_previous and avg_pct > prev_pct)
           or (aw.auto = 'consistent' and avg_pct >= 50)) y) x
    where x.pl <= aw.places
    on conflict (challenge_id, category_id, learner_id) do nothing;
    get diagnostics made = row_count;
  end loop;
  insert into public.elimu_challenge_audit (actor, action, challenge_id, detail) values (auth.uid(), 'award_candidates', c.id, jsonb_build_object('rules', to_jsonb(r)));
  return public.elimu_admin_awards(c.id);
end $$;

-- an administrator nominates a learner (for Rising Star or any other category)
create or replace function public.elimu_award_nominate(p_challenge int, p_category int, p_learner uuid, p_note text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform public.elimu_award_need_admin();
  if not exists (select 1 from public.elimu_challenge_entries where challenge_id = p_challenge and learner_id = p_learner and submitted_at is not null and not excluded) then
    raise exception 'The learner has no counted entry in this competition.'; end if;
  insert into public.elimu_award_winners (challenge_id, category_id, learner_id, prize_id, metric, reason)
    values (p_challenge, p_category, p_learner, (select prize_id from public.elimu_competition_awards where challenge_id = p_challenge and category_id = p_category),
            jsonb_build_object('nominated', true), left(p_note, 300))
    on conflict (challenge_id, category_id, learner_id) do nothing;
  insert into public.elimu_challenge_audit (actor, action, challenge_id, detail) values (auth.uid(), 'award_nominate', p_challenge, jsonb_build_object('category', p_category, 'learner', p_learner));
end $$;

-- approve or reject a proposed winner; a rejection needs a reason
create or replace function public.elimu_award_decide(p_winner bigint, p_approve boolean, p_reason text) returns void
language plpgsql security definer set search_path = public as $$
declare w public.elimu_award_winners;
begin
  perform public.elimu_award_need_admin();
  select * into w from public.elimu_award_winners where id = p_winner for update;
  if w.id is null then raise exception 'Winner not found.'; end if;
  if w.status = 'published' then raise exception 'A published award cannot be changed here.'; end if;
  if not p_approve and coalesce(btrim(p_reason), '') = '' then raise exception 'Give a reason for the rejection.'; end if;
  update public.elimu_award_winners set status = case when p_approve then 'approved' else 'rejected' end, reason = coalesce(nullif(btrim(p_reason), ''), reason),
    decided_by = auth.uid(), decided_at = now(), fulfilment = case when p_approve then 'pending_collection' else 'none' end where id = w.id;
  insert into public.elimu_challenge_audit (actor, action, challenge_id, detail) values (auth.uid(), case when p_approve then 'award_approve' else 'award_reject' end, w.challenge_id, jsonb_build_object('winner', w.id, 'reason', p_reason));
end $$;

-- publish every approved winner of a competition
create or replace function public.elimu_award_publish(p_challenge int) returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  perform public.elimu_award_need_admin();
  update public.elimu_award_winners set status = 'published', published_at = now() where challenge_id = p_challenge and status = 'approved';
  get diagnostics n = row_count;
  insert into public.elimu_challenge_audit (actor, action, challenge_id, detail) values (auth.uid(), 'award_publish', p_challenge, jsonb_build_object('published', n));
  return n;
end $$;

-- prize collection and delivery
create or replace function public.elimu_award_fulfil(p_winner bigint, p_status text, p_note text) returns void
language plpgsql security definer set search_path = public as $$
declare w public.elimu_award_winners;
begin
  perform public.elimu_award_need_admin();
  if p_status not in ('pending_collection', 'collected', 'delivered') then raise exception 'Unknown prize status.'; end if;
  select * into w from public.elimu_award_winners where id = p_winner for update;
  if w.id is null or w.status not in ('approved', 'published') then raise exception 'Only approved winners receive prizes.'; end if;
  update public.elimu_award_winners set fulfilment = p_status, fulfil_note = left(coalesce(p_note, fulfil_note), 300) where id = w.id;
  insert into public.elimu_challenge_audit (actor, action, challenge_id, detail) values (auth.uid(), 'award_fulfil', w.challenge_id, jsonb_build_object('winner', w.id, 'status', p_status));
end $$;

-- everything the Awards tab needs for one competition (administrators only)
create or replace function public.elimu_admin_awards(p_challenge int) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare c public.elimu_challenges;
begin
  perform public.elimu_award_need_admin();
  select * into c from public.elimu_challenges where id = p_challenge;
  if c.id is null then raise exception 'Competition not found.'; end if;
  return jsonb_build_object('id', c.id, 'kind', c.kind, 'title', c.title, 'grade', c.grade, 'opens_at', c.opens_at, 'closes_at', c.closes_at, 'status', public.elimu_ch_status(c),
    'rules', coalesce((select to_jsonb(r) from public.elimu_competition_rules r where r.challenge_id = c.id), jsonb_build_object('min_played', case when c.kind = 'weekly' then 4 else 2 end, 'min_previous', case when c.kind = 'weekly' then 3 else 2 end, 'default', true)),
    'awards', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'category_id', a.category_id, 'category', k.name, 'prize_id', a.prize_id, 'prize', p.name, 'places', a.places) order by k.sort), '[]'::jsonb)
               from public.elimu_competition_awards a join public.elimu_award_categories k on k.id = a.category_id left join public.elimu_prizes p on p.id = a.prize_id where a.challenge_id = c.id),
    'winners', (select coalesce(jsonb_agg(jsonb_build_object('id', w.id, 'category', k.name, 'place', w.place, 'status', w.status, 'reason', w.reason, 'fulfilment', w.fulfilment, 'fulfil_note', w.fulfil_note,
                  'prize', p.name, 'metric', w.metric, 'learner', l.first_name, 'display', l.display_name, 'learner_id', l.id, 'grade', l.grade, 'county', l.county, 'publish_name', l.publish_name, 'phone', g.phone) order by k.sort, w.place), '[]'::jsonb)
               from public.elimu_award_winners w join public.elimu_award_categories k on k.id = w.category_id join public.elimu_learners l on l.id = w.learner_id
               join public.elimu_guardians g on g.user_id = l.guardian_id left join public.elimu_prizes p on p.id = w.prize_id where w.challenge_id = c.id),
    'entries', (select coalesce(jsonb_agg(jsonb_build_object('learner_id', l.id, 'display', l.display_name, 'learner', l.first_name, 'score', e.score, 'total', e.total, 'seconds', e.seconds, 'flagged', e.flagged) order by e.score desc, e.seconds), '[]'::jsonb)
               from public.elimu_challenge_entries e join public.elimu_learners l on l.id = e.learner_id where e.challenge_id = c.id and e.submitted_at is not null and not e.excluded));
end $$;

-- the public Challenge Champions page: published winners only, never contacts or account details
create or replace function public.elimu_award_champions(p_limit int default 60) returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(x order by (x ->> 'published_at') desc), '[]'::jsonb) from (
    select jsonb_build_object('competition', c.title, 'kind', c.kind, 'grade', c.grade, 'opens_at', c.opens_at, 'closes_at', c.closes_at,
      'category', k.name, 'place', w.place, 'name', case when l.publish_name then l.first_name else l.display_name end, 'county', l.county,
      'prize', p.name, 'sponsor', coalesce(p.sponsor_name, s.name), 'score', w.metric -> 'score', 'avg_pct', w.metric -> 'avg_pct', 'published_at', w.published_at) x
    from public.elimu_award_winners w join public.elimu_challenges c on c.id = w.challenge_id join public.elimu_award_categories k on k.id = w.category_id
    join public.elimu_learners l on l.id = w.learner_id left join public.elimu_prizes p on p.id = w.prize_id left join public.elimu_listings s on s.id = p.sponsor_listing_id
    where w.status = 'published' order by w.published_at desc limit least(greatest(coalesce(p_limit, 60), 1), 200)) t;
$$;

-- a guardian decides whether their child's first name may appear if they win
create or replace function public.elimu_learner_publish_name(p_learner uuid, p_allow boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  update public.elimu_learners set publish_name = coalesce(p_allow, false) where id = p_learner and guardian_id = auth.uid();
  if not found then raise exception 'Learner not found.'; end if;
end $$;

revoke all on function public.elimu_award_need_admin(), public.elimu_award_candidates(int), public.elimu_award_nominate(int, int, uuid, text), public.elimu_award_decide(bigint, boolean, text),
  public.elimu_award_publish(int), public.elimu_award_fulfil(bigint, text, text), public.elimu_admin_awards(int), public.elimu_learner_publish_name(uuid, boolean) from public, anon;
grant execute on function public.elimu_award_need_admin(), public.elimu_award_candidates(int), public.elimu_award_nominate(int, int, uuid, text), public.elimu_award_decide(bigint, boolean, text),
  public.elimu_award_publish(int), public.elimu_award_fulfil(bigint, text, text), public.elimu_admin_awards(int), public.elimu_learner_publish_name(uuid, boolean) to authenticated;
grant execute on function public.elimu_award_champions(int) to anon, authenticated;
