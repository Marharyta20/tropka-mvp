-- Applied 2026-12-14 (migration "route_of_the_day_count_opens").
-- Every open counts (a repeat within 10 seconds is one open), and the ranking
-- is stable: most different people, then most opens, then id. Ties used to go
-- to whichever route was opened last, so the card changed every time anyone
-- opened any route.

create or replace function public.record_route_open(p_route_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid uuid := auth.uid();
begin
  if uid is null then
    return;
  end if;

  if not exists (
    select 1 from public.routes r
    where r.id = p_route_id
      and r.status = 'public'
      and r.author_uid is distinct from uid
  ) then
    return;
  end if;

  if exists (
    select 1 from public.route_opens o
    where o.user_id = uid
      and o.route_id = p_route_id
      and o.opened_at > now() - interval '10 seconds'
  ) then
    return;
  end if;

  insert into public.route_opens (route_id, user_id) values (p_route_id, uid);
end;
$$;

create or replace function public.route_of_the_day()
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select o.route_id
  from public.route_opens o
  join public.routes r on r.id = o.route_id
  where o.opened_at > now() - interval '24 hours'
    and r.status = 'public'
    and r.thumbnail_url is not null
  group by o.route_id
  order by count(distinct o.user_id) desc, count(*) desc, o.route_id
  limit 1
$$;

comment on table public.route_opens is
  'One row per open of a public route by someone other than its author (repeats within 10 s dropped). Feeds route_of_the_day(): most different people, then most opens. Rows older than 30 days are purged nightly.';
