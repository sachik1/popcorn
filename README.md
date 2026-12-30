# Popcorn for iPhone

Open Popcorn.xcodeproj with Xcode 16 or newer and select the Popcorn target. Choose an iPhone simulator running iOS 17 or newer and press Command-R. For your own phone, add your Apple account in Xcode Settings, select your Personal Team under Signing & Capabilities, use a unique bundle identifier, then connect and select the iPhone. Enable Developer Mode on the phone if prompted.

The Supabase project is already configured. Database files document the installed schema. Do not run them again. The bundled client key is publishable. Keep service keys out of the client. Supabase Auth handles passwords. The iOS Keychain stores the refresh token. Internet is required to restore a session and write changes.

## First run checks

1. Launch with a fresh Keychain and expect Log in. Choose Create account and enter email, username and password. Use at least ten characters with a letter and number. The deployed popcorn-entry function creates accounts with immediate access. Email ownership is unverified. Sign in by username.
2. Send a request to an existing username or skip. Swipe right for favorites and left to pass. Continue saves the selection. Skip discards it. Interrupted setup resumes at the last saved step.
3. Friends opens first. Pull down to refresh. For You shows a weekly pick and genre matches. No shared ratings means an empty feed.
4. Set all five category sliders and rate a film with or without a note, bookmark a different one and relaunch. Verify Home opens and both changes persist. Tap the top right profile button to log out. Returning users with completed profiles bypass setup. Existing accounts without a username need to claim one once.
5. With two accounts, accept a request, save a rating and check Friends on the other account. New and edited ratings automatically share the overall score and optional review. Earlier private ratings remain private until edited. The open app checks for activity every 20 seconds. The feed loads up to 100 recent posts. Direct recommendations appear under the bell.

## Scope

The search catalog is bundled through 2023 and includes additional international titles. Add missing titles manually. Recommendations train a local logistic regression model from favorites and ratings using genre, cast and decade. Use For You to redo preferences. Movie Night uses invite-only Supabase rooms. Only data previously synced to Supabase is accessible across apps. Keep the old app until you have checked your library. Avoid concurrent edits from older clients. Pull down on Home to reload after a cloud conflict.

To check the build from Terminal on macOS with Xcode and an iOS simulator runtime installed, run the following in this folder.

    xcodebuild -project Popcorn.xcodeproj -scheme Popcorn -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build

## Administrator access

Use Authentication → Users for the account list. In SQL Editor, run the following as project owner for a private overview.

    select id, email, username, favorites, watchlist, friends from popcorn_private.accounts;

Only owners should have this access. Do not expose the private schema to the API. The account ID remains stable if the email changes. Database/accounts.sql and Database/popcorn-entry/index.ts are already deployed. The custom signup route auto-confirms emails. Do not use email confirmation status as proof of identity. The project-wide email setting still applies to older clients. Before public release, add bot protection and review rate limiting and recovery.

## Movie Night build

Use this build on both iPhones. All SQL migrations through ranking.sql are already installed. Do not run them again. Tests/room-and-rank.sql is an administrator smoke test with temporary accounts and a rollback.

1. On device A create a room in Movie Night. Share the popcornmovies://night/ invite privately. Anyone with the link and a Popcorn account can join until voting opens. On device B open it or paste the link or UUID into Movie Night, then tap Join. This uses an installed-app URL scheme, not an HTTPS universal link.
2. Check the usernames on both devices. The host starts voting. Each phone contributes predictions from its local model. The server combines ranked lists with positional points and chooses up to 15 movies. Swipe right or left, or tap Like or Pass. Everyone must finish. Resume the last room if interrupted. Rooms expire after 24 hours. The five highest like counts win, with predicted group order breaking ties.
3. Send a friend request from Home → Friends. Open the bell on the other phone. Clear hides a notification on that device without removing the request from Friends. Check that a new recommendation adds a dot. No iOS push permission is needed.
4. Save two equal overall scores, choose a poster, and check Rankings and the friend's view. Only newly saved ratings include category bars. Friends see your avatar. Private account email stays private.

Artwork links come from prust/wikipedia-movie-data on GitHub. Poster rights remain with their owners. Wikipedia lookup may send title and year when a link is missing or fails. Unavailable images use film title cards. Review artwork licensing before public distribution.

## Cinema edition

Swipe vertically in Home → Friends to see two reviews per screen. Use Full review for unabridged comments and spoiler controls. Tap the title or poster to open a movie, then tap the enlarge icon on its poster to view it full screen. The original poster sources remain unchanged. Missing artwork uses a custom title card.

On a simulator, try a short and a long review, a spoiler, the empty feed and larger text. Confirm that pulling down refreshes, tapping a username opens the friend profile, and switching to For You still shows the weekly pick. Verify a tied rating and Movie Night using the checklist above.
