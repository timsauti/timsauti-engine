-- Owner, 4 Dec 2026 10:34: "Open the pilot". Parents can now sign up on Sauti ya Elimu. To close it again, set
-- elimu.pilot back to {"open": false} (Admin, Settings, or a migration like this one).
update public.site_settings set value = jsonb_set(value, '{open}', 'true'), updated_at = now() where key = 'elimu.pilot';
