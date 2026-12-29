--!nonstrict
-- ZombVIes smoke test.
--
-- PURPOSE OF THIS FILE
--   Answers one question before anyone plays: can this PC run the mod? It checks that VISE
--   runs Luau, that the player can be read, and that every game call the mod needs exists.
--
-- READ-ONLY: it never spawns, moves or changes anything.
--
-- HOW TO USE IT
--   Put it in VISE's scripts folder, load into free roam and look at the top-left corner:
--   three PASS lines are what you want. The same lines go to vise.log, starting with
--   "zv_smoke:". Remove the file afterwards.

-- Every native the real mod calls. A name missing in the game would break the mod.
-- Keep this in step with zombvies.luau when you add a native there.
local NEEDED = {
    "ANIMSCENE::_IS_CUTSCENE_PLAYING",
    "CAMERA::GET_GAMEPLAY_CAM_ROT",
    "CAMERA::IS_SCREEN_FADED_OUT",
    "CLOCK::GET_CLOCK_HOURS",
    "CLOCK::GET_CLOCK_MINUTES",
    "CLOCK::GET_CLOCK_SECONDS",
    "CLOCK::PAUSE_CLOCK",
    "CLOCK::SET_CLOCK_TIME",
    "CLOCK::_IS_CLOCK_PAUSED",
    "DLC::GET_IS_LOADING_SCREEN_ACTIVE",
    "ENTITY::DELETE_ENTITY",
    "ENTITY::DOES_ENTITY_EXIST",
    "ENTITY::GET_ENTITY_COORDS",
    "ENTITY::GET_ENTITY_HEADING",
    "ENTITY::GET_ENTITY_MODEL",
    "ENTITY::HAS_ENTITY_CLEAR_LOS_TO_COORD",
    "ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY",
    "ENTITY::IS_ENTITY_A_MISSION_ENTITY",
    "ENTITY::IS_ENTITY_DEAD",
    "ENTITY::SET_ENTITY_ALPHA",
    "ENTITY::SET_ENTITY_AS_MISSION_ENTITY",
    "ENTITY::SET_ENTITY_HEALTH",
    "ENTITY::SET_ENTITY_VISIBLE",
    "FIRE::STOP_ENTITY_FIRE",
    "LAW::_SUPPRESS_WITNESSES_FOR_PED",
    "MISC::GET_GAME_TIMER",
    "MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD", -- used through the world_nav library
    "PED::DELETE_PED",
    "PED::IS_PED_FLEEING",
    "PED::IS_PED_IN_ANY_VEHICLE",
    "PED::IS_PED_RAGDOLL",
    "PED::RESET_AI_MELEE_WEAPON_DAMAGE_MODIFIER",
    "PED::SET_AI_MELEE_WEAPON_DAMAGE_MODIFIER",
    "PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS",
    "PED::SET_PED_COMBAT_ATTRIBUTES",
    "PED::SET_PED_DENSITY_MULTIPLIER_THIS_FRAME",
    "PED::SET_PED_KEEP_TASK",
    "PED::SET_PED_MAX_MOVE_BLEND_RATIO",
    "PED::SET_SCENARIO_PED_DENSITY_MULTIPLIER_THIS_FRAME",
    "PED::_CLEAR_PED_MAX_MOVE_BLEND_RATIO",
    "PED::_SET_WANDERING_PED_DENSITY_MULTIPLIER_THIS_FRAME",
    "PLAYER::CLEAR_PLAYER_WANTED_LEVEL",
    "PLAYER::GET_MAX_WANTED_LEVEL",
    "PLAYER::GET_PLAYERS_LAST_VEHICLE",
    "PLAYER::GET_PLAYER_WANTED_LEVEL",
    "PLAYER::PLAYER_PED_ID",
    "PLAYER::SET_MAX_WANTED_LEVEL",
    "PLAYER::SET_POLICE_IGNORE_PLAYER",
    "PLAYER::_GET_CURRENT_PLAYER_ID",
    "PLAYER::_GET_STORY_CHARACTER_TEMPERAMENT_CONDITION",
    "PLAYER::_GET_STORY_CHARACTER_TEMPERAMENT_VALUE",
    "PLAYER::_SET_STORY_CHARACTER_TEMPERAMENT_CONDITION",
    "PLAYER::_SET_STORY_CHARACTER_TEMPERAMENT_VALUE",
    "STREAMING::HAS_MODEL_LOADED",
    "STREAMING::IS_MODEL_A_PED",
    "STREAMING::IS_MODEL_A_VEHICLE",
    "STREAMING::IS_MODEL_VALID",
    "STREAMING::REQUEST_MODEL",
    "STREAMING::SET_MODEL_AS_NO_LONGER_NEEDED",
    "TASK::TASK_COMBAT_PED",
    "TASK::TASK_FLEE_PED",
    "TASK::TASK_GO_STRAIGHT_TO_COORD",
    "TASK::TASK_GO_TO_ENTITY",
    "TASK::TASK_LEAVE_ANY_VEHICLE",
    "VEHICLE::GET_PED_IN_VEHICLE_SEAT",
    "VEHICLE::GET_VEHICLE_ENGINE_HEALTH",
    "VEHICLE::GET_VEHICLE_NUMBER_OF_PASSENGERS",
    "VEHICLE::IS_THIS_MODEL_A_BOAT",
    "VEHICLE::IS_THIS_MODEL_A_TRAIN",
    "VEHICLE::IS_VEHICLE_SEAT_FREE",
    "VEHICLE::SET_VEHICLE_DENSITY_MULTIPLIER_THIS_FRAME",
    "VEHICLE::SET_VEHICLE_DIRT_LEVEL",
    "VEHICLE::SET_VEHICLE_DOORS_LOCKED",
    "VEHICLE::SET_VEHICLE_ENGINE_HEALTH",
    "VEHICLE::SET_VEHICLE_PETROL_TANK_HEALTH",
    "VEHICLE::SET_VEHICLE_UNDRIVEABLE",
    "VEHICLE::_SET_VEHICLE_DENSITY_MULTIPLIER_ON_ROADS_THIS_FRAME",
    "VISE::_ADD_CASH",
    "VISE::_BANK_CREDIT",
    "VISE::_CREATE_PED_TRACKED",
    "VISE::_CREATE_RELEASE",
    "VISE::_CREATE_RESULT",
    "VISE::_CREATE_VEHICLE_TRACKED",
    "VISE::_GET_BANK_BALANCE",
}

local PED_MODELS = {
    "ag_beuz_m_00", -- "Beat 'Em Up: Zombie (Male)" in Kerosene's list
    "ag_beuz_m_01",
    "ag_beuz_f_00",
    "a_m_x_aa_junkie_mixed_mixed_low_00",
    "a_f_x_aa_junkie_mixed_mixed_low_00",
    "a_m_x_aa_homelesseccentric_mixed_mixed_low_00",
}

local CAR_MODELS = { "emperor", "intruder", "impaler5", "feroci" }

local lines = { "ZombVIes smoke test: script loaded, waiting for the game" }
local finished = false
local wait_left = 0.0

local function say(text)
    table.insert(lines, text)
    vise.log("zv_smoke: " .. text)
end

local function check_models(kind, models, is_kind_native)
    local good, bad = {}, {}
    for _, name in ipairs(models) do
        local hash = vise.mm3_64(name)
        local ok_valid, valid = pcall(vise.native.call, "STREAMING::IS_MODEL_VALID", "u64->b", hash)
        local ok_kind, is_kind = pcall(vise.native.call, is_kind_native, "u64->b", hash)
        if ok_valid and valid and ok_kind and is_kind then
            table.insert(good, name)
        else
            table.insert(bad, name)
        end
    end
    say(kind .. " models found: " .. (#good > 0 and table.concat(good, ", ") or "NONE"))
    if #bad > 0 then
        say(kind .. " models missing: " .. table.concat(bad, ", "))
    end
end

local version = vise.version()
vise.log(string.format(
    "zv_smoke: loaded, VISE %s, ABI %s.%s",
    tostring(version.version), tostring(version.abi_major), tostring(version.abi_minor)
))

vise.on_tick(function(dt)
    if finished then
        return
    end
    wait_left = wait_left - dt
    if wait_left > 0 then
        return
    end
    wait_left = 1.0
    if not vise.native.available() then
        return
    end

    local ok_ped, ped = pcall(vise.native.call, "PLAYER::PLAYER_PED_ID", "->h")
    if not ok_ped or not vise.native.handle_valid(ped) then
        return
    end
    local ok_pos, x, y, z = pcall(vise.native.call, "ENTITY::GET_ENTITY_COORDS", "h,b->v3", ped, true)
    if not ok_pos or (x == 0 and y == 0 and z == 0) then
        return
    end

    finished = true
    lines = {}
    say(string.format("PASS: VISE %s runs Luau and calls the game", tostring(version.version)))
    say(string.format("PASS: player at %.1f, %.1f, %.1f", x, y, z))

    local missing = {}
    for _, name in ipairs(NEEDED) do
        local ok, hash = pcall(vise.native.resolve, name)
        if not ok or hash == nil then
            table.insert(missing, name)
        end
    end
    if #missing == 0 then
        say(string.format("PASS: all %d game calls the mod needs are available", #NEEDED))
    else
        say(string.format("FAIL: %d game calls missing", #missing))
        for i = 1, math.min(#missing, 6) do
            say("  missing " .. missing[i])
        end
    end

    check_models("ped", PED_MODELS, "STREAMING::IS_MODEL_A_PED")
    check_models("car", CAR_MODELS, "STREAMING::IS_MODEL_A_VEHICLE")
end)

-- HUD callbacks may not call natives: this only draws the cached lines.
vise.ui.on_hud(function()
    vise.ui.draw_rect(20, 20, 820, 16 + #lines * 20, 0.03, 0.05, 0.03, 0.8, 6.0)
    for i, text in ipairs(lines) do
        vise.ui.draw_text(32, 8 + i * 20, text, 0.8, 1.0, 0.6, 1.0)
    end
end)
