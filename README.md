# Proximity Sandbox

A first-person co-op test yard for 2-4 friends. Walk around, hear each other by distance, carry and throw things.
It's an early prototype: the actual game comes later.

## Install (Mac)

1. **[Download the app](https://github.com/Quisharoo/proximity-sandbox/releases/latest/download/ProximitySandbox.zip)** and double-click the zip if it doesn't unpack by itself.
2. Drag **Proximity Sandbox** into Applications and open it. macOS will block it, because the app isn't registered with Apple. Close the warning.
3. Open **System Settings > Privacy & Security**, scroll down and click **Open Anyway**. You only do this once per download.
4. When asked, allow the microphone.

Works on Apple silicon and Intel Macs with macOS 11 or later.

## Play

**Joining:** paste the invite code your friend sent you and press **Join**.

**Hosting:** press **Host a game**, click the invite code to copy it, and send it to your friends. Press **Start** when everyone is in. If macOS asks about finding devices on your local network, allow it: that's how the game reaches your router.

Wear headphones, or everyone will hear themselves echo.

| Key | Does |
|---|---|
| W A S D, mouse | Move, look |
| Shift / C / Space | Sprint / crouch / jump |
| E | Use, pick up, drop |
| Click | Throw |
| V (hold) | Talk |
| Esc | Mic, volume and mute settings |
| 0 | Debug tools |

**If something goes wrong**
- *Different versions:* everyone needs the same download. Get the latest one.
- *Game already started:* you can only join from the lobby. Ask the host to return to it.
- *No invite code when hosting:* your router wouldn't open a port. Let someone else host, or forward UDP port 24565 to your Mac.

An invite code contains the host's internet address, so send it privately. It only works while that person is hosting.

---

## Working on it

Needs [Godot 4.8](https://godotengine.org/download). Open `project.godot`, or run `./play_local.sh 3` to open three windows in one lobby.

`./build_mac.sh` makes the Mac app in `build/`. It needs Godot's export templates (Editor > Manage Export Templates).

## Where things are
| File | Job |
|---|---|
| `scripts/net.gd` | Host, join, lobby, start, leave, simulated lag. Swap `_make_host` / `_make_client` for Steam |
| `scripts/invite.gd` | Opens the router port, makes invite codes |
| `scripts/game.gd` | Host rules: movement checks, props, doors, teleport |
| `scripts/voice.gd` | Mic, codec, who hears whom, playback. `RANGE` and `hear_rule` are the design knobs |
| `scripts/events.gd` | `trigger` / `schedule` something for everyone; `noise` reports voices and impacts to the host |
| `scripts/player.gd` | First-person movement and body |
| `scripts/world.gd` | The test map. Replace freely |

## Adding an encounter
```gdscript
# host only
Events.schedule(5.0, "knock", Vector3(12, 1, -8))
Events.noise.connect(func(position, loudness, peer): pass)  # peer 0 = an object
# everyone
Events.fired.connect(func(event, position, data): pass)
```

## Tests
- `tests/smoke.sh`, or with a bad network: `tests/smoke.sh --lag=0.08 --loss=0.03`
- `tests/smoke.sh --soak=300`: four bots wander, talk and throw for 5 minutes
- `godot --headless --path . -s tests/codec.gd` and `tests/codes.gd`

## Trust model
The host decides everything except each player's own movement, which it checks for speed and teleporting. It does not check walls. Fine for friends, not for strangers competing.

Made with [Godot Engine](https://godotengine.org/license).
