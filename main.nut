class IdleBot extends GSController {
    TARGET_AP_WIDTH  = 9;
    TARGET_AP_HEIGHT = 11;
    TARGET_TOWN_POP  = 1000000;

    held_vehicles = {};
    selling_vehicles = {};
    upgrade_cooldown = {};
    service_cooldown = {};
    mail_town_cooldown = {};
    mail_rebuilt_tier = {};
    last_build_tick = 0;
    expand_phase = 0;
    focus_town = -1;
    known_competitors = {};
    announced_routes = {};
    warned_caps = {};
    protected_stations = {};
    script_built_tiles = {};
    known_town_stop_counts = {};
    blocked_tiles = {};
    town_cooldown = {};

    function Save() {
        return { focus_town = this.focus_town, expand_phase = this.expand_phase };
    }

    function Load(version, data) {
        if (data != null) {
            if (data.rawin("focus_town")) this.focus_town = data.focus_town;
            if (data.rawin("expand_phase")) this.expand_phase = data.expand_phase;
        }
    }

    function ProtectAllExistingStations() {
        local mode = GSCompanyMode(GSCompany.COMPANY_FIRST);
        if (!GSCompanyMode.IsValid()) return;
        foreach (st_id, _ in GSStationList(GSStation.STATION_ANY)) {
            this.protected_stations[st_id] <- GSController.GetTick() + 9999999;
        }
    }

    function MarkStationProtected(tile) {
        this.script_built_tiles[tile] <- true;
        local st_id = GSStation.GetStationID(tile);
        if (GSStation.IsValidStation(st_id)) {
            this.protected_stations[st_id] <- GSController.GetTick();
        }
        local tid = GSTile.GetClosestTown(tile);
        if (GSTown.IsValidTown(tid) && this.known_town_stop_counts.rawin(tid)) {
            this.known_town_stop_counts[tid] = this.known_town_stop_counts[tid] + 1;
        }
    }

    // Returns true if the station was placed manually by the player (not auto-built by the script)
    function IsPlayerManualStation(st_id) {
        if (!GSStation.IsValidStation(st_id)) return false;
        local st_tile = GSStation.GetLocation(st_id);
        return !this.script_built_tiles.rawin(st_tile);
    }

    last_road_cleanup_tick = 0;
    last_rail_fail_reason = "";

    // Removes derelict company-owned dead-end road stubs and orphaned bridges not serving any station, depot, or airport reserve
    function CleanDerelictRoadInfrastructure(force = false) {
        local now = GSController.GetTick();
        if (!force && (now - this.last_road_cleanup_tick) < 6000) return;
        this.last_road_cleanup_tick = now;

        // Build lookup of tiles occupied by road vehicles or protected airport reserve signs
        local busy_tiles = {};
        foreach (v_id, _ in GSVehicleList()) {
            if (GSVehicle.GetVehicleType(v_id) == GSVehicle.VT_ROAD) {
                busy_tiles[GSVehicle.GetLocation(v_id)] <- true;
            }
        }

        local protected_centers = [];
        foreach (st_id, _ in GSStationList(GSStation.STATION_AIRPORT)) {
            protected_centers.append(GSStation.GetLocation(st_id));
        }

        local removed_bridges = 0;
        local removed_stubs = 0;

        // Anchor scan around all towns and our stations/depots (radius 25) so we never scan empty ocean/wilderness
        local scan_anchors = [];
        foreach (t_id, _ in GSTownList()) scan_anchors.append(GSTown.GetLocation(t_id));
        foreach (st_id, _ in GSStationList(GSStation.STATION_ANY)) scan_anchors.append(GSStation.GetLocation(st_id));

        local visited = {};
        foreach (anchor in scan_anchors) {
            local ax = GSMap.GetTileX(anchor);
            local ay = GSMap.GetTileY(anchor);

            for (local dx = -22; dx <= 22; dx++) {
                for (local dy = -22; dy <= 22; dy++) {
                    local t = GSMap.GetTileIndex(ax + dx, ay + dy);
                    if (!GSMap.IsValidTile(t) || visited.rawin(t)) continue;
                    visited[t] <- true;

                    if (GSTile.GetOwner(t) != GSCompany.COMPANY_FIRST) continue;
                    if (busy_tiles.rawin(t) || GSTile.IsStationTile(t) || GSRoad.IsRoadDepotTile(t)) continue;

                    // Skip 9x11 airport reserve road stubs
                    local near_ap = false;
                    foreach (ap_t in protected_centers) {
                        if (abs(GSMap.GetTileX(t) - GSMap.GetTileX(ap_t)) <= 12 && abs(GSMap.GetTileY(t) - GSMap.GetTileY(ap_t)) <= 12) {
                            near_ap = true;
                            break;
                        }
                    }
                    if (near_ap) continue;

                    // 1. Demolish orphaned company road bridges whose portal leads to a dead end (<= 1 connected neighbor)
                    if (GSBridge.IsBridgeTile(t) && GSBridge.GetBridgeVehicleType(t) == GSVehicle.VT_ROAD) {
                        local other_end = GSBridge.GetOtherBridgeEnd(t);
                        if (this.CountConnectedRoadNeighbors(t) <= 1 || (GSMap.IsValidTile(other_end) && this.CountConnectedRoadNeighbors(other_end) <= 1)) {
                            if (GSTile.DemolishTile(t)) {
                                removed_bridges++;
                            }
                        }
                        continue;
                    }

                    // 2. Trim company-owned dead-end rural/suburban road stubs (<= 1 connected road neighbor)
                    if (GSRoad.IsRoadTile(t) && this.CountConnectedRoadNeighbors(t) <= 1) {
                        local near_town = GSTile.GetClosestTown(t);
                        if (GSTown.IsValidTown(near_town) && GSTile.GetDistanceManhattanToTile(t, GSTown.GetLocation(near_town)) > 6) {
                            if (GSTile.DemolishTile(t)) {
                                removed_stubs++;
                            }
                        }
                    }
                }
            }
        }

        if (removed_bridges > 0 || removed_stubs > 0) {
            GSLog.Info("Road Cleanup: Removed " + removed_bridges + " orphaned bridge(s) and " + removed_stubs + " dead-end road stub(s).");
        }
    }

    // Removes any buoy not actively referenced in a ship's order list (eliminates buoy spam & upkeep)
    function CleanUnreferencedBuoys() {
        local used_buoy_tiles = {};
        foreach (v_id, _ in GSVehicleList()) {
            if (GSVehicle.GetVehicleType(v_id) != GSVehicle.VT_WATER) continue;
            local cnt = GSOrder.GetOrderCount(v_id);
            for (local i = 0; i < cnt; i++) {
                if (GSOrder.IsGotoWaypointOrder(v_id, i)) {
                    used_buoy_tiles[GSOrder.GetOrderDestination(v_id, i)] <- true;
                }
            }
        }

        local removed = 0;
        foreach (wp_id, _ in GSWaypointList(GSWaypoint.WAYPOINT_BUOY)) {
            local wt = GSWaypoint.GetLocation(wp_id);
            if (!used_buoy_tiles.rawin(wt) && GSMarine.RemoveBuoy(wt)) {
                removed++;
            }
        }
        if (removed > 0) {
            GSLog.Info("Startup Cleanup: Removed " + removed + " unused buoy(s) to clear sea clutter & upkeep.");
        }
    }

    // Startup sweep: detects ships with unreachable docks, attempts reassignment, or recalls & sells stranded ships
    function StartupMaritimeCleanup() {
        local recalled = 0;
        local sold = 0;

        foreach (v_id, _ in GSVehicleList()) {
            if (GSVehicle.GetVehicleType(v_id) != GSVehicle.VT_WATER) continue;

            local cur_w = this.GetDockWaterEntry(GSVehicle.GetLocation(v_id));
            local reachable = true;
            local dock_orders = 0;
            local cnt = GSOrder.GetOrderCount(v_id);

            for (local i = 0; i < cnt; i++) {
                if (GSOrder.IsGotoStationOrder(v_id, i)) {
                    dock_orders++;
                    local dest_w = this.GetDockWaterEntry(GSOrder.GetOrderDestination(v_id, i));
                    if (!GSMap.IsValidTile(cur_w) || !GSMap.IsValidTile(dest_w) || this.FindWaterPath(cur_w, dest_w, 4500) == null) {
                        reachable = false;
                        break;
                    }
                }
            }

            if (dock_orders < 2 || !reachable) {
                // Try to reassign to a valid reachable dock pair first
                if (this.ReassignVehicleRoute(v_id)) continue;

                // Otherwise wipe broken orders and send to nearest reachable water depot to sell
                this.ClearAllVehicleOrders(v_id, true);
                this.selling_vehicles[v_id] <- true;
                if (GSVehicle.GetState(v_id) == GSVehicle.VS_IN_DEPOT) {
                    delete this.selling_vehicles[v_id];
                    GSVehicle.SellVehicle(v_id);
                    sold++;
                } else {
                    GSVehicle.SendVehicleToDepot(v_id);
                    recalled++;
                }
            }
        }

        if (recalled > 0 || sold > 0) {
            GSLog.Info("Startup Cleanup: Sold " + sold + " and recalled " + recalled + " stranded ship(s).");
        }
        this.CleanUnreferencedBuoys();
    }

    function Start() {
        GSLog.Info("Smart Idle Dominance Manager (v89.2 - Maritime & Sub-Arctic/Desert Full Empire) active.");
        this.selling_vehicles = {};
    upgrade_cooldown = {};
    service_cooldown = {};
    mail_town_cooldown = {};
    mail_rebuilt_tier = {};
        this.rebuilding_towns = {};
        this.ScanCompetitors();
        this.ProtectAllExistingStations();
        this.StartupMaritimeCleanup();
        this.CleanDerelictRoadInfrastructure(true);

        while (true) {
            local mode = GSCompanyMode(GSCompany.COMPANY_FIRST);
            if (GSCompanyMode.IsValid()) {
                local min_cash    = GSController.GetSetting("min_cash_reserve") * 1000;
                local cargo_req   = GSController.GetSetting("cargo_scale_thresh");
                local target_rat  = GSController.GetSetting("target_station_rating");
                local max_route   = GSController.GetSetting("max_veh_per_route");
                local max_town_st = GSController.GetSetting("max_stations_per_town");
                local bus_gap     = GSController.GetSetting("bus_min_spacing");
                local upg_mode    = GSController.GetSetting("upgrade_mode");
                local can_bus     = GSController.GetSetting("allow_expansion") == 1;
                local can_cargo   = GSController.GetSetting("allow_cargo_expansion") == 1;
                local can_air     = GSController.GetSetting("allow_air_expansion") == 1;
                local max_payback = GSController.GetSetting("max_payback_years");

                // Fallback when running inside an older .scn file whose header lacks newer settings
                if (cargo_req < 50) cargo_req = 250;
                if (target_rat < 50) target_rat = 72;
                if (max_route < 1) max_route = 8;
                if (max_town_st < 3) max_town_st = 4;
                if (max_payback < 2) max_payback = 5;
                if (!can_bus && !can_cargo && !can_air) {
                    can_bus = true;
                    can_cargo = true;
                    can_air = true;
                }

                this.RepayLoanIfSurplus(min_cash);
                this.CheckCompetitorBankruptcies(min_cash, max_payback);
                this.PruneExcessTownStations(max_town_st);
                this.ManageFleet(min_cash, cargo_req, target_rat, max_route, upg_mode);

                if (GSController.GetSetting("autobuy_rail") == 1) {
                    this.ActivateEmptyRailStations(min_cash, max_payback);
                }
                if (GSController.GetSetting("autobuy_air") == 1) {
                    this.ActivateIdleAirports(min_cash);
                }
                if (GSController.GetSetting("autobuy_road") == 1) {
                    this.ActivateEmptyRoadStations(min_cash);
                    this.ActivateAllCityMailNetworks(min_cash);
                }
                this.CleanClusteredStations();
                this.CleanDerelictRoadInfrastructure(false);
                this.ProcessTownRebuilds();
                if (bus_gap > 0) {
                    this.PreventBusBunching(bus_gap);
                }

                local interval_ticks = (GSVehicleList().Count() == 0) ? 300 : 1500;

                if ((GSController.GetTick() - this.last_build_tick) > interval_ticks) {
                    this.last_build_tick = GSController.GetTick();
                    local can_ship = true;
                if ((can_bus || can_cargo || can_air || can_ship) && this.HuntSubsidies(min_cash, max_payback, can_bus, can_cargo, can_air)) {
                        this.RepayUnusedLoanCash(min_cash);
                        this.Sleep(150);
                        continue;
                    }
                    local can_rail = GSController.GetSetting("autobuy_rail") == 1;
                    for (local attempt = 0; attempt < 5; attempt++) {
                        local phase = (this.expand_phase + attempt) % 5;
                        if (phase == 0 && can_rail) {
                            this.BuildProfitableExpressRailRoute(min_cash, max_payback);
                            this.expand_phase = 1;
                            break;
                        } else if (phase == 1 && can_air) {
                            this.BuildProfitableAirRoute(min_cash, max_payback);
                            this.expand_phase = 2;
                            break;
                        } else if (phase == 2 && can_ship) {
                            this.BuildProfitableShipRoute(min_cash, max_payback);
                            this.expand_phase = 3;
                            break;
                        } else if (phase == 3 && can_cargo) {
                            this.BuildProfitableCargoRoute(min_cash, max_payback);
                            this.expand_phase = 4;
                            break;
                        } else if (phase == 4 && can_bus) {
                            this.GrowFocusTownAndCompete(min_cash, max_payback);
                            this.expand_phase = 0;
                            break;
                        }
                    }
                    this.RepayUnusedLoanCash(40000);
                }
            }
            this.Sleep(150);
        }
    }

    function GetVehicleCapInfo(v_type) {
        local setting_name = "";
        local reserve_buffer = 2;
        if (v_type == GSVehicle.VT_RAIL) { setting_name = "vehicle.max_trains"; reserve_buffer = 5; }
        else if (v_type == GSVehicle.VT_ROAD) { setting_name = "vehicle.max_roadveh"; reserve_buffer = 4; }
        else if (v_type == GSVehicle.VT_WATER) { setting_name = "vehicle.max_ships"; reserve_buffer = 2; }
        else if (v_type == GSVehicle.VT_AIR) { setting_name = "vehicle.max_aircraft"; reserve_buffer = 2; }

        local max_allowed = GSGameSettings.IsValid(setting_name) ? GSGameSettings.GetValue(setting_name) : 500;
        local current_count = 0;
        foreach (v_id, _ in GSVehicleList()) {
            if (GSVehicle.GetVehicleType(v_id) == v_type) current_count++;
        }
        return {
            current = current_count,
            max = max_allowed,
            usable_max = (max_allowed > reserve_buffer) ? (max_allowed - reserve_buffer) : max_allowed
        };
    }

    function HasVehicleSlot(v_type, slots_needed) {
        local info = this.GetVehicleCapInfo(v_type);
        if ((info.current + slots_needed) <= info.usable_max) return true;
        if (!this.warned_caps.rawin(v_type)) {
            this.warned_caps[v_type] <- true;
            GSLog.Info("Vehicle cap reached for type " + v_type + " (" + info.current + "/" + info.max + ").");
        }
        return false;
    }

    function TryRecycleLowestProfitVehicle(v_type) {
        local worst_id = -1;
        local worst_profit = 999999999;
        foreach (v_id, _ in GSVehicleList()) {
            if (GSVehicle.GetVehicleType(v_id) != v_type || this.HasTransferOrder(v_id) || (GSVehicle.GetAge(v_id) / 365) < 2) continue;
            local prof = GSVehicle.GetProfitLastYear(v_id);
            if (prof < worst_profit) {
                worst_profit = prof;
                worst_id = v_id;
            }
        }
        if (worst_id != -1 && worst_profit < 5000) {
            if (GSVehicle.GetState(worst_id) == GSVehicle.VS_IN_DEPOT) {
                GSVehicle.SellVehicle(worst_id);
                return true;
            } else {
                GSVehicle.SendVehicleToDepot(worst_id);
            }
        }
        return false;
    }

    function SendROIAdvisoryNews(title_text, cargo_id, st_tile) {
        if (this.announced_routes.rawin(title_text)) return;
        this.announced_routes[title_text] <- true;
        GSNews.Create(GSNews.NT_GENERAL, title_text, GSCompany.COMPANY_FIRST, GSNews.NR_TILE, st_tile);
        GSLog.Info("[ROI NEWS] " + title_text);
    }

    function IsAutoBuyEnabled(v_type) {
        if (v_type == GSVehicle.VT_RAIL) return GSController.GetSetting("autobuy_rail") == 1;
        if (v_type == GSVehicle.VT_ROAD) return GSController.GetSetting("autobuy_road") == 1;
        if (v_type == GSVehicle.VT_WATER) return GSController.GetSetting("autobuy_water") == 1;
        if (v_type == GSVehicle.VT_AIR) return GSController.GetSetting("autobuy_air") == 1;
        return false;
    }

    // Only repays loan chunks from genuine cash surplus ABOVE min_cash (GBP 500k) + a GBP 100k construction buffer
    function RepayLoanIfSurplus(min_cash) {
        local cash = GSCompany.GetBankBalance(GSCompany.COMPANY_FIRST);
        local loan = GSCompany.GetLoanAmount();
        local interval = GSCompany.GetLoanInterval();
        local safe_floor = min_cash + 100000;

        if (loan > 0 && cash > (safe_floor + interval * 2)) {
            GSCompany.SetLoanAmount(loan - interval);
        }
    }

    function RepayUnusedLoanCash(keep_buffer) {
        local cash = GSCompany.GetBankBalance(GSCompany.COMPANY_FIRST);
        local loan = GSCompany.GetLoanAmount();
        local interval = GSCompany.GetLoanInterval();
        while (loan > 0 && cash > (keep_buffer + interval)) {
            loan -= interval;
            cash -= interval;
            GSCompany.SetLoanAmount(loan);
        }
    }

    // Allows taking loans to maintain min_cash reserve + cover CAPEX whenever the build passes max_payback_years ROI
    function EnsureOperatingProfitFunds(min_cash, capex_needed, roi_approved = false) {
        local cash = GSCompany.GetBankBalance(GSCompany.COMPANY_FIRST);
        local loan = GSCompany.GetLoanAmount();

        // Recognize OpenTTD Infinite Money mode (large negative balance with GBP 0 loan)
        if (cash < -500000 && loan == 0) return true;

        // If cash already covers min_cash reserve + full capex, proceed without touching loans
        if (cash >= (min_cash + capex_needed)) return true;

        // Check quarterly operating profit (excluding capital expenses)
        local q_inc = GSCompany.GetQuarterlyIncome(GSCompany.COMPANY_FIRST, GSCompany.CURRENT_QUARTER);
        local q_exp = GSCompany.GetQuarterlyExpenses(GSCompany.COMPANY_FIRST, GSCompany.CURRENT_QUARTER);
        local prev_inc = GSCompany.GetQuarterlyIncome(GSCompany.COMPANY_FIRST, 1);
        local prev_exp = GSCompany.GetQuarterlyExpenses(GSCompany.COMPANY_FIRST, 1);
        local op_profit = (q_inc - q_exp) > (prev_inc - prev_exp) ? (q_inc - q_exp) : (prev_inc - prev_exp);

        // If quarterly operating profit alone covers this expense, wait for organic cash instead of borrowing
        if (op_profit >= capex_needed && cash >= capex_needed) {
            return true;
        }

        // Allow borrowing to cover both min_cash reserve & capex when project passes max_payback_years (or starter fleet)
        if (roi_approved || GSVehicleList().Count() == 0) {
            local target_cash = min_cash + capex_needed;
            local shortfall = target_cash - cash;
            local max_loan = GSCompany.GetMaxLoanAmount();
            local interval = GSCompany.GetLoanInterval();
            local new_loan = loan + (((shortfall / interval) + 1) * interval);
            if (new_loan <= max_loan) {
                GSCompany.SetLoanAmount(new_loan);
                GSLog.Info("ROI-approved loan taken to preserve reserve + fund CAPEX (Loan: GBP " + new_loan + ")");
                return true;
            }
        }
        return false;
    }

    function ScanCompetitors() {
        for (local c = GSCompany.COMPANY_FIRST + 1; c <= GSCompany.COMPANY_LAST; c++) {
            if (GSCompany.ResolveCompanyID(c) != GSCompany.COMPANY_INVALID) {
                this.known_competitors[c] <- GSCompany.GetName(c);
            }
        }
    }

    function CheckCompetitorBankruptcies(min_cash, max_payback) {
        local closed_any = false;
        local to_remove = [];
        foreach (c_id, c_name in this.known_competitors) {
            if (GSCompany.ResolveCompanyID(c_id) == GSCompany.COMPANY_INVALID) {
                closed_any = true;
                to_remove.append(c_id);
            }
        }
        foreach (id in to_remove) delete this.known_competitors[id];
        this.selling_vehicles = {};
    upgrade_cooldown = {};
    service_cooldown = {};
    mail_town_cooldown = {};
    mail_rebuilt_tier = {};
        this.rebuilding_towns = {};
        this.ScanCompetitors();
        this.ProtectAllExistingStations();
        this.StartupMaritimeCleanup();
        this.CleanDerelictRoadInfrastructure(true);
        if (closed_any) {
            this.focus_town = -1;
            this.GrowFocusTownAndCompete(min_cash, max_payback);
        }
    }

    function PruneExcessTownStations(max_town_st) {
        local now = GSController.GetTick();
        local road_stations = GSStationList(GSStation.STATION_BUS_STOP);
        road_stations.AddList(GSStationList(GSStation.STATION_TRUCK_STOP));

        foreach (t_id, _ in GSTownList()) {
            local t_tile = GSTown.GetLocation(t_id);
            local town_sts = [];
            foreach (st_id, _ in road_stations) {
                if (GSTile.GetDistanceManhattanToTile(t_tile, GSStation.GetLocation(st_id)) <= 45) {
                    town_sts.append(st_id);
                }
            }
            local effective_max_st = this.GetTownStationCap(t_id);
            if (town_sts.len() > effective_max_st) {
                foreach (st_id in town_sts) {
                    if (this.protected_stations.rawin(st_id) && (now - this.protected_stations[st_id]) < 7500) continue;
                    if (GSVehicleList_Station(st_id).Count() > 0) continue;

                    local has_cargo = false;
                    foreach (c_id, _ in GSCargoList()) {
                        if (GSStation.GetCargoWaiting(st_id, c_id) > 0) {
                            has_cargo = true;
                            break;
                        }
                    }
                    if (!has_cargo && GSRoad.RemoveRoadStation(GSStation.GetLocation(st_id))) {
                        GSLog.Info("Pruned excess idle station in " + GSTown.GetName(t_id));
                        break;
                    }
                }
            }
        }
    }
    // Finds pre-built bus/truck stops that currently have 0 vehicles, builds a depot, and launches 2 vehicles
    // Launches 2 passenger aircraft between any existing airports that currently have 0 planes
    function ActivateIdleAirports(min_cash) {
        if (!this.HasVehicleSlot(GSVehicle.VT_AIR, 2)) return;

        local airports = GSStationList(GSStation.STATION_AIRPORT);
        if (airports.Count() < 2) return;

        local idle_aps = [];
        foreach (st_id, _ in airports) {
            if (GSVehicleList_Station(st_id).Count() == 0) {
                idle_aps.append(st_id);
            }
        }
        if (idle_aps.len() < 2) return;

        local pass_cargo = this.GetPassengerCargoID();
        // Use small-airport-safe filter (false = allow large planes if valid, fallback to small-safe)
        local best_plane = this.FindBestAircraft(pass_cargo, false);
        if (!GSEngine.IsValidEngine(best_plane)) best_plane = this.FindBestAircraft(pass_cargo, true);
        if (!GSEngine.IsValidEngine(best_plane)) return;

        for (local i = 0; i < idle_aps.len(); i++) {
            for (local j = i + 1; j < idle_aps.len(); j++) {
                local tile_a = GSStation.GetLocation(idle_aps[i]);
                local tile_b = GSStation.GetLocation(idle_aps[j]);
                local hangar_a = GSAirport.GetHangarOfAirport(tile_a);
                if (!GSMap.IsValidTile(hangar_a)) continue;

                local plane_cost = GSEngine.GetPrice(best_plane) * 2;
                if (!this.EnsureOperatingProfitFunds(min_cash, plane_cost)) return;

                local p1 = GSVehicle.BuildVehicle(hangar_a, best_plane);
                if (GSVehicle.IsValidVehicle(p1)) {
                    GSOrder.AppendOrder(p1, tile_a, GSOrder.OF_NONE);
                    GSOrder.AppendOrder(p1, tile_b, GSOrder.OF_NONE);
                    GSVehicle.StartStopVehicle(p1);

                    local p2 = GSVehicle.CloneVehicle(hangar_a, p1, true);
                    if (GSVehicle.IsValidVehicle(p2)) GSVehicle.StartStopVehicle(p2);

                    this.SendROIAdvisoryNews("Activated idle airports: " + GSStation.GetName(idle_aps[i]) + " <-> " + GSStation.GetName(idle_aps[j]), pass_cargo, tile_a);
                    return;
                }
            }
        }
    }

    // Removes redundant overlapping bus stops within 3 tiles of another stop in the same town
    function CleanClusteredStations() {
        local bus_sts = GSStationList(GSStation.STATION_BUS_STOP);
        local st_ids = [];
        foreach (st_id, _ in bus_sts) st_ids.append(st_id);

        for (local i = 0; i < st_ids.len(); i++) {
            for (local j = i + 1; j < st_ids.len(); j++) {
                local st_a = st_ids[i];
                local st_b = st_ids[j];
                if (!GSStation.IsValidStation(st_a) || !GSStation.IsValidStation(st_b)) continue;

                local t_a = GSStation.GetLocation(st_a);
                local t_b = GSStation.GetLocation(st_b);
                if (GSTile.GetDistanceManhattanToTile(t_a, t_b) <= 3) {
                    local cnt_a = GSVehicleList_Station(st_a).Count();
                    local cnt_b = GSVehicleList_Station(st_b).Count();
                    // Never demolish a station that currently has vehicles assigned to it
                    if (cnt_a > 0 && cnt_b > 0) continue;

                    local victim = (cnt_b == 0) ? st_b : st_a;
                    local v_tile = GSStation.GetLocation(victim);
                    if (GSRoad.RemoveRoadStation(v_tile)) {
                        GSLog.Info("Removed idle overlapping stop to improve spacing & cut upkeep.");
                        return;
                    }
                }
            }
        }
    }

    function ActivateEmptyRoadStations(min_cash) {
        if (!this.HasVehicleSlot(GSVehicle.VT_ROAD, 2)) return;

        // 1. Activate idle Bus Stops
        local bus_sts = GSStationList(GSStation.STATION_BUS_STOP);
        local empty_bus = [];
        foreach (st_id, _ in bus_sts) {
            if (GSVehicleList_Station(st_id).Count() == 0) empty_bus.append(st_id);
        }

        if (empty_bus.len() >= 2) {
            local pass_cargo = this.GetPassengerCargoID();
            local best_bus = this.FindBestRoadVehicleForCargo(pass_cargo);
            if (GSEngine.IsValidEngine(best_bus)) {
                for (local i = 0; i < empty_bus.len(); i++) {
                    for (local j = i + 1; j < empty_bus.len(); j++) {
                        local tile_a = GSStation.GetLocation(empty_bus[i]);
                        local tile_b = GSStation.GetLocation(empty_bus[j]);
                        local dist = GSTile.GetDistanceManhattanToTile(tile_a, tile_b);
                        if (dist < 3 || dist > 95) continue;
                        if (!this.IsRoadNetworkConnected(tile_a, tile_b)) continue;

                        local capex = (GSEngine.GetPrice(best_bus) * 2) + 6000;
                        if (!this.EnsureOperatingProfitFunds(min_cash, capex, true)) return;

                        local depot = this.BuildDepotNear(tile_a);
                        if (!GSMap.IsValidTile(depot)) continue;

                        local b1 = GSVehicle.BuildVehicle(depot, best_bus);
                        if (!GSVehicle.IsValidVehicle(b1)) { GSLog.Info("Diag: BuildVehicle failed (" + GSError.GetLastErrorString() + ") for engine " + GSEngine.GetName(best_bus)); } else {
                            local town_id = GSTile.GetClosestTown(tile_a);
                            if (GSTown.IsValidTown(town_id) && this.GetTownBusStopTiles(town_id).len() >= 2) {
                                this.AssignUniqueRandomTownOrders(b1, town_id);
                            } else {
                                GSOrder.AppendOrder(b1, tile_a, GSOrder.OF_NONE);
                                GSOrder.AppendOrder(b1, tile_b, GSOrder.OF_NONE);
                                GSVehicle.StartStopVehicle(b1);
                            }
                            local b2 = GSVehicle.CloneVehicle(depot, b1, true);
                            if (GSVehicle.IsValidVehicle(b2)) {
                                if (GSTown.IsValidTown(town_id) && this.GetTownBusStopTiles(town_id).len() >= 2) {
                                    this.AssignUniqueRandomTownOrders(b2, town_id);
                                } else {
                                    GSVehicle.StartStopVehicle(b2);
                                }
                            }
                            GSLog.Info("Activated idle bus line: " + GSStation.GetName(empty_bus[i]) + " <-> " + GSStation.GetName(empty_bus[j]));
                            return;
                        }
                    }
                }
            }
        }
    }

    // Selects the fastest NewGRF-compatible rail type that has BOTH a valid locomotive AND valid passenger wagons
    function SelectBestExpressRailType() {
        local pass_cargo = this.GetPassengerCargoID();
        local best_rt = GSRail.RAILTYPE_INVALID;
        local best_eff_spd = -1;

        foreach (rt, _ in GSRailTypeList()) {
            if (!GSRail.IsRailTypeAvailable(rt)) continue;

            local loco = this.FindBestTrainLoco(rt);
            local wag  = this.FindBestTrainWagon(rt, pass_cargo);
            if (!GSEngine.IsValidEngine(loco) || !GSEngine.IsValidEngine(wag)) continue;

            local loco_spd  = GSEngine.GetMaxSpeed(loco);
            local track_spd = GSRail.GetMaxSpeed(rt);
            local eff_spd   = (track_spd > 0 && track_spd < loco_spd) ? track_spd : loco_spd;

            if (eff_spd > best_eff_spd) {
                best_eff_spd = eff_spd;
                best_rt = rt;
            }
        }
        return best_rt;
    }

    function TownHasOurTrainStation(town_id) {
        local t_tile = GSTown.GetLocation(town_id);
        foreach (st_id, _ in GSStationList(GSStation.STATION_TRAIN)) {
            if (GSTile.GetDistanceManhattanToTile(t_tile, GSStation.GetLocation(st_id)) <= 48) return true;
        }
        return false;
    }

    function FindRailTerminalSite(town_id) {
        local center = GSTown.GetLocation(town_id);
        local cx = GSMap.GetTileX(center);
        local cy = GSMap.GetTileY(center);
        local pass_cargo = this.GetPassengerCargoID();
        local best_tile = -1;
        local best_score = -999999;

        for (local r = 3; r <= 18; r++) {
            for (local dx = -r; dx <= r; dx++) {
                for (local dy = -r; dy <= r; dy++) {
                    if (abs(dx) != r && abs(dy) != r) continue;
                    local tl = GSMap.GetTileIndex(cx + dx, cy + dy);
                    if (!GSMap.IsValidTile(tl)) continue;

                    local ok = true;
                    for (local ix = 0; ix < 14 && ok; ix++) {
                        for (local iy = 0; iy < 8; iy++) {
                            local t = GSMap.GetTileIndex(GSMap.GetTileX(tl) + ix, GSMap.GetTileY(tl) + iy);
                            if (!GSMap.IsValidTile(t) || GSTile.IsWaterTile(t) || !GSTile.IsBuildable(t) || GSTile.GetSlope(t) != GSTile.SLOPE_FLAT) {
                                ok = false; break;
                            }
                        }
                    }
                    if (!ok) continue;

                    local catch_val = GSCargo.IsValidCargo(pass_cargo) ? GSTile.GetCargoAcceptance(tl, pass_cargo, 14, 8, 4) : 6;
                    local score = (catch_val * 20) - r;
                    if (score > best_score) { best_score = score; best_tile = tl; }
                }
            }
            if (GSMap.IsValidTile(best_tile) && r >= 8) break;
        }
        return best_tile;
    }

    // Uses OpenTTD's native LevelTiles tool to flatten tile t (and a 3x3 pad if needed) to exact height target_h
    function FlattenTileToExactHeight(t, target_h) {
        if (!GSMap.IsValidTile(t) || GSTile.IsWaterTile(t) || GSTile.IsStationTile(t)) return false;

        // 1. Native single-tile LevelTiles first (matches OpenTTD's Landscaping "Level land" tool)
        GSTile.LevelTiles(t, t);
        if (GSTile.GetMinHeight(t) == target_h && GSTile.GetMaxHeight(t) == target_h) return true;

        local tx = GSMap.GetTileX(t);
        local ty = GSMap.GetTileY(t);
        local corners = [GSTile.SLOPE_N, GSTile.SLOPE_S, GSTile.SLOPE_E, GSTile.SLOPE_W];

        for (local pass = 0; pass < 6; pass++) {
            local min_h = GSTile.GetMinHeight(t);
            local max_h = GSTile.GetMaxHeight(t);
            if (min_h == target_h && max_h == target_h) return true;

            // Level a 3x3 pad around t first so steep cliffs don't block single-corner raises/lowers
            local p1 = GSMap.GetTileIndex(tx - 1, ty - 1);
            local p2 = GSMap.GetTileIndex(tx + 1, ty + 1);
            if (GSMap.IsValidTile(p1) && GSMap.IsValidTile(p2)) GSTile.LevelTiles(p1, p2);

            if (GSTile.GetMinHeight(t) < target_h) {
                foreach (c in corners) if (GSTile.GetMinHeight(t) < target_h) GSTile.RaiseTile(t, c);
            } else if (GSTile.GetMaxHeight(t) > target_h) {
                foreach (c in corners) if (GSTile.GetMaxHeight(t) > target_h) GSTile.LowerTile(t, c);
            }
            GSTile.LevelTiles(t, t);
        }
        return (GSTile.GetMinHeight(t) == target_h && GSTile.GetMaxHeight(t) == target_h);
    }

    // Grades cur & nxt to match prev's elevation so single-corner slopes (slope=1,2,4,8) never block straight track
    function GradeTileToMatchPrev(prev, cur, nxt) {
        if (GSRail.BuildRail(prev, cur, nxt)) return true;
        if (GSTile.IsWaterTile(cur) || GSTile.IsStationTile(cur)) return false;

        if (GSTile.HasTreeOnTile(cur)) GSTile.DemolishTile(cur);
        if (GSMap.IsValidTile(nxt) && !GSTile.IsWaterTile(nxt) && !GSTile.IsStationTile(nxt) && GSTile.HasTreeOnTile(nxt)) {
            GSTile.DemolishTile(nxt);
        }
        if (GSRail.BuildRail(prev, cur, nxt)) return true;

        local target_h = GSTile.GetMaxHeight(prev);
        this.FlattenTileToExactHeight(cur, target_h);
        if (GSRail.BuildRail(prev, cur, nxt)) return true;

        GSTile.LevelTiles(cur, nxt);
        return GSRail.BuildRail(prev, cur, nxt);
    }

    // Lays a continuous multi-waypoint track with slope leveling, bridges (up to 10 tiles), tunnels, final throat join, and PBS signals
    function BuildSignaledPolylineTrack(entry_prev_tile, waypoints, exit_next_tile, signal_dir_forward = true) {
        if (waypoints == null || waypoints.len() < 2) return false;
        local prev = entry_prev_tile;
        local step_count = 0;

        for (local w = 0; w < waypoints.len() - 1; w++) {
            local p1 = waypoints[w];
            local p2 = waypoints[w + 1];
            local x1 = GSMap.GetTileX(p1); local y1 = GSMap.GetTileY(p1);
            local x2 = GSMap.GetTileX(p2); local y2 = GSMap.GetTileY(p2);
            if (x1 == x2 && y1 == y2) continue;

            local dx = (x2 > x1) ? 1 : ((x2 < x1) ? -1 : 0);
            local dy = (y2 > y1) ? 1 : ((y2 < y1) ? -1 : 0);
            local cx = x1; local cy = y1;

            while (cx != x2 || cy != y2) {
                local cur = GSMap.GetTileIndex(cx, cy);
                local nxt = GSMap.GetTileIndex(cx + dx, cy + dy);
                if (!GSMap.IsValidTile(cur) || !GSMap.IsValidTile(nxt)) return false;
                if (prev == nxt || GSTile.GetDistanceManhattanToTile(prev, cur) != 1) {
                    this.last_rail_fail_reason = "Invalid turn geometry at (" + cx + "," + cy + ")";
                    return false;
                }

                if (!GSRail.BuildRail(prev, cur, nxt)) {
                    // 1. Grade cur & nxt to match prev's height (or raise shallow coast tile)
                    local solved = this.GradeTileToMatchPrev(prev, cur, nxt);
                    if (!solved && GSTile.IsCoastTile(cur)) {
                        if (GSTile.RaiseTile(cur, GSTile.SLOPE_ELEVATED) && GSRail.BuildRail(prev, cur, nxt)) solved = true;
                    }
                    local fail_why = GSError.GetLastErrorString();

                    // 2. Try Bridge starting from DRY BANK (prev) - must temporarily clear existing rail on prev so bridge ramp can sit there!
                    if (!solved && GSMap.IsValidTile(prev) && !GSTile.IsWaterTile(prev) && !GSTile.IsStationTile(prev)) {
                        local sx = GSMap.GetTileX(prev);
                        local sy = GSMap.GetTileY(prev);
                        local prev_prev = GSMap.GetTileIndex(sx - dx, sy - dy);

                        // Remove single track piece on prev so GSBridge.BuildBridge has a clean ramp tile
                        local had_prev_rail = GSRail.IsRailTile(prev);
                        if (had_prev_rail) GSRail.RemoveRail(prev, prev_prev, cur);

                        local head_min = GSTile.GetMinHeight(prev);
                        local head_max = GSTile.GetMaxHeight(prev);
                        // If prev is a sloped shore bank (head_min != head_max), bridge deck sits at head_max; match flat target at head_max
                        if (head_min != head_max) head_min = head_max;
                        // If prev is a sloped shore bank (head_min != head_max), bridge deck sits at head_max; match flat target at head_max
                        if (head_min != head_max) head_min = head_max;

                        // In GSTestMode(), terraforming does not mutate map heights for subsequent calls;
                        // scan spans 2..32 for a dry bank tile that naturally matches prev's exact elevation!
                        for (local span = 2; span <= 32; span++) {
                            local bx = sx + (dx * span); local by = sy + (dy * span);
                            if ((dx > 0 && bx > x2) || (dx < 0 && bx < x2) || (dy > 0 && by > y2) || (dy < 0 && by < y2)) break;
                            local target = GSMap.GetTileIndex(bx, by);
                            if (!GSMap.IsValidTile(target)) break;
                            if (GSTile.IsWaterTile(target) || GSTile.IsStationTile(target)) continue;

                            // Skip banks at a different elevation unless they sit at the exact same height as prev
                            if (GSTile.GetMaxHeight(target) != head_max || GSTile.GetMinHeight(target) != head_min) continue;

                            local b_list = GSBridgeList_Length(span + 1);
                            if (b_list.Count() == 0) continue;
                            local b_type = b_list.Begin();

                            local built = GSBridge.BuildBridge(GSVehicle.VT_RAIL, b_type, prev, target);
                            if (built) {
                                prev = GSMap.GetTileIndex(bx - dx, by - dy);
                                cx = bx; cy = by;
                                solved = true;
                                break;
                            }
                        }

                        if (!solved) {
                            local err_s = GSError.GetLastErrorString();
                            fail_why = "Bridge from (" + sx + "," + sy + ") h=" + head_min + "-" + head_max + " failed [" + err_s + "]";
                            if (had_prev_rail && GSMap.IsValidTile(prev_prev)) GSRail.BuildRail(prev_prev, prev, cur);
                        }
                    }

                    // 3. Try Tunnel under obstacle/road/ridge (starting from prev if cur is flat road, or cur if sloped ridge)
                    if (!solved && !GSTile.IsWaterTile(cur) && (GSTunnel.BuildTunnel(GSVehicle.VT_RAIL, cur) || GSTunnel.BuildTunnel(GSVehicle.VT_RAIL, prev))) {
                        local t_end = GSTunnel.GetOtherTunnelEnd(cur);
                        if (GSMap.IsValidTile(t_end)) {
                            local tx = GSMap.GetTileX(t_end); local ty = GSMap.GetTileY(t_end);
                            if ((dx == 0 || (dx > 0 && tx <= x2) || (dx < 0 && tx >= x2)) &&
                                (dy == 0 || (dy > 0 && ty <= y2) || (dy < 0 && ty >= y2))) {
                                prev = GSMap.GetTileIndex(tx - dx, ty - dy);
                                cx = tx; cy = ty;
                                solved = true;
                                continue;
                            }
                        }
                    }

                    if (!solved) {
                        this.last_rail_fail_reason = "Track blocked at (" + cx + "," + cy + ") h=" + GSTile.GetMaxHeight(cur) + " slope=" + GSTile.GetSlope(cur) + " [" + fail_why + "]";
                        return false;
                    }
                }

                step_count++;
                if ((step_count % 6) == 0 && !GSTile.IsStationTile(cur) && !GSBridge.IsBridgeTile(cur)) {
                    GSRail.BuildSignal(cur, signal_dir_forward ? nxt : prev, GSRail.SIGNALTYPE_PBS_ONEWAY);
                }

                prev = cur;
                cx += dx; cy += dy;
            }
        }

        // Connect final waypoint tile directly into exit_next_tile (the destination throat)
        local last_wp = waypoints[waypoints.len() - 1];
        if (prev == exit_next_tile || GSTile.GetDistanceManhattanToTile(prev, last_wp) != 1) {
            this.last_rail_fail_reason = "Throat U-turn at (" + GSMap.GetTileX(last_wp) + "," + GSMap.GetTileY(last_wp) + ")";
            return false;
        }
        if (!GSRail.BuildRail(prev, last_wp, exit_next_tile)) {
            GSTile.LevelTiles(last_wp, last_wp);
            if (!GSRail.BuildRail(prev, last_wp, exit_next_tile)) {
                this.last_rail_fail_reason = "Throat join failed at (" + GSMap.GetTileX(last_wp) + "," + GSMap.GetTileY(last_wp) + ") [" + GSError.GetLastErrorString() + "]";
                return false;
            }
        }
        return true;
    }

    // Verified A* rail router: tests GSRail.BuildRail(prev, cur, nxt) directly in GSTestMode() at every step
    function FindContourRailWaypoints(start_t, goal_t, forbidden_set = null, entry_prev = -1) {
        local sx = GSMap.GetTileX(start_t); local sy = GSMap.GetTileY(start_t);
        local gx = GSMap.GetTileX(goal_t);  local gy = GSMap.GetTileY(goal_t);
        local max_d = GSTile.GetDistanceManhattanToTile(start_t, goal_t);
        if (max_d > 260) return null;

        local test = GSTestMode();
        local open = [{ t = start_t, p = entry_prev, f = max_d }];
        local came_from = {};
        local g_score = {};
        came_from[start_t] <- -1;
        g_score[start_t] <- 0;

        local dirs = [[1, 0], [-1, 0], [0, 1], [0, -1]];
        local expanded = 0;

        while (open.len() > 0 && expanded < 5000) {
            expanded++;
            local best_i = 0;
            for (local i = 1; i < open.len(); i++) {
                if (open[i].f < open[best_i].f) best_i = i;
            }
            local cur_node = open[best_i];
            open.remove(best_i);

            local cur = cur_node.t;
            local prv = cur_node.p;
            local cx = GSMap.GetTileX(cur);
            local cy = GSMap.GetTileY(cur);

            if (cx == gx && cy == gy) {
                local raw = [];
                local tile_set = {};
                local s = cur;
                while (s != -1) {
                    raw.append(s);
                    tile_set[s] <- true;
                    s = came_from[s];
                }
                raw.reverse();

                if (raw.len() < 2) return { wps = raw, tile_set = tile_set };
                local wps = [raw[0]];
                for (local i = 1; i < raw.len() - 1; i++) {
                    local p_prev = raw[i - 1];
                    local p_cur  = raw[i];
                    local p_next = raw[i + 1];
                    local dx1 = GSMap.GetTileX(p_cur) - GSMap.GetTileX(p_prev);
                    local dy1 = GSMap.GetTileY(p_cur) - GSMap.GetTileY(p_prev);
                    local dx2 = GSMap.GetTileX(p_next) - GSMap.GetTileX(p_cur);
                    local dy2 = GSMap.GetTileY(p_next) - GSMap.GetTileY(p_cur);
                    if (dx1 != dx2 || dy1 != dy2) wps.append(p_cur);
                }
                wps.append(raw[raw.len() - 1]);
                return { wps = wps, tile_set = tile_set };
            }

            local cur_g = g_score[cur];
            foreach (d in dirs) {
                local nx = cx + d[0]; local ny = cy + d[1];
                local nxt = GSMap.GetTileIndex(nx, ny);
                if (!GSMap.IsValidTile(nxt) || nxt == prv) continue;
                if (forbidden_set != null && forbidden_set.rawin(nxt)) continue;

                local h_dist = abs(nx - gx) + abs(ny - gy);
                if (h_dist > (max_d + 240)) continue;

                // Directly verify with OpenTTD's engine whether track (prv -> cur -> nxt) is buildable!
                if (GSMap.IsValidTile(prv) && !GSRail.BuildRail(prv, cur, nxt)) continue;

                local tentative_g = cur_g + 1;
                if (!g_score.rawin(nxt) || tentative_g < g_score[nxt]) {
                    came_from[nxt] <- cur;
                    g_score[nxt] <- tentative_g;
                    open.append({ t = nxt, p = cur, f = tentative_g + (h_dist * 2) });
                }
            }
        }
        return null;
    }

    // Inserts a 45-degree diagonal bevel at every 90-degree corner so express trains never slow down on sharp turns
    function BevelOrthogonalWaypoints(wps) {
        if (wps == null || wps.len() < 3) return wps;
        local out = [wps[0]];
        for (local i = 1; i < wps.len() - 1; i++) {
            local prev_pt = out[out.len() - 1];
            local cur_pt  = wps[i];
            local next_pt = wps[i + 1];

            local px = GSMap.GetTileX(prev_pt); local py = GSMap.GetTileY(prev_pt);
            local cx = GSMap.GetTileX(cur_pt);  local cy = GSMap.GetTileY(cur_pt);
            local nx = GSMap.GetTileX(next_pt); local ny = GSMap.GetTileY(next_pt);

            local dx1 = (cx > px) ? 1 : ((cx < px) ? -1 : 0);
            local dy1 = (cy > py) ? 1 : ((cy < py) ? -1 : 0);
            local dx2 = (nx > cx) ? 1 : ((nx < cx) ? -1 : 0);
            local dy2 = (ny > cy) ? 1 : ((ny < cy) ? -1 : 0);

            if ((dx1 != 0 && dy2 != 0 && abs(cx - px) >= 3 && abs(ny - cy) >= 3) ||
                (dy1 != 0 && dx2 != 0 && abs(cy - py) >= 3 && abs(nx - cx) >= 3)) {
                out.append(GSMap.GetTileIndex(cx - dx1, cy - dy1));
                out.append(GSMap.GetTileIndex(cx + dx2, cy + dy2));
            } else {
                out.append(cur_pt);
            }
        }
        out.append(wps[wps.len() - 1]);
        return out;
    }

    // Maintains an exact 1-tile parallel separation across E-W and N-S corners so tracks never merge into 1 track
    function BuildParallelDownWaypoints(up_wps, down_start, down_end) {
        local down_wps = [down_start];
        for (local i = 1; i < up_wps.len() - 1; i++) {
            local prev_pt = up_wps[i - 1];
            local cur_pt  = up_wps[i];
            local next_pt = up_wps[i + 1];

            local cx = GSMap.GetTileX(cur_pt);
            local cy = GSMap.GetTileY(cur_pt);
            local dx_in  = cx - GSMap.GetTileX(prev_pt);
            local dy_in  = cy - GSMap.GetTileY(prev_pt);
            local dx_out = GSMap.GetTileX(next_pt) - cx;
            local dy_out = GSMap.GetTileY(next_pt) - cy;

            local off_x = 0;
            local off_y = 0;
            if (dx_in > 0 && dy_out > 0) { off_x = -1; off_y = 1; }
            else if (dx_in > 0 && dy_out < 0) { off_x = 1; off_y = 1; }
            else if (dy_in > 0 && dx_out > 0) { off_x = -1; off_y = 1; }
            else if (dy_in < 0 && dx_out > 0) { off_x = 1; off_y = 1; }
            else if (dx_in == 0 || dx_out == 0) { off_x = -1; }
            else { off_y = 1; }

            down_wps.append(GSMap.GetTileIndex(cx + off_x, cy + off_y));
        }
        down_wps.append(down_end);
        return down_wps;
    }

    function PlanTwinOneWayMainline(up_start, down_start, up_end, down_end) {
        local ax = GSMap.GetTileX(up_start); local ay = GSMap.GetTileY(up_start);
        local bx = GSMap.GetTileX(up_end);   local by = GSMap.GetTileY(up_end);
        local mx = (ax + bx) / 2;            local my = (ay + by) / 2;

        local up_prev   = GSMap.GetTileIndex(ax - 1, ay);
        local down_prev = GSMap.GetTileIndex(ax - 1, ay + 1);
        local up_next   = GSMap.GetTileIndex(bx + 1, by);
        local down_next = GSMap.GetTileIndex(bx + 1, by + 1);

        local geom_variants = [
            [up_start, GSMap.GetTileIndex(bx, ay), up_end],
            [up_start, GSMap.GetTileIndex(ax, by), up_end],
            [up_start, GSMap.GetTileIndex(mx, ay), GSMap.GetTileIndex(mx, by), up_end],
            [up_start, GSMap.GetTileIndex(ax, my), GSMap.GetTileIndex(bx, my), up_end]
        ];

        local pairs_to_test = [];
        foreach (gv in geom_variants) { local bgv = this.BevelOrthogonalWaypoints(gv); pairs_to_test.append({ up = bgv, down = this.BuildParallelDownWaypoints(bgv, down_start, down_end) }); }

        // 5th variant: independent dual-track contour routing approaching West throat (bx - 1, by) from the West
        local up_west_entry   = GSMap.GetTileIndex(bx - 1, by);
        local down_west_entry = GSMap.GetTileIndex(bx - 1, by + 1);
        local base_forbid = {};
        base_forbid[up_prev] <- true;
        base_forbid[down_prev] <- true;
        base_forbid[up_end] <- true;
        base_forbid[down_end] <- true;
        base_forbid[up_next] <- true;
        base_forbid[down_next] <- true;

        local up_res = this.FindContourRailWaypoints(up_start, up_west_entry, base_forbid, up_prev);
        if (up_res != null && up_res.wps.len() >= 2) {
            up_res.wps.append(up_end);
            local down_forbid = {};
            foreach (k, v in base_forbid) down_forbid[k] <- true;
            foreach (k, v in up_res.tile_set) down_forbid[k] <- true;

            local down_res = this.FindContourRailWaypoints(down_start, down_west_entry, down_forbid, down_prev);
            if (down_res != null && down_res.wps.len() >= 2) {
                down_res.wps.append(down_end);
                pairs_to_test.append({ up = up_res.wps, down = down_res.wps });
            }
        }

        local best_plan = null;
        local best_cost = 999999999;

        foreach (pair in pairs_to_test) {
            local test = GSTestMode();
            local acc = GSAccounting();
            if (this.BuildSignaledPolylineTrack(up_prev, pair.up, up_next, true) &&
                this.BuildSignaledPolylineTrack(down_prev, pair.down, down_next, false)) {
                local c = acc.GetCosts();
                if (c >= 0 && c < best_cost) {
                    best_cost = c;
                    best_plan = { up_wps = pair.up, down_wps = pair.down, up_prev = up_prev, down_prev = down_prev, up_next = up_next, down_next = down_next, cost = c };
                }
            }
        }
        return best_plan;
    }

    function ExpandRailPlatformsIfNeeded() {
        foreach (st_id, _ in GSStationList(GSStation.STATION_TRAIN)) {
            local veh_cnt = GSVehicleList_Station(st_id).Count();
            if (veh_cnt == 0) continue;

            local st_tile = GSStation.GetLocation(st_id);
            if (!GSRail.IsRailTile(st_tile)) continue;
            GSRail.SetCurrentRailType(GSRail.GetRailType(st_tile));

            local sx = GSMap.GetTileX(st_tile);
            local sy = GSMap.GetTileY(st_tile);
            local cur_platforms = 1;
            for (local dy = 1; dy <= 11; dy++) {
                local chk = GSMap.GetTileIndex(sx, sy + dy);
                if (GSMap.IsValidTile(chk) && GSStation.GetStationID(chk) == st_id) cur_platforms++;
                else break;
            }

            local needed = (veh_cnt / 5) + 1;
            if (needed > 12) needed = 12;

            if (cur_platforms < needed) {
                local next_y = sy + cur_platforms;
                local new_pt = GSMap.GetTileIndex(sx, next_y);
                if (GSMap.IsValidTile(new_pt) && GSTile.IsBuildable(new_pt)) {
                    if (GSRail.BuildRailStation(new_pt, GSRail.RAILTRACK_NE_SW, 1, 7, st_id)) {
                        local wt = GSMap.GetTileIndex(sx - 1, next_y);
                        local wm = GSMap.GetTileIndex(sx - 1, next_y - 1);
                        local et = GSMap.GetTileIndex(sx + 7, next_y);
                        local em = GSMap.GetTileIndex(sx + 7, next_y - 1);
                        GSRail.BuildRail(wt, new_pt, GSMap.GetTileIndex(sx + 1, next_y));
                        GSRail.BuildRail(wm, wt, new_pt);
                        GSRail.BuildRail(GSMap.GetTileIndex(sx + 6, next_y), et, em);
                        GSLog.Info("Expanded " + GSStation.GetName(st_id) + " to " + (cur_platforms + 1) + "x7 platforms!");
                    }
                }
            }
        }
    }

    function BuildRailChecked(from, tile, to, label) {
        if (!GSRail.BuildRail(from, tile, to)) {
            this.last_rail_fail_reason = label + " failed [" + GSError.GetLastErrorString() + "]";
            GSLog.Error("[RAIL TERMINAL] " + this.last_rail_fail_reason);
            return false;
        }
        return true;
    }

    // Builds the depot throat into an existing/planned return-loop tile.
    // The loop's straight track is added separately; this creates the depot's
    // branch connection on the shared front tile.
    function BuildRailDepotLoopBranch(depot, front, loop_next, label) {
        if (!GSRail.BuildRailDepot(depot, front)) {
            this.last_rail_fail_reason = label + " depot placement failed [" + GSError.GetLastErrorString() + "]";
            GSLog.Error("[RAIL TERMINAL] " + this.last_rail_fail_reason);
            return false;
        }
        if (!GSRail.BuildRail(depot, front, loop_next)) {
            this.last_rail_fail_reason = label + " depot branch failed [" + GSError.GetLastErrorString() + "]";
            GSLog.Error("[RAIL TERMINAL] " + this.last_rail_fail_reason);
            return false;
        }
        if (!GSRail.AreTilesConnected(depot, front, loop_next)) {
            this.last_rail_fail_reason = label + " depot branch did not connect";
            GSLog.Error("[RAIL TERMINAL] " + this.last_rail_fail_reason);
            return false;
        }
        return true;
    }

    // Confirms that the depot branch and the loop's through-track coexist on
    // the same front tile, forming the intended three-way junction.
    function VerifyRailDepotLoopJunction(depot, front, loop_next, loop_prev, label) {
        if (!GSRail.AreTilesConnected(depot, front, loop_next) ||
            !GSRail.AreTilesConnected(loop_prev, front, loop_next)) {
            this.last_rail_fail_reason = label + " depot/return-loop T-junction is incomplete";
            GSLog.Error("[RAIL TERMINAL] " + this.last_rail_fail_reason);
            return false;
        }
        return true;
    }

    function BuildProfitableExpressRailRoute(min_cash, max_payback) {
        this.ExpandRailPlatformsIfNeeded();
        if (!this.HasVehicleSlot(GSVehicle.VT_RAIL, 2)) return;

        local rt = this.SelectBestExpressRailType();
        if (rt == GSRail.RAILTYPE_INVALID) return;
        GSRail.SetCurrentRailType(rt);

        local pass_cargo = this.GetPassengerCargoID();
        local mail_cargo = this.GetMailCargoID();
        local loco = this.FindBestTrainLoco(rt);
        local pass_wag = this.FindBestTrainWagon(rt, pass_cargo);
        local mail_wag = GSCargo.IsValidCargo(mail_cargo) ? this.FindBestTrainWagon(rt, mail_cargo) : pass_wag;
        if (!GSEngine.IsValidEngine(loco) || !GSEngine.IsValidEngine(pass_wag)) return;

        local towns = GSTownList();
        towns.Valuate(GSTown.GetPopulation);
        towns.Sort(GSList.SORT_BY_VALUE, false);

        local town_a = -1; local town_b = -1; local dist = 0;
        local st_a = -1; local st_b = -1; local rail_plan = null;
        local total_capex = 0; local pairs_checked = 0;

        foreach (t1, pop1 in towns) {
            if (pop1 < 700 || this.TownHasOurTrainStation(t1)) continue;

            foreach (t2, pop2 in towns) {
                if (t2 <= t1 || pop2 < 700 || this.TownHasOurTrainStation(t2)) continue;
                local d = GSTile.GetDistanceManhattanToTile(GSTown.GetLocation(t1), GSTown.GetLocation(t2));
                if (d < 45 || d > 220) continue;

                // Orient west_t (left) -> east_t (right) so East-facing station throats always face each other!
                local west_t = (GSMap.GetTileX(GSTown.GetLocation(t1)) <= GSMap.GetTileX(GSTown.GetLocation(t2))) ? t1 : t2;
                local east_t = (west_t == t1) ? t2 : t1;
                local site_a = this.FindRailTerminalSite(west_t);
                if (!GSMap.IsValidTile(site_a)) continue;

                pairs_checked++;
                if (pairs_checked > 80) break;

                local unit_cost = GSEngine.GetPrice(loco) + (GSEngine.GetPrice(pass_wag) * 11) + (GSEngine.GetPrice(mail_wag) * 2);
                local cand_capex = (unit_cost * 2) + (d * 1400) + 120000;
                local speed = GSEngine.GetMaxSpeed(loco);
                local cap = GSEngine.GetCapacity(pass_wag) * 11;
                local days = (d * 20) / (speed > 0 ? speed : 100);
                if (days < 6) days = 6;

                local raw_net = (((GSCargo.GetCargoIncome(pass_cargo, d, days) * cap * 0.75) * (365.0 / (days * 2.2))) - GSEngine.GetRunningCost(loco)) * 2;
                local annual_net = this.AdjustNetProfitForGameSettings(raw_net, GSVehicle.VT_RAIL, d * 2 + 28, cand_capex);
                if (annual_net <= 0 || (cand_capex / annual_net) > max_payback) continue;

                local site_b = this.FindRailTerminalSite(east_t);
                if (!GSMap.IsValidTile(site_b)) continue;

                local cand_sta = GSMap.GetTileIndex(GSMap.GetTileX(site_a) + 3, GSMap.GetTileY(site_a) + 2);
                local cand_stb = GSMap.GetTileIndex(GSMap.GetTileX(site_b) + 3, GSMap.GetTileY(site_b) + 2);
                local cax = GSMap.GetTileX(cand_sta); local cay = GSMap.GetTileY(cand_sta);
                local cbx = GSMap.GetTileX(cand_stb); local cby = GSMap.GetTileY(cand_stb);

                local plan = this.PlanTwinOneWayMainline(
                    GSMap.GetTileIndex(cax + 8, cay),
                    GSMap.GetTileIndex(cax + 8, cay + 1),
                    GSMap.GetTileIndex(cbx - 2, cby),
                    GSMap.GetTileIndex(cbx - 2, cby + 1)
                );
                if (plan != null) {
                    town_a = west_t; town_b = east_t; dist = d;
                    st_a = cand_sta; st_b = cand_stb;
                    rail_plan = plan; total_capex = cand_capex + plan.cost;
                    break;
                }
            }
            if (rail_plan != null || pairs_checked > 80) break;
        }

        if (rail_plan == null) {
            local why = (this.last_rail_fail_reason != "") ? this.last_rail_fail_reason : "No flat 11x6 terminal plots or ROI exceeded " + max_payback + " yrs across " + pairs_checked + " city pairs";
            GSLog.Error("[RAIL BLOCKED] " + GSRail.GetName(rt) + " (" + GSEngine.GetName(loco) + ") - " + why);
            return;
        }
        if (!this.EnsureOperatingProfitFunds(min_cash, total_capex, true)) return;

        this.EnsureTownCouncilApproval(town_a);
        this.EnsureTownCouncilApproval(town_b);
        local ax = GSMap.GetTileX(st_a); local ay = GSMap.GetTileY(st_a);
        local bx = GSMap.GetTileX(st_b); local by = GSMap.GetTileY(st_b);

        if (!GSRail.BuildRailStation(st_a, GSRail.RAILTRACK_NE_SW, 2, 7, GSStation.STATION_NEW)) return;
        this.MarkStationProtected(st_a);
        if (!GSRail.BuildRailStation(st_b, GSRail.RAILTRACK_NE_SW, 2, 7, GSStation.STATION_NEW)) { GSTile.DemolishTile(st_a); return; }
        this.MarkStationProtected(st_b);

        // --- STATION A (West Terminal): North Loop (ay - 1) + Connected North Depot (ay - 2) ---
        local depot_a = GSMap.GetTileIndex(ax + 3, ay - 2);
        local depot_a_front = GSMap.GetTileIndex(ax + 3, ay - 1);
        local depot_a_loop_next = GSMap.GetTileIndex(ax + 2, ay - 1);
        if (!this.BuildRailDepotLoopBranch(depot_a, depot_a_front, depot_a_loop_next, "West terminal north")) return;

        // West entry fan (ax - 1) splitting North loop (ax - 2, ay) into Platform 0 & Platform 1
        if (!this.BuildRailChecked(GSMap.GetTileIndex(ax - 2, ay), GSMap.GetTileIndex(ax - 1, ay), st_a, "West terminal track")) return;
        if (!this.BuildRailChecked(GSMap.GetTileIndex(ax - 2, ay), GSMap.GetTileIndex(ax - 1, ay), GSMap.GetTileIndex(ax - 1, ay + 1), "West terminal track")) return;
        if (!this.BuildRailChecked(GSMap.GetTileIndex(ax - 1, ay), GSMap.GetTileIndex(ax - 1, ay + 1), GSMap.GetTileIndex(ax, ay + 1), "West terminal track")) return;
        GSRail.BuildSignal(GSMap.GetTileIndex(ax - 2, ay), GSMap.GetTileIndex(ax - 1, ay), GSRail.SIGNALTYPE_PBS_ONEWAY);

        // East exit fan (ax + 7) merging Platform 0 & Platform 1 onto Up mainline (ax + 8, ay)
        if (!this.BuildRailChecked(GSMap.GetTileIndex(ax + 6, ay), GSMap.GetTileIndex(ax + 7, ay), GSMap.GetTileIndex(ax + 8, ay), "West terminal track")) return;
        if (!this.BuildRailChecked(GSMap.GetTileIndex(ax + 6, ay + 1), GSMap.GetTileIndex(ax + 7, ay + 1), GSMap.GetTileIndex(ax + 7, ay), "West terminal track")) return;
        if (!this.BuildRailChecked(GSMap.GetTileIndex(ax + 7, ay + 1), GSMap.GetTileIndex(ax + 7, ay), GSMap.GetTileIndex(ax + 8, ay), "West terminal track")) return;

        // North return loop (ay - 1) from Down mainline (ax + 8, ay + 1) -> West entry (ax - 2, ay)
        if (!this.BuildRailChecked(GSMap.GetTileIndex(ax + 8, ay + 1), GSMap.GetTileIndex(ax + 9, ay + 1), GSMap.GetTileIndex(ax + 9, ay), "West terminal track")) return;
        if (!this.BuildSignaledPolylineTrack(
            GSMap.GetTileIndex(ax + 9, ay + 1),
            [GSMap.GetTileIndex(ax + 9, ay), GSMap.GetTileIndex(ax + 9, ay - 1), GSMap.GetTileIndex(ax - 2, ay - 1), GSMap.GetTileIndex(ax - 2, ay)],
            GSMap.GetTileIndex(ax - 1, ay),
            false
        )) {
            GSLog.Error("[RAIL TERMINAL] West north return loop failed: " + this.last_rail_fail_reason);
            return;
        }
        if (!this.VerifyRailDepotLoopJunction(depot_a, depot_a_front, depot_a_loop_next, GSMap.GetTileIndex(ax + 4, ay - 1), "West terminal north")) return;

        // --- STATION B (East Terminal): South-East Loop (by + 2) + Connected South-East Depot (by + 3) ---
        local depot_b = GSMap.GetTileIndex(bx + 3, by + 3);
        local depot_b_front = GSMap.GetTileIndex(bx + 3, by + 2);
        local depot_b_loop_next = GSMap.GetTileIndex(bx + 2, by + 2);
        if (!this.BuildRailDepotLoopBranch(depot_b, depot_b_front, depot_b_loop_next, "East terminal south")) return;

        // West entry fan (bx - 1) splitting arriving Up mainline (bx - 2, by) into Platform 0 & Platform 1 (zero crossing!)
        if (!this.BuildRailChecked(GSMap.GetTileIndex(bx - 2, by), GSMap.GetTileIndex(bx - 1, by), st_b, "East terminal track")) return;
        if (!this.BuildRailChecked(GSMap.GetTileIndex(bx - 2, by), GSMap.GetTileIndex(bx - 1, by), GSMap.GetTileIndex(bx - 1, by + 1), "East terminal track")) return;
        if (!this.BuildRailChecked(GSMap.GetTileIndex(bx - 1, by), GSMap.GetTileIndex(bx - 1, by + 1), GSMap.GetTileIndex(bx, by + 1), "East terminal track")) return;
        GSRail.BuildSignal(GSMap.GetTileIndex(bx - 2, by), GSMap.GetTileIndex(bx - 1, by), GSRail.SIGNALTYPE_PBS_ONEWAY);

        // East exit fan (bx + 7) merging Platform 0 & Platform 1 -> South-East return loop (by + 2) -> Down mainline (bx - 1, by + 1)
        if (!this.BuildRailChecked(GSMap.GetTileIndex(bx + 6, by), GSMap.GetTileIndex(bx + 7, by), GSMap.GetTileIndex(bx + 7, by + 1), "East terminal track")) return;
        if (!this.BuildRailChecked(GSMap.GetTileIndex(bx + 6, by + 1), GSMap.GetTileIndex(bx + 7, by + 1), GSMap.GetTileIndex(bx + 8, by + 1), "East terminal track")) return;
        if (!this.BuildRailChecked(GSMap.GetTileIndex(bx + 7, by), GSMap.GetTileIndex(bx + 7, by + 1), GSMap.GetTileIndex(bx + 8, by + 1), "East terminal track")) return;
        if (!this.BuildSignaledPolylineTrack(
            GSMap.GetTileIndex(bx + 7, by + 1),
            [GSMap.GetTileIndex(bx + 8, by + 1), GSMap.GetTileIndex(bx + 8, by + 2), GSMap.GetTileIndex(bx - 1, by + 2), GSMap.GetTileIndex(bx - 1, by + 1)],
            GSMap.GetTileIndex(bx - 2, by + 1),
            false
        )) {
            GSLog.Error("[RAIL TERMINAL] East south return loop failed: " + this.last_rail_fail_reason);
            return;
        }
        if (!this.VerifyRailDepotLoopJunction(depot_b, depot_b_front, depot_b_loop_next, GSMap.GetTileIndex(bx + 4, by + 2), "East terminal south")) return;

        // Execute the pre-verified twin mainline in live mode
        if (!this.BuildSignaledPolylineTrack(rail_plan.up_prev, rail_plan.up_wps, rail_plan.up_next, true)) {
            GSLog.Error("[RAIL TERMINAL] Up mainline failed: " + this.last_rail_fail_reason);
            return;
        }
        if (!this.BuildSignaledPolylineTrack(rail_plan.down_prev, rail_plan.down_wps, rail_plan.down_next, false)) {
            GSLog.Error("[RAIL TERMINAL] Down mainline failed: " + this.last_rail_fail_reason);
            return;
        }

        local t1 = GSVehicle.BuildVehicle(depot_a, loco);
        if (GSVehicle.IsValidVehicle(t1)) {
            for (local p = 0; p < 11; p++) {
                local pw = GSVehicle.BuildVehicle(depot_a, pass_wag);
                if (GSVehicle.IsValidVehicle(pw)) { GSVehicle.RefitVehicle(pw, pass_cargo); GSVehicle.MoveWagon(pw, 0, t1, 0); }
            }
            for (local m = 0; m < 2; m++) {
                local mw = GSVehicle.BuildVehicle(depot_a, mail_wag);
                if (GSVehicle.IsValidVehicle(mw)) { if (GSCargo.IsValidCargo(mail_cargo)) GSVehicle.RefitVehicle(mw, mail_cargo); GSVehicle.MoveWagon(mw, 0, t1, 0); }
            }
            GSOrder.AppendOrder(t1, st_a, GSOrder.OF_NONE);
            GSOrder.AppendOrder(t1, st_b, GSOrder.OF_NONE);
            this.EnsureVehicleRunning(t1);
            local t2 = GSVehicle.CloneVehicle(depot_a, t1, true);
            if (GSVehicle.IsValidVehicle(t2)) this.EnsureVehicleRunning(t2);
            this.SendROIAdvisoryNews("Inter-City Express Rail (2x7): " + GSTown.GetName(town_a) + " <-> " + GSTown.GetName(town_b), pass_cargo, st_a);
        }
    }

    function ActivateEmptyRailStations(min_cash, max_payback) {
        if (!this.HasVehicleSlot(GSVehicle.VT_RAIL, 1)) return;
        local rail_stations = GSStationList(GSStation.STATION_TRAIN);
        if (rail_stations.Count() < 2) return;

        local empty_stations = [];
        foreach (st_id, _ in rail_stations) {
            if (GSVehicleList_Station(st_id).Count() == 0) empty_stations.append(st_id);
        }
        if (empty_stations.len() < 2) return;

        for (local i = 0; i < empty_stations.len(); i++) {
            for (local j = i + 1; j < empty_stations.len(); j++) {
                local st_a = empty_stations[i];
                local st_b = empty_stations[j];
                local tile_a = GSStation.GetLocation(st_a);
                local tile_b = GSStation.GetLocation(st_b);
                local depot = this.FindClosestDepot(tile_a, GSVehicle.VT_RAIL);
                if (!GSMap.IsValidTile(depot) || GSTile.GetDistanceManhattanToTile(tile_a, depot) > 25) continue;

                local best_cargo = this.FindBestCargoAtStation(st_a);
                if (!GSCargo.IsValidCargo(best_cargo)) continue;
                local rail_type = GSRail.GetRailType(depot);
                local loco = this.FindBestTrainLoco(rail_type);
                local wagon = this.FindBestTrainWagon(rail_type, best_cargo);
                if (!GSEngine.IsValidEngine(loco) || !GSEngine.IsValidEngine(wagon)) continue;

                local train_cost = GSEngine.GetPrice(loco) + (GSEngine.GetPrice(wagon) * 4);
                if (!this.EnsureOperatingProfitFunds(min_cash, train_cost, true)) continue;

                local train = GSVehicle.BuildVehicle(depot, loco);
                if (GSVehicle.IsValidVehicle(train)) {
                    for (local w = 0; w < 4; w++) {
                        local wag = GSVehicle.BuildVehicle(depot, wagon);
                        if (GSVehicle.IsValidVehicle(wag)) {
                            GSVehicle.RefitVehicle(wag, best_cargo);
                            GSVehicle.MoveWagon(wag, 0, train, 0);
                        }
                    }
                    GSOrder.AppendOrder(train, tile_a, GSOrder.OF_FULL_LOAD_ANY);
                    GSOrder.AppendOrder(train, tile_b, GSOrder.OF_UNLOAD);
                    GSVehicle.StartStopVehicle(train);
                    this.SendROIAdvisoryNews("Activated rail line (" + GSStation.GetName(st_a) + " -> " + GSStation.GetName(st_b) + ")", best_cargo, tile_a);
                    return;
                }
            }
        }
    }

    function FindBestCargoAtStation(st_a) {
        local best_c = -1;
        local best_wait = -1;
        foreach (c_id, _ in GSCargoList()) {
            local w = GSStation.GetCargoWaiting(st_a, c_id);
            if (w > best_wait) { best_wait = w; best_c = c_id; }
        }
        return (best_wait > 0) ? best_c : this.GetPassengerCargoID();
    }

    function ScoreRailLocoNetEfficiency(e_id, upg_mode = 0) {
        local spd = GSEngine.GetMaxSpeed(e_id);
        local pwr = GSEngine.GetPower(e_id);
        local run = GSEngine.GetRunningCost(e_id);
        // Express mode (0) weights speed + power; Freight mode (1) weights pulling power for heavy wagons, minus running cost
        if (upg_mode == 1) {
            return (pwr * 16) + (spd * 90) - run;
        }
        return (spd * 220) + (pwr * 8) - run;
    }

    function ScoreShipNetEfficiency(e_id) {
        local cap = GSEngine.GetCapacity(e_id);
        local spd = GSEngine.GetMaxSpeed(e_id);
        local run = GSEngine.GetRunningCost(e_id);
        return (cap * spd * 18) - run;
    }

    function FindBestTrainLoco(rail_type) {
        local upg_mode = GSController.GetSetting("upgrade_mode");
        local best_e = -1;
        local best_score = -999999999;
        foreach (e_id, _ in GSEngineList(GSVehicle.VT_RAIL)) {
            if (!GSEngine.IsBuildable(e_id) || GSEngine.IsWagon(e_id) || !GSEngine.HasPowerOnRail(e_id, rail_type)) continue;
            local score = this.ScoreRailLocoNetEfficiency(e_id, upg_mode);
            if (score > best_score) { best_score = score; best_e = e_id; }
        }
        return best_e;
    }

    function FindBestShipForCargo(cargo_id) {
        local best_s = -1;
        local best_score = -999999999;
        foreach (e_id, _ in GSEngineList(GSVehicle.VT_WATER)) {
            if (!GSEngine.IsBuildable(e_id)) continue;
            if (GSEngine.GetCargoType(e_id) != cargo_id && !GSEngine.CanRefitCargo(e_id, cargo_id)) continue;
            local score = this.ScoreShipNetEfficiency(e_id);
            if (score > best_score) { best_score = score; best_s = e_id; }
        }
        return best_s;
    }

    function FindBestTrainWagon(rail_type, cargo_id) {
        local best_w = -1;
        local best_cap = -1;
        foreach (e_id, _ in GSEngineList(GSVehicle.VT_RAIL)) {
            if (!GSEngine.IsBuildable(e_id) || !GSEngine.IsWagon(e_id) || !GSEngine.CanRunOnRail(e_id, rail_type)) continue;
            if (GSEngine.GetCargoType(e_id) != cargo_id && !GSEngine.CanRefitCargo(e_id, cargo_id)) continue;
            if (GSEngine.GetCapacity(e_id) > best_cap) { best_cap = GSEngine.GetCapacity(e_id); best_w = e_id; }
        }
        return best_w;
    }

    // Scales bus stop allowance by +2 stops per 5,000 residents (up to 40 stops)
    function GetTownStationCap(town_id) {
        if (!GSTown.IsValidTown(town_id)) return 4;
        local pop = GSTown.GetPopulation(town_id);
        local cap = 4 + ((pop / 5000) * 2);
        return (cap > 40) ? 40 : cap;
    }

    // Scales mail truck stop allowance by +2 stops per 5,000 residents (up to 30 stops)
    function GetTownMailStationCap(town_id) {
        if (!GSTown.IsValidTown(town_id)) return 2;
        local pop = GSTown.GetPopulation(town_id);
        local cap = 2 + ((pop / 5000) * 2);
        return (cap > 30) ? 30 : cap;
    }

    function CountOurStationsInTown(town_id) {
        local count = 0;
        foreach (st_id, _ in GSStationList(GSStation.STATION_ANY)) {
            if (GSTile.GetClosestTown(GSStation.GetLocation(st_id)) == town_id) count++;
        }
        return count;
    }

    rebuilt_pop_tier = {};
    rebuilding_towns = {};

    // Iteratively finds pairs of bus stops inside each other's 3-tile catchment square and deletes one at random until none remain
    function PruneOverlappingTownPairsRandomly(town_id) {
        local t_tile = GSTown.GetLocation(town_id);
        local max_r = 16 + ((GSTown.GetPopulation(town_id) / 5000) * 3); if (max_r > 48) max_r = 48;
        local deleted_count = 0;

        while (true) {
            local town_bus_sts = [];
            foreach (st_id, _ in GSStationList(GSStation.STATION_BUS_STOP)) {
                if (GSTile.GetClosestTown(GSStation.GetLocation(st_id)) == town_id) {
                    town_bus_sts.append(st_id);
                }
            }

            // Collect all pairs whose 3-tile catchment squares overlap (Chebyshev distance <= 3)
            local overlap_pairs = [];
            for (local i = 0; i < town_bus_sts.len(); i++) {
                for (local j = i + 1; j < town_bus_sts.len(); j++) {
                    local ta = GSStation.GetLocation(town_bus_sts[i]);
                    local tb = GSStation.GetLocation(town_bus_sts[j]);
                    local dx = abs(GSMap.GetTileX(ta) - GSMap.GetTileX(tb));
                    local dy = abs(GSMap.GetTileY(ta) - GSMap.GetTileY(tb));
                    if (dx <= 3 && dy <= 3) {
                        overlap_pairs.append([town_bus_sts[i], town_bus_sts[j]]);
                    }
                }
            }

            if (overlap_pairs.len() == 0) break;

            // Pick one overlapping pair at random and remove one of the two stops
            local chosen_pair = overlap_pairs[GSBase.RandRange(overlap_pairs.len())];
            local victim_st = chosen_pair[GSBase.RandRange(2)];
            local victim_tile = GSStation.GetLocation(victim_st);

            if (GSRoad.RemoveRoadStation(victim_tile)) {
                deleted_count++;
            } else {
                break;
            }
        }

        if (deleted_count > 0) {
            GSLog.Info("Pruned " + deleted_count + " overlapping bus stop(s) in " + GSTown.GetName(town_id) + " until zero overlapping pairs remained.");
        }
    }

    // Collects ONLY bus stops that strictly belong to town_id (never bleeds into neighboring towns!)
    function GetTownBusStopTiles(town_id) {
        local tiles = [];
        foreach (st_id, _ in GSStationList(GSStation.STATION_BUS_STOP)) {
            local st_tile = GSStation.GetLocation(st_id);
            if (GSTile.GetClosestTown(st_tile) == town_id) {
                tiles.append(st_tile);
            }
        }
        return tiles;
    }

    // OpenTTD hides implicit orders from scripts; treat only void or unrecognized orders as non-explicit
    function IsImplicitOrderEntry(v_id, idx) {
        if (GSOrder.IsVoidOrder(v_id, idx)) return true;
        return (!GSOrder.IsGotoStationOrder(v_id, idx) && !GSOrder.IsGotoWaypointOrder(v_id, idx) && !GSOrder.IsGotoDepotOrder(v_id, idx) && !GSOrder.IsConditionalOrder(v_id, idx));
    }

    // Counts non-implicit orders so implicit intermediate station visits never skew order counts
    function CountExplicitOrders(v_id) {
        local cnt = 0;
        local total = GSOrder.GetOrderCount(v_id);
        for (local i = 0; i < total; i++) {
            if (!this.IsImplicitOrderEntry(v_id, i)) cnt++;
        }
        return cnt;
    }

    // Reassigns Trains, Ships, or Aircraft with broken/unprofitable routes using ClearAllVehicleOrders()
    function ReassignVehicleRoute(v_id) {
        if (!GSVehicle.IsValidVehicle(v_id) || this.HasTransferOrder(v_id)) return false;
        local v_type = GSVehicle.GetVehicleType(v_id);
        if (v_type != GSVehicle.VT_RAIL && v_type != GSVehicle.VT_WATER && v_type != GSVehicle.VT_AIR) return false;

        local cargo = this.GetPrimaryCargo(v_id);
        if (!GSCargo.IsValidCargo(cargo)) return false;
        local is_pass = GSCargo.HasCargoClass(cargo, GSCargo.CC_PASSENGERS);
        local veh_tile = GSVehicle.GetLocation(v_id);

        // 1. AIRCRAFT: Pair any two airports >= 45 tiles apart (respecting small-airport runway limits)
        if (v_type == GSVehicle.VT_AIR) {
            local eng = GSVehicle.GetEngineType(v_id);
            local needs_big = (GSEngine.GetPlaneType(eng) == GSAirport.PT_BIG_PLANE);
            local valid_aps = [];
            foreach (st_id, _ in GSStationList(GSStation.STATION_AIRPORT)) {
                local ap_tile = GSStation.GetLocation(st_id);
                local ap_type = GSAirport.GetAirportType(ap_tile);
                if (needs_big && (ap_type == GSAirport.AT_SMALL || ap_type == GSAirport.AT_COMMUTER)) continue;
                valid_aps.append(ap_tile);
            }
            if (valid_aps.len() < 2) return false;

            for (local i = 0; i < valid_aps.len(); i++) {
                for (local j = i + 1; j < valid_aps.len(); j++) {
                    local d = GSTile.GetDistanceManhattanToTile(valid_aps[i], valid_aps[j]);
                    if (d >= 45 && d <= 320) {
                        this.ClearAllVehicleOrders(v_id, true);
                        GSOrder.AppendOrder(v_id, valid_aps[i], GSOrder.OF_NONE);
                        GSOrder.AppendOrder(v_id, valid_aps[j], GSOrder.OF_NONE);
                        this.EnsureVehicleRunning(v_id);
                        GSLog.Info("Reassigned Aircraft #" + v_id + " to active airport pair (" + d + " tiles).");
                        return true;
                    }
                }
            }
            return false;
        }

        // 2. SHIPS: Pair a water-reachable source & destination dock (with sparse path buoys)
        if (v_type == GSVehicle.VT_WATER) {
            local start_w = this.GetDockWaterEntry(veh_tile);
            if (!GSMap.IsValidTile(start_w)) {
                foreach (st_id, _ in GSStationList(GSStation.STATION_DOCK)) {
                    local dw = this.GetDockWaterEntry(GSStation.GetLocation(st_id));
                    if (GSMap.IsValidTile(dw)) { start_w = dw; break; }
                }
            }
            if (!GSMap.IsValidTile(start_w)) return false;

            local docks = [];
            foreach (st_id, _ in GSStationList(GSStation.STATION_DOCK)) {
                local dt = GSStation.GetLocation(st_id);
                local dw = this.GetDockWaterEntry(dt);
                if (GSMap.IsValidTile(dw) && this.FindWaterPath(start_w, dw, 4500) != null) {
                    docks.append({ tile = dt, water = dw, st = st_id });
                }
            }
            if (docks.len() < 2) return false;

            for (local i = 0; i < docks.len(); i++) {
                for (local j = i + 1; j < docks.len(); j++) {
                    local d = GSTile.GetDistanceManhattanToTile(docks[i].tile, docks[j].tile);
                    if (d < 18 || d > 150) continue;
                    local path = this.FindWaterPath(docks[i].water, docks[j].water, 4500);
                    if (path == null) continue;

                    this.ClearAllVehicleOrders(v_id, true);
                    if (is_pass) {
                        GSOrder.AppendOrder(v_id, docks[i].tile, GSOrder.OF_NONE);
                        this.AppendBuoyOrdersAlongWaterPath(v_id, path);
                        GSOrder.AppendOrder(v_id, docks[j].tile, GSOrder.OF_NONE);
                    } else {
                        GSOrder.AppendOrder(v_id, docks[i].tile, GSOrder.OF_FULL_LOAD_ANY);
                        this.AppendBuoyOrdersAlongWaterPath(v_id, path);
                        GSOrder.AppendOrder(v_id, docks[j].tile, GSOrder.OF_UNLOAD);
                    }
                    this.EnsureVehicleRunning(v_id);
                    GSLog.Info("Reassigned Ship #" + v_id + " across verified waterway (" + d + " tiles).");
                    return true;
                }
            }
            return false;
        }

        // 3. TRAINS: Match two train stations with compatible rail type & cargo supply/demand
        if (v_type == GSVehicle.VT_RAIL) {
            local veh_rt = GSRail.GetRailType(veh_tile);
            local rail_sts = [];
            foreach (st_id, _ in GSStationList(GSStation.STATION_TRAIN)) {
                local st_tile = GSStation.GetLocation(st_id);
                if (GSRail.IsRailTile(st_tile) && GSRail.GetRailType(st_tile) == veh_rt) {
                    rail_sts.append({ id = st_id, tile = st_tile });
                }
            }
            if (rail_sts.len() < 2) return false;

            for (local i = 0; i < rail_sts.len(); i++) {
                for (local j = 0; j < rail_sts.len(); j++) {
                    if (i == j) continue;
                    local d = GSTile.GetDistanceManhattanToTile(rail_sts[i].tile, rail_sts[j].tile);
                    if (d < 15 || d > 180) continue;

                    local wait_a = GSStation.GetCargoWaiting(rail_sts[i].id, cargo);
                    local acc_b  = GSTile.GetCargoAcceptance(rail_sts[j].tile, cargo, 2, 2, 4);
                    if (!is_pass && (wait_a < 10 || acc_b < 8)) continue;

                    this.ClearAllVehicleOrders(v_id, true);
                    if (is_pass) {
                        GSOrder.AppendOrder(v_id, rail_sts[i].tile, GSOrder.OF_NONE);
                        GSOrder.AppendOrder(v_id, rail_sts[j].tile, GSOrder.OF_NONE);
                    } else {
                        GSOrder.AppendOrder(v_id, rail_sts[i].tile, GSOrder.OF_FULL_LOAD_ANY);
                        GSOrder.AppendOrder(v_id, rail_sts[j].tile, GSOrder.OF_UNLOAD);
                    }
                    this.EnsureVehicleRunning(v_id);
                    GSLog.Info("Reassigned Train #" + v_id + " (" + GSStation.GetName(rail_sts[i].id) + " -> " + GSStation.GetName(rail_sts[j].id) + ").");
                    return true;
                }
            }
        }
        return false;
    }

    // Safely strips all explicit and implicit orders across any vehicle type (Road, Rail, Water, Air)
    function ClearAllVehicleOrders(v_id, unshare_first = true) {
        if (!GSVehicle.IsValidVehicle(v_id)) return false;
        if (unshare_first && GSVehicleList_SharedOrders(v_id).Count() > 1) {
            GSOrder.UnshareOrders(v_id);
        }

        // Remove explicit orders backwards first
        for (local k = GSOrder.GetOrderCount(v_id) - 1; k >= 0; k--) {
            if (!this.IsImplicitOrderEntry(v_id, k)) {
                GSOrder.RemoveOrder(v_id, k);
            }
        }

        // Sweep any remaining implicit orders from index 0
        local guard = 0;
        while (GSOrder.GetOrderCount(v_id) > 0 && guard < 64) {
            guard++;
            if (!GSOrder.RemoveOrder(v_id, 0)) break;
        }
        return true;
    }

    // Assigns a randomized non-repeating tour across ALL stops in town (up to 12 unique stops)
    function AssignUniqueRandomTownOrders(v_id, town_id) {
        local stop_tiles = this.GetTownBusStopTiles(town_id);
        if (stop_tiles.len() < 2) return false;

        // Fisher-Yates shuffle so every bus gets a unique randomized circuit with zero duplicate stops
        for (local i = stop_tiles.len() - 1; i > 0; i--) {
            local j = GSBase.RandRange(i + 1);
            local tmp = stop_tiles[i];
            stop_tiles[i] = stop_tiles[j];
            stop_tiles[j] = tmp;
        }

        this.ClearAllVehicleOrders(v_id, true);

        // Filter to stops physically reachable by road from the vehicle's current tile/depot
        local veh_tile = GSVehicle.GetLocation(v_id);
        local reachable = [];
        foreach (st_t in stop_tiles) {
            if (this.IsRoadNetworkConnected(veh_tile, st_t)) {
                reachable.append(st_t);
            }
        }
        if (reachable.len() < 2) reachable = stop_tiles;

        // Append up to 8 unique reachable stops in this town (zero repeats, zero foreign-town stops)
        local used = {};
        local added = 0;
        for (local idx = 0; idx < reachable.len() && added < 12; idx++) {
            local cand = reachable[idx];
            if (!used.rawin(cand) && GSTile.GetClosestTown(cand) == town_id) {
                used[cand] <- true;
                GSOrder.AppendOrder(v_id, cand, GSOrder.OF_NONE);
                added++;
            }
        }

        if (added >= 2) {
            if (GSVehicle.GetState(v_id) == GSVehicle.VS_STOPPED || GSVehicle.GetState(v_id) == GSVehicle.VS_IN_DEPOT) {
                GSVehicle.StartStopVehicle(v_id);
            }
            return true;
        }
        return false;
    }

    // Waits for recalled town buses to physically enter the depot, then assigns their multi-stop orders & releases them
    function ProcessTownRebuilds() {
        local finished_towns = [];
        local now = GSController.GetTick();

        foreach (town_id, job in this.rebuilding_towns) {
            local remaining = [];
            local timed_out = (now - job.start_tick) > 1200;

            foreach (v_id in job.buses) {
                if (!GSVehicle.IsValidVehicle(v_id)) continue;
                if (GSVehicle.GetState(v_id) == GSVehicle.VS_IN_DEPOT || timed_out) {
                    this.AssignUniqueRandomTownOrders(v_id, town_id);
                } else {
                    // Re-issue depot order if vehicle is still en route
                    GSVehicle.SendVehicleToDepot(v_id);
                    remaining.append(v_id);
                }
            }

            if (remaining.len() == 0) {
                finished_towns.append(town_id);
                GSLog.Info("All recalled buses in " + GSTown.GetName(town_id) + " re-routed across full multi-stop network!");
            } else {
                job.buses = remaining;
            }
        }

        foreach (tid in finished_towns) {
            delete this.rebuilding_towns[tid];
        }
    }

    // Full Double-Down Rebuild: Recall town buses to depot -> Prune overlapping pairs -> Place new spaced stops -> Queue depot re-routing
    function DoubleDownCityNetwork(town_id, min_cash) {
        local t_tile = GSTown.GetLocation(town_id);
        local max_r = 16 + ((GSTown.GetPopulation(town_id) / 5000) * 3); if (max_r > 48) max_r = 48;
        local town_buses = [];

        // 1. Recall all passenger buses serving this town to the depot
        foreach (v_id, _ in GSVehicleList()) {
            if (GSVehicle.GetVehicleType(v_id) != GSVehicle.VT_ROAD) continue;
            if (!GSCargo.HasCargoClass(this.GetPrimaryCargo(v_id), GSCargo.CC_PASSENGERS)) continue;
            if (this.HasTransferOrder(v_id)) continue;

            local serves_town = false;
            for (local i = 0; i < GSOrder.GetOrderCount(v_id); i++) {
                if (GSOrder.IsGotoStationOrder(v_id, i)) {
                    if (GSTile.GetClosestTown(GSOrder.GetOrderDestination(v_id, i)) == town_id) {
                        serves_town = true;
                        break;
                    }
                }
            }
            if (serves_town) {
                town_buses.append(v_id);
            }
        }

        // 2. Iteratively prune pairs inside each other's 3x3 coverage square at random
        this.PruneOverlappingTownPairsRandomly(town_id);

        // 3. Place new spread-out stops up to the 5k-scaled station cap
        local target_cap = this.GetTownStationCap(town_id);
        local current_stops = this.GetTownBusStopTiles(town_id).len();
        local pass_cargo = this.GetPassengerCargoID();
        local best_bus = this.FindBestRoadVehicleForCargo(pass_cargo);

        GSRoad.SetCurrentRoadType(GSRoad.ROADTYPE_ROAD);
        while (current_stops < target_cap) {
            local new_spot = this.FindCompetitiveOrCentralRoadSpot(town_id, -1);
            if (!GSMap.IsValidTile(new_spot)) break;

            local existing = this.GetTownBusStopTiles(town_id);
            if (existing.len() > 0 && !this.BuildSimpleRoad(existing[0], new_spot)) {
                this.blocked_tiles[new_spot] <- true;
                continue;
            }

            local front = this.GetAdjacentRoadTile(new_spot);
            if (!GSMap.IsValidTile(front)) {
                this.blocked_tiles[new_spot] <- true;
                continue;
            }

            this.EnsureTownCouncilApproval(town_id);
              if (GSRoad.BuildDriveThroughRoadStation(new_spot, front, GSRoad.ROADVEHTYPE_BUS, GSStation.STATION_NEW)) {
                this.MarkStationProtected(new_spot);
                current_stops++;
            } else {
                this.blocked_tiles[new_spot] <- true;
            }
        }

        // 4. Reassign multi-stop tours directly on active town buses without halting them in depots
        if (town_buses.len() > 0) {
            foreach (v_id in town_buses) {
                if (GSVehicle.IsValidVehicle(v_id)) {
                    this.AssignUniqueRandomTownOrders(v_id, town_id);
                    this.EnsureVehicleRunning(v_id);
                }
            }
            GSLog.Info("Live-updated " + town_buses.len() + " buses in " + GSTown.GetName(town_id) + " across expanded stop network.");
        }

        // 5. Launch extra buses directly from depot if station count exceeds bus count
        local final_stops = this.GetTownBusStopTiles(town_id);
        local existing_cnt = this.CountCityBuses(town_id); if (final_stops.len() >= 2 && existing_cnt < final_stops.len() && GSEngine.IsValidEngine(best_bus)) {
            local needed = final_stops.len() - existing_cnt;
            if (this.HasVehicleSlot(GSVehicle.VT_ROAD, needed) && this.EnsureOperatingProfitFunds(min_cash, GSEngine.GetPrice(best_bus) * needed, true)) {
                local depot = this.BuildDepotNear(final_stops[0]);
                if (GSMap.IsValidTile(depot)) {
                    for (local n = 0; n < needed; n++) {
                        local nb = GSVehicle.BuildVehicle(depot, best_bus);
                        if (GSVehicle.IsValidVehicle(nb)) {
                            this.AssignUniqueRandomTownOrders(nb, town_id);
                        }
                    }
                }
            }
        }
    }

    function GetMailCargoID() {
        foreach (c_id, _ in GSCargoList()) {
            if (GSCargo.HasCargoClass(c_id, GSCargo.CC_MAIL)) return c_id;
        }
        return -1;
    }

    last_mail_scan_tick = 0;

    function IsValidMailBayTile(t, town_id, mail_cargo) {
        if (!GSMap.IsValidTile(t) || this.blocked_tiles.rawin(t) || !GSRoad.IsRoadTile(t) || GSTile.IsStationTile(t)) return false;
        if (this.CountConnectedRoadNeighbors(t) > 2 || !this.EnsureTileFlat(t)) return false;
        if (GSTile.GetClosestTown(t) != town_id) return false;

        local acc = GSTile.GetCargoAcceptance(t, mail_cargo, 1, 1, 3);
        local prod = GSTile.GetCargoProduction(t, mail_cargo, 1, 1, 3);
        if (acc < 4 && prod < 1) return false;

        // Keep outside existing truck stop 3x3 catchment squares (Manhattan distance >= 4)
        foreach (st_id, _ in GSStationList(GSStation.STATION_TRUCK_STOP)) {
            if (GSTile.GetDistanceManhattanToTile(t, GSStation.GetLocation(st_id)) < 4) return false;
        }
        return true;
    }

    // Prioritizes straight road tiles immediately next to Bus Stops in town_id, falling back to downtown streets
    function FindDowntownMailSpot(town_id, mail_cargo) {
        local offsets = [[1,0], [-1,0], [0,1], [0,-1], [2,0], [-2,0], [0,2], [0,-2]];

        // 1. Place Mail Truck bays right next to existing Bus Stops whenever possible
        foreach (bst_id, _ in GSStationList(GSStation.STATION_BUS_STOP)) {
            local b_tile = GSStation.GetLocation(bst_id);
            if (GSTile.GetClosestTown(b_tile) != town_id) continue;
            local bx = GSMap.GetTileX(b_tile);
            local by = GSMap.GetTileY(b_tile);

            foreach (off in offsets) {
                local cand = GSMap.GetTileIndex(bx + off[0], by + off[1]);
                if (this.IsValidMailBayTile(cand, town_id, mail_cargo)) {
                    return cand;
                }
            }
        }

        // 2. Fallback: scan outward from town center for any straight flat road tile with Mail demand
        local center = GSTown.GetLocation(town_id);
        local cx = GSMap.GetTileX(center);
        local cy = GSMap.GetTileY(center);
        local max_r = 12 + (GSTown.GetPopulation(town_id) / 1000);
        if (max_r > 36) max_r = 36;

        for (local r = 1; r <= max_r; r++) {
            for (local dx = -r; dx <= r; dx++) {
                for (local dy = -r; dy <= r; dy++) {
                    local t = GSMap.GetTileIndex(cx + dx, cy + dy);
                    if (this.IsValidMailBayTile(t, town_id, mail_cargo)) return t;
                }
            }
        }
        return -1;
    }

    // Scans ALL 1,000+ pop cities every ~200 ticks so Mail bays and Mail Trucks launch early (1950s+)
    function ActivateAllCityMailNetworks(min_cash) {
        if ((GSController.GetTick() - this.last_mail_scan_tick) < 200) return;
        this.last_mail_scan_tick = GSController.GetTick();

        local towns = GSTownList();
        towns.Valuate(GSTown.GetPopulation);
        towns.Sort(GSList.SORT_BY_VALUE, false);

        foreach (t_id, pop in towns) {
            if (pop < 1000) break;
            if (this.ExpandCityMailNetwork(t_id, min_cash)) return;
        }
    }

    function FindBestMailTruck(mail_cargo) {
        local best_e = -1;
        local best_score = -999999999;
        foreach (e_id, _ in GSEngineList(GSVehicle.VT_ROAD)) {
            if (!GSEngine.IsBuildable(e_id)) continue;
            if (GSEngine.GetRoadType(e_id) != GSRoad.ROADTYPE_ROAD) continue;
            if (GSEngine.GetCargoType(e_id) != mail_cargo && !GSEngine.CanRefitCargo(e_id, mail_cargo)) continue;
            // Prefer single-unit mail trucks (no "with" / articulated trailer) to avoid NoGo multi-part build bugs
            local ename = GSEngine.GetName(e_id);
            local is_artic = (ename != null && ename.find("with") != null);
            local score = this.ScoreRoadEngineNetEfficiency(e_id) - (is_artic ? 50000 : 0);
            if (score > best_score) { best_score = score; best_e = e_id; }
        }
        return best_e;
    }

    function GetTownMailStopTiles(town_id, mail_cargo) {
        local mail_stops = [];
        foreach (st_id, _ in GSStationList(GSStation.STATION_TRUCK_STOP)) {
            local st_tile = GSStation.GetLocation(st_id);
            if (GSTile.GetClosestTown(st_tile) != town_id) continue;

            local is_freight = false;
            foreach (cid, _ in GSCargoList()) {
                if (cid != mail_cargo && !GSCargo.HasCargoClass(cid, GSCargo.CC_PASSENGERS) && GSStation.GetCargoWaiting(st_id, cid) > 0) {
                    is_freight = true;
                    break;
                }
            }
            if (!is_freight) mail_stops.append(st_tile);
        }
        return mail_stops;
    }

    // Iteratively removes one random Mail Truck bay from any pair inside each other's 3x3 catchment square
    function PruneOverlappingMailPairsRandomly(town_id, mail_cargo) {
        local deleted = 0;
        while (true) {
            local town_mail_sts = [];
            foreach (st_id, _ in GSStationList(GSStation.STATION_TRUCK_STOP)) {
                local st_tile = GSStation.GetLocation(st_id);
                if (GSTile.GetClosestTown(st_tile) != town_id) continue;
                town_mail_sts.append(st_id);
            }

            local overlap_pairs = [];
            for (local i = 0; i < town_mail_sts.len(); i++) {
                for (local j = i + 1; j < town_mail_sts.len(); j++) {
                    local ta = GSStation.GetLocation(town_mail_sts[i]);
                    local tb = GSStation.GetLocation(town_mail_sts[j]);
                    local dx = abs(GSMap.GetTileX(ta) - GSMap.GetTileX(tb));
                    local dy = abs(GSMap.GetTileY(ta) - GSMap.GetTileY(tb));
                    if (dx <= 3 && dy <= 3) {
                        overlap_pairs.append([town_mail_sts[i], town_mail_sts[j]]);
                    }
                }
            }

            if (overlap_pairs.len() == 0) break;
            local chosen_pair = overlap_pairs[GSBase.RandRange(overlap_pairs.len())];
            local victim_st = chosen_pair[GSBase.RandRange(2)];
            if (GSRoad.RemoveRoadStation(GSStation.GetLocation(victim_st))) {
                deleted++;
            } else {
                break;
            }
        }
        if (deleted > 0) {
            GSLog.Info("Pruned " + deleted + " overlapping Mail bay(s) in " + GSTown.GetName(town_id) + ".");
        }
    }

    // Assigns a shuffled non-repeating tour across up to 8 reachable Mail bays in town_id
    function AssignUniqueRandomMailOrders(v_id, town_id, mail_stops) {
        if (mail_stops.len() < 2) return false;
        local copy = [];
        foreach (t in mail_stops) copy.append(t);

        for (local i = copy.len() - 1; i > 0; i--) {
            local j = GSBase.RandRange(i + 1);
            local tmp = copy[i];
            copy[i] = copy[j];
            copy[j] = tmp;
        }

        this.ClearAllVehicleOrders(v_id, true);

        local veh_tile = GSVehicle.GetLocation(v_id);
        local used = {};
        local added = 0;
        for (local idx = 0; idx < copy.len() && added < 12; idx++) {
            local cand = copy[idx];
            if (!used.rawin(cand) && this.IsRoadNetworkConnected(veh_tile, cand)) {
                used[cand] <- true;
                GSOrder.AppendOrder(v_id, cand, GSOrder.OF_NONE);
                added++;
            }
        }
        return (added >= 2);
    }

    function ExpandCityMailNetwork(town_id, min_cash) {
        if (!GSTown.IsValidTown(town_id) || GSTown.GetPopulation(town_id) < 1000) return false;
        local now = GSController.GetTick();
        if (this.mail_town_cooldown.rawin(town_id) && (now - this.mail_town_cooldown[town_id]) < 2000) return false;
        this.mail_town_cooldown[town_id] <- now;

        local mail_cargo = this.GetMailCargoID();
        if (!GSCargo.IsValidCargo(mail_cargo)) return false;

        local best_mail_truck = this.FindBestMailTruck(mail_cargo);
        if (!GSEngine.IsValidEngine(best_mail_truck)) return false;

        // Every +1,000 pop milestone, prune overlapping 3x3 Mail pairs & refresh Mail Truck routes
        local mail_tier = GSTown.GetPopulation(town_id) / 5000;
        local needs_tier_refresh = (!this.mail_rebuilt_tier.rawin(town_id) || this.mail_rebuilt_tier[town_id] < mail_tier);
        if (needs_tier_refresh) {
            this.mail_rebuilt_tier[town_id] <- mail_tier;
            this.PruneOverlappingMailPairsRandomly(town_id, mail_cargo);
        }

        local mail_stops = this.GetTownMailStopTiles(town_id, mail_cargo);
        local target_mail_stops = this.GetTownMailStationCap(town_id);

        // Build missing Mail bays (+1 per 1,000 pop), preferring tiles right next to Bus Stops
        if (mail_stops.len() < target_mail_stops) {
            if (GSCompany.GetBankBalance(GSCompany.COMPANY_FIRST) >= 8000 || this.EnsureOperatingProfitFunds(min_cash, 6000, true)) {
                GSRoad.SetCurrentRoadType(GSRoad.ROADTYPE_ROAD);
                while (mail_stops.len() < target_mail_stops) {
                    local spot = this.FindDowntownMailSpot(town_id, mail_cargo);
                    if (!GSMap.IsValidTile(spot)) break;
                    local front = this.GetAdjacentRoadTile(spot);
                    if (!GSMap.IsValidTile(front)) { this.blocked_tiles[spot] <- true; continue; }

                    this.EnsureTownCouncilApproval(town_id);
                      if (GSRoad.BuildDriveThroughRoadStation(spot, front, GSRoad.ROADVEHTYPE_TRUCK, GSStation.STATION_NEW)) {
                        this.MarkStationProtected(spot);
                        mail_stops.append(spot);
                    } else {
                        this.blocked_tiles[spot] <- true;
                    }
                }
            }
        }

        if (mail_stops.len() < 2) return false;

        // Collect existing Mail Trucks for this city & reassign non-repeating shuffled orders on 1k milestones
        local target_mgroup = "Mail: " + GSTown.GetName(town_id);
        if (target_mgroup.len() > 30) target_mgroup = target_mgroup.slice(0, 30);

        local city_mail_trucks = [];
        foreach (v_id, _ in GSVehicleList()) {
            if (GSVehicle.GetVehicleType(v_id) != GSVehicle.VT_ROAD) continue;
            if (this.GetPrimaryCargo(v_id) != mail_cargo) continue;

            local gid = GSVehicle.GetGroupID(v_id);
            local in_mgroup = (gid != GSGroup.GROUP_DEFAULT && GSGroup.IsValidGroup(gid) && GSGroup.GetName(gid) == target_mgroup);
            local has_town_order = (GSOrder.GetOrderCount(v_id) > 0 && GSOrder.IsGotoStationOrder(v_id, 0) && GSTile.GetClosestTown(GSOrder.GetOrderDestination(v_id, 0)) == town_id);

            if (in_mgroup || has_town_order) {
                city_mail_trucks.append(v_id);
                if (needs_tier_refresh) {
                    this.AssignUniqueRandomMailOrders(v_id, town_id, mail_stops);
                    this.EnsureVehicleRunning(v_id);
                }
            }
        }

        // Scale Mail Trucks up to 1 per Mail bay (matching bus stop scaling)
        local desired_trucks = mail_stops.len();
        if (city_mail_trucks.len() >= desired_trucks) return false;
        if (!this.HasVehicleSlot(GSVehicle.VT_ROAD, 1)) return false;

        local to_buy = desired_trucks - city_mail_trucks.len();
        local truck_price = GSEngine.GetPrice(best_mail_truck);
        local total_cost = (truck_price * to_buy) + 4000;

        if (GSCompany.GetBankBalance(GSCompany.COMPANY_FIRST) < (total_cost + 3000) && GSCompany.GetBankBalance(GSCompany.COMPANY_FIRST) > -500000) {
            if (!this.EnsureOperatingProfitFunds(min_cash, total_cost, true)) {
                to_buy = 2;
                total_cost = (truck_price * 2) + 4000;
                if (GSCompany.GetBankBalance(GSCompany.COMPANY_FIRST) < (total_cost + 5000) && !this.EnsureOperatingProfitFunds(min_cash, total_cost, true)) {
                    return false;
                }
            }
        }

        local depot = -1;
        foreach (d_tile, _ in GSDepotList(GSVehicle.VT_ROAD)) {
            local d_front = GSRoad.GetRoadDepotFrontTile(d_tile);
            if (GSMap.IsValidTile(d_front) && (GSTile.GetClosestTown(d_tile) == town_id || GSTile.GetDistanceManhattanToTile(d_tile, mail_stops[0]) <= 28)) {
                if (this.IsRoadNetworkConnected(d_front, mail_stops[0])) {
                    depot = d_tile;
                    break;
                }
            }
        }
        if (!GSMap.IsValidTile(depot)) {
            for (local s_idx = 0; s_idx < mail_stops.len(); s_idx++) {
                depot = this.BuildDepotNear(mail_stops[s_idx]);
                if (GSMap.IsValidTile(depot)) break;
            }
        }
        if (!GSMap.IsValidTile(depot)) return false;

        local bought = 0;
        for (local k = 0; k < to_buy; k++) {
            local mt = GSVehicle.BuildVehicleWithRefit(depot, best_mail_truck, mail_cargo);
            if (!GSVehicle.IsValidVehicle(mt)) {
                this.mail_town_cooldown[town_id] <- GSController.GetTick() + 10000;
                break;
            }
            if (this.AssignUniqueRandomMailOrders(mt, town_id, mail_stops)) {
                this.EnsureVehicleRunning(mt);
                bought++;
            } else {
                this.selling_vehicles[mt] <- true;
                GSVehicle.SellVehicle(mt);
                this.mail_town_cooldown[town_id] <- GSController.GetTick() + 10000;
                break;
            }
        }
        if (bought > 0) {
            this.OrganizeVehiclesIntoGroups();
            GSLog.Info("Bought " + bought + " Mail Truck(s) in " + GSTown.GetName(town_id) + " (" + mail_stops.len() + " mail bays, +1/1k scaling)!");
            return true;
        }
        return false;
    }

    // Plants trees around town if Local Authority rating is Very Poor/Appalling or council attitude is Hostile
    function EnsureTownCouncilApproval(town_id) {
        if (!GSTown.IsValidTown(town_id)) return false;
        local rating = GSTown.GetRating(town_id, GSCompany.COMPANY_FIRST);
        local hostile_council = GSGameSettings.IsValid("difficulty.town_council_tolerance") && (GSGameSettings.GetValue("difficulty.town_council_tolerance") >= 2);

        if (rating == GSTown.TOWN_RATING_NONE || rating >= GSTown.TOWN_RATING_MEDIOCRE || (!hostile_council && rating >= GSTown.TOWN_RATING_POOR)) {
            return true;
        }
        return this.ImproveTownRatingWithTrees(town_id);
    }

    // Finds a straight downtown road tile in town_id that accepts cargo_id (Food or Water) for a drive-through truck bay
    function FindTownCargoDropoffSpot(town_id, cargo_id) {
        local center = GSTown.GetLocation(town_id);
        local cx = GSMap.GetTileX(center);
        local cy = GSMap.GetTileY(center);
        local max_r = 14 + (GSTown.GetPopulation(town_id) / 2000);
        if (max_r > 32) max_r = 32;

        for (local r = 1; r <= max_r; r++) {
            for (local dx = -r; dx <= r; dx++) {
                for (local dy = -r; dy <= r; dy++) {
                    local t = GSMap.GetTileIndex(cx + dx, cy + dy);
                    if (!GSMap.IsValidTile(t) || this.blocked_tiles.rawin(t) || !GSRoad.IsRoadTile(t) || GSTile.IsStationTile(t)) continue;
                    if (this.CountConnectedRoadNeighbors(t) > 2 || !this.EnsureTileFlat(t)) continue;
                    if (GSTile.GetClosestTown(t) != town_id) continue;

                    // Require strong acceptance (>= 8/8 = 8 units) so the town registers monthly delivery
                    if (GSTile.GetCargoAcceptance(t, cargo_id, 1, 1, 3) < 8) continue;

                    // Avoid overlapping existing truck stops
                    local too_close = false;
                    foreach (st_id, _ in GSStationList(GSStation.STATION_TRUCK_STOP)) {
                        if (GSTile.GetDistanceManhattanToTile(t, GSStation.GetLocation(st_id)) < 4) {
                            too_close = true;
                            break;
                        }
                    }
                    if (!too_close) return t;
                }
            }
        }
        return -1;
    }

    // Checks if we already have a truck route delivering cargo_id into town_id
    function TownAlreadyHasGrowthDelivery(town_id, cargo_id) {
        foreach (v_id, _ in GSVehicleList()) {
            if (GSVehicle.GetVehicleType(v_id) != GSVehicle.VT_ROAD) continue;
            if (this.GetPrimaryCargo(v_id) != cargo_id) continue;
            local cnt = GSOrder.GetOrderCount(v_id);
            for (local i = 0; i < cnt; i++) {
                if (GSOrder.IsGotoStationOrder(v_id, i)) {
                    if (GSTile.GetClosestTown(GSOrder.GetOrderDestination(v_id, i)) == town_id) {
                        return true;
                    }
                }
            }
        }
        return false;
    }

    // Bootstraps a Food Processing Plant by hauling Grain/Livestock (Arctic) or Maize/Fruit (Tropic) when Food output is 0
    function BootstrapFoodProcessingFeeder(town_id, food_cargo, min_cash, max_payback) {
        if (!this.HasVehicleSlot(GSVehicle.VT_ROAD, 2)) return false;
        local t_tile = GSTown.GetLocation(town_id);

        // Find the closest Food Processing Plant (accepts raw inputs & produces FOOD) within 130 tiles of town_id
        local target_plant = -1;
        local best_plant_dist = 999999;
        foreach (ind_id, _ in GSIndustryList()) {
            if (!GSCargoList_IndustryProducing(ind_id).HasItem(food_cargo)) continue;
            local d = GSTile.GetDistanceManhattanToTile(GSIndustry.GetLocation(ind_id), t_tile);
            if (d <= 130 && d < best_plant_dist) {
                best_plant_dist = d;
                target_plant = ind_id;
            }
        }
        if (target_plant == -1) return false;

        // Find a producing Farm/Plantation supplying any cargo accepted by target_plant
        local src_farm = -1;
        local raw_cargo = -1;
        local best_farm_dist = 999999;
        local accepted = GSCargoList_IndustryAccepting(target_plant);

        foreach (farm_id, _ in GSIndustryList()) {
            if (farm_id == target_plant || this.IndustryHasOurTruckStop(farm_id)) continue;
            foreach (cid, _ in GSCargoList_IndustryProducing(farm_id)) {
                if (!accepted.HasItem(cid)) continue;
                if (GSIndustry.GetLastMonthProduction(farm_id, cid) < 25) continue;

                local d = GSTile.GetDistanceManhattanToTile(GSIndustry.GetLocation(farm_id), GSIndustry.GetLocation(target_plant));
                if (d >= 12 && d <= 110 && d < best_farm_dist) {
                    best_farm_dist = d;
                    src_farm = farm_id;
                    raw_cargo = cid;
                }
            }
        }
        if (src_farm == -1 || !GSCargo.IsValidCargo(raw_cargo)) return false;

        local best_truck = this.FindBestRoadVehicleForCargo(raw_cargo);
        if (!GSEngine.IsValidEngine(best_truck)) return false;

        local total_capex = (best_farm_dist * 550) + 22000 + (GSEngine.GetPrice(best_truck) * 2);
        local speed = GSEngine.GetMaxSpeed(best_truck);
        local cap = GSEngine.GetCapacity(best_truck);
        local transit_days = (best_farm_dist * 25) / (speed > 0 ? speed : 40);
        if (transit_days < 5) transit_days = 5;

        local raw_net = (((GSCargo.GetCargoIncome(raw_cargo, best_farm_dist, transit_days) * cap * 0.90) * (365.0 / (transit_days * 2.4))) - GSEngine.GetRunningCost(best_truck)) * 2;
        local annual_net = this.AdjustNetProfitForGameSettings(raw_net, GSVehicle.VT_ROAD, best_farm_dist + 6, total_capex);
        if (annual_net <= 0 || (total_capex / annual_net) > (max_payback + 2)) return false;

        GSRoad.SetCurrentRoadType(GSRoad.ROADTYPE_ROAD);
        local spot_a = this.FindBuildSpotNearIndustry(src_farm);
        local spot_b = this.FindBuildSpotNearIndustry(target_plant);
        local front_a = this.FindFlatNeighbor(spot_a);
        local front_b = this.FindFlatNeighbor(spot_b);
        if (!GSMap.IsValidTile(front_a) || !GSMap.IsValidTile(front_b)) return false;
        if (!this.EnsureOperatingProfitFunds(min_cash, total_capex, true)) return false;

        if (!GSRoad.BuildRoadStation(spot_a, front_a, GSRoad.ROADVEHTYPE_TRUCK, GSStation.STATION_NEW)) return false;
        this.MarkStationProtected(spot_a);
        if (!GSRoad.BuildRoadStation(spot_b, front_b, GSRoad.ROADVEHTYPE_TRUCK, GSStation.STATION_NEW)) {
            GSRoad.RemoveRoadStation(spot_a);
            return false;
        }
        this.MarkStationProtected(spot_b);

        if (!this.BuildSimpleRoad(front_a, front_b)) {
            GSRoad.RemoveRoadStation(spot_a);
            GSRoad.RemoveRoadStation(spot_b);
            return false;
        }

        local depot_tile = this.BuildDepotNear(front_a);
        if (!GSMap.IsValidTile(depot_tile)) return false;

        local t1 = GSVehicle.BuildVehicleWithRefit(depot_tile, best_truck, raw_cargo);
        if (GSVehicle.IsValidVehicle(t1)) {
            GSOrder.AppendOrder(t1, spot_a, GSOrder.OF_FULL_LOAD_ANY);
            GSOrder.AppendOrder(t1, spot_b, GSOrder.OF_UNLOAD);
            this.EnsureVehicleRunning(t1);
            local t2 = GSVehicle.CloneVehicle(depot_tile, t1, true);
            if (GSVehicle.IsValidVehicle(t2)) this.EnsureVehicleRunning(t2);
            this.SendROIAdvisoryNews("Food Chain Feeder (" + GSCargo.GetCargoLabel(raw_cargo) + "): " + GSIndustry.GetName(src_farm) + " -> " + GSIndustry.GetName(target_plant), raw_cargo, spot_a);
            return true;
        }
        return false;
    }

    // Supplies Food (Sub-Arctic snowline & Sub-Tropical desert) and Water (Sub-Tropical desert) so towns can grow
    function SupplyTownGrowthCargo(town_id, min_cash, max_payback) {
        if (!GSTown.IsValidTown(town_id) || !this.HasVehicleSlot(GSVehicle.VT_ROAD, 2)) return false;

        local landscape = GSGame.GetLandscape();
        local t_tile = GSTown.GetLocation(town_id);
        local needed_labels = [];

        if (landscape == GSGame.LT_ARCTIC) {
            local snow_line = GSGame.GetSnowLine();
            if (GSTile.GetMaxHeight(t_tile) >= snow_line || GSTile.IsSnowTile(t_tile)) {
                needed_labels.append("FOOD");
            }
        } else if (landscape == GSGame.LT_TROPIC) {
            if (GSTile.GetTropicZone(t_tile) == GSTile.TROPICZONE_DESERT) {
                needed_labels.append("FOOD");
                needed_labels.append("WATR");
            }
        }

        if (needed_labels.len() == 0) return false;

        foreach (lbl in needed_labels) {
            local cargo_id = -1;
            foreach (cid, _ in GSCargoList()) {
                if (GSCargo.GetCargoLabel(cid) == lbl) { cargo_id = cid; break; }
            }
            if (!GSCargo.IsValidCargo(cargo_id)) continue;
            if (this.TownAlreadyHasGrowthDelivery(town_id, cargo_id)) continue;

            local best_truck = this.FindBestRoadVehicleForCargo(cargo_id);
            if (!GSEngine.IsValidEngine(best_truck)) continue;

            // Locate the closest producing Food Processing Plant or Water Supply within 120 tiles
            local best_ind = -1;
            local best_dist = 999999;
            foreach (ind_id, _ in GSIndustryList()) {
                if (GSIndustry.GetLastMonthProduction(ind_id, cargo_id) < 25) continue;
                local d = GSTile.GetDistanceManhattanToTile(GSIndustry.GetLocation(ind_id), t_tile);
                if (d >= 12 && d <= 120 && d < best_dist) {
                    best_dist = d;
                    best_ind = ind_id;
                }
            }
            if (best_ind == -1) {
                if (lbl == "FOOD" && this.BootstrapFoodProcessingFeeder(town_id, cargo_id, min_cash, max_payback)) return true;
                continue;
            }

            local total_capex = (best_dist * 550) + 22000 + (GSEngine.GetPrice(best_truck) * 2);
            local speed = GSEngine.GetMaxSpeed(best_truck);
            local cap = GSEngine.GetCapacity(best_truck);
            local transit_days = (best_dist * 25) / (speed > 0 ? speed : 40);
            if (transit_days < 5) transit_days = 5;

            local raw_net = (((GSCargo.GetCargoIncome(cargo_id, best_dist, transit_days) * cap * 0.85) * (365.0 / (transit_days * 2.4))) - GSEngine.GetRunningCost(best_truck)) * 2;
            local annual_net = this.AdjustNetProfitForGameSettings(raw_net, GSVehicle.VT_ROAD, best_dist + 6, total_capex);
            // Allow slightly relaxed payback (+2 yrs) because unlocking town growth multiplies future passenger revenue
            if (annual_net <= 0 || (total_capex / annual_net) > (max_payback + 2)) continue;

            GSRoad.SetCurrentRoadType(GSRoad.ROADTYPE_ROAD);
            local src_spot = this.FindBuildSpotNearIndustry(best_ind);
            local src_front = this.FindFlatNeighbor(src_spot);
            local dst_spot = this.FindTownCargoDropoffSpot(town_id, cargo_id);
            local dst_front = this.GetAdjacentRoadTile(dst_spot);

            if (!GSMap.IsValidTile(src_front) || !GSMap.IsValidTile(dst_spot) || !GSMap.IsValidTile(dst_front)) continue;
            if (!this.EnsureOperatingProfitFunds(min_cash, total_capex, true)) return false;

            this.EnsureTownCouncilApproval(town_id);
            if (!GSRoad.BuildRoadStation(src_spot, src_front, GSRoad.ROADVEHTYPE_TRUCK, GSStation.STATION_NEW)) continue;
            this.MarkStationProtected(src_spot);

            if (!GSRoad.BuildDriveThroughRoadStation(dst_spot, dst_front, GSRoad.ROADVEHTYPE_TRUCK, GSStation.STATION_NEW)) {
                GSRoad.RemoveRoadStation(src_spot);
                continue;
            }
            this.MarkStationProtected(dst_spot);

            if (!this.BuildSimpleRoad(src_front, dst_front)) {
                GSRoad.RemoveRoadStation(src_spot);
                GSRoad.RemoveRoadStation(dst_spot);
                continue;
            }

            local depot_tile = this.BuildDepotNear(src_front);
            if (!GSMap.IsValidTile(depot_tile)) continue;

            local t1 = GSVehicle.BuildVehicleWithRefit(depot_tile, best_truck, cargo_id);
            if (GSVehicle.IsValidVehicle(t1)) {
                GSOrder.AppendOrder(t1, src_spot, GSOrder.OF_FULL_LOAD_ANY);
                GSOrder.AppendOrder(t1, dst_spot, GSOrder.OF_UNLOAD);
                this.EnsureVehicleRunning(t1);
                local t2 = GSVehicle.CloneVehicle(depot_tile, t1, true);
                if (GSVehicle.IsValidVehicle(t2)) this.EnsureVehicleRunning(t2);
                this.SendROIAdvisoryNews("Town Growth Supply (" + lbl + "): " + GSIndustry.GetName(best_ind) + " -> " + GSTown.GetName(town_id), cargo_id, dst_spot);
                return true;
            }
        }
        return false;
    }

    function GrowFocusTownAndCompete(min_cash, max_payback) {
        if (!this.HasVehicleSlot(GSVehicle.VT_ROAD, 2)) {
            this.TryRecycleLowestProfitVehicle(GSVehicle.VT_ROAD);
            if (!this.HasVehicleSlot(GSVehicle.VT_ROAD, 2)) return;
        }
        local pass_cargo = this.GetPassengerCargoID();
        local best_bus = this.FindBestRoadVehicleForCargo(pass_cargo);
        if (!GSEngine.IsValidEngine(best_bus)) {
            GSLog.Info("Diag: No buildable bus available yet.");
            return;
        }

        local cur_cap = (this.focus_town != -1 && GSTown.IsValidTown(this.focus_town)) ? this.GetTownStationCap(this.focus_town) : 4;
        if (this.focus_town != -1 && (!GSTown.IsValidTown(this.focus_town) || this.CountOurStationsInTown(this.focus_town) >= cur_cap)) {
            this.focus_town = -1;
        }

        if (this.focus_town == -1) {
            local towns = GSTownList();
            towns.Valuate(GSTown.GetPopulation);
            towns.Sort(GSList.SORT_BY_VALUE, false);
            foreach (t_id, pop in towns) {
                local st_cap = this.GetTownStationCap(t_id);
                if (pop >= 100 && this.CountOurStationsInTown(t_id) < st_cap && (!this.town_cooldown.rawin(t_id) || (GSController.GetTick() - this.town_cooldown[t_id]) > 12000)) {
                    this.focus_town = t_id;
                    GSLog.Info("Doubling down on city: " + GSTown.GetName(t_id) + " (Pop: " + pop + " | 5k-Scaled Station Cap: " + st_cap + ")");
                    break;
                }
            }
        }
        if (this.focus_town == -1) return;
        if (this.SupplyTownGrowthCargo(this.focus_town, min_cash, max_payback)) return;
        this.ExpandCityMailNetwork(this.focus_town, min_cash);

        local pop_tier = GSTown.GetPopulation(this.focus_town) / 5000;
        if (!this.rebuilt_pop_tier.rawin(this.focus_town) || this.rebuilt_pop_tier[this.focus_town] < pop_tier) {
            this.rebuilt_pop_tier[this.focus_town] <- pop_tier;
            this.DoubleDownCityNetwork(this.focus_town, min_cash);
            return;
        }

        GSRoad.SetCurrentRoadType(GSRoad.ROADTYPE_ROAD);
        local stop_a = this.FindCompetitiveOrCentralRoadSpot(this.focus_town, -1);
        local stop_b = this.FindCompetitiveOrCentralRoadSpot(this.focus_town, stop_a);
        if (!GSMap.IsValidTile(stop_a) || !GSMap.IsValidTile(stop_b)) {
            this.town_cooldown[this.focus_town] <- GSController.GetTick();
            GSLog.Info("Diag: No flat road tiles in " + GSTown.GetName(this.focus_town) + "; trying next town.");
            this.focus_town = -1;
            return;
        }

        local capex = (GSEngine.GetPrice(best_bus) * 2) + 12000;
        if (!this.EnsureOperatingProfitFunds(min_cash, capex, true)) {
            GSLog.Info("Diag: Insufficient funds/loan limit for bus route in " + GSTown.GetName(this.focus_town));
            return;
        }

        if (!this.BuildSimpleRoad(stop_a, stop_b)) {
            this.blocked_tiles[stop_b] <- true;
            this.town_cooldown[this.focus_town] <- GSController.GetTick();
            GSLog.Info("Diag: Could not connect bus stops in " + GSTown.GetName(this.focus_town) + "; rotating town.");
            this.focus_town = -1;
            return;
        }

        local front_a = this.GetAdjacentRoadTile(stop_a);
        local front_b = this.GetAdjacentRoadTile(stop_b);
        if (!GSMap.IsValidTile(front_a) || !GSMap.IsValidTile(front_b)) return;

        this.EnsureTownCouncilApproval(this.focus_town);
        if (!GSRoad.BuildDriveThroughRoadStation(stop_a, front_a, GSRoad.ROADVEHTYPE_BUS, GSStation.STATION_NEW)) {
            this.blocked_tiles[stop_a] <- true;
            this.town_cooldown[this.focus_town] <- GSController.GetTick();
            GSLog.Info("Diag: Blocked tile in " + GSTown.GetName(this.focus_town) + "; rotating to next town.");
            this.focus_town = -1;
            return;
        }
        this.MarkStationProtected(stop_a);

        if (!GSRoad.BuildDriveThroughRoadStation(stop_b, front_b, GSRoad.ROADVEHTYPE_BUS, GSStation.STATION_NEW)) {
            GSRoad.RemoveRoadStation(stop_a);
            return;
        }
        this.MarkStationProtected(stop_b);

        local depot_tile = this.BuildDepotNear(stop_a);
        if (!GSMap.IsValidTile(depot_tile)) return;

        local b1 = GSVehicle.BuildVehicle(depot_tile, best_bus);
        if (!GSVehicle.IsValidVehicle(b1)) { GSLog.Info("Diag: BuildVehicle failed (" + GSError.GetLastErrorString() + ") for engine " + GSEngine.GetName(best_bus)); } else {
            GSOrder.AppendOrder(b1, stop_a, GSOrder.OF_NONE);
            GSOrder.AppendOrder(b1, stop_b, GSOrder.OF_NONE);
            GSVehicle.StartStopVehicle(b1);
            local b2 = GSVehicle.CloneVehicle(depot_tile, b1, true);
            if (GSVehicle.IsValidVehicle(b2)) GSVehicle.StartStopVehicle(b2);
            this.SendROIAdvisoryNews("Growing " + GSTown.GetName(this.focus_town) + " toward 1,000,000 pop.", pass_cargo, stop_a);
        }
        this.BuildInterCityExpressBusLine(this.focus_town, min_cash, max_payback);
    }

    // Connects focus_town to a neighboring city 30-75 tiles away for high-fare inter-city passenger turnover
    function BuildInterCityExpressBusLine(town_a, min_cash, max_payback) {
        if (!GSTown.IsValidTown(town_a) || !this.HasVehicleSlot(GSVehicle.VT_ROAD, 2)) return;
        local pass_cargo = this.GetPassengerCargoID();
        local best_bus = this.FindBestRoadVehicleForCargo(pass_cargo);
        if (!GSEngine.IsValidEngine(best_bus)) return;

        local stops_a = this.GetTownBusStopTiles(town_a);
        if (stops_a.len() == 0) return;
        local tile_a = stops_a[0];

        local towns = GSTownList();
        towns.Valuate(GSTown.GetPopulation);
        towns.Sort(GSList.SORT_BY_VALUE, false);

        foreach (town_b, pop_b in towns) {
            if (town_b == town_a || pop_b < 800) continue;
            local stops_b = this.GetTownBusStopTiles(town_b);
            if (stops_b.len() == 0) continue;

            local tile_b = stops_b[0];
            local dist = GSTile.GetDistanceManhattanToTile(tile_a, tile_b);
            if (dist < 30 || dist > 75) continue;

            // Check if we already run an express bus between town_a and town_b
            local already_linked = false;
            foreach (v_id, _ in GSVehicleList()) {
                if (GSVehicle.GetVehicleType(v_id) != GSVehicle.VT_ROAD || GSOrder.GetOrderCount(v_id) != 2) continue;
                local d0 = GSOrder.GetOrderDestination(v_id, 0);
                local d1 = GSOrder.GetOrderDestination(v_id, 1);
                if ((GSTile.GetClosestTown(d0) == town_a && GSTile.GetClosestTown(d1) == town_b) ||
                    (GSTile.GetClosestTown(d0) == town_b && GSTile.GetClosestTown(d1) == town_a)) {
                    already_linked = true;
                    break;
                }
            }
            if (already_linked) continue;

            local total_capex = (dist * 500) + (GSEngine.GetPrice(best_bus) * 2) + 8000;
            local speed = GSEngine.GetMaxSpeed(best_bus);
            local cap = GSEngine.GetCapacity(best_bus);
            local transit_days = (dist * 24) / (speed > 0 ? speed : 45);
            if (transit_days < 5) transit_days = 5;

            local raw_net = (((GSCargo.GetCargoIncome(pass_cargo, dist, transit_days) * cap * 0.85) * (365.0 / (transit_days * 2.2))) - GSEngine.GetRunningCost(best_bus)) * 2;
            local annual_net = this.AdjustNetProfitForGameSettings(raw_net, GSVehicle.VT_ROAD, dist, total_capex);
            if (annual_net <= 0 || (total_capex / annual_net) > max_payback) continue;

            if (!this.EnsureOperatingProfitFunds(min_cash, total_capex, true)) return;
            if (!this.BuildSimpleRoad(tile_a, tile_b)) continue;

            local depot = this.BuildDepotNear(tile_a);
            if (!GSMap.IsValidTile(depot)) continue;

            local eb1 = GSVehicle.BuildVehicle(depot, best_bus);
            if (GSVehicle.IsValidVehicle(eb1)) {
                GSOrder.AppendOrder(eb1, tile_a, GSOrder.OF_NONE);
                GSOrder.AppendOrder(eb1, tile_b, GSOrder.OF_NONE);
                this.EnsureVehicleRunning(eb1);
                local eb2 = GSVehicle.CloneVehicle(depot, eb1, true);
                if (GSVehicle.IsValidVehicle(eb2)) this.EnsureVehicleRunning(eb2);
                GSLog.Info("Launched Inter-City Express Bus: " + GSTown.GetName(town_a) + " <-> " + GSTown.GetName(town_b) + " (" + dist + " tiles)");
                return;
            }
        }
    }

    // Counts connected road neighbors so we never try to place a drive-through stop on a 3/4-way intersection
    function CountConnectedRoadNeighbors(tile) {
        local count = 0;
        local x = GSMap.GetTileX(tile);
        local y = GSMap.GetTileY(tile);
        foreach (off in [[1,0], [-1,0], [0,1], [0,-1]]) {
            local adj = GSMap.GetTileIndex(x + off[0], y + off[1]);
            if (GSMap.IsValidTile(adj) && GSRoad.AreRoadTilesConnected(tile, adj)) count++;
        }
        return count;
    }

    // Checks minimum Manhattan distance from candidate tile to ALL our existing stations + exclude_tile
    // Ensures new stops sit 5-7 tiles from existing stops so 3-tile catchment squares chain edge-to-edge with zero gaps
    function IsWellSpacedFromOurStations(tile, exclude_tile, min_gap, require_chain) {
        if (exclude_tile != -1 && GSTile.GetDistanceManhattanToTile(tile, exclude_tile) < min_gap) {
            return false;
        }
        local nearest_dist = 9999;
        foreach (st_id, _ in GSStationList(GSStation.STATION_ANY)) {
            local d = GSTile.GetDistanceManhattanToTile(tile, GSStation.GetLocation(st_id));
            if (d < min_gap) return false;
            if (d < nearest_dist) nearest_dist = d;
        }
        if (exclude_tile != -1) {
            local d_ex = GSTile.GetDistanceManhattanToTile(tile, exclude_tile);
            if (d_ex < nearest_dist) nearest_dist = d_ex;
        }
        // If town already has stops, chain new stop within 5-8 tiles of an existing stop so coverage touches seamlessly
        if (require_chain && nearest_dist < 9999 && nearest_dist > 8) {
            return false;
        }
        return true;
    }

    function FindCompetitiveOrCentralRoadSpot(town_id, exclude_tile) {
        local center = GSTown.GetLocation(town_id);
        local cx = GSMap.GetTileX(center);
        local cy = GSMap.GetTileY(center);
        local pop = GSTown.GetPopulation(town_id);
        local max_radius = 12 + ((pop / 5000) * 4);
        if (max_radius > 48) max_radius = 48;
        local min_gap = 5;
        local pass_cargo = this.GetPassengerCargoID();
        local existing_in_town = this.CountOurStationsInTown(town_id);

        // 1. Out-compete rival stations while respecting min_gap
        for (local r = 1; r <= max_radius; r++) {
            for (local dx = -r; dx <= r; dx++) {
                for (local dy = -r; dy <= r; dy++) {
                    local t = GSMap.GetTileIndex(cx + dx, cy + dy);
                    if (GSMap.IsValidTile(t) && GSTile.IsStationTile(t) && GSTile.GetOwner(t) != GSCompany.COMPANY_FIRST) {
                        local adj = this.GetAdjacentRoadTile(t);
                        if (GSMap.IsValidTile(adj) && !this.blocked_tiles.rawin(adj) && !GSTile.IsStationTile(adj) && this.CountConnectedRoadNeighbors(adj) <= 2 && this.EnsureTileFlat(adj)) {
                            if (this.IsWellSpacedFromOurStations(adj, exclude_tile, min_gap, false)) return adj;
                        }
                    }
                }
            }
        }

        // 2. Chain stops edge-to-edge (5-8 tiles apart) across inhabited city blocks so every inch is covered
        for (local pass = 0; pass < 2; pass++) {
            local require_chain = (pass == 0 && (existing_in_town > 0 || exclude_tile != -1));
            for (local r = 1; r <= max_radius; r++) {
                for (local dx = -r; dx <= r; dx++) {
                    for (local dy = -r; dy <= r; dy++) {
                        local t = GSMap.GetTileIndex(cx + dx, cy + dy);
                        if (!GSMap.IsValidTile(t) || this.blocked_tiles.rawin(t) || !GSRoad.IsRoadTile(t) || GSTile.IsStationTile(t)) continue;
                        if (this.CountConnectedRoadNeighbors(t) > 2 || !this.EnsureTileFlat(t)) continue;
                        if (GSCargo.IsValidCargo(pass_cargo) && GSTile.GetCargoProduction(t, pass_cargo, 1, 1, 3) < 4) continue;

                        if (this.IsWellSpacedFromOurStations(t, exclude_tile, min_gap, require_chain)) {
                            return t;
                        }
                    }
                }
            }
        }
        return -1;
    }

    function CleanInvalidOrders(v_id) {
        for (local i = GSOrder.GetOrderCount(v_id) - 1; i >= 0; i--) {
            if (GSOrder.IsVoidOrder(v_id, i) || (GSOrder.IsGotoStationOrder(v_id, i) && !GSStation.IsValidStation(GSStation.GetStationID(GSOrder.GetOrderDestination(v_id, i))))) {
                GSOrder.RemoveOrder(v_id, i);
            }
        }

        local v_type = GSVehicle.GetVehicleType(v_id);
        local exp_count = this.CountExplicitOrders(v_id);

        // Repair any Train, Ship, or Aircraft with 0 or 1 explicit orders
        if ((v_type == GSVehicle.VT_RAIL || v_type == GSVehicle.VT_WATER || v_type == GSVehicle.VT_AIR) && exp_count < 2) {
            this.ReassignVehicleRoute(v_id);
            return;
        }

        // Repair any Road Vehicle (Bus, Mail Truck, or Freight Truck) left with 0 or 1 explicit orders
        if (exp_count < 2 && v_type == GSVehicle.VT_ROAD) {
            local p_cargo = this.GetPrimaryCargo(v_id);
            local veh_tile = GSVehicle.GetLocation(v_id);
            local home_town = GSTile.GetClosestTown(veh_tile);

            // 1. Urban Passenger Bus -> assign town bus network
            if (GSCargo.HasCargoClass(p_cargo, GSCargo.CC_PASSENGERS) && !this.HasTransferOrder(v_id)) {
                if (GSTown.IsValidTown(home_town) && this.AssignUniqueRandomTownOrders(v_id, home_town)) {
                    this.EnsureVehicleRunning(v_id);
                    GSLog.Info("Assigned Unassigned Bus #" + v_id + " to " + GSTown.GetName(home_town) + " network.");
                    return;
                }
            }

            // 2. Urban Mail Truck -> assign town Mail bay network
            if (GSCargo.HasCargoClass(p_cargo, GSCargo.CC_MAIL) && !this.HasTransferOrder(v_id)) {
                local mail_cargo = this.GetMailCargoID();
                if (GSTown.IsValidTown(home_town) && GSCargo.IsValidCargo(mail_cargo)) {
                    local m_stops = this.GetTownMailStopTiles(home_town, mail_cargo);
                    if (this.AssignUniqueRandomMailOrders(v_id, home_town, m_stops)) {
                        this.EnsureVehicleRunning(v_id);
                        GSLog.Info("Assigned Unassigned Mail Truck #" + v_id + " to " + GSTown.GetName(home_town) + " mail bays.");
                        return;
                    }
                }
            }

            // 3. Fallback: pair any reachable stations of the matching stop type
            local is_pass = GSCargo.HasCargoClass(p_cargo, GSCargo.CC_PASSENGERS);
            local st_type = is_pass ? GSStation.STATION_BUS_STOP : GSStation.STATION_TRUCK_STOP;
            local anchor_tile = (exp_count == 1 && GSOrder.IsGotoStationOrder(v_id, 0)) ? GSOrder.GetOrderDestination(v_id, 0) : veh_tile;

            local candidates = [];
            foreach (st_b, _ in GSStationList(st_type)) {
                local tile_b = GSStation.GetLocation(st_b);
                if (tile_b == anchor_tile) continue;
                local d = GSTile.GetDistanceManhattanToTile(anchor_tile, tile_b);
                if (d >= 3 && d <= 85 && this.IsRoadNetworkConnected(anchor_tile, tile_b)) {
                    candidates.append(tile_b);
                }
            }

            if (candidates.len() >= (2 - exp_count)) {
                for (local k = candidates.len() - 1; k > 0; k--) {
                    local r = GSBase.RandRange(k + 1);
                    local tmp = candidates[k];
                    candidates[k] = candidates[r];
                    candidates[r] = tmp;
                }
                local added = 0;
                for (local idx = 0; idx < candidates.len() && (exp_count + added) < 8; idx++) {
                    GSOrder.AppendOrder(v_id, candidates[idx], GSOrder.OF_NONE);
                    added++;
                }
                this.EnsureVehicleRunning(v_id);
                GSLog.Info("Reassigned " + added + " stops to Unassigned Road Vehicle #" + v_id);
            } else if (GSVehicle.GetState(v_id) != GSVehicle.VS_IN_DEPOT) {
                this.selling_vehicles[v_id] <- true;
                GSVehicle.SendVehicleToDepot(v_id);
            } else {
                GSVehicle.SellVehicle(v_id);
            }
        }
    }

    route_groups = {};

    // Organizes vehicles into ONE unified group per city ("Bus: City", "Mail: City") & deletes empty duplicate groups
    function OrganizeVehiclesIntoGroups() {
        local vehicles = GSVehicleList();
        foreach (v_id, _ in vehicles) {
            local v_type = GSVehicle.GetVehicleType(v_id);
            local g_name = this.BuildRouteGroupName(v_id, v_type);
            local target_group = GSGroup.GROUP_INVALID;

            if (this.route_groups.rawin(g_name) && GSGroup.IsValidGroup(this.route_groups[g_name])) {
                target_group = this.route_groups[g_name];
            } else {
                // Check if any existing GSGroup already has this exact name
                foreach (gid, _ in GSGroupList()) {
                    if (GSGroup.GetVehicleType(gid) == v_type && GSGroup.GetName(gid) == g_name) {
                        target_group = gid;
                        this.route_groups[g_name] <- gid;
                        break;
                    }
                }
                if (!GSGroup.IsValidGroup(target_group)) {
                    target_group = GSGroup.CreateGroup(v_type, GSGroup.GROUP_INVALID);
                    if (GSGroup.IsValidGroup(target_group)) {
                        GSGroup.SetName(target_group, g_name);
                        this.route_groups[g_name] <- target_group;
                    }
                }
            }

            if (GSGroup.IsValidGroup(target_group) && GSVehicle.GetGroupID(v_id) != target_group) {
                GSGroup.MoveVehicle(target_group, v_id);
            }
        }

        // Delete empty leftover groups from old per-route naming
        foreach (gid, _ in GSGroupList()) {
            local has_any = false;
            foreach (v_id, _ in vehicles) {
                if (GSVehicle.GetGroupID(v_id) == gid) { has_any = true; break; }
            }
            if (!has_any) GSGroup.DeleteGroup(gid);
        }
    }

    function UnusedOldOrganizeStub() {
        foreach (v_id, _ in GSVehicleList()) {
            if (false) continue;

            local v_type = GSVehicle.GetVehicleType(v_id);
            local shared = GSVehicleList_SharedOrders(v_id);

            // 1. Check if a sibling in the same shared-order set already belongs to a group
            local target_group = GSGroup.GROUP_INVALID;
            foreach (s_id, _ in shared) {
                local g = GSVehicle.GetGroupID(s_id);
                if (g != GSGroup.GROUP_DEFAULT && GSGroup.IsValidGroup(g)) {
                    target_group = g;
                    break;
                }
            }

            // 2. Otherwise build a descriptive route name and create a new GSGroup
            if (!GSGroup.IsValidGroup(target_group)) {
                local g_name = this.BuildRouteGroupName(v_id, v_type);
                if (this.route_groups.rawin(g_name) && GSGroup.IsValidGroup(this.route_groups[g_name])) {
                    target_group = this.route_groups[g_name];
                } else {
                    target_group = GSGroup.CreateGroup(v_type, GSGroup.GROUP_INVALID);
                    if (GSGroup.IsValidGroup(target_group)) {
                        GSGroup.SetName(target_group, g_name);
                        this.route_groups[g_name] <- target_group;
                    }
                }
            }

            // 3. Move all vehicles sharing these orders into the group
            if (GSGroup.IsValidGroup(target_group)) {
                foreach (s_id, _ in shared) {
                    if (GSVehicle.GetGroupID(s_id) == GSGroup.GROUP_DEFAULT) {
                        GSGroup.MoveVehicle(target_group, s_id);
                    }
                }
            }
        }
    }

    function EnsureVehicleRunning(v_id) {
        if (!GSVehicle.IsValidVehicle(v_id)) return;
        local st = GSVehicle.GetState(v_id);
        if (st == GSVehicle.VS_STOPPED || st == GSVehicle.VS_IN_DEPOT) {
            GSVehicle.StartStopVehicle(v_id);
        }
    }

    function BuildRouteGroupName(v_id, v_type) {
        local prefix = "Veh";
        if (v_type == GSVehicle.VT_ROAD) prefix = "Road";
        else if (v_type == GSVehicle.VT_RAIL) prefix = "Train";
        else if (v_type == GSVehicle.VT_AIR) prefix = "Air";
        else if (v_type == GSVehicle.VT_WATER) prefix = "Ship";

        local cargo = this.GetPrimaryCargo(v_id);
        local c_label = GSCargo.IsValidCargo(cargo) ? GSCargo.GetCargoLabel(cargo) : "GEN";

        local st_names = [];
        local count = GSOrder.GetOrderCount(v_id);
        for (local i = 0; i < count; i++) {
            if (GSOrder.IsGotoStationOrder(v_id, i)) {
                local st_id = GSStation.GetStationID(GSOrder.GetOrderDestination(v_id, i));
                if (GSStation.IsValidStation(st_id)) {
                    local s_name = GSStation.GetName(st_id);
                    if (st_names.len() == 0 || st_names[st_names.len() - 1] != s_name) {
                        st_names.append(s_name);
                    }
                }
            }
        }

        local route_str = "Unassigned";
        if (st_names.len() >= 2) {
            route_str = st_names[0] + " - " + st_names[st_names.len() - 1];
        } else if (st_names.len() == 1) {
            route_str = st_names[0];
        }

        local full_name = prefix + " [" + c_label + "]: " + route_str;
        if (v_type == GSVehicle.VT_ROAD && GSOrder.GetOrderCount(v_id) > 0 && GSOrder.IsGotoStationOrder(v_id, 0)) {
            local tid = GSTile.GetClosestTown(GSOrder.GetOrderDestination(v_id, 0));
            if (GSTown.IsValidTown(tid)) {
                local is_pass = GSCargo.HasCargoClass(cargo, GSCargo.CC_PASSENGERS);
                local is_mail = GSCargo.HasCargoClass(cargo, GSCargo.CC_MAIL);
                if (is_pass) full_name = "Bus: " + GSTown.GetName(tid);
                else if (is_mail) full_name = "Mail: " + GSTown.GetName(tid);
            }
        }
        if (full_name.len() > 30) full_name = full_name.slice(0, 30);
        return full_name;
    }

    last_rating_boost_tick = 0;
    advertised_towns = {};
    funded_buildings_cooldown = {};

    // Dispatches fast 2-stop relief buses to overcrowded stops (>120 waiting or <68% rating) & runs Local Authority ads
    function CountCityBuses(town_id) {
        if (!GSTown.IsValidTown(town_id)) return 0;
        local pass_cid = this.GetPassengerCargoID();
        local target_gname = "Bus: " + GSTown.GetName(town_id);
        if (target_gname.len() > 30) target_gname = target_gname.slice(0, 30);

        local cnt = 0;
        foreach (v_id, _ in GSVehicleList()) {
            if (GSVehicle.GetVehicleType(v_id) != GSVehicle.VT_ROAD) continue;
            if (GSVehicle.GetCapacity(v_id, pass_cid) <= 0) continue;

            local gid = GSVehicle.GetGroupID(v_id);
            local in_group = (gid != GSGroup.GROUP_DEFAULT && GSGroup.IsValidGroup(gid) && GSGroup.GetName(gid) == target_gname);
            if (in_group || GSTile.GetClosestTown(GSVehicle.GetLocation(v_id)) == town_id) {
                cnt++;
            }
        }
        return cnt;
    }

    function BoostHotStationsAndRatings(min_cash) {
        if ((GSController.GetTick() - this.last_rating_boost_tick) < 600) return;
        this.last_rating_boost_tick = GSController.GetTick();

        local pass_cargo = this.GetPassengerCargoID();
        if (!GSCargo.IsValidCargo(pass_cargo)) return;

        local cash = GSCompany.GetBankBalance(GSCompany.COMPANY_FIRST);

        foreach (st_id, _ in GSStationList(GSStation.STATION_BUS_STOP)) {
            local waiting = GSStation.GetCargoWaiting(st_id, pass_cargo);
            local rating = GSStation.GetCargoRating(st_id, pass_cargo);
            local st_tile = GSStation.GetLocation(st_id);
            local town_id = GSTile.GetClosestTown(st_tile);

            local now = GSController.GetTick();

            // 1. Build permanent Statue of Company Owner (+10% rating boost forever) when surplus cash is available
            if (GSTown.IsValidTown(town_id) && cash > (min_cash + 150000)) {
                if (GSTown.IsActionAvailable(town_id, GSTown.TOWN_ACTION_BUILD_STATUE)) {
                    if (GSTown.PerformTownAction(town_id, GSTown.TOWN_ACTION_BUILD_STATUE)) {
                        cash = GSCompany.GetBankBalance(GSCompany.COMPANY_FIRST);
                        GSLog.Info("Built Statue of Company Owner in " + GSTown.GetName(town_id) + " (+10% permanent rating boost)!");
                    }
                }
            }

            // 1b. Fund New Buildings every ~6 months (13,500 ticks) when town growth is set to Slow (1) and cash > min_cash + GBP 250k
            local slow_growth = GSGameSettings.IsValid("economy.town_growth_rate") && (GSGameSettings.GetValue("economy.town_growth_rate") == 1);
            local fund_ready = (!this.funded_buildings_cooldown.rawin(town_id) || (now - this.funded_buildings_cooldown[town_id]) >= 13500);
            if (slow_growth && GSTown.IsValidTown(town_id) && fund_ready && cash > (min_cash + 250000)) {
                if (GSTown.IsActionAvailable(town_id, GSTown.TOWN_ACTION_FUND_BUILDINGS)) {
                    if (GSTown.PerformTownAction(town_id, GSTown.TOWN_ACTION_FUND_BUILDINGS)) {
                        this.funded_buildings_cooldown[town_id] <- now;
                        cash = GSCompany.GetBankBalance(GSCompany.COMPANY_FIRST);
                        GSLog.Info("Funded New Buildings in " + GSTown.GetName(town_id) + " to accelerate slow-growth setting!");
                    }
                }
            }

            // 2. Run Large Advertising Campaign at most once per in-game year (27,000 ticks) per city
            local ad_ready = (!this.advertised_towns.rawin(town_id) || (now - this.advertised_towns[town_id]) >= 27000);
            if (GSTown.IsValidTown(town_id) && rating < 72 && ad_ready) {
                if (cash > (min_cash + 60000) && GSTown.IsActionAvailable(town_id, GSTown.TOWN_ACTION_ADVERTISE_LARGE)) {
                    if (GSTown.PerformTownAction(town_id, GSTown.TOWN_ACTION_ADVERTISE_LARGE)) {
                        this.advertised_towns[town_id] <- now;
                        cash = GSCompany.GetBankBalance(GSCompany.COMPANY_FIRST);
                        GSLog.Info("Ran Large Advertising Campaign in " + GSTown.GetName(town_id) + " (1-yr cooldown active).");
                    }
                }
            }

            // If a stop has 120+ passengers piled up (like Trarfinghill West) or <65% rating, spawn a fast 2-stop relief bus
            if ((waiting >= 250) && this.HasVehicleSlot(GSVehicle.VT_ROAD, 1) && this.CountCityBuses(town_id) < (this.GetTownBusStopTiles(town_id).len() + 1)) {
                local best_bus = this.FindBestRoadVehicleForCargo(pass_cargo);
                if (!GSEngine.IsValidEngine(best_bus)) continue;

                // Find a second connected stop at least 6 tiles away in the same city for a fast shuttle
                local partner_tile = -1;
                foreach (other_st, _ in GSStationList(GSStation.STATION_BUS_STOP)) {
                    if (other_st == st_id) continue;
                    local ot = GSStation.GetLocation(other_st);
                    if (GSTile.GetClosestTown(ot) == town_id && GSTile.GetDistanceManhattanToTile(st_tile, ot) >= 6) {
                        if (this.IsRoadNetworkConnected(st_tile, ot)) {
                            partner_tile = ot;
                            break;
                        }
                    }
                }

                if (GSMap.IsValidTile(partner_tile) && this.EnsureOperatingProfitFunds(min_cash, GSEngine.GetPrice(best_bus), true)) {
                    local depot = this.BuildDepotNear(st_tile);
                    if (GSMap.IsValidTile(depot)) {
                        local rb = GSVehicle.BuildVehicle(depot, best_bus);
                        if (GSVehicle.IsValidVehicle(rb)) {
                            GSOrder.AppendOrder(rb, st_tile, GSOrder.OF_NONE);
                            GSOrder.AppendOrder(rb, partner_tile, GSOrder.OF_NONE);
                            this.EnsureVehicleRunning(rb);
                            GSLog.Info("Dispatched express relief bus to clear " + waiting + " waiting passengers at " + GSStation.GetName(st_id) + " (Rating: " + rating + "%)");
                            return;
                        }
                    }
                }
            }
        }
    }

    // Actively dispatches vehicles to depots when reliability drops or service is overdue (when breakdowns are enabled)
    function MaintainFleetReliability(min_cash) {
        local breakdowns_on = !GSGameSettings.IsValid("difficulty.vehicle_breakdowns") || (GSGameSettings.GetValue("difficulty.vehicle_breakdowns") > 0);
        if (!breakdowns_on) return;

        local now = GSController.GetTick();
        foreach (v_id, _ in GSVehicleList()) {
            if (this.selling_vehicles.rawin(v_id) || this.held_vehicles.rawin(v_id)) continue;
            if (GSVehicle.GetState(v_id) != GSVehicle.VS_RUNNING) continue;

            local rel = GSVehicle.GetReliability(v_id);
            if (!this.service_cooldown.rawin(v_id)) {
                this.service_cooldown[v_id] <- now;
            }

            local ticks_since = now - this.service_cooldown[v_id];
            // Shorter 45-day (~3,300 tick) cooldown when reliability is critically low (< 60%), otherwise 150 days (~11,000 ticks)
            local cd_ticks = (rel < 60) ? 3300 : 11000;
            if (ticks_since < cd_ticks) continue;

            if (rel < 68 || ticks_since >= 11000) {
                local v_type = GSVehicle.GetVehicleType(v_id);
                local v_tile = GSVehicle.GetLocation(v_id);
                local depot = this.FindClosestDepot(v_tile, v_type);

                // If reliability dropped below 55% (decayed max reliability), register a newer model upgrade too
                if (rel < 55) {
                    this.TriggerSmartUpgrade(v_id, v_type, GSController.GetSetting("upgrade_mode"));
                }

                // For road vehicles on routes lacking a nearby depot, build one right off their road first
                if (v_type == GSVehicle.VT_ROAD && (!GSMap.IsValidTile(depot) || GSTile.GetDistanceManhattanToTile(v_tile, depot) > 20)) {
                    if (GSCompany.GetBankBalance(GSCompany.COMPANY_FIRST) >= 8000) {
                        local built_depot = this.BuildDepotNear(v_tile);
                        if (GSMap.IsValidTile(built_depot)) depot = built_depot;
                    }
                }

                if (GSMap.IsValidTile(depot)) {
                    if (GSVehicle.SendVehicleToDepotForServicing(v_id)) {
                        this.service_cooldown[v_id] <- now;
                    }
                }
            }
        }
    }

    // Detects whenever you manually place a new bus or truck stop mid-game, prunes 3x3 overlaps, and updates city routes
    function DetectManualStopsAndRefreshRoutes() {
        local mail_cargo = this.GetMailCargoID();
        foreach (t_id, _ in GSTownList()) {
            local b_stops = this.GetTownBusStopTiles(t_id);
            local m_stops = GSCargo.IsValidCargo(mail_cargo) ? this.GetTownMailStopTiles(t_id, mail_cargo) : [];
            local total_now = b_stops.len() + m_stops.len();

            if (!this.known_town_stop_counts.rawin(t_id)) {
                this.known_town_stop_counts[t_id] <- total_now;
                continue;
            }

            if (total_now > this.known_town_stop_counts[t_id]) {
                // A new stop was added (e.g. manually placed by player) -> run 3x3 overlap pruner & refresh routes
                this.PruneOverlappingTownPairsRandomly(t_id);
                if (GSCargo.IsValidCargo(mail_cargo)) {
                    this.PruneOverlappingMailPairsRandomly(t_id, mail_cargo);
                }

                b_stops = this.GetTownBusStopTiles(t_id);
                m_stops = GSCargo.IsValidCargo(mail_cargo) ? this.GetTownMailStopTiles(t_id, mail_cargo) : [];
                this.known_town_stop_counts[t_id] = b_stops.len() + m_stops.len();

                foreach (v_id, _ in GSVehicleList()) {
                    if (GSVehicle.GetVehicleType(v_id) != GSVehicle.VT_ROAD || this.HasTransferOrder(v_id)) continue;
                    if (GSOrder.GetOrderCount(v_id) == 0 || !GSOrder.IsGotoStationOrder(v_id, 0)) continue;
                    if (GSTile.GetClosestTown(GSOrder.GetOrderDestination(v_id, 0)) != t_id) continue;

                    local p_cargo = this.GetPrimaryCargo(v_id);
                    if (GSCargo.HasCargoClass(p_cargo, GSCargo.CC_PASSENGERS) && b_stops.len() >= 2) {
                        this.AssignUniqueRandomTownOrders(v_id, t_id);
                    } else if (p_cargo == mail_cargo && m_stops.len() >= 2) {
                        this.AssignUniqueRandomMailOrders(v_id, t_id, m_stops);
                    }
                }
                GSLog.Info("Updated routes & overlap check for new stop(s) in " + GSTown.GetName(t_id));
            } else {
                this.known_town_stop_counts[t_id] = total_now;
            }
        }
    }

    function ManageFleet(min_cash, cargo_req, target_rat, max_route, upg_mode) {
        this.DetectManualStopsAndRefreshRoutes();
        this.MaintainFleetReliability(min_cash);
        this.BoostHotStationsAndRatings(min_cash);
        this.OrganizeVehiclesIntoGroups();
        local checked_shared = {};
        foreach (v_id, _ in GSVehicleList()) {
            this.CleanInvalidOrders(v_id);
            local v_type = GSVehicle.GetVehicleType(v_id);
            local age_years = GSVehicle.GetAge(v_id) / 365;
            local max_age_years = GSVehicle.GetMaxAge(v_id) / 365;

            // Repair Trains, Ships, or Aircraft left with < 2 explicit orders (ignoring implicit orders)
            if ((v_type == GSVehicle.VT_RAIL || v_type == GSVehicle.VT_WATER || v_type == GSVehicle.VT_AIR) && this.CountExplicitOrders(v_id) < 2) {
                this.ReassignVehicleRoute(v_id);
            }

            if (this.selling_vehicles.rawin(v_id)) {
                if (GSVehicle.GetState(v_id) == GSVehicle.VS_IN_DEPOT) {
                    delete this.selling_vehicles[v_id];
                    GSVehicle.SellVehicle(v_id);
                    this.CleanUnreferencedBuoys();
                } else {
                    GSVehicle.SendVehicleToDepot(v_id);
                }
                continue;
            }

            local is_urban_road = (v_type == GSVehicle.VT_ROAD && (GSCargo.HasCargoClass(this.GetPrimaryCargo(v_id), GSCargo.CC_PASSENGERS) || GSCargo.HasCargoClass(this.GetPrimaryCargo(v_id), GSCargo.CC_MAIL)));
            if (!is_urban_road && age_years >= 3 && GSVehicle.GetProfitLastYear(v_id) < -1500 && GSVehicle.GetProfitThisYear(v_id) < 0 && !this.HasTransferOrder(v_id)) {
                if ((v_type == GSVehicle.VT_RAIL || v_type == GSVehicle.VT_WATER || v_type == GSVehicle.VT_AIR) && this.ReassignVehicleRoute(v_id)) {
                    continue;
                }
                this.selling_vehicles[v_id] <- true;
                if (GSVehicle.GetState(v_id) != GSVehicle.VS_IN_DEPOT) {
                    GSVehicle.SendVehicleToDepot(v_id);
                } else {
                    delete this.selling_vehicles[v_id];
                    GSVehicle.SellVehicle(v_id);
                    continue;
                }
            }

            local cap_info = this.GetVehicleCapInfo(v_type);
            local effective_upg = (cap_info.current >= cap_info.usable_max) ? 1 : upg_mode;
            // Upgrade Road, Rail, and Ship fleets whenever a more cost-efficient model unlocks (keep age/cap gate for Aircraft)
            if (v_type == GSVehicle.VT_ROAD || v_type == GSVehicle.VT_RAIL || v_type == GSVehicle.VT_WATER || age_years >= (max_age_years - 2) || cap_info.current >= cap_info.usable_max) {
                this.TriggerSmartUpgrade(v_id, v_type, effective_upg);
            }

            if (!checked_shared.rawin(v_id)) {
                local shared = GSVehicleList_SharedOrders(v_id);
                foreach (s_id, _ in shared) checked_shared[s_id] <- true;
                local home_tid = GSTile.GetClosestTown(GSVehicle.GetLocation(v_id));
                local is_city_bus = (v_type == GSVehicle.VT_ROAD && GSCargo.HasCargoClass(this.GetPrimaryCargo(v_id), GSCargo.CC_PASSENGERS) && !this.HasTransferOrder(v_id));
                // Never clone intra-city buses via ManageFleet; DoubleDownCityNetwork & BoostHotStations manage city bus counts directly
                if (is_city_bus) continue;
                if (!this.IsAutoBuyEnabled(v_type) || shared.Count() >= max_route || !this.HasVehicleSlot(v_type, 1)) continue;

                local veh_cost = GSEngine.GetPrice(GSVehicle.GetEngineType(v_id));
                if (this.NeedsMoreCapacityWithoutOverSaturating(v_id, cargo_req, target_rat) && this.EnsureOperatingProfitFunds(min_cash, veh_cost, true)) {
                    local depot = this.FindClosestDepot(GSVehicle.GetLocation(v_id), v_type);
                    if (GSMap.IsValidTile(depot)) {
                        local new_veh = GSVehicle.CloneVehicle(depot, v_id, true);
                        if (GSVehicle.IsValidVehicle(new_veh)) GSVehicle.StartStopVehicle(new_veh);
                    }
                }
            }
        }
    }

    function NeedsMoreCapacityWithoutOverSaturating(v_id, cargo_req, target_rat) {
        local cargo = this.GetPrimaryCargo(v_id);
        if (!GSCargo.IsValidCargo(cargo)) return false;
        for (local i = 0; i < GSOrder.GetOrderCount(v_id); i++) {
            if (GSOrder.IsGotoStationOrder(v_id, i)) {
                local st_id = GSStation.GetStationID(GSOrder.GetOrderDestination(v_id, i));
                if (GSStation.IsValidStation(st_id)) {
                    local waiting = GSStation.GetCargoWaiting(st_id, cargo);
                    local rating  = GSStation.GetCargoRating(st_id, cargo);
                    if (rating >= target_rat && waiting < (cargo_req * 2)) return false;
                    if (waiting > cargo_req || rating < (target_rat - 15)) return true;
                }
            }
        }
        return false;
    }

    function HasTransferOrder(v_id) {
        for (local i = 0; i < GSOrder.GetOrderCount(v_id); i++) {
            if ((GSOrder.GetOrderFlags(v_id, i) & GSOrder.OF_TRANSFER) != 0) return true;
        }
        return false;
    }

    function ImproveTownRatingWithTrees(town_id) {
        if (GSTown.GetRating(town_id, GSCompany.COMPANY_FIRST) >= GSTown.TOWN_RATING_MEDIOCRE) return true;
        local center = GSTown.GetLocation(town_id);
        local cx = GSMap.GetTileX(center);
        local cy = GSMap.GetTileY(center);
        local planted = 0;

        for (local r = 2; r <= 12 && planted < 40; r++) {
            for (local dx = -r; dx <= r && planted < 40; dx++) {
                for (local dy = -r; dy <= r && planted < 40; dy++) {
                    local t = GSMap.GetTileIndex(cx + dx, cy + dy);
                    if (GSMap.IsValidTile(t) && GSTile.IsBuildable(t) && !GSTile.HasTreeOnTile(t) && GSTile.PlantTree(t)) {
                        planted++;
                    }
                }
            }
        }
        return GSTown.GetRating(town_id, GSCompany.COMPANY_FIRST) >= GSTown.TOWN_RATING_MEDIOCRE;
    }

    // Queries GSInfrastructure piece counts & monthly costs to calculate exact marginal annual upkeep
    function GetMarginalAnnualInfraCost(v_type, new_pieces) {
        local cid = GSCompany.COMPANY_FIRST;
        if (v_type == GSVehicle.VT_AIR) {
            local cur_aps = GSInfrastructure.GetInfrastructurePieceCount(cid, GSInfrastructure.INFRASTRUCTURE_AIRPORT);
            local cur_annual = GSInfrastructure.GetMonthlyInfrastructureCosts(cid, GSInfrastructure.INFRASTRUCTURE_AIRPORT) * 12;
            if (cur_aps <= 0 || cur_annual <= 0) {
                return 360000; // Baseline annual upkeep for first 2 airports
            }
            // OpenTTD scales airport upkeep quadratically (~pieces^1.5)
            local ratio = (cur_aps + new_pieces).tofloat() / cur_aps.tofloat();
            local projected_annual = cur_annual * ratio * sqrt(ratio);
            return (projected_annual - cur_annual).tointeger();
        } else if (v_type == GSVehicle.VT_ROAD) {
            local cur_road = GSInfrastructure.GetInfrastructurePieceCount(cid, GSInfrastructure.INFRASTRUCTURE_ROAD);
            local cur_st   = GSInfrastructure.GetInfrastructurePieceCount(cid, GSInfrastructure.INFRASTRUCTURE_STATION);
            local road_yr  = GSInfrastructure.GetMonthlyInfrastructureCosts(cid, GSInfrastructure.INFRASTRUCTURE_ROAD) * 12;
            local st_yr    = GSInfrastructure.GetMonthlyInfrastructureCosts(cid, GSInfrastructure.INFRASTRUCTURE_STATION) * 12;

            local add_road = (cur_road > 0) ? ((road_yr.tofloat() / cur_road.tofloat()) * new_pieces * 1.25) : (new_pieces * 15);
            local add_st   = (cur_st > 0)   ? ((st_yr.tofloat() / cur_st.tofloat()) * 4 * 1.25)            : 400;
            return (add_road + add_st).tointeger();
        } else if (v_type == GSVehicle.VT_WATER) {
            local cur_water = GSInfrastructure.GetInfrastructurePieceCount(cid, GSInfrastructure.INFRASTRUCTURE_CANAL);
            local water_yr  = GSInfrastructure.GetMonthlyInfrastructureCosts(cid, GSInfrastructure.INFRASTRUCTURE_CANAL) * 12;
            local add_water = (cur_water > 0) ? ((water_yr.tofloat() / cur_water.tofloat()) * new_pieces * 1.2) : (new_pieces * 45 + 1800);
            return add_water.tointeger();
        }
        return 0;
    }

    // Reads live difficulty.subsidy_multiplier (0=1.5x, 1=2.0x, 2=3.0x, 3=4.0x)
    function GetLiveSubsidyMultiplier() {
        if (GSGameSettings.IsValid("difficulty.subsidy_multiplier")) {
            local val = GSGameSettings.GetValue("difficulty.subsidy_multiplier");
            if (val == 0) return 1.5;
            if (val == 1) return 2.0;
            if (val == 2) return 3.0;
            if (val >= 3) return 4.0;
        }
        return 1.5;
    }

    // Scales terraforming budgets dynamically with live inflation & construction cost difficulty
    function GetTerraformingBudget(is_airport) {
        local unit_cost = GSTile.GetBuildCost(GSTile.BT_TERRAFORM);
        if (unit_cost <= 0) unit_cost = 100;
        // Baseline 1950 Low-cost unit terraform is ~GBP 80-GBP 120; scale budget proportionally
        local budget = is_airport ? (unit_cost * 3800) : (unit_cost * 320);
        local min_cap = is_airport ? 450000 : 35000;
        return (budget < min_cap) ? min_cap : budget;
    }

    function GetLiveInterestRatePercent() {
        if (GSGameSettings.IsValid("difficulty.initial_interest")) {
            return GSGameSettings.GetValue("difficulty.initial_interest").tofloat();
        }
        return 4.0;
    }

    // Computes true net annual profit after GSInfrastructure upkeep, inflation drift, AND live loan interest on borrowed funds
    function AdjustNetProfitForGameSettings(raw_annual_net, v_type, infra_pieces, capex_needed = 0) {
        local infra_on = GSGameSettings.IsValid("economy.infrastructure_maintenance") && (GSGameSettings.GetValue("economy.infrastructure_maintenance") == 1);
        local inflation_on = GSGameSettings.IsValid("economy.inflation") && (GSGameSettings.GetValue("economy.inflation") == 1);

        local annual_infra_drag = infra_on ? this.GetMarginalAnnualInfraCost(v_type, infra_pieces) : 0;
        local true_net = raw_annual_net - annual_infra_drag;

        // Calculate how much new loan borrowing this project requires and subtract its annual interest cost
        local min_cash = GSController.GetSetting("min_cash_reserve") * 1000;
        local cash = GSCompany.GetBankBalance(GSCompany.COMPANY_FIRST);
        local target_cash = min_cash + capex_needed;
        local borrowed_needed = (cash < target_cash && cash > -500000) ? (target_cash - cash) : 0;

        if (borrowed_needed > 0) {
            local rate_pct = this.GetLiveInterestRatePercent();
            local annual_interest_drag = (borrowed_needed * (rate_pct / 100.0)).tointeger();
            true_net -= annual_interest_drag;
        }

        // Under OpenTTD inflation, costs rise ~1% faster per year than ticket revenue -> apply 15% safety margin
        if (inflation_on && true_net > 0) {
            true_net = true_net * 0.85;
        }
        return true_net;
    }

    // Returns the navigable water tile immediately in front of a dock (or the tile itself if already open water)
    function GetDockWaterEntry(dock_tile) {
        if (!GSMap.IsValidTile(dock_tile)) return -1;
        if (GSTile.IsWaterTile(dock_tile) && !GSTile.IsCoastTile(dock_tile)) return dock_tile;
        local x = GSMap.GetTileX(dock_tile);
        local y = GSMap.GetTileY(dock_tile);
        foreach (off in [[1,0], [-1,0], [0,1], [0,-1], [2,0], [-2,0], [0,2], [0,-2]]) {
            local adj = GSMap.GetTileIndex(x + off[0], y + off[1]);
            if (GSMap.IsValidTile(adj) && GSTile.IsWaterTile(adj) && !GSTile.IsCoastTile(adj)) return adj;
        }
        return -1;
    }

    // BFS across open water tiles; returns array of water tiles from start_w to goal_w, or null if unreachable
    function FindWaterPath(start_w, goal_w, max_nodes = 4500) {
        if (!GSMap.IsValidTile(start_w) || !GSMap.IsValidTile(goal_w)) return null;
        if (start_w == goal_w) return [start_w];

        local queue = [start_w];
        local came_from = {};
        came_from[start_w] <- -1;
        local head = 0;
        local offsets = [[1,0], [-1,0], [0,1], [0,-1]];

        while (head < queue.len() && head < max_nodes) {
            local cur = queue[head++];
            if (cur == goal_w || GSTile.GetDistanceManhattanToTile(cur, goal_w) <= 1) {
                local path = [goal_w];
                local step = cur;
                while (step != -1) {
                    path.append(step);
                    step = came_from[step];
                }
                path.reverse();
                return path;
            }

            local cx = GSMap.GetTileX(cur);
            local cy = GSMap.GetTileY(cur);
            foreach (off in offsets) {
                local nxt = GSMap.GetTileIndex(cx + off[0], cy + off[1]);
                if (!GSMap.IsValidTile(nxt) || came_from.rawin(nxt)) continue;

                // Traverse VT_WATER aqueducts directly to their far portal
                if (GSBridge.IsBridgeTile(nxt) && GSBridge.GetBridgeVehicleType(nxt) == GSVehicle.VT_WATER) {
                    local far_end = GSBridge.GetOtherBridgeEnd(nxt);
                    if (GSMap.IsValidTile(far_end) && !came_from.rawin(far_end)) {
                        came_from[nxt] <- cur;
                        came_from[far_end] <- nxt;
                        queue.append(far_end);
                    }
                    continue;
                }

                if (GSTile.IsWaterTile(nxt) && !GSTile.IsCoastTile(nxt)) {
                    came_from[nxt] <- cur;
                    queue.append(nxt);
                }
            }
        }
        return null;
    }

    // Traces a multi-waypoint water corridor and extracts the contiguous non-water barrier tiles (up to 12 tiles)
    function ExtractBarrierLandTiles(waypoints) {
        local land_tiles = [];
        local entered_land = false;
        local visited = {};

        for (local i = 0; i < waypoints.len() - 1; i++) {
            local p1 = waypoints[i];
            local p2 = waypoints[i + 1];
            if (p1 == p2) continue;

            local x1 = GSMap.GetTileX(p1);
            local y1 = GSMap.GetTileY(p1);
            local x2 = GSMap.GetTileX(p2);
            local y2 = GSMap.GetTileY(p2);
            local dx = (x2 > x1) ? 1 : ((x2 < x1) ? -1 : 0);
            local dy = (y2 > y1) ? 1 : ((y2 < y1) ? -1 : 0);
            local cx = x1;
            local cy = y1;
            local guard = 0;

            while ((cx != x2 || cy != y2) && guard < 140) {
                guard++;
                if (cx != x2) cx += dx;
                else if (cy != y2) cy += dy;

                local t = GSMap.GetTileIndex(cx, cy);
                if (!GSMap.IsValidTile(t)) return null;
                if (visited.rawin(t)) continue;
                visited[t] <- true;

                local is_open_water = (GSTile.IsWaterTile(t) && !GSTile.IsCoastTile(t)) ||
                                      (GSBridge.IsBridgeTile(t) && GSBridge.GetBridgeVehicleType(t) == GSVehicle.VT_WATER);

                if (!is_open_water) {
                    if (land_tiles.len() >= 12) return null; // Barrier too wide (>12 tiles)
                    if (!GSTile.IsBuildable(t) && !GSTile.IsCoastTile(t)) return null;
                    land_tiles.append(t);
                    entered_land = true;
                } else if (entered_land) {
                    // Crossed onto open water on the far side; stop collecting barrier tiles
                    return (land_tiles.len() > 0) ? land_tiles : null;
                }
            }
        }
        return null;
    }

    // Tests 4 corridor geometries x 3 engineering modes (Sea-Level Cut, Canal+Locks, Aqueduct) in GSTestMode() and builds the cheapest winner
    function PlanAndBuildWaterway(water_a, water_b, max_payback, base_capex, raw_net, dist) {
        local ax = GSMap.GetTileX(water_a);
        local ay = GSMap.GetTileY(water_a);
        local bx = GSMap.GetTileX(water_b);
        local by = GSMap.GetTileY(water_b);
        local mx = (ax + bx) / 2;
        local my = (ay + by) / 2;

        // 4 distinct corridor variations to find the narrowest, flattest land barrier
        local corridor_variants = [
            [water_a, GSMap.GetTileIndex(bx, ay), water_b],
            [water_a, GSMap.GetTileIndex(ax, by), water_b],
            [water_a, GSMap.GetTileIndex(mx, ay), GSMap.GetTileIndex(mx, by), water_b],
            [water_a, GSMap.GetTileIndex(ax, my), GSMap.GetTileIndex(bx, my), water_b]
        ];

        local candidate_barriers = [];
        foreach (wp in corridor_variants) {
            local barrier = this.ExtractBarrierLandTiles(wp);
            if (barrier != null && barrier.len() > 0) {
                candidate_barriers.append(barrier);
            }
        }
        if (candidate_barriers.len() == 0) return null;

        local base_infra_pieces = (dist / 45) + 4;
        local best_plan = null;
        local best_total_burden = 999999999.0;

        foreach (land_tiles in candidate_barriers) {
            // --- OPTION A: Sea-Level Landscaping Cut (lower land to height 0 -> 0 ongoing canal upkeep!) ---
            {
                local test = GSTestMode();
                local acc = GSAccounting();
                local ok = true;
                foreach (lt in land_tiles) {
                    if (GSTile.GetMaxHeight(lt) > 3) { ok = false; break; }
                    if (!GSTile.LevelTiles(lt, lt) && !GSTile.DemolishTile(lt)) { ok = false; break; }
                    local tries = 0;
                    while (GSTile.GetMaxHeight(lt) > 0 && tries < 6) {
                        tries++;
                        if (!GSTile.LowerTile(lt, GSTile.SLOPE_NWS)) break;
                    }
                    if (!GSTile.IsWaterTile(lt) && !GSMarine.BuildCanal(lt)) { ok = false; break; }
                }
                if (ok) {
                    local init_cost = acc.GetCosts();
                    local tot_capex = base_capex + init_cost;
                    local net_yr = this.AdjustNetProfitForGameSettings(raw_net, GSVehicle.VT_WATER, base_infra_pieces, tot_capex);
                    if (init_cost >= 0 && net_yr > 0 && (tot_capex / net_yr) <= max_payback) {
                        local burden = tot_capex + ((raw_net - net_yr) * max_payback);
                        if (burden < best_total_burden) {
                            best_total_burden = burden;
                            best_plan = { mode = "sea_cut", tiles = land_tiles, init_cost = init_cost, net_yr = net_yr };
                        }
                    }
                }
            }

            // --- OPTION B: Elevated Canal + Locks (minimal terraforming, uses GSMarine.BuildLock on slope transitions) ---
            {
                local test = GSTestMode();
                local acc = GSAccounting();
                local ok = true;
                local canal_pieces = 0;

                for (local i = 0; i < land_tiles.len(); i++) {
                    local lt = land_tiles[i];
                    local slope = GSTile.GetSlope(lt);
                    if (slope == GSTile.SLOPE_FLAT) {
                        if (!GSMarine.BuildCanal(lt)) { ok = false; break; }
                        canal_pieces += 1;
                    } else {
                        if (GSMarine.BuildLock(lt)) {
                            canal_pieces += 3;
                        } else if (GSTile.LevelTiles(lt, lt) && GSMarine.BuildCanal(lt)) {
                            canal_pieces += 1;
                        } else {
                            ok = false;
                            break;
                        }
                    }
                }

                if (ok) {
                    local init_cost = acc.GetCosts();
                    local tot_capex = base_capex + init_cost;
                    local net_yr = this.AdjustNetProfitForGameSettings(raw_net, GSVehicle.VT_WATER, base_infra_pieces + canal_pieces, tot_capex);
                    if (init_cost >= 0 && net_yr > 0 && (tot_capex / net_yr) <= max_payback) {
                        local burden = tot_capex + ((raw_net - net_yr) * max_payback);
                        if (burden < best_total_burden) {
                            best_total_burden = burden;
                            best_plan = { mode = "canal_lock", tiles = land_tiles, init_cost = init_cost, net_yr = net_yr };
                        }
                    }
                }
            }

            // --- OPTION C: Aqueduct Bridge (GSBridge.BuildBridge with VT_WATER across valleys, roads, or rails) ---
            if (land_tiles.len() >= 2) {
                local aq_start = land_tiles[0];
                local aq_end = land_tiles[land_tiles.len() - 1];
                local sx = GSMap.GetTileX(aq_start);
                local sy = GSMap.GetTileY(aq_start);
                local ex = GSMap.GetTileX(aq_end);
                local ey = GSMap.GetTileY(aq_end);

                if (sx == ex || sy == ey) {
                    local test = GSTestMode();
                    local acc = GSAccounting();
                    if (GSBridge.BuildBridge(GSVehicle.VT_WATER, 0, aq_start, aq_end)) {
                        local init_cost = acc.GetCosts();
                        local tot_capex = base_capex + init_cost;
                        local aq_pieces = GSTile.GetDistanceManhattanToTile(aq_start, aq_end) + 1;
                        local net_yr = this.AdjustNetProfitForGameSettings(raw_net, GSVehicle.VT_WATER, base_infra_pieces + aq_pieces, tot_capex);
                        if (init_cost >= 0 && net_yr > 0 && (tot_capex / net_yr) <= max_payback) {
                            local burden = tot_capex + ((raw_net - net_yr) * max_payback);
                            if (burden < best_total_burden) {
                                best_total_burden = burden;
                                best_plan = { mode = "aqueduct", aq_start = aq_start, aq_end = aq_end, tiles = land_tiles, init_cost = init_cost, net_yr = net_yr };
                            }
                        }
                    }
                }
            }
        }

        if (best_plan == null) return null;

        // --- EXECUTE WINNING PLAN IN LIVE MODE ---
        if (best_plan.mode == "sea_cut") {
            foreach (lt in best_plan.tiles) {
                local tries = 0;
                while (GSTile.GetMaxHeight(lt) > 0 && tries < 6) {
                    tries++;
                    if (!GSTile.LowerTile(lt, GSTile.SLOPE_NWS)) break;
                }
                if (!GSTile.IsWaterTile(lt)) GSMarine.BuildCanal(lt);
            }
            GSLog.Info("Cut sea-level waterway (" + best_plan.tiles.len() + " tiles, CAPEX: GBP " + best_plan.init_cost + ") - lowest total cost across corridor variants.");
        } else if (best_plan.mode == "canal_lock") {
            foreach (lt in best_plan.tiles) {
                if (GSTile.GetSlope(lt) == GSTile.SLOPE_FLAT) {
                    GSMarine.BuildCanal(lt);
                } else if (!GSMarine.BuildLock(lt)) {
                    GSTile.LevelTiles(lt, lt);
                    GSMarine.BuildCanal(lt);
                }
            }
            GSLog.Info("Built canal & lock waterway (" + best_plan.tiles.len() + " tiles, CAPEX: GBP " + best_plan.init_cost + ") - lowest total cost across corridor variants.");
        } else if (best_plan.mode == "aqueduct") {
            GSBridge.BuildBridge(GSVehicle.VT_WATER, 0, best_plan.aq_start, best_plan.aq_end);
            GSLog.Info("Built Aqueduct (" + best_plan.tiles.len() + " tiles, CAPEX: GBP " + best_plan.init_cost + ") - lowest total cost across corridor variants.");
        }
        return best_plan;
    }

    // Finds a coast slope tile within radius of center_tile where GSMarine.BuildDock succeeds in GSTestMode()
    function FindCoastDockSpot(center_tile, max_r) {
        local cx = GSMap.GetTileX(center_tile);
        local cy = GSMap.GetTileY(center_tile);

        for (local r = 2; r <= max_r; r++) {
            for (local dx = -r; dx <= r; dx++) {
                for (local dy = -r; dy <= r; dy++) {
                    if (abs(dx) != r && abs(dy) != r) continue;
                    local t = GSMap.GetTileIndex(cx + dx, cy + dy);
                    if (!GSMap.IsValidTile(t) || !GSTile.IsCoastTile(t)) continue;

                    local test = GSTestMode();
                    if (GSMarine.BuildDock(t, GSStation.STATION_NEW)) {
                        return t;
                    }
                }
            }
        }
        return -1;
    }

    // Finds an open sea tile connected to water_tile to build a Ship Depot
    function BuildWaterDepotNear(water_tile) {
        local entry = this.GetDockWaterEntry(water_tile);
        if (!GSMap.IsValidTile(entry)) return -1;

        // Reuse an existing water depot if reachable within 35 tiles
        foreach (d_tile, _ in GSDepotList(GSVehicle.VT_WATER)) {
            if (GSTile.GetDistanceManhattanToTile(entry, d_tile) <= 35 && this.FindWaterPath(entry, d_tile, 1500) != null) {
                return d_tile;
            }
        }

        local cx = GSMap.GetTileX(entry);
        local cy = GSMap.GetTileY(entry);
        local offsets = [[1,0], [0,1], [-1,0], [0,-1]];

        for (local r = 2; r <= 12; r++) {
            for (local dx = -r; dx <= r; dx++) {
                for (local dy = -r; dy <= r; dy++) {
                    local t1 = GSMap.GetTileIndex(cx + dx, cy + dy);
                    if (!GSMap.IsValidTile(t1) || !GSTile.IsWaterTile(t1) || GSTile.IsCoastTile(t1)) continue;

                    foreach (off in offsets) {
                        local t2 = GSMap.GetTileIndex(GSMap.GetTileX(t1) + off[0], GSMap.GetTileY(t1) + off[1]);
                        if (GSMap.IsValidTile(t2) && GSTile.IsWaterTile(t2) && !GSTile.IsCoastTile(t2)) {
                            if (this.FindWaterPath(entry, t1, 600) != null && GSMarine.BuildWaterDepot(t1, t2)) {
                                return t1;
                            }
                        }
                    }
                }
            }
        }
        return -1;
    }

    // Places sparse navigation buoys (every ~45 tiles) strictly along a verified water path, reusing nearby buoys
    function AppendBuoyOrdersAlongWaterPath(v_id, water_path) {
        if (water_path == null || water_path.len() < 45) return 0;
        local buoys_placed = 0;
        local last_buoy = water_path[0];

        for (local idx = 45; idx < water_path.len() - 25; idx += 45) {
            local wp = water_path[idx];
            if (GSTile.GetDistanceManhattanToTile(wp, last_buoy) < 30) continue;

            // Reuse any existing buoy within 18 tiles so the sea never gets cluttered
            local existing_buoy = -1;
            foreach (wp_id, _ in GSWaypointList(GSWaypoint.WAYPOINT_BUOY)) {
                local wt = GSWaypoint.GetLocation(wp_id);
                if (GSTile.GetDistanceManhattanToTile(wp, wt) <= 18) {
                    existing_buoy = wt;
                    break;
                }
            }

            if (GSMap.IsValidTile(existing_buoy)) {
                GSOrder.AppendOrder(v_id, existing_buoy, GSOrder.OF_NONE);
                last_buoy = existing_buoy;
                continue;
            }

            if (GSMarine.BuildBuoy(wp)) {
                GSOrder.AppendOrder(v_id, wp, GSOrder.OF_NONE);
                last_buoy = wp;
                buoys_placed++;
            }
        }
        return buoys_placed;
    }

    // Checks if any ship already connects town_a and town_b
    function AreTownsLinkedByShip(town_a, town_b) {
        foreach (v_id, _ in GSVehicleList()) {
            if (GSVehicle.GetVehicleType(v_id) != GSVehicle.VT_WATER) continue;
            local hits_a = false;
            local hits_b = false;
            for (local i = 0; i < GSOrder.GetOrderCount(v_id); i++) {
                if (GSOrder.IsGotoStationOrder(v_id, i)) {
                    local tid = GSTile.GetClosestTown(GSOrder.GetOrderDestination(v_id, i));
                    if (tid == town_a) hits_a = true;
                    if (tid == town_b) hits_b = true;
                }
            }
            if (hits_a && hits_b) return true;
        }
        return false;
    }

    // Builds profitable Offshore Oil Rig -> Refinery tanker routes OR Coastal Town-to-Town passenger ferry lines
    function BuildProfitableShipRoute(min_cash, max_payback) {
        if (!this.HasVehicleSlot(GSVehicle.VT_WATER, 2)) return;

        // --- PRIORITY 1: Offshore Oil Rig -> Coastal Refinery ---
        local oil_cargo = -1;
        foreach (cid, _ in GSCargoList()) {
            if (GSCargo.GetCargoLabel(cid) == "OIL_") { oil_cargo = cid; break; }
        }

        if (GSCargo.IsValidCargo(oil_cargo)) {
            local best_tanker = this.FindBestShipForCargo(oil_cargo);
            if (GSEngine.IsValidEngine(best_tanker)) {
                foreach (rig_id, _ in GSIndustryList()) {
                    if (!GSIndustry.HasDock(rig_id)) continue;
                    if (GSIndustry.GetLastMonthProduction(rig_id, oil_cargo) < 40) continue;

                    local rig_dock = GSIndustry.GetDockLocation(rig_id);
                    local rig_w = this.GetDockWaterEntry(rig_dock);
                    if (!GSMap.IsValidTile(rig_w)) continue;

                    local rig_st = GSStation.GetStationID(rig_dock);
                    if (GSStation.IsValidStation(rig_st) && GSVehicleList_Station(rig_st).Count() > 0) continue;

                    foreach (ref_id, _ in GSIndustryList()) {
                        if (ref_id == rig_id || !GSIndustry.IsCargoAccepted(ref_id, oil_cargo)) continue;

                        local ref_loc = GSIndustry.GetLocation(ref_id);
                        local dist = GSTile.GetDistanceManhattanToTile(rig_dock, ref_loc);
                        if (dist < 18 || dist > 140) continue;

                        local shore_dock = this.FindCoastDockSpot(ref_loc, 10);
                        local shore_w = this.GetDockWaterEntry(shore_dock);
                        if (!GSMap.IsValidTile(shore_w)) continue;

                        local speed = GSEngine.GetMaxSpeed(best_tanker);
                        local cap = GSEngine.GetCapacity(best_tanker);
                        local est_days = (dist * 32) / (speed > 0 ? speed : 35);
                        if (est_days < 8) est_days = 8;

                        local total_capex = (GSEngine.GetPrice(best_tanker) * 2) + 32000;
                        local raw_net = (((GSCargo.GetCargoIncome(oil_cargo, dist, est_days) * cap * 0.95) * (365.0 / (est_days * 2.5))) - GSEngine.GetRunningCost(best_tanker)) * 2;
                        local annual_net = this.AdjustNetProfitForGameSettings(raw_net, GSVehicle.VT_WATER, (dist / 45) + 4, total_capex);
                        if (annual_net <= 0 || (total_capex / annual_net) > max_payback) continue;

                        local water_path = this.FindWaterPath(rig_w, shore_w, 5000);
                        if (water_path == null) {
                            if (!this.EnsureOperatingProfitFunds(min_cash, total_capex + 60000, true)) return;
                            local w_plan = this.PlanAndBuildWaterway(rig_w, shore_w, max_payback, total_capex, raw_net, dist);
                            if (w_plan != null) {
                                total_capex += w_plan.init_cost;
                                water_path = this.FindWaterPath(rig_w, shore_w, 5000);
                            }
                        }
                        if (water_path == null) continue;
                        if (!this.EnsureOperatingProfitFunds(min_cash, total_capex, true)) return;

                        if (!GSMarine.BuildDock(shore_dock, GSStation.STATION_NEW)) continue;
                        this.MarkStationProtected(shore_dock);

                        local w_depot = this.BuildWaterDepotNear(shore_dock);
                        if (!GSMap.IsValidTile(w_depot)) { GSMarine.RemoveDock(shore_dock); continue; }

                        local s1 = GSVehicle.BuildVehicleWithRefit(w_depot, best_tanker, oil_cargo);
                        if (GSVehicle.IsValidVehicle(s1)) {
                            GSOrder.AppendOrder(s1, rig_dock, GSOrder.OF_FULL_LOAD_ANY);
                            this.AppendBuoyOrdersAlongWaterPath(s1, water_path);
                            GSOrder.AppendOrder(s1, shore_dock, GSOrder.OF_UNLOAD);
                            this.EnsureVehicleRunning(s1);
                            local s2 = GSVehicle.CloneVehicle(w_depot, s1, true);
                            if (GSVehicle.IsValidVehicle(s2)) this.EnsureVehicleRunning(s2);
                            this.SendROIAdvisoryNews("Offshore Tanker Line: " + GSIndustry.GetName(rig_id) + " -> " + GSIndustry.GetName(ref_id), oil_cargo, shore_dock);
                            return;
                        }
                    }
                }
            }
        }

        // --- PRIORITY 2: Coastal City-to-City Passenger Ferry Route ---
        local pass_cargo = this.GetPassengerCargoID();
        if (!GSCargo.IsValidCargo(pass_cargo)) return;
        local best_ferry = this.FindBestShipForCargo(pass_cargo);
        if (!GSEngine.IsValidEngine(best_ferry)) return;

        local towns = GSTownList();
        towns.Valuate(GSTown.GetPopulation);
        towns.Sort(GSList.SORT_BY_VALUE, false);

        foreach (t1, pop1 in towns) {
            if (pop1 < 1200) break;
            local dock1 = this.FindCoastDockSpot(GSTown.GetLocation(t1), 10);
            local w1 = this.GetDockWaterEntry(dock1);
            if (!GSMap.IsValidTile(w1)) continue;

            foreach (t2, pop2 in towns) {
                if (t2 <= t1 || pop2 < 1200) continue;
                if (this.AreTownsLinkedByShip(t1, t2)) continue; // Never duplicate an existing ferry route!

                local dock2 = this.FindCoastDockSpot(GSTown.GetLocation(t2), 10);
                local w2 = this.GetDockWaterEntry(dock2);
                if (!GSMap.IsValidTile(w2)) continue;

                local dist = GSTile.GetDistanceManhattanToTile(dock1, dock2);
                if (dist < 20 || dist > 110) continue;

                local speed = GSEngine.GetMaxSpeed(best_ferry);
                local cap = GSEngine.GetCapacity(best_ferry);
                local est_days = (dist * 32) / (speed > 0 ? speed : 35);
                if (est_days < 8) est_days = 8;

                local total_capex = (GSEngine.GetPrice(best_ferry) * 2) + 45000;
                local raw_net = (((GSCargo.GetCargoIncome(pass_cargo, dist, est_days) * cap * 0.75) * (365.0 / (est_days * 2.4))) - GSEngine.GetRunningCost(best_ferry)) * 2;
                local annual_net = this.AdjustNetProfitForGameSettings(raw_net, GSVehicle.VT_WATER, (dist / 45) + 6, total_capex);
                if (annual_net <= 0 || (total_capex / annual_net) > max_payback) continue;

                local water_path = this.FindWaterPath(w1, w2, 4500);
                if (water_path == null) {
                    if (!this.EnsureOperatingProfitFunds(min_cash, total_capex + 60000, true)) return;
                    local w_plan = this.PlanAndBuildWaterway(w1, w2, max_payback, total_capex, raw_net, dist);
                    if (w_plan != null) {
                        total_capex += w_plan.init_cost;
                        water_path = this.FindWaterPath(w1, w2, 4500);
                    }
                }
                if (water_path == null) continue;
                if (!this.EnsureOperatingProfitFunds(min_cash, total_capex, true)) return;

                if (!GSMarine.BuildDock(dock1, GSStation.STATION_NEW)) continue;
                this.MarkStationProtected(dock1);
                if (!GSMarine.BuildDock(dock2, GSStation.STATION_NEW)) { GSMarine.RemoveDock(dock1); continue; }
                this.MarkStationProtected(dock2);

                local w_depot = this.BuildWaterDepotNear(dock1);
                if (!GSMap.IsValidTile(w_depot)) { GSMarine.RemoveDock(dock1); GSMarine.RemoveDock(dock2); continue; }

                local f1 = GSVehicle.BuildVehicleWithRefit(w_depot, best_ferry, pass_cargo);
                if (GSVehicle.IsValidVehicle(f1)) {
                    GSOrder.AppendOrder(f1, dock1, GSOrder.OF_NONE);
                    this.AppendBuoyOrdersAlongWaterPath(f1, water_path);
                    GSOrder.AppendOrder(f1, dock2, GSOrder.OF_NONE);
                    this.EnsureVehicleRunning(f1);
                    local f2 = GSVehicle.CloneVehicle(w_depot, f1, true);
                    if (GSVehicle.IsValidVehicle(f2)) this.EnsureVehicleRunning(f2);
                    this.SendROIAdvisoryNews("Coastal Ferry Line: " + GSTown.GetName(t1) + " <-> " + GSTown.GetName(t2), pass_cargo, dock1);
                    return;
                }
            }
        }
    }

    function BuildProfitableAirRoute(min_cash, max_payback) {
        if (!this.HasVehicleSlot(GSVehicle.VT_AIR, 2)) {
            this.TryRecycleLowestProfitVehicle(GSVehicle.VT_AIR);
            if (!this.HasVehicleSlot(GSVehicle.VT_AIR, 2)) return;
        }
        local pass_cargo = this.GetPassengerCargoID();
        local airport_type = this.SelectBestAirportType();
        if (airport_type == GSAirport.AT_INVALID) return;

        local is_small = (airport_type == GSAirport.AT_SMALL || airport_type == GSAirport.AT_COMMUTER);
        local best_plane = this.FindBestAircraft(pass_cargo, is_small);
        if (!GSEngine.IsValidEngine(best_plane)) {
            GSLog.Info("Diag: No buildable aircraft available in current year.");
            return;
        }

        local towns = GSTownList();
        towns.Valuate(GSTown.GetPopulation);
        towns.Sort(GSList.SORT_BY_VALUE, false);
        local town_a = -1;
        local town_b = -1;
        local dist = 0;

        foreach (t1, pop1 in towns) {
            if (pop1 < 400 || this.TownHasOurAirport(t1) || (this.town_cooldown.rawin(t1) && (GSController.GetTick() - this.town_cooldown[t1]) < 15000)) continue;
            foreach (t2, pop2 in towns) {
                if (t1 == t2 || pop2 < 400 || this.TownHasOurAirport(t2) || (this.town_cooldown.rawin(t2) && (GSController.GetTick() - this.town_cooldown[t2]) < 15000)) continue;
                local d = GSTile.GetDistanceManhattanToTile(GSTown.GetLocation(t1), GSTown.GetLocation(t2));
                if (d >= 70 && d <= 260) {
                    town_a = t1;
                    town_b = t2;
                    dist = d;
                    break;
                }
            }
            if (town_a != -1) break;
        }
        if (town_a == -1) return;

        local total_capex = (GSAirport.GetPrice(airport_type) * 2) + (GSEngine.GetPrice(best_plane) * 2) + 85000;
        local speed = GSEngine.GetMaxSpeed(best_plane);
        local cap = GSEngine.GetCapacity(best_plane);
        local transit_days = (dist * 20) / (speed > 0 ? speed : 200);
        if (transit_days < 4) transit_days = 4;
        local pop_sum = GSTown.GetPopulation(town_a) + GSTown.GetPopulation(town_b);
        if (pop_sum < 8000) return false;
        local load_factor = (pop_sum >= 20000) ? 0.75 : 0.55;
        local raw_air_net = (((GSCargo.GetCargoIncome(pass_cargo, dist, transit_days) * cap * load_factor) * (365.0 / (transit_days * 2.4))) - GSEngine.GetRunningCost(best_plane)) * 2;
        local annual_net = this.AdjustNetProfitForGameSettings(raw_air_net, GSVehicle.VT_AIR, 2, total_capex);
        if (annual_net <= 0 || (total_capex / annual_net) > max_payback) return;

        local res_w = this.TARGET_AP_WIDTH;
        local res_h = this.TARGET_AP_HEIGHT;
        local rad = GSAirport.GetAirportCoverageRadius(airport_type);
        local plot_a = this.FindBestAirportSiteWithCost(town_a, res_w, res_h, rad);
        local plot_b = this.FindBestAirportSiteWithCost(town_b, res_w, res_h, rad);
        if (plot_a == null || plot_b == null) {
            GSLog.Info("Diag: No terraformable 9x11 airport plot near " + GSTown.GetName(town_a) + " or " + GSTown.GetName(town_b));
            if (plot_a == null) this.town_cooldown[town_a] <- GSController.GetTick();
            if (plot_b == null) this.town_cooldown[town_b] <- GSController.GetTick();
            return;
        }

        local combined_capex = total_capex + plot_a.cost + plot_b.cost;
        if (!this.EnsureOperatingProfitFunds(min_cash, combined_capex, true)) return;
        if (!this.ImproveTownRatingWithTrees(town_a) || !this.ImproveTownRatingWithTrees(town_b)) return;

        if (!this.TerraformAndVerifySite(plot_a, res_w, res_h) || !this.TerraformAndVerifySite(plot_b, res_w, res_h)) return;
        local site_a = plot_a.tile;
        local site_b = plot_b.tile;
        GSLog.Info("Terraformed 9x11 airport plots (" + GSTown.GetName(town_a) + ": GBP " + plot_a.cost + ", " + GSTown.GetName(town_b) + ": GBP " + plot_b.cost + ")");

        if (!GSAirport.BuildAirport(site_a, airport_type, GSStation.STATION_NEW)) return;
        if (!GSAirport.BuildAirport(site_b, airport_type, GSStation.STATION_NEW)) {
            GSAirport.RemoveAirport(site_a);
            return;
        }

        if (airport_type != GSAirport.AT_INTERCON) {
            this.ReserveAirportLand(site_a, res_w, res_h);
            this.ReserveAirportLand(site_b, res_w, res_h);
        }

        local hangar_a = GSAirport.GetHangarOfAirport(site_a);
        local p1 = GSVehicle.BuildVehicle(hangar_a, best_plane);
        if (GSVehicle.IsValidVehicle(p1)) {
            GSOrder.AppendOrder(p1, site_a, GSOrder.OF_NONE);
            GSOrder.AppendOrder(p1, site_b, GSOrder.OF_NONE);
            GSVehicle.StartStopVehicle(p1);
            local p2 = GSVehicle.CloneVehicle(hangar_a, p1, true);
            if (GSVehicle.IsValidVehicle(p2)) GSVehicle.StartStopVehicle(p2);
            this.SendROIAdvisoryNews("Profitable Air Route: " + GSTown.GetName(town_a) + " <-> " + GSTown.GetName(town_b), pass_cargo, site_a);
            if (this.HasVehicleSlot(GSVehicle.VT_ROAD, 2)) {
                this.BuildAirportFeederLoop(town_a, site_a, res_w, res_h, pass_cargo);
                this.BuildAirportFeederLoop(town_b, site_b, res_w, res_h, pass_cargo);
            }
        }
    }

    function ReserveAirportLand(top_left, w, h) {
        local x0 = GSMap.GetTileX(top_left);
        local y0 = GSMap.GetTileY(top_left);
        GSRoad.SetCurrentRoadType(GSRoad.ROADTYPE_ROAD);
        local marked = false;

        for (local dx = 0; dx < w; dx++) {
            for (local dy = 0; dy < h; dy++) {
                local t = GSMap.GetTileIndex(x0 + dx, y0 + dy);
                if (GSMap.IsValidTile(t) && !GSTile.IsStationTile(t) && GSTile.IsBuildable(t)) {
                    // Place a single-tile road stub so town buildings cannot encroach on the 9x11 plot
                    GSRoad.BuildRoad(t, t);
                    if (!marked) {
                        GSSign.BuildSign(t, "9x11 Airport Reserve");
                        marked = true;
                    }
                }
            }
        }
    }

    function BuildAirportFeederLoop(town_id, airport_tile, w, h, pass_cargo) {
        if (!this.HasVehicleSlot(GSVehicle.VT_ROAD, 1)) return;
        local airport_st_id = GSStation.GetStationID(airport_tile);
        local best_bus = this.FindBestRoadVehicleForCargo(pass_cargo);
        if (!GSStation.IsValidStation(airport_st_id) || !GSEngine.IsValidEngine(best_bus)) return;

        GSRoad.SetCurrentRoadType(GSRoad.ROADTYPE_ROAD);
        local town_stop = this.FindCompetitiveOrCentralRoadSpot(town_id, -1);
        local ap_stop = this.FindAdjacentFlatPerimeterTile(airport_tile, w, h);
        if (!GSMap.IsValidTile(town_stop) || !GSMap.IsValidTile(ap_stop)) return;
        local ap_front = this.FindFlatNeighborExcluding(ap_stop, airport_tile, w, h);
        local town_front = this.GetAdjacentRoadTile(town_stop);
        if (!GSMap.IsValidTile(ap_front) || !GSMap.IsValidTile(town_front)) return;

        if (!GSRoad.BuildRoadStation(ap_stop, ap_front, GSRoad.ROADVEHTYPE_BUS, airport_st_id)) return;
        if (!GSRoad.BuildDriveThroughRoadStation(town_stop, town_front, GSRoad.ROADVEHTYPE_BUS, GSStation.STATION_NEW)) return;
        this.MarkStationProtected(town_stop);

        if (!this.BuildSimpleRoad(town_stop, ap_front)) return;

        local depot_tile = this.BuildDepotNear(ap_front);
        if (!GSMap.IsValidTile(depot_tile)) return;
        local shuttle = GSVehicle.BuildVehicle(depot_tile, best_bus);
        if (GSVehicle.IsValidVehicle(shuttle)) {
            GSOrder.AppendOrder(shuttle, town_stop, GSOrder.OF_NONE);
            GSOrder.AppendOrder(shuttle, ap_stop, GSOrder.OF_TRANSFER | GSOrder.OF_UNLOAD);
            GSVehicle.StartStopVehicle(shuttle);
        }
    }

    function FindAdjacentFlatPerimeterTile(top_left, w, h) {
        local x0 = GSMap.GetTileX(top_left);
        local y0 = GSMap.GetTileY(top_left);
        for (local dx = -1; dx <= w; dx++) {
            for (local dy = -1; dy <= h; dy++) {
                if ((dx >= 0 && dx < w && dy >= 0 && dy < h) || ((dx == -1 || dx == w) && (dy == -1 || dy == h))) continue;
                local t = GSMap.GetTileIndex(x0 + dx, y0 + dy);
                if (GSMap.IsValidTile(t) && GSTile.IsBuildable(t) && this.EnsureTileFlat(t)) return t;
            }
        }
        return -1;
    }

    function FindFlatNeighborExcluding(tile, ap_tl, w, h) {
        local offsets = [[1,0], [-1,0], [0,1], [0,-1]];
        local x = GSMap.GetTileX(tile);
        local y = GSMap.GetTileY(tile);
        local ax0 = GSMap.GetTileX(ap_tl);
        local ay0 = GSMap.GetTileY(ap_tl);
        foreach (off in offsets) {
            local nx = x + off[0];
            local ny = y + off[1];
            if (nx >= ax0 && nx < (ax0 + w) && ny >= ay0 && ny < (ay0 + h)) continue;
            local adj = GSMap.GetTileIndex(nx, ny);
            if (GSMap.IsValidTile(adj) && (GSTile.IsBuildable(adj) || GSRoad.IsRoadTile(adj)) && this.EnsureTileFlat(adj)) return adj;
        }
        return -1;
    }

    // Walks existing connected road tiles to verify true path connectivity between distant tiles
    function IsRoadNetworkConnected(start_tile, goal_tile) {
        if (GSRoad.IsRoadDepotTile(start_tile)) start_tile = GSRoad.GetRoadDepotFrontTile(start_tile);
        if (GSRoad.IsRoadDepotTile(goal_tile)) goal_tile = GSRoad.GetRoadDepotFrontTile(goal_tile);
        if (start_tile == goal_tile) return true;
        if (!GSRoad.IsRoadTile(start_tile) || !GSRoad.IsRoadTile(goal_tile)) return false;

        local queue = [start_tile];
        local visited = {};
        visited[start_tile] <- true;
        local head = 0;
        local offsets = [[1,0], [-1,0], [0,1], [0,-1]];

        while (head < queue.len() && head < 2500) {
            local cur = queue[head++];
            if (cur == goal_tile) return true;

            local cx = GSMap.GetTileX(cur);
            local cy = GSMap.GetTileY(cur);
            foreach (off in offsets) {
                local adj = GSMap.GetTileIndex(cx + off[0], cy + off[1]);
                if (!GSMap.IsValidTile(adj) || visited.rawin(adj)) continue;
                if (GSRoad.AreRoadTilesConnected(cur, adj)) {
                    visited[adj] <- true;
                    queue.append(adj);
                }
            }
        }
        return false;
    }

    // Simulates a multi-waypoint straight-segment polyline in GSTestMode() and returns { waypoints, tiles, cost } or null
    function EvaluatePolylineRoadVariant(waypoints, dry_run = true) {
        if (waypoints == null || waypoints.len() < 2) return null;

        if (dry_run) {
            local test = GSTestMode();
            local acc = GSAccounting();
            local total_tiles = 0;

            for (local i = 0; i < waypoints.len() - 1; i++) {
                local p1 = waypoints[i];
                local p2 = waypoints[i + 1];
                if (p1 == p2) continue;
                total_tiles += GSTile.GetDistanceManhattanToTile(p1, p2);
                if (!this.BuildStraightRoadWithBridgesTunnels(p1, p2)) return null;
            }
            local c = acc.GetCosts();
            if (c < 0) return null;
            return { mode = "poly", waypoints = waypoints, tiles = total_tiles, cost = c };
        }

        // Live execution
        for (local i = 0; i < waypoints.len() - 1; i++) {
            local p1 = waypoints[i];
            local p2 = waypoints[i + 1];
            if (p1 == p2) continue;
            if (!this.BuildStraightRoadWithBridgesTunnels(p1, p2)) return null;
        }
        return this.IsRoadNetworkConnected(waypoints[0], waypoints[waypoints.len() - 1]) ? { ok = true } : null;
    }

    // Runs BFS dry-land pathfinding; in dry_run mode returns { path, tiles, cost } without placing live tiles
    function EvaluateBFSRoadVariant(start_tile, goal_tile, extra_detour, dry_run = true) {
        local max_dist = GSTile.GetDistanceManhattanToTile(start_tile, goal_tile);
        if (max_dist > 110) return null;

        local queue = [start_tile];
        local came_from = {};
        came_from[start_tile] <- -1;
        local head = 0;
        local offsets = [[1,0], [-1,0], [0,1], [0,-1]];

        while (head < queue.len() && head < 3800) {
            local cur = queue[head++];
            if (cur == goal_tile || this.IsRoadNetworkConnected(cur, goal_tile)) {
                // Reconstruct tile chain
                local chain = [];
                local step = cur;
                while (step != -1) {
                    chain.append(step);
                    step = came_from[step];
                }
                chain.reverse();

                // Dry-run cost & buildability verification
                local test_cost = 0;
                {
                    local test = GSTestMode();
                    local acc = GSAccounting();
                    for (local i = 0; i < chain.len() - 1; i++) {
                        if (!GSRoad.AreRoadTilesConnected(chain[i], chain[i + 1])) {
                            if (!GSRoad.BuildRoad(chain[i], chain[i + 1])) return null;
                        }
                    }
                    test_cost = acc.GetCosts();
                }
                if (test_cost < 0) return null;

                if (dry_run) {
                    return { mode = "bfs", chain = chain, tiles = chain.len(), cost = test_cost };
                }

                // Live build
                for (local i = 0; i < chain.len() - 1; i++) {
                    if (!GSRoad.AreRoadTilesConnected(chain[i], chain[i + 1])) {
                        GSRoad.BuildRoad(chain[i], chain[i + 1]);
                    }
                }
                return this.IsRoadNetworkConnected(start_tile, goal_tile) ? { ok = true } : null;
            }

            local cx = GSMap.GetTileX(cur);
            local cy = GSMap.GetTileY(cur);
            foreach (off in offsets) {
                local nxt = GSMap.GetTileIndex(cx + off[0], cy + off[1]);
                if (!GSMap.IsValidTile(nxt) || came_from.rawin(nxt)) continue;
                if (GSTile.GetDistanceManhattanToTile(nxt, goal_tile) > (max_dist + extra_detour)) continue;

                if (GSRoad.IsRoadTile(nxt) || (GSTile.IsBuildable(nxt) && !GSTile.IsWaterTile(nxt))) {
                    came_from[nxt] <- cur;
                    queue.append(nxt);
                }
            }
        }
        return null;
    }

    // Tests multiple geometric & BFS route variations in GSTestMode(), picks the shortest/cheapest valid path, and builds it
    function BuildSimpleRoad(tile_a, tile_b) {
        if (this.IsRoadNetworkConnected(tile_a, tile_b)) return true;

        local ax = GSMap.GetTileX(tile_a);
        local ay = GSMap.GetTileY(tile_a);
        local bx = GSMap.GetTileX(tile_b);
        local by = GSMap.GetTileY(tile_b);
        local mx = (ax + bx) / 2;
        local my = (ay + by) / 2;

        local candidates = [];

        // 1. Dry-land BFS variants (tight +8 detour vs wider +24 detour)
        local bfs_tight = this.EvaluateBFSRoadVariant(tile_a, tile_b, 8, true);
        if (bfs_tight != null) candidates.append(bfs_tight);

        local bfs_wide = this.EvaluateBFSRoadVariant(tile_a, tile_b, 24, true);
        if (bfs_wide != null) candidates.append(bfs_wide);

        // 2. Two L-bend variations (X-first and Y-first)
        local c1 = GSMap.GetTileIndex(bx, ay);
        local c2 = GSMap.GetTileIndex(ax, by);
        local l1 = this.EvaluatePolylineRoadVariant([tile_a, c1, tile_b], true);
        if (l1 != null) candidates.append(l1);

        local l2 = this.EvaluatePolylineRoadVariant([tile_a, c2, tile_b], true);
        if (l2 != null) candidates.append(l2);

        // 3. Two Midpoint Z-bend variations (splits distance halfway along X or Y to skirt bays/hills)
        local zx1 = GSMap.GetTileIndex(mx, ay);
        local zx2 = GSMap.GetTileIndex(mx, by);
        local z1 = this.EvaluatePolylineRoadVariant([tile_a, zx1, zx2, tile_b], true);
        if (z1 != null) candidates.append(z1);

        local zy1 = GSMap.GetTileIndex(ax, my);
        local zy2 = GSMap.GetTileIndex(bx, my);
        local z2 = this.EvaluatePolylineRoadVariant([tile_a, zy1, zy2, tile_b], true);
        if (z2 != null) candidates.append(z2);

        if (candidates.len() == 0) return false;

        // Rank all valid dry-run candidates by combined tile distance + CAPEX cost
        local best_cand = null;
        local best_score = 999999999;
        foreach (cand in candidates) {
            local score = (cand.tiles * 350) + cand.cost;
            if (score < best_score) {
                best_score = score;
                best_cand = cand;
            }
        }

        if (best_cand == null) return false;

        // Execute the winning shortest/cheapest path in live mode
        if (best_cand.mode == "bfs") {
            for (local i = 0; i < best_cand.chain.len() - 1; i++) {
                if (!GSRoad.AreRoadTilesConnected(best_cand.chain[i], best_cand.chain[i + 1])) {
                    GSRoad.BuildRoad(best_cand.chain[i], best_cand.chain[i + 1]);
                }
            }
            return this.IsRoadNetworkConnected(tile_a, tile_b);
        } else {
            return (this.EvaluatePolylineRoadVariant(best_cand.waypoints, false) != null);
        }
    }

    // Compares exact GSTestMode() costs for Terraforming vs Tunnel vs Bridge and executes the cheapest option
    function SolveCheapestRoadCrossing(cur, dx, dy, x2, y2) {
        local cx = GSMap.GetTileX(cur);
        local cy = GSMap.GetTileY(cur);
        local best_choice = null;
        local best_cost = 999999999;

        // Option 1: Simulate Tunnel cost
        {
            local test = GSTestMode();
            local acc = GSAccounting();
            if (GSTunnel.BuildTunnel(GSVehicle.VT_ROAD, cur)) {
                local other_end = GSTunnel.GetOtherTunnelEnd(cur);
                if (GSMap.IsValidTile(other_end)) {
                    local ox = GSMap.GetTileX(other_end);
                    local oy = GSMap.GetTileY(other_end);
                    if ((dx == 0 || (dx > 0 && ox <= x2) || (dx < 0 && ox >= x2)) &&
                        (dy == 0 || (dy > 0 && oy <= y2) || (dy < 0 && oy >= y2))) {
                        local c = acc.GetCosts();
                        if (c >= 0 && c < best_cost) {
                            best_cost = c;
                            best_choice = { mode = "tunnel", end_tile = other_end, b_type = -1, cost = c };
                        }
                    }
                }
            }
        }

        // Option 2 & 3: Compare Bridge vs Terraforming across spans 2..15
        for (local span = 2; span <= 6; span++) {
            local tx = cx + (dx * span);
            local ty = cy + (dy * span);
            if ((dx > 0 && tx > x2) || (dx < 0 && tx < x2) || (dy > 0 && ty > y2) || (dy < 0 && ty < y2)) break;
            local target = GSMap.GetTileIndex(tx, ty);
            if (!GSMap.IsValidTile(target)) break;

            // 2a. Simulate Bridge cost
            local bridges = GSBridgeList_Length(span + 1);
            if (bridges.Count() > 0) {
                local b_type = bridges.Begin();
                local test = GSTestMode();
                local acc = GSAccounting();
                if (GSBridge.BuildBridge(GSVehicle.VT_ROAD, b_type, cur, target)) {
                    local c = acc.GetCosts();
                    if (c >= 0 && c < best_cost) {
                        best_cost = c;
                        best_choice = { mode = "bridge", end_tile = target, b_type = b_type, cost = c };
                    }
                }
            }

            // 2b. Simulate Terraforming (leveling cur..target to flat grade + laying road) for short/medium bumps (span <= 6)
            if (span <= 6) {
                local test = GSTestMode();
                local acc = GSAccounting();
                if (GSTile.LevelTiles(cur, target)) {
                    local ok = true;
                    for (local s = 0; s < span; s++) {
                        local t1 = GSMap.GetTileIndex(cx + (dx * s), cy + (dy * s));
                        local t2 = GSMap.GetTileIndex(cx + (dx * (s + 1)), cy + (dy * (s + 1)));
                        if (!GSRoad.BuildRoad(t1, t2)) { ok = false; break; }
                    }
                    if (ok) {
                        local c = acc.GetCosts();
                        if (c >= 0 && c < best_cost) {
                            best_cost = c;
                            best_choice = { mode = "terraform", end_tile = target, b_type = -1, cost = c };
                        }
                    }
                }
            }
        }

        if (best_choice == null) return -1;

        // Execute the winning lowest-cost engineering option
        if (best_choice.mode == "tunnel") {
            if (GSTunnel.BuildTunnel(GSVehicle.VT_ROAD, cur)) {
                GSLog.Info("Road obstacle solved via Tunnel (GBP " + best_choice.cost + ")");
                return best_choice.end_tile;
            }
        } else if (best_choice.mode == "bridge") {
            if (GSBridge.BuildBridge(GSVehicle.VT_ROAD, best_choice.b_type, cur, best_choice.end_tile)) {
                GSLog.Info("Road obstacle solved via Bridge (GBP " + best_choice.cost + ")");
                return best_choice.end_tile;
            }
        } else if (best_choice.mode == "terraform") {
            if (GSTile.LevelTiles(cur, best_choice.end_tile)) {
                local ex = GSMap.GetTileX(best_choice.end_tile);
                local ey = GSMap.GetTileY(best_choice.end_tile);
                local sx = cx;
                local sy = cy;
                while (sx != ex || sy != ey) {
                    local t1 = GSMap.GetTileIndex(sx, sy);
                    local t2 = GSMap.GetTileIndex(sx + dx, sy + dy);
                    if (!GSRoad.BuildRoad(t1, t2)) return -1;
                    sx += dx;
                    sy += dy;
                }
                GSLog.Info("Road obstacle solved via Terraforming (GBP " + best_choice.cost + ")");
                return best_choice.end_tile;
            }
        }
        return -1;
    }

    function BuildStraightRoadWithBridgesTunnels(start_tile, end_tile) {
        local x1 = GSMap.GetTileX(start_tile);
        local y1 = GSMap.GetTileY(start_tile);
        local x2 = GSMap.GetTileX(end_tile);
        local y2 = GSMap.GetTileY(end_tile);
        if (x1 == x2 && y1 == y2) return true;
        local dx = (x2 > x1) ? 1 : ((x2 < x1) ? -1 : 0);
        local dy = (y2 > y1) ? 1 : ((y2 < y1) ? -1 : 0);
        local cx = x1;
        local cy = y1;

        while (cx != x2 || cy != y2) {
            local cur = GSMap.GetTileIndex(cx, cy);
            local nxt = GSMap.GetTileIndex(cx + dx, cy + dy);
            if (GSRoad.BuildRoad(cur, nxt)) {
                cx += dx;
                cy += dy;
                continue;
            }

            local resolved_tile = this.SolveCheapestRoadCrossing(cur, dx, dy, x2, y2);
            if (GSMap.IsValidTile(resolved_tile)) {
                cx = GSMap.GetTileX(resolved_tile);
                cy = GSMap.GetTileY(resolved_tile);
                continue;
            }
            return false;
        }
        return true;
    }

    function SelectBestAirportType() {
        local yr = GSDate.GetYear(GSDate.GetCurrentDate());
        // Before 1980, prefer Commuter/Large/Small airports to keep GSInfrastructure upkeep low while reserving 9x11 land
        local candidates = (yr < 1980)
            ? [GSAirport.AT_COMMUTER, GSAirport.AT_LARGE, GSAirport.AT_SMALL, GSAirport.AT_METROPOLITAN, GSAirport.AT_INTERNATIONAL, GSAirport.AT_INTERCON]
            : [GSAirport.AT_INTERCON, GSAirport.AT_INTERNATIONAL, GSAirport.AT_METROPOLITAN, GSAirport.AT_LARGE, GSAirport.AT_COMMUTER, GSAirport.AT_SMALL];

        foreach (at in candidates) {
            if (GSAirport.IsValidAirportType(at)) return at;
        }
        return GSAirport.AT_INVALID;
    }

    function FindBestAircraft(pass_cargo, is_small_airport) {
        local best_e = -1;
        local best_score = -1;
        foreach (e_id, _ in GSEngineList(GSVehicle.VT_AIR)) {
            if (!GSEngine.IsBuildable(e_id) || GSEngine.GetPlaneType(e_id) == GSAirport.PT_HELICOPTER) continue;
            if (is_small_airport && GSEngine.GetPlaneType(e_id) == GSAirport.PT_BIG_PLANE) continue;
            if (GSEngine.GetCargoType(e_id) != pass_cargo && !GSEngine.CanRefitCargo(e_id, pass_cargo)) continue;
            local cap = GSEngine.GetCapacity(e_id);
            local spd = GSEngine.GetMaxSpeed(e_id);
            local run_cost = GSEngine.GetRunningCost(e_id);
            // Penalize extreme supersonic fuel burn so standard profitable airliners beat Concorde on short/medium routes
            local score = (cap * spd) - (run_cost / 12);
            if (score > best_score) { best_score = score; best_e = e_id; }
        }
        return best_e;
    }

    function TownHasOurAirport(town_id) {
        local t_tile = GSTown.GetLocation(town_id);
        foreach (st_id, _ in GSStationList(GSStation.STATION_AIRPORT)) {
            if (GSTile.GetDistanceManhattanToTile(t_tile, GSStation.GetLocation(st_id)) < 25) return true;
        }
        return false;
    }

    // Evaluates exact terraforming cost via GSTestMode() + passenger catchment around a town
    function EvaluateAirportPlot(top_left, w, h, rad) {
        local x0 = GSMap.GetTileX(top_left);
        local y0 = GSMap.GetTileY(top_left);
        local end_tile = GSMap.GetTileIndex(x0 + w - 1, y0 + h - 1);
        if (!GSMap.IsValidTile(end_tile)) return null;

        // Ensure no water, stations, town roads, or company buildings block the 9x11 footprint
        for (local dx = 0; dx < w; dx++) {
            for (local dy = 0; dy < h; dy++) {
                local t = GSMap.GetTileIndex(x0 + dx, y0 + dy);
                if (!GSMap.IsValidTile(t) || GSTile.IsWaterTile(t) || !GSTile.IsBuildable(t)) return null;
            }
        }

        local pass_cargo = this.GetPassengerCargoID();
        local acc = GSCargo.IsValidCargo(pass_cargo) ? GSTile.GetCargoAcceptance(top_left, pass_cargo, w, h, rad) : 8;
        local prod = GSCargo.IsValidCargo(pass_cargo) ? GSTile.GetCargoProduction(top_left, pass_cargo, w, h, rad) : 8;
        if (acc < 4 && prod < 4) return null;

        // Already flat -> GBP 0 terraforming cost
        if (this.IsRectangleFlat(top_left, w, h)) {
            return { tile = top_left, cost = 0, catch_score = acc + prod };
        }

        // Simulate leveling in GSTestMode() to measure exact terraforming cost
        local terraform_cost = -1;
        {
            local test = GSTestMode();
            local acc_tracker = GSAccounting();
            if (GSTile.LevelTiles(top_left, end_tile)) {
                terraform_cost = acc_tracker.GetCosts();
            }
        }

        if (terraform_cost < 0 || terraform_cost > this.GetTerraformingBudget(true)) return null;
        return { tile = top_left, cost = terraform_cost, catch_score = acc + prod };
    }

    // Scans all 9x11 plots around town, compares terraforming costs, and returns { tile, cost }
    function FindBestAirportSiteWithCost(town_id, w, h, rad) {
        local center = GSTown.GetLocation(town_id);
        local cx = GSMap.GetTileX(center);
        local cy = GSMap.GetTileY(center);
        local max_r = rad + 12;

        local best_plot = null;
        local best_rank = 999999999;

        for (local r = 2; r <= max_r; r++) {
            for (local dx = -r; dx <= r; dx++) {
                for (local dy = -r; dy <= r; dy++) {
                    // Only evaluate perimeter ring at radius r to avoid duplicate tile checks
                    if (abs(dx) != r && abs(dy) != r) continue;
                    local t = GSMap.GetTileIndex(cx + dx, cy + dy);
                    if (!GSMap.IsValidTile(t)) continue;

                    local res = this.EvaluateAirportPlot(t, w, h, rad);
                    if (res != null) {
                        // Rank favors lowest terraforming cost while rewarding strong passenger catchment
                        local rank = res.cost - (res.catch_score * 400);
                        if (rank < best_rank) {
                            best_rank = rank;
                            best_plot = res;
                        }
                    }
                }
            }
            // If we already found a GBP 0 flat plot right inside town catchment, stop scanning further out
            if (best_plot != null && best_plot.cost == 0 && r >= (rad + 4)) break;
        }

        if (best_plot != null) return best_plot;

        // Fallback: reclaim shallow coastal/sea land right next to town
        for (local r = 2; r <= max_r; r++) {
            for (local dx = -r; dx <= r; dx++) {
                for (local dy = -r; dy <= r; dy++) {
                    if (abs(dx) != r && abs(dy) != r) continue;
                    local t = GSMap.GetTileIndex(cx + dx, cy + dy);
                    if (GSMap.IsValidTile(t) && this.TryReclaimCoastalSite(t, w, h)) {
                        GSLog.Info("Reclaimed coastal land for 9x11 airport near " + GSTown.GetName(town_id) + "!");
                        return { tile = t, cost = 60000 };
                    }
                }
            }
        }
        return null;
    }

    function TerraformAndVerifySite(plot, w, h) {
        if (plot == null || !GSMap.IsValidTile(plot.tile)) return false;
        if (this.IsRectangleFlat(plot.tile, w, h)) return true;

        local x0 = GSMap.GetTileX(plot.tile);
        local y0 = GSMap.GetTileY(plot.tile);
        local end_tile = GSMap.GetTileIndex(x0 + w - 1, y0 + h - 1);
        GSTile.LevelTiles(plot.tile, end_tile);
        return GSTile.IsBuildableRectangle(plot.tile, w, h) && this.IsRectangleFlat(plot.tile, w, h);
    }

    // Raises shallow sea/coast tiles to height 1 to reclaim a flat 9x11 airport peninsula
    function TryReclaimCoastalSite(top_left, w, h) {
        local x0 = GSMap.GetTileX(top_left);
        local y0 = GSMap.GetTileY(top_left);
        local water_tiles = 0;

        // Verify rectangle has at least some water to reclaim and no existing buildings/stations/bridges
        for (local dx = 0; dx < w; dx++) {
            for (local dy = 0; dy < h; dy++) {
                local t = GSMap.GetTileIndex(x0 + dx, y0 + dy);
                if (!GSMap.IsValidTile(t)) return false;
                if (GSTile.IsWaterTile(t)) {
                    water_tiles++;
                } else if (!GSTile.IsBuildable(t)) {
                    return false; // Don't bulldoze town skyscrapers/roads
                }
                if (GSTile.GetMaxHeight(t) > 2) return false;
            }
        }
        if (water_tiles == 0 || water_tiles > (w * h - 4)) return false; // Must anchor to at least 4 coastal land tiles

        // Raise water tiles up to height 1, then level the 9x11 footprint
        for (local pass = 0; pass < 2; pass++) {
            for (local dx = 0; dx <= w; dx++) {
                for (local dy = 0; dy <= h; dy++) {
                    local t = GSMap.GetTileIndex(x0 + dx, y0 + dy);
                    if (GSMap.IsValidTile(t) && GSTile.GetMaxHeight(t) == 0) {
                        GSTile.RaiseTile(t, GSTile.SLOPE_NWS);
                    }
                }
            }
        }

        local end_tile = GSMap.GetTileIndex(x0 + w - 1, y0 + h - 1);
        GSTile.LevelTiles(top_left, end_tile);
        return GSTile.IsBuildableRectangle(top_left, w, h) && this.IsRectangleFlat(top_left, w, h);
    }

    function IsRectangleFlat(top_left, w, h) {
        local x0 = GSMap.GetTileX(top_left);
        local y0 = GSMap.GetTileY(top_left);
        for (local dx = 0; dx < w; dx++) {
            for (local dy = 0; dy < h; dy++) {
                local t = GSMap.GetTileIndex(x0 + dx, y0 + dy);
                if (!GSMap.IsValidTile(t) || GSTile.GetSlope(t) != GSTile.SLOPE_FLAT) return false;
            }
        }
        return true;
    }

    function BuildProfitableCargoRoute(min_cash, max_payback) {
        if (!this.HasVehicleSlot(GSVehicle.VT_ROAD, 2)) {
            this.TryRecycleLowestProfitVehicle(GSVehicle.VT_ROAD);
            if (!this.HasVehicleSlot(GSVehicle.VT_ROAD, 2)) return;
        }
        local industries = GSIndustryList();
        local src_ind = -1;
        local dst_ind = -1;
        local target_cargo = -1;
        local dist = 0;

        foreach (ind_a, _ in industries) {
            if (this.IndustryHasOurTruckStop(ind_a)) continue;
            foreach (c_id, _ in GSCargoList_IndustryProducing(ind_a)) {
                if (GSCargo.HasCargoClass(c_id, GSCargo.CC_PASSENGERS) || GSCargo.HasCargoClass(c_id, GSCargo.CC_MAIL) || GSIndustry.GetLastMonthProduction(ind_a, c_id) < 30) continue;
                foreach (ind_b, _ in industries) {
                    if (ind_a == ind_b || !GSCargoList_IndustryAccepting(ind_b).HasItem(c_id)) continue;
                    local d = GSTile.GetDistanceManhattanToTile(GSIndustry.GetLocation(ind_a), GSIndustry.GetLocation(ind_b));
                    if (d >= 20 && d <= 90) {
                        src_ind = ind_a;
                        dst_ind = ind_b;
                        target_cargo = c_id;
                        dist = d;
                        break;
                    }
                }
                if (src_ind != -1) break;
            }
            if (src_ind != -1) break;
        }
        if (src_ind == -1) return;

        local best_truck = this.FindBestRoadVehicleForCargo(target_cargo);
        if (!GSEngine.IsValidEngine(best_truck)) return;

        local total_capex = (dist * 550) + 22000 + (GSEngine.GetPrice(best_truck) * 2);
        local speed = GSEngine.GetMaxSpeed(best_truck);
        local cap = GSEngine.GetCapacity(best_truck);
        local transit_days = (dist * 25) / (speed > 0 ? speed : 40);
        if (transit_days < 5) transit_days = 5;
        local raw_cargo_net = (((GSCargo.GetCargoIncome(target_cargo, dist, transit_days) * cap * 0.90) * (365.0 / (transit_days * 2.4))) - GSEngine.GetRunningCost(best_truck)) * 2;
        local annual_net = this.AdjustNetProfitForGameSettings(raw_cargo_net, GSVehicle.VT_ROAD, dist + 6, total_capex);
        if (annual_net <= 0 || (total_capex / annual_net) > max_payback) return;

        GSRoad.SetCurrentRoadType(GSRoad.ROADTYPE_ROAD);
        local spot_a = this.FindBuildSpotNearIndustry(src_ind);
        local spot_b = this.FindBuildSpotNearIndustry(dst_ind);
        local front_a = this.FindFlatNeighbor(spot_a);
        local front_b = this.FindFlatNeighbor(spot_b);
        if (!GSMap.IsValidTile(front_a) || !GSMap.IsValidTile(front_b)) return;

        if (!this.EnsureOperatingProfitFunds(min_cash, total_capex, true)) return;

        local payback_years = total_capex / annual_net;
        this.SendROIAdvisoryNews("Profitable Cargo: " + GSCargo.GetCargoLabel(target_cargo) + " (" + GSIndustry.GetName(src_ind) + " -> " + GSIndustry.GetName(dst_ind) + ") repays in ~" + payback_years.tointeger() + " yrs.", target_cargo, GSIndustry.GetLocation(src_ind));

        if (!GSRoad.BuildRoadStation(spot_a, front_a, GSRoad.ROADVEHTYPE_TRUCK, GSStation.STATION_NEW)) return;
        this.MarkStationProtected(spot_a);

        if (!GSRoad.BuildRoadStation(spot_b, front_b, GSRoad.ROADVEHTYPE_TRUCK, GSStation.STATION_NEW)) {
            GSRoad.RemoveRoadStation(spot_a);
            return;
        }
        this.MarkStationProtected(spot_b);

        if (!this.BuildSimpleRoad(front_a, front_b)) {
            GSRoad.RemoveRoadStation(spot_a);
            GSRoad.RemoveRoadStation(spot_b);
            return;
        }

        local depot_tile = this.BuildDepotNear(front_a);
        if (!GSMap.IsValidTile(depot_tile)) return;
        local t1 = GSVehicle.BuildVehicle(depot_tile, best_truck);
        if (GSVehicle.IsValidVehicle(t1)) {
            GSVehicle.RefitVehicle(t1, target_cargo);
            GSOrder.AppendOrder(t1, spot_a, GSOrder.OF_FULL_LOAD_ANY);
            GSOrder.AppendOrder(t1, spot_b, GSOrder.OF_UNLOAD);
            if (GSOrder.GetOrderCount(t1) < 2) { GSVehicle.SellVehicle(t1); return false; }
            this.EnsureVehicleRunning(t1);
            local t2 = GSVehicle.CloneVehicle(depot_tile, t1, true);
            if (GSVehicle.IsValidVehicle(t2)) this.EnsureVehicleRunning(t2);
        }
    }

    function IndustryHasOurTruckStop(ind_id) {
        local ind_tile = GSIndustry.GetLocation(ind_id);
        foreach (st_id, _ in GSStationList(GSStation.STATION_TRUCK_STOP)) {
            if (GSTile.GetDistanceManhattanToTile(ind_tile, GSStation.GetLocation(st_id)) < 12) return true;
        }
        return false;
    }

    // Flattens a single sloped tile (land or road) if affordable and safe; returns true if tile ends up SLOPE_FLAT
    function EnsureTileFlat(tile) {
        if (!GSMap.IsValidTile(tile) || GSTile.IsWaterTile(tile)) return false;
        if (GSTile.GetSlope(tile) == GSTile.SLOPE_FLAT) return true;

        // Simulate leveling in GSTestMode() first to ensure it is allowed and within GBP 35,000 budget
        local can_level = false;
        {
            local test = GSTestMode();
            local acc = GSAccounting();
            if (GSTile.LevelTiles(tile, tile) && acc.GetCosts() >= 0 && acc.GetCosts() <= this.GetTerraformingBudget(false)) {
                can_level = true;
            }
        }

        if (can_level) {
            GSTile.LevelTiles(tile, tile);
        }
        return (GSTile.GetSlope(tile) == GSTile.SLOPE_FLAT);
    }

    function FindBuildSpotNearIndustry(ind_id) {
        local center = GSIndustry.GetLocation(ind_id);
        local cx = GSMap.GetTileX(center);
        local cy = GSMap.GetTileY(center);
        for (local r = 2; r <= 7; r++) {
            for (local dx = -r; dx <= r; dx++) {
                for (local dy = -r; dy <= r; dy++) {
                    local t = GSMap.GetTileIndex(cx + dx, cy + dy);
                    if (GSMap.IsValidTile(t) && GSTile.IsBuildable(t) && GSIndustry.GetIndustryID(t) != ind_id && this.EnsureTileFlat(t)) return t;
                }
            }
        }
        return -1;
    }

    function FindFlatNeighbor(tile) {
        if (!GSMap.IsValidTile(tile)) return -1;
        local x = GSMap.GetTileX(tile);
        local y = GSMap.GetTileY(tile);
        foreach (off in [[1,0], [-1,0], [0,1], [0,-1]]) {
            local adj = GSMap.GetTileIndex(x + off[0], y + off[1]);
            if (GSMap.IsValidTile(adj) && (GSTile.IsBuildable(adj) || GSRoad.IsRoadTile(adj)) && this.EnsureTileFlat(adj)) return adj;
        }
        return -1;
    }

    function GetAdjacentRoadTile(tile) {
        if (!GSMap.IsValidTile(tile)) return -1;
        local x = GSMap.GetTileX(tile);
        local y = GSMap.GetTileY(tile);
        foreach (off in [[1,0], [-1,0], [0,1], [0,-1]]) {
            local adj = GSMap.GetTileIndex(x + off[0], y + off[1]);
            if (GSMap.IsValidTile(adj) && GSRoad.IsRoadTile(adj)) return adj;
        }
        return -1;
    }

    // Searches outward up to 10 tiles for any flat buildable lot touching a connected road
    function BuildDepotNear(road_tile) {
        if (!GSMap.IsValidTile(road_tile)) return -1;

        // 1. Reuse an existing road depot already connected to this road network
        foreach (d_tile, _ in GSDepotList(GSVehicle.VT_ROAD)) {
            if (GSTile.GetDistanceManhattanToTile(road_tile, d_tile) <= 18) {
                local d_front = GSRoad.GetRoadDepotFrontTile(d_tile);
                if (GSMap.IsValidTile(d_front) && this.IsRoadNetworkConnected(road_tile, d_front)) {
                    return d_tile;
                }
            }
        }

        // 2. Build a new depot on any flat tile within 10 tiles touching a connected road
        local cx = GSMap.GetTileX(road_tile);
        local cy = GSMap.GetTileY(road_tile);
        local offsets = [[1,0], [-1,0], [0,1], [0,-1]];

        for (local r = 1; r <= 10; r++) {
            for (local dx = -r; dx <= r; dx++) {
                for (local dy = -r; dy <= r; dy++) {
                    local lot = GSMap.GetTileIndex(cx + dx, cy + dy);
                    if (!GSMap.IsValidTile(lot) || !GSTile.IsBuildable(lot) || !this.EnsureTileFlat(lot)) continue;

                    foreach (off in offsets) {
                        local rd = GSMap.GetTileIndex(GSMap.GetTileX(lot) + off[0], GSMap.GetTileY(lot) + off[1]);
                        if (!GSMap.IsValidTile(rd) || !GSRoad.IsRoadTile(rd) || GSTile.IsStationTile(rd)) continue;
                        if (!this.IsRoadNetworkConnected(road_tile, rd)) continue;

                        if (GSRoad.BuildRoadDepot(lot, rd)) {
                            GSRoad.BuildRoad(lot, rd);
                            GSLog.Info("Built road depot at tile " + lot + " connected to network.");
                            return lot;
                        }
                    }
                }
            }
        }
        GSLog.Info("Diag: Could not find flat lot for depot near tile " + road_tile);
        return -1;
    }

    function GetPassengerCargoID() {
        foreach (c_id, _ in GSCargoList()) {
            if (GSCargo.HasCargoClass(c_id, GSCargo.CC_PASSENGERS)) return c_id;
        }
        return -1;
    }

    function FindBestRoadVehicleForCargo(cargo_id) {
        local best_e = -1;
        local best_score = -1;
        foreach (e_id, _ in GSEngineList(GSVehicle.VT_ROAD)) {
            if (!GSEngine.IsBuildable(e_id)) continue;
            if (GSEngine.GetRoadType(e_id) != GSRoad.ROADTYPE_ROAD) continue; // Never pick trams for road depots!
            if (GSEngine.GetCargoType(e_id) != cargo_id && !GSEngine.CanRefitCargo(e_id, cargo_id)) continue;
            local cap = GSEngine.GetCapacity(e_id);
            local spd = GSEngine.GetMaxSpeed(e_id);
            local run_cost = GSEngine.GetRunningCost(e_id);
            // Penalize extreme supersonic fuel burn so standard profitable airliners beat Concorde on short/medium routes
            local score = (cap * spd) - (run_cost / 12);
            if (score > best_score) { best_score = score; best_e = e_id; }
        }
        return best_e;
    }

    function ScoreRoadEngineNetEfficiency(e_id) {
        local cap = GSEngine.GetCapacity(e_id);
        local spd = GSEngine.GetMaxSpeed(e_id);
        local run = GSEngine.GetRunningCost(e_id);
        return (cap * spd * 14) - run;
    }

    function TriggerSmartUpgrade(v_id, v_type, upg_mode) {
        local now = GSController.GetTick();
        if (this.upgrade_cooldown.rawin(v_id) && (now - this.upgrade_cooldown[v_id]) < 25000) return;

        local current_engine = GSVehicle.GetEngineType(v_id);
        local cargo = this.GetPrimaryCargo(v_id);
        if (!GSCargo.IsValidCargo(cargo)) return;
        local best_engine = current_engine;
        local best_score = (upg_mode == 0) ? GSEngine.GetMaxSpeed(current_engine) : GSEngine.GetCapacity(current_engine);

        if (v_type == GSVehicle.VT_ROAD) {
            best_score = this.ScoreRoadEngineNetEfficiency(current_engine);
        } else if (v_type == GSVehicle.VT_RAIL) {
            best_score = this.ScoreRailLocoNetEfficiency(current_engine, upg_mode);
        } else if (v_type == GSVehicle.VT_WATER) {
            best_score = this.ScoreShipNetEfficiency(current_engine);
        }

        foreach (e_id, _ in GSEngineList(v_type)) {
            if (!GSEngine.IsBuildable(e_id) || GSEngine.IsWagon(e_id)) continue;
            if (v_type == GSVehicle.VT_ROAD && GSEngine.GetRoadType(e_id) != GSRoad.ROADTYPE_ROAD) continue;
            if (!GSEngine.CanRefitCargo(e_id, cargo) && GSEngine.GetCargoType(e_id) != cargo) continue;
            if (v_type == GSVehicle.VT_RAIL && !GSEngine.HasPowerOnRail(e_id, GSRail.GetRailType(GSVehicle.GetLocation(v_id)))) continue;

            local score = best_score;
            if (v_type == GSVehicle.VT_ROAD) score = this.ScoreRoadEngineNetEfficiency(e_id);
            else if (v_type == GSVehicle.VT_RAIL) score = this.ScoreRailLocoNetEfficiency(e_id, upg_mode);
            else if (v_type == GSVehicle.VT_WATER) score = this.ScoreShipNetEfficiency(e_id);
            else score = (upg_mode == 0) ? GSEngine.GetMaxSpeed(e_id) : GSEngine.GetCapacity(e_id);

            if (score > best_score) { best_score = score; best_engine = e_id; }
        }

        if (best_engine != current_engine) {
            this.upgrade_cooldown[v_id] <- now;
            local v_grp = GSVehicle.GetGroupID(v_id);
            // Register native Auto-Replace rule on Default & Route Group; OpenTTD's engine swaps vehicles during normal depot servicing
            GSGroup.SetAutoReplace(GSGroup.GROUP_DEFAULT, current_engine, best_engine);
            if (v_grp != GSGroup.GROUP_DEFAULT && GSGroup.IsValidGroup(v_grp)) {
                GSGroup.SetAutoReplace(v_grp, current_engine, best_engine);
            }
        }
    }

    function PreventBusBunching(bus_gap) {
        foreach (v_id, _ in GSVehicleList()) {
            if (GSVehicle.GetVehicleType(v_id) != GSVehicle.VT_ROAD) continue;
            if (this.held_vehicles.rawin(v_id)) {
                if (GSVehicle.GetState(v_id) == GSVehicle.VS_STOPPED) GSVehicle.StartStopVehicle(v_id);
                delete this.held_vehicles[v_id];
                continue;
            }
            if (GSVehicle.GetState(v_id) != GSVehicle.VS_AT_STATION) continue;
            local cur_st = GSStation.GetStationID(GSVehicle.GetLocation(v_id));
            local pass_cid = this.GetPassengerCargoID();
            if (GSStation.IsValidStation(cur_st) && GSCargo.IsValidCargo(pass_cid) && GSStation.GetCargoWaiting(cur_st, pass_cid) > 40) {
                continue; // Never hold a bus when 40+ passengers are waiting - keep ratings high!
            }
            local shared = GSVehicleList_SharedOrders(v_id);
            if (shared.Count() < 2) continue;
            local my_tile = GSVehicle.GetLocation(v_id);
            foreach (other_id, _ in shared) {
                if (other_id != v_id && GSTile.GetDistanceManhattanToTile(my_tile, GSVehicle.GetLocation(other_id)) < bus_gap) {
                    GSVehicle.StartStopVehicle(v_id);
                    this.held_vehicles[v_id] <- true;
                    break;
                }
            }
        }
    }

    function GetPrimaryCargo(v_id) {
        foreach (c_id, _ in GSCargoList()) {
            if (GSVehicle.GetCapacity(v_id, c_id) > 0) return c_id;
        }
        // Fallback to engine's native cargo type for articulated 2-part vehicles where lead cab capacity reads 0
        local eng = GSVehicle.GetEngineType(v_id);
        if (GSEngine.IsValidEngine(eng)) {
            local eng_cargo = GSEngine.GetCargoType(eng);
            if (GSCargo.IsValidCargo(eng_cargo)) return eng_cargo;
        }
        return -1;
    }

    // Evaluates ALL unawarded subsidies, ranks them highest-ROI first, and builds across broadened distance ranges
    function HuntSubsidies(min_cash, max_payback, can_bus, can_cargo, can_air) {
        local candidates = [];

        foreach (sub_id, _ in GSSubsidyList()) {
            if (!GSSubsidy.IsValidSubsidy(sub_id) || GSSubsidy.IsAwarded(sub_id)) continue;

            local cargo = GSSubsidy.GetCargoType(sub_id);
            local src_type = GSSubsidy.GetSourceType(sub_id);
            local src_idx  = GSSubsidy.GetSourceIndex(sub_id);
            local dst_type = GSSubsidy.GetDestinationType(sub_id);
            local dst_idx  = GSSubsidy.GetDestinationIndex(sub_id);

            // 1. Town-to-Town Subsidies (Air >= 45 tiles, Road <= 125 tiles)
            if (src_type == GSSubsidy.SPT_TOWN && dst_type == GSSubsidy.SPT_TOWN) {
                if (!GSTown.IsValidTown(src_idx) || !GSTown.IsValidTown(dst_idx)) continue;
                local dist = GSTile.GetDistanceManhattanToTile(GSTown.GetLocation(src_idx), GSTown.GetLocation(dst_idx));
                local pop_weight = (GSTown.GetPopulation(src_idx) + GSTown.GetPopulation(dst_idx)) / 500;

                if (can_air && dist >= 45 && dist <= 320 && GSCargo.HasCargoClass(cargo, GSCargo.CC_PASSENGERS)) {
                    if (!this.TownHasOurAirport(src_idx) && !this.TownHasOurAirport(dst_idx)) {
                        local air_score = (GSCargo.GetCargoIncome(cargo, dist, 15) * this.GetLiveSubsidyMultiplier()) + pop_weight + (dist * 12);
                        candidates.append({ mode = "air", src = src_idx, dst = dst_idx, cargo = cargo, dist = dist, score = air_score });
                    }
                }
                if (can_bus && dist >= 8 && dist <= 125) {
                    local road_score = (GSCargo.GetCargoIncome(cargo, dist, 20) * this.GetLiveSubsidyMultiplier()) + pop_weight + (dist * 8);
                    candidates.append({ mode = "town_road", src = src_idx, dst = dst_idx, cargo = cargo, dist = dist, score = road_score });
                }
            }

            // 2. Industry-to-Industry Cargo Subsidies (12 to 140 tiles)
            if (can_cargo && src_type == GSSubsidy.SPT_INDUSTRY && dst_type == GSSubsidy.SPT_INDUSTRY) {
                if (!GSIndustry.IsValidIndustry(src_idx) || !GSIndustry.IsValidIndustry(dst_idx)) continue;
                if (this.IndustryHasOurTruckStop(src_idx)) continue;
                local dist = GSTile.GetDistanceManhattanToTile(GSIndustry.GetLocation(src_idx), GSIndustry.GetLocation(dst_idx));
                if (dist >= 12 && dist <= 140) {
                    local prod = GSIndustry.GetLastMonthProduction(src_idx, cargo);
                    local cargo_score = (GSCargo.GetCargoIncome(cargo, dist, 22) * this.GetLiveSubsidyMultiplier()) + (prod * 10) + (dist * 10);
                    candidates.append({ mode = "industry", src = src_idx, dst = dst_idx, cargo = cargo, dist = dist, score = cargo_score });
                }
            }
        }

        if (candidates.len() == 0) return false;

        // Sort candidates descending by ROI score so the highest-payout subsidy is always attempted first
        for (local i = 0; i < candidates.len() - 1; i++) {
            for (local j = i + 1; j < candidates.len(); j++) {
                if (candidates[j].score > candidates[i].score) {
                    local tmp = candidates[i];
                    candidates[i] = candidates[j];
                    candidates[j] = tmp;
                }
            }
        }

        foreach (cand in candidates) {
            if (cand.mode == "air") {
                if (this.BuildSpecificAirSubsidy(cand.src, cand.dst, cand.cargo, cand.dist, min_cash, max_payback)) return true;
            } else if (cand.mode == "town_road") {
                if (this.BuildSpecificTownRoadSubsidy(cand.src, cand.dst, cand.cargo, cand.dist, min_cash, max_payback)) return true;
            } else if (cand.mode == "industry") {
                if (this.BuildSpecificIndustrySubsidy(cand.src, cand.dst, cand.cargo, cand.dist, min_cash, max_payback)) return true;
            }
        }
        return false;
    }

    function BuildSpecificTownRoadSubsidy(town_a, town_b, cargo_id, dist, min_cash, max_payback) {
        if (!this.HasVehicleSlot(GSVehicle.VT_ROAD, 2)) return false;
        local best_veh = this.FindBestRoadVehicleForCargo(cargo_id);
        if (!GSEngine.IsValidEngine(best_veh)) return false;

        local total_capex = (dist * 550) + 18000 + (GSEngine.GetPrice(best_veh) * 2);
        local speed = GSEngine.GetMaxSpeed(best_veh);
        local cap = GSEngine.GetCapacity(best_veh);
        local transit_days = (dist * 25) / (speed > 0 ? speed : 40);
        if (transit_days < 5) transit_days = 5;

        // 1.5x subsidy bonus included in ROI check
        local annual_net = (((GSCargo.GetCargoIncome(cargo_id, dist, transit_days) * this.GetLiveSubsidyMultiplier() * cap * 0.80) * (365.0 / (transit_days * 2.2))) - GSEngine.GetRunningCost(best_veh)) * 2;
        if (annual_net <= 0 || (total_capex / annual_net) > max_payback) return false;

        GSRoad.SetCurrentRoadType(GSRoad.ROADTYPE_ROAD);
        local stop_a = this.FindCompetitiveOrCentralRoadSpot(town_a, -1);
        local stop_b = this.FindCompetitiveOrCentralRoadSpot(town_b, -1);
        if (!GSMap.IsValidTile(stop_a) || !GSMap.IsValidTile(stop_b)) return false;
        if (!this.EnsureOperatingProfitFunds(min_cash, total_capex, true)) return false;
        if (!this.BuildSimpleRoad(stop_a, stop_b)) return false;

        local front_a = this.GetAdjacentRoadTile(stop_a);
        local front_b = this.GetAdjacentRoadTile(stop_b);
        local is_pass = GSCargo.HasCargoClass(cargo_id, GSCargo.CC_PASSENGERS);
        local veh_road_type = is_pass ? GSRoad.ROADVEHTYPE_BUS : GSRoad.ROADVEHTYPE_TRUCK;

        if (!GSRoad.BuildDriveThroughRoadStation(stop_a, front_a, veh_road_type, GSStation.STATION_NEW)) return false;
        this.MarkStationProtected(stop_a);
        if (!GSRoad.BuildDriveThroughRoadStation(stop_b, front_b, veh_road_type, GSStation.STATION_NEW)) { GSRoad.RemoveRoadStation(stop_a); return false; }
        this.MarkStationProtected(stop_b);

        local depot_tile = this.BuildDepotNear(stop_a);
        if (!GSMap.IsValidTile(depot_tile)) return false;
        local v1 = GSVehicle.BuildVehicle(depot_tile, best_veh);
        if (GSVehicle.IsValidVehicle(v1)) {
            GSVehicle.RefitVehicle(v1, cargo_id);
            GSOrder.AppendOrder(v1, stop_a, GSOrder.OF_NONE);
            GSOrder.AppendOrder(v1, stop_b, GSOrder.OF_NONE);
            if (GSOrder.GetOrderCount(v1) < 2) { GSVehicle.SellVehicle(v1); return false; }
            this.EnsureVehicleRunning(v1);
            local v2 = GSVehicle.CloneVehicle(depot_tile, v1, true);
            if (GSVehicle.IsValidVehicle(v2)) this.EnsureVehicleRunning(v2);
            this.SendROIAdvisoryNews("[SUBSIDY HUNTER] Claimed " + GSCargo.GetCargoLabel(cargo_id) + " subsidy: " + GSTown.GetName(town_a) + " <-> " + GSTown.GetName(town_b), cargo_id, stop_a);
            return true;
        }
        return false;
    }

    function BuildSpecificIndustrySubsidy(src_ind, dst_ind, target_cargo, dist, min_cash, max_payback) {
        if (!this.HasVehicleSlot(GSVehicle.VT_ROAD, 2)) return false;
        local best_truck = this.FindBestRoadVehicleForCargo(target_cargo);
        if (!GSEngine.IsValidEngine(best_truck)) return false;

        local total_capex = (dist * 550) + 22000 + (GSEngine.GetPrice(best_truck) * 2);
        local speed = GSEngine.GetMaxSpeed(best_truck);
        local cap = GSEngine.GetCapacity(best_truck);
        local transit_days = (dist * 25) / (speed > 0 ? speed : 40);
        if (transit_days < 5) transit_days = 5;

        local annual_net = (((GSCargo.GetCargoIncome(target_cargo, dist, transit_days) * this.GetLiveSubsidyMultiplier() * cap * 0.90) * (365.0 / (transit_days * 2.4))) - GSEngine.GetRunningCost(best_truck)) * 2;
        if (annual_net <= 0 || (total_capex / annual_net) > max_payback) return false;

        GSRoad.SetCurrentRoadType(GSRoad.ROADTYPE_ROAD);
        local spot_a = this.FindBuildSpotNearIndustry(src_ind);
        local spot_b = this.FindBuildSpotNearIndustry(dst_ind);
        local front_a = this.FindFlatNeighbor(spot_a);
        local front_b = this.FindFlatNeighbor(spot_b);
        if (!GSMap.IsValidTile(front_a) || !GSMap.IsValidTile(front_b)) return false;
        if (!this.EnsureOperatingProfitFunds(min_cash, total_capex, true)) return false;

        if (!GSRoad.BuildRoadStation(spot_a, front_a, GSRoad.ROADVEHTYPE_TRUCK, GSStation.STATION_NEW)) return false;
        this.MarkStationProtected(spot_a);
        if (!GSRoad.BuildRoadStation(spot_b, front_b, GSRoad.ROADVEHTYPE_TRUCK, GSStation.STATION_NEW)) { GSRoad.RemoveRoadStation(spot_a); return false; }
        this.MarkStationProtected(spot_b);
        if (!this.BuildSimpleRoad(front_a, front_b)) { GSRoad.RemoveRoadStation(spot_a); GSRoad.RemoveRoadStation(spot_b); return false; }

        local depot_tile = this.BuildDepotNear(front_a);
        if (!GSMap.IsValidTile(depot_tile)) return false;
        local t1 = GSVehicle.BuildVehicle(depot_tile, best_truck);
        if (GSVehicle.IsValidVehicle(t1)) {
            GSVehicle.RefitVehicle(t1, target_cargo);
            GSOrder.AppendOrder(t1, spot_a, GSOrder.OF_FULL_LOAD_ANY);
            GSOrder.AppendOrder(t1, spot_b, GSOrder.OF_UNLOAD);
            if (GSOrder.GetOrderCount(t1) < 2) { GSVehicle.SellVehicle(t1); return false; }
            this.EnsureVehicleRunning(t1);
            local t2 = GSVehicle.CloneVehicle(depot_tile, t1, true);
            if (GSVehicle.IsValidVehicle(t2)) this.EnsureVehicleRunning(t2);
            this.SendROIAdvisoryNews("[SUBSIDY HUNTER] Claimed " + GSCargo.GetCargoLabel(target_cargo) + " subsidy: " + GSIndustry.GetName(src_ind) + " -> " + GSIndustry.GetName(dst_ind), target_cargo, spot_a);
            return true;
        }
        return false;
    }

    function FindFlatAirportSite(town_id, w, h, rad) {
        local plot = this.FindBestAirportSiteWithCost(town_id, w, h, rad);
        if (plot == null) return -1;
        if (!this.TerraformAndVerifySite(plot, w, h)) return -1;
        return plot.tile;
    }

    function BuildSpecificAirSubsidy(town_a, town_b, pass_cargo, dist, min_cash, max_payback) {
        if (!this.HasVehicleSlot(GSVehicle.VT_AIR, 2)) return false;
        local airport_type = this.SelectBestAirportType();
        if (airport_type == GSAirport.AT_INVALID) return false;
        local is_small = (airport_type == GSAirport.AT_SMALL || airport_type == GSAirport.AT_COMMUTER);
        local best_plane = this.FindBestAircraft(pass_cargo, is_small);
        if (!GSEngine.IsValidEngine(best_plane)) return false;

        local total_capex = (GSAirport.GetPrice(airport_type) * 2) + (GSEngine.GetPrice(best_plane) * 2) + 85000;
        local speed = GSEngine.GetMaxSpeed(best_plane);
        local cap = GSEngine.GetCapacity(best_plane);
        local transit_days = (dist * 20) / (speed > 0 ? speed : 200);
        if (transit_days < 4) transit_days = 4;

        local pop_sum = GSTown.GetPopulation(town_a) + GSTown.GetPopulation(town_b);
        if (pop_sum < 8000) return false; // Small towns cannot fill 80+ seat aircraft profitably under infra maintenance
        local load_factor = (pop_sum >= 20000) ? 0.75 : 0.55;
        local raw_sub_air = (((GSCargo.GetCargoIncome(pass_cargo, dist, transit_days) * this.GetLiveSubsidyMultiplier() * cap * load_factor) * (365.0 / (transit_days * 2.4))) - GSEngine.GetRunningCost(best_plane)) * 2;
        local annual_net = this.AdjustNetProfitForGameSettings(raw_sub_air, GSVehicle.VT_AIR, 2, total_capex);
        if (annual_net <= 0 || (total_capex / annual_net) > max_payback) return false;

        local res_w = this.TARGET_AP_WIDTH; local res_h = this.TARGET_AP_HEIGHT;
        local rad = GSAirport.GetAirportCoverageRadius(airport_type);
        local site_a = this.FindFlatAirportSite(town_a, res_w, res_h, rad);
        local site_b = this.FindFlatAirportSite(town_b, res_w, res_h, rad);
        if (!GSMap.IsValidTile(site_a) || !GSMap.IsValidTile(site_b)) return false;
        if (!this.EnsureOperatingProfitFunds(min_cash, total_capex, true)) return false;
        if (!this.ImproveTownRatingWithTrees(town_a) || !this.ImproveTownRatingWithTrees(town_b)) return false;

        if (!GSAirport.BuildAirport(site_a, airport_type, GSStation.STATION_NEW)) return false;
        if (!GSAirport.BuildAirport(site_b, airport_type, GSStation.STATION_NEW)) { GSAirport.RemoveAirport(site_a); return false; }

        if (airport_type != GSAirport.AT_INTERCON) { this.ReserveAirportLand(site_a, res_w, res_h); this.ReserveAirportLand(site_b, res_w, res_h); }

        local hangar_a = GSAirport.GetHangarOfAirport(site_a);
        local p1 = GSVehicle.BuildVehicle(hangar_a, best_plane);
        if (GSVehicle.IsValidVehicle(p1)) {
            GSOrder.AppendOrder(p1, site_a, GSOrder.OF_NONE);
            GSOrder.AppendOrder(p1, site_b, GSOrder.OF_NONE);
            GSVehicle.StartStopVehicle(p1);
            local p2 = GSVehicle.CloneVehicle(hangar_a, p1, true);
            if (GSVehicle.IsValidVehicle(p2)) GSVehicle.StartStopVehicle(p2);
            this.SendROIAdvisoryNews("[SUBSIDY HUNTER] Claimed Air Subsidy: " + GSTown.GetName(town_a) + " <-> " + GSTown.GetName(town_b), pass_cargo, site_a);
            if (this.HasVehicleSlot(GSVehicle.VT_ROAD, 2)) {
                this.BuildAirportFeederLoop(town_a, site_a, res_w, res_h, pass_cargo);
                this.BuildAirportFeederLoop(town_b, site_b, res_w, res_h, pass_cargo);
            }
            return true;
        }
        return false;
    }

    function FindClosestDepot(tile, v_type) {
        local best_depot = -1;
        local best_dist = 999999;
        foreach (d_tile, _ in GSDepotList(v_type)) {
            local dist = GSTile.GetDistanceManhattanToTile(tile, d_tile);
            if (dist < best_dist) { best_dist = dist; best_depot = d_tile; }
        }
        return best_depot;
    }
}
