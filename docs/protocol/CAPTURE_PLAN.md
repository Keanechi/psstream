# Capture plan (M1)

Goal: record the official PS Remote Play app talking to your PS5, so we can write the spec from your
own traffic instead of other people's code. About 45 minutes in total.

## Setup (once)

1. Install Wireshark: `brew install --cask wireshark`. Open it once and allow the ChmodBPF helper so it can capture without sudo.
2. Install Sony's **PS Remote Play** app for Mac and sign in. Pair it with your PS5 once so it works normally.
3. On the PS5: Settings › System › Remote Play › **Enable Remote Play** on. Settings › System › Power Saving › Features Available in Rest Mode › **Stay Connected to the Internet** and **Enable Turning On PS5 from Network** on.
4. Find the PS5's IP (Settings › Network › Connection Status). Below it's `PS5_IP`.
5. Put the Mac on the same network as the PS5. Wired Ethernet is best; Wi-Fi works.
6. Find the capture interface: `ifconfig` or Wireshark's list (Wi-Fi is usually `en0`).

**Capture filter for every capture** (in Wireshark's capture options, not the display filter):

```
host PS5_IP or broadcast or multicast
```

Save each as `.pcapng` in `research/` with the name given below. Next to it, write a tiny
`research/<same-name>.md` with the clock times of what you did (for example "18:02:10 pressed Play").
Exact seconds make the analysis much faster.

**Privacy:** captures can contain your PSN account ID and tokens. They stay in `research/`, which git ignores.
Never attach them to a PR or issue. I only ever commit sanitised byte fixtures.

## The captures

| # | Name | Console state | What to do | Length | Answers |
|---|---|---|---|---|---|
| C1 | `YYYY-MM-DD_c1_discovery_on.pcapng` | On (home screen) | Start capture. Quit and reopen PS Remote Play, wait until it lists the PS5, do nothing else. | 60 s | D1, D2, D3, D5 |
| C2 | `…_c2_discovery_rest.pcapng` | Rest mode (orange light) | Same as C1. | 60 s | D2 |
| C3 | `…_c3_wake.pcapng` | Rest mode | Start capture, then start Remote Play from the app so it wakes the PS5. Stop once video appears. | until video | D4, S1 |
| C4 | `…_c4_pairing.pcapng` | On | On the PS5, under Settings › System › Remote Play, remove the Mac from the linked devices. Start capture. In the app, pair again. Note whether it asked for a code or used your PSN sign-in, and **write down the exact PS5 menu path** that shows the code (the Pair sheet copies it). | until paired | R1–R3, D4 |
| C5 | `…_c5_session_static.pcapng` | On, home screen | Start capture, connect, leave the PS5 home screen still for 60 s, then disconnect from the app's menu. | ~90 s | S1–S3, T1–T3, K1 |
| C6 | `…_c6_input.pcapng` | On, in a game or the home screen | Connected. Start capture. Wait 5 s, press **Cross** 5 times one second apart, wait 5 s, hold left stick fully right 3 s, wait 5 s, hold **R2** fully 3 s. Write the times. | ~40 s | I1 |
| C7 | `…_c7_rumble.pcapng` | In a game that rumbles (e.g. firing a weapon) | Connected with a controller on the Mac. Start capture, trigger rumble 3 times, write the times. | ~30 s | I3 |
| C8 | `…_c8_quality_720p30.pcapng` and `…_c8_quality_1080p60.pcapng` | On, in a game with motion | Set the app's video quality (Settings › Video Quality) to 720p / Standard frame rate, connect, capture 30 s of gameplay. Repeat at 1080p / High frame rate. | 30 s each | S2, T4 |
| C9 | `…_c9_dropout.pcapng` | Streaming a game | Start capture, after 10 s turn the Mac's Wi-Fi (or unplug Ethernet) off for 3 s, then back on. Keep capturing 20 s after the stream recovers or gives up. | ~40 s | S3, T2, T4 |

That's 10 files. If you only have 15 minutes, do **C1, C2, C3 and C5** first. They unblock M2 (discovery and wake).

## What I do with them

1. Read each capture's clear-text parts and packet sizes and timings, and turn them into `discovery.md`, `session.md` and so on, each fact citing its capture ID.
2. Build small sanitised byte fixtures (IPs and IDs replaced) for golden-packet unit tests in `Packages/RemotePlayKit/Tests/`.
3. Update the status table in `README.md` and close the `TODO(spec)` entries the captures answer.

Encrypted parts stay `unknown` until we decide how to handle the Risk section in `README.md`.

## When you're done

Tell me in the thread. If you'd rather I run the analysis on your Mac (the files never leave it), say so and I'll do it there with `tshark`.
