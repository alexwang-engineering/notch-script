# NotchScript

A private teleprompter that pours out of the MacBook notch, next to the camera.
Personal project; the design, code and name are my own.

## What it does

- The prompter opens out of the notch: a drop falls, a stream follows, the body pours down and the text rises. With Reduce Motion on it only fades.
- Fixed-speed scrolling, with the reading line kept in the middle. Hovering the prompter pauses it; two-finger scroll moves the script.
- **Follow My Voice**: on-device speech recognition tracks the word you are on and scrolls to it. If the script's language has no on-device recogniser, it scrolls while you speak and waits when you stop (orange bars).
- **Hide from Screen Sharing**: the window is marked as not shareable (`NSWindow.sharingType = .none`).
- **Voice Glow Border**: the outline glows with the level of your voice.

## Shortcuts

| Keys | Action |
|---|---|
| ⌃⌥Space | Show / hide |
| ⌃⌥P | Pause / resume |
| ⌃⌥R | Back to the start |
| ⌃⌥↑ / ⌃⌥↓ | Faster / slower |

Everything else is in the NotchScript window, the Prompter menu and the menu bar icon.

## Build

Needs only the Xcode Command Line Tools, macOS 14+, Apple Silicon.

```sh
./build.sh           # build/NotchScript.app
./build.sh install   # also copies it to ~/Applications
```

`NotchScript --render <dir> <script.txt>` writes PNG previews of the stage without showing a window.
`--selftest <dir>` runs the real panel for 13 s and writes frames plus `report.json` (frame pacing, pause, voice matcher).
`--speechtest <audio> <out.json>` runs real on-device recognition on an audio file through the same matcher.

The icon is drawn by `scripts/make-icon.py`.

The app is ad-hoc signed, so macOS asks for microphone and speech-recognition permission again after each rebuild.
