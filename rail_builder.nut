class RailBuilder {
    company_id = null;
    company_state = null;
    current_rail_type = null;
    route_planner = null;

    constructor(comp_id, state = null) {
        this.company_id = comp_id;
        this.company_state = state;
        this.route_planner = RailRoutePlanner(this);
    }

    function GetCheapestRailType() {
        local rail_types = AIRailTypeList();
        if (rail_types.IsEmpty()) return null;
        rail_types.Valuate(AIRail.GetBuildCost, AIRail.BT_TRACK);
        rail_types.Sort(AIList.SORT_BY_VALUE, true);
        return rail_types.Begin();
    }

    function GetFastestRailType() {
        local rail_types = AIRailTypeList();
        if (rail_types.IsEmpty()) return null;
        rail_types.Valuate(AIRail.GetMaxSpeed);
        rail_types.Sort(AIList.SORT_BY_VALUE, false);
        return rail_types.Begin();
    }

    function UpgradeNetworkIfFeasible(balance) {
        // Do not convert the whole map: that can affect rival track and has no
        // reliable cost estimate. Select the faster type for future construction.
        if (balance < 15000000) return false;
        local best_rt = this.GetFastestRailType();
        if (best_rt == null || best_rt == this.current_rail_type) return false;
        if (AIStationList(AIStation.STATION_TRAIN).IsEmpty()) return false;
        this.current_rail_type = best_rt;
        AIRail.SetCurrentRailType(best_rt);
        AILog.Info("[Rail Upgrade] New construction will use " + AIRail.GetName(best_rt) + "; existing track remains unchanged.");
        return true;
    }

    function BuildTownToTownPassengerRail(hq_town_id, avoid_competitors) {
        if (this.current_rail_type == null) this.current_rail_type = this.GetCheapestRailType();
        if (this.current_rail_type == null) return false;
        AIRail.SetCurrentRailType(this.current_rail_type);

        local pass_id = this.GetPassengerCargoID();
        if (pass_id == null) return false;

        local loco_id = this.GetBestLocomotive(this.current_rail_type);
        local wagon_id = this.GetBestWagon(pass_id, this.current_rail_type);
        if (loco_id == null || wagon_id == null) {
            AILog.Warning("[Rail] Passenger scan blocked: no compatible locomotive or passenger wagon.");
            return false;
        }

        AILog.Info("[Rail] Scanning passenger connections from " + AITown.GetName(hq_town_id) + ".");
        local hq_loc = AITown.GetLocation(hq_town_id);
        local towns = AITownList();
        towns.Valuate(AITown.GetDistanceManhattanToTile, hq_loc);
        towns.KeepBetweenValue(30, 120);
        towns.Sort(AIList.SORT_BY_VALUE, true);
        towns.KeepTop(10);

        foreach (dest_town, _ in towns) {
            if (dest_town == hq_town_id) continue;
            local dest_loc = AITown.GetLocation(dest_town);
            if (avoid_competitors && this.HasRivalStationNearby(dest_loc, 10)) continue;

            local sites_a = this.FindStationSiteCandidates(hq_loc, dest_loc, pass_id, true, hq_town_id, 4);
            if (sites_a.len() == 0) {
                AILog.Info("[Rail] No valid passenger station footprint in origin town " + AITown.GetName(hq_town_id) + ".");
                continue;
            }
            local sites_b = this.FindStationSiteCandidates(dest_loc, hq_loc, pass_id, true, dest_town, 4);
            if (sites_b.len() == 0) {
                AILog.Info("[Rail] No valid passenger station footprint in destination town " + AITown.GetName(dest_town) + ".");
                continue;
            }

            AILog.Info("[Rail] Comparing " + (sites_a.len() * sites_b.len()) + " station/approach combinations for " + AITown.GetName(hq_town_id) + " <-> " + AITown.GetName(dest_town) + ".");
            if (this.BuildSignaledDoubleTrackRailway(sites_a, sites_b, pass_id, loco_id, wagon_id, false, hq_town_id, dest_town)) {
                return true;
            }
        }
        AILog.Info("[Rail] Passenger scan finished: no affordable, buildable paired corridor found.");
        return false;
    }

    function BuildFreightRailRoute(avoid_competitors) {
        if (this.current_rail_type == null) this.current_rail_type = this.GetCheapestRailType();
        if (this.current_rail_type == null) return false;
        AIRail.SetCurrentRailType(this.current_rail_type);

        local cargos = AICargoList();
        cargos.Valuate(AICargo.HasCargoClass, AICargo.CC_PASSENGERS);
        cargos.KeepValue(0);
        cargos.Valuate(AICargo.HasCargoClass, AICargo.CC_MAIL);
        cargos.KeepValue(0);
        cargos.Valuate(AICargo.GetCargoIncome, 50, 20);
        cargos.Sort(AIList.SORT_BY_VALUE, false);
        AILog.Info("[Rail] Scanning freight opportunities across " + cargos.Count() + " non-passenger cargo types.");

        foreach (cargo_id, _ in cargos) {
            local loco_id = this.GetBestLocomotive(this.current_rail_type);
            local wagon_id = this.GetBestWagon(cargo_id, this.current_rail_type);
            if (loco_id == null || wagon_id == null) continue;

            local producers = AIIndustryList_CargoProducing(cargo_id);
            producers.Valuate(AIIndustry.GetLastMonthProduction, cargo_id);
            producers.KeepAboveValue(45);
            producers.Sort(AIList.SORT_BY_VALUE, false);
            producers.KeepTop(8);
            if (producers.IsEmpty()) continue;
            AILog.Info("[Rail] Freight cargo " + AICargo.GetName(cargo_id) +
                " has " + producers.Count() + " qualifying producers.");

            foreach (prod_id, _ in producers) {
                local prod_loc = AIIndustry.GetLocation(prod_id);
                if (avoid_competitors && this.HasRivalStationNearby(prod_loc, 10)) continue;

                local consumers = AIIndustryList_CargoAccepting(cargo_id);
                consumers.Valuate(AIIndustry.GetDistanceManhattanToTile, prod_loc);
                consumers.KeepBetweenValue(30, 130);
                consumers.Sort(AIList.SORT_BY_VALUE, true);
                consumers.KeepTop(4);

                foreach (cons_id, _ in consumers) {
                    local cons_loc = AIIndustry.GetLocation(cons_id);
                    if (avoid_competitors && this.HasRivalStationNearby(cons_loc, 10)) continue;

                    local sites_a = this.FindStationSiteCandidates(prod_loc, cons_loc, cargo_id, true, null, 4);
                    if (sites_a.len() == 0) {
                        AILog.Info("[Rail] No valid station footprint at freight producer " + AIIndustry.GetName(prod_id) + ".");
                        continue;
                    }
                    local sites_b = this.FindStationSiteCandidates(cons_loc, prod_loc, cargo_id, false, null, 4);
                    if (sites_b.len() == 0) {
                        AILog.Info("[Rail] No valid station footprint at freight consumer " + AIIndustry.GetName(cons_id) + ".");
                        continue;
                    }

                    AILog.Info("[Rail] Comparing " + (sites_a.len() * sites_b.len()) + " freight station/approach combinations: " + AIIndustry.GetName(prod_id) + " -> " + AIIndustry.GetName(cons_id));
                    if (this.BuildSignaledDoubleTrackRailway(sites_a, sites_b, cargo_id, loco_id, wagon_id, true, prod_id, cons_id)) {
                        return true;
                    }
                }
            }
        }
        AILog.Info("[Rail] Freight scan finished: no complete freight corridor passed planning and affordability checks.");
        return false;
    }

    function BuildSignaledDoubleTrackRailway(sites_a, sites_b, cargo_id, loco_id, wagon_id, full_load, origin_ref = null, destination_ref = null) {
        local candidate = this.route_planner.SelectBest(sites_a, sites_b);
        if (candidate == null) {
            AILog.Warning("[Rail Planner] No complete, non-overlapping, affordable route candidate passed dry-run validation.");
            return false;
        }

        local vehicle_budget = (AIEngine.GetPrice(loco_id) * 2) + (AIEngine.GetPrice(wagon_id) * 8);
        local required_budget = candidate.estimated_cost + vehicle_budget + 750000;
        local available_cash = AICompany.GetBankBalance(this.company_id);
        AILog.Info("[Rail Planner] Selected " + candidate.st_a.label + " -> " + candidate.st_b.label +
            "; estimated infrastructure cost=" + candidate.estimated_cost +
            "; estimated train purchase=" + vehicle_budget +
            "; route tiles=" + candidate.route_length + ".");

        if (available_cash < required_budget) {
            AILog.Info("[Rail Planner] Candidate rejected by affordability check: needs " + required_budget +
                " including the emergency reserve; cash=" + available_cash + ".");
            return false;
        }

        local st_a = candidate.st_a;
        local st_b = candidate.st_b;
        local build_plan = {
            station_a = st_a.tile, station_a_end = st_a.tile2,
            station_b = st_b.tile, station_b_end = st_b.tile2,
            depot_a = st_a.depot, depot_b = st_b.depot2,
            estimated_cost = candidate.estimated_cost, route_length = candidate.route_length
        };
        local job_id = null;
        if (this.company_state != null)
            job_id = this.company_state.BeginConstruction("rail", origin_ref, destination_ref, build_plan);

        if (!this.BuildRailInfrastructure(candidate, job_id)) {
            local rollback_succeeded = (job_id != null) ? this.RollbackConstruction(job_id) : false;
            if (job_id != null)
                this.company_state.CompleteConstruction(job_id, false, "Infrastructure build failed after dry-run validation.", rollback_succeeded);
            AILog.Warning("[Rail] Real construction diverged from the validated plan. Rollback " +
                (rollback_succeeded ? "completed." : "was incomplete; recovery ledger retained."));
            return !rollback_succeeded;
        }
        if (job_id != null) this.company_state.SetConstructionPhase(job_id, "commissioning");

        local launched = 0;
        local launched_vehicles = [];
        for (local tr = 0; tr < 2; tr++) {
            // Each train is commissioned from the depot attached to its own
            // platform/corridor. Two-way PBS signals let it reverse at the
            // terminal station and return on that same protected corridor.
            local depot = (tr == 0) ? st_a.depot : st_b.depot2;
            local origin_tile = (tr == 0) ? st_a.tile : st_b.tile;
            local destination_tile = (tr == 0) ? st_b.tile : st_a.tile;
            // Freight full-load is only valid at the producing endpoint.
            // The receiving station may not generate the cargo being hauled.
            local origin_order_flags = (full_load && tr == 0) ? AIOrder.OF_FULL_LOAD_ANY : AIOrder.OF_NONE;
            local destination_order_flags = (full_load && tr == 1) ? AIOrder.OF_FULL_LOAD_ANY : AIOrder.OF_NONE;
            local train = AIVehicle.BuildVehicle(depot, loco_id);
            if (!AIVehicle.IsValidVehicle(train)) { AILog.Warning("[Rail] Locomotive purchase failed at endpoint " + tr + "."); break; }
            this.RecordBuildStep(job_id, { kind = "vehicle", vehicle_id = train });
            local wagon_count = 0;
            for (local w = 0; w < 4; w++) {
                local wagon = AIVehicle.BuildVehicle(depot, wagon_id);
                if (!AIVehicle.IsValidVehicle(wagon)) break;
                if (!AIVehicle.RefitVehicle(wagon, cargo_id) || !AIVehicle.MoveWagon(wagon, 0, train, wagon_count - 1)) {
                    AIVehicle.SellVehicle(wagon);
                    continue;
                }
                wagon_count++;
            }
            if (wagon_count == 0 ||
                !AIOrder.AppendOrder(train, origin_tile, origin_order_flags) ||
                !AIOrder.AppendOrder(train, destination_tile, destination_order_flags) ||
                !AIVehicle.StartStopVehicle(train)) {
                AILog.Warning("[Rail] Train failed consist/order/start validation at endpoint " + tr + ".");
                if (AIVehicle.GetNumWagons(train) > 0) AIVehicle.SellWagonChain(train, 0);
                AIVehicle.SellVehicle(train);
                continue;
            }
            launched++;
            launched_vehicles.append(train);
        }
        local route_registered = false;
        if (this.company_state != null) {
            local station_a = AIStation.GetStationID(st_a.tile);
            local station_b = AIStation.GetStationID(st_b.tile);
            if (AIStation.IsValidStation(station_a) && AIStation.IsValidStation(station_b)) {
                local route_id = this.company_state.RegisterRoute("rail", origin_ref, destination_ref,
                    [station_a, station_b], launched_vehicles, 2);
                if (route_id != null) {
                    route_registered = true;
                    this.company_state.SetRouteStatus(route_id, launched == 2 ? "operational" : "needs_attention");
                }
            } else {
                AILog.Warning("[Rail] Infrastructure exists but station IDs could not be verified; route registry skipped.");
            }
        }
        local fully_commissioned = (launched == 2 && (this.company_state == null || route_registered));
        if (launched != 2) {
            AILog.Warning("[Rail] Infrastructure was built, but only " + launched +
                " of 2 required corridor trains entered service. Route recorded for attention; duplicate expansion suppressed.");
        } else if (this.company_state != null && !route_registered) {
            AILog.Warning("[Rail] Both shuttles launched, but the route could not be registered; recovery record retained.");
        } else {
            AILog.Info("[Rail] Both directional corridor shuttles launched on " + st_a.label + " <-> " + st_b.label + ".");
        }
        if (job_id != null) {
            this.company_state.CompleteConstruction(job_id, fully_commissioned,
                fully_commissioned ? "Both corridor shuttles commissioned and route registered." :
                    "Infrastructure built but paired train service or route registration is incomplete.",
                null);
        }
        return true;
    }

    function RecordBuildStep(job_id, step) {
        if (job_id == null || this.company_state == null) return true;
        return this.company_state.RecordConstructionStep(job_id, step);
    }

    function BuildTrackedRail(from, tile, to, job_id) {
        if (AIRail.AreTilesConnected(from, tile, to)) {
            // Never silently route over another company's railway. Even if a
            // pathfinder returns an existing connection, this builder only
            // reuses track owned by this company; shared-track rights are not
            // assumed by the route planner.
            if (AITile.GetOwner(tile) != this.company_id) {
                AILog.Warning("[Rail] Existing connected track is not company-owned; rejecting this route segment.");
                return false;
            }
            return true;
        }
        if (!AIRail.BuildRail(from, tile, to)) return false;
        this.RecordBuildStep(job_id, { kind = "rail", from = from, tile = tile, to = to });
        return true;
    }

    function BuildRailInfrastructure(candidate, job_id = null) {
        local st_a = candidate.st_a;
        local st_b = candidate.st_b;
        if (!AIRail.BuildRailStation(st_a.tile, st_a.dir, st_a.num_plat, st_a.plat_len, AIStation.STATION_NEW)) {
            AILog.Warning("[Rail] Origin station build failed: " + AIError.GetLastErrorString()); return false;
        }
        this.RecordBuildStep(job_id, { kind = "station", tile = st_a.tile, tile2 = st_a.tile2 });
        if (!AIRail.BuildRailStation(st_b.tile, st_b.dir, st_b.num_plat, st_b.plat_len, AIStation.STATION_NEW)) {
            AILog.Warning("[Rail] Destination station build failed; origin remains for recovery."); return false;
        }
        this.RecordBuildStep(job_id, { kind = "station", tile = st_b.tile, tile2 = st_b.tile2 });

        if (!this.BuildTrackedRail(st_a.prev1, st_a.exit1, st_a.lead1, job_id) ||
            !this.BuildTrackedRail(st_a.prev2, st_a.exit2, st_a.lead2, job_id) ||
            !this.BuildTrackedRail(st_b.prev1, st_b.exit1, st_b.lead1, job_id) ||
            !this.BuildTrackedRail(st_b.prev2, st_b.exit2, st_b.lead2, job_id)) {
            AILog.Warning("[Rail] Station throat construction failed."); return false;
        }
        if (!this.LayPathWithSignals(candidate.path1, st_a.exit1, st_b.exit1, true, job_id) ||
            !this.LayPathWithSignals(candidate.path2, st_b.exit2, st_a.exit2, true, job_id)) {
            AILog.Warning("[Rail] Track, bridge, tunnel or signal placement failed."); return false;
        }

        // One depot per corridor gives each shuttle a deterministic platform.
        if (!AIRail.BuildRailDepot(st_a.depot, st_a.exit1)) {
            AILog.Warning("[Rail] Origin depot build failed."); return false;
        }
        this.RecordBuildStep(job_id, { kind = "depot", tile = st_a.depot });
        if (!this.BuildTrackedRail(st_a.depot, st_a.exit1, st_a.prev1, job_id) ||
            !this.BuildTrackedRail(st_a.depot, st_a.exit1, st_a.lead1, job_id)) {
            AILog.Warning("[Rail] Origin depot connection failed."); return false;
        }

        if (!AIRail.BuildRailDepot(st_b.depot2, st_b.exit2)) {
            AILog.Warning("[Rail] Destination depot build failed."); return false;
        }
        this.RecordBuildStep(job_id, { kind = "depot", tile = st_b.depot2 });
        if (!this.BuildTrackedRail(st_b.depot2, st_b.exit2, st_b.prev2, job_id) ||
            !this.BuildTrackedRail(st_b.depot2, st_b.exit2, st_b.lead2, job_id)) {
            AILog.Warning("[Rail] Destination depot connection failed."); return false;
        }
        return true;
    }

    function RollbackConstruction(job_id) {
        if (this.company_state == null) return false;
        local job = this.company_state.GetConstructionJob(job_id);
        if (job == null || !("built" in job) || typeof(job.built) != "array") return false;
        local succeeded = true;

        for (local i = job.built.len() - 1; i >= 0; i--) {
            local step = job.built[i];
            if (typeof(step) != "table" || !("kind" in step)) continue;
            local removed = true;
            if (step.kind == "signal") {
                if (AIRail.GetSignalType(step.tile, step.front) != AIRail.SIGNALTYPE_NONE)
                    removed = AIRail.RemoveSignal(step.tile, step.front);
            } else if (step.kind == "rail") {
                if (AIRail.AreTilesConnected(step.from, step.tile, step.to))
                    removed = AIRail.RemoveRail(step.from, step.tile, step.to);
            } else if (step.kind == "bridge") {
                if (AIBridge.IsBridgeTile(step.tile)) removed = AIBridge.RemoveBridge(step.tile);
            } else if (step.kind == "tunnel") {
                if (AITunnel.IsTunnelTile(step.tile)) removed = AITunnel.RemoveTunnel(step.tile);
            } else if (step.kind == "depot") {
                if (AIRail.IsRailDepotTile(step.tile)) removed = AIRail.RemoveRailDepot(step.tile);
            } else if (step.kind == "vehicle") {
                if (AIVehicle.IsValidVehicle(step.vehicle_id)) {
                    if (AIVehicle.IsInDepot(step.vehicle_id)) {
                        if (AIVehicle.GetNumWagons(step.vehicle_id) > 0)
                            AIVehicle.SellWagonChain(step.vehicle_id, 0);
                        removed = AIVehicle.SellVehicle(step.vehicle_id);
                    } else {
                        removed = false;
                    }
                }
            } else if (step.kind == "station") {
                if (AIRail.IsRailStationTile(step.tile))
                    removed = AIRail.RemoveRailStationTileRectangle(step.tile, step.tile2, false);
            }
            if (!removed) {
                succeeded = false;
                AILog.Warning("[Rail Recovery] Could not roll back " + step.kind + " at tile " +
                    (("tile" in step) ? step.tile : -1) + ".");
            }
        }
        return succeeded;
    }

    function TestRailInfrastructure(candidate) {
        local valid = false;
        local estimated_cost = 0;
        {
            local test_mode = AITestMode();
            local accounting = AIAccounting();
            valid = this.BuildRailInfrastructure(candidate);
            estimated_cost = accounting.GetCosts();
        }
        if (!valid) return null;
        return { cost = estimated_cost };
    }

    function GetPathTiles(path) {
        local tiles = [];
        local node = path;
        while (node != null) {
            tiles.append(node.GetTile());
            node = node.GetParent();
        }
        return tiles;
    }

    function FindRailPath(start_lead, start_exit, end_lead, end_exit, ignored_tiles) {
        local pf = RailPathFinder();
        pf.cost.turn = 180;
        pf.cost.slope = 250;
        pf.cost.bridge_per_tile = 200;
        pf.cost.tunnel_per_tile = 180;
        pf.cost.coast = 80;
        pf.cost.max_bridge_length = 10;
        pf.cost.max_tunnel_length = 12;
        pf.InitializePath([[start_lead, start_exit]], [[end_lead, end_exit]], ignored_tiles);

        local path = false;
        local iter = 18000;
        while (path == false && iter > 0) {
            path = pf.FindPath(300);
            iter -= 300;
        }
        return path;
    }

    function LayPathWithSignals(path, start_exit_tile, end_exit_tile, place_signals, job_id = null) {
        local nodes = [];
        local cur = path;
        while (cur != null) {
            nodes.append(cur.GetTile());
            cur = cur.GetParent();
        }
        nodes.reverse();

        local seq = [start_exit_tile];
        foreach (n in nodes) {
            if (seq[seq.len() - 1] != n) seq.append(n);
        }
        if (seq[seq.len() - 1] != end_exit_tile) seq.append(end_exit_tile);

        for (local i = 1; i < seq.len() - 1; i++) {
            local prev = seq[i - 1];
            local curr = seq[i];
            local next = seq[i + 1];

            if (AIMap.DistanceManhattan(prev, curr) == 1 && AIMap.DistanceManhattan(curr, next) == 1) {
                if (!this.BuildTrackedRail(prev, curr, next, job_id)) return false;

                if (place_signals && (i % 6 == 0) && !AIRail.IsRailStationTile(curr) &&
                    !AIBridge.IsBridgeTile(curr) && !AITunnel.IsTunnelTile(curr) &&
                    AIRail.GetSignalType(curr, next) == AIRail.SIGNALTYPE_NONE) {
                    if (!AIRail.BuildSignal(curr, next, AIRail.SIGNALTYPE_PBS)) return false;
                    this.RecordBuildStep(job_id, { kind = "signal", tile = curr, front = next });
                }
            } else if (AIMap.DistanceManhattan(curr, next) > 1) {
                if (!AIBridge.IsBridgeTile(curr) && !AITunnel.IsTunnelTile(curr)) {
                    if (AITunnel.GetOtherTunnelEnd(curr) == next) {
                        if (!AITunnel.BuildTunnel(AIVehicle.VT_RAIL, curr)) return false;
                        this.RecordBuildStep(job_id, { kind = "tunnel", tile = curr });
                    } else {
                        local bridges = AIBridgeList_Length(AIMap.DistanceManhattan(curr, next) + 1);
                        bridges.Valuate(AIBridge.GetMaxSpeed);
                        bridges.Sort(AIList.SORT_BY_VALUE, false);
                        if (bridges.IsEmpty() || !AIBridge.BuildBridge(AIVehicle.VT_RAIL, bridges.Begin(), curr, next)) return false;
                        this.RecordBuildStep(job_id, { kind = "bridge", tile = curr });
                    }
                }
            }
        }
        return true;
    }

    // Gather several valid station footprints and orientations. The route planner
    // evaluates complete pairs instead of accepting the first locally valid site.
    function FindStationSiteCandidates(center_tile, target_tile, cargo_id, is_producer, required_town_id, max_candidates = 4) {
        local found = [];
        local cx = AIMap.GetTileX(center_tile);
        local cy = AIMap.GetTileY(center_tile);
        local tx = AIMap.GetTileX(target_tile);
        local ty = AIMap.GetTileY(target_tile);
        local cov = AIStation.GetCoverageRadius(AIStation.STATION_TRAIN);
        local dirs = [
            { label = "East",  dx = 1,  dy = 0, score = (tx - cx) },
            { label = "West",  dx = -1, dy = 0, score = (cx - tx) },
            { label = "South", dx = 0,  dy = 1, score = (ty - cy) },
            { label = "North", dx = 0,  dy = -1, score = (cy - ty) }
        ];
        dirs.sort(function(a, b) { if (b.score > a.score) return 1; if (b.score < a.score) return -1; return 0; });

        for (local r = 2; r <= 9 && found.len() < max_candidates; r++) {
            for (local x = cx - r; x <= cx + r && found.len() < max_candidates; x++) {
                for (local y = cy - r; y <= cy + r && found.len() < max_candidates; y++) {
                    local base_tile = AIMap.GetTileIndex(x, y);
                    if (!AIMap.IsValidTile(base_tile)) continue;
                    if (required_town_id != null && AITile.GetClosestTown(base_tile) != required_town_id) continue;
                    foreach (d in dirs) {
                        local site = this.TryBuildSiteAt(x, y, d, cargo_id, is_producer, cov);
                        if (site != null) {
                            local duplicate = false;
                            foreach (existing in found) if (existing.tile == site.tile && existing.dir == site.dir) duplicate = true;
                            if (!duplicate) found.append(site);
                            if (found.len() >= max_candidates) break;
                        }
                    }
                }
            }
        }
        return found;
    }

    function FindBestStationSite(center_tile, target_tile, cargo_id, is_producer, required_town_id) {
        local candidates = this.FindStationSiteCandidates(center_tile, target_tile, cargo_id, is_producer, required_town_id, 1);
        return candidates.len() == 0 ? null : candidates[0];
    }

    function TryBuildSiteAt(x, y, d, cargo_id, is_producer, cov) {
        // Along-platform step (dx, dy) and across-platform step (px, py)
        local is_x = (d.dx != 0);
        local dir = is_x ? AIRail.RAILTRACK_NE_SW : AIRail.RAILTRACK_NW_SE;
        local px = is_x ? 0 : 1;
        local py = is_x ? 1 : 0;

        // Station top-left tile must always be the minimum (x, y) corner of the 2x3 platform block
        local start_x = (d.dx == -1) ? (x - 2) : x;
        local start_y = (d.dy == -1) ? (y - 2) : y;
        local st_tile = AIMap.GetTileIndex(start_x, start_y);
        if (!AIMap.IsValidTile(st_tile)) return null;
        local st_tile2 = AIMap.GetTileIndex(start_x + (is_x ? 2 : 1), start_y + (is_x ? 1 : 2));
        if (!AIMap.IsValidTile(st_tile2)) return null;

        // Check all 5 tiles along exit direction (3 station + exit + lead) across 2 platforms
        for (local step = 0; step < 5; step++) {
            for (local plat = 0; plat < 2; plat++) {
                local tx = x + (d.dx * step) + (px * plat);
                local ty = y + (d.dy * step) + (py * plat);
                local t = AIMap.GetTileIndex(tx, ty);
                if (!AIMap.IsValidTile(t) || !AITile.IsBuildable(t) || AITile.GetSlope(t) != AITile.SLOPE_FLAT) {
                    return null;
                }
            }
        }

        // Check depot tile adjacent to exit1 on the outside (-px, -py)
        local exit1_x = x + (d.dx * 3);
        local exit1_y = y + (d.dy * 3);
        local dep_x = exit1_x - px;
        local dep_y = exit1_y - py;
        local dep = AIMap.GetTileIndex(dep_x, dep_y);
        if (!AIMap.IsValidTile(dep) || !AITile.IsBuildable(dep) || AITile.GetSlope(dep) != AITile.SLOPE_FLAT) {
            return null;
        }
        // Second depot is placed outside platform 2, on the opposite side.
        local dep2 = AIMap.GetTileIndex(exit1_x + (px * 2), exit1_y + (py * 2));
        if (!AIMap.IsValidTile(dep2) || !AITile.IsBuildable(dep2) || AITile.GetSlope(dep2) != AITile.SLOPE_FLAT) {
            return null;
        }

        local w = is_x ? 3 : 2;
        local h = is_x ? 2 : 3;
        // GetCargoProduction counts producers in the catchment area; it is
        // not an acceptance score. A single industry is a valid producer, so
        // requiring 8 here silently rejects almost every freight origin.
        // Acceptance uses the documented 8-unit minimum.
        local val = is_producer ? AITile.GetCargoProduction(st_tile, cargo_id, w, h, cov)
                                : AITile.GetCargoAcceptance(st_tile, cargo_id, w, h, cov);
        if (is_producer ? val < 1 : val < 8) return null;

        return {
            label = d.label,
            dir = dir,
            num_plat = 2,
            plat_len = 3,
            tile = st_tile,
            tile2 = st_tile2,
            prev1 = AIMap.GetTileIndex(x + (d.dx * 2), y + (d.dy * 2)),
            exit1 = AIMap.GetTileIndex(exit1_x, exit1_y),
            lead1 = AIMap.GetTileIndex(x + (d.dx * 4), y + (d.dy * 4)),
            prev2 = AIMap.GetTileIndex(x + (d.dx * 2) + px, y + (d.dy * 2) + py),
            exit2 = AIMap.GetTileIndex(exit1_x + px, exit1_y + py),
            lead2 = AIMap.GetTileIndex(x + (d.dx * 4) + px, y + (d.dy * 4) + py),
            depot = dep,
            depot2 = dep2
        };
    }

    function GetPassengerCargoID() {
        local cargos = AICargoList();
        cargos.Valuate(AICargo.HasCargoClass, AICargo.CC_PASSENGERS);
        cargos.KeepValue(1);
        return cargos.IsEmpty() ? null : cargos.Begin();
    }

    function GetBestLocomotive(rail_type) {
        local engines = AIEngineList(AIVehicle.VT_RAIL);
        engines.Valuate(AIEngine.IsWagon);
        engines.KeepValue(0);
        engines.Valuate(AIEngine.CanRunOnRail, rail_type);
        engines.KeepValue(1);
        engines.Valuate(AIEngine.GetPower);
        engines.Sort(AIList.SORT_BY_VALUE, false);
        return engines.IsEmpty() ? null : engines.Begin();
    }

    function GetBestWagon(cargo_id, rail_type) {
        local engines = AIEngineList(AIVehicle.VT_RAIL);
        engines.Valuate(AIEngine.IsWagon);
        engines.KeepValue(1);
        engines.Valuate(AIEngine.CanRunOnRail, rail_type);
        engines.KeepValue(1);
        engines.Valuate(AIEngine.CanRefitCargo, cargo_id);
        engines.KeepValue(1);
        engines.Valuate(AIEngine.GetCapacity);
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
