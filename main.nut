import("pathfinder.road", "RoadPathFinder", 4);
import("pathfinder.rail", "RailPathFinder", 1);
require("builder.nut");
require("rail_planner.nut");
require("rail_builder.nut");
require("air_builder.nut");
require("company_state.nut");
require("economic_manager.nut");
require("market_analyzer.nut");
require("strategy_manager.nut");
require("route_manager.nut");
require("fleet_manager.nut");

class RevivalAI extends AIController {
    company_id = null; hq_town_id = null; provoked_companies = {};
    builder = null; rail_builder = null; air_builder = null; state = null;
    economy = null; market = null; strategy = null; routes = null; fleet = null;
    airport_built = false;
    strategy_cycles = 0;

    constructor() {
        this.company_id = AICompany.ResolveCompanyID(AICompany.COMPANY_SELF);
        this.state = RevivalCompanyState(this.company_id);
        this.builder = RouteBuilder(this.company_id, this.state);
        this.rail_builder = RailBuilder(this.company_id, this.state);
        this.air_builder = AirBuilder(this.company_id, this.state);
        this.economy = RevivalEconomicManager(this.company_id);
        this.market = RevivalMarketAnalyzer(this.company_id);
        this.strategy = RevivalStrategyManager();
        this.routes = RevivalRouteManager(this.state);
        this.fleet = RevivalFleetManager(this.company_id);
    }

    function Save() {
        return { hq = this.hq_town_id, provoked = this.provoked_companies, air = this.airport_built, state = this.state.Save() };
    }
    function Load(version, data) {
        if (data == null) return;
        if ("hq" in data) this.hq_town_id = data.hq;
        if ("provoked" in data && typeof(data.provoked) == "table") this.provoked_companies = data.provoked;
        if ("air" in data) this.airport_built = data.air;
        if ("state" in data) this.state.Load(data.state);
    }

    function Start() {
        AICompany.SetName("Revival Logistics");
        AICompany.SetAutoRenewStatus(true);
        AICompany.SetAutoRenewMonths(-6);
        AICompany.SetAutoRenewMoney(100000);
        this.PickAndBuildHQ();
        this.state.AuditInterruptedConstruction();
        this.routes.Audit();
        AILog.Info("[Startup] RevivalAI v3 online.");
        while (true) {
            this.economy.ManageLiquidity(750000, 8000000, 4500000);
            if (this.hq_town_id == null || !AITown.IsValidTown(this.hq_town_id)) this.PickAndBuildHQ();
            this.ScanForProvocations();
            this.ExecuteStrategy();
            this.routes.Audit();
            this.air_builder.ManageUnprofitableRoutes(this.state);
            this.fleet.Refresh();
            this.Sleep(100);
        }
    }

    function PickAndBuildHQ() {
        if (this.hq_town_id != null && AITown.IsValidTown(this.hq_town_id)) return true;
        local towns = AITownList();
        if (towns.IsEmpty()) { this.hq_town_id = null; AILog.Warning("[HQ] No towns available; retrying later."); return false; }
        towns.Valuate(AITown.GetPopulation);
        towns.Sort(AIList.SORT_BY_VALUE, false);
        foreach (town_id, pop in towns) {
            if (pop < 700) continue;
            local loc = AITown.GetLocation(town_id);
            if (this.builder.IsAreaOccupied(loc, 14)) continue;
            local cx = AIMap.GetTileX(loc), cy = AIMap.GetTileY(loc);
            for (local radius = 0; radius <= 6; radius++) {
                for (local x = cx - radius; x <= cx + radius; x++) {
                    for (local y = cy - radius; y <= cy + radius; y++) {
                        local tile = AIMap.GetTileIndex(x, y);
                        if (!AIMap.IsValidTile(tile) || !AITile.IsBuildable(tile)) continue;
                        if (AICompany.BuildCompanyHQ(tile)) {
                            this.hq_town_id = town_id;
                            AILog.Info("[HQ] Established HQ in " + AITown.GetName(town_id) + " (population " + pop + ").");
                            return true;
                        }
                    }
                }
            }
        }
        this.hq_town_id = null;
        AILog.Warning("[HQ] No suitable HQ site found; will retry.");
        return false;
    }

    function ScanForProvocations() {
        local radius = AIController.GetSetting("retaliation_radius");
        local detected = {};
        local stations = AIStationList(AIStation.STATION_ANY);
        foreach (station_id, _ in stations) {
            local loc = AIStation.GetLocation(station_id);
            local sx = AIMap.GetTileX(loc), sy = AIMap.GetTileY(loc);
            for (local x = sx - radius; x <= sx + radius; x++) {
                for (local y = sy - radius; y <= sy + radius; y++) {
                    local tile = AIMap.GetTileIndex(x, y);
                    if (!AIMap.IsValidTile(tile) || !AITile.IsStationTile(tile)) continue;
                    local owner = AITile.GetOwner(tile);
                    if (owner == this.company_id || owner == AICompany.COMPANY_INVALID) continue;
                    if (!(owner in detected)) {
                        detected[owner] <- true;
                        if (!(owner in this.provoked_companies)) AILog.Warning("[Strategy] Rival station detected: " + AICompany.GetName(owner));
                    }
                }
            }
        }
        // Provocations are live detections, not permanent grudges.
        this.provoked_companies = detected;
    }

    function ExecuteStrategy() {
        if (this.hq_town_id == null || !AITown.IsValidTown(this.hq_town_id)) return;
        local mode = AIController.GetSetting("aggression_mode");
        local action = this.strategy.ChooseAction(mode, this.provoked_companies.len());
        this.strategy_cycles++;
        if ((this.strategy_cycles % 100) == 0) {
            local cash = this.economy.GetBalance();
            local loan = this.economy.GetLoan();
            local stations_now = AIStationList(AIStation.STATION_ANY).Count();
            AILog.Info("[Strategy] Heartbeat: action=" + action +
                ", cash=" + cash + ", loan=" + loan +
                ", stations=" + stations_now +
                ", fleet=" + this.fleet.GetTotalCount() +
                ", fleet_profit_last_year=" + this.fleet.GetProfitLastYear() +
                ", unprofitable_vehicles=" + this.fleet.GetUnprofitableCount() +
                ", road=" + (AIController.GetSetting("use_road") != 0 ? "enabled" : "disabled") +
                ", air=" + (AIController.GetSetting("use_air") != 0 ? "enabled" : "disabled") +
                ", rail=" + (AIController.GetSetting("use_rail") != 0 ? "enabled" : "disabled") +
                ", bus_budget=" + (this.economy.CanInvest(1200000, 600000) ? "ready" : "blocked") +
                ", airport_budget=" + (this.economy.CanInvest(3500000, 1500000) ? "ready" : "blocked") +
                ", passenger_rail_budget=" + (this.economy.CanInvest(3000000, 1500000) ? "ready" : "blocked") +
                ", freight_rail_budget=" + (this.economy.CanInvest(4000000, 1500000) ? "ready" : "blocked") + ".");
        }
        if (action == "retaliate") { this.RunRetaliation(); return; }
        if (action == "piggyback") { this.RunPiggyback(); return; }

        // A loss-making service must not freeze every transport mode.
        // Expansion decisions are made per mode/route; rail and road may still
        // be profitable even while an aircraft is temporarily loss-making.

        local balance = this.economy.GetBalance();
        if (AIController.GetSetting("use_rail") != 0)
            this.rail_builder.UpgradeNetworkIfFeasible(balance);

        local station_count = AIStationList(AIStation.STATION_ANY).Count();
        if (AIController.GetSetting("use_road") != 0 &&
            station_count < 4 && this.economy.CanInvest(1200000, 600000)) {
            if (this.builder.BuildHQTownBusNetwork(this.hq_town_id)) return;
        }

        if (AIController.GetSetting("use_air") != 0 && !this.airport_built &&
            this.economy.CanInvest(3500000, 1500000)) {
            if (this.air_builder.BuildAirportPair(this.hq_town_id, mode != 2)) {
                this.airport_built = true;
                return;
            }
        }

        // Rail planning is expensive; run a deliberate opportunity scan
        // periodically instead of repeating a full pathfinder search every tick.
        if (AIController.GetSetting("use_rail") != 0 && (this.strategy_cycles % 30) == 0) {
            AILog.Info("[Rail] Scheduled opportunity scan. Passenger budget=" +
                (this.economy.CanInvest(3000000, 1500000) ? "ready" : "blocked") +
                "; freight budget=" +
                (this.economy.CanInvest(4000000, 1500000) ? "ready" : "blocked") + ".");
            if (this.economy.CanInvest(3000000, 1500000) &&
                this.rail_builder.BuildTownToTownPassengerRail(this.hq_town_id, mode != 2)) return;
            if (this.economy.CanInvest(4000000, 1500000))
                this.rail_builder.BuildFreightRailRoute(mode != 2);
        }
    }

    function RunPiggyback() {
        if (AIController.GetSetting("use_road") == 0) return;
        local town_id = this.market.FindBestPiggybackTown(this.hq_town_id);
        if (town_id != null && this.economy.CanInvest(1200000, 600000)) this.builder.BuildPiggybackBusRoute(town_id);
    }

    function RunRetaliation() {
        if (this.provoked_companies.len() == 0) return;
        local towns = AITownList();
        towns.Valuate(AITown.GetPopulation);
        towns.Sort(AIList.SORT_BY_VALUE, false);
        towns.KeepTop(30);
        foreach (rival_id, _ in this.provoked_companies) {
            foreach (town_id, pop in towns) {
                if (this.builder.FindRivalStationInTown(town_id, rival_id) == null) continue;
                if (AITown.IsActionAvailable(town_id, AITown.TOWN_ACTION_BUY_RIGHTS) &&
                    AITown.PerformTownAction(town_id, AITown.TOWN_ACTION_BUY_RIGHTS))
                    AILog.Warning("[Strategy] Acquired exclusive transport rights in " + AITown.GetName(town_id) + ".");
                if (AITown.IsActionAvailable(town_id, AITown.TOWN_ACTION_ADVERTISE_LARGE))
                    AITown.PerformTownAction(town_id, AITown.TOWN_ACTION_ADVERTISE_LARGE);
                if (AIController.GetSetting("use_road") != 0 &&
                    this.economy.CanInvest(1200000, 600000)) this.builder.BuildPiggybackBusRoute(town_id);
                return;
            }
        }
    }
}
