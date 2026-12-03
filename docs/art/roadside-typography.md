# Atomic Vegas roadside identities

Six local businesses have their own mid-century and Western signs,
with cabinets authored in editable Blender masters.

| Model | Identity | Main lettering | Painted sign faces |
| --- | --- | --- | --- |
| 125 | Lost Wages Lodge | BioRhyme Medium | Brass-edged enamel plaque with a horseshoe medallion and a matching ROOMS plate |
| 126 | Despicable's | BioRhyme Medium | Illustrated coral fascia, teal roadside pole and side panel, black-hat mascot and LOW-DOWN PRICES slogan |
| 127 | Jackpot Fuel | Atomic Age Regular | Swept pylon with cherry, seven and star reels, plus matching labels on both pumps |
| 131 | Atomic Toy Co. | Atomic Age Regular | Tin rocket with a teal porthole and gold orbit |
| 148 | Cactus Cactus | Fontdiner Swanky Regular | Stacked lettering with twin desert cactus medallions |
| 182 | Starbust Drive-In | Atomic Age Regular | Swept marquee with teal accents and a matching TICKETS plate |

The cinema keeps its NOVA identity. Warm sandstone, teal, ivory, coral and amber
are the palette. The building structures, doors, physical shells and landscaping
stay editable in the masters. Names on signs are decorative; model codes,
footprints and gameplay identifiers do not depend on them.

## Font sources and notices

[BioRhyme](https://fonts.google.com/specimen/BioRhyme) is by Aoife Mooney. The
unmodified Medium font and its SIL Open Font License 1.1 notice are in
`game/assets/fonts/biorhyme/`; see [station typography](station-typography.md).

[Atomic Age](https://fonts.google.com/specimen/Atomic+Age) is by James Grieshaber,
distributed by Sorkin Type under SIL OFL 1.1. The unmodified Regular font,
`OFL.txt`, Google Fonts metadata and pinned provenance are bundled in
`game/assets/fonts/atomic-age/`.

[Fontdiner Swanky](https://fonts.google.com/specimen/Fontdiner+Swanky) is by Font
Diner, distributed under Apache License 2.0. The unmodified Regular font,
`LICENSE.txt`, Google Fonts metadata and pinned provenance are bundled in
`game/assets/fonts/fontdiner-swanky/`. Its license is distinct from the OFL fonts.

Atomic Age and Fontdiner Swanky were downloaded from the official `google/fonts` repository
at commit `9710da1eacb3be272583c3224dcb70f9da6eadbb`. The per-family provenance
JSON records every source URL, byte length and SHA-256. Every export preset
includes these notices and provenance. All six businesses bake their sign
lettering into the assets.

The badges, rocket, cacti, diamond reels and sign shapes are original art.
Each business has a mipmapped color atlas for its painted faces and a second
atlas that lights the lettering and selected details through the regular dusk
fade. The cabinets, supports and architectural trim are modeled. The drive-in
also keeps its freestanding starburst and orbit.

To regenerate the five companion businesses, run
`python3 tools/build_roadside_signs.py <directory-of-pre-sign-glbs>`, then
import the models in Godot. To regenerate Despicable's, run
`python3 tools/build_despicables_signs.py <pre-sign-126-blender.glb>`, import
the model and run `game/tools/bake_casino_night_geometry.gd` in Godot.
