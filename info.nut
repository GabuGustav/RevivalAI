class RevivalAI extends AIInfo {
    function GetAuthor()      { return "MonopolyDev"; }
    function GetName()        { return "Revival AI"; }
    function GetDescription() { return "Adaptive AI: avoids players by default, piggybacks hubs, and retaliates if provoked."; }
    function GetVersion()     { return 1; }
    function GetDate()        { return "2026-12-11"; }
    function CreateInstance() { return "RevivalAI"; }
    function GetShortName()   { return "RVAI"; }
    function GetAPIVersion()  { return "16"; }
    function UseAsRandomAI()  { return true; }

    function GetSettings() {
        AddSetting({
            name = "aggression_mode",
            description = "Default stance (0=Avoid, 1=Piggyback, 2=Sabotage)",
            easy_value = 0,
            medium_value = 0,
            hard_value = 2,
            custom_value = 0,
            min_value = 0,
            max_value = 2,
            step_size = 1,
            flags = AIInfo.CONFIG_INGAME
        });
        AddSetting({
            name = "retaliation_radius",
            description = "Tile radius around Revival AI stations that triggers retaliation",
            easy_value = 12,
            medium_value = 8,
            hard_value = 5,
            custom_value = 8,
            min_value = 2,
            max_value = 20,
            step_size = 1,
            flags = AIInfo.CONFIG_INGAME
        });
    }
}

RegisterAI(RevivalAI());
