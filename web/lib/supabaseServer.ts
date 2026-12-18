import { createServerClient } from "@supabase/ssr";
import { cookies } from "next/headers";
import { supabaseAnonKey, supabaseUrl } from "./supabaseEnv";

// One client per request: the session lives in that request's cookies, so a shared
// module-level client would leak one user's session into another's request.
export async function createSupabaseServerClient() {
  const cookieStore = await cookies();
  return createServerClient(supabaseUrl, supabaseAnonKey, {
    cookies: {
      getAll: () => cookieStore.getAll(),
      setAll(cookiesToSet) {
        // Route handlers can write cookies, Server Components can't -- proxy.ts already
        // refreshes the session on every request, so a skipped write here is harmless.
        try {
          cookiesToSet.forEach(({ name, value, options }) => cookieStore.set(name, value, options));
        } catch {}
      },
    },
  });
}
