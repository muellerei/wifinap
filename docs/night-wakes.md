# Fewer night wakes

[Back to the README](../README.md)

This is a note for readers who want fewer wake-ups, not part of the tool. wifinap writes no power settings, needs no root, and does not stop the Mac from waking.

What it does is turn Wi-Fi and Bluetooth off before those wakes. On the Mac this was measured on (a MacBook Air with macOS 15.7.3), the power log showed 58 dark wakes (the Mac wakes for a short while with the display off and the lid closed, to run maintenance and let apps reach the network) in eight days, mostly hourly and 45 seconds long. During them, apps tried to reach the network, up to 949 attempts in one wake. Wi-Fi was off, switched by hand, and every attempt failed with "No network route".

## Start with `status`

`wifinap status` shows the last sleep of three hours or more: how many wakes there were and which were unusual, each with its time, type and reason (see [The last sleep](status.md#the-last-sleep)). That is the first look. For details of a wake, such as which process asked for it, read the power log around its time:

```bash
pmset -g log
```

The log goes back about a week (see below); `status` keeps only the last sleep.

## Ways to reduce them

Ways to reduce the wakes, from reading the system, the man page and third-party reports:

| Way | Effect | Cost | Rollback |
|---|---|---|---|
| Override of the `CoreSmartPowerNap` feature flag | Stopped the `CSPNEvaluation` requests here; the hourly wakes went on, from the Always-On Processor (see below). Others report the same on Sonoma 14 and macOS 26.1. | Needs root and a restart. Not documented or supported by Apple; an update may undo it. Side effects are unknown. | Delete the override file, restart |
| `pmset -a tcpkeepalive 0` | Others report it stops the two-hourly wakes of `mDNSResponder`. Probably no effect on the hourly ones (reports on Sonoma and macOS 26.1 saw them continue). Not tried here. | Needs root. May hurt Find My and connections kept alive in sleep. Not documented by Apple. | `pmset -a tcpkeepalive 1` |
| `pmset -a hibernatemode 25` | The kernel source shows it forces hibernation at every sleep on Apple silicon. Nobody has confirmed fewer wakes. Not tried here. | Needs root. Slower close and open, a memory image written at every sleep. | `pmset -a hibernatemode 3` |
| Location Services off (main switch) | No effect here: one night with the switch off had the same hourly wakes (see below). | Find My, Siri suggestions and every app that uses location stop working. Cannot be scheduled, only switched by hand. | Switch it back on; per-app permissions are kept |
| Time Machine automatic backups off, Contacts sync off | Less work in each wake, same number of wakes. Not tried here. | No automatic backups, no contacts sync | Switch them back on |

`powernap` and `womp` ("Wake for network access") were already `0` on this Mac and the wakes went on, so they do not help.

## The feature flag override

To set the feature flag override, copy `/System/Library/FeatureFlags/Domain/powerd.plist` to `/Library/Preferences/FeatureFlags/Domain/powerd.plist` (owner `root:wheel`, mode `0644`), change `Enabled` under `CoreSmartPowerNap` to `false`, and restart. To take it back, delete that file and restart. This was tried on macOS 15.7.3 only.

## Result on this Mac

macOS 15.7.3, as of 5 December 2026. `CSPNEvaluation` requests by `powerd` stopped once the override was set: 43 in the seven days before, none since. The hourly dark wakes did not stop, and there were not fewer of them: three nights on battery before the override had 0.9 to 1.2 dark wakes per hour of sleep, mostly `rtc/Maintenance` from `CSPNEvaluation`; three nights after it had 0.8 to 1.1, almost all from endpoint 40. Time awake in dark wakes stayed at about five minutes per night. They come from the Always-On Processor (`AOP.OutboxNotEmpty spu_queue_overflow_ep40`) about every 65 minutes. Behind endpoint 40 sits a sensor device named `cma`, read by `locationd`, and in the wake `locationd` empties its motion data buffer. That a full buffer is what triggers the wake is a guess. Turning Location Services off did not stop them: in a night with the main switch off, seven of eight dark wakes in eight hours came from endpoint 40 (the eighth was a maintenance wake right after a full wake), about every 65 minutes, and `locationd` kept writing motion samples in each of them.

No known switch (Power Nap, the flag, Location Services) stops these wakes. wifinap does not either, but it makes sure Wi-Fi and Bluetooth are off while they happen.

## Wake reasons seen on this Mac

The reasons that `pmset -g log` gave for wakes on the Mac above (macOS 15.7.3, as of 5 December 2026). Meanings are given only where they were traced; otherwise the cause is not known.

| Reason | What it was here |
|---|---|
| `AOP.OutboxNotEmpty spu_queue_overflow_ep40` | The hourly dark wake from the Always-On Processor, about every 65 minutes, about 45 seconds long (see above). Cause not known. |
| `rtc/Maintenance` | A maintenance dark wake. Before the override most were requested by `powerd` (`CSPNEvaluation`). After it, one was traced to `calaccessd`; the others were not traced. |
| `Notification` (`DarkWake to FullWake`) | A dark wake that turned into a full wake of 2 to 6 seconds with the lid closed. In one case a job of the user could not reach the network and posted a notification. In the others the sender was not traced. |
| `HID Activity` (in a line like `lid … HID Activity`) | Closing the lid woke the Mac at once. |

`pmset -g log` went back about seven days on this Mac: the log began on 28 November at 12:24 when it was read on 5 December. Older nights can no longer be checked, so copy the lines you need while they are there.

## A report from another Mac

[WakeMeUpBT](https://github.com/elmarbeckmann/WakeMeUpBT) describes a wake loop on a MacBook Pro with an M5 Pro chip and macOS 27: a dark wake with the reason `wifibt ... centauri` every 10 to 15 seconds. Switching Bluetooth off ended it there. This was not measured on the Mac wifinap was tried on, and it has not been tried with wifinap. To see whether your Mac has the same pattern, count the lines:

```bash
pmset -g log | grep -c centauri
```

A count of zero rules out only this pattern. On Macs other than the M5, the same report names `wifibt` or `bluetooth` as the reason, which you can count the same way.
