/*
 * Live fleet inventory baseline. Profit-aware replacement is deferred until
 * vehicle performance has a reliable sampling window.
 */
class RevivalFleetManager {
    company_id = null;
    road_count = 0; rail_count = 0; air_count = 0; total_count = 0;
    constructor(comp_id) { this.company_id = comp_id; }
    function Refresh() {
        this.road_count = AIVehicleList(AIVehicle.VT_ROAD).Count();
        this.rail_count = AIVehicleList(AIVehicle.VT_RAIL).Count();
        this.air_count = AIVehicleList(AIVehicle.VT_AIR).Count();
        this.total_count = this.road_count + this.rail_count + this.air_count;
    }
    function GetTotalCount() { return this.total_count; }
    function GetRoadCount() { return this.road_count; }
    function GetRailCount() { return this.rail_count; }
    function GetAirCount() { return this.air_count; }
}
