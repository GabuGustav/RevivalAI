/*
 * RevivalAI company-state foundation.
 * Persisted identifiers are reconciled against live company-owned AI lists.
 */
class RevivalCompanyState {
    company_id = null;
    next_route_id = 1;
    next_job_id = 1;
    routes = [];
    known_stations = [];
    known_vehicles = [];
    pending_jobs = [];
    failed_jobs = [];

    constructor(comp_id) { this.company_id = comp_id; }

    function Save() {
        return {
            schema = 1,
            next_route_id = this.next_route_id,
            next_job_id = this.next_job_id,
            routes = this.routes,
            known_stations = this.known_stations,
            known_vehicles = this.known_vehicles,
            pending_jobs = this.pending_jobs,
            failed_jobs = this.failed_jobs
        };
    }

    function Load(data) {
        if (data == null || typeof(data) != "table") return;
        if ("schema" in data && typeof(data.schema) == "integer" && data.schema > 1) {
            AILog.Warning("[State] Save data uses a newer schema; retaining safe defaults.");
            return;
        }
        if ("next_route_id" in data && typeof(data.next_route_id) == "integer" && data.next_route_id > 0) this.next_route_id = data.next_route_id;
        if ("next_job_id" in data && typeof(data.next_job_id) == "integer" && data.next_job_id > 0) this.next_job_id = data.next_job_id;
        if ("routes" in data && typeof(data.routes) == "array") this.routes = data.routes;
        if ("known_stations" in data && typeof(data.known_stations) == "array") this.known_stations = data.known_stations;
        if ("known_vehicles" in data && typeof(data.known_vehicles) == "array") this.known_vehicles = data.known_vehicles;
        if ("pending_jobs" in data && typeof(data.pending_jobs) == "array") this.pending_jobs = data.pending_jobs;
        if ("failed_jobs" in data && typeof(data.failed_jobs) == "array") this.failed_jobs = data.failed_jobs;
    }

    function ReconcileInventory() {
        local stations = AIStationList(AIStation.STATION_ANY);
        local vehicles = AIVehicleList();
        local live_stations = [];
        local live_vehicles = [];
        foreach (station_id, _ in stations) live_stations.append(station_id);
        foreach (vehicle_id, _ in vehicles) live_vehicles.append(vehicle_id);
        this.known_stations = live_stations;
        this.known_vehicles = live_vehicles;

        foreach (route in this.routes) {
            if (typeof(route) != "table" || !("status" in route) || route.status != "operational") continue;
            local missing_asset = false;
            if ("stations" in route && typeof(route.stations) == "array") {
                foreach (station_id in route.stations) {
                    if (!this.Contains(live_stations, station_id)) {
                        missing_asset = true;
                        break;
                    }
                }
            }
            if (!missing_asset && "vehicles" in route && typeof(route.vehicles) == "array") {
                foreach (vehicle_id in route.vehicles) {
                    if (!this.Contains(live_vehicles, vehicle_id)) {
                        missing_asset = true;
                        break;
                    }
                }
            }
            if (missing_asset) {
                route.status = "needs_attention";
                AILog.Warning("[State] Route " + route.id + " references missing infrastructure or vehicles.");
            }
        }
    }

    function RegisterRoute(mode, origin, destination, station_ids, vehicle_ids) {
        if (typeof(station_ids) != "array" || typeof(vehicle_ids) != "array") return null;
        local route_id = this.next_route_id++;
        this.routes.append({
            id = route_id, mode = mode, origin = origin, destination = destination,
            stations = station_ids, vehicles = vehicle_ids, status = "unverified", profit_last_year = 0
        });
        return route_id;
    }

    function SetRouteStatus(route_id, status) {
        foreach (route in this.routes) {
            if (typeof(route) != "table" || !("id" in route) || route.id != route_id) continue;
            route.status = status;
            return true;
        }
        return false;
    }

    function BeginConstruction(job_type, origin, destination) {
        local job_id = this.next_job_id++;
        this.pending_jobs.append({ id = job_id, type = job_type, origin = origin, destination = destination });
        return job_id;
    }

    function CompleteConstruction(job_id, succeeded, reason) {
        for (local i = 0; i < this.pending_jobs.len(); i++) {
            local job = this.pending_jobs[i];
            if (typeof(job) != "table" || !("id" in job) || job.id != job_id) continue;
            this.pending_jobs.remove(i);
            if (!succeeded) {
                this.failed_jobs.append({
                    id = job_id, type = job.type, origin = job.origin,
                    destination = job.destination, reason = reason
                });
                while (this.failed_jobs.len() > 32) this.failed_jobs.remove(0);
            }
            return true;
        }
        return false;
    }

    function Contains(values, wanted) {
        foreach (value in values) if (value == wanted) return true;
        return false;
    }
}
