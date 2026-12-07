# Learn coach animations

All 13 playable lessons open directly on Kicklab’s animated 3D footballer. The lesson stage supports orbit, pinch, pause, scrubbing, half speed and AR Quick Look. The bundle contains a USDZ, contact timing with positions in metres, and a lightweight JPEG poster per move. The Starter cover uses the first boot touch. The first demonstration follows the full rep with a slow side replay on the laces. Around the World uses four stages including its edge lift and bounce-assisted circle.

To rebuild the starter example from `studio/` with an existing working directory and app resource folder, run the following commands. The first boot contact for this move is frame 20. The poster uses the authored front camera.

```sh
blender -b --python-exit-code 1 -P footballer.py -- output/study.ma touchCatch
blender -b --python-exit-code 1 -P export_usdz.py -- output/study.ma "$studio_bundle/TouchCatchStudio.usdz"
blender -b --python-exit-code 1 -P render.py -- output/study.ma FrontThreeQuarter 20 --draft
cp output/timing.json "$studio_bundle/TouchCatchStudio.json"
sips -s format jpeg -s formatOptions 86 output/FrontThreeQuarter-20.png --out "$studio_bundle/TouchCatchStudio.jpg"
```

The `--timing-only` option recalculates the cues without rendering stills. For offline video review, render both angles and point `encode.py` at a directory outside the app bundle.

Debug builds can also load local studies from `Application Support/LearnPreview`. HumGen trial assets and their watermarked footage are for local evaluation. Both build configurations can fall back to the bundled SceneKit coach.

Learn shows lessons with an available model, built-in performance, or local development clip pair.
Empty levels, upcoming-lesson cards and unfinished mistake comparisons stay
hidden. A comparison needs both demonstrations and its practice lesson. Planned
definitions and saved stars remain intact; installing a finished demonstration makes its
lesson available again. A saved placement in an empty level opens the nearest
earlier playable level without changing the saved placement.

## Tools

- Blender 4.5 LTS at `/Applications/Blender.app`. Run every Blender script in
  the background: `/Applications/Blender.app/Contents/MacOS/Blender -b -P <script> -- <options>`.
- `ffmpeg` at `/opt/homebrew/bin/ffmpeg`.
- Rendering uses Cycles on the CPU, because the GPU drops the character's
  particle hair on this Mac.

## Generate the local library

The source model and capture are local evaluation artifacts, not repository
assets. Set `TRIAL_ROOT` to a trial artifact directory. It must contain
`relaxed-coach/relaxed-low-touches.blend` (the character every lesson is built
on) and the reviewed `relaxed-coach/LowTouchesFront.mp4` and
`LowTouchesSide.mp4` pair.

For the football kit, `relaxed-low-touches.blend` is a copy of the kit blend
made by `character-steps/learn-boots-20261125`. Save that copy from the kit's
own folder with absolute paths, or the skin textures turn magenta once it
moves: run `bpy.ops.file.make_paths_absolute()` and then
`bpy.ops.wm.save_as_mainfile(filepath=..., relative_remap=False)`.

1. Compile `ExportChoreography.swift` with `kicklab/Learning/LearnCurriculum.swift`
   and `kicklab/Learning/CoachChoreography.swift`. Run it with
   `TRIAL_ROOT/all-lessons/choreography` as its output argument. It writes one
   file per built-in move except Low touches.
2. Run `build_lesson_scenes.py -- --root TRIAL_ROOT`.
   This retargets the drills to the coach's proportions, bakes poses,
   corrects ball contacts, checks hand reach and loop seams, and saves reviews.
3. Inspect the contact reviews. For catch drills, run
   `audit_hand_surfaces.py -- --root REVIEW_DIRECTORY --only bounceCatch,otherFootCatch,twoTouchCatch,alternatingCatch`
   in Blender with `--python-exit-code 1`. This checks the evaluated hand skin
   against the ball in every frame; finger-bone clearance alone is insufficient.
   `build_lesson_scenes.py --skip-review-renders` can bake an isolated revision
   for these checks before rendering. Then run
   `render_library.py -- --root TRIAL_ROOT --resume`.
   `--only` accepts comma-separated motion names; disjoint groups can render in
   separate processes. `--angles Front` or `--angles Side` splits a long lesson
   across workers. `--threads` limits CPU rendering threads.
   Both Blender scripts accept `--output REVIEW_DIRECTORY` for an isolated
   revision; copy the exported `choreography` directory there first. Rebuild and
   render without `--resume` after changing poses. Frame reuse uses the baked
   pose fingerprint so changes to catch timing cannot reuse stale source holds.
4. Run `python3 verify_library.py TRIAL_ROOT/all-lessons`. This decodes all 24
   videos and checks codec, dimensions, frame count and matching pair durations.
5. Copy the files in `all-lessons/library` into the debug app's
   `Library/Application Support/LearnPreview` data directory, then relaunch.

### Touch and catch, and Low touches

Two moves come from real motion, not from the exported choreography:

- **Low touches** keeps the cleaned Rokoko Vision capture of user-provided boy
  juggling footage. `build_low_touch_kit.py -- --source OLD_LOOP_BLEND
  --character CURRENT_KIT_BLEND --output REVIEW_DIRECTORY` transfers the
  48-frame loop onto the fitted kit character. It preserves ankle/wrist paths
  with two-bone solves and grounds the replacement soles with a shared vertical
  shift of body and ball. It checks kit geometry, limb reach, boot/ball contact,
  grounding and loop closure. Run Blender with `--python-exit-code 1`.
  Inspect its front/side stills, then use `render_low_touch_kit.py -- --scene
  REVIEW_DIRECTORY/low-touches-kit.blend --output LIBRARY --angle Front`
  (and `--angle Side`). After review, replace the pair in `relaxed-coach/` too:
  `render_library.py` copies that pair, so leaving it stale restores the old kit.
- **Touch and catch** is a refined Rokoko capture rendered in the kit by
  `character-steps/learn-boots-20261125/render_kit.py` (155 frames). Render the
  other ten moves with `--only`, put this pair into `library/` instead, and set
  its entry in `choreography/manifest.json` to 155 frames before step 4.

## How the authored moves are posed

The other drills use the lesson choreography with hand, instep, floor and thigh
contacts adapted to this character. Each drill has its own movement and cycle
duration.

The authored catch drills use an open-hand preparation, shared forearm/wrist roll,
separated fingers and an eased receive. Fingers follow the forearm into the hold,
and relaxed hands align with the forearm while the ball is in flight. The fingers
have a slight, varied curl between catches. A 31 mm offset from the palm marker
accounts for hand skin thickness; verify the evaluated mesh after any change.
Their ball paths retain the original
foot/floor contacts and use gravity between contacts, with a small settling
motion after the catch. Bounce-and-catch uses a smaller knee bend for its
raised receive point. These are authored adjustments informed by the first
reviewed reference video's side-view demonstration; they are not new motion
capture or a finger-motion extraction from that video.

Arms, so they never fold across the belly or chest:

- The ball is held and received in front of the chest (its sideways offset is
  scaled to 0.3), as in the real capture. Held over the kicking foot, the far
  arm had to reach across the body.
- While the ball is in the air the hands leave it almost completely (reach
  falls to 0.12). Their ready position is 0.20 m forward and 0.18 m above the
  pelvis, with lateral position `0.5 * pelvis.x ± 0.36 m` plus the balancing
  offset. This keeps weight shifts from pulling the fingertips into the ball's
  flight corridor. The elbow pole swings outward.
- In the touch loops the hands rest at (±0.30, −0.18, 0.10). A wider rest
  point left Alternating feet's wrist out of reach.
- The arm opposite the touching leg lifts a little around each touch, as a
  player balances.

## Character steps

`character-steps/` keeps the Blender scripts that made the character, the kit
and the two captured moves. They were run from `artifacts/<folder>/` and keep
those folder names, so the paths between folders still read correctly. They
are a record of how the current coach was made, not a one-command rebuild: the
HumGen add-on and its content, the capture FBX files and the source videos are
not in the repository. Review, comparison, labelling and phone-staging scripts
stayed in the artifact folders.

In order:

1. `learn-trials-20261123`: `setup_humgen.py` installs the trial add-on and
   content; `preview_humgen.py` makes `character-trial.blend`;
   `retarget_trial.py` (with `rokoko_clip.py`) puts a Rokoko FBX on it;
   `finish_motion_preview.py` grounds the shoes and rebuilds the tracked ball;
   `sports_preview.py` builds the sports kit and cleans the capture's wrists
   and fingers; `prepare_low_touch_loop.py` cuts the four-touch loop and
   `relax_low_touch_posture.py` relaxes its torso and arms into
   `relaxed-coach/relaxed-low-touches.blend`.
2. `learn-capture-20261124`: `preview_captured_body.py`,
   `finish_capture_preview.py` and `add_capture_contacts.py` put the
   touch-and-catch capture on that character, ground it and add ball and hand
   contacts.
3. `learn-refinement-20261125`: `refine_capture.py` (with `character_fit.py`)
   refines contacts, proportions and shoes into `refined-capture.blend`.
4. `learn-kit-20261125`: `make_kit.py` models the knee-high socks and boots
   into `football-kit.blend`; `validate_kit.py` checks the animation is
   unchanged.
5. `learn-boots-20261125`: `make_boots.py` refines only the boots;
   `validate_kit.py` checks the socks and animation are unchanged;
   `render_kit.py` renders the touch-and-catch pair.

## Validation

- `LearnProgressTests` checks the model, duration, poster and measured boot-contact cues across the playable lessons. It also checks that the studio bundle contains no movies.
- `studio/check_library.py` checks the exported animations for ball penetration, contact with the intended boot or thigh, and visible shin clearance in both views. The original three single-foot studies use `studio/check_maya_touches.py`.
- `LearningCoachTests`: the built-in coach's reach, contacts, gravity and loop
  seams.

The local artifact report `library-verification.json` records media hashes and
durations. Trial media is for local evaluation; a production asset license and
production export are separate work before release.
