-- Remove the parts of the catalogue that came from Google Maps listings and
-- that Google's terms do not allow us to keep: ratings and review counts,
-- review quotes, Google's own descriptions, its attribute list, price levels,
-- opening hours, and the links to the Google Maps listings themselves.
-- See claude/places-data-constraints.md in the project.
--
-- Not touched here: name, address, coordinates, website and phone. They came
-- from the same listings, but the catalogue cannot work without them; they are
-- to be replaced from open data (OpenStreetMap / Foursquare OS Places) after
-- release, matched by name and position.

update public.places
set rating_score           = null,
    rating_reviews         = null,
    short_description      = null,
    google_maps_attributes = null,
    opening_hours          = null,
    price_range            = null,
    source_url             = null;

update public.places
set summary             = null,
    summary_source      = null,
    summary_url         = null,
    summary_attribution = null,
    summary_original    = null,
    summary_lang        = null
where summary_source = 'google';

-- The safety copy of the hotlinked Google photo URLs taken on 2026-09-29.
-- Keeping a copy would defeat the point of removing them.
drop table if exists backup.places_photo_google_20260929;
drop schema if exists backup;

-- Google's review count was what decided which places the map names first and
-- what "Top rated" meant. Replaced by a score built only from our own data.
alter table public.places
  add column prominence integer not null default 0;

comment on column public.places.prominence is
  'How notable a place is, from Tropka''s own data only: Wikipedia article, '
  'Wikimedia photo, editorial note, public routes passing through, views. '
  'Recomputed nightly by refresh_place_prominence().';

create or replace function public.refresh_place_prominence()
returns void
language sql
security invoker
set search_path = ''
as $$
  update public.places p
  set prominence = s.score
  from (
    select pl.id,
           (case when pl.summary_source like 'wikipedia%' then 30 else 0 end)
         + (case when pl.photo_source = 'wikimedia'      then 20 else 0 end)
         + (case when pl.tropka_notes is not null        then 10 else 0 end)
         + 15 * least(coalesce(r.routes, 0), 3)
         + least(coalesce(v.views, 0), 20)::integer as score
    from public.places pl
    left join (
      select rs.place_id, count(distinct rs.route_id) as routes
      from public.route_stops rs
      join public.routes ro on ro.id = rs.route_id
      where ro.status = 'public'
      group by rs.place_id
    ) r on r.place_id = pl.id
    left join public.place_views v on v.place_id = pl.id
  ) s
  where s.id = p.id
    and p.prominence is distinct from s.score;
$$;

revoke execute on function public.refresh_place_prominence() from public, anon, authenticated;

select public.refresh_place_prominence();

create index places_prominence_idx on public.places (prominence desc, id);

select cron.schedule(
  'refresh-place-prominence',
  '17 3 * * *',
  'select public.refresh_place_prominence()'
);
