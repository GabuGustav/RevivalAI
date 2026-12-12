class RouteBuilder {
    company_id = null;
    company_state = null;

    constructor(comp_id, state = null) {
        this.company_id = comp_id;
        this.company_state = state;
    }

    function BuildHQTownBusNetwork(hq_town_id) {
        local town_name = AITown.GetName(hq_town_id);
        local center = AITown.GetLocation(hq_town_id);
        local cargo_id = this.GetPassengerCargoID();
        if (cargo_id == null) return false;

        AIRoad.SetCurrentRoadType(AIRoad.ROADTYPE_ROAD);

        // Stop A: Uncovered road near town center
        local stop_a = this.BuildUncoveredDriveThroughStop(center, 1, 7, null);
        if (stop_a == null) {
            AILog.Info("[HQ Bus] All central districts in " + town_name + " are already covered.");
            return false;
        }

        // Stop B: Uncovered road at least 8 tiles away from Stop A so buses earn real fares
        local stop_b = this.BuildUncoveredDriveThroughStop(center, 6, 16, stop_a);
        if (stop_b == null) {
            AILog.Warning("[HQ Bus] No distant uncovered district in " + town_name + ". Rolling back Stop A.");
            AIRoad.RemoveRoadStation(stop_a);
            return false;
        }

        local depot_tile = this.BuildDepotNear(stop_a);
        if (depot_tile == null) depot_tile = this.BuildDepotNear(stop_b);
        if (depot_tile == null) {
            AILog.Warning("[HQ Bus] No flat depot tile in " + town_name + ". Rolling back stops.");
            AIRoad.RemoveRoadStation(stop_a);
            AIRoad.RemoveRoadStation(stop_b);
            return false;
        }

        local engine_id = this.GetBestRoadEngine(cargo_id);
        if (engine_id == null) {
            AIRoad.RemoveRoadStation(stop_a); AIRoad.RemoveRoadStation(stop_b); AIRoad.RemoveRoadDepot(depot_tile);
            AILog.Warning("[HQ Bus] No compatible bus engine; rolled back route infrastructure.");
            return false;
        }
        local buses = this.LaunchBusPair(depot_tile, engine_id, stop_a, stop_b);
        if (buses == null || buses.len() == 0) {
            AIRoad.RemoveRoadStation(stop_a); AIRoad.RemoveRoadStation(stop_b); AIRoad.RemoveRoadDepot(depot_tile);
            AILog.Warning("[HQ Bus] No bus entered service; rolled back route infrastructure.");
            return false;
        }
        this.RegisterRoadRoute(hq_town_id, hq_town_id, stop_a, stop_b, buses);
        AILog.Info("[HQ Bus] Route operational in " + town_name + " (Dist: " + AIMap.DistanceManhattan(stop_a, stop_b) + " tiles).");
        return true;
    }

    function BuildPiggybackBusRoute(town_id) {
        local town_name = AITown.GetName(town_id);
        local center = AITown.GetLocation(town_id);
        local cargo_id = this.GetPassengerCargoID();
        if (cargo_id == null) return false;

        local rival_station_tile = this.FindRivalStationInTown(town_id);
        if (rival_station_tile == null) return false;

        AIRoad.SetCurrentRoadType(AIRoad.ROADTYPE_ROAD);

        local stop_a = this.BuildUncoveredDriveThroughStop(rival_station_tile, 1, 5, null);
        if (stop_a == null) return false;

        local stop_b = this.BuildUncoveredDriveThroughStop(center, 7, 16, stop_a);
        if (stop_b == null) {
            AIRoad.RemoveRoadStation(stop_a);
            return false;
        }

        local depot_tile = this.BuildDepotNear(stop_a);
        if (depot_tile == null) depot_tile = this.BuildDepotNear(stop_b);
        if (depot_tile == null) {
            AIRoad.RemoveRoadStation(stop_a);
            AIRoad.RemoveRoadStation(stop_b);
            return false;
        }

        local engine_id = this.GetBestRoadEngine(cargo_id);
        if (engine_id == null) {
            AIRoad.RemoveRoadStation(stop_a); AIRoad.RemoveRoadStation(stop_b); AIRoad.RemoveRoadDepot(depot_tile);
            return false;
        }
        local buses = this.LaunchBusPair(depot_tile, engine_id, stop_a, stop_b);
        if (buses == null || buses.len() == 0) {
            AIRoad.RemoveRoadStation(stop_a); AIRoad.RemoveRoadStation(stop_b); AIRoad.RemoveRoadDepot(depot_tile);
            AILog.Warning("[Poach] No feeder bus entered service; rolled back route infrastructure.");
            return false;
        }
        this.RegisterRoadRoute(town_id, town_id, stop_a, stop_b, buses);
        AILog.Warning("[Poach] Feeder bus route operational in rival hub " + town_name);
        return true;
    }

    // Finds a straight flat road tile NOT covered by our existing bus stops and >= 8 tiles from other_stop
    function BuildUncoveredDriveThroughStop(center_tile, min_r, max_r, other_stop) {
        local cx = AIMap.GetTileX(center_tile);
        local cy = AIMap.GetTileY(center_tile);
        local pass_id = this.GetPassengerCargoID();

        for (local r = min_r; r <= max_r; r++) {
            for (local x = cx - r; x <= cx + r; x++) {
                for (local y = cy - r; y <= cy + r; y++) {
                    local t = AIMap.GetTileIndex(x, y);
                    if (!AIMap.IsValidTile(t) || !AIRoad.IsRoadTile(t)) continue;
                    if (AITile.GetSlope(t) != AITile.SLOPE_FLAT) continue;
                    if (AIRoad.GetNeighbourRoadCount(t) != 2) continue;

                    // Enforce >= 8 tiles distance from partner stop so fares are profitable
                    if (other_stop != null && AIMap.DistanceManhattan(t, other_stop) < 8) continue;

                    // Skip if already within 6 tiles of any of our existing stations
                    if (this.IsNearMyStation(t, 6)) continue;

                    // Ensure actual passenger demand exists on this block
                    if (AITile.GetCargoProduction(t, pass_id, 1, 1, 3) < 6) continue;

                    local east = AIMap.GetTileIndex(x + 1, y);
                    local west = AIMap.GetTileIndex(x - 1, y);
                    local north = AIMap.GetTileIndex(x, y - 1);
                    local south = AIMap.GetTileIndex(x, y + 1);

                    if (AIRoad.IsRoadTile(east) && AIRoad.IsRoadTile(west)) {
                        if (AIRoad.BuildDriveThroughRoadStation(t, east, AIRoad.ROADVEHTYPE_BUS, AIStation.STATION_NEW)) return t;
                    }
                    if (AIRoad.IsRoadTile(north) && AIRoad.IsRoadTile(south)) {
                        if (AIRoad.BuildDriveThroughRoadStation(t, south, AIRoad.ROADVEHTYPE_BUS, AIStation.STATION_NEW)) return t;
                    }
                }
            }
        }
        return null;
    }

    function IsNearMyStation(tile, min_dist) {
        local stations = AIStationList(AIStation.STATION_ANY);
        foreach (st_id, _ in stations) {
            local st_loc = AIStation.GetLocation(st_id);
            if (AIMap.DistanceManhattan(tile, st_loc) < min_dist) return true;
        }
        return false;
    }

    function BuildDepotNear(road_tile) {
        local cx = AIMap.GetTileX(road_tile);
        local cy = AIMap.GetTileY(road_tile);
        for (local r = 1; r <= 4; r++) {
            for (local x = cx - r; x <= cx + r; x++) {
                for (local y = cy - r; y <= cy + r; y++) {
                    local dep = AIMap.GetTileIndex(x, y);
                    if (!AIMap.IsValidTile(dep) || !AITile.IsBuildable(dep) || AITile.GetSlope(dep) != AITile.SLOPE_FLAT) continue;

                    local offsets = [[1,0], [-1,0], [0,1], [0,-1]];
                    foreach (off in offsets) {
                        local adj = AIMap.GetTileIndex(x + off[0], y + off[1]);
                        if (AIMap.IsValidTile(adj) && AIRoad.IsRoadTile(adj)) {
                            if (AIRoad.BuildRoadDepot(dep, adj)) {
                                // Building a depot may already create its entrance road
                                // when the front tile is an existing road. Do not issue a
                                // duplicate BuildRoad command: it can fail with
                                // ERR_ALREADY_BUILT and make us remove a valid depot.
                                local front = AIRoad.GetRoadDepotFrontTile(dep);
                                if (front == adj && AIRoad.AreRoadTilesConnected(dep, front)) return dep;

                                // Some map/road configurations leave the entrance
                                // disconnected; build it only when it is actually missing.
                                local connected = false;
                                if (front == adj && AIRoad.BuildRoad(dep, front))
                                    connected = AIRoad.AreRoadTilesConnected(dep, front);
                                if (connected) return dep;

                                local reason = AIError.GetLastErrorString();
                                AILog.Warning("[HQ Bus] Depot entrance failed at tile " + dep +
                                    " (front " + front + "): " + reason + ". Trying another site.");
                                AIRoad.RemoveRoadDepot(dep);
                            }
                        }
                    }
                }
            }
        }
        return null;
    }

    function LaunchBusPair(depot_tile, engine_id, stop_a, stop_b) {
        local launched = [];
        local first = AIVehicle.BuildVehicle(depot_tile, engine_id);
        if (!AIVehicle.IsValidVehicle(first)) return null;
        if (!AIOrder.AppendOrder(first, stop_a, AIOrder.OF_NONE) ||
            !AIOrder.AppendOrder(first, stop_b, AIOrder.OF_NONE) ||
            !AIVehicle.StartStopVehicle(first)) {
            AIVehicle.SellVehicle(first);
            return null;
        }
        launched.append(first);
        local second = AIVehicle.BuildVehicle(depot_tile, engine_id);
        if (AIVehicle.IsValidVehicle(second)) {
            if (!AIOrder.ShareOrders(second, first) || !AIVehicle.StartStopVehicle(second)) {
                AILog.Warning("[Road] Second bus failed to enter service; retaining first bus.");
                AIVehicle.SellVehicle(second);
            } else {
                launched.append(second);
            }
        } else {
            AILog.Warning("[Road] Second bus purchase failed; continuing with one bus.");
        }
        return launched;
    }

    function RegisterRoadRoute(origin, destination, stop_a, stop_b, vehicles) {
        if (this.company_state == null) return;
        local station_a = AIStation.GetStationID(stop_a);
        local station_b = AIStation.GetStationID(stop_b);
        if (!AIStation.IsValidStation(station_a) || !AIStation.IsValidStation(station_b)) {
            AILog.Warning("[Road] Service started but station IDs could not be verified; route registry skipped.");
            return;
        }
        local route_id = this.company_state.RegisterRoute("road", origin, destination, [station_a, station_b], vehicles);
        if (route_id != null) this.company_state.SetRouteStatus(route_id, "operational");
    }

    function GetBestRoadEngine(cargo_id) {
        local engines = AIEngineList(AIVehicle.VT_ROAD);
        engines.Valuate(AIEngine.CanRefitCargo, cargo_id);
        engines.KeepValue(1);
        engines.Valuate(AIEngine.GetMaxSpeed);
        engines.Sort(AIList.SORT_BY_VALUE, false);
        return engines.IsEmpty() ? null : engines.Begin();
    }

    function GetPassengerCargoID() {
        local cargos = AICargoList();
        cargos.Valuate(AICargo.HasCargoClass, AICargo.CC_PASSENGERS);
        cargos.KeepValue(1);
        return cargos.IsEmpty() ? null : cargos.Begin();
    }

    function FindRivalStationInTown(town_id, rival_company = null) {
        local center = AITown.GetLocation(town_id);
        local cx = AIMap.GetTileX(center);
        local cy = AIMap.GetTileY(center);
        for (local x = cx - 12; x <= cx + 12; x++) {
            for (local y = cy - 12; y <= cy + 12; y++) {
                local t = AIMap.GetTileIndex(x, y);
                if (!AIMap.IsValidTile(t)) continue;
                local owner = AITile.GetOwner(t);
                if (owner != this.company_id && owner != AICompany.COMPANY_INVALID &&
                    (rival_company == null || owner == rival_company) && AITile.IsStationTile(t)) return t;
            }
        }
        return null;
    }

    function IsAreaOccupied(center_tile, radius) {
        local cx = AIMap.GetTileX(center_tile);
        local cy = AIMap.GetTileY(center_tile);
        for (local x = cx - radius; x <= cx + radius; x++) {
            for (local y = cy - radius; y <= cy + radius; y++) {
                local t = AIMap.GetTileIndex(x, y);
                if (!AIMap.IsValidTile(t)) continue;
                local owner = AITile.GetOwner(t);
                if (owner != this.company_id && owner != AICompany.COMPANY_INVALID) return true;
            }
        }
        return false;
    }
}
