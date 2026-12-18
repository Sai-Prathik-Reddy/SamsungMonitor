# M7Volume

A lightweight (~600 KB), zero-dependency, native macOS menu bar app and floating TV remote for **Samsung Smart Monitors (M5, M7, M8, M9, Odyssey)** and **Samsung Tizen Smart TVs**.

Control your monitor's **actual hardware speaker volume** directly from your Mac's keyboard volume keys, scroll wheel, or a sleek floating remote UI — even when your Mac isn't connected via HDMI.

---

## Why This Exists

macOS disables native volume control over HDMI, and Samsung Smart Monitors (running Tizen OS) ignore standard HDMI DDC/CI volume commands. **M7Volume** solves this by talking directly to your Samsung display's built-in local network remote API (`wss://<local-ip>:8002`) so your Mac controls the monitor's real hardware volume—no software volume scaling, no paid apps, and completely in sync with your physical Samsung remote.

---

## Features

- **Native Mac Volume Keys:** Intercepts `Volume Up`, `Volume Down`, and `Mute` keys and hides macOS's blocked (🚫) volume overlay.
- **Smart HDMI Audio Detection:** Automatically activates when HDMI / Samsung audio is selected, and passes volume keys straight through when using MacBook speakers, AirPods, or USB audio.
- **Zero-Touch HDMI Auto-Connect & IP Recovery:** Detects HDMI plug/unplug automatically. If your router assigns the display a new DHCP IP, it silently rediscovers the display by device ID and reconnects while keeping your saved pairing token.
- **Full Floating TV Remote UI (Works Without HDMI):**
  - Open anytime from the menu bar (`Open TV Remote...` / `⌘R`) over Wi-Fi—even without an HDMI cable connected.
  - Direct **HDMI 1**, **HDMI 2**, and **Source** switching.
  - Circular **D-Pad** (Up / Down / Left / Right / OK) + **Mac keyboard navigation** (Arrow keys, Enter, Esc/Delete for Back, Space for Play/Pause) when the remote window is focused.
  - **Power**, **Wake (Wake-on-LAN)**, **Smart Hub (Home)**, **Settings**, **Exit**, **Volume Rocker**, **Media Playback**, **CH +/−**, and **Pin on Top**.
- **Menu Bar Scroll-Wheel Control:** Hover over the menu bar speaker icon and scroll up/down to change volume, or **Option-click** (or middle-click) to mute.
- **Volume Step Size (`1x` / `2x` / `3x`):** Jump faster across Samsung's 0–100 volume scale.
- **Auto Sleep & Wake with Mac:** Optionally puts the display into standby when your Mac sleeps and wakes it via Wake-on-LAN when your Mac wakes.
- **Ultra-Lite & Clean:** Pure Swift (`AppKit` + `SwiftUI`), ~600 KB total, no Dock icon, no background daemons, and a built-in 1-click uninstall option.

---

## Requirements

- **macOS 13 (Ventura) or later** (Apple Silicon & Intel supported)
- **Xcode Command Line Tools** (`xcode-select --install`) for building from source
- **Samsung Smart Monitor (M5/M7/M8/M9/Odyssey) or Samsung Tizen Smart TV (2016+)**
- Mac and Samsung display on the **same local Wi-Fi / LAN network**

---

## Quick Install (1 Command)

```zsh
git clone https://github.com/Sai-Prathik-Reddy/M7Volume.git
cd M7Volume
chmod +x build.sh
./build.sh --install
```

This compiles `M7Volume.app` natively for your Mac, installs it into `/Applications/M7Volume.app`, and launches it into your menu bar.

---

## First-Time Setup (2 Steps)

1. **Grant Accessibility Permission (for Mac Keyboard Volume Keys):**
   - Click the **speaker icon** in your top menu bar → click **⚠ Grant Accessibility Permission...**
   - In **System Settings → Privacy & Security → Accessibility** (or **Device Control and Data Access** on newer macOS), toggle **M7Volume** **ON**.
   - *(Optional: If you prefer not to grant Accessibility permission, the floating Remote UI and menu bar buttons still work without it.)*

2. **Pair with Your Samsung Display (One-Time):**
   - Click the **speaker icon** → **Setup & Advanced → Auto-Discover Samsung Display...**
   - *(Or select **Set Monitor IP...** using the IP shown on your display under `Settings → General → Network → Network Status`.)*
   - When your Samsung screen shows **"M7Volume wants to connect"**, press **Allow** once using your physical Samsung remote.
   - Your pairing token is saved locally—you won't be asked again.

3. *(Recommended)* Enable **Launch at Login** from the menu bar dropdown so M7Volume runs quietly in the background whenever you plug in your monitor.

---

## Security & Privacy

M7Volume is designed to be minimal, transparent, and strictly local:

- **No Open Inbound Ports:** M7Volume never opens a listening server or inbound TCP port on your Mac. All communication is strictly outbound to your display on your local LAN.
- **Private LAN Only:** Enforces RFC1918 / link-local IPv4 validation (`10.x.x.x`, `172.16–31.x.x`, `192.168.x.x`, `169.254.x.x`)—it will never connect to or send tokens to public internet addresses.
- **Scoped Self-Signed TLS:** Samsung's local WebSocket (`wss://<ip>:8002`) uses a self-signed certificate. M7Volume restricts self-signed certificate acceptance **strictly to your configured private LAN monitor IP** and rejects all other hosts.
- **Minimal Accessibility Scope:** The `CGEvent` tap only listens to system media-key events (`NX_SYSDEFINED` for Volume Up, Volume Down, and Mute). It never monitors regular typing, never reads screen content, and never collects analytics or telemetry.
- **100% Open Source:** All logic is in 5 small Swift files under `Sources/`—easy to audit in minutes.

---

## Troubleshooting

- **Monitor not found during Auto-Discover:** Ensure your Mac and Samsung display are on the same Wi-Fi/router (not Guest Wi-Fi with AP/Client Isolation, and not blocked by a full-tunnel VPN). You can always enter the IP manually via **Setup & Advanced → Set Monitor IP...**.
- **Volume keys don't respond after rebuilding from source:** Because locally built apps use ad-hoc signing, macOS may hold onto the previous build's Accessibility entry. Run `tccutil reset Accessibility com.local.M7Volume` and toggle **M7Volume** back on in System Settings (note: `./build.sh --install` does this automatically).
- **Wake-on-LAN doesn't wake the monitor:** Make sure **Power On with Mobile** / **IP Remote** is enabled in your Samsung display's `Settings → General → Network → Expert Settings`.

---

## Uninstall

Click the menu bar icon → **Setup & Advanced → Uninstall M7Volume...**

This cleanly disables Launch at Login, clears saved preferences and Accessibility permissions, moves `/Applications/M7Volume.app` to the Trash, and quits.

---

## License

MIT License — see [LICENSE](LICENSE).
