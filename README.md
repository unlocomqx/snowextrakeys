# snowextrakeys

Recenters the SnowRunner camera (look straight ahead) on a hotkey. macOS (Steam, native game, Apple Silicon and
Intel).

## How it works

- `lib_MR2_SpinTires.dylib` is a small stand-in for the game library. It loads the library it replaced
  (`lib_MR2_SpinTires_extrakeys_next.dylib`), then starts the game as usual. That can be the real game library
  or another mod's loader such as [SnowMap](../snowmap).
- The driving camera is found through the game's exported `SINGLETON_OBJECT<DRIVE_CAMERA>::s_this`.
- Cockpit look is stored as yaw and pitch offsets in that object (`+0x1fc`, `+0x200`), which the game
  applies to the camera's rest direction each frame (`DRIVE_CAMERA::UpdateEyeAndLookAt` ->
  `SPHERIC::Advance`). The hotkey eases both back to 0.
- The third person orbit camera keeps its own yaw and height (`+0x1e8`, `+0x1ec`). With `reset_orbit = 1` they are eased back to the
  current camera mode's default view (the mode's settings block at `+0x148 * 0x58`, fields `+0x40`/`+0x44`, or
  yaw 0 and `+0x58` in the SpinTires centered camera mode), the same preset the game itself returns to.

## Install

```sh
./build.sh
dist/install.sh            # or: dist/install.sh /path/to/SnowRunner.app
```

Quit SnowRunner first. **Steam updates undo the install: run it again after every game update.** Works with
SnowMap installed in either order (SnowMap's installer installs behind snowextrakeys when it finds it). Remove
with `dist/install.sh --uninstall` (or verify game files in Steam).

## Use

**F10** (MacBook: **fn+F10**) or the gamepad's left bumper (**LB**) recenters the cockpit view (third person too with `reset_orbit = 1`).
Optional: steer with gamepad buttons (`steer_left_btn`/`steer_right_btn`, off by default; D-pad = 4/8).

Settings and log: `~/Library/Application Support/SnowExtraKeys/` (`config.ini`, `snowextrakeys.log`).

| key | default | |
|---|---|---|
| `key` | `109` (F10) | recenter hotkey, macOS `kVK_*` keycode |
| `pad_btn` | `256` (LB) | gamepad button bitmask, `0` disables: A=4096 B=8192 X=16384 Y=32768 LB=256 RB=512 Back=32 Start=16 L3=64 R3=128 Up=1 Down=2 Left=4 Right=8 |
| `pad_double_tap_ms` | `0` | require a double-tap within this many ms, `0` = single press |
| `steer_left_btn` | `0` (off) | gamepad button that steers left (same bitmasks as `pad_btn`), `0` disables |
| `steer_right_btn` | `0` (off) | gamepad button that steers right, `0` disables |
| `steer_keep_buttons` | `0` | `1` = steer buttons also keep their own game actions |
| `pad_modifier_btn` | `0` | button to hold with `pad_btn`, to avoid clashing with game controls (e.g. `32` = Back) |
| `dump_key` | `-1` | logs camera fields to `snowextrakeys.log` (e.g. `103` = F11) |
| `duration_ms` | `200` | ease-out length, `0` = instant |
| `reset_pitch` | `1` | also reset vertical look |
| `pitch` | `0` | pitch to return to |
| `yaw_offset` / `pitch_offset` | `0x1fc` / `0x200` | `DRIVE_CAMERA` field offsets |
| `reset_orbit` | `0` | also reset the third person orbit camera |
| `orbit_yaw_offset` / `orbit_pitch_offset` | `0x1e8` / `0x1ec` | orbit camera field offsets |
| `mode_offset` / `mode_stride` | `0x148` / `0x58` | camera mode index and settings block size |

## After a game update

If recentering stops working, the field offsets may have moved. Set `dump_key`, look around in game, press it,
and check which values in `snowextrakeys.log` follow the camera.
