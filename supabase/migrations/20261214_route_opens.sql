-- Applied 2026-12-14 (migration "route_opens_and_route_of_the_day").
-- (Superseded the same day by 20261214_route_of_the_day_ranking.sql.)
-- "Route of the day" = public route with a cover opened by the most different
-- people in the last 24 hours. Counted in our own table rather than read from
-- PostHog, which would need a personal API key inside the app.

create table if not exists public.route_opens (
  id        bigint generated always as identity primary key,
  route_id  uuid not null references public.routes(id) on delete cascade,
  user_id   uuid not null references public.users(id)  on delete cascade,
  opened_at timestamptz not null default now()
);

create index if not exists route_opens_recent_idx on public.route_opens (opened_at desc, route_id);
create index if not exists route_opens_user_route_idx on public.route_opens (user_id, route_id, opened_at desc);

alter table public.route_opens enable row level security;
revoke all on public.route_opens from anon, authenticated;

comment on table public.route_opens is
  'One row per person per public route per hour they opened it. Feeds route_of_the_day(). Rows older than 30 days are purged nightly.';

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
      and o.opened_at > now() - interval '1 hour'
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
  order by count(distinct o.user_id) desc, max(o.opened_at) desc
  limit 1
$$;

revoke execute on function public.record_route_open(uuid) from public, anon;
revoke execute on function public.route_of_the_day() from public, anon;
grant execute on function public.record_route_open(uuid) to authenticated;
grant execute on function public.route_of_the_day() to authenticated;

select cron.schedule(
  'purge-route-opens',
  '41 3 * * *',
  $cron$delete from public.route_opens where opened_at < now() - interval '30 days'$cron$
);
