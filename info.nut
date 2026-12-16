class IdleBotInfo extends GSInfo {
    function GetAuthor()      { return "Player"; }
    function GetName()        { return "Idle Company Bot"; }
    function GetDescription() { return "Vehicle-limit aware, profit-gated ROI builder, GSNews alerts, 10k town growth, and fleet manager."; }
    function GetVersion()     { return 10; }
    function GetDate()        { return "2026-12-14"; }
    function CreateInstance() { return "IdleBot"; }
    function GetShortName()   { return "IDLB"; }
    function GetAPIVersion()  { return "14"; }

    function GetSettings() {
        AddSetting({ name = "min_cash_reserve", description = "Minimum cash reserve (in thousands)", easy_value = 250, medium_value = 250, hard_value = 250, custom_value = 250, flags = CONFIG_INGAME, min_value = 50, max_value = 5000, step_size = 50 });
        AddSetting({ name = "cargo_scale_thresh", description = "Station cargo waiting to buy clone", easy_value = 250, medium_value = 250, hard_value = 250, custom_value = 250, flags = CONFIG_INGAME, min_value = 50, max_value = 2000, step_size = 50 });
        AddSetting({ name = "target_station_rating", description = "Target station rating % (stops over-saturation)", easy_value = 72, medium_value = 72, hard_value = 72, custom_value = 72, flags = CONFIG_INGAME, min_value = 50, max_value = 95, step_size = 5 });
        AddSetting({ name = "max_veh_per_route", description = "Max vehicles allowed per shared route", easy_value = 8, medium_value = 8, hard_value = 8, custom_value = 8, flags = CONFIG_INGAME, min_value = 1, max_value = 50, step_size = 1 });
        AddSetting({ name = "max_stations_per_town", description = "Max stations per town before pruning excess", easy_value = 3, medium_value = 3, hard_value = 3, custom_value = 3, flags = CONFIG_INGAME, min_value = 1, max_value = 10, step_size = 1 });
        AddSetting({ name = "bus_min_spacing", description = "Minimum tile spacing between road vehicles", easy_value = 12, medium_value = 12, hard_value = 12, custom_value = 12, flags = CONFIG_INGAME, min_value = 0, max_value = 50, step_size = 2 });
        AddSetting({ name = "upgrade_mode", description = "Vehicle upgrade priority", easy_value = 0, medium_value = 0, hard_value = 0, custom_value = 0, flags = CONFIG_INGAME, min_value = 0, max_value = 1 });
        AddLabels("upgrade_mode", { _0 = "Max Speed (Express)", _1 = "Max Capacity (Freight)" });
        AddSetting({ name = "autobuy_rail", description = "Auto-buy/clone Trains for your existing rail stations", easy_value = 1, medium_value = 1, hard_value = 1, custom_value = 1, flags = CONFIG_INGAME | CONFIG_BOOLEAN });
        AddSetting({ name = "autobuy_road", description = "Auto-buy/clone Road Vehicles", easy_value = 1, medium_value = 1, hard_value = 1, custom_value = 1, flags = CONFIG_INGAME | CONFIG_BOOLEAN });
        AddSetting({ name = "autobuy_water", description = "Auto-buy/clone Ships", easy_value = 1, medium_value = 1, hard_value = 1, custom_value = 1, flags = CONFIG_INGAME | CONFIG_BOOLEAN });
        AddSetting({ name = "autobuy_air", description = "Auto-buy/clone Aircraft", easy_value = 1, medium_value = 1, hard_value = 1, custom_value = 1, flags = CONFIG_INGAME | CONFIG_BOOLEAN });
        AddSetting({ name = "allow_expansion", description = "Grow towns to 10k & compete with rivals (no exclusive rights)", easy_value = 1, medium_value = 1, hard_value = 1, custom_value = 1, flags = CONFIG_INGAME | CONFIG_BOOLEAN });
        AddSetting({ name = "allow_cargo_expansion", description = "Auto-build industry truck routes + send GSNews alerts", easy_value = 1, medium_value = 1, hard_value = 1, custom_value = 1, flags = CONFIG_INGAME | CONFIG_BOOLEAN });
        AddSetting({ name = "allow_air_expansion", description = "Auto-build 9x11 airports + feeder buses (ROI-gated)", easy_value = 1, medium_value = 1, hard_value = 1, custom_value = 1, flags = CONFIG_INGAME | CONFIG_BOOLEAN });
        AddSetting({ name = "max_payback_years", description = "Max payback period for new routes (years)", easy_value = 4, medium_value = 4, hard_value = 4, custom_value = 4, flags = CONFIG_INGAME, min_value = 2, max_value = 5, step_size = 1 });
    }
}
RegisterGS(IdleBotInfo());
