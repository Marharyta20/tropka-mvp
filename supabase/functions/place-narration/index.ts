// Returns the spoken narration for one place, recording it first if nobody has
// asked for it before.
//
// The story of a place is the same for every listener, so it is voiced exactly
// once per (place, language): the first request pays ElevenLabs for the text to
// speech call and stores the MP3 in the public `narrations` bucket; every later
// request is a database read that hands back the same URL. That is the whole
// cost model — a fixed price per place, nothing per listener.
//
// Which text gets voiced is decided by the `place_narrations` row, never by the
// caller: hand-written `script` first, otherwise the intro of the Wikipedia
// article in `source_url`. The app only ever sends a place id, so a signed-in
// user cannot make this function read arbitrary text aloud on our bill, and the
// total spend is bounded by the number of rows in the table.
//
// The ElevenLabs key lives in the function's secrets (ELEVENLABS_API_KEY) and
// must never ship inside the iOS binary.
//
// Responses (HTTP 200 unless noted):
//   { status: "ready", audio_url, script_source, attribution, source_url }
//   { status: "generating" }   somebody else is recording it right now — retry
//   { status: "unavailable" }  no narration exists for this place and language
//   { status: "failed", error }  HTTP 502/503 — recording did not work

import { createClient } from 'jsr:@supabase/supabase-js@2'

const SUPABASE_URL = Deno.env.get('SUPABASE_URL')!
const ANON_KEY = Deno.env.get('SUPABASE_ANON_KEY')!
const SERVICE_ROLE_KEY = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!

const ELEVENLABS_API_KEY = Deno.env.get('ELEVENLABS_API_KEY')
// "George" — one of ElevenLabs' premade voices, so it exists on every account
// and cannot be withdrawn by a community author. Override with a secret to
// change the voice without redeploying.
const VOICE_ID = Deno.env.get('ELEVENLABS_VOICE_ID') ?? 'JBFqnCBsd6RMkjVDRZzb'
const MODEL_ID = Deno.env.get('ELEVENLABS_MODEL_ID') ?? 'eleven_multilingual_v2'

const BUCKET = 'narrations'
// Roughly two minutes of speech. Long enough to say something, short enough to
// finish before the listener has walked past.
const MAX_WIKIPEDIA_CHARS = 1800
const MAX_EDITORIAL_CHARS = 3000
// A text this short is a stub, not a story; fall back to the stored summary.
const MIN_USEFUL_CHARS = 120
// A recording that has been "in progress" this long has died; let it be retried.
const STALE_GENERATION_MS = 3 * 60 * 1000
// After a failure, do not let every tap hit ElevenLabs again straight away.
const RETRY_AFTER_FAILURE_MS = 60 * 1000

// Wikimedia asks API clients to identify themselves.
const WIKIPEDIA_USER_AGENT = 'TropkaApp/1.0 (iOS walking guide; place narration)'

type NarrationRow = {
  place_id: number
  lang: string
  script: string | null
  script_source: 'editorial' | 'wikipedia'
  source_url: string | null
  attribution: string | null
  audio_path: string | null
  voiced_hash: string | null
  status: 'pending' | 'generating' | 'ready' | 'failed'
  updated_at: string
}

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json' },
  })
}

async function sha256(text: string): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text))
  return Array.from(new Uint8Array(digest))
    .map((byte) => byte.toString(16).padStart(2, '0'))
    .join('')
}

function publicUrl(path: string): string {
  return `${SUPABASE_URL}/storage/v1/object/public/${BUCKET}/${path}`
}

// MARK: - Text

/// Wikipedia intros are written to be read, not heard. "(Polish: Pałac
/// Branickich [braˈɲit͡skʲix])" is useful on a page and gibberish in a voice,
/// so foreign-name and pronunciation asides are dropped before recording.
function cleanForSpeech(text: string): string {
  let out = text
  const aside = /\s*\((?:[^()]*?(?:\b[A-Z][a-z]+:\s|\[|pronounc|listen|IPA|lit\.)[^()]*)\)/g
  // Twice, so an aside nested inside another one goes too.
  for (let pass = 0; pass < 2; pass++) out = out.replace(aside, '')
  return out
    .replace(/\[[^\]]*\]/g, '')
    .replace(/\(\s*\)/g, '')
    .replace(/[ \t]+/g, ' ')
    .replace(/ ([,.;:])/g, '$1')
    .replace(/\n{3,}/g, '\n\n')
    .trim()
}

/// Cuts at the end of a sentence so the recording never stops mid-thought.
function truncateAtSentence(text: string, max: number): string {
  if (text.length <= max) return text
  const head = text.slice(0, max)
  const lastStop = Math.max(head.lastIndexOf('. '), head.lastIndexOf('.\n'))
  if (lastStop > max / 3) return head.slice(0, lastStop + 1).trim()
  return head.slice(0, head.lastIndexOf(' ')).trim() + '.'
}

function parseWikipediaUrl(url: string | null): { host: string; title: string } | null {
  if (!url) return null
  try {
    const parsed = new URL(url)
    if (!parsed.hostname.endsWith('.wikipedia.org')) return null
    const match = parsed.pathname.match(/^\/wiki\/(.+)$/)
    if (!match) return null
    return { host: parsed.hostname, title: decodeURIComponent(match[1]) }
  } catch {
    return null
  }
}

async function wikipediaQuery(host: string, params: Record<string, string>) {
  const query = new URLSearchParams({
    action: 'query',
    format: 'json',
    formatversion: '2',
    redirects: '1',
    ...params,
  })
  const res = await fetch(`https://${host}/w/api.php?${query}`, {
    headers: { 'User-Agent': WIKIPEDIA_USER_AGENT },
  })
  if (!res.ok) throw new Error(`Wikipedia ${host} answered ${res.status}`)
  const body = await res.json()
  return body?.query?.pages?.[0]
}

/// The intro of the article, in the language asked for. The stored URL may
/// point at another language edition (many Warsaw places only had a Polish
/// article when they were imported), so the inter-language link is followed.
async function wikipediaIntro(
  sourceUrl: string | null,
  lang: string,
): Promise<{ text: string; title: string; url: string } | null> {
  const article = parseWikipediaUrl(sourceUrl)
  if (!article) return null

  const wantedHost = `${lang}.wikipedia.org`
  let title = article.title

  if (article.host !== wantedHost) {
    const page = await wikipediaQuery(article.host, {
      prop: 'langlinks',
      lllang: lang,
      titles: article.title,
    })
    const linked = page?.langlinks?.[0]?.title
    if (!linked) return null
    title = linked
  }

  const page = await wikipediaQuery(wantedHost, {
    prop: 'extracts|info',
    inprop: 'url',
    exintro: '1',
    explaintext: '1',
    titles: title,
  })
  if (!page || page.missing || !page.extract) return null

  return { text: page.extract, title: page.title, url: page.fullurl }
}

// MARK: - Speech

class SpeechError extends Error {
  status: number
  constructor(status: number, message: string) {
    super(message)
    this.status = status
  }
}

async function synthesize(text: string): Promise<Uint8Array> {
  const res = await fetch(
    `https://api.elevenlabs.io/v1/text-to-speech/${VOICE_ID}?output_format=mp3_44100_128`,
    {
      method: 'POST',
      headers: {
        'xi-api-key': ELEVENLABS_API_KEY!,
        'Content-Type': 'application/json',
        Accept: 'audio/mpeg',
      },
      body: JSON.stringify({ text, model_id: MODEL_ID }),
    },
  )
  if (!res.ok) {
    const detail = (await res.text()).slice(0, 400)
    throw new SpeechError(res.status, `ElevenLabs ${res.status}: ${detail}`)
  }
  return new Uint8Array(await res.arrayBuffer())
}

// MARK: - Handler

Deno.serve(async (req: Request) => {
  if (req.method !== 'POST') return json({ error: 'Method not allowed' }, 405)

  const authHeader = req.headers.get('Authorization')
  if (!authHeader) return json({ error: 'Missing Authorization header' }, 401)

  // The anon key alone passes the gateway's JWT check; require a real session.
  const caller = createClient(SUPABASE_URL, ANON_KEY, {
    global: { headers: { Authorization: authHeader } },
    auth: { persistSession: false },
  })
  const { data: userData, error: userError } = await caller.auth.getUser()
  if (userError || !userData?.user) return json({ error: 'Not signed in' }, 401)

  let placeId: number
  let lang: string
  try {
    const body = await req.json()
    placeId = Number(body?.place_id)
    lang = typeof body?.lang === 'string' ? body.lang : 'en'
  } catch {
    return json({ error: 'Body must be JSON' }, 400)
  }
  if (!Number.isInteger(placeId) || placeId <= 0 || !/^[a-z]{2}$/.test(lang)) {
    return json({ error: 'place_id must be a positive integer and lang a two-letter code' }, 400)
  }

  const admin = createClient(SUPABASE_URL, SERVICE_ROLE_KEY, {
    auth: { persistSession: false },
  })
  const narrations = () => admin.from('place_narrations')

  const { data: row, error: readError } = await narrations()
    .select('*')
    .eq('place_id', placeId)
    .eq('lang', lang)
    .maybeSingle<NarrationRow>()
  if (readError) {
    console.error('place-narration read failed', placeId, lang, readError.message)
    return json({ status: 'failed', error: 'Could not read the narration' }, 500)
  }
  if (!row) return json({ status: 'unavailable' })

  // The common case: already recorded, and the text has not changed since.
  if (row.status === 'ready' && row.audio_path && row.script) {
    if ((await sha256(row.script.trim())) === row.voiced_hash) {
      return json({
        status: 'ready',
        audio_url: publicUrl(row.audio_path),
        script_source: row.script_source,
        attribution: row.attribution,
        source_url: row.source_url,
      })
    }
  }

  if (!ELEVENLABS_API_KEY) {
    return json({ status: 'failed', error: 'ELEVENLABS_API_KEY is not configured' }, 503)
  }

  if (
    row.status === 'failed' &&
    Date.now() - Date.parse(row.updated_at) < RETRY_AFTER_FAILURE_MS
  ) {
    return json({ status: 'failed', error: 'Recording failed a moment ago, try again shortly' }, 502)
  }

  // Claim the row. Only one request wins this update; the others are told to
  // come back, so a narration is never paid for twice.
  const staleBefore = new Date(Date.now() - STALE_GENERATION_MS).toISOString()
  const { data: claimed, error: claimError } = await narrations()
    .update({ status: 'generating', generating_since: new Date().toISOString(), error: null })
    .eq('place_id', placeId)
    .eq('lang', lang)
    .or(`status.neq.generating,generating_since.lt."${staleBefore}"`)
    .select('place_id')
  if (claimError) {
    console.error('place-narration claim failed', placeId, lang, claimError.message)
    return json({ status: 'failed', error: 'Could not start the recording' }, 500)
  }
  if (!claimed || claimed.length === 0) return json({ status: 'generating' })

  const fail = async (message: string, status: number) => {
    console.error('place-narration failed', placeId, lang, message)
    await narrations()
      .update({ status: 'failed', generating_since: null, error: message.slice(0, 500) })
      .eq('place_id', placeId)
      .eq('lang', lang)
    return json({ status: 'failed', error: message }, status)
  }

  try {
    // 1. Decide what to say.
    let script = row.script?.trim() ?? ''
    let sourceUrl = row.source_url
    let attribution = row.attribution

    if (!script && row.script_source === 'wikipedia') {
      const intro = await wikipediaIntro(row.source_url, lang).catch((error) => {
        console.warn('place-narration wikipedia lookup failed', placeId, String(error))
        return null
      })
      const cleaned = intro ? truncateAtSentence(cleanForSpeech(intro.text), MAX_WIKIPEDIA_CHARS) : ''

      if (intro && cleaned.length >= MIN_USEFUL_CHARS) {
        script = cleaned
        sourceUrl = intro.url
        attribution = `${intro.title} · Wikipedia (CC BY-SA)`
      } else if (lang === 'en') {
        // The summaries imported into `places` are English and already carry
        // their own credit line, so they make an honest, if short, fallback.
        const { data: place } = await admin
          .from('places')
          .select('summary, summary_attribution, summary_url')
          .eq('id', placeId)
          .maybeSingle()
        if (place?.summary) {
          script = cleanForSpeech(place.summary)
          sourceUrl = place.summary_url ?? sourceUrl
          attribution = place.summary_attribution ?? attribution
        }
      }
    }

    if (!script) {
      await narrations()
        .update({ status: 'failed', generating_since: null, error: 'No text to voice' })
        .eq('place_id', placeId)
        .eq('lang', lang)
      return json({ status: 'unavailable' })
    }

    // 2. Record it. The stored script stays whole; only what is spoken is capped.
    const spoken = truncateAtSentence(
      script,
      row.script_source === 'editorial' ? MAX_EDITORIAL_CHARS : MAX_WIKIPEDIA_CHARS,
    )
    const audio = await synthesize(spoken)

    // 3. Store it. The hash in the file name gives re-recorded audio a new URL,
    // so no cache anywhere keeps serving the old take.
    const hash = await sha256(script)
    const path = `${lang}/${placeId}-${hash.slice(0, 12)}.mp3`
    const { error: uploadError } = await admin.storage.from(BUCKET).upload(path, audio, {
      contentType: 'audio/mpeg',
      cacheControl: '31536000',
      upsert: true,
    })
    if (uploadError) return await fail(`Upload failed: ${uploadError.message}`, 500)

    const { error: saveError } = await narrations()
      .update({
        status: 'ready',
        script,
        source_url: sourceUrl,
        attribution,
        audio_path: path,
        voiced_hash: hash,
        voice_id: VOICE_ID,
        model_id: MODEL_ID,
        characters: spoken.length,
        generating_since: null,
        error: null,
      })
      .eq('place_id', placeId)
      .eq('lang', lang)
    if (saveError) return await fail(`Saving failed: ${saveError.message}`, 500)

    if (row.audio_path && row.audio_path !== path) {
      await admin.storage.from(BUCKET).remove([row.audio_path])
    }

    console.log('place-narration recorded', placeId, lang, `${spoken.length} chars`, `by ${userData.user.id}`)

    return json({
      status: 'ready',
      audio_url: publicUrl(path),
      script_source: row.script_source,
      attribution,
      source_url: sourceUrl,
    })
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error)
    return await fail(message, error instanceof SpeechError ? 502 : 500)
  }
})
