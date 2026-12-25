# Void

A menu bar app for macOS 14 and later. Drag a photo, video or link out of your browser, a black hole opens, and whatever you drop in is saved in its original quality.

## Download it

Get `Void.dmg` from the newest version on the [Releases page](https://github.com/soloiaros/void/releases), open it, and drop Void into the void. It runs on Apple silicon and Intel Macs.

Void isn't notarized by Apple yet, so macOS blocks it the first time. Open Void once, close the warning, then go to **System Settings > Privacy & Security** and click **Open Anyway**.

macOS sees every new version as a different app, so it asks for Screen Recording again after an update. If Void is already in that list but the hole stays flat, remove it with the minus button and allow it again.

Videos need `yt-dlp` and `ffmpeg`. Void finds them if Homebrew installed them:

    brew install yt-dlp ffmpeg

Void saves the sharpest version a site has. When that version is in a format your Mac can't play, such as VP9 from Instagram, Void converts it at the same size and marks it **Converted** in the dropdown.

## Build it

    scripts/build-app.sh
    open build/Void.app

## Tune the void

While Void is in beta, its dropdown has a **Shader tweaks (beta)** section with every setting of the black hole. Changes show at once and are kept after quitting. **Copy all** puts every value on the clipboard as JSON, together with the build it came from.

To make those values the new defaults, put them in `Sources/VoidCore/Tweaks.swift`. That list is the only place a setting is declared: the shader's `Tweaks` struct, the dropdown, the saved values and the copied text are all made from it. Colours are red, green and blue from 0 to 1 in Display P3.

To see copied values without opening the app, save them as a file:

    build/Void.app/Contents/MacOS/Void --render-still <screen.png> <out.png> <x> <y> <shadow radius> <time> <tweaks.json>

To leave beta, set `isBeta` to `false` in `Package.swift`. The section goes, and the void uses the defaults.

## Make the installer

    scripts/build-dmg.sh

This builds the app and `build/Void.dmg`. In its window the Applications folder is the void, drawn by the shader of that same build. If Void is opened from the .dmg, or for the first time from anywhere but Applications, it shows the same window with the void running and copies itself into Applications when it is dropped in.

## Publish a version

    scripts/release.sh 1.0-beta.2 notes.md

This runs the tests, builds `build/release/Void.dmg` for both kinds of Mac, checks that nothing private is in it, and publishes it on GitHub with the notes. It works from `main`, once that is pushed. `DRY_RUN=1` stops before publishing.

With a Developer ID certificate, and the .dmg notarized by Apple, macOS would open Void without the warning.

## Screen Recording

The void bends whatever is behind it, so it has to see the screen. Without Screen Recording it is only a flat black hole; everything else still works. The picture is used only while the void is open, and is never saved or sent.

macOS ties that permission to the app's signature. The build signs with the certificate whose fingerprint is in `.signing-identity`, so the permission survives rebuilds. Without that file the app is signed ad hoc and has to be allowed again after every build. `security find-identity -v -p codesigning` lists your certificates and their fingerprints; put the new one in the file when a certificate is renewed.

Anyone who has the signed app can read the certificate's name, which includes an email address. That is why `scripts/release.sh` never uses it.

## When a drop goes wrong

Beta builds note what happens during each drag: which browser it began in, whether it came close enough, and whether the drop arrived. They never note what was dragged. To read the last ten minutes:

    log show --last 10m --info --predicate 'subsystem == "app.void.mac"'

Firefox keeps the address of a dragged tab to itself, so Void can't open for one. Drag the icon in the address bar instead.

## Where things are

- `Sources/Void/VoidShader.swift`: the black hole (light bending, gas disk, ring)
- `Sources/VoidCore/Tweaks.swift`: every setting of the void, with its default and range
- `Sources/Void/VoidScene.swift`: how it opens, leans, swallows and closes
- `Sources/Void/ScreenBehind.swift`: the live picture of the screen it bends
- `Sources/Void/DragMonitor.swift`: notices drags that start in a browser
- `Sources/Void/InstallView.swift` and `scripts/dmg-layout.m`: the install window, live and in the .dmg
- `Sources/VoidCore`: finding the original file, downloading, naming, history
- `scripts/test.sh`: runs the tests
