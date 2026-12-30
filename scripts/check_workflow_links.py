#!/usr/bin/env python3
"""Fails if a workflow would print a link input (*_url) in its public log.

* A step may only use `inputs.*_url` after a step of the same job masked it.
* A reusable workflow must get links as `secrets:`; GitHub prints its `with:`.
"""
import re
import sys

import yaml

LINK = re.compile(r"inputs\.(\w*_url)\b")
MASKS_ALL = "levibostian/action-hide-sensitive-inputs"


def problems(workflow):
    found = []
    for job_id, job in (workflow.get("jobs") or {}).items():
        for name in LINK.findall(str(job.get("with") or "")):
            found.append(f"{job_id}: passes {name} in `with:`; use `secrets:`")
        masked, everything = set(), False
        for step in job.get("steps") or []:
            for name in LINK.findall(str(step)):
                if not everything and name not in masked:
                    found.append(f"{job_id}: step '{step.get('name')}' uses {name} before it is masked")
            if MASKS_ALL in str(step.get("uses") or ""):
                everything = True
            match = re.search(r"mask_inputs\.py ([\w ]+)", str(step.get("run") or ""))
            if match:
                masked.update(match.group(1).split())
    return found


if __name__ == "__main__":
    status = 0
    for path in sys.argv[1:]:
        with open(path, encoding="utf-8") as handle:
            for problem in problems(yaml.safe_load(handle)):
                print(f"{path}: {problem}")
                status = 1
    sys.exit(status)
