class AirBuilder {
    company_id = null;
    company_state = null;

    constructor(comp_id, state = null) {
        this.company_id = comp_id;
        this.company_state = state;
    }

    function BuildAirportPair(hq_town_id, avoid_competitors) {
        local configuration = this.GetBestAirportConfiguration();
        if (configuration == null) {
            AILog.Info("[Air] No airport/aircraft combination is currently buildable.");
            return false;
        }

        local airport_type = configuration.airport_type;
        local plane_id = configuration.plane_id;
        AILog.Info("[Air] Cost-ranked selection: " + AIEngine.GetName(plane_id) +
            "; annual aircraft running cost=" + configuration.aircraft_running_cost +
            "; annual airport maintenance (pair)=" + configuration.airport_maintenance +
            "; passenger capacity=" + AIEngine.GetCapacity(plane_id) + ".");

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

    function ManageUnprofitableRoutes(company_state) {
        if (company_state == null) return;
        foreach (route in company_state.routes) {
            if (typeof(route) != "table" || !("mode" in route) || route.mode != "air") continue;
            if (!("status" in route) || route.status == "retired") continue;

            // Retire only a materially loss-making route. Route profit includes
            // both aircraft profit and the annual maintenance of both airports.
            if (route.status != "retiring" && "profit_last_year" in route &&
                route.profit_last_year < -1000000) {
                route.status = "retiring";
                route.depot_command_sent <- false;
                AILog.Warning("[Air] Retiring loss-making route " + route.id +
                    "; previous-year net profit after airport maintenance=" + route.profit_last_year + ".");
            }
            if (route.status != "retiring") continue;

            local active_vehicle = false;
            if ("vehicles" in route && typeof(route.vehicles) == "array") {
                foreach (vehicle_id in route.vehicles) {
                    if (!AIVehicle.IsValidVehicle(vehicle_id)) continue;
                    if (AIVehicle.IsStoppedInDepot(vehicle_id)) {
                        if (AIVehicle.SellVehicle(vehicle_id)) {
                            AILog.Info("[Air] Sold retired aircraft " + vehicle_id + ".");
                            continue;
                        }
                        active_vehicle = true;
                        continue;
                    }

                    active_vehicle = true;
                    if (AIVehicle.IsInDepot(vehicle_id)) {
                        AIVehicle.StartStopVehicle(vehicle_id);
                    } else if (!route.depot_command_sent) {
                        if (AIVehicle.SendVehicleToDepot(vehicle_id)) {
                            route.depot_command_sent = true;
                            AILog.Info("[Air] Sending retired aircraft " + vehicle_id + " to its hangar.");
                        }
                    }
                }
            }

            if (active_vehicle) continue;
            local airports_removed = true;
            if ("stations" in route && typeof(route.stations) == "array") {
                foreach (station_id in route.stations) {
                    if (!AIStation.IsValidStation(station_id)) continue;
                    local airport_tile = AIStation.GetLocation(station_id);
                    if (AITile.IsStationTile(airport_tile) && !AIAirport.RemoveAirport(airport_tile)) {
                        airports_removed = false;
                        AILog.Warning("[Air] Could not remove an unused airport for retired route " + route.id + ".");
                    }
                }
            }
            if (airports_removed) {
                route.status = "retired";
                AILog.Warning("[Air] Retired route " + route.id + "; removed its airport infrastructure.");
            }
        }
    }

    function GetBestAirportConfiguration() {
        // Rank airport/aircraft combinations by useful passenger throughput
        // per annual operating burden. Airport maintenance is charged every
        // economy-month; aircraft running cost is already per economy-year.
        local candidates = [
            AIAirport.AT_SMALL,
            AIAirport.AT_COMMUTER,
            AIAirport.AT_LARGE,
            AIAirport.AT_METROPOLITAN,
            AIAirport.AT_INTERNATIONAL,
            AIAirport.AT_INTERCON
        ];
        local best = null;
        local best_score = -1.0;
        foreach (at in candidates) {
            if (!AIAirport.IsValidAirportType(at)) continue;
            local plane = this.GetBestAircraft(at);
            if (plane == null) continue;
            local airport_maintenance = AIAirport.GetMonthlyMaintenanceCost(at) * 24;
            local aircraft_running = AIEngine.GetRunningCost(plane);
            local annual_burden = airport_maintenance + aircraft_running +
                (AIEngine.GetPrice(plane) / 5);
            if (annual_burden <= 0) annual_burden = 1;
            local throughput = AIEngine.GetCapacity(plane) * AIEngine.GetMaxSpeed(plane);
            local score = throughput.tofloat() / annual_burden.tofloat();
            if (score > best_score) {
                best_score = score;
                best = {
                    airport_type = at,
                    plane_id = plane,
                    score = score,
                    airport_maintenance = airport_maintenance,
                    aircraft_running_cost = aircraft_running
                };
            }
        }
        return best;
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
            // Do not use helicopters on runway airports.
            engines.RemoveValue(AIAirport.PT_HELICOPTER);
        }

        local best = null;
        local best_score = -1.0;
        foreach (engine, _ in engines) {
            local capacity = AIEngine.GetCapacity(engine);
            local speed = AIEngine.GetMaxSpeed(engine);
            local annual_burden = AIEngine.GetRunningCost(engine) +
                (AIEngine.GetPrice(engine) / 5);
            if (capacity <= 0 || speed <= 0 || annual_burden <= 0) continue;
            local score = (capacity * speed).tofloat() / annual_burden.tofloat();
            if (score > best_score) {
                best_score = score;
                best = engine;
            }
        }
        return best;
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
