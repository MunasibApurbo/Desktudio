# Asset Credits & Provenance

This document records the source and licensing of every bundled asset in `Desktudio.app/Contents/Resources`.

## Third-Party Assets (Poly Haven — CC0 Public Domain)

All of the following are from Poly Haven (https://polyhaven.com/license) and are released under CC0 (public domain). No attribution is required; this list records where each file came from.

### Environments (`Resources/Environments`, 2K HDR panoramas)

| File | Used for |
|---|---|
| `alps_field_2k.hdr` | Swiss Alps, day and monitor wallpaper |
| `moonlit_golf_2k.hdr` | Swiss Alps, night |
| `snowy_park_01_2k.hdr` | Winter Park, day |
| `winter_evening_2k.hdr` | Winter Park, night |
| `dikhololo_night_2k.hdr` | Sunbeam, night (colour graded) |
| `symmetrical_garden_02_2k.hdr` | Garden, day |
| `moonless_golf_2k.hdr` | Garden, night |
| `spiaggia_di_mondello_2k.hdr` | Ocean Cove, day |
| `umhlanga_sunrise_2k.hdr` | Sunbeam, day (colour graded) and Ocean Cove, night |
| `goegap_2k.hdr` | Red Desert, day |
| `rogland_clear_night_2k.hdr` | Red Desert, night |
| `the_sky_is_on_fire_2k.hdr` | City Lights, day |
| `shanghai_bund_2k.hdr` | City Lights, night |

### Materials (`Resources/Materials`)

| Files | Used for |
|---|---|
| `dark_wood_diff_2k.jpg`, `dark_wood_nor_gl_2k.jpg`, `dark_wood_rough_2k.jpg` | Desk top (Poly Haven `dark_wood`, stained darker in code) |

## Desktudio artwork

The public app generates the plant materials, desk mat, tablet and phone displays in code. The monitor uses the current desktop wallpaper at runtime or a view of the valley from Poly Haven’s Alps Field panorama. The app icon comes from `DesktudioLogo.swift` and `Scripts/make-icon.swift`.

Local builds may use personal artwork and plant textures. These files and the reference VIA definitions are excluded from public releases.
