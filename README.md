# RevivalAI

RevivalAI is an OpenTTD AI written in Squirrel. The prototype includes road, rail and air transport builders. Current foundation work separates company state and future management systems from construction execution.

## Status
- Existing road, rail and air builders retained.
- Versioned company-state persistence and live station/vehicle inventory reconciliation added.
- Route registry and construction-job lifecycle primitives added; existing builders are not yet wired to register verified routes.
- Economic forecasting, route profitability and strategic management remain future work.

## Installation
Package the AI directory as `RevivalAI.tar` with `info.nut` at the archive root, then place it in OpenTTD's `content_download/ai` directory.

## Development
See [architecture](docs/architecture.md) and [development](docs/development.md). The `build.bat` watcher packages this directory recursively. Set `OPENTTD_AI_DEST` to override its default destination.
