# Changelog

## Unreleased
### Added
- Versioned persistent company-state module.
- Live reconciliation of owned station and vehicle identifiers.
- Route registry and construction-job lifecycle primitives.
- Architecture and development documentation.
- Recursive repository-relative packaging watcher with configurable output path.

### Changed
- AI metadata version incremented to 2.
- Main controller now saves, loads and periodically reconciles company state.

### Limitations
- Existing builders are not yet integrated with the route/job registry; construction verification is the next phase.
- No OpenTTD runtime validation has been performed for this change.
