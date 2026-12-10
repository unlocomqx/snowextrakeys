# snowcamreset

Recenters the SnowRunner camera (look straight ahead) on a hotkey. macOS (Steam, native game, Apple Silicon and
Intel).

## How it works

- `lib_MR2_SpinTires.dylib` is a small stand-in for the game library. It loads the library it replaced
  (`lib_MR2_SpinTires_snowcam_next.dylib`), then starts the game as usual. That can be the real game library
  or another mod's loader such as [SnowMap](../snowmap).
- The driving camera is found through the game's exported `SINGLETON_OBJECT<DRIVE_CAMERA>::s_this`.
- Mouse/stick look is stored as yaw and pitch offsets in that object (`+0x1fc`, `+0x200`), which the game
  applies to the camera's rest direction each frame (`DRIVE_CAMERA::UpdateEyeAndLookAt` ->
  `SPHERIC::Advance`). The hotkey eases both back to 0.

## Install

```sh
./build.sh
dist/install.sh            # or: dist/install.sh /path/to/SnowRunner.app
```

Quit SnowRunner first. **Steam updates undo the install: run it again after every game update.** Works with
SnowMap installed in either order (SnowMap's installer installs behind snowcamreset when it finds it). Remove
with `dist/install.sh --uninstall` (or verify game files in Steam).

## Use

**F10** (MacBook: **fn+F10**) or the gamepad's right stick click (**R3**) recenters the view.

Settings and log: `~/Library/Application Support/SnowCamReset/` (`config.ini`, `snowcamreset.log`).

| key | default | |
|---|---|---|
| `key` | `109` (F10) | recenter hotkey, macOS `kVK_*` keycode |
| `pad_btn` | `128` (R3) | gamepad button bitmask, `0` disables: A=4096 B=8192 X=16384 Y=32768 LB=256 RB=512 Back=32 Start=16 L3=64 R3=128 Up=1 Down=2 Left=4 Right=8 |
| `pad_modifier_btn` | `0` | button to hold with `pad_btn`, to avoid clashing with game controls (e.g. `32` = Back) |
| `dump_key` | `-1` | logs camera fields to `snowcamreset.log` (e.g. `103` = F11) |
| `duration_ms` | `200` | ease-out length, `0` = instant |
| `reset_pitch` | `1` | also reset vertical look |
| `pitch` | `0` | pitch to return to |
| `yaw_offset` / `pitch_offset` | `0x1fc` / `0x200` | `DRIVE_CAMERA` field offsets |

## After a game update

If recentering stops working, the field offsets may have moved. Set `dump_key`, look around in game, press it,
and check which values in `snowcamreset.log` follow the camera.
