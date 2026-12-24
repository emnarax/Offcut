# Offcut

A photo editor for iPhone (iOS 17 or later). Everything runs on the phone. There is no AI, no account, no subscription, no ads and no network code.

## Get it on your iPhone from Windows

You need a free GitHub account, a Windows PC, a USB cable and an Apple ID.

**1. Build it on GitHub**

1. On github.com, create a new repository. A public one builds for free; a private one uses your free monthly minutes.
2. Choose "uploading an existing file" and drag in everything from this folder, including the `.github` folder. Commit.
3. Open the Actions tab and wait for "Build iPhone app" to turn green.
4. Open that run and download **Offcut** at the bottom. Unzip it to get `Offcut.ipa`.

If the run turns red, open it and copy the error lines from the summary. They say what needs fixing.

**2. Put it on your phone**

1. Install Sideloadly for Windows from its official site, sideloadly.io, and the Apple software it asks for.
2. Connect your iPhone by USB and tap Trust.
3. Drag `Offcut.ipa` into Sideloadly, enter your Apple ID and press Start. Sideloadly is a third-party tool, so consider using a spare Apple ID.
4. On the iPhone, turn on Settings > Privacy & Security > Developer Mode, then trust your Apple ID under Settings > General > VPN & Device Management.

With a free Apple ID the app stops opening after 7 days. Run step 3 again to refresh it, and do not delete the app first, because deleting it deletes your saved edits.

## If you get a Mac

Open `Offcut.xcodeproj` in Xcode 16 or later, choose your team under Signing & Capabilities, and press Run.

## Limits

- Photos open at up to 4096 pixels on the long side, in the sRGB color space.
- Photos only. There is no video editor.

## Code

- `Core`: the document model, color math, brushes, healing, reshape, selections. Plain Swift, no Apple frameworks.
- `Engine`: Core Image rendering, effects, text and shape drawing, image storage.
- `Editor`, `Home`: the screens.
