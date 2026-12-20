# Managing Psyflow with a configuration profile

Psyflow reads one managed setting. Push it with any MDM (Jamf, Kandji, Mosyle, Intune,
Apple Business Essentials, …) or install the profile by hand.

| Key | Type | Effect |
|---|---|---|
| `secureMode` | Boolean | `true` turns Secure mode on and locks the switch, so people can't turn it off. |

Preference domain: `com.psyflow.app`

## What Secure mode does

- **Keeps no copy of what's said.** No recordings are saved, dictated text isn't written to
  History or the log, and History keeps only counts and timings.
- **Never uses the clipboard.** Text is typed into the focused field; if there's no field, or
  the window is a remote-desktop client, nothing is inserted and Psyflow says why.
- **Never contacts the Psyflow server.** Usage stats and the leaderboard are off and hidden;
  turning Secure mode on leaves the leaderboard and deletes what it held.
- **Doesn't check for updates on its own.** Update Psyflow through your own deployment.
- **Loads only models made in the US or an allied country.** Speech recognition (Cohere,
  Canada; Parakeet, NVIDIA, US) keeps working. AI cleanup offers IBM Granite (US) only: Granite
  4.0 Micro, H-Tiny, or H-Small on Macs with 32 GB or more. A model from any other maker, or a
  model file Psyflow didn't ship, isn't loaded; until a Granite model is installed, instant
  cleanup (fillers, numbers, dictionary, snippets) still runs. Every model file is pinned to an
  exact upstream version and checked against its SHA-256 before it's used.

People see a lock in the menu bar menu: "Secure mode (set by your organization)".

## Example profile

Change the two `PayloadUUID` values to new UUIDs (`uuidgen`) before you deploy.

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>PayloadContent</key>
  <array>
    <dict>
      <key>PayloadType</key><string>com.psyflow.app</string>
      <key>PayloadIdentifier</key><string>com.example.psyflow.settings</string>
      <key>PayloadUUID</key><string>00000000-0000-0000-0000-000000000001</string>
      <key>PayloadVersion</key><integer>1</integer>
      <key>secureMode</key><true/>
    </dict>
  </array>
  <key>PayloadDisplayName</key><string>Psyflow Secure mode</string>
  <key>PayloadIdentifier</key><string>com.example.psyflow</string>
  <key>PayloadScope</key><string>System</string>
  <key>PayloadType</key><string>Configuration</string>
  <key>PayloadUUID</key><string>00000000-0000-0000-0000-000000000002</string>
  <key>PayloadVersion</key><integer>1</integer>
</dict>
</plist>
```

To check it took effect on a Mac: `defaults read com.psyflow.app secureMode` prints `1`, and
Settings shows "Set by your organization" under Secure mode.

Secure mode limits what Psyflow keeps and sends; it isn't a certification. Your security team
decides how it fits your obligations.
