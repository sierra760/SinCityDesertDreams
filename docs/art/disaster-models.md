# Animated disaster models

Seven stylized models live in `assets/disaster-models/` as
editable Blender masters. Runtime GLBs are in `game/assets/desert-dreams-disasters/`.
Every model includes an authored eight-second `Incident_loop` animation.

| Model | Geometry and animation |
| --- | --- |
| Tornado | Sculpted twisting funnel and fused cloud canopy, deforming dust, rising and tumbling debris |
| Hurricane (archived) | Irregular rotating cloud banks, deep open eye, changing cloud shapes and rain curtains |
| Tsawhawbitts | Hulking canyon giant with shaggy hair, large hands and woven carrying basket; articulated stride, searching head, grasp and basket motion |
| Microwave beam | Hot core, braided energy strands, changing jagged arcs, moving packets and impact flare |
| Riot | Seven distinct skinned characters with independent marching phases, smoothly skinned shoulders, elbows and knees, and hand-bound placards |
| Crash aircraft | Refined twin-engine airliner with banking motion, hinged ailerons, spinning turbines, flame and advancing smoke |
| Fire | Eleven deforming flame tongues, rising and expanding smoke, drifting embers and coal bed |

## Riot placards

The seven marchers wear floating belts around the gap between jacket and
trousers. The three placards follow the raised hands and show different
slogans chosen from four images. A new incident picks its set from its
starting tile, so the signs stay the same while the marchers move.
`tools/build_riot_placards.py` draws the lettering with Overpass.

## Tsawhawbitts

The game's monster is Tsawhawbitts. [Travel Nevada's account of the
Jarbidge legend](https://travelnevada.com/ghost-town/journey-to-jarbidge/) describes
a giant associated with Shoshone stories who carries a large basket. Our visual
appearance, proportions, clothing and animation are original artistic choices;
this model is not presented as an authoritative traditional depiction. The
basket is empty. Its woven rings and bound rims wrap continuously without capped seams.

## Playback and budgets

The masters preserve separate editable mesh pieces, UVs, vertex colors,
armatures, shape keys and animation curves. Every closed piece has outward
winding. Each asset stays below 16,000 triangles and at most eight materials.
Exact counts, sampled animation envelopes, skeleton/morph/channel counts and
source/runtime SHA-256 hashes are recorded in `provenance.json` and each master's
`*-metrics.json`. These are art budgets, not a guarantee of frame rate.

Blender's scene animation export combines active actions into one clip. Godot
imports the `_loop` suffix as looping playback. Six effects use their imported
skeleton, morph and transform tracks directly. Every instance has independent
playback while sharing immutable meshes, clips and materials. The riot's white
cloth and the giant's matte skin use shared diffuse-only material overrides to
prevent black specular patches on the Mobile renderer.

Fire also has a fully animated standalone GLB, consolidated to one surface with
30 motion bones and six phase-basis morph targets. Those six channels reconstruct
the independent timing of eleven flames. For game playback, 481 Blender poses
are baked at 60fps into shared position and normal atlases. A vertex shader reads
those poses on a shared static mesh; each incident's eight-second AnimationPlayer
controls its own material time. This avoids per-instance OpenGL transform-feedback
work during a large firestorm. The two half-float atlases occupy approximately
39.4MB of shared GPU data; copies are not made per incident.

UV0 addresses the atlas; UV2 holds emission strength and inverted roughness after
glTF V conversion. The shared shader restores the authored warm palettes and
matte smoke. Data import disables color conversion, lossy/automatic compression,
alpha-border repair and mipmaps. Atlas sampling interpolates adjacent poses and
normalizes normals. Expanded bounds include the whole animated envelope.

The source-to-batch conversion compares every authored frame and half-frame.
Atlas quantization and between-frame errors are measured separately in the
provenance: maximum half-float position error is about 0.00815 source meters;
intermediate-pose error is about 0.02146 source meters, or 0.00134 tile units.
The editable fire master keeps all its separate pieces, curves and UVs.

Source coordinates are meters with +Y forward and +Z up. glTF converts to
Godot -Z forward and +Y up; the visual applies one 1/16 scale. The simulation
sets each incident's daily position and heading; the view glides each incident
from one day's tile to the next over that day's real time and eases its turns.
Disaster animation follows the city clock. Changing speed changes playback
without restarting a clip, and pausing holds its current pose.

Tsawhawbitts walks two strides per eight-second loop. Each foot is planted for
62% of its cycle and slides back under the hip at a constant
`walk_metres_per_second` (stored on the master's scene, 4.84 source metres a
second, about 0.30 tiles), so a body moving at that speed keeps the planted foot
still; the lifted foot swings forward, the hips rise over the planted foot and
rock toward it, and the arms swing against the legs. In the city the walk is
stride-locked: the clip advances by the ground the giant has actually covered
(`CityDisasterVisual3D.walk`), so it stops mid-stride when the city is paused
and quickens at higher speeds.
The art adds no collision, save fields or simulation RNG calls.

Ground fires use the baked Blender loop. Building fires use the procedural
`building_fire.gdshader` for rising flames and wind-bent smoke. Each burning
lot draws one batch of plumes, with independent phases and sizes. The renderer
samples the authored exterior collision shells once per model to place fire on
walls and roofs. It follows the rendered lot's foundation and orientation,
including sloped sites and rotated buildings.

All geometry, UVs, vertex-color variation, materials and animation were made for
this project; no outside meshes or textures were used. Constant warm emission keeps the fire orange and gold after export.
The export presets include the provenance file, and scene references pull in every GLB.

## Editing and rebuilding

Authoring modules are in `tools/disaster_art/`: shared mesh/animation helpers,
weather effects, creatures, aircraft, the fire export batcher and atlas baker. `tools/build_disaster_models.py` builds,
checks, saves, batches, exports and renders them. From the repository root:

```sh
blender --factory-startup --background --python-exit-code 1 \
  --python tools/build_disaster_models.py
```

Use `-- --only monster` for one asset, `-- --skip-render` to omit studio renders,
`-- --render-only` to render saved masters, and `-- --frames` for an optional
96-frame Blender sequence. Preserve manual master edits before rebuilding.

```sh
blender --factory-startup --background --python-exit-code 1 \
  --python tools/build_disaster_models.py -- --verify
```

Verification reopens every master, checks hashes and rest metrics, validates
closed/outward geometry and UV/color attributes, samples evaluated skin/morph
motion and loop closure, and checks exported attributes and animation channels.
