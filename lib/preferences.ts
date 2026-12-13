import { useSyncExternalStore } from "react";
import { saveUserSettings } from "./userSettings";

// UI preferences, localStorage-backed per device. Clustering and the last destination
// are also synced to the signed-in account (lib/userSettings.ts, applied by
// components/AccountSettingsSync.tsx and AppShell) -- localStorage stays as this
// device's copy so the first paint never waits on the network.
// useSyncExternalStore (not a Context/Provider) so any component can read/write this
// without a wrapping provider, and every consumer re-renders together the moment one of
// them calls the setter -- same live-update requirement next-themes solves for
// Appearance, just without needing next-themes' own machinery for a single boolean.

const CLUSTERING_KEY = "commonplaces:map-clustering-enabled";

const listeners = new Set<() => void>();
let cachedClustering: boolean | null = null;

function readClustering(): boolean {
  const raw = window.localStorage.getItem(CLUSTERING_KEY);
  return raw === null ? true : raw === "1";
}

function subscribe(listener: () => void) {
  listeners.add(listener);
  return () => listeners.delete(listener);
}

function getClusteringSnapshot() {
  if (cachedClustering === null) cachedClustering = readClustering();
  return cachedClustering;
}

// Clustering defaults on for SSR/first paint -- matches the client default once
// localStorage is read, so there's no flash of markers un-clustering right after mount.
function getClusteringServerSnapshot() {
  return true;
}

// Writes this device's copy and, by default, the account setting too (see
// lib/userSettings.ts) -- pass sync: false when applying a value that just came *from*
// the account, so it isn't echoed straight back.
export function setClusteringEnabled(next: boolean, { sync = true }: { sync?: boolean } = {}) {
  cachedClustering = next;
  window.localStorage.setItem(CLUSTERING_KEY, next ? "1" : "0");
  listeners.forEach((listener) => listener());
  if (sync) void saveUserSettings({ clusteringEnabled: next });
}

export function getClusteringEnabled(): boolean {
  return getClusteringSnapshot();
}

const setClusteringSynced = (next: boolean) => setClusteringEnabled(next);

export function useClusteringEnabled(): [boolean, (next: boolean) => void] {
  const enabled = useSyncExternalStore(subscribe, getClusteringSnapshot, getClusteringServerSnapshot);
  return [enabled, setClusteringSynced];
}

// Last-active destination id, so a fresh sign-in/load lands back where you left off
// instead of always defaulting to the oldest destination. Plain get/set (no
// useSyncExternalStore hook) -- AppShell is the only consumer, and only to seed/persist
// activeDestinationId, nothing here needs to re-render on change.
const LAST_DESTINATION_KEY = "commonplaces:last-destination-id";

export function getLastDestinationId(): string | null {
  return window.localStorage.getItem(LAST_DESTINATION_KEY);
}

export function setLastDestinationId(id: string) {
  window.localStorage.setItem(LAST_DESTINATION_KEY, id);
}
