-- Teacher contacts and WhatsApp link (27 Dec 2026): consent required, phones normalised, private to staff
\set QUIET on
create or replace function pg_temp.expect(cond boolean, what text) returns void language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'FAILED: %', what; else raise notice 'ok: %', what; end if; end $$;
create or replace function pg_temp.fails(sql text, what text) returns void language plpgsql as $$
begin
  begin execute sql; exception when others then raise notice 'ok: %', what; return; end;
  raise exception 'FAILED: %', what;
end $$;
select pg_temp.fails($$select public.elimu_teacher_join('Mr Test', '0712345678', null, null, false)$$, 'consent is required');
select pg_temp.fails($$select public.elimu_teacher_join('Mr Test', '12345', null, null, true)$$, 'a Kenyan phone number is required');
select public.elimu_teacher_join('Mr Test', '0799 000 111', 'Sauti ya Elimu Academy', 'Mathematics', true);
select public.elimu_teacher_join('Mr Test Again', '+254799000111', null, null, true);
select pg_temp.expect((select count(*) from public.elimu_teacher_contacts where phone = '+254799000111') = 1, 'one record per phone');
select pg_temp.expect((select school from public.elimu_teacher_contacts where phone = '+254799000111') = 'Sauti ya Elimu Academy', 'joining again keeps the school');
select pg_temp.expect((select value from public.site_settings where key = 'elimu.teacher_whatsapp') is not null, 'the WhatsApp link setting exists');
set role anon;
select pg_temp.fails($$select count(*) from public.elimu_teacher_contacts$$, 'visitors cannot read contacts');
select pg_temp.fails($$select public.elimu_admin_teacher_contacts()$$, 'visitors cannot list contacts');
select pg_temp.fails($$select public.elimu_admin_set_teacher_whatsapp('https://chat.whatsapp.com/abc')$$, 'visitors cannot set the link');
reset role;
delete from public.elimu_teacher_contacts where phone = '+254799000111';
