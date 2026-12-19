-- Google listing change tracking (both apps).
--
-- Kept in its own table rather than on restaurants so that checking a listing never
-- bumps restaurants.updated_at or fires a realtime event: "Check all listings" on a
-- big destination would otherwise make every open app re-download its places once per
-- check. Not added to the supabase_realtime publication for the same reason.
--
-- snapshot: Google's data for the place as last seen and accepted (when the place was
--   added from Google, or when someone reviewed an update in the edit form). Changes
--   are measured against this, not against the place's own fields, so a deliberate
--   edit (e.g. a shortened name) never counts as a listing change. Null until the
--   first accepted listing; the first check then compares against the place's fields.
-- pending: Google's newer data when it differs from snapshot; null when there's
--   nothing to review. The apps show a "Listing changed" pill while it's set.
-- checked_at: when the listing was last fetched (apps re-check after 30 days).
--
-- Same shape in both jsonb columns:
--   { name, address, lat, lng, phone, website, price_level, opening_hours, business_status }
create table restaurant_listings (
  restaurant_id uuid primary key references restaurants(id) on delete cascade,
  snapshot      jsonb,
  pending       jsonb,
  checked_at    timestamptz
);

alter table restaurant_listings enable row level security;

-- Same shared-list policy as restaurants (0001).
create policy "authenticated read" on restaurant_listings
  for select using (auth.role() = 'authenticated');
create policy "authenticated write" on restaurant_listings
  for all using (auth.role() = 'authenticated') with check (auth.role() = 'authenticated');
