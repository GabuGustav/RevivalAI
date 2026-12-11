# Changelog

## Unreleased — version 3

### Added
- Persisted rail construction jobs with per-command asset ledgers, reverse-order rollback on immediate infrastructure failure, and startup auditing for interrupted builds.
- A paired-corridor rail planner that compares multiple station-site/orientation combinations and ranks complete candidates by AITestMode/AIAccounting construction cost.
- Economic, market, strategy, route and fleet manager modules.
- GitHub Actions static source validation and dependency checks.

### Changed
- Rail shuttles now start from opposite endpoint depots on their assigned parallel platforms; each corridor uses bidirectional PBS signals so trains can reverse at terminal stations and return without requiring a platform crossover. Freight full-load orders are applied at the producing station on both shuttle directions, and route state requires both primary trains before marking the service operational.
- Road builders verify vehicle purchase, orders and startup; failed bus routes clean up stations and depots.
- Rail builders validate and cost station throats, tracks, bridges/tunnels, signals and depot access before building; return paths avoid outbound corridor tiles, and existing connected track is reused only when company-owned.
- Rail investment now checks estimated infrastructure and train purchase costs against cash plus the emergency reserve.
- Rail type selection now affects future construction only instead of converting the entire map.
- Air builders verify aircraft orders/startup and clean up failed aircraft routes.
- Finance protects an emergency reserve, avoids routine borrowing to a fixed cash target, and pauses expansion when most of the fleet is loss-making.
- Rival detection is refreshed each cycle; retaliation only runs while rival stations are actively detected.
- HQ selection retries alternative towns instead of recording a town where HQ construction failed.
- AI metadata version incremented to 3.

### Known limitations
- Failed rail infrastructure builds use best-effort reverse-order rollback. If rollback is incomplete, or the AI is interrupted mid-build, the asset ledger is retained for manual recovery; post-crash demolition is intentionally not automatic.
- Rail station footprints remain flat-land-only; automated terrain shaping and four-track capacity expansion are not yet implemented.
- Road and air builders do not yet register verified station IDs into the route registry.
- Route profitability and per-vehicle profit sampling are not yet used for investment or replacement decisions.
- Static CI does not compile Squirrel against OpenTTD or simulate gameplay.
