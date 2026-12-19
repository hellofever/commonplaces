"use client";

import { useEffect, useState } from "react";
import { useRestaurantUI } from "./AppShell";

export function DataSyncSettings() {
  const { syncNow, lastSyncedAt } = useRestaurantUI();
  const [syncing, setSyncing] = useState(false);
  // Re-render every 30s so "x min ago" stays current.
  const [now, setNow] = useState(() => Date.now());
  useEffect(() => {
    const timer = setInterval(() => setNow(Date.now()), 30_000);
    return () => clearInterval(timer);
  }, []);

  async function handleSync() {
    setSyncing(true);
    try {
      await syncNow();
    } finally {
      setSyncing(false);
    }
  }

  return (
    <div className="flex flex-col gap-1.5">
      <span className="text-xs text-black/50 dark:text-white/50">Data sync</span>
      <button
        type="button"
        onClick={handleSync}
        disabled={syncing}
        className="w-fit rounded-full border border-black/15 px-3 py-1.5 text-xs font-medium text-black/70 disabled:opacity-50 dark:border-white/15 dark:text-white/70"
      >
        {syncing ? "Syncing…" : "Sync now"}
      </button>
      <span className="text-xs text-black/40 dark:text-white/40">
        {lastSyncedAt ? lastSyncedLabel(lastSyncedAt, now) : "Not synced yet"}
      </span>
    </div>
  );
}

// "Last synced 12 min ago · 19 Dec 2026, 1:52 pm"
export function lastSyncedLabel(at: Date, now: number = Date.now()): string {
  const minutes = Math.max(0, Math.floor((now - at.getTime()) / 60_000));
  const ago =
    minutes < 1
      ? "just now"
      : minutes < 60
        ? `${minutes} min ago`
        : minutes < 24 * 60
          ? `${Math.floor(minutes / 60)} hr ago`
          : `${Math.floor(minutes / (24 * 60))} d ago`;
  const stamp = at.toLocaleString(undefined, {
    day: "numeric",
    month: "short",
    year: "numeric",
    hour: "numeric",
    minute: "2-digit",
  });
  return `Last synced ${ago} · ${stamp}`;
}
