-- Applied 2026-12-14 by hand in the Supabase SQL Editor (it drops a column, which the
-- connector cannot confirm from chat). Safe: users.city_id is empty for every
-- row (cleared 2026-12-14), nothing in the app or in any function reads it.
-- routes.city_id is a different column and stays.

alter table public.users drop column if exists city_id;

-- updated_at should mean "profile changed", not "app opened": skip the
-- updated_at trigger when the only change is last_seen_at.
drop trigger if exists trg_users_updated_at on public.users;
create trigger trg_users_updated_at
  before update on public.users
  for each row
  when (old.last_seen_at is not distinct from new.last_seen_at)
  execute function public.set_updated_at();
