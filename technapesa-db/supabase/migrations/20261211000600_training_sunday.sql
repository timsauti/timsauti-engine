-- Owner, 11 Dec 2026 (after Kebirigo Mental Health): make Sunday's Customer Care training and its Google review seamless.
-- One click certificates for the Kebirigo Customer Care session too; no reading timer, quizzes or evaluation gates.
update public.training_sessions s set express = true from public.training_events e
where e.id = s.event_id and e.slug = 'kebirigo-2026' and s.starts_on = date '2026-12-13';
-- the reading timer undercounted real reading time (owner: "that was not true"); express sessions show no timer at all
update public.training_sessions set min_read_minutes = 0 where express;

-- the rehearsal session behaves like Sunday so the full flow can be tested end to end
update public.training_sessions set express = true, min_read_minutes = 0 where slug = 'test-run';
