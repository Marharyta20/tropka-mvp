-- Applied 2026-12-14 (migration "place_editors").
-- Place editors: trusted accounts that write place descriptions and set place
-- photos from the app. Membership is granted only in SQL:
--   insert into public.place_editors (user_id, note) values ('<uuid>', '<who>');
-- It is not a column on public.users, because every user may update their own
-- users row.

create table if not exists public.place_editors (
  user_id  uuid primary key references public.users(id) on delete cascade,
  added_at timestamptz not null default now(),
  note     text
);

alter table public.place_editors enable row level security;
revoke all on public.place_editors from anon, authenticated;
grant select on public.place_editors to authenticated;

create policy "place_editors read own"
  on public.place_editors for select to authenticated
  using (user_id = auth.uid());

comment on table public.place_editors is
  'Accounts allowed to edit place descriptions and photos from the app. Add/remove rows in SQL only.';

create or replace function public.is_place_editor()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from public.place_editors e where e.user_id = auth.uid())
$$;

revoke execute on function public.is_place_editor() from public, anon;
grant execute on function public.is_place_editor() to authenticated;

alter table public.places
  add column if not exists editorial_summary    text,
  add column if not exists editorial_summary_by uuid references public.users(id) on delete set null,
  add column if not exists editorial_summary_at timestamptz,
  add column if not exists photo_uploaded_by    uuid references public.users(id) on delete set null;

comment on column public.places.editorial_summary is
  'Description written by a place editor in the app. Shown instead of summary (Wikipedia) when present, and used as the audio guide script.';

create or replace function public.editor_set_place_summary(p_place_id bigint, p_text text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid  uuid := auth.uid();
  body text := nullif(btrim(coalesce(p_text, '')), '');
  wiki text;
begin
  if not public.is_place_editor() then
    raise exception 'Only place editors can change descriptions' using errcode = '42501';
  end if;
  if body is not null and length(body) > 4000 then
    raise exception 'Description is too long (max 4000 characters)' using errcode = '22001';
  end if;

  update public.places
     set editorial_summary    = body,
         editorial_summary_by = case when body is null then null else uid end,
         editorial_summary_at = case when body is null then null else now() end
   where id = p_place_id
  returning summary_url into wiki;

  if not found then
    raise exception 'No such place' using errcode = 'P0002';
  end if;

  if body is not null then
    insert into public.place_narrations (place_id, lang, script, script_source, source_url, attribution, status)
    values (p_place_id, 'en', body, 'editorial', null, null, 'pending')
    on conflict (place_id, lang) do update
      set script = excluded.script,
          script_source = 'editorial',
          source_url = null,
          attribution = null,
          status = case when public.place_narrations.status = 'generating'
                        then public.place_narrations.status else 'pending' end;
  else
    update public.place_narrations
       set script = null,
           script_source = 'wikipedia',
           source_url = wiki,
           attribution = null,
           status = 'pending'
     where place_id = p_place_id
       and lang = 'en'
       and script_source = 'editorial';
  end if;
end;
$$;

create or replace function public.editor_set_place_photo(p_place_id bigint, p_photo_url text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not public.is_place_editor() then
    raise exception 'Only place editors can change photos' using errcode = '42501';
  end if;
  if p_photo_url is null or p_photo_url !~ '^https://[a-z0-9]+\.supabase\.co/storage/v1/object/public/places/' then
    raise exception 'Photo must be uploaded to Tropka storage first' using errcode = '22023';
  end if;

  update public.places
     set photo_url         = p_photo_url,
         photo_source      = 'tropka',
         photo_attribution = null,
         photo_checked_at  = now(),
         photo_uploaded_by = auth.uid()
   where id = p_place_id;

  if not found then
    raise exception 'No such place' using errcode = 'P0002';
  end if;
end;
$$;

revoke execute on function public.editor_set_place_summary(bigint, text) from public, anon;
revoke execute on function public.editor_set_place_photo(bigint, text) from public, anon;
grant execute on function public.editor_set_place_summary(bigint, text) to authenticated;
grant execute on function public.editor_set_place_photo(bigint, text) to authenticated;

alter policy "Auth upload places" on storage.objects
  with check (bucket_id = 'places' and public.is_place_editor());

insert into public.place_editors (user_id, note)
values ('a721e75f-c12a-40ff-a957-bcd83a3d045b', 'Rita — owner')
on conflict (user_id) do nothing;
