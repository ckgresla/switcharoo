"""Regenerate the supported subset from a local checkout of cjpais/Handy."""
import json
import re
import subprocess
import sys
from pathlib import Path

rev = "b9925d01972a933544d0344a2e62360580368f18"
def read(name):
    return subprocess.check_output(["git", "-C", sys.argv[1], "show",
                                    rev + ":src-tauri/" + name], text=True)
catalog = {"identifier": json.loads(read("tauri.conf.json"))["identifier"], "models": []}
for section in read("src/managers/model.rs").split("available_models.insert("):
    block = section.split("        );", 1)[0]
    if "engine_type: EngineType::Parakeet," not in block:
        continue
    row = {key: re.search(key + r': "([^"]+)"', block)[1]
           for key in ["id", "name", "description", "filename", "url"]}
    row["sha256"] = re.search(r'"([a-f0-9]{64})"', block)[1]
    row["size_mb"] = int(re.search(r'size_mb: (\d+)', block)[1])
    row["recommended"] = "is_recommended: true" in block
    catalog["models"].append(row)
assert len(catalog["models"]) == 2
Path(__file__).with_name("catalog.json").write_text(json.dumps(catalog, indent=2) + "\n")
