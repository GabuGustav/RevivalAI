# RevivalAI

RevivalAI is an OpenTTD AI written in Squirrel. It combines road, rail and air transport builders with a persistent company-state layer and separate management systems.

## Systems
- **Company state:** versioned persistence, asset snapshots, route/job metadata.
- **Economics:** reserve-first cash management, emergency credit and surplus debt repayment.
- **Market analysis:** passenger-town scoring and rival hub discovery for feeder services.
- **Strategy:** expansion, piggybacking and conditional retaliation.
- **Route management:** route asset audits and lifecycle counts.
- **Fleet management:** live road, rail and air vehicle counts.
- **Builders:** road, rail and air construction with stronger command-result checks.

## Strategy settings
- **Avoid (0):** prioritize expansion away from rival station catchments.
- **Piggyback (1):** seek towns with rival stations and build feeder bus services.
- **Aggressive (2):** retaliate when rival stations are detected near our network; otherwise expand.

Rival detection is refreshed each strategy cycle, not stored as a permanent grudge.

## Installation
Package the AI directory as `RevivalAI.tar` with `info.nut` at the archive root, then place it in OpenTTD's `content_download/ai` directory.

## Development
Run `build.bat` to package changed source recursively. Set `OPENTTD_AI_DEST` to override the destination. See [architecture](docs/architecture.md) and [development](docs/development.md).

## Validation boundary
CI performs static structural checks and validates required module references. It does not replace an OpenTTD simulation. Pathfinding, API behaviour, save/load, route profitability and long-game strategy require in-game testing.
