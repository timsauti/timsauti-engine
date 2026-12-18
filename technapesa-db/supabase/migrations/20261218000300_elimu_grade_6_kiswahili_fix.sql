-- Two quiz questions in Grade 6 Kiswahili lesson 4 that the answer checker flagged, replaced with clear, correct ones.
update public.elimu_questions set prompt = $t$Maana ya methali 'Haraka haraka haina baraka' ni ipi?$t$,
  options = array[$t$Ukifanya mambo kwa haraka unaweza kukosea$t$, $t$Kufanya kazi haraka huleta faida kubwa$t$, $t$Watu wa haraka hupata baraka nyingi$t$, $t$Haraka ni nzuri kila wakati$t$]::text[], answer = 0,
  explanation = $t$Methali hii inatufundisha kuwa na subira; mambo yanayofanywa kwa pupa huharibika.$t$
where sort = 1 and lesson_id = (select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-6-kiswahili' and l.number = 4);
update public.elimu_questions set prompt = $t$Methali ipi inamaanisha kuwa vitu vidogo vikikusanywa pamoja huwa vingi?$t$,
  options = array[$t$Bendera hufuata upepo$t$, $t$Haba na haba hujaza kibaba$t$, $t$Chumia juani ulie kivulini$t$, $t$Mchelea mwana kulia hulia yeye$t$]::text[], answer = 1,
  explanation = $t$Haba na haba hujaza kibaba: kidogo kidogo kikiwekwa pamoja huwa kingi, kama kuweka akiba.$t$
where sort = 3 and lesson_id = (select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = 'grade-6-kiswahili' and l.number = 4);
