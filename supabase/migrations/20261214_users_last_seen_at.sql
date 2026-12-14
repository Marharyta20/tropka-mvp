-- Applied 2026-12-14 (migration "users_last_seen_at").
-- When the person last had the app open — not when they last typed a password.
-- auth.users.last_sign_in_at only moves on a new sign-in, and sessions last for
-- months, so for most accounts it equals the registration time.
alter table public.users add column if not exists last_seen_at timestamptz;

comment on column public.users.last_seen_at is
  'Last time the app was opened or brought to the foreground (updated at most every 15 minutes). Starts empty; filled from the next app open.';

create index if not exists users_last_seen_at_idx on public.users (last_seen_at desc nulls last);

create or replace function public.touch_last_seen()
returns void
language sql
security invoker
set search_path = ''
as $$
  update public.users
     set last_seen_at = now()
   where id = auth.uid()
     and (last_seen_at is null or last_seen_at < now() - interval '15 minutes')
$$;

revoke execute on function public.touch_last_seen() from public, anon;
grant execute on function public.touch_last_seen() to authenticated;
