-- Owner, 28 Dec 2026: the Sauti ya Elimu Teachers WhatsApp group invite link (shown as the join button on the Teachers page).
update public.site_settings set value = to_jsonb('https://chat.whatsapp.com/LpOAzkZKFVYCwfhLafvILm'::text), updated_at = now() where key = 'elimu.teacher_whatsapp';
