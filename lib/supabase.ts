import { createBrowserClient } from "@supabase/ssr";
import { supabaseAnonKey, supabaseUrl } from "./supabaseEnv";

// Cookie-backed (not localStorage) so proxy.ts and the API routes see the same session.
export const supabase = createBrowserClient(supabaseUrl, supabaseAnonKey);
