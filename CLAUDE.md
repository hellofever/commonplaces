# Commonplaces

A shared map of favourite restaurants for a small group (<5 people). One repo, two apps
on one Supabase backend.

## Layout

- `web/` — Next.js app, deployed to Vercel (Root Directory = `web`). Read `web/CLAUDE.md`
  before working there. Run everything from `web/`: `npm run dev`, `npm run build`,
  `npm run lint`, `npm test`. `.env.local` lives in `web/`.
- `ios/` — native SwiftUI + MapKit app. Xcode project `ios/commonplaces-ios.xcodeproj`,
  sources in `ios/commonplaces-ios/` (a synchronized folder group, so new files on disk
  appear in Xcode automatically). Uses the `supabase-swift` package via SPM. Talks to
  Supabase directly as a signed-in user, protected by the same RLS as the web app; it
  never holds the Google Places key. Secrets (`Secrets.swift`/`Secrets.xcconfig`) are
  git-ignored.
- `supabase/migrations/` — schema source of truth for both apps. Every schema change is a
  new `NNNN_*.sql` file here; never ad-hoc SQL against the project. RLS on every table.

## Workflow

- Never commit or push without explicit instruction, each time.
- Before pushing: check the diff for leaked secrets, RLS gaps and server-only keys
  reachable from client code.
- Never touch, print or commit `.env*` files or iOS secrets files.
- Don't install new packages (npm or SPM) without asking first.
- Always ask before deleting anything non-trivial.
- Prefer simple, boring solutions: this is a small app for <5 people.
