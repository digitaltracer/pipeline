# Plan: Google Calendar sign-in on the iPhone

23 December 2026. Asked for by the owner. Status: built, tested with stand-ins, and signed in for real on an iPhone.

## What the owner gets

On the iPhone, connect Google Calendar in the integrations settings, stay connected after closing the app, and get the same interview import as on the Mac. On the Mac nothing changes, except that a passing problem no longer signs them out.

## What was found by reading (check it, don't assume it)

1. `GoogleOAuthService.signIn()` has only a Mac branch. On the iPhone it throws "currently ships on macOS only". `GoogleSignIn` supports iOS with a presenting view controller.
2. `GoogleCalendarCredentialStore` still has the keychain bug fixed for AI keys in 360ef96: on a real iPhone the lookup with the unprefixed access group is refused with a missing entitlement, and read and delete throw instead of going on to the next lookup. The simulator skips that lookup, so it doesn't show there. AI keys saved and read back on the owner's phone with that fix.
3. `restorePreviousSession()` clears the saved credentials on any error. If restoring fails only because the device is offline or Google is busy, that signs the owner out, on the Mac as well.
4. The URL scheme and client id are in the iPhone build's Info.plist, and `PipelineApp.onOpenURL` already hands sign-in links to Google.

## To settle

- What the iPhone shows today under integrations and wherever else the calendar appears, and what has to change so it reads right there.
- Two devices: imported events, links to applications and written events sync through iCloud. With both the Mac and the iPhone connected, the same interview must not be imported twice, written to Google twice, or reminded about twice. Work out what happens now, and fix it if it goes wrong.
- When the iPhone syncs: launch and coming to the front, as now. Background refresh is not part of this.
- Whether the client id is one Google accepts for an iPhone app with this bundle id. Confirmed 2026-12-23 on a real iPhone: signed in, events synced, still connected after a restart. The old client id had been deleted by Google; the app now uses the iOS client of the Google Cloud project named Pipeline.

## Not in this

Background sync, other calendars, iPad layout, changing which scopes are asked for.

## Checks

- PipelineKit tests: the credential store on a refused lookup, for read, save and delete; a restore that fails offline keeps the credentials, and one Google rejects clears them; two devices importing the same event.
- All package tests, the Mac and iPhone simulator builds, and an unsigned iPhone build.
- UI tour: the iPhone integrations screen before and after connecting, with a stand-in account, light and dark. Look at the screenshots.
- Real sign-in on the owner's phone is done by the supervising session with the owner.

## Status, 23 December 2026

Built:

- **Sign-in.** The iPhone shows Google's page over the current screen. The four findings above were right and are fixed. Only Google's own `invalid_grant` answer, or a sign-in the SDK no longer has, disconnects a device; every other error keeps it. A keychain that can't be read doesn't count as a missing sign-in.
- **Connected is per device.** It comes from the credentials saved on the device, so a Mac connected before the update stays connected, also offline. The synced flag is set on a successful sign-in for older versions and never cleared. A device signed in with another Google account than the shared one doesn't sync until it is connected again there.
- **Disconnect** signs out this device and leaves access granted at Google. The screen says so.
- **Duplicates.** Rows two devices made for the same account, calendar, event or interview fold into the oldest one. Two interviews become one only when both were imports of the same event into the same application and the newer is untouched. A merge never contacts Google.
- **Writing to Google.** Pipeline chooses the ids of the events it creates, so a second device finds the first one's event. A taken id is reused only when the event carries Pipeline's tag for the same interview.
- **iPhone layout.** The account, calendar and review rows are stacked so they fit.

Known gaps:

- An interview edited on a device that isn't connected doesn't reach Google.
- If two devices already wrote two Google events for one interview, one stays behind in Google Calendar.
- An older version still crashes on duplicate rows, so update the Mac before connecting the iPhone.
- The Mac and the iPhone each show their own reminder, as for every other reminder.
- The Mac's Integrations screen was built but not looked at.
