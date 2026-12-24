# Sin City: Desert Dreams licensing

Developed by Sierra Burkhart (sierra760).
Copyright © 2026 Bristlecone Artists LLC.

## Project-authored code — GPLv3 or later

Sin City: Desert Dreams is free software: you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by the Free
Software Foundation, either version 3 of the License, or (at your option) any
later version.

This program is distributed in the hope that it will be useful, but WITHOUT ANY
WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR
A PARTICULAR PURPOSE. See the GNU General Public License for more details.

You should have received a copy of the GNU General Public License along with
this program. If not, see <https://www.gnu.org/licenses/>.

The complete, unmodified GPLv3 text is in [LICENSE](LICENSE), followed by the
additional permission below. The SPDX identifier for the code's license is
`GPL-3.0-or-later`.

This grant covers project-authored GDScript, shaders, Python and JavaScript,
including game implementation, tests, development tools and asset-building scripts.
It also covers authored Godot scenes, resources, project/export configuration
and simulation parameter data needed to build and run that code. Source files
carry copyright and SPDX notices; existing third-party notices take precedence
for their respective material. Contributors retain copyright in their own
contributions and contribute code under the same GPLv3-or-later terms.

### Additional permission under GNU GPL version 3 section 7

To the extent Bristlecone Artists LLC holds the necessary copyright rights in
the project-authored code of Sin City: Desert Dreams, it grants additional
permission under section 7 of GNU GPL version 3 to distribute that code in
object-code form through Apple's App Store, including Apple's signing, platform
access controls and standard Usage Rules. This permission does not reduce any
recipient's rights under GNU GPL version 3 or later to the corresponding source
code distributed separately. The corresponding source and all build scripts
necessary under the GPL will be supplied at a publicly accessible
release-specific URL alongside the applicable GPL notices.

This permission applies only to code whose copyright holders have authorized
it. It grants no rights in third-party code, fonts, engine components,
trademarks or assets. Their existing licenses and notices remain applicable. It
does not authorize commercial use of project-owned assets under CC BY-NC-SA
4.0.

The source for each released version is in this repository at its version tag:
`https://github.com/sierra760/SinCityDesertDreams/tree/v<version>`. The game's
About window shows the address for the version that is running.

## Project-owned art and assets — CC BY-NC-SA 4.0

The project's own non-code assets are licensed under the Creative Commons
Attribution-NonCommercial-ShareAlike 4.0 International License. The SPDX
identifier is `CC-BY-NC-SA-4.0`. The complete legal code is in
[LICENSE-ASSETS](LICENSE-ASSETS), and the game bundles it as
`game/legal/CC-BY-NC-SA-4.0.txt`. A summary is at
<https://creativecommons.org/licenses/by-nc-sa/4.0/>.

This license covers project-owned:

- 3D models and their editable Blender masters, including buildings, stations,
  signage, vehicles, characters, disasters and exploration models, and their
  animations;
- textures, surface and ground images, and material maps;
- illustrations, title and menu artwork, UI icons and app-icon artwork;
- the music and the interface sounds;
- preview renders and screenshots in this repository; and
- the twelve included cities in `game/assets/cities/`: Adaven, Aliso Niguel,
  Bonanza Gap, Foothills Ranch, Grant Pass - Soledad, Harbor Palms, Juniper Basin,
  La Presa, Oro Canyon, Salton Shores, Silver Ridge and Valle del Mar.

In short, you may share and adapt these assets if you:

- **give credit** (see the attribution below), link the license and say if you
  changed anything;
- **don't use them commercially**; and
- **license your adaptations under the same terms**.

The legal code governs. These terms bind licensees, not Bristlecone Artists
LLC. Commercial use of the assets requires separate written permission from
Bristlecone Artists LLC.

Bristlecone Artists LLC, the copyright holder, distributes the store builds
under its own rights; the non-commercial terms are the license others receive.

Suggested attribution:

> Sin City: Desert Dreams art by Sierra Burkhart (sierra760),
> © 2026 Bristlecone Artists LLC, licensed under CC BY-NC-SA 4.0
> (https://creativecommons.org/licenses/by-nc-sa/4.0/).

The license does not cover:

- fonts, Godot, real-world terrain and map data, or other third-party material,
  which keep their own licenses (see below);
- the sound effects marked `LicenseRef-Sound-Effects` in
  `game/assets/audio/provenance.json`, and their masters in
  `assets/audio/sfx/`. They are used in the game under separate
  terms. They are here only to build and play the game; no license is
  granted to reuse or share them on their own;
- player saves, which belong to the players who make them; or
- the "Sin City: Desert Dreams" name and any trademark rights, which this
  license does not grant.

The scripts that build the assets and the asset catalog/configuration data
needed to run the game remain under the GPL as code. Assets they produce are
covered by this asset license. Contributors keep copyright in assets they
create and contribute them under the same CC BY-NC-SA 4.0 terms. Every asset
and included city has a provenance record in the repository.

### Code and assets together

The GPL code and the CC BY-NC-SA assets are separate works distributed
together, and each keeps its own license. The GPL lets anyone sell or
commercially distribute the code. The asset license does not. A commercial
build by anyone other than Bristlecone Artists LLC must replace the assets or
get separate permission for them.

## Third-party material

The Apple city-sharing, Apple cloud-save and geometry-kernel libraries include official Godot C++
bindings under their MIT license, included in
`native/apple-share/GODOT-CPP-LICENSE.md`,
`native/apple-cloud/GODOT-CPP-LICENSE.md` and
`native/geometry-kernel/GODOT-CPP-LICENSE.md` and bundled by their export addons
as `addons/apple_share/GODOT-CPP-LICENSE.md`,
`addons/apple_cloud/GODOT-CPP-LICENSE.md` and
`addons/scdd_geometry/GODOT-CPP-LICENSE.md`.
`native/geometry-kernel/scdd_sort_array.hpp` is adapted from Godot Engine's
`core/templates/sort_array.h` and remains under the MIT license stated in that
file.

Explore mods run on the upstream Lua 5.4.9 library, Copyright (C) 1994-2026
Lua.org, PUC-Rio, under the MIT license. The full permission notice is in
`native/explore-lua/LUA-LICENSE.txt` and is bundled as
`game/addons/scdd_explore_lua/LUA-LICENSE.txt`.

The VR headset reads QR codes with the upstream quirc 1.2 library, Copyright
(C) 2010-2012 Daniel Beer, under the ISC license. Its unmodified sources are in
`native/qr-scan/vendor/quirc/`; the full permission notice is in
`native/qr-scan/QUIRC-LICENSE.txt` and is bundled as
`game/addons/scdd_qr/QUIRC-LICENSE.txt`.

Third-party material retains its existing licenses and notices. In particular,
the bundled BioRhyme, BioRhyme Expanded, Barlow Semi Condensed, Atomic Age and Overpass fonts retain their SIL
Open Font License notices, and Fontdiner Swanky its Apache License 2.0 notice,
under `game/assets/fonts/`. Godot and its exported
iOS template code are not relicensed by this project; retain their notices and
those of their dependencies when distributing them.

The film on the drive-in theater screens, The Great Train Robbery (1903) by
Edwin S. Porter for the Edison Manufacturing Company, is in the public domain.
It is not covered by this project's asset license. The re-encoded copy in
`game/assets/drive-in/` and its source are recorded in
`game/assets/drive-in/provenance.json`.

Real-world terrain data keeps its providers' terms. Elevation comes from the
Mapzen/Joerd terrain tiles, which credit USGS, NOAA and other national
providers; water comes from ESA WorldCover 2021 under CC BY 4.0. The terrain
chooser's street map and online place search use OpenStreetMap data,
© OpenStreetMap contributors, under the Open Database License (ODbL) 1.0. Its
built-in place list, `game/data/places.bin`, is adapted from GeoNames under
CC BY 4.0. The game modifies the terrain and place data for play; no provider
endorses it. Full credits, licenses and
source links are in `game/data/real_world_terrain_notices.txt`, which every
export preset bundles and the game shows offline from its data sources buttons.

The `ios/` exported project,
engine libraries, generated editor/import caches and existing binary exports
are outside this project's code license grant.

Material outside this repository, including commercial game content, is not
covered by either license. No rights in third-party game content or trademarks
are granted.

## Distribution and notices

Distribute GPL-covered code with its notices and the GPL text, and provide
Corresponding Source as required by the GPL when distributing covered binaries.
Distribute project assets non-commercially, with attribution and the CC BY-NC-SA
4.0 terms. Third-party material needs whatever its own license requires.

The game bundles the GPL as `game/legal/COPYING.txt`, the asset license as
`game/legal/CC-BY-NC-SA-4.0.txt` and a scope notice, which carries the
additional permission, as `game/legal/NOTICE.txt`. The title's **License**
button opens the additional permission and the full GPL text without a network
connection, and **About** shows the source address for the running version.
All export presets include these notices.
