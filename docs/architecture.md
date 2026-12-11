# RevivalAI architecture

## Current modules
- `main.nut`: AI controller and decision loop.
- `info.nut`: OpenTTD AI metadata and settings.
- `company_state.nut`: persistent company state and live inventory reconciliation.
- `builder.nut`: road construction.
- `rail_builder.nut`: railway construction.
- `air_builder.nut`: airports and aircraft.

The controller schedules work. Builders execute construction requests; they should not become independent strategic planners.

## Target responsibility boundaries

| System | Responsibility |
| --- | --- |
| Main controller | Coordinates the decision cycle |
| Company state | Persists routes, assets and construction jobs |
| Economic manager | Cash flow, reserves, debt and investment limits |
| Market analyzer | Demand and opportunity discovery |
| Strategy manager | Expansion, territorial posture and retaliation |
| Route manager | Route lifecycle, performance and recovery |
| Fleet manager | Vehicle assignment, capacity and utilization |
| Builders | Execute approved road, rail and air construction |

## Company-state contract

The state module stores serializable Squirrel tables and arrays: route identifiers and metadata, construction-job identifiers, pending jobs, bounded failed-job history, and snapshots of currently owned station and vehicle IDs.

Live inventory is reconstructed from OpenTTD AI lists during reconciliation. Saved inventory snapshots are diagnostic state, not proof that an asset still exists.

Route lifecycle values planned for use are `candidate`, `approved`, `building`, `unverified`, `operational`, `needs_attention`, `recovering` and `retired`.

Existing builders do not yet provide sufficiently trustworthy construction results to register their output as operational routes. Wiring is deferred until construction calls are checked and verified.

## Save compatibility

The controller preserves its existing `hq`, `provoked` and `air` keys and adds a nested `state` record. The state payload has its own schema number. Missing or malformed optional fields retain defaults; unknown newer schemas are ignored.

## Construction transaction boundary

1. Receive an economically approved request.
2. Begin a tracked construction job.
3. Validate feasibility.
4. Execute construction and check important API results.
5. Verify infrastructure, vehicles and orders.
6. Register a route only after verification.
7. Complete the job or record failure and cleanup.

This transaction contract is not yet implemented across all builders.
