# App-data synchronization

Open **Settings → App → Data Sync** and enter a WebDAV directory URL, username, and password. Preserve the server directory's letter case. Use **Test Connection** to check directory access.

App data includes settings, favorites, history, cookies, and source files, but excludes local comic images. Comic archive backups and the online WebDAV library are configured separately.

**Local comics with subtitles:** Subtitle associations stay on the device. A regular CBZ export does not include external subtitles. To move a chapter, load the page manifest, match all subtitled pages, then use **Manage subtitles → Export chapter with subtitles**. After importing the CBZ on the new device, [load and save the subtitles](comic_subtitles.en.md) again.

## First use or upgrade

Export a local backup on each device and save a separate copy of the cloud backup. **Update all devices**: older clients can still upload stale data or delete a same-day backup. If an older device might have pending edits, open it offline, switch to manual sync and export its data before reconnecting.

For a new real-time or scheduled connection, select and confirm the initial transfer. Manual mode only saves settings. After an upgrade or a change to the account, directory or excluded fields, automatic sync pauses if there is no confirmed common snapshot. Choose a direction once on the Home sync card:

- **Upload** creates the latest cloud backup from this device. Choose this if it has the most complete copy or the cloud folder is empty.
- **Download** replaces local data with the cloud backup. Unsynced local edits will be lost. Check that the previous device uploaded successfully before switching devices.

Edits from different devices are not merged. Keep both copies until you decide which to use. If several cloud backups have the highest data version, move the other copies out of the sync folder before downloading the one you want.

## Modes

| Mode | When it runs |
|---|---|
| Manual | Confirm Upload or Download on Home |
| Real-time | Check at startup, on local changes and on resume, with at least 10 minutes between resume checks |
| Scheduled | Check every 5, 15, 30, 60, 180 or 360 minutes; defaults to 30 minutes |

Timers run only while the app process is running. Startup and resume catch up overdue checks. A manual transfer restarts the interval in any mode. Changing the mode or interval on an existing connection does not repeat the initial transfer. Clear the URL, username and password and save to disconnect.

## How automatic sync chooses a direction

The app checks the cloud first and compares both copies against the last confirmed sync. Only local changes trigger an upload. Only a newer cloud backup with no local edits triggers a download. If neither side changed, no new backup is written. Sync pauses if both copies changed, the version is uncertain or the last backup disappeared. A local edit during download stops the import. Edits during upload stay pending for the next check, as do pending changes after network failures.

Uploads use a separate `.venera` file and verify the contents by reading them back before cleanup. Existing archives and download redirects remain supported. On servers supporting safe deletion, the app tries to retain the latest 10 new-format snapshots. It leaves legacy archives, conflicting copies and files without a reliable identity alone. Check available space periodically if your provider does not support conditional deletion.
