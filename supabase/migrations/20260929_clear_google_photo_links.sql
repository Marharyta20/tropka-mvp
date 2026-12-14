-- Google image URLs (googleusercontent.com and friends) were hotlinked into
-- places.photo_url. They expire on Google's side and Maps Platform ToS
-- §3.2.3(a)(i) forbids storing or rehosting that content. Clear them.
-- The previous values are kept in a backup schema so this is reversible
-- without a full restore; drop that table once the replacement source is in.

create schema if not exists backup;

create table backup.places_photo_google_20260929 as
select id,
       photo_url,
       photo_url_import,
       photo_source,
       photo_attribution,
       photo_checked_at
from public.places
where photo_source = 'google' or photo_url like '%google%';

update public.places
set photo_url        = null,
    photo_url_import = null,
    photo_source     = null,
    photo_checked_at = now()
where photo_source = 'google' or photo_url like '%google%';
