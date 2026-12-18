import Foundation

// Copy this file to Secrets.swift (git-ignored) and fill in the values from
// Supabase → Project Settings → API. Use the publishable (anon) key, never the service key.
enum Secrets {
    static let supabaseURL = URL(string: "https://YOUR-PROJECT.supabase.co")!
    // The deployed web app. Its /api/places routes proxy Google Places, so the
    // Places key stays on the server and never ships in the app.
    static let webBaseURL = URL(string: "https://YOUR-WEB-APP.vercel.app")!
    static let supabaseKey = ""
}
