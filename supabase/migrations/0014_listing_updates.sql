-- Google listing change tracking (both apps).
--
-- listing_snapshot: Google's data for the place as last seen and accepted (when the
--   place was added from Google, or when someone reviewed an update in the edit form).
--   Changes are measured against this, not against the place's own fields, so a
--   deliberate edit (e.g. a shortened name) never counts as a listing change.
--   Null for places added before this migration: their first check compares against
--   the place's own fields instead.
-- listing_update: Google's newer data when it differs from listing_snapshot; null when
--   there's nothing to review. The apps show a "Listing changed" pill while it's set.
-- listing_checked_at: when the listing was last fetched (apps re-check after 30 days).
--
-- Same shape in both jsonb columns:
--   { name, address, lat, lng, phone, website, price_level, opening_hours, business_status }
-- Covered by the existing restaurants RLS policies (authenticated read/update).
alter table restaurants
  add column listing_snapshot   jsonb,
  add column listing_update     jsonb,
  add column listing_checked_at timestamptz;
