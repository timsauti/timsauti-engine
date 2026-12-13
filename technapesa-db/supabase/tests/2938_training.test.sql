\set QUIET on
create or replace function pg_temp.expect(cond boolean, what text) returns void language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'FAILED: %', what; else raise notice 'ok: %', what; end if; end $$;
create or replace function pg_temp.fails(q text, what text) returns void language plpgsql as $$
begin execute q; raise exception 'FAILED: %', what; exception when raise_exception or insufficient_privilege then if sqlerrm like 'FAILED%' then raise; end if; raise notice 'ok: % (%)', what, left(sqlerrm, 70); end $$;

select pg_temp.expect(public.training_phone('0712 345 678') = '254712345678', 'phone normalised');
select pg_temp.expect(json_array_length(public.training_event_public('kebirigo') -> 'sessions') = 2, 'short link lists both Kebirigo sessions');
-- Test sessions: one running today, one that ended 5 days ago, one starting next week.
insert into public.training_sessions (event_id, slug, title, starts_on, ends_on, min_read_minutes)
select id, 'test-today', 'Test Today', (now() at time zone 'Africa/Nairobi')::date, (now() at time zone 'Africa/Nairobi')::date, 1 from public.training_events where slug = 'kebirigo';
insert into public.training_sessions (event_id, slug, title, starts_on, ends_on)
select id, 'test-old', 'Test Old', (now() at time zone 'Africa/Nairobi')::date - 5, (now() at time zone 'Africa/Nairobi')::date - 5 from public.training_events where slug = 'kebirigo';
insert into public.training_sessions (event_id, slug, title, starts_on, ends_on)
select id, 'test-later', 'Test Later', (now() at time zone 'Africa/Nairobi')::date + 7, (now() at time zone 'Africa/Nairobi')::date + 8 from public.training_events where slug = 'kebirigo';
insert into public.training_notes (session_id, kind, body) select id, 'full', '# Notes' from public.training_sessions where slug = 'test-today';

set role anon;
select pg_temp.expect((public.training_session_public('test-today') ->> 'window_open') = 'true', 'window open on day one');
select pg_temp.fails($$select public.training_register('test-old', 'Late Person', '0700000009', 'device-aaaaaaaaaaaaaaaa')$$, 'registration closed after 72 hours');
select pg_temp.fails($$select public.training_register('test-later', 'Early Person', '0700000009', 'device-aaaaaaaaaaaaaaaa')$$, 'registration closed before day one');
select pg_temp.expect((public.training_register('test-today', 'No Device', '0700000009', '') ->> 'ok') = 'true', 'registers even without a device id (old phones, private windows)');
select pg_temp.expect((public.training_register('test-today', 'Test Person', '0700 000 001', 'device-aaaaaaaaaaaaaaaa') ->> 'already') = 'false', 'can register');
select pg_temp.expect((public.training_register('test-today', 'Test Person', '254700000001', 'device-aaaaaaaaaaaaaaaa') ->> 'already') = 'true', 'duplicate registration detected');
select public.training_register('test-today', 'Second Person', '0700000002', 'device-aaaaaaaaaaaaaaaa');
select pg_temp.fails($$select public.training_register('test-today', 'Third Person', '0700000003', 'device-aaaaaaaaaaaaaaaa')$$, 'third person on one phone blocked');
select pg_temp.fails($$select public.training_register('test-today', 'Bad Phone', '12345', 'device-bbbbbbbbbbbbbbbb')$$, 'bad phone rejected');
select pg_temp.fails($$select public.training_notes_for('test-today', '0700000001', 'device-cccccccccccccccc')$$, 'other phone cannot open notes');
select pg_temp.expect((public.training_my_certificate('test-today', '0700000001', 'device-aaaaaaaaaaaaaaaa') ->> 'status') = 'notes_pending', 'certificate locked until notes read');
select pg_temp.fails($$select public.training_evaluate('test-today', '0700000001', 'device-aaaaaaaaaaaaaaaa', '{"content":5,"facilitator":5,"methods":5,"time":5,"venue":5,"overall":5}', '', '', '', true)$$, 'evaluation locked until notes read');
select pg_temp.expect((public.training_notes_progress('test-today', '0700000001', 'device-aaaaaaaaaaaaaaaa', true) ->> 'done') = 'false', 'reading time cannot be skipped');
reset role;
update public.training_participants set notes_last_beat = now() - interval '40 seconds', notes_seconds = 30 where phone = '254700000001';
set role anon;
select pg_temp.expect((public.training_notes_progress('test-today', '0700000001', 'device-aaaaaaaaaaaaaaaa', true) ->> 'done') = 'true', 'notes done after real reading time and reaching the end');
select pg_temp.expect((public.training_my_certificate('test-today', '0700000001', 'device-aaaaaaaaaaaaaaaa') ->> 'status') = 'attendance', 'attendance code required');
select pg_temp.fails($$select public.training_evaluate('test-today', '0700000001', 'device-aaaaaaaaaaaaaaaa', '{"content":5,"facilitator":5,"methods":5,"time":5,"venue":5,"overall":5}', '', '', '', true)$$, 'evaluation locked until attendance');
reset role;
insert into public.training_days (session_id, day, code) select id, public.training_today(), '4321' from public.training_sessions where slug = 'test-today';
set role anon;
select pg_temp.fails($$select public.training_checkin('test-today', '0700000001', 'device-aaaaaaaaaaaaaaaa', '1111')$$, 'wrong attendance code rejected');
select pg_temp.expect((public.training_checkin('test-today', '0700000001', 'device-aaaaaaaaaaaaaaaa', '4321') ->> 'ok') = 'true', 'attendance code accepted');
select pg_temp.fails($$select public.training_evaluate('test-today', '0700000001', 'device-aaaaaaaaaaaaaaaa', '{"content":5}', '', '', '', true)$$, 'every rating required');
select pg_temp.expect((public.training_evaluate('test-today', '0700000001', 'device-aaaaaaaaaaaaaaaa', '{"content":5,"facilitator":4,"methods":5,"time":3,"venue":4,"overall":5}', 'a', 'b', 'c', true) ->> 'ok') = 'true', 'can evaluate');
select pg_temp.expect((public.training_my_certificate('test-today', '0700000001', 'device-aaaaaaaaaaaaaaaa') ->> 'status') = 'no_review', 'review step before certificate');
select public.training_review_opened('test-today', '0700000001', 'device-aaaaaaaaaaaaaaaa');
select pg_temp.expect((public.training_my_certificate('test-today', '0700000001', 'device-aaaaaaaaaaaaaaaa') -> 'card' ->> 'name') = 'Test Person', 'social certificate available');
select pg_temp.expect((public.training_my_certificate('test-today', '0700000001', 'device-cccccccccccccccc') ->> 'status') = 'wrong_device', 'certificate only on the registering phone');
select pg_temp.fails($$select public.training_admin_sessions()$$, 'anon cannot use admin');
select pg_temp.fails($$select 1 from public.training_participants$$, 'anon cannot read participants');
select pg_temp.fails($$select 1 from public.training_settings$$, 'anon cannot read the signature table');
select public.training_review_opened('test-today', '0700000002', 'device-aaaaaaaaaaaaaaaa', true);
reset role;
-- Programme with a quiz: the starting quiz comes before the notes.
insert into public.training_quiz (programme_id, n, prompt, options, answer) select id, 1, 'Question one?', array['A','B'], 2 from public.training_programmes where slug = 'customer-care-conflict-resolution';
update public.training_sessions set programme_id = (select id from public.training_programmes where slug = 'customer-care-conflict-resolution') where slug = 'test-today';
set role anon;
select pg_temp.expect((public.training_my_certificate('test-today', '0700000002', 'device-aaaaaaaaaaaaaaaa') ->> 'status') = 'pre_quiz', 'starting quiz comes first');
select pg_temp.fails($$select public.training_notes_for('test-today', '0700000002', 'device-aaaaaaaaaaaaaaaa')$$, 'notes wait for the starting quiz');
select pg_temp.expect((public.training_quiz_submit('test-today', '0700000002', 'device-aaaaaaaaaaaaaaaa', 'pre', array[2]) ->> 'score') = '1', 'quiz scored');
select pg_temp.expect((public.training_quiz_for('test-today', '0700000002', 'device-aaaaaaaaaaaaaaaa', 'pre') -> 'questions' -> 0 ->> 'answer') is null, 'quiz answers never sent to phones');
select pg_temp.fails($$select public.training_admin_participant_action(gen_random_uuid(), 'delete')$$, 'anon cannot delete participants');
reset role;
update public.training_certificates set approved = true, approved_at = now();
update public.training_settings set value = 'data:image/png;base64,AAAA' where key = 'signature';
select pg_temp.expect((select number from public.training_certificates limit 1) ~ '^TT-[0-9]{4}-[0-9]{4}$', 'certificate number assigned on approval');
set role anon;
select pg_temp.expect((public.training_certificate((public.training_my_certificate('test-today', '0700000001', 'device-aaaaaaaaaaaaaaaa') ->> 'code')) ->> 'signature') like 'data:image/png;base64,%', 'issued certificate carries the signature');
select pg_temp.expect((public.training_certificate((public.training_my_certificate('test-today', '0700000001', 'device-aaaaaaaaaaaaaaaa') ->> 'code')) ->> 'signatory_title') = 'Director, Timsauti Training', 'signatory details');
select pg_temp.expect(public.training_certificate('NOPE-NOPE') is null, 'unknown code not verified');
-- Revoked certificates (phase 1): verification says REVOKED, the number also works, the signature is withheld.
reset role;
create temp table rc as select code, number from public.training_certificates where approved limit 1;
select pg_temp.expect((public.training_certificate((select number from rc)) ->> 'status') = 'VALID', 'certificate number verifies as VALID');
update public.training_certificates set approved = false, revoked_at = now() where code = (select code from rc);
select pg_temp.expect((public.training_certificate((select code from rc)) ->> 'status') = 'REVOKED', 'revoked certificate shows REVOKED');
select pg_temp.expect((public.training_certificate((select code from rc)) ->> 'signature') is null, 'revoked certificate has no signature');
select pg_temp.expect((public.training_certificate((select code from rc)) ->> 'phone') is null, 'verification never shows the phone number');
update public.training_certificates set approved = true, revoked_at = null where code = (select code from rc);
set role anon;
select pg_temp.expect(json_array_length(public.training_site() -> 'programmes') = 12, 'visitors see the 12 published programmes');
select pg_temp.fails($$select public.training_admin_catalogue()$$, 'visitors cannot open the catalogue editor');
select pg_temp.fails($$select public.training_admin_setting('contact_phone', '0700000000')$$, 'visitors cannot change the contact number');
reset role;
-- Tester phone: no window, phone lock or gates.
update public.training_settings set value = '254711000999' where key = 'test_phones';
set role anon;
select pg_temp.expect((public.training_register('test-old', 'Tester', '0711000999', 'device-tttttttttttttttt') ->> 'ok') = 'true', 'tester can register after the 72 hours');
select pg_temp.expect((public.training_notes_progress('test-old', '0711000999', 'device-uuuuuuuuuuuuuuuu', false) ->> 'done') = 'true', 'tester not held by reading time or phone lock');
select pg_temp.expect((public.training_evaluate('test-old', '0711000999', 'device-uuuuuuuuuuuuuuuu', '{"content":5,"facilitator":5,"overall":5}', '', '', '', true) ->> 'ok') = 'true', 'tester can evaluate without attendance codes');
select pg_temp.fails($$select public.training_register('test-old', 'Not Tester', '0711000998', 'device-tttttttttttttttt')$$, 'other phones still limited');
reset role;
-- Pacing: only the sections the presenter has reached are sent.
update public.training_programmes set section_slides = '{3,12,18}' where slug = 'customer-care-conflict-resolution';
insert into public.training_programme_notes (programme_id, kind, body) select id, 'full', E'Intro\n# One\nA\n# Two\nB\n# Three\nC' from public.training_programmes where slug = 'customer-care-conflict-resolution' on conflict (programme_id, kind) do update set body = excluded.body;
update public.training_sessions set max_slide = 5, programme_id = (select id from public.training_programmes where slug = 'customer-care-conflict-resolution') where slug = 'test-today';
set role anon;
select pg_temp.expect((public.training_notes_for('test-today', '0700000002', 'device-aaaaaaaaaaaaaaaa') ->> 'full') = E'Intro\n# One\nA', 'notes open only up to the presented section');
reset role;
-- Express (one click) certificates
reset role;
update public.training_sessions set express = true where slug = 'test-today';
set role anon;
select pg_temp.expect((public.training_my_certificate('test-today', '0700000003', 'device-cccccccccccccccc')::jsonb ->> 'status') in ('express', 'not_registered', 'ready', 'wrong_device'), 'express mode answers');
reset role;
update public.training_sessions set express = false where slug = 'test-today';
