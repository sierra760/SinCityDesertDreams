# Model-first 3D art

The 3D city view uses 150 low-poly building models, covering every building
identity from 112 through 261. Each was modeled in Blender for this project.
Warm sandstone, teal and copper are the base palette; selective mid-century
signs add coral, amber and emissive tubing.

The complete runtime package lives in `game/assets/desert-dreams-3d/`. GLBs
contain their geometry, UVs and materials. Six content-addressed images
in `surfaces/` are shared across the runtime catalog. Standalone authoring GLBs
keep their packed textures; runtime repacking leaves the geometry buffers intact.
`catalog.json` maps each building identity to its model, lot size, uniform
scale, height and content hash. The renderer reads the city as it is;
surface, analytical and underground views share its simulation and save format.

The orthographic camera uses a 2:1 tile projection with matching terrain
relief. Roads use the same network connections, asphalt width, shoulders and
palette. Palm groves follow the tile families' planting layouts. Building
models carry no trees of their own: every lot tree is a planting row in
`landscaping.json`, bound to each model's content hash and kept inside its
footprint. The game plants each row with the lot's vegetation zone tree (see
[vegetation-zones.md](../design/vegetation-zones.md)). A model keeps its
building code and lot size when it is revised, and its planting is rechecked
for clearance.

## Building surfaces and identity

The catalog uses real UV-mapped stucco, limestone and concrete albedo,
alongside the existing sand, rock and asphalt images for incorporated ground.
Glass, metals, foliage, painted markings and sign lettering keep their authored
materials. Roughness and metalness remain material properties; lighting is not
baked into the images. Asphalt detail repeats every 3.3 meters on model lots
and city roads.

`game/scripts/view/city_model_finish.gd` gives the models a shared finish as
they load. The source GLBs keep their authored values:

- Lot sand takes the color of the surrounding desert floor and repeats every
  61 meters. The zoo keeps its own finer scale.
- Shrubs share one olive green and lawns share another. Vacant buildings keep
  their dry shrubs.
- Only window glass reflects the Explore sky. Other surfaces are matte; signs
  and lamps that light up at night keep their authored materials.

Raise its `VERSION` after changing any of these values, so compiled models saved
on a player's device are rebuilt.

Fifteen original commercial/casino identities and the six additional resorts
have their own signs. The
subway entrance, both fuel stations, civilian and military parking compounds,
City Hall, Museum, Library and desalination plant have their own functional or
architectural details. Station 233 has a solid plaza and a small, open
entrance pavilion; Explore replaces its hidden display cabin with a working
elevator and enclosed platform access. Rail station 237 (24,676 triangles) is
the Desert Transit rail hall: a glazed ticket hall with fluted sandstone piers
under a butterfly roof, a teal platform canopy on brass columns and a name
fascia. Both station lots carry the same freestanding DT (Desert Transit) pylon.
Station lettering uses the same bundled BioRhyme Medium font as runtime mounted
wayfinding plaques; see [typography and notices](station-typography.md).

[Building material provenance](building-materials.json) binds every master,
standalone GLB, runtime GLB and shared image hash. The three architectural
maps were made for this project.

## Six additional resort exteriors

Buildings 256–261 add The Fix, Six-Week Alibi, Velvet Wardrobe, The Afterglow,
Last Resort and Dust Republic on 4 × 4 lots. Their original Blender geometry
preserves the concept silhouettes: an obsidian/brass vault hotel, split
blush/mint wings with wedding rings, an oxblood cabaret/keyhole, an ivory
observation hotel and sunburst, a weathered bank/bottle-glass base with a clean
turquoise tower, and rust stacks with tensile sails and an original light
sculpture. Each has a street-facing entrance, grounded plaza and conservative
collision shells.

Every visible part is supported: columns, piers and fins reach a footing or the
structure above, penthouses and lounges stand on their roofs, and ornaments are
seated on a wall or pylon. Windows are placed after the massing, and any pane that
a lobby, wing, belt course, parapet or sail would cross is omitted rather than
drawn behind it.

Each resort has its own facade swatch, applied with metre-scale box-projected
UVs and multiplied by its authored palette: polished granite panels (The Fix),
scored sand-float stucco (Six-Week Alibi), face brick (Velvet Wardrobe),
board-formed concrete (The Afterglow), rusticated sandstone (Last Resort) and
corrugated weathering steel (Dust Republic). All six share terrazzo plaza paving
and gravel-ballast roof membranes. The runtime swatches are content-addressed JPEGs in `surfaces/`, listed in
[building-materials.json](building-materials.json).

`tools/blender_exploration/build_six_resort_exteriors.py` writes only the six
new `256-blender.glb` … `261-blender.glb` models and appends their catalog
records. Editable masters are retained locally outside the public package.
The original 144 building models retain their identities. Walkable themed
halls are separate Explore assets; see [Resort interiors](resort-interiors.md).

## Walk-through zoo

Building 218 is the Mirage Menagerie, rebuilt by
`tools/blender_exploration/build_zoo.py` as a walled garden with an open
street gate, a promenade and four railed pens. Its four fictional animals are
separate jointed GLBs in `game/assets/desert-dreams-zoo/`, animated at run time.
The lot reuses existing shared surface images; see
[the zoo design](../design/zoo.md) and the [art record](zoo.json).

## Texture wrapping

Godot's standard material has no mirrored texture wrap, so a glTF sampler set to
MIRRORED_REPEAT imports clamped and metre-scale UVs smear the swatch's edge
pixels across the surface. The original building models were authored with
mirrored wrapping. `tools/fix_mirrored_textures.py` repairs them: each shared
swatch gets a baked 2 × 2 mirrored copy in `surfaces/` that repeats seamlessly,
and each model points at that copy with plain repeat and halves the UV set its
textures use. Geometry, materials, colors and collision nodes are unchanged.
New models should export plain repeat with seamless textures.

    python3 tools/fix_mirrored_textures.py status
    python3 tools/fix_mirrored_textures.py apply all | CODE ...
    python3 tools/fix_mirrored_textures.py revert all | CODE ...

`apply` keeps the exact original GLB in `assets/texture-wrap-originals/`, a local
folder that is not packaged; `revert` restores those bytes. Both keep the
catalog, landscaping and material-provenance hashes in step, and
[texture-wrap-fix.json](texture-wrap-fix.json) records each model's state.

### Palms split out of the models

The authored building models came with palms in their courtyards, lots and
frontages. `tools/split_model_palms.py` finds each one (a thin trunk and its
rings under a wide, flat frond crown, plus its collision post), removes exactly
those triangles and appends a planting row for it (trunk base, trunk height,
crown radius). All other geometry, materials and collision keep their bytes;
shrubs, shade trees and roof planters stay in the model. New models should
leave palms out and list their spots in `landscaping.json` instead.
Use ordinary shrubs for low landscaping. The zoo's Saguaroo enclosure is the
only lot planting that uses saguaros.

    python3 tools/split_model_palms.py status
    python3 tools/split_model_palms.py apply all | CODE ...
    python3 tools/split_model_palms.py revert all | CODE ...

`apply` keeps the exact original GLB in `assets/palm-split-originals/` (local,
not packaged); `revert` restores those bytes and removes the rows it added.
Both keep the catalog, landscaping and material-provenance hashes in step, and
[palm-split.json](palm-split.json) records each model's state. A model that
went through both tools reverts in reverse order: palms first, then textures.

## Ground materials

Three color textures were made for this project. They are saved under
`game/assets/desert-dreams-3d/textures/`:

- `desert-sand.png`: fine warm sand for flat ground.
- `desert-rock.png`: sandstone chips and gravel, blended onto slopes.
- `road-grain.png`: fine aggregate for asphalt and paved surfaces.

Their [hashes and dimensions](ground-textures.json) are recorded, and the
source images are used unedited. The renderer normalizes their RGB variation
to the terrain palette, maps them continuously across the city, and mirrors sampling to avoid
opposing-edge seams. Rock uses triplanar mapping on steep faces. Mipmaps and
anisotropic filtering keep the detail stable as the camera moves and zooms.

The same folder holds `connected-materials.png`, a fine grain sheet sampled by
the terrain and network materials; its source and hash are recorded in the
folder's `provenance.json`.

## Import contract

- Blender authoring uses 16 meters per tile. A uniform scale of 1/16 converts
  each model into the game's tile coordinates, with a grounded, central pivot.
- Commit the `.glb.import` sidecars with the GLBs. They hold the import settings
  and stable resource identifiers.
- Imported physical shells use collision layer 4. Terrain picking uses layer 1;
  building query proxies use layer 2. Physical decoration must not intercept
  construction rays.
- Godot generates mesh LODs. Model 203 keeps a zero-degree normal merge
  angle on its hollow cooling shell. Models 222 and 230 are already minimal
  paving at 124 and 286 triangles and do not need additional simplification.
- Every export preset explicitly includes the catalog and landscaping JSON.
  Godot's resource export does not automatically include arbitrary JSON files.

Run `python3 tools/check_3d_assets.py` to verify package coverage, hashes,
GLBs and allowed shared images, physical shell declarations, import settings
and export inclusion. The Godot tests additionally check the renderer and game controls.

The default mode is aerial city building. The models have finished backs, roofs
and street-level detail for Explore mode, where you can walk, drive and fly
through the city. See the README for controls.

## Building a package

Use Godot 4.8 beta 3 or newer with its matching export templates. From the repository root:

```sh
godot --headless --path game --import
python3 tools/check_provenance.py
python3 tools/check_3d_assets.py
python3 tools/run_tests.py
mkdir -p game/export
godot --headless --path game --export-release macOS export/SinCityDesertDreams-3D.zip
```

Output goes to the git-ignored `game/export/` directory. These commands do not
upload anything. The macOS preset signs the app with the maintainer's Developer
ID and does not notarize it; change the preset's code-signing options to sign
with your own identity or to build unsigned.

## What is in this repository

This repository contains the 150 GLBs, import sidecars, catalog and landscaping
JSON, twenty shared surface images, three ground textures, the connected-material
grain sheet, and material provenance. Editable building masters are retained locally outside this repository.

These models and textures are licensed under CC BY-NC-SA 4.0, not the GPL;
see the [licensing scope](../../LICENSING.md).

### Original agricultural lots

The sixteen agricultural models follow the live `Buildings` roster: ten working
farm archetypes and prepared/dormant plots at 1×1, 2×2 and 3×3. They are original
procedural Blender geometry with packed original surface swatches, 16 metres per
tile, +Y up/+Z front and a single runtime scale of 1/16. Each visible lot remains
below 20,000 triangles and has a grounded collision support. Greenhouses contain
real growing benches behind translucent glazing. Static farms contain no animals.

`tools/blender_exploration/build_agriculture.py --lots` builds only these models;
it resolves numeric IDs from the current roster and refuses occupied identities.
`docs/art/agriculture.json` records matching bounds, hashes, utility/job values,
triangle counts and stock enclosures. `tools/model_art/agriculture.py` is the shared
serializable definition of closed fences, fixed gates, shelter and water/feed
obstacles; livestock navigation consumes the same geometry in a subsequent step.
`tools/check_agriculture_assets.py` checks actual GLB geometry against that contract.

Farm import sidecars use `gltf/embedded_image_handling=2` (Embed as Basis
Universal), keeping the small original swatches in the imported scene and avoiding
extracted sibling PNGs. Historical models retain their existing import policy.
The Godot farm test checks actual imported textures are built-in and repeat.

### Modular agricultural parcels

Twelve original metre-space modules in `game/assets/agriculture/parcel-kit/` reuse
the farm surface palette and authoring helpers: shed, shade shelter, trough, tank,
grain bin, bale, three one-metre crop strips, post, rail and closed service gate.
`game/assets/agriculture/parcel_modules.json` is the shared placement, collision,
origin, model identity and triangle contract. Models export +Y up/+Z front at
metre scale; the renderer applies 1/16 once. The shed retains 10×7m walls and a
3.5m eave within its 4.6m roof envelope. Collision encloses each module's full
physical reach. Crop runs repeat the one-metre units without stretching a lot.
Generated parcels use only their saved member cells. Crop rows, structure
positions, fences, collision and animal clearance follow the same footprint;
concave edges and interior holes are open space. Shared pasture boundaries
have one fence owner so removing a neighbor leaves the surviving pen closed.
Original square farm models keep their authored scale and enclosure.

Build only this kit with Blender's `--background --python
tools/blender_exploration/build_agriculture.py -- --parcel-kit` command. The
exclusive switch does not rebuild the sixteen existing farm lots or three
livestock models. Public provenance is in `docs/art/agriculture-parcels.json`;
`python3 tools/check_agriculture_parcels.py` validates the actual exported
vertices, complete collision shells, triangle budgets, packed resources and
identity without authoring source files.
