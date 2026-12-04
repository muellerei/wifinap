# Security

## Reporting a vulnerability

If you find something that could be used to attack wifinap or the Mac it runs on, please do not post it in a public issue. Use the private report instead: open the [Security tab](https://github.com/muellerei/wifinap/security) of the repository and choose "Report a vulnerability". Say what you found, which macOS version and Mac you saw it on, and how to reproduce it. A half-written report is welcome too.

I read every report. I cannot promise a time for the answer.

## What wifinap can and cannot do

wifinap runs as you, in your login session, with no administrator rights and no network connection. It switches Wi-Fi, Bluetooth and sound, and writes only to the places named in [What it can reach](README.md#what-it-can-reach). It also looks up a private Bluetooth function of macOS, which is described there and in [ADR 0003](docs/adr/0003-private-bluetooth-call-via-dlsym.md).

## Supported versions

The newest beta, the latest release on the [releases page](https://github.com/muellerei/wifinap/releases). Older versions are not patched.
