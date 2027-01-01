# NotchScript

![macOS 14 or later, Apple silicon](https://img.shields.io/badge/macOS-14%2B%20%C2%B7%20Apple%20silicon-lightgrey.svg)
![Swift, AppKit](https://img.shields.io/badge/Swift-AppKit-orange.svg)
![On-device speech recognition](https://img.shields.io/badge/speech-on--device-6b4fbb.svg)

<img src="Resources/AppIcon.iconset/icon_256x256@2x.png" width="120" align="right" alt="NotchScript's icon">

A private teleprompter that pours out of the MacBook notch, next to the camera,
so your eyes stay close to the lens while you read. It can follow your voice,
and it can hide itself from screen sharing.

Personal project; the design, code and name are my own.

![The prompter opening out of the notch: a drop falls, a stream follows, the body pours down and the script rises into it](docs/opening.gif)

*The pictures of the prompter on this page are drawn by the app's own
`--render` mode from `sample-for-preview.txt`, over a plain grey background in
place of a desktop. The window screenshot is of the app running on macOS 27.*

## Highlights

- **Opens out of the notch.** A drop falls, a stream follows, the body pours
  down and the text rises. With Reduce Motion on, it only fades.
- **Reading line in the middle.** Fixed-speed scrolling keeps the line you are
  reading at the same height. Hovering the prompter pauses it; two-finger scroll
  moves the script.
- **Follow My Voice.** On-device speech recognition tracks the word you are on
  and scrolls to it. If the script's language has no on-device recogniser, it
  scrolls while you speak and waits when you stop.
- **Hide from Screen Sharing.** The window is marked as not shareable
  (`NSWindow.sharingType = .none`), so people on the call do not see it.
- **Colour Wave.** The coloured line along the bottom swells with the
  level of your voice.
- **Nothing leaves the Mac.** Scripts are plain `.txt` files in
  `~/Library/Application Support/NotchScript/Scripts`, and speech is
  recognised on the device.
- **And more in the window:** Memorise levels that hide more of the words,
  live captions of what the Mac is playing, Polish (an Apple Intelligence
  rewrite, ⇧⌘P), dictation into the script (⇧⌘D), a progress widget while
  presenting, showing the prompter when a camera turns on, and an auto-hide
  timer.

Follow My Voice is off until you turn it on; hiding from screen sharing is on
from the start.

## How it works

### Opening out of the notch

The prompter is one shape that changes over time: first a drop under the notch,
then a stream, then the full body, and finally the script fades in.

![Four moments of the opening: the notch alone, a thin stream with a glowing pool, the full dark body, and the prompter with the script](docs/opening-steps.jpg)

### Reading

The script is set large in a serif face, three lines at a time by default. The
top bar shows the time so far against the expected time, with pause, settings
and close.

![The prompter: three lines of the script in large serif type, a 0:00 / 0:18 timer at the top, and a coloured line along the bottom](docs/prompter.jpg)

At a fixed speed the reading line stays in the middle and the lines above fade
away as they pass:

![Fixed-speed scrolling: the line already read fades out at the top while the next three lines are in full white](docs/fixed-speed.jpg)

### Follow My Voice

When you speak, the matcher finds the word you are on in the script and scrolls
to it. The current word is lit in green, the timer dot turns green, and the line
along the bottom rises with your voice.

![Follow My Voice: the word "three" lit in green as it is spoken, the timer dot green and the coloured line swelling](docs/follow-voice.jpg)

`NotchScript --speechtest <audio> <out.json>` runs the real on-device recogniser
on an audio file through the same matcher, so the following can be checked
without a microphone.

### The NotchScript window

Scripts live in a sidebar with search. The editor counts words and estimates
how long the script takes aloud, and the panel on the right sets everything the
prompter does: follow my voice, speed, font, size, colour, right-to-left text,
width, the number of lines shown, Liquid Glass and the colour wave. A live
preview at the top shows the result.

![The NotchScript window: the scripts sidebar, the script editor with "90 words · under a minute aloud · 3 sections", and the settings panel with a live preview of the prompter](docs/main-window.jpg)

Opened with no script yet, the prompter says where to add one:

![The prompter with no script: "No script yet. Add one in the NotchScript window."](docs/no-script.jpg)

## Shortcuts

| Keys | Action |
|---|---|
| ⌃⌥Space | Show / hide |
| ⌃⌥P | Pause / resume |
| ⌃⌥R | Back to the start |
| ⌃⌥↑ / ⌃⌥↓ | Faster / slower |
| ⌃⌥← / ⌃⌥→ | Previous / next section |
| ⌃⌥M | Memorise: hide more words |
| ⌃⌥C | Live captions on or off |

All of them can be changed in Settings. While the prompter is showing and NotchScript is
the active app, Space pauses, ↑ / ↓ scroll a line, Page Up / Page Down a page, Home / End go to
the start or end, ← / → jump sections and Esc hides it, unless a text field, list or other control has the keyboard.

Everything else is in the NotchScript window, the Prompter menu and the menu bar
icon.

## Build

Needs only the Xcode Command Line Tools, macOS 14 or later and Apple silicon.

```sh
./build.sh           # build/NotchScript.app
./build.sh install   # also copies it to ~/Applications
```

The app is ad-hoc signed, so macOS asks for microphone and speech-recognition
permission again after each rebuild.

## Checking it

- `NotchScript --render <dir> <script.txt>` writes PNG pictures of the prompter
  without showing a window (the pictures on this page).
- `--selftest <dir>` runs the real panel for about 16 seconds and writes frames plus
  `report.json` with frame pacing, pause and voice-matcher results.
- `--speechtest <audio> <out.json>` runs real on-device recognition on an audio
  file through the same matcher.

The icon is drawn by `scripts/make-icon.py`.
