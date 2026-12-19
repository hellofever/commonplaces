-- Cheap "has anything changed?" check for both apps, plus small tidy-ups.

-- 1. Changing a place's tags now counts as editing the place, so updated_at (and the
--    sync_state hash below) moves when only its tags change.
create or replace function replace_restaurant_tags(p_restaurant_id uuid, p_tag_ids uuid[])
returns void
language sql
security invoker
set search_path = public
as $$
  delete from restaurant_tags where restaurant_id = p_restaurant_id;
  insert into restaurant_tags (restaurant_id, tag_id)
    select p_restaurant_id, t from unnest(p_tag_ids) as t;
  update restaurants set updated_at = now() where id = p_restaurant_id;
$$;

-- 2. One small JSON answer the apps compare against what they last downloaded. Each
--    value is a hash, so adds, edits and deletes all change it:
--      places:       { "<destination id>": hash of (id, updated_at, photo count,
--                      listing checked_at) }
--      tags:         hash of every tag row
--      destinations: hash of every destination row
--      settings:     the caller's user_settings.updated_at (null if none)
--    A few hundred bytes, versus ~100 KB+ for a destination's places.
create or replace function sync_state()
returns jsonb
language sql
stable
security invoker
set search_path = public
as $$
  select jsonb_build_object(
    'places', coalesce((
      select jsonb_object_agg(destination_id, h)
      from (
        select r.destination_id,
               md5(string_agg(r.id::text || '@' || r.updated_at::text || '#' ||
                   coalesce((select count(*) from restaurant_photos p where p.restaurant_id = r.id), 0)::text || '!' ||
                   coalesce((select l.checked_at::text from restaurant_listings l where l.restaurant_id = r.id), ''),
                   ',' order by r.id)) as h
        from restaurants r
        group by r.destination_id
      ) s
    ), '{}'::jsonb),
    'tags', (select md5(coalesce(string_agg(t::text, ',' order by t.id), '')) from tags t),
    'destinations', (select md5(coalesce(string_agg(d::text, ',' order by d.id), '')) from destinations d),
    'settings', (select to_jsonb(u.updated_at) from user_settings u where u.user_id = auth.uid())
  );
$$;

revoke execute on function sync_state() from public, anon;
grant execute on function sync_state() to authenticated;

-- 3. Tidy: pin the trigger function's search path (Supabase security advisor).
alter function set_updated_at() set search_path = '';

-- 4. Tidy: allow all 14 Type hues the apps offer (lib/colorTokens.ts). The old check
--    only knew the first 9, so the 10th+ auto-picked Type colour failed to save.
alter table tags drop constraint tags_color_is_type_hue;
alter table tags add constraint tags_color_is_type_hue
  check (color is null or color in ('pink', 'red', 'amber', 'yellow', 'green', 'teal', 'cyan',
    'blue', 'purple', 'lime', 'indigo', 'magenta', 'brown', 'slate'));
