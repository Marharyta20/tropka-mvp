-- Spoken narration for places: one row per (place, language).
--
-- A row is the declaration that a narration exists. The app shows its "Listen"
-- button only for places that have one, and the `place-narration` Edge Function
-- fills in the audio the first time anybody asks for it. After that the MP3
-- sits in Storage and every later listener gets the same file — the story of a
-- place is identical for everyone, so it is voiced once, not once per user.
--
-- Where the text comes from:
--   * script_source = 'editorial' — written by us. Put the text in `script`.
--   * script_source = 'wikipedia' — `script` starts out NULL; the function
--     fetches the article intro from `source_url` and stores what it voiced.
--
-- Editing `script` by hand is enough to get new audio: the function compares
-- the text against `voiced_hash` and re-records when they differ. If the text
-- is replaced with our own writing, switch `script_source` to 'editorial' as
-- well, otherwise the app keeps crediting Wikipedia for words it did not write.
-- (Lightly edited Wikipedia text must STAY 'wikipedia': CC BY-SA covers
-- adaptations too.)

create table public.place_narrations (
  place_id         integer     not null references public.places(id) on delete cascade,
  lang             text        not null check (lang ~ '^[a-z]{2}$'),
  script           text,
  script_source    text        not null check (script_source in ('editorial', 'wikipedia')),
  -- The article the text was taken from, and the credit line shown under the
  -- player. Both required by CC BY-SA for 'wikipedia' rows.
  source_url       text,
  attribution      text,
  -- Object path inside the `narrations` bucket, NULL until first generated.
  audio_path       text,
  -- sha-256 of the script the current audio was recorded from.
  voiced_hash      text,
  voice_id         text,
  model_id         text,
  characters       integer,
  status           text        not null default 'pending'
                               check (status in ('pending', 'generating', 'ready', 'failed')),
  -- Set while a request is recording, so two people tapping "Listen" at the
  -- same moment do not pay for the same narration twice.
  generating_since timestamptz,
  error            text,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  primary key (place_id, lang),
  constraint editorial_needs_script
    check (script_source <> 'editorial' or nullif(btrim(script), '') is not null)
);

create trigger place_narrations_set_updated_at
  before update on public.place_narrations
  for each row execute function public.set_updated_at();

-- Same model as the rest of the reference data: any signed-in user may read,
-- nobody may write. The Edge Function writes with the service role.
alter table public.place_narrations enable row level security;

create policy "place_narrations readable"
  on public.place_narrations for select
  to authenticated
  using (true);

-- Public bucket, like the image buckets: objects are reached by direct URL.
-- No storage policies on purpose — only the service role uploads, and without
-- a SELECT policy the bucket cannot be listed.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('narrations', 'narrations', true, 10485760, array['audio/mpeg']);

-- English narration for every listed place that already has a Wikipedia
-- summary. Nothing is recorded yet; each one is voiced on first play.
insert into public.place_narrations (place_id, lang, script_source, source_url, attribution)
select id, 'en', 'wikipedia', summary_url, summary_attribution
from public.places
where summary_source like 'wikipedia%'
  and summary_url is not null
  and is_listed;
