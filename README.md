# Photon Lucid

Tuned fork of **Photon Shaders (v1.3a)** by Benjamin Stott (**SixthSurge**), optimized for AMD iGPUs (tested on Radeon 680M, 2 GB UMA) with **Voxy** LOD rendering, volumetric clouds, and Eclipse-style godrays.

## Screenshots

| Valley & Voxy LOD | Harbor & Water Reflections | Sunlit Village & Haze |
| :---: | :---: | :---: |
| ![Mountain valley with cherry blossoms, volumetric clouds, and Voxy LOD](screenshots/valley.jpg) | ![Medieval harbor with galleon, distant castle, airship, and water reflections](screenshots/harbor.jpg) | ![Sunlit village with airships, volumetric haze, and mountain backdrop](screenshots/village.jpg) |

*Captured on Fabric 1.21.1 with Iris 1.8.8, Sodium 0.6.13, Voxy 0.2.14-alpha, and AMD Radeon 680M.*

## Highlights

- **Volumetric Godrays & Fog** — shaft shadows locked across cumulus, altocumulus, and cirrus layers with soft-shoulder highlight capping; depth-discontinuity rejection (`colortex7` `RGBA16F`) plus 5-tap bilateral blending to avoid mob/entity ghosting.
- **Clouds & Storm Balance** — crepuscular rays gated by cumulus opacity (prevents light piercing dense storm clouds), reduced temporal speckle, darker rain ambient/cloud balance, and hoisted cloud loop math.
- **iGPU Performance Tuning** — cloud-first volumetric shadow short-circuit (~89% fewer shadow fetches during rain), early exit on opaque clouds, shadow-guarded GGX specular, `exp2` fast math, and screen-space contact shadows (`SHADOW_SSRT`).
- **Voxy Support** — uses `shaders/program/voxy.json` (`version: 1`, `colortex16`) with matched vanilla ice ambient SH, shadow fade, and cloud shadows.

## Compatibility

| Version | Loader / Mods | Status |
| --- | --- | --- |
| Minecraft `1.21.1` | Iris `1.8.8`, Sodium `0.6.13`, Voxy `0.2.14-alpha` | Tested in-game |
| Minecraft `26.2` | Iris `1.11.2`, Sodium `0.9.1`, Voxy `0.2.18-beta` | Statically verified (runtime test pending) |

## Installation

1. Download this repository as a ZIP (`Code → Download ZIP`) or clone it.
2. Place the folder (or a ZIP containing `LICENSE` and `shaders/`) into `.minecraft/shaderpacks/`.
3. Enable **Photon Lucid** in **Video Settings → Shader Packs**.
4. For iGPUs paired with Voxy, keep vanilla **Render Distance** low (`4–8`) and let Voxy handle distant terrain (`section_render_distance: 24`).

## Recommended Settings (Radeon 680M Preset)

```properties
TAA=true
TAAU=true
TAAU_RENDER_SCALE=0.67
CAS=true
CAS_INTENSITY=0.35
shadowDistance=64.0
shadowMapResolution=1024
SHADOW_SSRT=true
SHADOW_SSRT_STEPS=8
SHADOW_PCF=true
SHADOW_PCF_STEPS_MAX=6
SHADOW_COLOR=false
SHADOW_VPS=false
SHADER_AO=SHADER_AO_GTAO
GTAO_SLICES=2
GTAO_HORIZON_STEPS=2
CLOUDS_SCALE=1.0
CLOUDS_TEMPORAL_UPSCALING=4
CLOUDS_CUMULUS_COVERAGE=0.79
CLOUDS_ALTOCUMULUS_COVERAGE=0.75
CLOUDS_CIRRUS_COVERAGE=0.80
CLOUD_SHADOWS_INTENSITY=0.88
BLOOM=true
BLOOM_INTENSITY=0.75
BLOOMY_FOG=true
BLOOMY_FOG_INTENSITY=0.70
SKYLIGHT_I=0.80
SHADING_STRENGTH=1.15
GRADE_BRIGHTNESS=0.90
GRADE_CONTRAST=1.12
GRADE_SATURATION=0.96
```

## Known Notes

- On some Voxy setups, a subtle brightness seam may appear between vanilla and Voxy ice chunks under certain angles.

## Credits & License

- Base shader: **Photon Shaders v1.3a** — © 2021–2025 Benjamin Stott (**SixthSurge**).
- Licensed under the [Photon Shaders License Agreement](LICENSE): personal use, modification, and non-commercial redistribution are permitted with `LICENSE` included; redistributing on monetized platforms (e.g., Modrinth, CurseForge) or charging money requires explicit written permission from SixthSurge.
