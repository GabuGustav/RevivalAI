class AirBuilder {
    company_id = null;
    company_state = null;

    constructor(comp_id, state = null) {
        this.company_id = comp_id;
        this.company_state = state;
    }

    function BuildAirportPair(hq_town_id, avoid_competitors) {
        local airport_type = this.GetBestAvailableAirport();
        if (airport_type == null) {
            AILog.Info("[Air] No valid airport type available yet.");
            return false;
        }

        local plane_id = this.GetBestAircraft(airport_type);
        if (plane_id == null) {
            AILog.Info("[Air] No compatible aircraft available.");
            return false;
        }

        // Ensure we can afford 2 airports + 1 aircraft + £500k buffer
        local total_cost = (AIAirport.GetPrice(airport_type) * 2) + AIEngine.GetPrice(plane_id) + 500000;
        if (AICompany.GetBankBalance(this.company_id) < total_cost) {
            AILog.Info("[Air] Waiting for more cash to afford 2 airports + " + AIEngine.GetName(plane_id) + " (Need: " + total_cost + ")");
            return false;
        }

        local hq_loc = AITown.GetLocation(hq_town_id);
        local site_a = this.FindFlatAirportSite(hq_loc, airport_type, hq_town_id);
        if (site_a == null) {
            AILog.Warning("[Air] No flat airport land inside " + AITown.GetName(hq_town_id));
            return false;
        }

        local towns = AITownList();
        towns.Valuate(AITown.GetDistanceManhattanToTile, hq_loc);
        towns.KeepBetweenValue(50, 180);
        towns.Sort(AIList.SORT_BY_VALUE, false);
        towns.KeepTop(12);

        foreach (dest_town, _ in towns) {
            if (dest_town == hq_town_id) continue;
            local dest_loc = AITown.GetLocation(dest_town);
            if (avoid_competitors && this.HasRivalStationNearby(dest_loc, 12)) continue;

            local site_b = this.FindFlatAirportSite(dest_loc, airport_type, dest_town);
            if (site_b == null) continue;

            AILog.Info("[Air] Building airports: " + AITown.GetName(hq_town_id) + " <-> " + AITown.GetName(dest_town));
            if (!AIAirport.BuildAirport(site_a, airport_type, AIStation.STATION_NEW)) {
                AILog.Warning("[Air] Airport A failed: " + AIError.GetLastErrorString());
                return false;
            }
            if (!AIAirport.BuildAirport(site_b, airport_type, AIStation.STATION_NEW)) {
                AILog.Warning("[Air] Airport B failed: " + AIError.GetLastErrorString());
                AIAirport.RemoveAirport(site_a);
                return false;
            }

            local hangar = AIAirport.GetHangarOfAirport(site_a);
            local plane = AIVehicle.BuildVehicle(hangar, plane_id);
            if (!AIVehicle.IsValidVehicle(plane)) {
                AILog.Warning("[Air] Plane purchase failed (" + AIError.GetLastErrorString() + "). Cleaning up airports.");
                AIAirport.RemoveAirport(site_a);
                AIAirport.RemoveAirport(site_b);
                return false;
            }

            if (!AIOrder.AppendOrder(plane, site_a, AIOrder.OF_NONE) ||
                !AIOrder.AppendOrder(plane, site_b, AIOrder.OF_NONE) ||
                !AIVehicle.StartStopVehicle(plane)) {
                AILog.Warning("[Air] Aircraft failed order/start validation; cleaning up.");
                AIVehicle.SellVehicle(plane);
                AIAirport.RemoveAirport(site_a);
                AIAirport.RemoveAirport(site_b);
                return false;
            }
            if (this.company_state != null) {
                local station_a = AIStation.GetStationID(site_a);
                local station_b = AIStation.GetStationID(site_b);
                if (AIStation.IsValidStation(station_a) && AIStation.IsValidStation(station_b)) {
                    local route_id = this.company_state.RegisterRoute("air", hq_town_id, dest_town, [station_a, station_b], [plane]);
                    if (route_id != null) this.company_state.SetRouteStatus(route_id, "operational");
                } else {
                    AILog.Warning("[Air] Aircraft is running but airport station IDs could not be verified.");
                }
            }
            AILog.Info("[Air] Service launched: " + AIEngine.GetName(plane_id) + " (" + AITown.GetName(hq_town_id) + " <-> " + AITown.GetName(dest_town) + ")");
            return true;
        }
        return false;
    }

    function GetBestAvailableAirport() {
        local candidates = [AIAirport.AT_COMMUTER, AIAirport.AT_LARGE, AIAirport.AT_SMALL];
        foreach (at in candidates) {
            if (AIAirport.IsValidAirportType(at)) return at;
        }
        return null;
    }

    function FindFlatAirportSite(center_tile, airport_type, required_town_id) {
        local w = AIAirport.GetAirportWidth(airport_type);
        local h = AIAirport.GetAirportHeight(airport_type);
        local cx = AIMap.GetTileX(center_tile);
        local cy = AIMap.GetTileY(center_tile);

        for (local r = 3; r <= 12; r++) {
            for (local x = cx - r; x <= cx + r; x++) {
                for (local y = cy - r; y <= cy + r; y++) {
                    local t = AIMap.GetTileIndex(x, y);
                    if (!AIMap.IsValidTile(t)) continue;
                    if (required_town_id != null && AITile.GetClosestTown(t) != required_town_id) continue;

                    local flat = true;
                    for (local dx = 0; dx < w; dx++) {
                        for (local dy = 0; dy < h; dy++) {
                            local sub = AIMap.GetTileIndex(x + dx, y + dy);
                            if (!AIMap.IsValidTile(sub) || !AITile.IsBuildable(sub) || AITile.GetSlope(sub) != AITile.SLOPE_FLAT) {
                                flat = false; break;
                            }
                        }
                        if (!flat) break;
                    }
                    if (!flat) continue;

                    local test = AITestMode();
                    if (AIAirport.BuildAirport(t, airport_type, AIStation.STATION_NEW)) {
                        return t;
                    }
                }
            }
        }
        return null;
    }

    function GetBestAircraft(airport_type) {
        local engines = AIEngineList(AIVehicle.VT_AIR);
        engines.Valuate(AIEngine.IsBuildable);
        engines.KeepValue(1);
        engines.Valuate(AIEngine.GetPlaneType);
        if (airport_type == AIAirport.AT_SMALL || airport_type == AIAirport.AT_COMMUTER) {
            engines.KeepValue(AIAirport.PT_SMALL_PLANE);
        } else {
            // Exclude helicopters for large runways unless no airplanes exist
            engines.RemoveValue(AIAirport.PT_HELICOPTER);
        }
        engines.Valuate(AIEngine.GetMaxSpeed);
        engines.Sort(AIList.SORT_BY_VALUE, false);
        return engines.IsEmpty() ? null : engines.Begin();
    }

    function HasRivalStationNearby(center_tile, radius) {
        local cx = AIMap.GetTileX(center_tile);
        local cy = AIMap.GetTileY(center_tile);
        for (local x = cx - radius; x <= cx + radius; x++) {
            for (local y = cy - radius; y <= cy + radius; y++) {
                local t = AIMap.GetTileIndex(x, y);
                if (!AIMap.IsValidTile(t)) continue;
                local owner = AITile.GetOwner(t);
                if (owner != this.company_id && owner != AICompany.COMPANY_INVALID && AITile.IsStationTile(t)) return true;
            }
        }
        return false;
    }
}
