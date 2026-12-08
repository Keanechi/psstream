# PSSTream

Stream your console to your iPhone, iPhone Duo, iPad or Mac. PSSTream is a clean Swift remote play client that works with PS5 and PS4 consoles.

Not affiliated with or endorsed by Sony Interactive Entertainment.

The code is free to read, build and use for personal, non-commercial purposes. Selling it, or charging for apps built from it, is not allowed. See [License](#license).

## Before you start

Please read this first, so there are no surprises:

- **You need a Mac.** Apple only lets you build iPhone and iPad apps with Xcode, and Xcode only runs on macOS.
- **No developer account? The app lasts 7 days.** A free Apple ID works, but apps installed with it stop opening after 7 days. Plug in and press Run again to get another 7 days. A free account is also limited to 3 of your own apps per device.
- **Paid Apple Developer account ($99/year): the app lasts a year.** Same steps, just pick your paid team in Xcode.
- **Don't want to build it at all?** Join the community and ask to be added to the beta list. See [Community](#community).

## What you need

| Item | Notes |
| --- | --- |
| PS5 (or PS4) | Remote Play turned on, same network as your device |
| iPhone, iPad or Mac | iOS, iPadOS or macOS 26 or later |
| A Mac with Xcode | Latest Xcode from the App Store, opened once to accept the licence |
| Homebrew + XcodeGen | `brew install xcodegen` |
| Apple ID | Free (7-day installs) or paid developer account (1-year installs) |
| Your PSN account ID | The long number tied to your PSN account, not your sign-in name. Needed once for pairing. See [Get your PSN account ID](#get-your-psn-account-id). |
| A controller (optional) | A DualSense or other Bluetooth controller. Touch controls work without one. |

## Build and install

### 1. Get the console ready

1. On the PS5, go to **Settings > System > Remote Play** and turn on **Enable Remote Play**.
2. Optional, so the app can wake the console: **Settings > System > Power Saving > Features Available in Rest Mode**, then turn on **Stay Connected to the Internet** and **Enable Turning On PS5 from Network**.
3. Note the console's IP address: **Settings > Network > Connection Status > View Connection Status** (for example `192.0.2.15`).

### 2. Build the app

```bash
git clone https://github.com/Keanechi/psstream.git
cd psstream
xcodegen generate
open PSSTream.xcodeproj
```

1. In Xcode, pick the **PSSTream-iOS** scheme (or **PSSTream-macOS** for a Mac).
2. Select the target, open **Signing & Capabilities** and choose your own team (your Apple ID).
3. Change the **Bundle Identifier** to something unique to you, like `com.yourname.psstream`. The default one belongs to the project owner and won't sign for you. Running `xcodegen generate` again resets it, so redo this step after that.
4. Plug in your iPhone (or pick it over Wi-Fi) and press **Run**.
5. First time only: on the iPhone, trust your developer profile in **Settings > General > VPN & Device Management**, and turn on **Developer Mode** if asked.
6. When the app asks for **Local Network** access, tap **Allow**. Without it the app can't see your console.

### 3. Add your console

- **Mac:** consoles on your network show up by themselves.
- **iPhone / iPad:** tap **Add console** and type the IP address from step 1. (Auto-discovery on iOS needs an Apple entitlement the app doesn't have yet.)

### Get your PSN account ID

Pairing needs your numeric PSN account ID once. PSSTream accepts either the long number (like `1234567890123456789`) or its 12-character Base64 form, so copy whichever the tool gives you. Pick one of these:

- **Quickest, no sign-in:** look it up by your Online ID (your PSN username) on a free lookup site such as [psnaccountid.com](https://psnaccountid.com/). You only type your public Online ID, never your password.
- **Sign in with Sony yourself:** run [psn-account-id](https://github.com/metalito/psn-account-id) (MIT, Windows/macOS/Linux). It opens Sony's own login page in your browser and shows your ID. Nothing goes through PSSTream or its developer.

Both are community tools, not made by PSSTream or Sony. PSSTream never asks for your PSN password.

### 4. Pair (once per device)

1. Tap your console. PSSTream shows the pairing screen.
2. Enter your numeric **PSN account ID**.
3. On the PS5, go to **Settings > System > Remote Play > Link Device** (some versions say Pair Device). It shows an 8-digit code.
4. Type the code into PSSTream. You'll see **Paired**, and the pairing is saved in your device's Keychain.

### 5. Play

1. Tap the console to connect. If it's in rest mode, double-tap to wake it.
2. Connect a controller over Bluetooth, or tap **Use touch controls** when the app offers it.
3. Open the stream menu from the pill at the top (or hold **Options + Create** on a controller) to change scaling, show stats or end the session.

## Tips

- **Use 5 GHz Wi-Fi** or a wired console. A wired console plus a 5 GHz phone is the sweet spot.
- **Defaults are 1080p, 60 fps, HEVC.** Change them in **Settings > Stream**.
- **iPhone Duo:** unfold for the big picture. The stream resizes live when you fold or unfold. Half-folded, video sits on top and touch controls on the bottom.
- **Build in Release for the smoothest stream.** Debug builds are much slower at processing packets. In Xcode: **Product > Scheme > Edit Scheme > Run > Build Configuration > Release**.

## Troubleshooting

| Problem | Fix |
| --- | --- |
| App stops opening after a week | Free Apple ID builds expire after 7 days. Press Run in Xcode again, or use a paid developer account. |
| Signing error in Xcode | Pick your own team and change the Bundle Identifier (step 2). |
| Console never shows up | Allow Local Network in **iOS Settings > PSSTream**. On iPhone, add it by IP. Check both are on the same network. |
| Pairing fails | Get a fresh 8-digit code and try again. The PSN account ID is the long number (or its Base64 form), not your sign-in name. |
| Remote Play stops responding | Restart the console, then connect again. |
| Choppy picture | Lower Quality to 720p or lower the bitrate. Move closer to the router or use 5 GHz. |
| Build errors | Pull the latest code, run `xcodegen generate` again, and update Xcode. Still stuck? Ask in the community or open an issue. |

## Community

The PSSTream community link is coming soon.

In there you can:

- **Learn to build it yourself.** Get help with Xcode, signing and pairing from people who've done it.
- **Join the beta list.** Not keen on building? Ask to be added to the TestFlight beta (and the App Store release, if and when it happens). No Mac or Xcode needed for that, and TestFlight builds last 90 days.

## License

PSSTream is **source-available** under the [PolyForm Noncommercial License 1.0.0](LICENSE).

- **You can:** read the code, build it, use it yourself, modify it, and share it for free, for any non-commercial purpose.
- **You can't:** sell it, charge for apps or services built from it, or use it in a commercial product.
- Want to use it commercially? Ask the owner first.

Third-party code keeps its own license: `Packages/RemotePlayKit/Sources/CSecp256k1` is [bitcoin-core/secp256k1](https://github.com/bitcoin-core/secp256k1) (MIT, see its `COPYING`).

## For developers

- Rules for contributors (human or AI): [CLAUDE.md](CLAUDE.md) and [CONTRIBUTING.md](CONTRIBUTING.md)
- Milestones: [docs/KICKOFF.md](docs/KICKOFF.md)
- UX spec: [docs/design/UX_SPEC.md](docs/design/UX_SPEC.md)
- Decisions: [docs/decisions/](docs/decisions/)

```bash
brew install xcodegen
scripts/test.sh            # swift test + iOS simulator build + macOS build
```

PSSTream is a clean-room implementation written from a prose protocol spec. It is not a port of any other Remote Play client. Never copy code from other Remote Play clients into this repo.
