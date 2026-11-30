#!/usr/bin/env python3
"""Build the JARVIS source snapshot used by kat-app's jarvis-testflight workflow.

Writes a base64 zip containing project.yml and App/. The Safari extension and
test targets are left out until the extension has its own provisioning profile
(the release workflow signs only com.noahgilmour.jarvis).

Usage: make_snapshot.py OUTPUT_B64 [--with-extension]  (Safari extension + widgets)
"""
import base64, io, sys, zipfile
from pathlib import Path
import yaml  # PyYAML

root = Path(__file__).resolve().parents[2]
out = Path(sys.argv[1])
with_extension = "--with-extension" in sys.argv

spec = yaml.safe_load((root / "project.yml").read_text())
targets = spec["targets"]
targets.pop("JarvisTests", None)
scheme = spec["schemes"]["Jarvis"]
scheme.pop("test", None)
scheme["build"]["targets"] = {"Jarvis": "all"}
files = ["project.yml"] + [p for p in sorted((root / "App").rglob("*")) if p.is_file()]
files += [p for p in sorted((root / "Support").rglob("*")) if p.is_file()]
extensions = {"JarvisSafari": "Extension", "JarvisWidgets": "Widgets"}
if with_extension:
    for name, folder in extensions.items():
        scheme["build"]["targets"][name] = "all"
        files += [p for p in sorted((root / folder).rglob("*")) if p.is_file()]
else:
    for name in extensions:
        targets.pop(name, None)
    targets["Jarvis"].pop("dependencies", None)

buffer = io.BytesIO()
with zipfile.ZipFile(buffer, "w", zipfile.ZIP_DEFLATED) as archive:
    for item in files:
        if item == "project.yml":
            archive.writestr("project.yml", yaml.safe_dump(spec, sort_keys=False))
        else:
            archive.write(item, item.relative_to(root).as_posix())
out.write_text(base64.b64encode(buffer.getvalue()).decode() + "\n")
print(f"Wrote {out} with {len(files)} files" + (" (with extension)" if with_extension else ""))
