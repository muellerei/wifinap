# 0001: Listen for the lid ourselves instead of using SleepWatcher

## Context

The trigger is the lid, not sleep. Three cases show the difference:

- With an external display attached, closing the lid does not put the Mac to sleep. Nothing sleep-based fires, and Wi-Fi stays on.
- A Mac that sleeps with the lid open (idle sleep) should keep its radios.
- A Mac that wakes for maintenance with the lid closed must not switch anything on.

macOS announces the lid to a program that registers for the notifications of the `IOPMrootDomain` power service (`kIOPMMessageClamshellStateChange`). Measured on macOS 15.7.3: closing the lid on battery delivers the lid message, `WillSleep` follows 151 ms later, and the Mac is asleep about five seconds after the lid message. Opening the lid delivers the lid message before the Mac wakes, 170 to 270 ms ahead of `HasPoweredOn`. In one test with an external display and the power adapter attached, the lid message arrived with `AppleClamshellCausesSleep` at 0 and the Mac stayed awake; pulling the adapter afterwards sent `WillSleep` 75 ms after a repeated lid message.

SleepWatcher is the usual base for scripts like this. Its source (version 2.2.1) does not contain the word "clamshell". It knows sleep, wake, display dimming, idle and the power adapter, and it runs a hook through `system()` inside the power callback, on its own run loop, before it acknowledges the sleep request. A hook that waits for a network therefore also holds back SleepWatcher's next event.

The scripts built on top of such tools (a published SleepWatcher guide, a menu bar app named SleepWatch) switch Wi-Fi and Bluetooth on at every wake, whatever their state was before the sleep. Someone who had switched Bluetooth off for the evening finds it on again.

## Decision

A small program of our own registers for the power notifications and the lid notifications of `IOPMrootDomain` and decides what to do itself. It is written in Swift: IOKit, CoreWLAN and CoreAudio are system frameworks that Swift calls directly, the Command Line Tools build it, and nothing needs installing to run it.

The decision logic is a plain function from an event and the current situation to a list of actions (`decide` in `WifinapCore`). It touches no system state, so its tests close and open the lid as often as they like.

## Alternatives

- **SleepWatcher with scripts.** Needs Homebrew, a service and two script files, and cannot see the lid. A lid-driven version would have to poll the registry, which costs wake-ups (not measured).
- **`NSWorkspace` notifications.** The did-wake notification means "fully awake", so a dark wake is excluded, which is useful. There is still no lid notification.
- **Hammerspoon.** An extra app that has to be running. Its caffeinate watcher has no lid constant and no dark wake constant.
- **Rust, Python, plain shell.** Switching the radios and the sound and registering for power notifications all go through macOS frameworks, so these languages would add bindings or a helper program in front of the same calls and gain nothing for this task.
- **`pmset` settings alone.** They change when the Mac wakes, not what is switched, and they need root.

## Consequences

- wifinap has its own code to maintain: the notification registration, the debounce of the repeated lid message (a lid close is held for 300 ms, because macOS sends one more "closed" message 150 to 160 ms before "opened"), and the radios.
- Nothing is needed at run time: no Homebrew package, no root.
- Because the lid message is not always sent (in one test, unplugging the adapter in clamshell mode sent none), `WillSleep` with the lid closed is a second way into the same "close" action. That fallback also covers the case above where `AppleClamshellCausesSleep` is 0 but the Mac sleeps anyway.
