# Development and baseline validation

## Packaging on Windows

Run `build.bat` from the repository directory. It watches files recursively and creates `RevivalAI.tar` in the configured OpenTTD AI directory.

Default destination: `%USERPROFILE%\Documents\OpenTTD\content_download\ai`.

Set `OPENTTD_AI_DEST` before launching the script to use another installation. The archive excludes Git metadata, documentation and the packaging script; AI source and `info.nut` remain at its root.

## Baseline validation checklist

Run these checks in OpenTTD before considering the build runtime-verified:

1. Confirm RevivalAI appears in the AI selection list and reports version 2.
2. Start a new game and inspect the AI debug log.
3. Confirm HQ selection and the existing transport decision loop start.
4. Save and reload while the AI is active.
5. Confirm no load errors and that live station/vehicle inventory is rebuilt.
6. Allow the AI to build assets and inspect for state reconciliation errors.
7. Perform another save/load after assets exist.
8. Run a longer simulation and watch for repeated errors or a stalled controller.

## Validation limitations

This repository has no automated OpenTTD simulation harness. Static inspection cannot verify Squirrel API availability, command outcomes, pathfinding or save/load behaviour. Do not mark those checks passed without running the AI in OpenTTD.
