# Ro-Ro Rail Terminal Geometry Fix

## Scope

Repair and harden the existing 2-platform, 7-tile Ro-Ro express terminal throat and return-loop construction in `main.nut`.

This change is intentionally limited to terminal geometry and its immediate mainline hand-off. It does not redesign twin-track routing, terrain pathfinding, station expansion, or train economics.

## Findings

### West-terminal north return loop

The north loop's prebuilt corner ends at `(ax + 9, ay)`, but the polyline was started with `(ax + 9, ay - 1)`. The first waypoint was therefore two Manhattan tiles away from the supplied entry tile. `BuildSignaledPolylineTrack` rejects this as invalid turn geometry because it expects adjacent track tiles.

The route now explicitly includes `(ax + 9, ay)` as its first waypoint before continuing north. This makes the initial connection consecutive and allows the turn onto the north-running loop to be built on the correct tile.

### Depot branches

The depot front tile must contain both:
- the depot-to-loop branch; and
- the return loop's continuous through-track.

The code already attempted the branch with `GSRail.BuildRail(depot, front, loop_next)`, but ignored its return value and never verified that the through-track was also present. New helpers check depot placement, branch construction, and the two connections on the shared front tile using `GSRail.AreTilesConnected`.

### Silent construction failures

The terminal's direct fan/throat rail commands and the two mainline builder calls previously ignored failure results. These calls now stop the route setup and log the failing section instead of proceeding to build trains on an incomplete topology.

## Implementation

- Add checked rail construction for terminal fan/throat segments.
- Add checked depot placement and depot branch construction.
- Add post-build verification of each depot/return-loop T-junction.
- Correct the west-terminal north-loop entry waypoint sequence.
- Check both return-loop builder results and both twin-mainline builder results before constructing trains.

## Validation

### Static/API validation
- Confirm all rail helper calls use the documented `GSRail.BuildRail` and `GSRail.AreTilesConnected` contracts.
- Confirm the west-loop first waypoint is adjacent to its entry tile.
- Confirm depot branch and through-track checks target the same front tile.
- Run the repository's Squirrel compile/package workflow if available.

### Required in-game test
1. Start a fresh test map with two flat terminal plots and enough funds.
2. Trigger one express rail route.
3. Confirm both stations are 2x7 and each platform has a continuous through path.
4. Trace the west terminal's north return loop from the Down mainline to the west entry fan. Confirm no missing tile, crossing, or dead-end stub.
5. Trace the east terminal's south return loop from the platform exit to the Down mainline.
6. Open each depot and confirm a train can leave onto the return loop and re-enter the depot from the loop.
7. Run at least one complete A-to-B-to-A service cycle and confirm neither train reverses at a terminal or becomes trapped.
8. Inspect logs for `[RAIL TERMINAL]` failures.

## Limitations / follow-up

The GitHub connector can update and inspect source, but it cannot run an OpenTTD game simulation. The source-side checks reduce silent partial construction; final confirmation of train pathing and depot usability still requires the in-game test above.

If the in-game test exposes a geometry failure, fix that specific junction before touching the independent parallel-track or Alpinist pathfinding systems.
