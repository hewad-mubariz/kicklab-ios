"""Prepare the vendor's free trial using its unmodified Blender add-on."""
from pathlib import Path
import sys
import time
import json
import bpy
import addon_utils

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT / "tools"))
addon_utils.enable("HumGen3D", default_set=True)
from HumGen3D import Human, get_prefs
from HumGen3D.user_interface.setup_overlay.state import state, RealServices

assert isinstance(state.services, RealServices), "Use the real trial installer"
content = ROOT / "humgen-content"
content.mkdir(exist_ok=True)
get_prefs().filepath = str(content)
state.begin_setup(str(content))
state.choose("trial")
deadline = time.monotonic() + 900
while state.loading:
    if time.monotonic() > deadline:
        raise TimeoutError("Trial catalogue timed out")
    time.sleep(0.2)
if state.catalogue_error:
    raise RuntimeError(state.catalogue_error)
state.build_packs()
print("TRIAL_PACKS", [(p.key, p.size, p.selected) for p in state.packs], flush=True)
state.start()
last = 0
while state.active:
    if time.monotonic() > deadline:
        state.cancel()
        raise TimeoutError("Trial installation timed out")
    if time.monotonic() - last > 15:
        print("INSTALL", state.phase, [(p.key, p.done_bytes, p.state) for p in state.packs if p.selected], flush=True)
        last = time.monotonic()
    time.sleep(0.5)
if state.phase != "done":
    raise RuntimeError(f"Trial install {state.phase}: {state.error}")
state.finish_on_main_thread()
def available(gender):
    return [p for p in Human.get_preset_options(gender) if Path(p).suffix != ".trial" and (content / Path(p).with_suffix(".json")).exists()]
print("PRESETS", available("male"), flush=True)
report = {"status": state.phase, "content": str(content), "male_presets": available("male"), "female_presets": available("female")}
(ROOT / "humgen-install.json").write_text(json.dumps(report, indent=2))
