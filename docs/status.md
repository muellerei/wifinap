# What `wifinap status` shows

[Back to the README](../README.md)

`wifinap status` prints `key: value` lines, an empty line, then the last ten log lines of the past 24 hours. It exits with 0 even when the service is not running.

| Line | Values |
|---|---|
| `version` | the version of the `wifinap` program you ran, for example `0.1.0-beta.2`, or `unknown` when that program carries no embedded `Info.plist`. `wifinap --version` prints the same value. It is the program you called, not necessarily the running service: after `brew upgrade` the service keeps running the old program until you run `wifinap install` again |
| `service` | `running` (a service holds the lock, also one started by hand with `wifinap run`) or `not running` |
| `old install` | appears only while the LaunchAgent plist of the identifier of 0.1.0-beta.1 is still in `~/Library/LaunchAgents`, as `old install: <identifier> LaunchAgent still present, run wifinap install`. Run `wifinap install` to move over; the line then disappears. Until then `config <key> <value>`, `pause` and `resume` change nothing and exit with 1, and `status` and `config` show the values the running old service uses |
| `lid` | `open`, `closed` or `unknown` |
| `wifi`, `bluetooth` | `on`, `off`, `missing` (no module, or no control function) or `unreadable`; see the notes below for what can follow in brackets |
| `saved` | `none`; `active since <time>, open audio entries: <n>` while the lid is closed; `inactive since <time>, …` after a restore while sound entries are still waiting (entries that expire after ten minutes stay until the next lid close); `unreadable (…)` for a damaged file or one from another version |
| `paused` | `no`, `until <time>` or `until resume` |
| `last sleep` | the last sleep of at least three hours, as `<start> to <end> (<h> h <min> min), wakes: <n>, unusual: <n>`; `none recorded` before there is one; `unreadable (…)` for a damaged file or one from another version. See [The last sleep](#the-last-sleep) |
| `unusual wake` | one line per unusual wake of that sleep, earliest first: `<time> <type> (<reason>)`. There can be several such lines, or none |
| `exemptClamshell`, `keepMuted`, `onlyOnBattery` | the options |

The key `last sleep` contains a space, and `unusual wake` can appear more than once, so do not read `status` as one unique key per line.

## Notes on the lines

### Bluetooth

When Bluetooth reads `missing`, the line says why. `bluetooth: missing (control function not found)` means the system no longer offers the private function wifinap uses to switch Bluetooth, so wifinap leaves Bluetooth alone; Wi-Fi and sound are still switched. `bluetooth: missing (unexpected answer from control function)` means the function exists but answered something wifinap does not know. In both cases, please open an issue with your macOS version.

When macOS has refused wifinap access to Bluetooth, the line reads `bluetooth: not authorized (denied)` (or `restricted`), followed by the place to allow it: System Settings > Privacy & Security > Bluetooth. wifinap then leaves Bluetooth alone; Wi-Fi and sound are still switched.

### Wi-Fi

The `wifi` line carries a note in brackets in two cases. `wifi: on (switching needs an administrator password)` means a system policy asks for an administrator password to switch Wi-Fi, so wifinap cannot switch it. `wifi: off (last switch failed: <domain> <code>)` names the error of the last Wi-Fi switch attempt in the log of the past 24 hours, if that attempt failed. A later attempt that worked clears it. Both notes can appear together.

## The last sleep

wifinap notes each sleep while the service runs and shows the last one that lasted at least three hours, so the night is there in the morning. A shorter sleep, such as a nap, does not replace it.

```text
last sleep: 2026-01-14T23:40:12+0100 to 2026-01-15T07:05:51+0100 (7 h 26 min), wakes: 7, unusual: 1
unusual wake: 2026-01-15T06:31:08+0100 Notification (AOP.OutboxNotEmpty spu_queue_overflow_ep40)
```

- **Start and end.** The sleep begins when the system announces sleep and ends when the lid opens or you wake the Mac. With the lid closed on an external display, a wake by the keyboard or mouse ends it too (see [Limits](limits.md)). The length is the time between the two moments, rounded to whole minutes, also across a change of summer time.
- **Wakes.** Every time the Mac woke during that sleep counts once. The wake that ends the sleep, you opening the lid, is not counted. After 200 wakes the count reads `200+`.
- **Unusual.** A wake is usual when it is one of these three, which were seen on the test Mac and which nothing here switches off:
  - the wake from the Always-On Processor with a reason containing `spu_queue_overflow_ep40`, about every 65 minutes (type `-`);
  - a `Maintenance` wake;
  - the wake that closing the lid causes on a Mac that is already asleep (type `HID Activity`, reason with the word `lid`).

  Every other wake is unusual. A full wake (type `Notification`) is always unusual, even with the reason above: it is the kind of wake behind which a sender could sometimes be found (see [Fewer night wakes](night-wakes.md)), and a line or two a night do no harm, because `status` shows them only when you ask. `unusual: 0` means there was none.
- **At most five** `unusual wake` lines are shown. More are counted in a last line, `unusual wake: … and <n> more`.
- **`incomplete (the service did not see all of it)`** ends the first line when the service was not running for part of the sleep, or could not read a wake time. Then `wakes: 0` does not mean a quiet night.
- The list of usual wakes comes from one Mac with Apple silicon (see [Limits](limits.md)). The verdict is worked out when `status` runs, not stored.
- The service writes a `notice` line to the log for each unusual wake, `unusual wake: <type> (<reason>)`, at most three per sleep; after that one line says that further ones are not logged. Usual wakes write nothing. A line for a wake whose type is still `-` waits until the next wake or the end of the sleep, because the type can arrive a moment later and turn it into a usual one, and the wake that ends the sleep is removed.
- When a sleep record cannot be trusted at the start of the service, the log says `sleep record dropped: <reason>`: the Mac restarted since the sleep began, or the sleep ended while the service was not running. The last sleep stays as it was.

### What to do about an unusual wake

Read the reason and the time, then look at that moment in the power log. [Fewer night wakes](night-wakes.md#start-with-status) says how. If the reason looks like a wake that is regular on your Mac and not on the test Mac, open an issue with the line, so that it can be added to the usual ones.

The record is the file `sleep.json` in `~/Library/Application Support/wifinap`. `wifinap uninstall` removes it.

## If Wi-Fi or Bluetooth stay off after you open the lid

1. Switch the radio on yourself: Wi-Fi in the menu bar or in Control Center, Bluetooth in Control Center or System Settings. wifinap never switches anything off while restoring, so what you switched on stays on (see [hand switching](limits.md)).
2. Run `wifinap status`. `service:` should say `running`. `saved:` says `none` when nothing is remembered, `active since <time>` when a lid close is remembered and not yet restored, and `inactive since <time>, open audio entries: n` when the radios are back and only sound is still waiting. `unreadable (…)` means the file is damaged or from another version and cannot be restored from. The table above lists every form. The `wifi` and `bluetooth` lines can carry a note (see above), and the last log lines show what wifinap switched and when.
3. Run `wifinap uninstall`. It stops the service, restores what is remembered, then removes the LaunchAgent and the remembered state. It never switches anything off. If nothing readable was remembered, there is nothing to restore and the radios stay as they are: switch them on by hand as in step 1. Install again with `wifinap install` when you want wifinap back.

## Times and the log

All times in `status` are in your local time with the offset, for example `2026-11-30T01:53:20+0100`. This holds for `saved:`, `paused:`, `last sleep:` and `unusual wake:`; the log lines keep the format of `log show`.

If the log of the past 24 hours holds no line of wifinap, the log part reads `(no protocol lines in the last 24 hours)`.

The log lines come from `/usr/bin/log show` for the subsystem `io.github.muellerei.wifinap`. If your account is not allowed to read them, `status` shows everything else and prints the command to run with `sudo`. The same lines are available by hand:

```bash
/usr/bin/log show --predicate 'subsystem == "io.github.muellerei.wifinap"' --last 1h
```
