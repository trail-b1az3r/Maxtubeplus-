#!/usr/bin/env python3
"""Hides workflow_dispatch inputs in the log of the current GitHub Actions job.

Usage: mask_inputs.py ipa_url [other_input ...]

Run it before any step that uses the input. GitHub prints a step's `env:` and
`run:` with the values filled in before the step starts, so a step must not
receive the value it is supposed to hide. This reads it from the event file,
which is never printed.
"""
import json
import os
import sys


def mask_commands(event, names):
    inputs = event.get("inputs") or {}
    commands = []
    for name in names:
        # A mask covers one line; a pasted link can have spaces or line breaks around it.
        for line in str(inputs.get(name) or "").splitlines():
            value = line.strip()
            if value:
                commands.append("::add-mask::" + value.replace("%", "%25"))
    return commands


def main(names):
    with open(os.environ["GITHUB_EVENT_PATH"], encoding="utf-8") as handle:
        event = json.load(handle)
    for command in mask_commands(event, names):
        print(command)


if __name__ == "__main__":
    main(sys.argv[1:])
