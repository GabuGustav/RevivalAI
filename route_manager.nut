/*
 * Route lifecycle coordinator. Builders register a route only after stations,
 * primary vehicles, orders and startup have been checked.
 */
class RevivalRouteManager {
    state = null;
    constructor(company_state) { this.state = company_state; }

    function Audit() {
        this.state.ReconcileInventory();
        foreach (route in this.state.routes) {
            if (typeof(route) != "table" || !("vehicles" in route) || typeof(route.vehicles) != "array") continue;
            local profit = 0;
            local sampled = false;
            foreach (vehicle_id in route.vehicles) {
                if (!AIVehicle.IsValidVehicle(vehicle_id) || !AIVehicle.IsPrimaryVehicle(vehicle_id)) continue;
                profit += AIVehicle.GetProfitLastYear(vehicle_id);
                sampled = true;
            }
            if (route.mode == "air" && "stations" in route && typeof(route.stations) == "array") {
                // Vehicle profit excludes airport infrastructure maintenance.
                // Include both endpoints so air-route profitability reflects
                // the fixed annual cost of keeping the airport pair open.
                foreach (station_id in route.stations) {
                    if (!AIStation.IsValidStation(station_id)) continue;
                    local airport_tile = AIStation.GetLocation(station_id);
                    if (!AITile.IsStationTile(airport_tile)) continue;
                    local airport_type = AIAirport.GetAirportType(airport_tile);
                    if (AIAirport.IsAirportInformationAvailable(airport_type))
                        profit -= AIAirport.GetMonthlyMaintenanceCost(airport_type) * 12;
                }
                sampled = true;
            }
            if (sampled) route.profit_last_year = profit;
        }
    }

    function GetRouteCount(status) {
        local count = 0;
        foreach (route in this.state.routes) {
            if (typeof(route) == "table" && "status" in route && route.status == status) count++;
        }
        return count;
    }

    function GetOperationalRouteCount() { return this.GetRouteCount("operational"); }
}
