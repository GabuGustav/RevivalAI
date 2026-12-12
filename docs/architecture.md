# RevivalAI architecture

## Execution layers

| Layer | Module | Responsibility |
| --- | --- | --- |
| Controller | `main.nut` | Scheduling, save/load, coordination |
| State | `company_state.nut` | Persistent company and route/job metadata |
| Economics | `economic_manager.nut` | Reserve, emergency credit, debt repayment |
| Market | `market_analyzer.nut` | Town opportunity scoring, rival hub discovery |
| Strategy | `strategy_manager.nut` | Expansion/piggyback/retaliation selection |
| Routes | `route_manager.nut` | Route inventory audit and lifecycle counts |
| Fleet | `fleet_manager.nut` | Road/rail/air vehicle inventory |
| Planning | `rail_planner.nut` | Candidate station/corridor discovery, paired route validation and cost ranking |
| Construction | `builder.nut`, `rail_builder.nut`, `air_builder.nut` | Transport execution and service commissioning |

## Decision cycle
1. Restore emergency liquidity only when cash falls below one-third of reserve.
2. Revalidate the HQ town and retry site selection if needed.
3. Scan company stations for rival station tiles within the configured radius.
4. Select strategy from stance and current rival detections.
5. Apply estimated-cost plus reserve gates and per-mode user settings before construction.
6. Run rail opportunity/pathfinding scans on a scheduled cadence rather than every strategy tick.
7. Audit route assets and refresh fleet counts.
7. Yield to the game and repeat.

Rival detection is transient. A rival is an active provocation only while its station tiles remain inside the configured radius of one of our stations. Aggressive mode does not permanently disable expansion when no rival is present.

## Construction contract
Builders must verify critical infrastructure commands, vehicle purchase, orders and startup. Road and air builders perform these checks and remove some failed assets. Rail construction compares multiple station footprints/orientations, plans separate outbound and return corridors, and uses complete AITestMode/AIAccounting infrastructure dry-runs to rank candidates by estimated cost. Each corridor has its own endpoint platform and depot; one shuttle starts at each endpoint, and bidirectional PBS signals allow each train to reverse at the terminal and return on its assigned corridor. Rail route state records the expected two primary vehicles so a one-train partial service remains `needs_attention` rather than being marked operational. Bridges and tunnels are supported by the standard rail pathfinder. Rail builds now persist a construction job with a plan and per-command asset ledger. Immediate infrastructure failures trigger reverse-order cleanup; incomplete cleanup is retained in failed-job state. Interrupted jobs are moved to a manual-recovery ledger on startup, including their completed steps and commissioning phase. This is not yet an automatic post-crash cleanup system. Automated terrain shaping and four-track capacity expansion are not yet implemented.

## Route lifecycle
The state module supports route records with statuses such as `candidate`, `approved`, `building`, `unverified`, `operational`, `needs_attention`, `recovering` and `retired`. Builders register routes after station IDs, primary vehicles, orders and startup have been checked. Reconciliation intersects the vehicles ordered to both route stations, so automatic vehicle renewal can replace vehicle IDs without permanently orphaning the route. Missing stations or fewer active primary vehicles than the route's configured `expected_vehicles` move the route to `needs_attention`; it returns to `operational` only when the expected service fleet is present again. The registry is not yet a complete route profitability database.

## Economics and intelligence
The economic manager uses a reserve-first policy: no routine borrowing to reach an expansion target; emergency credit only below a fraction of reserve; debt repayment from surplus; construction gated by estimated cost plus reserve. A loss-making vehicle no longer globally freezes every transport mode; investment is not blocked across the whole company by one weak service.

The market analyzer scores passenger-town piggyback opportunities using population and distance, requiring rival-station presence. The controller pauses new network expansion when aggregate previous-year fleet profit is negative and at least half of the primary fleet was unprofitable. Rail and air builders retain their own candidate discovery. Aircraft/airport combinations are ranked by passenger capacity relative to annual aircraft running cost, purchase cost and airport maintenance. Air-route profit accounting subtracts the annual maintenance of both airports; materially loss-making air routes are retired by sending the aircraft to its hangar, selling it, and removing the now-unused airports. This is a safeguard, not a route-revenue forecast. Expected route revenue, capital payback, capacity utilization and cargo-flow forecasts are not yet modeled. Road, air and rail construction can be independently enabled or disabled in AI settings.

The route manager samples the previous-year profit of registered primary vehicles and stores a route-level total. The fleet manager provides live vehicle counts and aggregate previous-year profit/unprofitable-vehicle counts. Automated replacement, retirement, capacity balancing and ROI-based investment selection remain future extensions.

## Rail type policy
Map-wide rail conversion could affect unrelated or rival track and has no reliable cost estimate. The revised policy selects the fastest available rail type for new construction after the balance threshold. Existing rail remains untouched.

## Save compatibility
Existing `hq`, `provoked` and `air` keys are preserved. New state is stored under `state` with its own schema number. Rival detections are refreshed after load to avoid stale permanent retaliation.
