// Fall back to placeholders so `next build` doesn't crash before .env.local is configured --
// the Supabase client constructors throw synchronously on an empty string, which would fail
// SSR of client components that import them. Real calls just fail gracefully at runtime instead.
export const supabaseUrl = process.env.NEXT_PUBLIC_SUPABASE_URL || "https://placeholder.supabase.co";
export const supabaseAnonKey = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY || "placeholder-anon-key";
