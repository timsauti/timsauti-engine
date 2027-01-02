-- Sauti ya Elimu, 2 Jan 2027: some lesson tables, lists and examples were saved in the wrong shape (for example {"table": {...}} with no "t",
-- or a list under "x" instead of "items"), so the page left them out or could not open. Same content, right shape. Only faulty blocks change.
create function public.elimu_tmp_fix_block(b jsonb) returns jsonb language plpgsql immutable as $$
declare types text[] := array['p','h','ul','table','ex','fig','note','words','practice','sum','lang']; t text := b ->> 't'; v jsonb; o jsonb;
begin
  if jsonb_typeof(b) <> 'object' then return b; end if;
  if t is null or not t = any(types) then select x into t from unnest(types) x where b ? x limit 1; if t is null then return b; end if; end if;
  v := coalesce(b -> t, case when jsonb_typeof(b -> 'data') = 'object' then b -> 'data' end);
  o := ((b - t) - 'data') || jsonb_build_object('t', t);
  if t = 'table' and jsonb_typeof(v) = 'array' then o := jsonb_build_object('t', t, 'head', v -> 0, 'rows', v - 0);
  elsif jsonb_typeof(v) = 'array' then o := o || jsonb_build_object('items', v);
  elsif jsonb_typeof(v) = 'object' then o := o || v || jsonb_build_object('t', t);
  elsif jsonb_typeof(v) = 'string' and not o ? 'x' then o := o || jsonb_build_object('x', v); end if;
  if t in ('ul','words','practice','sum') and jsonb_typeof(o -> 'items') is distinct from 'array' and jsonb_typeof(o -> 'x') = 'array' then o := (o - 'x') || jsonb_build_object('items', o -> 'x'); end if;
  if t in ('p','h') and jsonb_typeof(o -> 'x') is distinct from 'string' and jsonb_typeof(coalesce(o -> 'p', o -> 'h')) = 'string' then o := jsonb_build_object('t', t, 'x', coalesce(o -> 'p', o -> 'h')); end if;
  if t = 'ex' and jsonb_typeof(o -> 'steps') = 'string' then o := o || jsonb_build_object('steps', jsonb_build_array(o -> 'steps')); end if;
  if t = 'note' and not o ? 'k' then o := o || '{"k":"tip"}'; end if;
  return o;
end $$;
with fixed as (
  select l.id, (select jsonb_agg(public.elimu_tmp_fix_block(e.b) order by e.n) from jsonb_array_elements(l.content) with ordinality as e(b, n)) as c
  from public.elimu_lessons l where jsonb_typeof(l.content) = 'array' and jsonb_array_length(l.content) > 0)
update public.elimu_lessons l set content = f.c from fixed f where f.id = l.id and f.c is distinct from l.content;
drop function public.elimu_tmp_fix_block(jsonb);
