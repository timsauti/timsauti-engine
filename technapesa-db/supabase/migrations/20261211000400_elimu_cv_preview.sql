-- CV Maker preview before payment (owner, 11 Dec 2026): the user builds the whole CV and sees it written, then pays to download.
-- The preview sent to the browser is partial (first duty point per job, four skills, first paragraph of the cover letter); the full
-- documents are released only after the server confirms payment. Documents are written once per order, before or after payment.
create or replace function public.elimu_cv_save(p_ref text, p_result jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  update elimu_guidance_reports set result = p_result where ref = upper(trim(p_ref)) and product in ('cv_basic', 'cv_job') and not (result ? 'cv');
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
      'preview', not unlocked,
      'result', case when unlocked then x.result
        when x.result ? 'cv' then jsonb_build_object('cv', (x.result -> 'cv') || jsonb_build_object(
            'experience', coalesce((select jsonb_agg((e - 'points') || jsonb_build_object('points', jsonb_build_array(coalesce(e -> 'points' ->> 0, '')), 'hidden', greatest(jsonb_array_length(coalesce(e -> 'points', '[]')) - 1, 0))) from jsonb_array_elements(x.result #> '{cv,experience}') e), '[]'),
            'skills', coalesce((select jsonb_agg(s) from (select s from jsonb_array_elements(x.result #> '{cv,skills}') s limit 4) t), '[]'),
            'achievements', '[]'::jsonb, 'referees', '[]'::jsonb),
          'position', x.result -> 'position', 'employer', x.result -> 'employer',
          'cover_letter', case when x.result ? 'cover_letter' then jsonb_build_array(x.result #> '{cover_letter,0}') end,
          'letter_hidden', greatest(jsonb_array_length(coalesce(x.result -> 'cover_letter', '[]')) - 1, 0),
          'strengths', x.result -> 'strengths')
        else '{}'::jsonb end);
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
