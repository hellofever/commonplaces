"use client";

import { useEffect, useRef } from "react";
import { useTheme } from "next-themes";
import { getClusteringEnabled, setClusteringEnabled } from "@/lib/preferences";
import { saveUserSettings, type ThemeSetting, type UserSettings } from "@/lib/userSettings";

// Applies the account's clustering + appearance settings to this device once they've
// loaded (AppShell fetches them, and refetches when the app comes back to the
// foreground), and pushes later local changes back up. Fields the account has never had
// are seeded from this device, so the first device to open after this shipped decides.
// Last destination is handled in AppShell itself, alongside the rest of the destination
// bootstrap.
export function AccountSettingsSync({ settings }: { settings: UserSettings | null | undefined }) {
  const { theme, setTheme } = useTheme();
  // The theme value most recently applied from / saved to the account, so applying the
  // account's value doesn't immediately save it back, and a real change does.
  const syncedTheme = useRef<string | undefined>(undefined);

  // The settings object last applied, so one effect can tell "a fresh copy of the
  // account settings arrived" (apply it) from "the theme changed locally" (save it).
  const appliedSettings = useRef<UserSettings | null | undefined>(undefined);

  useEffect(() => {
    if (settings === undefined) return; // still loading

    if (appliedSettings.current !== settings) {
      appliedSettings.current = settings;
      const seed: Partial<UserSettings> = {};

      if (settings?.clusteringEnabled != null) {
        if (settings.clusteringEnabled !== getClusteringEnabled()) {
          setClusteringEnabled(settings.clusteringEnabled, { sync: false });
        }
      } else {
        seed.clusteringEnabled = getClusteringEnabled();
      }

      if (settings?.theme) {
        syncedTheme.current = settings.theme;
        if (settings.theme !== theme) setTheme(settings.theme);
      } else if (theme) {
        syncedTheme.current = theme;
        seed.theme = theme as ThemeSetting;
      }

      if (Object.keys(seed).length) void saveUserSettings(seed);
      return;
    }

    // Same settings as last time, so this run is a local theme change.
    if (!theme || theme === syncedTheme.current) return;
    syncedTheme.current = theme;
    void saveUserSettings({ theme: theme as ThemeSetting });
  }, [settings, theme, setTheme]);

  return null;
}
