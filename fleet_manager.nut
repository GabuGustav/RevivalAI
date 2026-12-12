/*
 * Live fleet inventory and previous-year performance summary.
 * Counts include primary vehicles only, not individual rail wagons.
 */
class RevivalFleetManager {
    company_id = null;
    road_count = 0;
    rail_count = 0;
    air_count = 0;
    total_count = 0;
    profit_last_year = 0;
    unprofitable_count = 0;

    constructor(comp_id) { this.company_id = comp_id; }

    function Refresh() {
        this.road_count = 0;
        this.rail_count = 0;
        this.air_count = 0;
        this.total_count = 0;
        this.profit_last_year = 0;
        this.unprofitable_count = 0;
        local vehicles = AIVehicleList();
        foreach (vehicle_id, _ in vehicles) {
            if (!AIVehicle.IsPrimaryVehicle(vehicle_id)) continue;
            local vehicle_type = AIVehicle.GetVehicleType(vehicle_id);
            if (vehicle_type == AIVehicle.VT_ROAD) this.road_count++;
            else if (vehicle_type == AIVehicle.VT_RAIL) this.rail_count++;
            else if (vehicle_type == AIVehicle.VT_AIR) this.air_count++;
            this.total_count++;
            local profit = AIVehicle.GetProfitLastYear(vehicle_id);
            this.profit_last_year += profit;
            if (profit < 0) this.unprofitable_count++;
        }
    }

    function GetTotalCount() { return this.total_count; }
    function GetRoadCount() { return this.road_count; }
    function GetRailCount() { return this.rail_count; }
    function GetAirCount() { return this.air_count; }
    function GetProfitLastYear() { return this.profit_last_year; }
    function GetUnprofitableCount() { return this.unprofitable_count; }
}
