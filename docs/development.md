# Development and validation

## Packaging
Run `build.bat` from the repository directory. It watches source recursively and creates `RevivalAI.tar` in the configured OpenTTD AI directory.

Default destination: `D:\OpenTTD\content_download\ai`. Set `OPENTTD_AI_DEST` before launching the script to use another installation. Documentation, Git metadata, tests and the watcher itself are excluded from the archive; `info.nut` remains at its root.

## Automated checks
GitHub Actions runs `tests/static_validation.py` on pushes and pull requests. It checks balanced delimiters, required module references and the AI metadata entry point. These are structural checks, not proof that game APIs or commands work.

## OpenTTD runtime test plan
1. Confirm RevivalAI appears in the AI list and reports version 3.
2. Start a new game; verify HQ placement and no startup errors.
3. Exercise Avoid mode with rival stations inside and outside the retaliation radius.
4. Exercise Piggyback mode in a town containing rival station infrastructure.
5. Exercise Aggressive mode; verify retaliation only during active detection and normal expansion after the rival leaves the radius.
6. Observe road construction; confirm buses receive orders and start.
7. Observe rail dry-run, track, signals, depot, consist and train startup. Inspect partial failures.
8. Observe airport construction, aircraft orders and startup.
9. Save and reload after each transport type has been built.
10. Run at least 10 in-game years and record balance, loan, profit, route income, fleet counts and transported cargo.

## Runtime limitations
There is no automated OpenTTD simulation harness. Static checks cannot verify Squirrel runtime compatibility, API semantics, pathfinding, signal direction, route profitability, save/load or long-game performance.
