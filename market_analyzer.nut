/*
 * Opportunity scoring for feeder-bus expansion around rival hubs.
 */
class RevivalMarketAnalyzer {
    company_id = null;
    constructor(comp_id) { this.company_id = comp_id; }
    function FindBestPiggybackTown(origin_town) {
        if (origin_town == null || !AITown.IsValidTown(origin_town)) return null;
        local towns = AITownList();
        towns.Valuate(AITown.GetPopulation);
        towns.Sort(AIList.SORT_BY_VALUE, false);
        local best = null, best_score = -1.0;
        foreach (town_id, population in towns) {
            if (population < 700) continue;
            local center = AITown.GetLocation(town_id);
            if (!this.HasRivalStationNearby(center, 14)) continue;
            local distance = AIMap.DistanceManhattan(AITown.GetLocation(origin_town), center);
            local score = population.tofloat() / (distance + 10).tofloat();
            if (score > best_score) { best_score = score; best = town_id; }
        }
        return best;
    }
    function HasRivalStationNearby(center_tile, radius) {
        local cx = AIMap.GetTileX(center_tile), cy = AIMap.GetTileY(center_tile);
        for (local x = cx - radius; x <= cx + radius; x++) {
            for (local y = cy - radius; y <= cy + radius; y++) {
                local tile = AIMap.GetTileIndex(x, y);
                if (!AIMap.IsValidTile(tile) || !AITile.IsStationTile(tile)) continue;
                local owner = AITile.GetOwner(tile);
                if (owner != this.company_id && owner != AICompany.COMPANY_INVALID) return true;
            }
        }
        return false;
    }
}
