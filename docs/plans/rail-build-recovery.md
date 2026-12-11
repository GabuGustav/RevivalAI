# Rail build recovery journal

## Job lifecycle

1. After a candidate passes the complete dry-run and affordability check, create a persisted construction job containing the endpoint station footprints, depot tiles, estimated cost and route length.
2. Mark the job `building_infrastructure` and append a ledger entry immediately after each successful infrastructure command: station, rail connection, signal, bridge, tunnel or depot.
3. If a real infrastructure command fails, walk the ledger in reverse and attempt compensating removals. Remove signals before track, track before depots/stations, and bridges/tunnels using their recorded endpoint tile.
4. Store failed jobs with the exact planned assets, completed steps, failure reason and whether immediate rollback succeeded.
5. Once infrastructure is complete, change the job phase to `commissioning`; record each built primary train ID before assembling its wagons and starting it.
6. On successful two-train service, complete the job. If only one train launches, retain the infrastructure and store the incomplete job for attention rather than falsely claiming success.
7. On AI startup, any pending job from the previous run is moved to the failed-job ledger with its phase and completed steps. No automatic post-crash demolition is attempted because a save may have occurred between a construction command and its ledger write, or a train may already be running.

## Safety boundary

The immediate rollback path runs in the same AI execution and only attempts to remove assets recorded after successful commands. It checks for the corresponding live asset before removing it. Rollback is best-effort: removal can fail because of vehicle occupancy, changed map state, or a connection that has since been reused. Failed rollback entries remain available in `failed_jobs` for diagnosis.

Interrupted jobs are deliberately not auto-demolished on restart. The ledger is recovery information, not a guarantee that every recorded asset can safely be removed. A future recovery manager should reconcile current ownership and route usage before offering cleanup actions.

## Validation required

- Force failure after each infrastructure stage and verify reverse-order rollback.
- Confirm `AIRail.RemoveRailStationTileRectangle`, `RemoveRailDepot`, `RemoveRail`, `RemoveSignal`, `AIBridge.RemoveBridge` and `AITunnel.RemoveTunnel` behave as expected on assets built by the AI.
- Save/reload during infrastructure construction and during train commissioning; inspect pending-job conversion and retained ledger.
- Confirm an incomplete two-train route remains `needs_attention` after inventory reconciliation.
