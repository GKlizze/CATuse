<p align="center"><b>English</b> · <a href="README.uk.md">Українська</a></p>

<h1 align="center">CATuse</h1>
<p align="center">A cat that lives on your Mac. Or becomes your pointer.</p>

<p align="center">
  <a href="https://gklizze.github.io/CATuse/?lang=en"><img src="docs/media/preview-en.webp" width="860" alt="Trailer: the cat hunts yarn, knocks over a plant, becomes the pointer, gets painted and shows its bones"></a>
</p>
<p align="center"><a href="https://gklizze.github.io/CATuse/?lang=en"><b>Watch the trailer with sound</b></a></p>

<p align="center"><a href="https://github.com/GKlizze/CATuse/releases/latest/download/CATuse.dmg"><b>⬇ Download CATuse.dmg</b></a><br>
Free. macOS 14 or later, Apple Silicon and Intel.</p>

## Install

1. Download [CATuse.dmg](https://github.com/GKlizze/CATuse/releases/latest/download/CATuse.dmg), open it and drag the cat onto **Applications**.
2. Open CATuse. macOS says that it cannot check the app. Click **Done**.
3. Go to **System Settings → Privacy & Security**, scroll down to **Security** and click **Open Anyway** next to CATuse. Confirm with your password or Touch ID.
4. The cat walks in. From now on the app opens like any other.

The app has no paid Apple signature, so macOS asks you to decide once. The same with one command in Terminal:

```bash
xattr -dr com.apple.quarantine /Applications/CATuse.app
```

To remove it, quit CATuse and drag it from Applications to the Trash. Coats you painted are in `~/Library/Application Support/CATuse`.

## What it does

- **Lives its own life.** Walks, plays, eats, washes, sleeps in a box. It chases your pointer only when it feels like it. Stroke it with the pointer and it purrs; drag it and it hangs from your hand.
- **Or is your pointer.** Runs with the mouse, swats on a click, pulls when you drag, curls up when you scroll, spins when you shake the mouse, meows when you change the volume.
- **Things.** Yarn, a clockwork mouse, a bowl, a box, a scratching post, a plant. Drag them, throw them. A click fills the bowl and winds up the mouse.
- **Your own coat.** Paint right on the 3D cat with 18 natural fur colors, choose the eyes, or start from one of eight coats.
- **Sounds.** Meows, purring, paws and things, in four volumes. Silent while your microphone is on.
- **Two languages.** English and Ukrainian.

It asks for no permissions, uses no network and collects nothing.

## The menu and the window

The icon in the menu bar, or a right click on the cat, chooses between **Lives its own life** and **Instead of the pointer**. Everything else is in one window (**Open CATuse…**):

| Tab | What is there |
| --- | --- |
| **Editor** ⌘1 | Painting. Drag beside the cat to turn it, pinch to zoom. `B` brush, `E` eraser, `I` picker, `M` mirror, `[` `]` size, ⌘Z undo |
| **Mechanics** ⌘2 | All 26 actions from eight sides, frame by frame, with bones |
| **Settings** ⌘3 | Mode, coat, size, things, sounds, language, opening at login |

If the icon does not fit into the menu bar, open CATuse once more: the window appears.

## Build it yourself

Needs Xcode 16 or later.

```bash
git clone https://github.com/GKlizze/CATuse.git && cd CATuse && scripts/build-app.sh && open build/CATuse.app
```

- `swift test` runs the tests.
- `scripts/build-dmg.sh` makes the installer.
- `scripts/art.sh` rebuilds the model and the animations in Blender 5, `Art/sound.py` makes the sounds.
- `scripts/trailer.sh` films the trailer.

## How it works

Swift and Metal, no other libraries. The cat is a 3D model with 34 bones. [Motion matching](https://en.wikipedia.org/wiki/Motion_matching) searches a small library of movements for the one that fits what the cat is about to do. On top of it come procedural layers: paws that stay where they stand, a springy tail and ears, a gaze, breathing. The design notes are in [docs](docs/superpowers/specs/2026-12-24-cat-cursor-design.md) (in Ukrainian).

Hiding the system pointer uses a private macOS call, so the app cannot be in the App Store. When CATuse quits, the pointer comes back.

## Thanks

To [Cat cursor](https://cat-cursor-xi.vercel.app/) for the idea. The model, the animations and the sounds here were made from scratch.

## License

[MIT](LICENSE). It covers the code, the model, the animations and the sounds.
