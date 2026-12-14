-- Applied 2026-12-14 (migration "place_reviews_and_notes").
-- Any signed-in user can review a place (public, one per person) and keep a
-- private note on it (owner-only by RLS).

create table if not exists public.place_reviews (
  id         uuid primary key default gen_random_uuid(),
  place_id   bigint not null references public.places(id) on delete cascade,
  user_id    uuid   not null references public.users(id)  on delete cascade,
  rating     int    not null check (rating between 1 and 5),
  comment    text   check (comment is null or length(comment) <= 2000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (place_id, user_id)
);

create index if not exists place_reviews_place_idx on public.place_reviews (place_id, created_at desc);

alter table public.place_reviews enable row level security;

create policy "place_reviews readable" on public.place_reviews
  for select to authenticated using (true);
create policy "place_reviews insert own" on public.place_reviews
  for insert to authenticated with check (user_id = auth.uid());
create policy "place_reviews update own" on public.place_reviews
  for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy "place_reviews delete own" on public.place_reviews
  for delete to authenticated using (user_id = auth.uid());

create trigger trg_place_reviews_updated_at
  before update on public.place_reviews
  for each row execute function public.set_updated_at();

alter table public.places
  add column if not exists review_avg   numeric(3,2),
  add column if not exists review_count int not null default 0;

comment on column public.places.review_avg is 'Average of place_reviews.rating (Tropka users), null when none.';
comment on column public.places.review_count is 'Number of place_reviews (Tropka users).';

create or replace function public.sync_place_review_stats()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  target bigint := coalesce(new.place_id, old.place_id);
begin
  update public.places p
     set review_avg   = (select round(avg(r.rating)::numeric, 2) from public.place_reviews r where r.place_id = target),
         review_count = (select count(*) from public.place_reviews r where r.place_id = target)
   where p.id = target;
  return coalesce(new, old);
end;
$$;

revoke execute on function public.sync_place_review_stats() from public, anon, authenticated;

create trigger trg_place_reviews_stats
  after insert or update or delete on public.place_reviews
  for each row execute function public.sync_place_review_stats();

create table if not exists public.place_notes (
  user_id    uuid   not null references public.users(id)  on delete cascade,
  place_id   bigint not null references public.places(id) on delete cascade,
  body       text   not null check (length(btrim(body)) between 1 and 4000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (user_id, place_id)
);

alter table public.place_notes enable row level security;

create policy "place_notes own" on public.place_notes
  for all to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid());

create trigger trg_place_notes_updated_at
  before update on public.place_notes
  for each row execute function public.set_updated_at();

comment on table public.place_notes is 'Private per-user notes on places. RLS: owner only — not even place editors can read them.';
