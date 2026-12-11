# Rail route planning rebuild

## Goal

Replace first-valid-site / independently routed double track with a candidate planner that evaluates complete station-and-corridor combinations before construction.

## Current implementation

1. Discover up to four valid station footprints at each endpoint, considering all four station orientations.
2. For each endpoint pair, find an outbound path with the standard OpenTTD RailPathFinder.
3. Extract the outbound path tiles and pass them as ignored tiles while finding the return path. The two directions must therefore use separate corridors.
4. Configure the standard pathfinder's turn, slope, bridge, tunnel and coast weights and maximum bridge/tunnel lengths.
5. Run the exact station, throat, track, bridge/tunnel, signal and depot commands in AITestMode.
6. Measure each complete infrastructure candidate with AIAccounting; select the lowest estimated construction cost, with a small route-length tie-breaker.
7. Check cash against the selected infrastructure estimate, two locomotives, eight wagons and the emergency reserve before executing the real build.
8. Reuse the validated candidate for construction, then retain the existing train assembly, order, startup and route-registration checks.

## Architecture

- RailRoutePlanner discovers and ranks complete route candidates.
- RailBuilder remains responsible for construction execution and service commissioning.
- The planner delegates pathfinding, infrastructure dry-runs and path extraction to RailBuilder's existing API wrappers.
- The working finance manager and strategy gates are unchanged.

## Safety boundaries

- AITestMode validates commands and AIAccounting measures their estimated command costs. This is an estimate, not a guarantee that later real commands will succeed.
- A failed real build can still leave partial stations or track. The current AI API does not provide a transaction rollback for a whole route; recovery journaling and cleanup remain required.
- The standard RailPathFinder can plan bridges and tunnels. This milestone does not yet generate terraforming alternatives. Station footprints remain flat-land-only; terrain shaping needs its own candidate planner and complete test-mode validation because AITile.LevelTiles may partially modify an area even when it reports success.
- The candidate search currently selects a double-track layout: two independent bidirectional shuttle corridors, each assigned to one train. It compares alternative station sites and corridor geometries; it does not yet build four-track capacity expansions.
- Signals remain spaced at six path tiles and use bidirectional PBS signals. Each parallel corridor is assigned to a shuttle launched from its own endpoint depot; the train orders are reversed between endpoints so the two trains return on their respective corridors. Terminal reversal and signal reservations still require OpenTTD runtime verification.

## Validation still required

- Run the repository static validation workflow.
- Compile/load the AI in OpenTTD API version 16.
- Test passenger and freight routes on flat, hilly, river-crossed and obstructed maps.
- Confirm bridge/tunnel command execution and cost estimates.
- Inspect signal directions, station throat connections, depot access and route separation.
- Force low-cash and build-failure cases; inspect leftover infrastructure and recovery behaviour.
- Run a long-game test and compare route costs, service startup and profitability.
