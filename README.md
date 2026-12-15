# Vimmi Music for iOS

Website and downloads: https://gerchanisko.github.io/vimmi-music/ · Android version: https://github.com/gerchanisko/vimmi-music-android

(The project folder and target are still called DriftPlayer, the original working name.)

A dark iOS player (SwiftUI, iOS 26.1+, liquid glass) for YouTube Music. It
talks to YouTube Music straight from the phone (a Swift port of drift's
`ytmusic.rs`); no server and no third-party dependencies.

- **Home**: your playlists as shortcuts, recently played, and a "Mixed for you" radio row
- **Search**: songs / albums / artists / playlists, recent searches, endless song paging
- **Library**: Liked Songs and your playlists (create, rename, reorder, delete, import from a URL),
  stored on the phone in drift's `playlists.json` format; import/export it in Settings
- **Player**: mini player, full Now Playing (cover, seek bar, shuffle, repeat, queue with
  reorder/remove, AirPlay), radio from any song
- Background audio, lock screen and Control Center controls, headphone unplug pause,
  interruptions (calls, Siri)

## Layout

```
DriftPlayer/
  App/DriftPlayerApp.swift      app entry, wires the services
  Models/Models.swift           Track, collections, playlists
  Services/
    YTMusic.swift               InnerTube search/browse/radio + StreamResolver (AAC URLs)
    LocalLibrary.swift          playlists.json on the phone
    APIClient.swift             what the screens call (catalogue + library)
    PlayerService.swift         AVPlayer, queue, shuffle/repeat, audio session,
                                MPNowPlayingInfoCenter, MPRemoteCommandCenter
    LibraryStore.swift          playlists + likes cache, recently played
    ImagePipeline.swift         covers (YouTube thumbnails, black bars cut, squared)
  Views/                        SwiftUI screens
Config/Info.plist               background audio
Package.swift, xtool.yml        build from Linux with xtool
```

## Build and sideload

You need a Mac with **Xcode 26.1 or newer** and an iPhone on iOS 26.1+.

1. Open `DriftPlayer.xcodeproj`.
2. Select the **DriftPlayer** target → *Signing & Capabilities* → pick your
   *Team* (a free Apple ID works). If Xcode says the bundle id is taken,
   change `dev.gerchanisko.DriftPlayer` to something unique.
   *Background Modes → Audio* is already set through `Config/Info.plist`.
3. Plug in the iPhone, choose it as the run destination, press **Run**.
4. First time only: on the phone, *Settings → General → VPN & Device
   Management* → trust your developer certificate. iOS 16+ also needs
   *Settings → Privacy & Security → Developer Mode* turned on.

With a free Apple ID the app expires after 7 days; just run it from Xcode
again (your playlists stay).

## Build without a Mac (xtool)

On Linux: Swift 6.4, `usbmuxd`, `zip`, [xtool](https://github.com/xtool-org/xtool)
with the Darwin SDK (`xtool sdk install Xcode_27.1.xip`) and `xtool auth login`.
Then, with the iPhone on USB:

```
xtool dev build   # compile only
xtool dev         # build, sign, install
```

Asset catalogs are skipped there; the icon comes from `xtool.yml` and the
accent colour from `Theme`. A free Apple ID signature lasts 7 days: run
`xtool dev` again.

## How playback works

`StreamResolver` asks YouTube's player API (as the `VISIONOS` client, the one
drift uses through yt-dlp, with a visitor id from `sw.js_data`) for the
`itag 140` AAC stream and hands that URL to `AVPlayer`. URLs are cached until
just before they expire, the next song's is looked up in advance, and a
failed stream is looked up once more.

## License

GPL-3.0, see `LICENSE`. Based on [drift](https://github.com/socatlolmeow/drift) (GPL-3.0); the catalogue
client is a port of its `ytmusic.rs`. The Archivo Black font is under the SIL Open Font License.

Not affiliated with Google or YouTube.
