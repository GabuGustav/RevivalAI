/*
 * Route lifecycle coordinator. Builders will register operational routes only
 * after they expose verified station and vehicle identifiers.
 */
class RevivalRouteManager {
    state = null;
    constructor(company_state) { this.state = company_state; }
    function Audit() { this.state.ReconcileInventory(); }
    function GetRouteCount(status) {
        local count = 0;
        foreach (route in this.state.routes)
            if (typeof(route) == "table" && "status" in route && route.status == status) count++;
        return count;
    }
    function GetOperationalRouteCount() { return this.GetRouteCount("operational"); }
}
