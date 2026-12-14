-- Applied 2026-12-14.
--
-- 1. users.home_country: where the user says they are based (ISO 3166-1
--    alpha-2), asked once in onboarding, optional, editable in Settings.
-- 2. handle_new_auth_user no longer writes city_id = 1. Nobody was ever asked
--    for a city, so every profile said "Warsaw".
-- 3. Existing rows: the hardcoded Warsaw is cleared (16 rows, all were 1).

alter table public.users
  add column if not exists home_country text
  constraint users_home_country_iso2 check (home_country ~ '^[A-Z]{2}$');

comment on column public.users.home_country is
  'Country the user says they are based in (ISO 3166-1 alpha-2). Asked once in onboarding, optional, editable in Settings. Null = not answered.';

create or replace function public.handle_new_auth_user()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $function$
begin
  insert into public.users (id, full_name, username, registration_date)
  values (
    new.id,
    coalesce(new.raw_user_meta_data->>'full_name', split_part(new.email, '@', 1)),
    coalesce(new.raw_user_meta_data->>'username',  split_part(new.email, '@', 1)),
    now()
  )
  on conflict (id) do nothing;
  return new;
end; $function$;

update public.users set city_id = null where city_id = 1;
