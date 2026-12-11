class RailRoutePlanner {
    owner = null;

    constructor(rail_builder) {
        this.owner = rail_builder;
    }

    function SelectBest(stations_a, stations_b) {
        local best = null;
        local best_score = 0x7FFFFFFF;

        foreach (st_a in stations_a) {
            foreach (st_b in stations_b) {
                local outbound = this.owner.FindRailPath(st_a.lead1, st_a.exit1, st_b.lead1, st_b.exit1, []);
                if (outbound == null || typeof(outbound) != "instance") continue;

                // Reserve every outbound path tile while planning the return line.
                // This forces two physically distinct corridors rather than two
                // independently valid paths that may overlap or cross.
                local blocked = this.owner.GetPathTiles(outbound);
                local inbound = this.owner.FindRailPath(st_b.lead2, st_b.exit2, st_a.lead2, st_a.exit2, blocked);
                if (inbound == null || typeof(inbound) != "instance") continue;

                local candidate = {
                    st_a = st_a,
                    st_b = st_b,
                    path1 = outbound,
                    path2 = inbound,
                    route_length = blocked.len() + this.owner.GetPathTiles(inbound).len(),
                    estimated_cost = 0
                };
                local estimate = this.owner.TestRailInfrastructure(candidate);
                if (estimate == null) continue;

                candidate.estimated_cost = estimate.cost;
                // Actual command-accounted cost dominates. A small deterministic
                // length penalty breaks near-cost ties in favour of simpler routes.
                local score = estimate.cost + (candidate.route_length * 10);
                if (best == null || score < best_score) {
                    best = candidate;
                    best_score = score;
                }
            }
        }
        return best;
    }
}
