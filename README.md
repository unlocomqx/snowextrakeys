# snowcamreset

macOS helper that recenters the SnowRunner camera (look straight ahead) on a hotkey.

SnowRunner mods are XML/assets only, so this runs outside the game. It records mouse-look
movement while the game (CrossOver / Whisky / GPTK) is focused, and on hotkey sends the
opposite movement to bring the view back to center.

## Build

```sh
swift build -c release
.build/release/snowcamreset -v
```

Grant **Accessibility** (and, if asked, **Input Monitoring**) to your terminal or the binary in
System Settings > Privacy & Security.

## Use

- `` ` `` — recenter view
- `Shift` + `` ` `` — mark current view as center (do this when the game resets the camera itself,
  e.g. after switching trucks)

## Options

| flag | default | |
|---|---|---|
| `--key <keycode>` | `50` (`` ` ``) | hotkey virtual keycode |
| `--app <a,b>` | `wine,crossover,whisky,snowrunner,gptk` | frontmost app filter |
| `--any-app` | | track in every app |
| `--y-limit <n>` | none | clamp vertical offset to the game's pitch limit |
| `--step <n>` | `25` | delta per synthetic event |
| `--step-delay-ms <ms>` | `2` | delay between synthetic events |
| `-v` | | log focus / offsets |

## Limits

- Pitch/yaw clamps in game make the tracked offset drift. Use `--y-limit` and `Shift`+hotkey to recalibrate.
- Mouse look only, no gamepad.
