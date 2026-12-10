-- Timsauti Training "Book a Training": the public form saves a request; only staff can read it.
\set QUIET on
create or replace function pg_temp.expect(cond boolean, what text) returns void language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'FAILED: %', what; else raise notice 'ok: %', what; end if; end $$;
create or replace function pg_temp.fails(q text, what text) returns void language plpgsql as $$
begin begin execute q; exception when others then raise notice 'ok: %', what; return; end; raise exception 'FAILED: %', what; end $$;
set role anon;
select pg_temp.expect((public.training_book('Kebirigo Tea Factory', 'Jane Test', '0712 345 678', 'jane@example.com', 'Customer Experience and Service Excellence', null, 40, 'Two days please', 'Kisii', 'Physical') ->> 'ok') = 'true', 'a visitor can send a booking request');
select pg_temp.fails($$select public.training_book('Org', 'Jane', '12345', null, 'Topic', null, null, null)$$, 'a bad phone number is refused');
select pg_temp.fails($$select public.training_book('Org', 'Jane', '0712345678', null, 'Topic', current_date - 3, null, null)$$, 'a past date is refused');
select pg_temp.fails($$select public.training_book('Org', 'Jane', '0712345679', null, 'Topic', null, null, null, null, 'Online')$$, 'an unknown delivery format is refused');
select pg_temp.fails($$select count(*) from public.training_bookings$$, 'visitors cannot read requests');
select pg_temp.fails($$select public.training_admin_bookings()$$, 'visitors cannot use the admin list');
reset role;
select pg_temp.expect((select phone from public.training_bookings where organisation = 'Kebirigo Tea Factory') = '+254712345678', 'phone is saved in one format');
select public.training_book('Org B', 'Jane Test', '0712345678', null, 'Topic', null, null, null);
select public.training_book('Org C', 'Jane Test', '0712345678', null, 'Topic', null, null, null);
select pg_temp.fails($$select public.training_book('Org D', 'Jane Test', '0712345678', null, 'Topic', null, null, null)$$, 'repeat requests from one phone are limited');
delete from public.training_bookings;
