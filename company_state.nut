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
            if (typeof(route) != "table" || !("status" in route) || route.status != "operational" && route.status != "needs_attention") continue;
            local missing_asset = false;
            if (!("stations" in route) || typeof(route.stations) != "array" || route.stations.len() < 2) {
                missing_asset = true;
            } else {
                foreach (station_id in route.stations) {
                    if (!this.Contains(live_stations, station_id)) {
                        missing_asset = true;
                        break;
                    }
                }
            }

            // Rebuild vehicle membership from the route's two station orders.
            // This also follows automatic vehicle renewal, which can replace IDs.
            if (!missing_asset) {
                local first_station_vehicles = AIVehicleList_Station(route.stations[0]);
                local second_station_vehicles = AIVehicleList_Station(route.stations[1]);
                first_station_vehicles.KeepList(second_station_vehicles);
                local route_vehicles = [];
                foreach (vehicle_id, _ in first_station_vehicles) {
                    if (AIVehicle.IsValidVehicle(vehicle_id) && AIVehicle.IsPrimaryVehicle(vehicle_id))
                        route_vehicles.append(vehicle_id);
                }
                local expected_vehicles = ("expected_vehicles" in route && typeof(route.expected_vehicles) == "integer")
                    ? route.expected_vehicles : 1;
                if (route_vehicles.len() < expected_vehicles) {
                    missing_asset = true;
                } else {
                    route.vehicles = route_vehicles;
                }
            }

            if (missing_asset) {
                if (route.status != "needs_attention")
                    AILog.Warning("[State] Route " + route.id + " lost a station or active service vehicle.");
                route.status = "needs_attention";
            } else {
                route.status = "operational";
            }
        }
    }

    function RegisterRoute(mode, origin, destination, station_ids, vehicle_ids, expected_vehicles = 1) {
        if (typeof(station_ids) != "array" || typeof(vehicle_ids) != "array") return null;
        local route_id = this.next_route_id++;
        this.routes.append({
            id = route_id, mode = mode, origin = origin, destination = destination,
            stations = station_ids, vehicles = vehicle_ids, expected_vehicles = expected_vehicles,
            status = "unverified", profit_last_year = 0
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

    function BeginConstruction(job_type, origin, destination, plan = null) {
        local job_id = this.next_job_id++;
        this.pending_jobs.append({
            id = job_id, type = job_type, origin = origin, destination = destination,
            phase = "building_infrastructure", plan = plan, built = []
        });
        return job_id;
    }

    function GetConstructionJob(job_id) {
        foreach (job in this.pending_jobs) {
            if (typeof(job) == "table" && "id" in job && job.id == job_id) return job;
        }
        return null;
    }

    function SetConstructionPhase(job_id, phase) {
        local job = this.GetConstructionJob(job_id);
        if (job == null) return false;
        job.phase = phase;
        return true;
    }

    function RecordConstructionStep(job_id, step) {
        local job = this.GetConstructionJob(job_id);
        if (job == null || typeof(step) != "table") return false;
        if (!("built" in job) || typeof(job.built) != "array") job.built <- [];
        job.built.append(step);
        return true;
    }

    function CompleteConstruction(job_id, succeeded, reason, rollback_succeeded = null) {
        for (local i = 0; i < this.pending_jobs.len(); i++) {
            local job = this.pending_jobs[i];
            if (typeof(job) != "table" || !("id" in job) || job.id != job_id) continue;
            this.pending_jobs.remove(i);
            if (!succeeded) {
                this.failed_jobs.append({
                    id = job_id, type = job.type, origin = job.origin,
                    destination = job.destination, phase = ("phase" in job) ? job.phase : "unknown",
                    plan = ("plan" in job) ? job.plan : null,
                    built = ("built" in job && typeof(job.built) == "array") ? job.built : [],
                    reason = reason, rollback_succeeded = rollback_succeeded
                });
                while (this.failed_jobs.len() > 32) this.failed_jobs.remove(0);
            }
            return true;
        }
        return false;
    }

    function AuditInterruptedConstruction() {
        local interrupted = this.pending_jobs.len();
        foreach (job in this.pending_jobs) {
            if (typeof(job) != "table" || !("id" in job)) continue;
            this.failed_jobs.append({
                id = job.id, type = ("type" in job) ? job.type : "unknown",
                origin = ("origin" in job) ? job.origin : null,
                destination = ("destination" in job) ? job.destination : null,
                phase = ("phase" in job) ? job.phase : "unknown",
                plan = ("plan" in job) ? job.plan : null,
                built = ("built" in job && typeof(job.built) == "array") ? job.built : [],
                reason = "AI restarted while construction was in progress; inspect the recorded build steps.",
                rollback_succeeded = null
            });
        }
        this.pending_jobs = [];
        while (this.failed_jobs.len() > 32) this.failed_jobs.remove(0);
        if (interrupted > 0)
            AILog.Warning("[Recovery] " + interrupted + " interrupted construction job(s) recorded for manual recovery.");
        return interrupted;
    }

    function Contains(values, wanted) {
        foreach (value in values) if (value == wanted) return true;
        return false;
    }
}
