import Foundation
import Supabase

let supabase = SupabaseClient(
    supabaseURL: Secrets.supabaseURL,
    supabaseKey: Secrets.supabaseKey,
    options: SupabaseClientOptions(
        // Opt in to supabase-swift's upcoming behaviour (and silence its warning):
        // always emit the stored session first, and let the app check expiry.
        auth: SupabaseClientOptions.AuthOptions(emitLocalSessionAsInitialSession: true)
    )
)
