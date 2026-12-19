"use client";

import { useState } from "react";
import {
  businessStatusLabel,
  diffListing,
  LISTING_FIELD_LABELS,
  type ListingField,
  type ListingSnapshot,
} from "@/lib/listing";
import { fetchListing } from "@/lib/restaurants";

// Edit form: "Update from Google listing". Fetches the place's current listing (or
// starts from a pending update the background check already found), shows each field
// that differs from the form as old → new with a tick, and applies the ticked ones to
// the form. Saving the form then records the listing as reviewed.
export function ListingUpdatePanel({
  placeId,
  pending,
  current,
  onApply,
  onReviewed,
}: {
  placeId: string;
  pending: ListingSnapshot | null;
  current: ListingSnapshot;
  onApply: (fields: ListingField[], listing: ListingSnapshot) => void;
  onReviewed: (listing: ListingSnapshot) => void;
}) {
  // A change the background check already found shows straight away (the form
  // counts it as reviewed from the start).
  const [listing, setListing] = useState<ListingSnapshot | null>(pending);
  const [selected, setSelected] = useState<Set<ListingField>>(
    () => new Set(pending ? diffListing(current, pending) : [])
  );
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [applied, setApplied] = useState(false);

  const changes = listing ? diffListing(current, listing) : [];

  function show(next: ListingSnapshot) {
    setListing(next);
    setApplied(false);
    setSelected(new Set(diffListing(current, next)));
    onReviewed(next);
  }

  async function load() {
    setLoading(true);
    setError(null);
    try {
      show(await fetchListing(placeId));
    } catch (err) {
      setError(err instanceof Error ? err.message : "Couldn't load the Google listing.");
    } finally {
      setLoading(false);
    }
  }

  function toggle(field: ListingField) {
    setSelected((prev) => {
      const next = new Set(prev);
      if (next.has(field)) next.delete(field);
      else next.add(field);
      return next;
    });
  }

  const closedLabel = businessStatusLabel(listing?.business_status);

  return (
    <div className="flex flex-col gap-2 rounded-lg border border-black/10 p-3 text-sm dark:border-white/10">
      <div className="flex items-center justify-between gap-2">
        <span className="font-medium">{pending && !applied ? "Google listing changed" : "Google listing"}</span>
        <button
          type="button"
          onClick={load}
          disabled={loading}
          className="rounded-full border border-black/15 px-3 py-1 text-xs font-medium disabled:opacity-50 dark:border-white/15"
        >
          {loading ? "Checking…" : listing ? "Check again" : "Update from listing"}
        </button>
      </div>
      {error && <p className="text-red-600">{error}</p>}
      {closedLabel && <p className="font-medium text-red-600">Google lists this place as {closedLabel.toLowerCase()}.</p>}
      {listing && !applied && changes.length === 0 && (
        <p className="text-black/60 dark:text-white/60">Everything matches the listing.</p>
      )}
      {listing && applied && <p className="text-black/60 dark:text-white/60">Applied. Save to keep the changes.</p>}
      {listing && !applied && changes.length > 0 && (
        <>
          <ul className="flex flex-col gap-1.5">
            {changes
              .filter((f) => f !== "business_status")
              .map((field) => (
                <li key={field}>
                  <label className="flex items-start gap-2">
                    <input
                      type="checkbox"
                      checked={selected.has(field)}
                      onChange={() => toggle(field)}
                      className="mt-0.5"
                    />
                    <span className="min-w-0">
                      <span className="font-medium">{LISTING_FIELD_LABELS[field]}</span>
                      <span className="block break-words text-black/60 dark:text-white/60">
                        {describe(field, current)} → {describe(field, listing)}
                      </span>
                    </span>
                  </label>
                </li>
              ))}
          </ul>
          <button
            type="button"
            disabled={selected.size === 0}
            onClick={() => {
              onApply([...selected], listing);
              setApplied(true);
            }}
            className="self-start rounded-full bg-black px-3 py-1.5 text-xs font-medium text-white disabled:opacity-50 dark:bg-white dark:text-black"
          >
            Apply selected
          </button>
        </>
      )}
    </div>
  );
}

function describe(field: ListingField, s: ListingSnapshot): string {
  const none = "—";
  switch (field) {
    case "name":
      return s.name || none;
    case "address":
      return s.address || none;
    case "location":
      return s.lat != null && s.lng != null ? `${s.lat.toFixed(5)}, ${s.lng.toFixed(5)}` : none;
    case "phone":
      return s.phone || none;
    case "website":
      return s.website || none;
    case "price_level":
      return s.price_level ? "$".repeat(s.price_level) : none;
    case "opening_hours":
      return s.opening_hours?.length ? `${s.opening_hours.length} opening periods` : none;
    case "business_status":
      return businessStatusLabel(s.business_status) ?? "Open";
  }
}
