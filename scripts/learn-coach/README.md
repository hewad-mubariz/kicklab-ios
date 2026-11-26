# Local lesson coach preview

The debug app can show the same sports coach in all 12 lessons and the Learn home
hero. These are rendered views of an animated 3D character. Playback supports
pause, half speed and front/side switching; spoken coaching remains separate.

`CoachDemoMedia` resolves pairs from the app's Application Support/LearnPreview
directory. Missing or unreadable media falls back to the bundled SceneKit coach.
Release builds always use that licensed fallback. Do not put the HumGen trial
model or its rendered media into the app bundle. Preserve its trial watermarks.

## Generate the local library

The source model and capture are local evaluation artifacts, not repository
assets. Set `TRIAL_ROOT` to the existing trial artifact directory. It must contain
`relaxed-coach/relaxed-low-touches.blend` and the reviewed
`relaxed-coach/LowTouchesFront.mp4` and `LowTouchesSide.mp4` pair.

1. Compile `ExportChoreography.swift` with `LearnCurriculum.swift` and
   `CoachChoreography.swift`. Run it with `TRIAL_ROOT/all-lessons/choreography`
   as its output argument.
2. Run Blender in background with `build_lesson_scenes.py -- --root TRIAL_ROOT`.
   This retargets the other 11 drills to the coach's proportions, bakes poses,
   corrects ball contacts, checks hand reach and loop seams, and saves reviews.
3. Inspect the contact reviews, then run Blender with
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

Low touches retains the cleaned boy-footage capture. The other drills use the
existing lesson choreography with hand, instep, floor and thigh contacts adapted
to this character. Each drill has its own movement and cycle duration.

The five catch drills use an open-hand preparation, shared forearm/wrist roll,
separated fingers and an eased receive. Their ball paths retain the original
foot/floor contacts and use gravity between contacts, with a small settling
motion after the catch. The receive point accounts for this character's arm
length and keeps the forearms in front of the shirt. Bounce-and-catch uses a
smaller knee bend for its raised receive point. These are authored adjustments
informed by the first reviewed reference video's side-view demonstration;
they are not new motion capture or a finger-motion extraction from that video.

## Validation

- `CoachDemoVideoTests`: pause, looping, half speed, angle phase preservation,
  rapid angle changes, failed-media fallback and unique lesson pairs.
- `LearningCoachUITests/testSameCharacterAcrossTheWholeCurriculum`: Learn hero
  and all 12 lessons, both angles, pause and resume. Stage the library first;
  the review skips if it is absent.
- The low-touch UI review also covers background pause and spoken coaching.

The local artifact report `library-verification.json` records media hashes and
durations. Trial media is for local evaluation; a production asset license and
production export are separate work before release.
