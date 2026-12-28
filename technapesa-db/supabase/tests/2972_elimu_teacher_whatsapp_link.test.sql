do $$ begin
  if (select value #>> '{}' from public.site_settings where key = 'elimu.teacher_whatsapp') <> 'https://chat.whatsapp.com/LpOAzkZKFVYCwfhLafvILm' then raise exception 'teacher whatsapp link not set'; end if;
end $$;
