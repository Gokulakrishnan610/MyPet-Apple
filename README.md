# NOVA for Mac and iPhone

A personal assistant with a desktop pet. The Mac app runs local models and automation. The iPhone app chats
on the device and controls the Mac over the same Wi-Fi.

**Where things stand and what is pending: [docs/STATUS.md](docs/STATUS.md)**

The Android and Windows apps are in [MyPet-Cross](https://github.com/Gokulakrishnan610/MyPet-Cross).

## Folders

| Folder | Contents |
|---|---|
| `Mac/` | Mac app (Swift): sources, tests, assets, browser worker, scripts |
| `iOS/` | iPhone app: `NOVA-iOS.xcodeproj`, `App/`, `Live/` (Live Activity extension) |
| `Shared/` | Swift code used by both apps |
| `docs/` | Status and planning documents |

## Build

| Platform | Needs | How (from the repository root) |
|---|---|---|
| Mac | Xcode command line tools, Node (browser worker), Ollama | `bash Mac/scripts/build.sh`, then open `Mac/build/NOVA.app` |
| iPhone | Xcode 27.2, iOS 26 or later | Open `iOS/NOVA-iOS.xcodeproj`, choose your own team for both targets, and use your own bundle identifiers |

## Test

`bash Mac/scripts/test-companion.sh` checks the Mac side of the phone connection.

More about the features: [Mac/README.md](Mac/README.md).
