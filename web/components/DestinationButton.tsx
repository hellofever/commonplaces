"use client";

import { useState } from "react";
import { CaretDown, MapPin } from "@phosphor-icons/react";
import { BottomSheet, ModalHeader } from "./BottomSheet";
import { DestinationPicker } from "./DestinationPicker";
import { useRestaurantUI } from "./AppShell";

// Desktop destination switcher: the button plus the picker sheet it opens. Self-contained
// so it can sit in the header (List/Sheet views) or float over the map (Map view) without
// threading open state between Header and MapView.
export function DestinationButton({ className }: { className: string }) {
  const { activeDestination } = useRestaurantUI();
  const [open, setOpen] = useState(false);
  return (
    <>
      <button
        onClick={() => setOpen(true)}
        className={`flex h-9 items-center gap-1.5 px-2.5 text-sm text-black/70 dark:text-white/70 ${className}`}
      >
        <MapPin size={14} />
        <span className="max-w-[9rem] truncate">{activeDestination?.name ?? "Destination"}</span>
        <CaretDown size={12} weight="bold" className="opacity-60" />
      </button>
      <BottomSheet open={open} onClose={() => setOpen(false)}>
        <ModalHeader
          title={<h2 className="text-lg">Destination</h2>}
          onClose={() => setOpen(false)}
          className="mb-4 pt-[env(safe-area-inset-top)] sm:pt-0"
        />
        <DestinationPicker onSelect={() => setOpen(false)} />
      </BottomSheet>
    </>
  );
}
