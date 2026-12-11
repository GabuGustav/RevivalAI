# Changelog

## Unreleased — version 3

### Added
- Economic, market, strategy, route and fleet manager modules.
- GitHub Actions static source validation and dependency checks.

### Changed
- Road builders verify vehicle purchase, orders and startup; failed bus routes clean up stations and depots.
- Rail builders check real construction, signal placement, consists, orders and startup before reporting service.
- Rail type selection now affects future construction only instead of converting the entire map.
- Air builders verify aircraft orders/startup and clean up failed aircraft routes.
- Finance protects an emergency reserve, avoids routine borrowing to a fixed cash target, and pauses expansion when most of the fleet is loss-making.
- Rival detection is refreshed each cycle; retaliation only runs while rival stations are actively detected.
- HQ selection retries alternative towns instead of recording a town where HQ construction failed.
- AI metadata version incremented to 3.

### Known limitations
- Failed real rail construction can leave partial infrastructure; complete rollback is not yet implemented.
- Builders do not yet register verified station IDs into the route registry.
- Route profitability and per-vehicle profit sampling are not yet used for investment or replacement decisions.
- Static CI does not compile Squirrel against OpenTTD or simulate gameplay.
