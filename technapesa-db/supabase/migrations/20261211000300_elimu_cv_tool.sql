-- Sauti ya Elimu paid service, product 3: Quick CV Maker and Job Application Optimisation (owner's master brief, 11 Dec 2026).
-- Base: a professional CV, created or improved (cv_basic). Add on: a job specific CV and a cover letter for one advertised position (cv_job).
-- A saved CV can be reused for more jobs, paying only the add on. Documents are generated only after the server confirms payment.
create or replace function public.elimu_cv_start(p_profile jsonb, p_job_ad text default null, p_base_ref text default null) returns json
language plpgsql security definer set search_path = public as $$
declare v_ref text; base elimu_guidance_reports; amt int := 0; prod text; a_basic int; a_job int; prof jsonb := p_profile;
begin
  select amount_kes into a_basic from elimu_prices where product = 'cv_basic' and active;
  select amount_kes into a_job from elimu_prices where product = 'cv_job' and active;
  if nullif(trim(coalesce(p_base_ref, '')), '') is not null then
    select * into base from elimu_guidance_reports r where r.ref = upper(trim(p_base_ref)) and product in ('cv_basic', 'cv_job') and status in ('paid', 'free');
    if base.id is null then raise exception 'That saved CV was not found or is not paid for'; end if;
    prof := base.inputs -> 'profile';
  end if;
  if char_length(trim(coalesce(prof ->> 'name', ''))) < 2 then raise exception 'Please enter your full name'; end if;
  if jsonb_typeof(coalesce(prof -> 'experience', '[]')) <> 'array' or jsonb_typeof(coalesce(prof -> 'education', '[]')) <> 'array' then raise exception 'The CV details are not in the right shape'; end if;
  if length(prof::text) > 40000 then raise exception 'The CV is too long'; end if;
  if nullif(trim(coalesce(p_job_ad, '')), '') is not null then
    if a_job is null then raise exception 'Job application optimisation is not available right now'; end if;
    if char_length(trim(p_job_ad)) < 80 then raise exception 'Please paste the full job advertisement'; end if;
    prod := 'cv_job'; amt := a_job + case when base.id is null then coalesce(a_basic, 0) else 0 end;
  else
    if base.id is not null then raise exception 'Paste a job advertisement to tailor your saved CV'; end if;
    if a_basic is null then raise exception 'The CV Maker is not available right now'; end if;
    prod := 'cv_basic'; amt := a_basic;
  end if;
  v_ref := 'SYE-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8));
  insert into elimu_guidance_reports (ref, product, inputs, result, amount_kes)
  values (v_ref, prod, jsonb_build_object('profile', prof, 'job_ad', left(nullif(trim(coalesce(p_job_ad, '')), ''), 12000), 'base_ref', base.ref), '{}', amt);
  return elimu_report_get(v_ref);
end $$;
grant execute on function public.elimu_cv_start(jsonb, text, text) to anon, authenticated;

-- server only: the generation function saves the documents here (after payment)
create or replace function public.elimu_cv_save(p_ref text, p_result jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  update elimu_guidance_reports set result = p_result where ref = upper(trim(p_ref)) and product in ('cv_basic', 'cv_job') and status in ('paid', 'free');
end $$;
revoke all on function public.elimu_cv_save(text, jsonb) from public, anon, authenticated;
grant execute on function public.elimu_cv_save(text, jsonb) to service_role;

create or replace function public.elimu_report_get(p_ref text) returns json
language plpgsql stable security definer set search_path = public as $$
declare x elimu_guidance_reports; unlocked boolean;
begin
  select * into x from elimu_guidance_reports where ref = upper(trim(p_ref));
  if x.id is null then return null; end if;
  unlocked := x.status in ('paid', 'free');
  if x.product in ('cv_basic', 'cv_job') then
    return json_build_object('ref', x.ref, 'product', x.product, 'status', x.status, 'amount', x.amount_kes, 'created_at', x.created_at,
      'inputs', jsonb_build_object('profile', x.inputs -> 'profile', 'has_job', x.inputs ->> 'job_ad' is not null, 'base_ref', x.inputs -> 'base_ref'),
      'result', case when unlocked then x.result else '{}'::jsonb end);
  end if;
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

-- ---------- My Account: one sign in for all products ----------
-- A signed in user's reports and CVs are linked to their account; anyone can still reopen a report with its private reference.
alter table public.elimu_guidance_reports add column user_id uuid references auth.users (id) on delete set null;
create index elimu_guidance_reports_user on public.elimu_guidance_reports (user_id, created_at desc) where user_id is not null;
create or replace function public.elimu_guidance_owner() returns trigger language plpgsql security definer set search_path = public as $$
begin new.user_id := coalesce(new.user_id, auth.uid()); return new; end $$;
create trigger elimu_guidance_owner before insert on public.elimu_guidance_reports for each row execute function public.elimu_guidance_owner();

create or replace function public.elimu_my_reports(p_refs text[] default '{}') returns json
language sql stable security definer set search_path = public as $$
  select coalesce(json_agg(json_build_object('ref', ref, 'product', product, 'status', status, 'amount', amount_kes, 'created_at', created_at,
    'name', coalesce(result ->> 'name', inputs #>> '{profile,name}', inputs ->> 'name')) order by created_at desc), '[]')
  from (select * from elimu_guidance_reports where (auth.uid() is not null and user_id = auth.uid()) or ref = any (array(select upper(x) from unnest(coalesce(p_refs, '{}')) x limit 20))
        order by created_at desc limit 100) r
$$;
-- attach reports opened on this phone to the signed in account
create or replace function public.elimu_claim_reports(p_refs text[]) returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if auth.uid() is null then return 0; end if;
  update elimu_guidance_reports set user_id = auth.uid() where user_id is null and ref = any (array(select upper(x) from unnest(p_refs) x limit 20));
  get diagnostics n = row_count; return n;
end $$;
grant execute on function public.elimu_my_reports(text[]) to anon, authenticated;
grant execute on function public.elimu_claim_reports(text[]) to authenticated;
