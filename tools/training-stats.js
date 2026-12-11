// Prints counts only (never names or phones: this repository's logs are public) for one training session.
const slug = process.argv[2];
const API = 'https://api.supabase.com/v1/projects/kbaetbnzurntvhcqzihc/database/query';
(async () => {
  const q = `select s.slug, s.express, e.review_url <> '' as has_review,
    (select count(*) from training_participants p where p.session_id = s.id) as registered,
    (select count(*) from training_participants p where p.session_id = s.id and p.review_opened_at is not null) as opened_review,
    (select count(*) from training_participants p where p.session_id = s.id and p.review_opened_at > now() - interval '6 hours') as opened_review_today,
    (select count(*) from training_certificates c join training_participants p on p.id = c.participant_id where p.session_id = s.id and c.approved) as certificates,
    (select count(*) from training_certificates c join training_participants p on p.id = c.participant_id where p.session_id = s.id and c.approved and c.approved_at > now() - interval '6 hours') as certificates_today,
    (select count(*) from training_evaluations v join training_participants p on p.id = v.participant_id where p.session_id = s.id) as evaluations,
    (select count(*) from training_participants p where p.session_id = s.id and p.device_id = '') as no_device
    from training_sessions s join training_events e on e.id = s.event_id where s.slug = '${slug.replace(/[^a-z0-9-]/g, '')}'`;
  const r = await fetch(API, { method: 'POST', headers: { Authorization: 'Bearer ' + process.env.SUPABASE_ACCESS_TOKEN, 'Content-Type': 'application/json' }, body: JSON.stringify({ query: q }) });
  console.log('STATS ' + JSON.stringify(await r.json()));
})();
