import { describe, expect, it } from "vitest";
import { getOpenStatus } from "./hours";
import type { OpeningPeriod } from "./types";

// 2026-12-14 is a Monday. Dates are built in local time, matching getOpenStatus's use
// of getDay/getHours, so these tests don't depend on the machine's time zone.
const at = (dayOffset: number, hour: number, minute = 0) =>
  new Date(2026, 11, 13 + dayOffset, hour, minute);

const period = (
  openDay: number,
  openHour: number,
  closeDay: number,
  closeHour: number,
  closeMinute = 0
): OpeningPeriod => ({
  open: { day: openDay, hour: openHour, minute: 0 },
  close: { day: closeDay, hour: closeHour, minute: closeMinute },
});

const weekdays9to5 = [1, 2, 3, 4, 5].map((d) => period(d, 9, d, 17));

describe("getOpenStatus", () => {
  it("reports unset hours", () => {
    expect(getOpenStatus(null, at(1, 12)).label).toBe("Hours not set");
    expect(getOpenStatus([], at(1, 12)).label).toBe("Hours not set");
  });

  it("treats a period without a close as 24 hours", () => {
    const status = getOpenStatus([{ open: { day: 0, hour: 0, minute: 0 } }], at(1, 12));
    expect(status.label).toBe("Open · 24 hours");
  });

  it("is open mid-period", () => {
    const status = getOpenStatus(weekdays9to5, at(1, 12));
    expect(status.label).toBe("Open · closes 5pm");
    expect(status.textClass).toContain("green");
  });

  it("is closing soon within 30 minutes of close", () => {
    expect(getOpenStatus(weekdays9to5, at(1, 16, 30)).label).toBe("Closing soon · 5pm");
    expect(getOpenStatus(weekdays9to5, at(1, 16, 29)).label).toBe("Open · closes 5pm");
  });

  it("treats the close minute as exclusive and the open minute as inclusive", () => {
    expect(getOpenStatus(weekdays9to5, at(1, 17)).label).toBe("Closed · opens Tue 9am");
    expect(getOpenStatus(weekdays9to5, at(1, 9)).label).toBe("Open · closes 5pm");
  });

  it("says opens today when the next opening is later the same day", () => {
    const status = getOpenStatus(weekdays9to5, at(1, 7));
    expect(status.label).toBe("Closed · opens 9am");
    expect(status.textClass).toContain("red");
  });

  it("names the day when the next opening is on another day", () => {
    expect(getOpenStatus(weekdays9to5, at(5, 18)).label).toBe("Closed · opens Mon 9am");
  });

  it("wraps from Saturday into the following week", () => {
    expect(getOpenStatus(weekdays9to5, at(6, 12)).label).toBe("Closed · opens Mon 9am");
  });

  it("handles a period that runs past midnight", () => {
    const lateNight = [period(5, 18, 6, 2)];
    expect(getOpenStatus(lateNight, at(6, 1, 45)).label).toBe("Closing soon · 2am");
    expect(getOpenStatus(lateNight, at(5, 23)).label).toBe("Open · closes 2am");
  });

  it("handles a period that wraps Saturday night into Sunday", () => {
    const satNight = [period(6, 20, 0, 3)];
    expect(getOpenStatus(satNight, at(7, 1)).label).toBe("Open · closes 3am");
    expect(getOpenStatus(satNight, at(0, 1)).label).toBe("Open · closes 3am");
  });

  it("formats minutes in the close time", () => {
    expect(getOpenStatus([period(1, 9, 1, 21, 30)], at(1, 12)).label).toBe(
      "Open · closes 9:30pm"
    );
  });

  it("formats noon and midnight", () => {
    expect(getOpenStatus([period(1, 9, 1, 12)], at(1, 10)).label).toBe("Open · closes 12pm");
    expect(getOpenStatus([period(1, 9, 2, 0)], at(1, 10)).label).toBe("Open · closes 12am");
  });
});
