-- Sauti ya Elimu paid guidance, product 2: KCSE Course Eligibility and KUCCPS Guidance (owner's master brief, 11 Dec 2026).
-- Four different measures are kept apart and never mixed: KCSE grades and mean grade; general minimum entry levels;
-- the candidate's OFFICIAL weighted cluster points (typed in from their own KUCCPS account, never calculated here);
-- and historical programme cut offs (only from imported, approved records tied to a placement cycle).

create table public.elimu_kcse_programmes (
  id bigint generated always as identity primary key,
  code text not null, name text not null, institution text not null, county text,
  level text not null check (level in ('Degree', 'Diploma', 'Certificate', 'Artisan')),
  cluster int check (cluster between 1 and 30), field text,
  min_mean text check (min_mean is null or min_mean in ('A','A-','B+','B','B-','C+','C','C-','D+','D','D-','E')),
  subject_req jsonb not null default '[]',   -- [{"subject":"Mathematics","min":"C+"}] or [{"any":["Physics","Chemistry"],"min":"C"}]
  cutoffs jsonb not null default '{}',       -- {"2025": 38.2, "2024": 37.9} weighted cluster point cut offs by placement cycle
  cycle text not null, source text not null, obtained_on date not null, verified_on date not null,
  approved boolean not null default false, active boolean not null default true,
  unique (code, cycle)
);
alter table public.elimu_kcse_programmes enable row level security;
create index elimu_kcse_programmes_level on public.elimu_kcse_programmes (level) where approved and active;

create or replace function public.elimu_kcse_pts(g text) returns int language sql immutable as $$
  select case upper(trim(g)) when 'A' then 12 when 'A-' then 11 when 'B+' then 10 when 'B' then 9 when 'B-' then 8 when 'C+' then 7
    when 'C' then 6 when 'C-' then 5 when 'D+' then 4 when 'D' then 3 when 'D-' then 2 when 'E' then 1 end $$;

create or replace function public.elimu_kcse_analyse(p jsonb) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  sci constant text[] := array['Biology', 'Chemistry', 'Physics'];
  hum constant text[] := array['History and Government', 'Geography', 'CRE', 'IRE', 'HRE'];
  g jsonb := '{}'; k text; v text; rows jsonb := '[]'; chosen text[] := '{}'; total int := 0; s text; m text; mpts int;
  levels jsonb; cp jsonb := coalesce(p -> 'cluster_points', '{}'); progs jsonb := '[]'; strong jsonb; weak jsonb; ints text[];
  pr record; ok boolean; why text; req jsonb; best int; cut numeric; mine numeric; nprog int;
begin
  for k, v in select key, upper(trim(value #>> '{}')) from jsonb_each(coalesce(p -> 'grades', '{}')) loop
    if elimu_kcse_pts(v) is not null and char_length(k) between 2 and 60 then g := g || jsonb_build_object(k, v); end if;
  end loop;
  if not (g ? 'English' and g ? 'Kiswahili' and g ? 'Mathematics') then raise exception 'Please enter English, Kiswahili and Mathematics grades'; end if;
  if (select count(*) from jsonb_object_keys(g)) < 7 then raise exception 'Please enter at least seven subjects, as on the results slip'; end if;
  -- KNEC mean grade: English, Kiswahili, Mathematics, the best two sciences, the best humanity, and the best remaining subject
  chosen := array['English', 'Kiswahili', 'Mathematics'];
  chosen := chosen || array(select x from unnest(sci) x where g ? x order by elimu_kcse_pts(g ->> x) desc limit 2);
  chosen := chosen || array(select x from unnest(hum) x where g ? x and not x = any (chosen) order by elimu_kcse_pts(g ->> x) desc limit 1);
  while array_length(chosen, 1) < 7 loop
    s := (select x from jsonb_object_keys(g) x where not x = any (chosen) order by elimu_kcse_pts(g ->> x) desc limit 1);
    exit when s is null; chosen := chosen || s;
  end loop;
  select sum(elimu_kcse_pts(g ->> x)) into total from unnest(chosen) x;
  m := case when total >= 81 then 'A' when total >= 74 then 'A-' when total >= 67 then 'B+' when total >= 60 then 'B' when total >= 53 then 'B-' when total >= 46 then 'C+'
    when total >= 39 then 'C' when total >= 32 then 'C-' when total >= 25 then 'D+' when total >= 18 then 'D' when total >= 11 then 'D-' else 'E' end;
  mpts := elimu_kcse_pts(m);
  select jsonb_agg(jsonb_build_object('subject', key, 'grade', value #>> '{}', 'points', elimu_kcse_pts(value #>> '{}'), 'counted', key = any (chosen)) order by elimu_kcse_pts(value #>> '{}') desc) into rows from jsonb_each(g);
  select coalesce(jsonb_agg(x -> 'subject'), '[]') into strong from jsonb_array_elements(rows) x where (x ->> 'points')::int >= 9;
  select coalesce(jsonb_agg(x -> 'subject'), '[]') into weak from jsonb_array_elements(rows) x where (x ->> 'points')::int <= 4;
  ints := array(select jsonb_array_elements_text(coalesce(p -> 'interests', '[]')) limit 4);
  -- general minimum entry levels used by KUCCPS (programmes may set higher requirements)
  levels := jsonb_build_array(
    jsonb_build_object('level', 'Degree', 'minimum', 'C+', 'eligible', mpts >= 7),
    jsonb_build_object('level', 'Diploma', 'minimum', 'C-', 'eligible', mpts >= 5),
    jsonb_build_object('level', 'Certificate', 'minimum', 'D', 'eligible', mpts >= 3),
    jsonb_build_object('level', 'Artisan', 'minimum', 'E', 'eligible', true));
  -- programmes: only approved, verified records; each requirement is checked against the actual grades
  for pr in select * from elimu_kcse_programmes where approved and active and (min_mean is null or elimu_kcse_pts(min_mean) <= mpts)
      and ((level = 'Degree' and mpts >= 7) or (level = 'Diploma' and mpts >= 5) or (level = 'Certificate' and mpts >= 3) or level = 'Artisan')
      and (coalesce(p ->> 'level', '') = '' or level = p ->> 'level') loop
    ok := true; why := '';
    for req in select * from jsonb_array_elements(pr.subject_req) loop
      if req ? 'subject' then
        if not (g ? (req ->> 'subject')) or elimu_kcse_pts(g ->> (req ->> 'subject')) < elimu_kcse_pts(req ->> 'min') then ok := false; exit; end if;
      else
        best := (select max(elimu_kcse_pts(g ->> x)) from jsonb_array_elements_text(req -> 'any') x where g ? x);
        if best is null or best < elimu_kcse_pts(req ->> 'min') then ok := false; exit; end if;
      end if;
    end loop;
    continue when not ok;
    cut := (select (value #>> '{}')::numeric from jsonb_each(pr.cutoffs) order by key desc limit 1);
    mine := case when pr.cluster is not null and cp ? pr.cluster::text then (cp ->> pr.cluster::text)::numeric end;
    progs := progs || jsonb_build_object('code', pr.code, 'name', pr.name, 'institution', pr.institution, 'county', pr.county, 'level', pr.level, 'cluster', pr.cluster, 'field', pr.field,
      'requirements', pr.subject_req, 'min_mean', pr.min_mean, 'last_cutoff', cut, 'cutoff_cycle', (select key from jsonb_each(pr.cutoffs) order by key desc limit 1),
      'my_points', mine, 'compare', case when mine is null or cut is null then null when mine >= cut then 'above' else 'below' end,
      'interest', coalesce(pr.field, '') <> '' and exists (select 1 from unnest(ints) i where lower(pr.field) like '%' || lower(replace(i, '_', ' ')) || '%'),
      'cycle', pr.cycle, 'verified_on', pr.verified_on, 'source', pr.source);
  end loop;
  select coalesce(jsonb_agg(x order by (x ->> 'interest')::boolean desc, case x ->> 'compare' when 'above' then 0 when 'below' then 2 else 1 end,
    array_position(array['Degree','Diploma','Certificate','Artisan'], x ->> 'level'), x ->> 'name'), '[]') into progs from (select x from jsonb_array_elements(progs) x limit 400) z;
  nprog := jsonb_array_length(progs);
  return jsonb_build_object('name', left(trim(coalesce(p ->> 'name', '')), 80), 'year', coalesce((p ->> 'year')::int, extract(year from now())::int),
    'grades', rows, 'total_points', total, 'mean_grade', m, 'strengths', strong, 'support', weak, 'levels', levels,
    'cluster_points', cp, 'official_cluster_points', (select count(*) from jsonb_object_keys(cp)) > 0, 'programmes', progs, 'interests', to_jsonb(ints),
    'programme_records', (select count(*) from elimu_kcse_programmes where approved and active),
    'sources', jsonb_build_array('KNEC KCSE grading: A (12 points) to E (1 point); mean grade from English, Kiswahili, Mathematics, the best two sciences, the best humanity and the best remaining subject',
      'KUCCPS general minimum entry: degree C+, diploma C-, certificate D, artisan E (each programme may require more)',
      'Programme requirements and cut offs: ' || (select count(*) from elimu_kcse_programmes where approved and active) || ' approved records' || coalesce(', latest cycle ' || (select max(cycle) from elimu_kcse_programmes where approved and active), '')),
    'generated_at', now());
end $$;
revoke all on function public.elimu_kcse_analyse(jsonb) from public, anon, authenticated;

create or replace function public.elimu_kcse_start(p_inputs jsonb) returns json
language plpgsql security definer set search_path = public as $$
declare r jsonb; ref text; price int;
begin
  if char_length(trim(coalesce(p_inputs ->> 'name', ''))) < 2 then raise exception 'Please enter the candidate''s name'; end if;
  if exists (select 1 from jsonb_each_text(coalesce(p_inputs -> 'cluster_points', '{}')) where value !~ '^\d{1,2}(\.\d{1,3})?$' or value::numeric > 48) then raise exception 'Weighted cluster points are numbers up to 48'; end if;
  select amount_kes into price from elimu_prices where product = 'kcse_report' and active;
  if price is null then raise exception 'This report is not available right now'; end if;
  r := elimu_kcse_analyse(p_inputs);
  ref := 'SYE-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8));
  insert into elimu_guidance_reports (ref, product, inputs, result, amount_kes) values (ref, 'kcse_report', p_inputs, r, price);
  return elimu_report_get(ref);
end $$;
grant execute on function public.elimu_kcse_start(jsonb) to anon, authenticated;

-- previews by product: KCSE shows the mean grade, entry levels and the first three programmes; the rest is locked
create or replace function public.elimu_report_get(p_ref text) returns json
language plpgsql stable security definer set search_path = public as $$
declare x elimu_guidance_reports; unlocked boolean;
begin
  select * into x from elimu_guidance_reports where ref = upper(trim(p_ref));
  if x.id is null then return null; end if;
  unlocked := x.status in ('paid', 'free');
  return json_build_object('ref', x.ref, 'product', x.product, 'status', x.status, 'amount', x.amount_kes, 'created_at', x.created_at,
    'result', case when unlocked then x.result
      when x.product = 'kcse_report' then jsonb_build_object('name', x.result -> 'name', 'year', x.result -> 'year', 'grades', x.result -> 'grades', 'mean_grade', x.result -> 'mean_grade',
        'total_points', x.result -> 'total_points', 'levels', x.result -> 'levels', 'official_cluster_points', x.result -> 'official_cluster_points', 'programme_records', x.result -> 'programme_records',
        'programmes', coalesce((select jsonb_agg(c) from (select c from jsonb_array_elements(x.result -> 'programmes') c limit 3) t), '[]'),
        'counts', jsonb_build_object('programmes', jsonb_array_length(x.result -> 'programmes')))
      else jsonb_build_object('name', x.result -> 'name', 'year', x.result -> 'year', 'official_indicators', x.result -> 'official_indicators',
      'pathways', x.result -> 'pathways', 'recommended', x.result -> 'recommended', 'levels', x.result -> 'levels',
      'combinations', coalesce((select jsonb_agg(c) from (select c from jsonb_array_elements(x.result -> 'combinations') c limit 2) t), '[]'),
      'counts', jsonb_build_object('combinations', jsonb_array_length(x.result -> 'combinations'), 'schools', jsonb_array_length(x.result -> 'schools'),
        'careers', (select count(*) from jsonb_object_keys(x.result -> 'careers')))) end);
end $$;

-- staff import of programme records (arrives unapproved; approve after checking against the official source)
create or replace function public.elimu_admin_programmes(p_rows jsonb, p_approve boolean default false) returns int
language plpgsql security definer set search_path = public as $$
declare r jsonb; n int := 0;
begin
  if not has_permission('content.manage') then raise exception 'not allowed'; end if;
  for r in select * from jsonb_array_elements(p_rows) loop
    if coalesce(trim(r ->> 'code'), '') = '' or coalesce(trim(r ->> 'name'), '') = '' or coalesce(trim(r ->> 'institution'), '') = '' or coalesce(trim(r ->> 'source'), '') = '' or coalesce(trim(r ->> 'cycle'), '') = '' then continue; end if;
    insert into elimu_kcse_programmes (code, name, institution, county, level, cluster, field, min_mean, subject_req, cutoffs, cycle, source, obtained_on, verified_on, approved)
    values (trim(r ->> 'code'), trim(r ->> 'name'), trim(r ->> 'institution'), nullif(trim(r ->> 'county'), ''), trim(r ->> 'level'), nullif(r ->> 'cluster', '')::int, nullif(trim(r ->> 'field'), ''),
      nullif(upper(trim(r ->> 'min_mean')), ''), coalesce(r -> 'subject_req', '[]'), coalesce(r -> 'cutoffs', '{}'), trim(r ->> 'cycle'), trim(r ->> 'source'),
      coalesce((r ->> 'obtained_on')::date, current_date), coalesce((r ->> 'verified_on')::date, current_date), coalesce(p_approve, false))
    on conflict (code, cycle) do update set name = excluded.name, institution = excluded.institution, county = excluded.county, level = excluded.level, cluster = excluded.cluster,
      field = excluded.field, min_mean = excluded.min_mean, subject_req = excluded.subject_req, cutoffs = excluded.cutoffs, source = excluded.source,
      verified_on = excluded.verified_on, approved = excluded.approved;
    n := n + 1;
  end loop;
  return n;
end $$;
grant execute on function public.elimu_admin_programmes(jsonb, boolean) to authenticated;

-- owner rule (no unverified data): the KCSE report stays switched off until verified programme records are loaded and approved
update public.elimu_prices set active = false where product = 'kcse_report' and not exists (select 1 from public.elimu_kcse_programmes where approved);
