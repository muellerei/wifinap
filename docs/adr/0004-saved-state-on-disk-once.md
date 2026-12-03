# 0004: Write the saved state to disk once per lid close, before switching

## Context

To put things back, wifinap has to remember what was on. Two failure patterns are known from similar tools:

- **Overwriting.** Bluesnooze reads the state at every will-sleep notification. When the Mac sleeps twice before the restore (a dark wake in between), the second read finds everything already off and remembers "off". The restore then leaves Wi-Fi and Bluetooth off for good.
- **Switching on what was off.** Tools that switch on at every wake ignore what the user had switched off.

The lid message can also repeat. Measured on macOS 15.7.3: macOS sends "closed" again while the lid stays closed, for example when the power adapter is unplugged, and once more 150 to 160 ms before "opened". A saved state that is rewritten on every message would be overwritten the same way.

## Decision

The state is a JSON file, `state.json` in `~/Library/Application Support/wifinap`, written through a temporary file and `rename`.

- It is written once per lid close, before the first switch, and only when no active state exists. A second close without an open in between changes nothing, and neither does a repeated lid message. After that the file changes only for four reasons: a radio the user switched on by hand in clamshell mode is taken over (its `wasOn` becomes `false`), the restore, a sound entry that is put back later, and a restore cut short by sleep that mutes the sound again (the sound entries are written once more with `restored: false`, because the earlier step of the restore had already marked them as restored). A radio the user switched on by hand and nobody noticed stays on until the next close.
- Each radio entry holds `wasOn` as `true`, `false` or an explicit `null` (unknown, for example when the module could not be read). Only `true` is ever switched on. A radio that was off, or unknown, stays off, so no extra flag "switched off by us" is needed.
- After a restore the state is marked inactive and the radio entries are removed. A stale entry can then never steer a later lid open, which would switch on a radio the user had turned off in the meantime. Sound entries stay for up to ten minutes after the restore (`restoredAt`), so a Bluetooth headphone that reconnects late gets its volume back. The file is deleted once the last open sound entry is restored. Entries that expire after ten minutes without their device coming back stay in the file until the next lid close replaces it.
- At start with the lid open and an active state (after a crash or a restart), wifinap restores.
- A file that cannot be read, or has another `version` than 1, is logged and treated as no state. It is left alone and the next lid close overwrites it. `wifinap status` shows `saved: unreadable`.
- `uninstall` restores whatever is remembered, never switches anything off, and then deletes the file.

## Alternatives

- **`UserDefaults` for the state.** wifinap keeps its options there. For the state a file is better: the write is atomic, `status` and bug reports can read it, and deleting it is unambiguous.
- **A flag per radio, "switched off by wifinap".** That is what the `wasOn` value already says: `true` means wifinap switched it off and may switch it on.
- **Re-read the state at every sleep message.** The Bluesnooze pattern above.
- **Keep the state in memory only.** A crash or a restart with the lid closed would lose it, and the radios would stay off. With the state on disk, a test that killed the service one second after a lid close and then opened the lid ended with everything restored (launchd restarted the service within a second).

## Consequences

- One more file on disk, and a format with a version number. A different version is not migrated, only ignored.
- After a damaged file, nothing is switched on at the next lid open, because what was on is not known. The rule "switch on only what was surely on" holds there as well.
