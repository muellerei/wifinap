# How macOS sleep, the lid and the radios behave

[Back to the README](../README.md)

The facts about macOS that wifinap is built on, each with where it comes from. "Measured" means measured on one MacBook Air with macOS 15.7.3. "Documented" means an Apple page, a header in the macOS SDK, a man page, or kernel source. "Reported" means a third party said so and it was not checked here. Where something is not confirmed, the text says so. The decisions that follow from these facts are in the [ADRs](adr), and the way wifinap uses them is in the [design notes](design.md).

## The lid message comes before sleep, and before waking

macOS announces the lid to a program that registers for the notifications of the `IOPMrootDomain` power service. The message is `kIOPMMessageClamshellStateChange`, and the registry keys `AppleClamshellState` (lid closed) and `AppleClamshellCausesSleep` carry the state. The header says that if the change leads to sleep, the sleep begins "soon AFTER delivery of this message" (documented, `IOPM.h` in the SDK; kernel source: `IOPMrootDomain.cpp` in [xnu](https://github.com/apple-oss-distributions/xnu)).

Measured, lid closed on battery: the lid message arrives, the sleep notification (`WillSleep`) follows 151 ms later, and the Mac is asleep about five seconds after the lid message. Measured, lid opened: the lid message arrives before the Mac wakes, 170 to 270 ms ahead of `HasPoweredOn`. macOS also sends one more "closed" message 150 to 160 ms before "opened", and repeats "closed" when the power adapter is unplugged with the lid closed. In one test the lid message did not come at all when the adapter was unplugged in clamshell mode. See [ADR 0001](adr/0001-own-listener-not-sleepwatcher.md).

SleepWatcher 2.2.1 has no lid event: the word "clamshell" does not appear in its source (checked in the source).

## The "causes sleep" bit does not predict sleep

`AppleClamshellCausesSleep` says whether closing the lid puts the Mac to sleep, but it did not predict it. Measured, with an external display: on mains power the lid message came with the bit at 0 and the Mac stayed awake. After the adapter was pulled, the lid message came again with the bit still at 0, and `WillSleep` followed 75 ms later; the Mac slept. A later wake showed the bit at 1 and the Mac went back to sleep 0.8 s after. A second run on another day, with the adapter pulled, sent no second lid message at all and `WillSleep` came anyway.

Kernel source (checked in the `main` branch of xnu, which is newer than macOS 15): the Mac stays awake with the lid closed only with a display and input devices attached and the adapter plugged in, or while an assertion blocks sleep on lid close. wifinap therefore treats `WillSleep` with the lid closed as a second way into the same "close" ([ADR 0001](adr/0001-own-listener-not-sleepwatcher.md)).

## Confirming sleep, and how long macOS waits

`kIOMessageSystemWillSleep` cannot be refused. The header and Apple's [QA1340](https://developer.apple.com/library/archive/qa/qa1340/_index.html) say that the sleep goes ahead after a 30-second timeout if a program never calls `IOAllowPowerChange` (documented, not measured here). `IOCancelPowerChange` on this message is documented to report success while the system sleeps anyway. `kIOMessageCanSystemSleep`, which can be refused, is sent for idle sleep only, not when the lid closes.

Measured: the power log regularly shows the system waiting for clients before it sleeps, for example `com.apple.bluetooth.sleep is slow(1614 ms)`, and sleep notifications delayed by 400 to 1700 ms were normal.

wifinap does not use the 30 seconds. It confirms the sleep request as soon as its work is done and after two seconds at the latest ([design notes](design.md), "Time limits"). That limit is its own choice, not a macOS value.

## Dark wakes, Power Nap and the hourly wakes

A dark wake is a wake with the display off. Apple's developer relations (DTS) say that a dark wake is not "On": `kIOMessageSystemHasPoweredOn` does not come in it, and there is no public API to detect one (reported by Apple DTS on the [Apple Developer Forums](https://developer.apple.com/forums/thread/770517); kernel source agrees: `HasPoweredOn` is sent when graphics comes back, not in a dark wake). wifinap switches nothing on in a wake with the lid closed.

Measured over eight days: 58 dark wakes, mostly hourly and 45 seconds long, and none caused by Power Nap (`powernap` was 0). In one overnight log, `WillSleep` came again after a wake that turned into a full wake, but not after a pure dark wake. That is a few wakes on one Mac, not a general rule.

Where the hourly wakes come from, and what was tried against them, is in [Fewer night wakes](night-wakes.md). The short version: a feature flag stopped one kind of wake, the hourly ones from the Always-On Processor went on, and wifinap does not stop wakes.

## Wi-Fi: the radio and the service are different switches

`CWInterface.setPower(_:)` in CoreWLAN switches the Wi-Fi radio (documented, header in the SDK, available since macOS 10.6). Measured, started as a LaunchAgent: off took about 300 ms and on about 90 ms, without a permission prompt.

`networksetup -setnetworkserviceenabled Wi-Fi off` switches the network service, not the radio. The man page lists `-setairportpower` as the command for the radio (documented, man page on macOS 15.7.3). A packaged SleepWatcher variant uses the service switch, which leaves the radio on. wifinap uses CoreWLAN.

Not confirmed: whether a policy such as `requireAdministratorForPower` makes `setPower` fail. wifinap logs the error code and carries on; `wifinap status` shows the note. It has not been tried on a managed Mac.

## Bluetooth: no public switch

macOS has no documented call to switch the Bluetooth controller. CoreBluetooth reads the state and handles the permission; by the reports found it has no call to power the controller (reported, not verified further). `IOBluetooth.framework` exports `IOBluetoothPreferenceGetControllerPowerState` and `IOBluetoothPreferenceSetControllerPowerState` without a header. [blueutil](https://github.com/toy/blueutil), Bluesnooze and [LidGuard](https://github.com/adipascu/LidGuard) use them. See [ADR 0003](adr/0003-private-bluetooth-call-via-dlsym.md).

Measured on macOS 15.7.3:

- The controller applies a change asynchronously. Reading the state right after the call shows the old value, and a process that ends within 50 ms never delivers the change. With a test program, switching off took about 70 to 150 ms and switching on 450 to 550 ms until the read-back matched; in the installed service, off took about 50 ms.
- The first Bluetooth access in a fresh process took 3092 ms once, as a LaunchAgent; later calls took under 10 ms.
- The private function works from a terminal and from a LaunchAgent, with no permission prompt.

Reported, not reproduced: Bluesnooze reports on macOS 12 to 14 that the set call can fail silently, so every switch has to be read back. LidGuard's README says that `blueutil` hangs forever when started from a LaunchAgent, because the permission prompt cannot appear there. The direct call did not hang in the same setting here; `blueutil` itself was not run under launchd.

Reading the permission with `CBManager.authorization` is a class property: no manager is created and no window opens. Measured from a terminal: `allowedAlways`, which is the permission of the terminal, not of wifinap. What the value is for the installed service on macOS versions other than 15.7.3 has not been measured.

## Signature, code hash and the embedded `Info.plist`

A program that is not an app bundle has no `Info.plist`. wifinap embeds one in the executable (linker option `-sectcreate __TEXT __info_plist`), with the Bluetooth usage text `NSBluetoothAlwaysUsageDescription`. Reported: on macOS 26.7.1 the system ends a freshly built Bluesnooze at the first Bluetooth switch when that text is missing ([Bluesnooze issue 61](https://github.com/odlp/bluesnooze/issues/61)). Not confirmed: whether macOS 26 reads the embedded plist of a bare program for this purpose. Only a Mac running macOS 26 can show it.

Measured: the linker only embeds the plist. `codesign -dvv` on a fresh build showed `Info.plist=not bound`. Signing again with an ad hoc signature (`codesign --force -s -`) binds it: `codesign -dvv` shows `Info.plist entries=` and `Identifier=io.github.muellerei.wifinap`. An ad hoc signature gives the designated requirement `cdhash`, the hash of the code, so every build is a different program to macOS and a permission given to one build does not carry over to the next. LidGuard's README reports the same for its builds. See the addendum to [ADR 0002](adr/0002-bare-binary-with-embedded-info-plist.md).

## Replacing a running program file

On Apple silicon the kernel ends a process whose program file is overwritten in place. This is known behavior and was not measured here. `make install` therefore copies the new program next to the old one and replaces it with `mv`, which swaps the directory entry instead of rewriting the file.

## LaunchAgent, not LaunchDaemon

A LaunchAgent runs in the user's login session; a LaunchDaemon runs as root without one. wifinap runs as an agent (`LimitLoadToSessionType` `Aqua`, so only in the graphical session): it has to start at login and switch Bluetooth. Measured: Wi-Fi, Bluetooth and sound switching all worked from an agent. Derived, not measured: a daemon cannot get the Bluetooth permission because it has no login session. The README lists what the service can reach ([What it can reach](../README.md#what-it-can-reach)), and the reasons for the form are in [ADR 0002](adr/0002-bare-binary-with-embedded-info-plist.md).

## Sound: physical and virtual devices

CoreAudio reports a transport type per output device. Measured: the built-in speaker reports the built-in transport (`0x626c746e`), and BlackHole and a conferencing app's driver report the virtual transport (`0x76697274`). wifinap mutes and remembers only physical outputs and leaves virtual and aggregate devices alone.

Mute is the property `kAudioDevicePropertyMute`, and the volume is the virtual main volume (`kAudioHardwareServiceDeviceProperty_VirtualMainVolume`, found only with `import AudioToolbox`). On the built-in speaker of the test Mac both were settable (measured, read-only check). The speaker has no volume per channel.

When Bluetooth goes off, a Bluetooth headphone disappears from the device list and the speakers become the output (derived from the API; the headphone test is consistent with it: the speaker's values were put back at the open, and the headphone's own values after it reconnected 27 seconds later). That is why wifinap mutes the sound before it switches Bluetooth, and why it keeps mute state and volume per device and not for "the default output". After a restore it keeps an entry for ten minutes, so a headphone that reconnects late gets its sound back.
