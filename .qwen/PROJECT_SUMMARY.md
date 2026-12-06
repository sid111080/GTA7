# Project Summary

## Overall Goal
A 3D open-world driving game ("Финансовый квартал" / Moscow GTA) built with Flutter + flame_3d, featuring a Soviet-era car collection, Moscow-style architecture, a mission system, pedestrians, traffic AI, and a day/night cycle — targeting both macOS and Android.

## Key Knowledge

### Technology Stack
- **Flutter 3.47.3 / Dart 3.13.3** on macOS (darwin-arm64, Homebrew)
- **flame_3d 0.3.2** — experimental 3D engine built on `flutter_gpu` (Context3D/Impeller)
- **flame 1.38.2**, **audioplayers 6.8.1**
- Android: `ru.moscow.moscow_gta`, minSdk via `flutter.minSdkVersion` (24), landscape orientation via manifest `sensorLandscape` + `SystemChrome.setPreferredOrientations`

### Architecture
- **Pure Dart systems** (no Flutter deps): `MissionSystem`, `TrafficSystem`, `DayNightCycle`, `CityMap` (data specs), `SoundSystem`
- **Flame components**: `Car`, `Player`, `Pedestrian`, `Building`, `PickupMarker`, `Tree`, `Lamp`
- **Procedural assets**: `tool/gen_car_models.dart` → OBJ+MTL car meshes; `tool/gen_sounds.dart` → WAV engine/horn sounds
- **Facade textures**: canvas-drawn at runtime (`buildFacadeTexture`), day + night variants per building
- **City layout**: 4×4 blocks, blockSize=20, roadWidth=6, map ±55m; roads at x/z = 0, ±26, ±52

### Critical flame_3d Gotchas (verified, saved to memory)
1. **Color space**: shader applies `pow(c, 1/2.2)` at end → albedo must be LINEAR (sRGB^2.2). Helper: `srgbToLinear` in `lib/game/world/facade.dart`. All 3D colors converted.
2. **Texture orientation**: v=0 (face bottom) samples FIRST image row → canvas textures must be drawn flipped (`scale(1,-1)`).
3. **Runtime tree changes**: `removeFromParent()`/`add()` inside `update()` silently freezes ALL entity updates. Lights managed as pure `Light` data via `world.addLight`/`removeLight` (@internal, needs `// ignore: invalid_use_of_internal_member`).
4. **Shader light limit**: 8 point lights max (`array<vec3,8>` in WGSL). Day: sun(1). Night: 6 lamps + 2 headlights = 8. Sun removed from list at night.
5. **LightSource.color/intensity are final** → swap entire `Light` objects at quantized steps (20 for ambient, 8 for night intensity).

### Build & Test
- `flutter analyze` — must be clean (project convention)
- `flutter test` — 29/29 tests passing (city_map, mission_system, day_night, night_lights, traffic)
- `flutter build macos --debug` / `flutter build apk --debug` / `flutter build apk --release`
- Android emulator: Pixel_10a AVD, `~/Library/Android/sdk/emulator/emulator -avd Pixel_10a`
- ADB: `~/Library/Android/sdk/platform-tools/adb`

### User Preferences
- Responds in **Russian**
- Iterative visual feedback loop: user tests on device, reports issues, agent fixes
- Prefers quick iterations over long planning sessions
- Commits with short Russian messages describing the change

## Recent Actions

### Android Black Screen Investigation (IN PROGRESS)
**Problem**: On Android (OpenGLES/Impeller backend), the 3D scene renders almost completely black. HUD (2D) works. Game logic runs at 60 FPS. Unlit materials (road markings, markers) are visible; lit materials (ground, buildings, cars, player) are dark.

**Diagnosis so far**:
- `GpuBackend.initialize()` succeeds → `gpuContext` created → Flutter GPU/Context3D available
- `ctxLights=2` confirmed via debug print → ambient + sun ARE in `context.lights`
- Pixel analysis: ground renders as RGB(30,30,40) ≈ ambient-only with default `AmbientLight()` (intensity 0.2, white) instead of the expected ~0.73 (my day ambient)
- Shader source confirmed: `color = ambient + Σ processLight(...)`, then tonemap + gamma
- `_applyLights` in spatial_material.dart reads `context.lights`, finds AmbientLight, sets uniforms — code is platform-independent
- **Conclusion**: lights reach the render context but the shader uses fallback defaults → uniform binding (`setColor`/`setFloat` for `AmbientLight.color`/`AmbientLight.intensity`/`Lights.*`) is NOT reaching the shader on the OpenGLES backend
- flame_3d already has a GLES float-uniform workaround (PR #55329 referenced in code)
- Emulator falls back to OpenGLES even with `-gpu host`; Vulkan not available on this AVD
- **Not yet resolved** — was about to run a decisive test (set ambient intensity to 10 to see if scene brightens) when context ended

**Debug prints still in code** (must be removed):
- `moscow_game.dart`: `_debugTick` field + periodic `print('DBG tick=...')` in `update()` + `print('DBG onLoad:...')` in `onLoad()`
- These were added for Android diagnosis and need cleanup

### Completed Work (this session)
1. **Step 4 — Polish** (all sub-items):
   - Pedestrians: state machine walk→hit→lying→getUp, knockback from cars, fall animation via `_bodyPivot`
   - Minimap: `ui/minimap.dart` CustomPainter, 150×150, polls game state at 10Hz
   - Day/night: `DayNightCycle` (240s cycle), sun arc, quantized light swaps, night facade textures with lit windows
   - Sound: procedural WAV (engine loop + horn), audioplayers 6.8.1, speed-dependent playback rate
   - Settings: gear button → dialog (sound, day/night, minimap toggles)
   - FPS counter in HUD top bar
2. **Car knockback**: `_knockback` vector, impulse from collision, friction decay, degenerate-case fallback (own heading)
3. **Traffic fix**: 8 cars on 4 rings (was 4 on 2), 8-waypoint rings, AI steering sign fix (`-angleDiff`), `_blockedAhead` same-direction filter, anti-stuck reverse
4. **Pedestrian hit**: cars >2.5 m/s within 1.8m → knockback 7 m/s + fall + 2.5s lying + get up
5. **Android APK build**: release + debug, landscape orientation
6. **Headless traffic tests**: `test/traffic_test.dart` — 2 tests (cars leave start, stay in bounds)

## Current Plan

1. [IN PROGRESS] **Fix Android black screen** — root cause identified (light uniforms not binding on OpenGLES), need to determine fix:
   - Option A: Force Vulkan on Android (may not be possible on all devices/emulator)
   - Option B: Investigate flutter_gpu/Impeller GL uniform binding bug, possibly file upstream issue
   - Option C: Workaround — e.g., use UnlitMaterial for all scene objects (loses lighting), or boost ambient to compensate
   - Immediate next step: run ambient intensity=10 test to confirm binding is broken vs. value too low
2. [TODO] **Remove debug prints** from `moscow_game.dart` (`_debugTick`, `DBG` prints)
3. [TODO] **Commit accumulated changes** (Step 4 + traffic fix + pedestrian hit + Android build + debug prints pending cleanup)
4. [TODO] **Verify Android fix** on emulator and/or user's device
5. [TODO] **Next iteration ideas** (from GTA.md, not started):
   - Wheel physics / drift
   - City models from Blender → .glb
   - Police / wanted level
   - Rearview mirrors
   - Performance optimization for mobile (60 FPS target)

---

## Summary Metadata
**Update time**: 2026-12-06T17:21:38.509Z
