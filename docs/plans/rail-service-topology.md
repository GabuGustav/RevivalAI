# Rail service topology correction

## Defect addressed

The first paired-corridor implementation built one-way PBS signals on both corridors but commissioned both trains from the same endpoint and gave both the same A-to-B order sequence. That did not establish a valid operating pattern for the return corridor: trains could not reliably return against one-way signals, and the second corridor had no train assigned to it.

## Corrected topology

- Keep two physically separate corridors, each connected to its own platform at both endpoint stations.
- Build one depot at endpoint A beside platform 1 and one depot at endpoint B beside platform 2.
- Commission the A-side train with A then B orders.
- Commission the B-side train with B then A orders.
- For freight, apply full-load orders at the producer station for both shuttles; never make the consumer-side origin wait for cargo it cannot produce.
- Use normal PBS signals (`SIGNALTYPE_PBS`) on both corridors. These are bidirectional path signals; `SIGNALTYPE_PBS_ONEWAY` is specifically the no-entry/one-way variant.
- Each train reverses at its terminal station and returns over its assigned corridor. This avoids a platform crossover and keeps the two shuttles isolated.
- Include both depots and their throat connections in the complete AITestMode/AIAccounting dry-run.

## Validation boundary

The AI API documents `SIGNALTYPE_PBS` as a normal path signal and `SIGNALTYPE_PBS_ONEWAY` as a no-entry path signal. `AIVehicle.BuildVehicle` accepts a depot tile and engine ID; the route-specific depot assignment is therefore supported by the API.

This is a source-level topology correction, not proof of live train movement. Runtime testing must confirm that terminal reversal occurs as expected under the selected game settings, that each train remains on its assigned platform/corridor, and that two-way PBS signals reserve paths without deadlock. If the game settings disallow terminal reversal, the route commissioning logic must explicitly call `AIVehicle.ReverseVehicle` at a controlled stop or use a crossover-based station design.

## Follow-up

After runtime confirmation, add recovery journaling and then consider terrain shaping and higher-capacity four-track layouts. Do not add those layers until this two-corridor shuttle topology is proven in-game.
