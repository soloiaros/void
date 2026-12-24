# Void

A menu bar app for macOS 14 and later. Drag a photo, video or link out of your browser, a black hole opens, and whatever you drop in is saved in its original quality.

## Run it

    scripts/build-app.sh
    open build/Void.app

Videos need `yt-dlp` and `ffmpeg`. Void finds them if Homebrew installed them:

    brew install yt-dlp ffmpeg

## Screen Recording

The void bends whatever is behind it, so it has to see the screen. Without Screen Recording it is only a flat black hole; everything else still works. The picture is used only while the void is open, and is never saved or sent.

macOS ties that permission to the app's signature. The build signs with the certificate whose fingerprint is in `.signing-identity`, so the permission survives rebuilds. Without that file the app is signed ad hoc and has to be allowed again after every build. `security find-identity -v -p codesigning` lists your certificates and their fingerprints; put the new one in the file when a certificate is renewed.

Anyone who has the signed app can read the certificate's name, which includes an email address. To give Void to other people, sign with a Developer ID certificate instead.

## Where things are

- `Sources/Void/VoidShader.swift`: the black hole (light bending, gas disk, ring)
- `Sources/Void/VoidScene.swift`: how it opens, leans, swallows and closes
- `Sources/Void/ScreenBehind.swift`: the live picture of the screen it bends
- `Sources/Void/DragMonitor.swift`: notices drags that start in a browser
- `Sources/VoidCore`: finding the original file, downloading, naming, history
- `scripts/test.sh`: runs the tests
