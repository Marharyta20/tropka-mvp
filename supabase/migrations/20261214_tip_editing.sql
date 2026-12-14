-- Applied 2026-12-14 by hand in the Supabase SQL Editor (the functions contain DELETE, which
-- the connector cannot confirm from chat). Nothing is deleted by running this
-- file: DELETE only runs later, inside the functions, when an editor saves or
-- removes a tip in the app.
--
-- Tips are written in the app by editors (the same place_editors list). A
-- whole tip is saved in one call, so a failure half-way never leaves a tip
-- with some pages gone.

alter table public.tips
  add column if not exists created_by uuid references public.users(id) on delete set null,
  add column if not exists updated_by uuid references public.users(id) on delete set null;

-- p_pages: [{ "header": text, "body": text, "footer": text|null,
--             "image_url": text|null, "place_ids": [int, ...] }, ...]
create or replace function public.editor_save_tip(
  p_id           uuid,
  p_title        text,
  p_banner_url   text,
  p_is_published boolean,
  p_pages        jsonb
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid       uuid := auth.uid();
  v_tip_id  uuid := p_id;
  v_title   text := nullif(btrim(coalesce(p_title, '')), '');
  pg        record;
  v_page_id uuid;
begin
  if not public.is_place_editor() then
    raise exception 'Only editors can change tips' using errcode = '42501';
  end if;
  if v_title is null then
    raise exception 'A tip needs a title' using errcode = '22023';
  end if;
  if jsonb_typeof(coalesce(p_pages, '[]'::jsonb)) <> 'array' then
    raise exception 'Pages must be a list' using errcode = '22023';
  end if;
  if p_is_published and jsonb_array_length(coalesce(p_pages, '[]'::jsonb)) = 0 then
    raise exception 'A published tip needs at least one page' using errcode = '22023';
  end if;

  if v_tip_id is null then
    insert into public.tips (title, banner_url, is_published, created_by, updated_by)
    values (v_title, nullif(btrim(coalesce(p_banner_url, '')), ''), coalesce(p_is_published, false), uid, uid)
    returning id into v_tip_id;
  else
    update public.tips
       set title        = v_title,
           banner_url   = nullif(btrim(coalesce(p_banner_url, '')), ''),
           is_published = coalesce(p_is_published, false),
           updated_by   = uid
     where id = v_tip_id;
    if not found then
      raise exception 'No such tip' using errcode = 'P0002';
    end if;
    -- Pages are rewritten in full; their links go with them (on delete cascade).
    delete from public.tip_pages where tip_id = v_tip_id;
  end if;

  for pg in
    select value as page, ordinality - 1 as idx
    from jsonb_array_elements(coalesce(p_pages, '[]'::jsonb)) with ordinality
  loop
    insert into public.tip_pages (tip_id, order_index, header, body, footer, image_url)
    values (
      v_tip_id,
      pg.idx,
      nullif(btrim(coalesce(pg.page->>'header', '')), ''),
      nullif(btrim(coalesce(pg.page->>'body', '')), ''),
      nullif(btrim(coalesce(pg.page->>'footer', '')), ''),
      nullif(btrim(coalesce(pg.page->>'image_url', '')), '')
    )
    returning id into v_page_id;

    insert into public.tip_page_links (tip_page_id, place_id, position)
    select v_page_id, x.value::int, x.ordinality - 1
    from jsonb_array_elements_text(coalesce(pg.page->'place_ids', '[]'::jsonb)) with ordinality as x
    where exists (select 1 from public.places p where p.id = x.value::int);
  end loop;

  return v_tip_id;
end;
$$;

create or replace function public.editor_delete_tip(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not public.is_place_editor() then
    raise exception 'Only editors can delete tips' using errcode = '42501';
  end if;
  delete from public.tips where id = p_id;
end;
$$;

revoke execute on function public.editor_save_tip(uuid, text, text, boolean, jsonb) from public, anon;
revoke execute on function public.editor_delete_tip(uuid) from public, anon;
grant execute on function public.editor_save_tip(uuid, text, text, boolean, jsonb) to authenticated;
grant execute on function public.editor_delete_tip(uuid) to authenticated;

-- Tip images: uploads were open to every signed-in user. Editors only.
alter policy "Auth upload tips" on storage.objects
  with check (bucket_id = 'tips' and public.is_place_editor());

-- Unpublished tips (drafts) are visible to editors only.
alter policy "tips readable" on public.tips
  using (is_published or public.is_place_editor());
