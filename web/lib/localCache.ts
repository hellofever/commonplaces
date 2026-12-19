// The last downloaded data, saved in this browser per account, so a reload (and the
// Home Screen app above all) can draw the map straight away and refresh in the
// background. Cleared on sign-out. Every read and write is best-effort: a full or
// unavailable localStorage just means the next load comes from the network.

const PREFIX = "cp:v1:";

function key(userId: string, name: string) {
  return `${PREFIX}${userId}:${name}`;
}

export function readCache<T>(userId: string, name: string): T | null {
  try {
    const raw = window.localStorage.getItem(key(userId, name));
    return raw === null ? null : (JSON.parse(raw) as T);
  } catch {
    return null;
  }
}

export function writeCache(userId: string, name: string, value: unknown) {
  try {
    window.localStorage.setItem(key(userId, name), JSON.stringify(value));
  } catch {
    // Quota exceeded or storage blocked: carry on without the saved copy.
  }
}

/** Removes every account's saved data (sign-out). */
export function clearAllCaches() {
  try {
    const keys: string[] = [];
    for (let i = 0; i < window.localStorage.length; i++) {
      const k = window.localStorage.key(i);
      if (k?.startsWith(PREFIX)) keys.push(k);
    }
    keys.forEach((k) => window.localStorage.removeItem(k));
  } catch {
    // Nothing to clear.
  }
}
