-- Per-account app settings that should follow the person across devices (phone, desktop,
-- iOS Home Screen web app -- which keeps its own localStorage, separate from Safari's).
-- Each column is nullable: null means "never set on any device yet", so the app falls
-- back to the device's own local value (and seeds it up) instead of a hardcoded default.
-- Device/screen-specific state (map camera, filters, list layout) deliberately stays out.
-- Same per-row ownership as sheet_column_prefs (0009), not the shared-list policy.
create table user_settings (
  user_id             uuid primary key references auth.users(id) on delete cascade,
  last_destination_id uuid references destinations(id) on delete set null,
  clustering_enabled  boolean,
  theme               text check (theme in ('light', 'dark', 'system')),
  updated_at          timestamptz not null default now()
);

create trigger user_settings_set_updated_at
  before update on user_settings
  for each row
  execute function set_updated_at(); -- reuses the trigger fn from 0001_init.sql

alter table user_settings enable row level security;

create policy "own settings" on user_settings
  for all using (auth.uid() = user_id) with check (auth.uid() = user_id);
