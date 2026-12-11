class RevivalAI extends AIInfo {
    function GetAuthor()      { return "MonopolyDev"; }
    function GetName()        { return "Revival AI"; }
    function GetDescription() { return "Adaptive transport AI with persistent company state, conservative finance and competitor-aware expansion."; }
    function GetVersion()     { return 3; }
    function GetDate()        { return "2026-12-11"; }
    function CreateInstance() { return "RevivalAI"; }
    function GetShortName()   { return "RVAI"; }
    function GetAPIVersion()  { return "16"; }
    function UseAsRandomAI()  { return true; }
    function GetSettings() {
        AddSetting({
            name = "aggression_mode",
            description = "Stance (0=Avoid, 1=Piggyback, 2=Aggressive retaliation)",
            easy_value = 0, medium_value = 0, hard_value = 2, custom_value = 0,
            min_value = 0, max_value = 2, step_size = 1, flags = AIInfo.CONFIG_INGAME
        });
        AddSetting({
            name = "use_road",
            description = "Allow passenger and feeder bus construction",
            easy_value = 1, medium_value = 1, hard_value = 1, custom_value = 1,
            min_value = 0, max_value = 1, step_size = 1, flags = AIInfo.CONFIG_INGAME
        });
        AddSetting({
            name = "use_air",
            description = "Allow airport and aircraft construction",
            easy_value = 1, medium_value = 1, hard_value = 1, custom_value = 1,
            min_value = 0, max_value = 1, step_size = 1, flags = AIInfo.CONFIG_INGAME
        });
        AddSetting({
            name = "use_rail",
            description = "Allow passenger and freight railway construction",
            easy_value = 1, medium_value = 1, hard_value = 1, custom_value = 1,
            min_value = 0, max_value = 1, step_size = 1, flags = AIInfo.CONFIG_INGAME
        });
        AddSetting({
            name = "retaliation_radius",
            description = "Tile radius around RevivalAI stations used for rival detection",
            easy_value = 12, medium_value = 8, hard_value = 5, custom_value = 8,
            min_value = 2, max_value = 20, step_size = 1, flags = AIInfo.CONFIG_INGAME
        });
    }
}
RegisterAI(RevivalAI());
