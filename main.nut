import("pathfinder.road", "RoadPathFinder", 4);
import("pathfinder.rail", "RailPathFinder", 1);
require("builder.nut");
require("rail_builder.nut");
require("air_builder.nut");

class RevivalAI extends AIController {
    company_id = null;
    hq_town_id = null;
    provoked_companies = {};
    builder = null;
    rail_builder = null;
    air_builder = null;
    airport_built = false;

    constructor() {
        this.company_id = AICompany.ResolveCompanyID(AICompany.COMPANY_SELF);
        this.builder = RouteBuilder(this.company_id);
        this.rail_builder = RailBuilder(this.company_id);
        this.air_builder = AirBuilder(this.company_id);
    }

    function Save() {
        return { hq = this.hq_town_id, provoked = this.provoked_companies, air = this.airport_built };
    }

    function Load(version, data) {
        if (data != null) {
            if ("hq" in data) this.hq_town_id = data.hq;
            if ("provoked" in data) this.provoked_companies = data.provoked;
            if ("air" in data) this.airport_built = data.air;
        }
    }

    function Start() {
        AICompany.SetName("Revival Logistics");
        AICompany.SetAutoRenewStatus(true);
        AICompany.SetAutoRenewMonths(-6);
        AICompany.SetAutoRenewMoney(100000);

        this.PickAndBuildHQ();
        AILog.Info("Revival AI v4.0 online! Double-Track Signals + Rail Upgrades + Airport active. HQ: " + AITown.GetName(this.hq_town_id));

        while (true) {
            this.ManageFinances(4500000);
            this.ScanForProvocations();
            this.ExecuteStrategy();
            this.Sleep(100);
        }
    }

    function PickAndBuildHQ() {
        if (this.hq_town_id != null && AITown.IsValidTown(this.hq_town_id)) return;

        local towns = AITownList();
        towns.Valuate(AITown.GetPopulation);
        towns.KeepAboveValue(700);
        towns.Sort(AIList.SORT_BY_VALUE, false);

        foreach (town_id, pop in towns) {
            local loc = AITown.GetLocation(town_id);
            if (!this.builder.IsAreaOccupied(loc, 14)) {
                this.hq_town_id = town_id;
                local cx = AIMap.GetTileX(loc);
                local cy = AIMap.GetTileY(loc);
                for (local x = cx - 5; x <= cx + 5; x++) {
                    for (local y = cy - 5; y <= cy + 5; y++) {
                        local t = AIMap.GetTileIndex(x, y);
                        if (AIMap.IsValidTile(t) && AICompany.BuildCompanyHQ(t)) {
                            AILog.Info("[HQ] Established Company HQ in " + AITown.GetName(town_id) + " (Pop: " + pop + ")");
                            return;
                        }
                    }
                }
                return;
            }
        }
        this.hq_town_id = towns.Begin();
    }

    function ManageFinances(target_cash) {
        local balance = AICompany.GetBankBalance(this.company_id);
        local loan = AICompany.GetLoanAmount();
        local interval = AICompany.GetLoanInterval();

        if (balance < target_cash && loan < 8000000 && loan < AICompany.GetMaxLoanAmount()) {
            local needed = ((target_cash - balance) / interval + 1) * interval;
            local new_loan = loan + needed;
            if (new_loan > 8000000) new_loan = 8000000;
            AICompany.SetLoanAmount(new_loan);
        }

        if (loan > 0 && balance > (target_cash + 1500000)) {
            local repayable = ((balance - target_cash - 1000000) / interval) * interval;
            if (repayable > loan) repayable = loan;
            if (repayable > 0) {
                AICompany.SetLoanAmount(loan - repayable);
                AILog.Info("[Finance] Repaid " + repayable + " debt to save interest.");
            }
        }
    }

    function ScanForProvocations() {
        local radius = AIController.GetSetting("retaliation_radius");
        local my_stations = AIStationList(AIStation.STATION_ANY);

        foreach (station_id, _ in my_stations) {
            local loc = AIStation.GetLocation(station_id);
            local sx = AIMap.GetTileX(loc);
            local sy = AIMap.GetTileY(loc);

            for (local x = sx - radius; x <= sx + radius; x++) {
                for (local y = sy - radius; y <= sy + radius; y++) {
                    local tile = AIMap.GetTileIndex(x, y);
                    if (!AIMap.IsValidTile(tile)) continue;
                    local owner = AITile.GetOwner(tile);

                    if (owner != this.company_id && owner != AICompany.COMPANY_INVALID && AITile.IsStationTile(tile)) {
                        if (!(owner in this.provoked_companies)) {
                            this.provoked_companies[owner] <- true;
                            AILog.Warning("[ALERT] " + AICompany.GetName(owner) + " encroached near our station! Triggering RETALIATION.");
                        }
                    }
                }
            }
        }
    }

    function ExecuteStrategy() {
        local mode = AIController.GetSetting("aggression_mode");
        local balance = AICompany.GetBankBalance(this.company_id);

        if (this.provoked_companies.len() > 0 || mode == 2) {
            this.RunRetaliation();
            return;
        }
        if (mode == 1) {
            this.RunPiggyback();
            return;
        }

        // Upgrade cheap track to Electric / High-Speed Rail once rich (> £15M)
        this.rail_builder.UpgradeNetworkIfFeasible(balance);

        local my_stations = AIStationList(AIStation.STATION_ANY);

        // 1. Grow HQ town with local bus grid
        if (my_stations.Count() < 4) {
            if (this.builder.BuildHQTownBusNetwork(this.hq_town_id)) return;
        }

        // 2. Build Regional Airport from HQ town to a distant uncontested city
        if (!this.airport_built && balance > 2500000) {
            if (this.air_builder.BuildAirportPair(this.hq_town_id, true)) {
                this.airport_built = true;
                return;
            }
        }

        // 3. Build Signaled Double-Track Express Passenger Railway from HQ town
        if (balance > 2000000) {
            if (this.rail_builder.BuildTownToTownPassengerRail(this.hq_town_id, true)) return;
        }

        // 4. Expand into Signaled Double-Track Freight Rail
        if (balance > 2500000) {
            this.rail_builder.BuildFreightRailRoute(true);
        }
    }

    function RunPiggyback() {
        local towns = AITownList();
        towns.Valuate(AITown.GetPopulation);
        towns.Sort(AIList.SORT_BY_VALUE, false);
        towns.KeepTop(15);

        foreach (town_id, pop in towns) {
            if (pop < 700) continue;
            if (this.builder.BuildPiggybackBusRoute(town_id)) return;
        }
    }

    function RunRetaliation() {
        this.ManageFinances(6500000);
        local towns = AITownList();
        towns.Valuate(AITown.GetPopulation);
        towns.Sort(AIList.SORT_BY_VALUE, false);
        towns.KeepTop(15);

        foreach (town_id, pop in towns) {
            local loc = AITown.GetLocation(town_id);
            if (this.builder.IsAreaOccupied(loc, 10)) {
                if (AITown.IsActionAvailable(town_id, AITown.TOWN_ACTION_BUY_RIGHTS)) {
                    if (AITown.PerformTownAction(town_id, AITown.TOWN_ACTION_BUY_RIGHTS)) {
                        AILog.Warning("[SABOTAGE] Bought EXCLUSIVE TRANSPORT RIGHTS in " + AITown.GetName(town_id) + "!");
                    }
                }
                if (AITown.IsActionAvailable(town_id, AITown.TOWN_ACTION_ADVERTISE_LARGE)) {
                    AITown.PerformTownAction(town_id, AITown.TOWN_ACTION_ADVERTISE_LARGE);
                }
                this.builder.BuildPiggybackBusRoute(town_id);
                return;
            }
        }
    }
}
