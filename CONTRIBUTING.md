# Contributing to wifinap

Hey, thanks for stopping by. wifinap is a small helper for people who close the lid of their Mac and want Wi-Fi, Bluetooth and sound to follow. I keep it small on purpose, but that is a guide and not a rule: what makes it better is good ideas, and yours are welcome in any shape. An idea, a question, a bug report, a quick "works on my setup", a typo, a test on a Mac or a macOS version I don't have, some code. None of it has to be polished. Let's make it better together.

## Ways to help, no code needed

- **Tell me it works.** Even a short "works on my setup" helps, most of all on a macOS version other than 15.7.3 (macOS 13, 14, 26 and 27 have not been tried), on an Intel Mac, or with an unusual set of Bluetooth devices and displays.
- **Share an idea, even a half-baked one.** "It would be nice if…" is a perfectly good start. Tell me what you wanted to do and what got in the way, and we figure out the rest together.
- **Ask a question.** If the README confused you, that is useful to know: it means the README needs a better sentence.
- **Report a bug.** Say what you can: your macOS version, the Mac model, what you did with the lid, what `wifinap status` showed and what you expected. A half-filled report is welcome too. The log lines from `wifinap status` are the most useful thing to paste. They hold times, process IDs and error codes, and no device names or hardware addresses. Please look them over before you paste them anyway.
- **Fix a typo or a clumsy sentence.**

If you tried wifinap on your Mac, the "Works on my Mac" issue form asks for the few details that help most: Mac model, macOS version, the output of `wifinap status`, with or without an external monitor, and what worked. Fill in as much as you like. There is a form for bug reports too.

Open an [issue](https://github.com/muellerei/wifinap/issues) or start a [discussion](https://github.com/muellerei/wifinap/discussions), whichever feels natural. No need to pick the right place, I'll move it if it fits better elsewhere, and no need to ask first. Write in whatever language suits you. The repository is in English, so English is a plus where you can.

## Build and check

You need a Mac with the Command Line Tools (`xcode-select --install`) and Swift 6. From a clone:

```bash
make build     # swift build -c release, then codesign with an ad hoc signature to bind the Info.plist
make test      # swift test
```

With only the Command Line Tools and no Xcode, plain `swift test` cannot find the Testing framework. `make test` adds the search path when `xcode-select -p` points at the Command Line Tools. If you run `swift test` yourself, add it by hand:

```bash
swift test -Xswiftc -F -Xswiftc /Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -rpath -Xlinker /Library/Developer/CommandLineTools/Library/Developer/Frameworks
```

The tests do not touch your Wi-Fi, Bluetooth or sound. Stuck on a step? Tell me. I'd rather fix this page than have you struggle.

### Checking on real hardware

Some things only a real Mac can tell you: how long a switch takes, which notifications arrive when you close the lid, what a Bluetooth device does. For that there is a second program, `wifinap-probe`. It is built with the package and never installed:

```bash
swift build -c release
.build/release/wifinap-probe events                  # print lid and power notifications as they arrive
.build/release/wifinap-probe wifi read               # also: on, off
.build/release/wifinap-probe bluetooth read          # also: on, off
.build/release/wifinap-probe bluetooth check         # look the private Bluetooth functions up, call nothing
.build/release/wifinap-probe bluetooth auth          # read the Bluetooth permission, change nothing
.build/release/wifinap-probe audio list              # also: mute, restore
```

`events`, `bluetooth check`, `bluetooth auth` and the `read` and `list` forms only look. `on`, `off`, `mute` and `restore` really switch your radios and sound, so run them at a moment when that suits you. A bug report that says "the probe shows X on my Mac" is a good one.

## What makes a change easy to merge

A few things help a pull request go in smoothly. None of them is a hurdle, and none stands in the way of an idea:

- A test that fails without your change, so we both see it works. The decisions live in `Sources/WifinapCore` as plain functions, which are easy to test without a Mac doing anything.
- A line under `[Unreleased]` in `CHANGELOG.md` when behaviour changes.
- One thought per pull request, with a short subject line in English ("Restore sound when a headphone reconnects late").

The pull request form has a few short questions: what changes and why, which Mac and macOS you tried it on, and what you could not check. Answer what you can and skip the rest.

Not sure about any of it? Open the pull request anyway and we'll sort it out together. It doesn't need an issue first, and a change written with an AI tool is welcome too. Please run the checks and read the diff yourself before you send it.

## Things to talk about first

wifinap is small on purpose: it switches Wi-Fi, Bluetooth and sound when the lid moves, needs no administrator rights, and makes no network connections. If you have an idea that would change that, or make it a lot bigger (a menu bar icon, rules per network, power settings), tell me first. It doesn't mean the idea is unwelcome. A good idea can change my mind, so open an issue or a discussion and let's talk.

The Bluetooth switch uses a private macOS function, and the reasons are written down in [docs/adr](docs/adr). If you know a better way, I'd like to hear it.

If you find something that could be used to attack the tool, please don't post it in public. Use the repository's private security report instead (the Security tab, "Report a vulnerability").

## How we talk

Let's be kind to each other and assume good intent. Questions of any kind are welcome, and so is friendly disagreement. Unkind words, insults and personal attacks have no place here. I'll remove such comments and, if it comes to that, stop the person from writing here.

## What to expect

I read every issue and pull request, and I answer each one, starting with a thank you. I'm one person, so it can take a while. If your change goes in, I'll ask whether you'd like to be named, and then your name goes into its CHANGELOG entry and into the Thank you section below. Contributions are under the MIT license of the repository.

## Thank you

Everyone who helps and would like to be named is listed here. Thank you for helping us make wifinap better.
