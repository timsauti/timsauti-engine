-- Staff view of teacher document sales (owner, 26 Dec 2026): totals by option, money in, top subjects and the latest orders.
create or replace function public.elimu_admin_teacher_sales() returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if not has_permission('content.manage') then raise exception 'not allowed'; end if;
  return json_build_object(
    'paid', (select count(*) from elimu_teacher_orders where status = 'paid'),
    'kes', (select coalesce(sum(amount_kes), 0) from elimu_teacher_orders where status = 'paid'),
    'today', (select count(*) from elimu_teacher_orders where status = 'paid' and paid_at > date_trunc('day', now() at time zone 'Africa/Nairobi') at time zone 'Africa/Nairobi'),
    'unpaid', (select count(*) from elimu_teacher_orders where status = 'unpaid'),
    'by_product', (select coalesce(json_object_agg(product, n), '{}') from (select product, count(*) n from elimu_teacher_orders where status = 'paid' group by product) x),
    'subjects', (select coalesce(json_agg(json_build_object('subject', s, 'n', n) order by n desc), '[]') from (select s, count(*) n from elimu_teacher_orders, unnest(subjects) s where status = 'paid' group by s order by count(*) desc limit 10) y),
    'recent', (select coalesce(json_agg(json_build_object('ref', ref, 'product', product, 'kes', amount_kes, 'school', school, 'subjects', subjects, 'status', status, 'paid_at', paid_at, 'expires_at', expires_at) order by created_at desc), '[]') from (select * from elimu_teacher_orders order by created_at desc limit 30) z));
end $$;
revoke all on function public.elimu_admin_teacher_sales() from public, anon;
grant execute on function public.elimu_admin_teacher_sales() to authenticated;
