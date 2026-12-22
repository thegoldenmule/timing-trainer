"""Temporary changes to the app copy. Every edit must match exactly once."""
import pathlib, shutil, sys
src, tools = map(pathlib.Path, sys.argv[1:3])
def sub(rel, old, new):
    p = src / rel
    if not p.exists(): sys.exit(f"PATCH FAILED: {rel} is missing")
    t = p.read_text(); n = t.count(old)
    if n != 1: sys.exit(f"PATCH FAILED: {rel}: expected 1 match, found {n}: {old!r}")
    p.write_text(t.replace(old, new))
sub("App/Flow/RootView.swift", "@State private var model = AppModel()", "@State private var model = Shots.model()")
sub("App/Flow/HostClock.swift", "static var now: UInt64 { mach_absolute_time() }", "static var now: UInt64 { Shots.clockNow }")
# Its own bundle id, so an app already on the simulators is left alone.
sub("project.yml", "PRODUCT_BUNDLE_IDENTIFIER: com.thegoldenmule.TimingTrainer", "PRODUCT_BUNDLE_IDENTIFIER: com.thegoldenmule.Shots")
shutil.copy(tools / "Shots.swift", src / "App/Shots.swift")
