# MonoHabit for iOS

Native SwiftUI app for MonoHabit. It talks to the same backend as the web app
(`https://mono-habits.vercel.app`), so the account, habits and history are shared.

## Put it on your iPhone

1. Open `ios/MonoHabits.xcodeproj` in Xcode.
2. Plug in the iPhone (or use wireless debugging) and pick it as the run destination.
3. Press **Run** (⌘R). Signing is automatic with team `J5N9TMH745`; the App Group
   `group.com.daniellizardo.monohabits` (shared with the widget) is already registered.
4. First launch on the phone: *Settings → General → VPN & Device Management* → trust the developer
   (only if iOS asks).
5. Log in with your MonoHabit email and password.
6. Add the widget: long-press the home screen → **+** → MonoHabit → *Today's Habits*
   (tap habits right in the widget) or *Daily Progress* (lock screen).

Development builds signed with a paid developer account last a year; with a free account,
re-run from Xcode every 7 days. For "install and forget", use TestFlight:
*Product → Archive → Distribute App → TestFlight & App Store*.

## What's in it

| Screen | Notes |
|---|---|
| Today | Tap = done, swipe right = skip, swipe left = edit/archive, long-press = menu incl. **Stats & history**. Calendar button jumps to any past day. |
| Trends | Week / Month / Year with arrows to browse back. Current & best streak, completion, perfect days. Tap a day for details. |
| Wall | Milestone bricks. Tap a brick to set it current (shows on Today), complete, rename, delete. |
| Settings | Appearance (Auto/Light/Dark), heatmap palette, daily reminder, archived habits, CSV export/import, log out, reset. Long-press the version to point the app at another server. |

iOS-only extras over the web app:

- **Widgets**: interactive home-screen list (small/medium/large) + lock-screen progress.
- **Offline ticks**: ticks made without signal are kept and synced when you're back online
  (also from the widget).
- **No weekly logout**: the app asks for a 365-day token. Against an older backend
  (7-day tokens) it keeps the password in the Keychain to renew silently; once the
  backend issues long tokens, the password is no longer stored.
- **Weekday schedules**: e.g. Gym on Mon/Wed/Fri. Unscheduled habits move to a
  "Not scheduled today" section and don't count against the day (app + widget).
- **Reorder**: ↑↓ button on Today. Saved on the server (`PUT /api/habits/order`), or on
  the device until the backend with ordering is deployed.
- **Undo** after archiving a habit.
- **Inactive habits stay findable**: the server hides habits untouched for 30+ days;
  the app shows them in a collapsed "Inactive" section (tick one to bring it back).
- **Smart reminder**: says how many habits are left and is skipped once everything is done.
- **Per-habit stats**: streak (skipped days don't break it), best streak, rate, 20-week grid.
- **Local-time streaks**: computed on the phone, not in the server's UTC.
- **Siri & Shortcuts**: "Mark Workout done in MonoHabit" — also usable from the Action button.
- Haptics, true-black dark mode, German CSV headers/dates on import.

## Renaming the app

The name under the icon, in the widget and inside the app comes from one build setting:
`APP_DISPLAY_NAME` (project level, Debug + Release) in `MonoHabits.xcodeproj`. The App Store
name is set separately in App Store Connect. The bundle ID stays `com.daniellizardo.monohabits`.

## Shipping a build

`ios/AppStore/upload.sh` bumps the build number, archives, signs and uploads to App Store Connect
(TestFlight). Listing texts and screenshot plan: `ios/AppStore/metadata.md`. App Review demo
credentials live in `ios/AppStore/.review-account` (local only, git-ignored).

## Layout

```
ios/
  MonoHabits/          app target (App, Core, Design, Features/*, Debug)
  Shared/              compiled into app AND widget: API client, models, theme, fonts,
                       cache, keychain, offline queue, widget views + toggle intent
  MonoHabitsWidget/    widget extension (timeline provider, widget configurations)
  Config/              entitlements, widget Info.plist
  Tools/make_icon.swift  renders the app icon
```

The project uses Xcode's synchronized folders: drop a `.swift` file into one of the
folders above and it's part of the target, no project-file edits needed.

## Developing against a local backend

```sh
# repo root
npm install && npm run dev      # Express + SQLite on :3000
```

Debug builds accept launch arguments (Xcode → Scheme → Run → Arguments):

| Argument | Effect |
|---|---|
| `-api_base_url http://localhost:3000` | use the local server |
| `-debug_email you@x -debug_password …` | auto-login |
| `-debug_tab trends` | start on a tab (`today`, `trends`, `wall`, `settings`) |
| `-debug_signed_out YES` | start logged out |
| `-debug_widgets YES` | render the widgets in-app at real sizes |
| `-debug_stats_habit 1` | open the stats sheet of habit 1 |

None of these exist in Release builds.
