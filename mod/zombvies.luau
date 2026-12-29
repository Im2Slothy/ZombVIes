--!nonstrict
-- ZombVIes: zombie survival for GTA VI story mode.
--
-- PURPOSE OF THIS FILE
--   The whole mod. It is one script on purpose: VISE loads every .luau file in its scripts
--   folder as a mod of its own, so a single file is the easiest thing to install and share.
--   The only other file it needs is zombvies/siren.wav, next to it.
--
-- PLAYING
--   Stand on foot in the middle of a street, face along it, press F9.
--     F9         start / stop
--     Shift+F9   restart from round one
--     Space / A  tap to break out of a grab
--   Also in the VISE menu: Extensions & Custom Menus -> ZombVIes.
--
-- WHAT HAPPENS IN A ROUND
--   idle -> loading -> grace -> playing -> dying -> respawn -> loading -> ...
--                                 |  ^
--                                 v  |
--                                cleared (all infected down: the next round, same street)
--
--   loading  models are being streamed in
--   grace    infected and wrecks appear, nobody can bite yet
--   playing  bites count; the third one kills the player
--   dying    the player is down, the street is about to be cleaned up
--   respawn  the game's own hospital sequence; waits until the player is on foot again
--
--   One infected goes: chase -> windup ("MOVE!") -> hold ("GRABBED!") -> bite -> recover.
--   Stepping back in the windup dodges it. Tapping in the hold breaks free.
--
-- HOW THE CODE IS LAID OUT (top to bottom)
--   CONFIG       every number worth tuning
--   State        all of the mod's variables; the HUD gets plain copies in `hud`
--   Helpers      try() and ask(), the only two ways this file calls the game
--   Spawning     models, tracked spawns, picking a spot
--   Clock        sunset and traffic density
--   Street       burning cars and fleeing drivers
--   Law & money  no police, criminal profile held, hospital bill paid back
--   Siren        the background sound
--   Rounds       start, stop, clean up
--   Infected     walking, fighting, grabbing, biting
--   Tick         update() runs every game tick and drives everything above
--   Menu, HUD    input and drawing
--
-- RULES THAT KEEP THE GAME FROM CRASHING (please keep them when you change things)
--   * Natives (the game's own functions) are only called from the tick or on_unload, never
--     from the HUD callback.
--   * An entity is deleted once and its handle is then forgotten. A deleted entity's handle
--     still points at freed memory, so even DOES_ENTITY_EXIST on it is unsafe.
--   * A spawn still on its way when a round ends is kept in `orphans` and deleted when it
--     arrives, so Stop never leaves anyone behind.
--   * Street cars belong to the game, which deletes them whenever it likes. They are looked
--     up again on every scan and their handles are never kept from one tick to the next.
--   * Whatever is changed for the round is saved first and given back in stop_mode().
--
-- UNITS ON THIS BUILD (1.0.2.1), WHERE THEY DIFFER FROM GTA V
--   Headings and camera angles are radians. Vehicle health and dirt run from 0 to 1.
--   A handle is a 16-byte string. A native's signature is written "arguments->results":
--   h handle, i32 / u32 / i64 / u64 whole numbers, f32 decimal, b yes/no, v3 three decimals.
--
-- Only syntax that Lua 5.4 and Luau share is used (no `+=`, `continue` or type
-- annotations), so tests/run.lua can run this exact file without the game.

local MenuBridge = require("menu_bridge")
local WorldNav = require("world_nav")
local World = require("world_helpers")

-- Every number worth tuning. Distances are metres, times are seconds of game time.
local CONFIG = {
    infected = 6,
    infected_cap = 8,
    bites_to_die = 3,

    windup_s = 0.45, -- time to step away once one lunges
    lunge_range = 1.3, -- metres, starts the windup
    bite_range = 1.5, -- metres, checked again when the windup ends
    bite_max_dz = 1.2, -- metres of height difference a bite can cover
    protect_s = 1.5, -- after a bite nobody can bite again for this long
    recover_s = 1.0, -- an infected stands still this long after a lunge

    grace_s = 4.0, -- no bites at the start of a round
    settle_s = 4.0, -- alive and in control this long after a respawn
    cleared_s = 6.0, -- pause after the last infected falls

    spawn_min = 20.0,
    spawn_max = 32.0,
    street_spread = 0.45, -- radians either side of the street's direction
    despawn_range = 75.0,
    walk_speed = 1.0, -- move blend ratio: 1 walk, 2 run, 3 sprint
    attack_range = 8.0, -- metres: closer than this they charge and fight
    attack_speed = 2.0,
    punch_damage = 0.25, -- the game's own punches, so that bites stay the real danger

    hold_s = 1.4, -- how long a grab lasts before the bite
    hold_break = 2.6, -- metres: further apart than this and the grab is lost
    taps_to_escape = 5,
    escape_s = 2.0, -- nobody can grab for this long after you break free

    clock_hour = 18,
    clock_minute = 45,

    burn_radius = 45.0, -- empty street cars inside this burn
    burn_max = 12,
    hold_radius = 250.0, -- cars already burning are kept from exploding this far out
    burn_min_dist = 6.0, -- never light one right beside the player
    panic_radius = 60.0, -- drivers inside this flee
    bail_chance = 0.35, -- share of drivers who jump out instead of driving off
    traffic_density = 0.4, -- some traffic keeps arriving to panic

    siren_volume = 0.12, -- 0 to 1

    refund_max = 50000, -- a bigger drop than this is not a hospital bill
}

-- Ordinary people for the first test. Checked in game; ones it rejects are skipped.
local CIVILIAN_MODELS = {
    "a_m_x_aa_junkie_mixed_mixed_low_00",
    "a_f_x_aa_junkie_mixed_mixed_low_00",
    "a_m_x_aa_homelesseccentric_mixed_mixed_low_00",
}
-- The zombies of an in-game arcade machine. Menu toggle; not proven outside the arcade.
local ZOMBIE_MODELS = { "ag_beuz_m_00", "ag_beuz_m_01", "ag_beuz_f_00" }

-- Metres ahead of and to the right of the player at the start, and a turn in radians.
local WRECKS = {
    { model = "emperor", ahead = 14, right = -3.0, turn = 0.5 },
    { model = "intruder", ahead = 23, right = 3.2, turn = -0.9 },
    { model = "impaler5", ahead = -13, right = 3.0, turn = 2.6 },
    { model = "feroci", ahead = -22, right = -3.2, turn = 1.3 },
}

local ZERO64 = "0x0000000000000000"
local ROT_ORDER = 2
local SPAWN_PENDING, SPAWN_READY = 1, 2
local WALLET = 0x96F2DE61 -- PATHSET_PLAYER_CURRENCY
local BURNING = 0.1 -- engine health, 0 to 1: this low burns
local SIREN_FILE = "zombvies/siren.wav"
-- eCombatAttributes: always fight, charge, fight armed people bare-handed, never flee
local FIGHTER = { 7, 16, 23, 43 }

-- State -----------------------------------------------------------------------
-- Keys and menu callbacks only set `request`; the tick acts on it. That keeps every change
-- to the game in one place and out of callbacks where natives are not allowed.

local phase = "idle" -- idle, loading, grace, playing, dying, respawn, cleared
local phase_t = 0.0
local request = nil -- "toggle", "restart" or "stop", set by keys and menu, read by the tick
local use_zombie_models = false

local round = 0
local bites = 0
local protect = 0.0
local missing_t = 0.0
local alive_t = 0.0 -- how long the player has been back on their feet
local death_seen = false

local ped_models, car_models, held_models = {}, {}, {}
-- infected and wrecks: ours and in the world. pending: ordered, not here yet.
-- orphans: ordered by a round that has ended, deleted as soon as they arrive.
local infected, wrecks, pending, orphans = {}, {}, {}, {}
local to_spawn = 0
local wrecks_queued = false
local spawn_wait = 0.0
local spawn_misses = 0

local anchor = nil -- { x, y, z, heading } of the street
local saved_clock = nil
local clock_check = 0.0
local last_timer = nil
local stalled_t = 0.0

local grab = nil -- { z, t, taps } while an infected holds the player
local scan_t = 0.0
local law = nil -- what to give back when the mode stops
local law_t = 0.0
local purse, purse_t = nil, 0.0 -- money while alive
local refund = nil -- money before the last death, until the bill is paid back

local siren_on, siren_id, siren_broken = true, nil, false
local siren_volume = CONFIG.siren_volume

-- Only plain values, so the HUD never needs a native.
local hud = { active = false, line = "", toast = "", toast_t = 0.0, pulse = 0.0, warn = 0.0, bites = 0, round = 0, taps = nil }

-- Helpers -----------------------------------------------------------------------
-- Every native goes through try() or ask(). A native that errors must not end the mod
-- halfway through a round, with the clock frozen and the police switched off.

local function log(text)
    vise.log("zombvies: " .. text)
end

local complained = {}
-- Calls a native. Returns ok, then its results. A native that fails is logged once.
local function try(name, sig, ...)
    local r = { pcall(vise.native.call, name, sig, ...) }
    if not r[1] and not complained[name] then
        complained[name] = true
        log(name .. " failed: " .. string.sub(tostring(r[2]), 1, 160))
    end
    return r[1], r[2], r[3], r[4]
end

-- One result, or `fallback` when the call failed.
local function ask(fallback, name, sig, ...)
    local ok, value = try(name, sig, ...)
    if ok and value ~= nil then
        return value
    end
    return fallback
end

local function toast(text)
    hud.toast, hud.toast_t = text, 5.0
    log(text)
end

local function set_phase(name)
    phase, phase_t = name, 0.0
end

local function position(entity)
    local ok, x, y, z = try("ENTITY::GET_ENTITY_COORDS", "h,b->v3", entity, true)
    if ok then
        return x, y, z
    end
    return nil
end

local function exists(entity)
    return ask(false, "ENTITY::DOES_ENTITY_EXIST", "h->b", entity) == true
end

local function player_handle()
    local ok, ped = try("PLAYER::PLAYER_PED_ID", "->h")
    if ok and vise.native.handle_valid(ped) then
        return ped
    end
    return nil
end

local function is_dead(entity)
    return ask(false, "ENTITY::IS_ENTITY_DEAD", "h->b", entity) == true
end

-- Two 32-bit halves as the 64-bit cell a native reads.
local function cell(low, high)
    return string.format("0x%08X%08X", high, low)
end

local float_bytes = buffer.create(4)
local function float_bits(value)
    buffer.writef32(float_bytes, 0, value)
    return buffer.readu32(float_bytes, 0)
end

-- Deletes an entity this mod made. The caller must drop the handle straight after.
local function delete_owned(kind, entity)
    if not exists(entity) then
        return
    end
    if kind == "car" then
        try("FIRE::STOP_ENTITY_FIRE", "h,b,b->", entity, true, true)
    end
    try("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", entity, true, true)
    local ref = buffer.create(16)
    buffer.writestring(ref, 0, entity)
    if kind == "ped" then
        try("PED::DELETE_PED", "buf->", ref)
    else
        try("ENTITY::DELETE_ENTITY", "buf->", ref)
    end
end

-- Spawning ----------------------------------------------------------------------
-- Spawning takes several ticks: order_spawn() gets a ticket, poll_spawns() asks about it
-- until the entity is there, adopt() then sets it up. VISE's tracked spawns are used because
-- they hand back the exact entity, so nothing the game made can be deleted by mistake.

local function usable_models(names, is_kind)
    local found = {}
    for _, name in ipairs(names) do
        local hash = vise.mm3_64(name)
        if ask(false, "STREAMING::IS_MODEL_VALID", "u64->b", hash)
            and ask(false, is_kind, "u64->b", hash) then
            table.insert(found, { name = name, hash = hash })
        else
            log("the game has no model " .. name)
        end
    end
    return found
end

local function release_models()
    for _, hash in ipairs(held_models) do
        try("STREAMING::SET_MODEL_AS_NO_LONGER_NEEDED", "u64->", hash)
    end
    held_models = {}
end

local function request_models()
    release_models()
    ped_models = usable_models(use_zombie_models and ZOMBIE_MODELS or CIVILIAN_MODELS, "STREAMING::IS_MODEL_A_PED")
    if #ped_models == 0 and use_zombie_models then
        toast("Zombie models unavailable, using civilians")
        ped_models = usable_models(CIVILIAN_MODELS, "STREAMING::IS_MODEL_A_PED")
    end
    local names = {}
    for _, spot in ipairs(WRECKS) do
        table.insert(names, spot.model)
    end
    car_models = usable_models(names, "STREAMING::IS_MODEL_A_VEHICLE")
    for _, list in ipairs({ ped_models, car_models }) do
        for _, model in ipairs(list) do
            try("STREAMING::REQUEST_MODEL", "u64->", model.hash)
            table.insert(held_models, model.hash)
        end
    end
end

local function loaded_only(list)
    local ready = {}
    for _, model in ipairs(list) do
        if ask(false, "STREAMING::HAS_MODEL_LOADED", "u64->b", model.hash) then
            table.insert(ready, model)
        end
    end
    return ready
end

local function order_spawn(kind, hash, x, y, z, heading)
    local native = kind == "ped" and "VISE::_CREATE_PED_TRACKED" or "VISE::_CREATE_VEHICLE_TRACKED"
    local id = ask(0, native, "u64,v3,f32->u32", hash, x, y, z, heading)
    if id == 0 then
        return false
    end
    table.insert(pending, { id = id, kind = kind, age = 0.0 })
    return true
end

-- "wait", "failed", or "ready" with the entity.
local function spawn_result(order)
    local ok, state, entity = try("VISE::_CREATE_RESULT", "u32->i32,h", order.id)
    if ok and state == SPAWN_PENDING then
        return "wait"
    end
    try("VISE::_CREATE_RELEASE", "u32->", order.id)
    if ok and state == SPAWN_READY and vise.native.handle_valid(entity) then
        return "ready", entity
    end
    return "failed"
end

-- Vehicle health runs from 0 to 1 on this build, not 0 to 1000. A dying engine burns until
-- the fire eats the rest of its health and the car explodes, so both values are put back
-- every second: it burns and never gets that far.
local function keep_burning(car)
    try("VEHICLE::SET_VEHICLE_PETROL_TANK_HEALTH", "h,f32->", car, 1.0)
    try("VEHICLE::SET_VEHICLE_ENGINE_HEALTH", "h,f32->", car, BURNING)
    try("VEHICLE::SET_VEHICLE_UNDRIVEABLE", "h,b->", car, true)
end

local function adopt(kind, entity)
    -- Entities made by a script arrive hidden on this build.
    try("ENTITY::SET_ENTITY_VISIBLE", "h,b->", entity, true)
    try("ENTITY::SET_ENTITY_ALPHA", "h,i32,b->", entity, 255, false)
    try("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", entity, true, true)
    if kind == "ped" then
        try("PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b->", entity, true)
        try("PED::SET_PED_KEEP_TASK", "h,b->", entity, true)
        for _, attribute in ipairs(FIGHTER) do
            try("PED::SET_PED_COMBAT_ATTRIBUTES", "h,i32,b->", entity, attribute, true)
        end
        table.insert(infected, {
            ped = entity,
            state = "chase",
            t = 0.0,
            task_wait = #infected * 0.08, -- spreads the retasking over several ticks
            way = 1, -- index into WAYS
            stuck_t = 0.0,
        })
        return
    end
    keep_burning(entity)
    try("VEHICLE::SET_VEHICLE_DOORS_LOCKED", "h,i32->", entity, 2)
    try("VEHICLE::SET_VEHICLE_DIRT_LEVEL", "h,f32->", entity, 1.0)
    table.insert(wrecks, entity)
end

local function poll_spawns(dt)
    for i = #pending, 1, -1 do
        local order = pending[i]
        order.age = order.age + dt
        local result, entity = spawn_result(order)
        if result ~= "wait" then
            table.remove(pending, i)
            if result == "ready" then
                adopt(order.kind, entity)
            elseif order.kind == "ped" then
                to_spawn = to_spawn + 1
                spawn_wait = 1.0
            end
        elseif order.age > 15.0 then
            table.remove(pending, i)
            order.age = 0.0
            table.insert(orphans, order)
            if order.kind == "ped" then
                to_spawn = to_spawn + 1
            end
        end
    end
end

local function poll_orphans()
    for i = #orphans, 1, -1 do
        local result, entity = spawn_result(orphans[i])
        if result ~= "wait" then
            if result == "ready" then
                delete_owned(orphans[i].kind, entity)
            end
            table.remove(orphans, i)
        end
    end
end

local function camera_forward()
    local ok, _, _, yaw = try("CAMERA::GET_GAMEPLAY_CAM_ROT", "i32->v3", ROT_ORDER)
    if not ok or type(yaw) ~= "number" then
        return 0.0, 0.0
    end
    return -math.sin(yaw), math.cos(yaw) -- radians on this build
end

-- One try at a spot up or down the street that the player cannot see.
local function find_spawn_spot(player)
    local heading = anchor.heading + (math.random() * 2 - 1) * CONFIG.street_spread
    if math.random() < 0.5 then
        heading = heading + math.pi
    end
    local dist = CONFIG.spawn_min + math.random() * (CONFIG.spawn_max - CONFIG.spawn_min)
    local dx, dy = -math.sin(heading), math.cos(heading)

    -- After a lot of misses, accept a spot in view so a round can always start.
    if spawn_misses < 40 then
        local cx, cy = camera_forward()
        if dx * cx + dy * cy > 0.5 then
            return nil
        end
    end
    local x, y = player.x + dx * dist, player.y + dy * dist
    local ground, exact = WorldNav.resolve_ground_z(x, y, player.z, player.z)
    if not exact or math.abs(ground - (player.z - 1.0)) > 3.0 then
        return nil -- a roof, a hole, or ground that has not streamed in
    end
    -- A clear line to the player means the spot is on the street, not in a building.
    if spawn_misses < 25 and not ask(true, "ENTITY::HAS_ENTITY_CLEAR_LOS_TO_COORD",
        "h,v3,b,b->b", player.ped, x, y, ground + 1.0, false, false) then
        return nil
    end
    return x, y, ground, heading + math.pi
end

local function spawn_wrecks()
    local ahead_x, ahead_y = -math.sin(anchor.heading), math.cos(anchor.heading)
    local right_x, right_y = math.cos(anchor.heading), math.sin(anchor.heading)
    for i, spot in ipairs(WRECKS) do
        local x = anchor.x + ahead_x * spot.ahead + right_x * spot.right
        local y = anchor.y + ahead_y * spot.ahead + right_y * spot.right
        local ground, exact = WorldNav.resolve_ground_z(x, y, anchor.z, anchor.z)
        if exact and math.abs(ground - (anchor.z - 1.0)) < 3.0 and #car_models > 0 then
            local model = car_models[(i - 1) % #car_models + 1]
            order_spawn("car", model.hash, x, y, ground + 0.5, anchor.heading + spot.turn)
        end
    end
end

local function run_spawner(dt, player)
    spawn_wait = spawn_wait - dt
    if to_spawn <= 0 or spawn_wait > 0 then
        return
    end
    local bodies = #infected
    for _, order in ipairs(pending) do
        if order.kind == "ped" then
            bodies = bodies + 1
        end
    end
    if bodies >= CONFIG.infected_cap then
        return
    end
    local x, y, z, heading = find_spawn_spot(player)
    if x == nil then
        spawn_misses = spawn_misses + 1
        return
    end
    local model = ped_models[math.random(#ped_models)]
    if order_spawn("ped", model.hash, x, y, z + 1.0, heading) then
        to_spawn = to_spawn - 1
        spawn_misses = 0
        spawn_wait = 0.25
    else
        spawn_wait = 1.0
    end
end

-- Clock and streets ---------------------------------------------------------------
-- The clock is checked once a second and paused, so it stays at sunset for the whole run.

local function hold_sunset(dt)
    clock_check = clock_check - dt
    if clock_check > 0 then
        return
    end
    clock_check = 1.0
    if ask(-1, "CLOCK::GET_CLOCK_HOURS", "->i32") ~= CONFIG.clock_hour
        or math.abs(ask(-99, "CLOCK::GET_CLOCK_MINUTES", "->i32") - CONFIG.clock_minute) > 2 then
        try("CLOCK::SET_CLOCK_TIME", "i32,i32,i32,b->", CONFIG.clock_hour, CONFIG.clock_minute, 0, false)
    end
    try("CLOCK::PAUSE_CLOCK", "b->", true)
end

local function save_clock()
    saved_clock = {
        h = ask(12, "CLOCK::GET_CLOCK_HOURS", "->i32"),
        m = ask(0, "CLOCK::GET_CLOCK_MINUTES", "->i32"),
        s = ask(0, "CLOCK::GET_CLOCK_SECONDS", "->i32"),
        paused = ask(false, "CLOCK::_IS_CLOCK_PAUSED", "->b"),
    }
end

local function restore_clock()
    if saved_clock == nil then
        return
    end
    try("CLOCK::SET_CLOCK_TIME", "i32,i32,i32,b->", saved_clock.h, saved_clock.m, saved_clock.s, false)
    try("CLOCK::PAUSE_CLOCK", "b->", saved_clock.paused)
    saved_clock = nil
end

-- These last one frame each, so stopping needs no undo. Parked cars stay.
local function thin_streets()
    try("VEHICLE::SET_VEHICLE_DENSITY_MULTIPLIER_THIS_FRAME", "f32->", CONFIG.traffic_density)
    try("VEHICLE::_SET_VEHICLE_DENSITY_MULTIPLIER_ON_ROADS_THIS_FRAME", "f32->", CONFIG.traffic_density)
    try("PED::SET_PED_DENSITY_MULTIPLIER_THIS_FRAME", "f32->", 0.0)
    try("PED::SET_SCENARIO_PED_DENSITY_MULTIPLIER_THIS_FRAME", "f32->", 0.0)
    try("PED::_SET_WANDERING_PED_DENSITY_MULTIPLIER_THIS_FRAME", "f32->", 0.0)
end

-- Burning cars and fleeing traffic ----------------------------------------------------
-- Once a second every car near the player is looked at. Empty ones burn, drivers panic.
-- A driver who bails out leaves an empty car, which the next scan sets on fire.
-- Nothing is remembered between scans: whether a car already burns is read off the car.

-- The game's own cars near the player, nearest first. Use the list in this tick only.
local function street_cars(x, y, z, radius)
    local mine_x, mine_y = nil, nil -- the player's own car is left alone
    local ok, mine = try("PLAYER::GET_PLAYERS_LAST_VEHICLE", "->h")
    if ok and vise.native.handle_valid(mine) and exists(mine) then
        mine_x, mine_y = position(mine)
    end
    local list = {}
    for _, car in ipairs(World.get_all_vehicles()) do
        local cx, cy, cz = position(car)
        if cx ~= nil and math.abs(cz - z) < 8.0 then
            local dist = WorldNav.dist2d(cx, cy, x, y)
            local is_mine = mine_x ~= nil and WorldNav.dist2d(cx, cy, mine_x, mine_y) < 0.5
            -- Mission entities are the mod's own wrecks and the story's cars.
            if dist <= radius and not is_mine
                and not ask(true, "ENTITY::IS_ENTITY_A_MISSION_ENTITY", "h->b", car) then
                table.insert(list, { car = car, dist = dist })
            end
        end
    end
    table.sort(list, function(a, b) return a.dist < b.dist end)
    return list
end

local function is_burning(car)
    return ask(1.0, "VEHICLE::GET_VEHICLE_ENGINE_HEALTH", "h->f32", car) <= BURNING + 0.05
end

local function on_rails_or_water(car)
    local model = ask(nil, "ENTITY::GET_ENTITY_MODEL", "h->u64", car)
    return model == nil or ask(true, "VEHICLE::IS_THIS_MODEL_A_TRAIN", "u64->b", model)
        or ask(true, "VEHICLE::IS_THIS_MODEL_A_BOAT", "u64->b", model)
end

local function panic_driver(car, player)
    local ok, driver = try("VEHICLE::GET_PED_IN_VEHICLE_SEAT", "h,i32->h", car, -1)
    if not ok or not vise.native.handle_valid(driver) or driver == player.ped or is_dead(driver)
        or ask(true, "ENTITY::IS_ENTITY_A_MISSION_ENTITY", "h->b", driver)
        or ask(true, "PED::IS_PED_FLEEING", "h->b", driver) then
        return
    end
    if math.random() < CONFIG.bail_chance then
        try("TASK::TASK_LEAVE_ANY_VEHICLE", "h,i32,i32->", driver, 0, 0)
    else
        try("TASK::TASK_FLEE_PED", "h,h,i32,u64->", driver, player.ped, 0, ZERO64)
    end
end

-- Runs in every phase, because a burning car left alone for a few seconds explodes.
-- New fires and new panic only happen while a round is on.
local function scan_street(dt, player)
    scan_t = scan_t - dt
    if scan_t > 0 then
        return
    end
    scan_t = 1.0
    for _, wreck in ipairs(wrecks) do
        if exists(wreck) then
            keep_burning(wreck)
        end
    end
    local spread = phase == "grace" or phase == "playing" or phase == "cleared"
    local cold, burning = {}, 0
    for _, near in ipairs(street_cars(player.x, player.y, player.z, CONFIG.hold_radius)) do
        local empty = ask(false, "VEHICLE::IS_VEHICLE_SEAT_FREE", "h,i32->b", near.car, -1)
            and ask(1, "VEHICLE::GET_VEHICLE_NUMBER_OF_PASSENGERS", "h->i32", near.car) == 0
        if not empty then
            if spread and near.dist <= CONFIG.panic_radius then
                panic_driver(near.car, player)
            end
        elseif is_burning(near.car) then
            keep_burning(near.car)
            burning = burning + 1
        elseif spread and near.dist <= CONFIG.burn_radius and near.dist >= CONFIG.burn_min_dist then
            table.insert(cold, near.car)
        end
    end
    local lit = 0
    for _, car in ipairs(cold) do
        if burning + lit >= CONFIG.burn_max then
            break
        end
        if not on_rails_or_water(car) then
            keep_burning(car)
            lit = lit + 1
        end
    end
    if lit > 0 then
        log(string.format("%d street cars set on fire, %d burning", lit, burning + lit))
    end
end

-- Puts out the street cars that are still around, before their tanks can go.
local function douse_street()
    local ped = player_handle()
    if ped == nil then
        return
    end
    local x, y, z = position(ped)
    if x == nil then
        return
    end
    for _, near in ipairs(street_cars(x, y, z, CONFIG.hold_radius)) do
        if is_burning(near.car) then
            try("FIRE::STOP_ENTITY_FIRE", "h,b,b->", near.car, true, true)
            try("VEHICLE::SET_VEHICLE_ENGINE_HEALTH", "h,f32->", near.car, 1.0)
            try("VEHICLE::SET_VEHICLE_UNDRIVEABLE", "h,b->", near.car, false)
        end
    end
end

-- Police, criminal profile and money -------------------------------------------------
-- Playing should cost the player's save nothing. Shooting infected is no crime while this
-- runs, the criminal profile (the game's honor score) cannot drop, and the hospital bill
-- for a death in the mode is paid back. `law` holds what restore_law() must give back.

local function save_law()
    if law ~= nil then
        return -- still waiting to give back what an earlier run changed
    end
    local character = ask(nil, "PLAYER::_GET_CURRENT_PLAYER_ID", "->u32")
    law = { max = ask(6, "PLAYER::GET_MAX_WANTED_LEVEL", "->i32"), character = character }
    if character ~= nil then
        law.score = ask(nil, "PLAYER::_GET_STORY_CHARACTER_TEMPERAMENT_VALUE", "u32->f32", character)
        law.breaks = ask(nil, "PLAYER::_GET_STORY_CHARACTER_TEMPERAMENT_CONDITION", "u32->i32", character)
    end
    law_t = 0.0
end

-- The criminal profile only ever drops for what happens in here, so it is put back.
local function hold_profile()
    if law.character == nil then
        return
    end
    if law.score ~= nil and ask(law.score, "PLAYER::_GET_STORY_CHARACTER_TEMPERAMENT_VALUE",
        "u32->f32", law.character) < law.score - 0.01 then
        try("PLAYER::_SET_STORY_CHARACTER_TEMPERAMENT_VALUE", "u32,f32->", law.character, law.score)
    end
    if law.breaks ~= nil and ask(law.breaks, "PLAYER::_GET_STORY_CHARACTER_TEMPERAMENT_CONDITION",
        "u32->i32", law.character) > law.breaks then
        try("PLAYER::_SET_STORY_CHARACTER_TEMPERAMENT_CONDITION", "u32,i32->", law.character, law.breaks)
    end
end

local function hold_law(dt, player)
    law_t = law_t - dt
    if law == nil or law_t > 0 then
        return
    end
    law_t = 0.25
    try("PLAYER::SET_MAX_WANTED_LEVEL", "i32->", 0)
    try("PLAYER::SET_POLICE_IGNORE_PLAYER", "h,b->", player.ped, true)
    try("LAW::_SUPPRESS_WITNESSES_FOR_PED", "h,b->", player.ped, true)
    if ask(0, "PLAYER::GET_PLAYER_WANTED_LEVEL", "h->i32", player.ped) > 0 then
        try("PLAYER::CLEAR_PLAYER_WANTED_LEVEL", "h->", player.ped)
    end
    hold_profile()
end

-- Needs a player to hand back to; without one it is tried again on later ticks.
local function restore_law()
    if law == nil then
        return
    end
    local ped = player_handle()
    if ped == nil then
        return
    end
    hold_profile()
    try("PLAYER::CLEAR_PLAYER_WANTED_LEVEL", "h->", ped)
    try("PLAYER::SET_POLICE_IGNORE_PLAYER", "h,b->", ped, false)
    try("LAW::_SUPPRESS_WITNESSES_FOR_PED", "h,b->", ped, false)
    try("PLAYER::SET_MAX_WANTED_LEVEL", "i32->", law.max)
    try("PED::RESET_AI_MELEE_WEAPON_DAMAGE_MODIFIER", "->")
    law = nil
end

local function read_money()
    local money = {
        bank = ask(-1, "VISE::_GET_BANK_BALANCE", "u32->i64", 0),
        wallet = ask(-1, "VISE::_ADD_CASH", "u32,i64->i64", WALLET, 0), -- adding 0 only reads
    }
    if money.bank < 0 or money.wallet < 0 then
        return nil -- the inventory is still loading
    end
    return money
end

local function watch_purse(dt)
    purse_t = purse_t - dt
    if purse_t <= 0 and refund == nil then
        purse_t = 1.0
        purse = read_money() or purse
    end
end

local function open_refund()
    if refund == nil and purse ~= nil then
        refund = { bank = purse.bank, wallet = purse.wallet, t = 0.0, wait = 0.0, seen = nil }
    end
end

-- Pays the hospital bill back once, after it has been charged and the balance has settled.
local function poll_refund(dt, player)
    if refund == nil or player == nil or player.dead or player.faded then
        return
    end
    refund.t, refund.wait = refund.t + dt, refund.wait - dt
    if refund.wait > 0 then
        return
    end
    refund.wait = 1.0
    local now = read_money()
    if now ~= nil then
        local settled = refund.seen ~= nil and refund.seen.bank == now.bank and refund.seen.wallet == now.wallet
        refund.seen = now
        local bank, wallet = math.max(0, refund.bank - now.bank), math.max(0, refund.wallet - now.wallet)
        if settled and bank + wallet > 0 then
            refund, purse = nil, nil
            if bank + wallet > CONFIG.refund_max then
                log("money dropped by more than a hospital bill, left alone")
                return
            end
            if bank > 0 then
                try("VISE::_BANK_CREDIT", "i64->i64", bank)
            end
            if wallet > 0 then
                try("VISE::_ADD_CASH", "u32,i64->i64", WALLET, wallet)
            end
            toast(string.format("Hospital bill refunded: $%d", bank + wallet))
            return
        end
    end
    if refund.t > 25.0 then
        refund, purse = nil, nil -- nothing was charged
    end
end

-- Siren: made for this mod, played from a file so it stays out of the game's own mix ------

local function stop_siren()
    if siren_id ~= nil then
        pcall(vise.audio.stop, siren_id)
        siren_id = nil
    end
end

local function update_siren()
    if phase == "idle" or not siren_on or siren_volume <= 0 or stalled_t > 0.5 then
        stop_siren()
        return
    end
    if siren_broken or (siren_id ~= nil and vise.audio.playing(siren_id)) then
        return
    end
    -- No listener is ever set, so it plays centred at this volume wherever the player is.
    local ok, id = pcall(vise.audio.play_at, SIREN_FILE, 0, 0, 0, { volume = siren_volume })
    siren_id = ok and id or nil
    if siren_id == nil then
        siren_broken = true
        log("the siren could not play: is " .. SIREN_FILE .. " in the scripts folder?")
    end
end

-- Rounds --------------------------------------------------------------------------

local function end_grab()
    if grab == nil then
        return
    end
    grab = nil
    local ped = player_handle()
    if ped ~= nil then
        try("PED::_CLEAR_PED_MAX_MOVE_BLEND_RATIO", "h->", ped)
    end
end

local function clear_infected()
    end_grab()
    local old = infected
    infected = {} -- forget the handles first: nothing may touch them after the delete
    for _, z in ipairs(old) do
        delete_owned("ped", z.ped)
    end
    to_spawn = 0
end

local function clear_round()
    clear_infected()
    douse_street() -- before a respawn moves the player out of reach of these cars
    local old = wrecks
    wrecks = {}
    for _, car in ipairs(old) do
        delete_owned("car", car)
    end
    for _, order in ipairs(pending) do
        table.insert(orphans, order)
    end
    pending = {}
    wrecks_queued = false
end

local function stop_mode(reason)
    clear_round()
    poll_orphans()
    release_models()
    restore_clock()
    restore_law()
    anchor = nil
    hud.pulse, hud.warn = 0.0, 0.0
    set_phase("idle")
    toast(reason)
end

local function load_round()
    bites, protect = 0, 0.0
    death_seen = false
    hud.pulse, hud.warn = 0.0, 0.0
    request_models()
    set_phase("loading")
end

local function start_mode(player)
    if player == nil or player.dead or player.cutscene then
        toast("Start in free roam, on foot")
        return
    end
    if player.in_vehicle then
        toast("Get out of the vehicle first")
        return
    end
    round = 0
    save_clock()
    save_law()
    try("PED::SET_AI_MELEE_WEAPON_DAMAGE_MODIFIER", "f32->", CONFIG.punch_damage)
    clock_check, scan_t, purse_t = 0.0, 0.0, 0.0
    siren_broken = false
    load_round()
    toast("Starting: the dead are on their way")
end

local function begin_round(player)
    round = round + 1
    bites, protect = 0, 0.0
    to_spawn = math.min(CONFIG.infected, CONFIG.infected_cap)
    spawn_misses, spawn_wait = 0, 0.0
    death_seen = false
    if not wrecks_queued then
        anchor = {
            x = player.x, y = player.y, z = player.z,
            heading = ask(0.0, "ENTITY::GET_ENTITY_HEADING", "h->f32", player.ped),
        }
        spawn_wrecks()
        wrecks_queued = true
    end
    log(string.format("round %d", round))
    set_phase("grace")
end

-- Infected --------------------------------------------------------------------------
-- Far away they shuffle; inside attack_range the game's own melee AI takes over.
-- The bite itself is this script's: the game has no zombie bite, and its grapple task
-- does nothing on this build, so a grab holds the player by capping their speed at zero.

-- Ways of getting to the player. Someone who is stuck tries the next one.
local WAYS = { "follow", "fight", "straight line" }

-- The game's own unarmed combat: it finds a path, closes in and swings.
local function attack(z, player)
    try("PED::SET_PED_MAX_MOVE_BLEND_RATIO", "h,f32->", z.ped, CONFIG.attack_speed)
    try("TASK::TASK_COMBAT_PED", "h,h,u32,i32,i32,i32->", z.ped, player.ped, 0, 16, 0, 0)
    z.task_wait = 4.0
end

local function walk_to(z, player)
    try("PED::SET_PED_MAX_MOVE_BLEND_RATIO", "h,f32->", z.ped, CONFIG.walk_speed)
    if WAYS[z.way] == "follow" then
        -- entity, target, duration (-1 = no limit), stop distance, speed. The order of the
        -- last two is unproven on this build, so both are 1.0.
        try("TASK::TASK_GO_TO_ENTITY", "h,h,i32,f32,f32->", z.ped, player.ped, -1, 1.0, CONFIG.walk_speed)
        z.task_wait = 5.0
        return
    end
    -- Takes an 80-byte block by value: position, speed + timeout, stop + slide, heading.
    try(
        "TASK::TASK_GO_STRAIGHT_TO_COORD",
        "h,u64,u64,u64,u64,u64,u64,u64,u64,u64,u64->",
        z.ped,
        cell(float_bits(player.x), float_bits(player.y)),
        cell(float_bits(player.z), 0),
        cell(float_bits(CONFIG.walk_speed), 0xFFFFFFFF), -- timeout -1: 0 cancels the task
        ZERO64,
        cell(float_bits(40000.0), 0), -- "any heading"
        ZERO64, ZERO64, ZERO64, ZERO64, ZERO64
    )
    z.task_wait = 0.5
end

-- Someone who should be closing in but is not moving tries the next way.
local function check_stuck(z, dt, x, y, dist)
    z.stuck_t = z.stuck_t + dt
    if z.stuck_t < 2.0 then
        return
    end
    z.stuck_t = 0.0
    if z.seen_x ~= nil and dist > 3.0 and WorldNav.dist2d(x, y, z.seen_x, z.seen_y) < 0.4 then
        z.way = z.way % #WAYS + 1
        z.task_wait = 0.0
        log(string.format("an infected was stuck %.0f m away, now using %s", dist, WAYS[z.way]))
    end
    z.seen_x, z.seen_y = x, y
end

-- A real death, so the game's normal respawn follows.
local function kill_player(player)
    log("third bite")
    try("ENTITY::SET_ENTITY_HEALTH", "h,i32,u64,u64,b,b->", player.ped, 0, ZERO64, ZERO64, false, false)
    set_phase("dying")
end

-- The windup ended: true when the infected gets hold of the player.
local function try_grab(z, player, dist, dz)
    if grab ~= nil or protect > 0 or phase ~= "playing" or player.in_vehicle then
        return false
    end
    if dist > CONFIG.bite_range or dz > CONFIG.bite_max_dz then
        return false -- dodged
    end
    if not ask(false, "ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY", "h,h,b,b->b", z.ped, player.ped, false, false) then
        log("bite blocked: no clear line to the player")
        return false
    end
    grab = { z = z, t = 0.0, taps = 0 }
    log("grabbed")
    return true
end

local function bite(player)
    bites = bites + 1
    protect = CONFIG.protect_s
    hud.pulse = 1.0
    log(string.format("bite %d of %d", bites, CONFIG.bites_to_die))
    if bites >= CONFIG.bites_to_die then
        kill_player(player)
    end
end

-- The player is held in place until they break free, the infected goes down, or it bites.
local function update_hold(z, dt, player, dist)
    local over = grab == nil or grab.z ~= z or player.in_vehicle or dist > CONFIG.hold_break
        or ask(false, "PED::IS_PED_RAGDOLL", "h->b", z.ped)
    if not over then
        try("PED::SET_PED_MAX_MOVE_BLEND_RATIO", "h,f32->", player.ped, 0.0)
        grab.t = grab.t + dt
        if vise.input.just_pressed("SPACE") or vise.input.pad_just_pressed("A") then
            grab.taps = grab.taps + 1
        end
        if grab.taps >= CONFIG.taps_to_escape then
            log("broke free")
            protect = CONFIG.escape_s
            over = true
        elseif grab.t >= CONFIG.hold_s then
            bite(player)
            over = true
        end
    end
    if over then
        z.state, z.t = "recover", 0.0
        end_grab()
    end
end

-- Returns "gone" when the record must be dropped without touching the ped again.
local function update_infected(z, dt, player)
    if z.state == "dead" then
        return
    end
    if not exists(z.ped) then
        if grab ~= nil and grab.z == z then
            end_grab()
        end
        return "gone"
    end
    if is_dead(z.ped) then
        z.state = "dead" -- left where it fell until the round is cleared
        if grab ~= nil and grab.z == z then
            end_grab()
        end
        return
    end
    local x, y, zz = position(z.ped)
    if x == nil then
        return
    end
    local dist = WorldNav.dist2d(x, y, player.x, player.y)
    local dz = math.abs(zz - player.z)
    z.t = z.t + dt

    if z.state == "chase" then
        if dist > CONFIG.despawn_range then
            delete_owned("ped", z.ped)
            return "gone"
        end
        if phase == "playing" and protect <= 0 and not player.in_vehicle
            and dist <= CONFIG.lunge_range and dz <= CONFIG.bite_max_dz then
            z.state, z.t = "windup", 0.0 -- it keeps attacking meanwhile
            return
        end
        local fighting = WAYS[z.way] == "fight" or (dist <= CONFIG.attack_range and not player.in_vehicle)
        z.task_wait = z.task_wait - dt
        if z.task_wait <= 0 or fighting ~= z.fighting then
            z.fighting = fighting
            if fighting then
                attack(z, player)
            else
                walk_to(z, player)
            end
        end
        check_stuck(z, dt, x, y, dist)
    elseif z.state == "windup" then
        if ask(false, "PED::IS_PED_RAGDOLL", "h->b", z.ped) then
            z.state, z.t = "recover", 0.0 -- knocked over: the lunge is off
        elseif z.t >= CONFIG.windup_s then
            z.state, z.t = try_grab(z, player, dist, dz) and "hold" or "recover", 0.0
        else
            hud.warn = 1.0
        end
    elseif z.state == "hold" then
        update_hold(z, dt, player, dist)
    elseif z.t >= CONFIG.recover_s then
        z.state, z.t, z.task_wait = "chase", 0.0, 0.0
        z.stuck_t, z.seen_x = 0.0, nil
    end
end

local function update_all_infected(dt, player)
    local standing = 0
    for i = #infected, 1, -1 do
        local z = infected[i]
        if update_infected(z, dt, player) == "gone" then
            table.remove(infected, i)
            to_spawn = to_spawn + 1
        elseif z.state ~= "dead" then
            standing = standing + 1
        end
    end
    return standing
end

-- Tick ----------------------------------------------------------------------------
-- update() reads the player once, handles the odd cases (no player, cutscene, loading
-- screen, death) and only then lets run_phase() move the round along.

local function read_player()
    local ok, ped = try("PLAYER::PLAYER_PED_ID", "->h")
    if not ok or not vise.native.handle_valid(ped) then
        return nil
    end
    local x, y, z = position(ped)
    if x == nil then
        return nil
    end
    return {
        ped = ped, x = x, y = y, z = z,
        dead = is_dead(ped),
        in_vehicle = ask(false, "PED::IS_PED_IN_ANY_VEHICLE", "h,b,b,b->b", ped, false, false, false),
        cutscene = ask(false, "ANIMSCENE::_IS_CUTSCENE_PLAYING", "->b"),
        faded = ask(false, "CAMERA::IS_SCREEN_FADED_OUT", "->b")
            or ask(false, "DLC::GET_IS_LOADING_SCREEN_ACTIVE", "->b"),
    }
end

-- Seconds of game time, so nothing bites while the game is paused.
local function game_dt(dt)
    local timer = ask(nil, "MISC::GET_GAME_TIMER", "->i32")
    if timer == nil then
        return math.min(dt, 0.1)
    end
    local before = last_timer
    last_timer = timer
    if before == nil then
        return 0.0
    end
    return math.max(0.0, math.min((timer - before) / 1000, 0.1))
end

local function run_phase(dt, player)
    if phase == "loading" then
        local peds, cars = loaded_only(ped_models), loaded_only(car_models)
        if (#peds == #ped_models and #cars == #car_models) or phase_t > 10.0 then
            if #peds == 0 then
                stop_mode("Stopped: no infected models could be loaded")
                return
            end
            ped_models, car_models = peds, cars
            begin_round(player)
        end
        return
    end

    if phase == "respawn" then
        -- Alive, on foot and settled, then the next round starts where the player is.
        if player.in_vehicle then
            alive_t = 0.0
        else
            alive_t = alive_t + dt
        end
        if alive_t >= CONFIG.settle_s then
            load_round()
        end
        return
    end

    if phase == "dying" then
        -- The kill call was made but the player is still up.
        if phase_t > 3.0 then
            log("the player did not die from the third bite; restarting the round")
            clear_round()
            alive_t = 0.0
            set_phase("respawn")
        end
        return
    end

    -- grace, playing and cleared
    protect = math.max(0.0, protect - dt)
    poll_spawns(dt)
    run_spawner(dt, player)
    watch_purse(dt)
    local standing = update_all_infected(dt, player)
    if phase == "grace" and phase_t >= CONFIG.grace_s then
        set_phase("playing")
    elseif phase == "playing" and standing == 0 and to_spawn == 0 and #infected > 0 and #pending == 0 then
        toast(string.format("Round %d cleared", round))
        set_phase("cleared")
    elseif phase == "cleared" and phase_t >= CONFIG.cleared_s then
        clear_infected()
        begin_round(player)
    end
end

local function handle_request(player)
    local what = request
    request = nil
    if what == nil then
        return
    end
    if phase == "idle" then
        if what ~= "stop" then
            start_mode(player)
        end
    elseif what == "restart" then
        if player ~= nil and not player.dead then
            clear_round()
            round = 0
            load_round()
            toast("Round restarted")
        end
    else
        stop_mode("Stopped")
    end
end

local function update(real_dt)
    poll_orphans()
    if phase == "idle" and request == nil and law == nil and refund == nil then
        last_timer = nil
        return
    end
    local dt = game_dt(real_dt)
    stalled_t = dt > 0 and 0.0 or stalled_t + real_dt
    local player = read_player()
    handle_request(player)
    poll_refund(dt, player)
    if phase == "idle" then
        restore_law()
        return
    end
    phase_t = phase_t + dt

    if player == nil then
        -- Loading or switching: everything waits. A long gap means the world was reloaded.
        missing_t = missing_t + real_dt
        if missing_t > 3.0 and phase ~= "respawn" then
            clear_round()
            alive_t = 0.0
            set_phase("respawn")
        end
        return
    end
    missing_t = 0.0

    if player.cutscene or player.faded then
        -- The way back from a death has a loading screen and a hospital scene of its own.
        if phase == "dying" then
            open_refund()
            clear_round()
            set_phase("respawn")
        end
        if phase == "respawn" then
            alive_t = 0.0
            return
        end
        if player.cutscene then
            stop_mode("Stopped for a cutscene")
            return
        end
    end

    hold_sunset(dt)
    thin_streets()
    hold_law(dt, player)
    scan_street(dt, player)

    if player.dead then
        open_refund()
        alive_t = 0.0
        if phase ~= "respawn" and not death_seen then
            death_seen = true
            log("player died in round " .. round)
            set_phase("dying")
        elseif phase == "dying" and phase_t > 1.5 then
            clear_round()
            set_phase("respawn")
        end
        return
    end
    if phase == "dying" and death_seen then
        -- Already back on their feet before the pause above ran out.
        clear_round()
        set_phase("respawn")
    end
    run_phase(dt, player)
end

local function refresh_hud(dt)
    hud.active = phase ~= "idle"
    hud.bites, hud.round = bites, round
    hud.taps = grab ~= nil and grab.taps or nil
    hud.pulse = math.max(0.0, hud.pulse - dt * 0.8)
    hud.warn = math.max(0.0, hud.warn - dt * 5.0)
    hud.toast_t = math.max(0.0, hud.toast_t - dt)
    if phase == "loading" then
        hud.line = "Get ready"
    elseif phase == "grace" then
        hud.line = "They are coming"
    elseif phase == "dying" then
        hud.line = "You turned"
    elseif phase == "respawn" then
        hud.line = "Next round starts by itself. Get to a street, on foot"
    elseif phase == "cleared" then
        hud.line = "Block cleared"
    elseif spawn_misses > 60 then
        hud.line = "Move to an open street"
    else
        hud.line = "Do not let them bite"
    end
end

-- Menu, keys and events ---------------------------------------------------------------

local bridge = MenuBridge.new()
local page = bridge:add_menu("zombvies", "ZombVIes", "Zombie survival on one block")
page:add_action("start_stop", "Start / Stop", "Stand in a street and face along it first", function()
    request = "toggle"
end)
page:add_action("restart", "Restart round", "Back to round one with no bites", function()
    request = "restart"
end)
page:add_toggle("zombie_models", "Arcade zombie models", "Experimental. Used from the next round", false, function(on)
    use_zombie_models = on
end)
page:add_toggle("siren", "Air raid siren", "Plays quietly in the background", true, function(on)
    siren_on = on
end)
local function change_siren(step)
    siren_volume = math.max(0.02, math.min(1.0, siren_volume * step))
    stop_siren() -- starts again at the new volume
end
page:add_action("siren_up", "Siren louder", "", function()
    change_siren(1.5)
end)
page:add_action("siren_down", "Siren quieter", "", function()
    change_siren(1 / 1.5)
end)
bridge:sync(true)

vise.events.on("vise.mods.restore_all", function()
    if phase ~= "idle" then
        request = "stop"
    end
end)

vise.on_tick(function(dt)
    bridge:poll()
    if vise.input.just_pressed("F9") then
        request = vise.input.is_down("SHIFT") and "restart" or "toggle"
    end
    if not vise.native.available() then
        request = nil
        return
    end
    -- An error would retire this handler and leave the clock frozen, so clean up instead.
    local ok, err = pcall(update, dt)
    if not ok then
        log("error: " .. string.sub(tostring(err), 1, 200))
        pcall(stop_mode, "Stopped after an error, see vise.log")
    end
    update_siren()
    refresh_hud(dt)
end)

vise.on_unload(function(reason)
    if reason == "shutdown" then
        return -- the game is closing: natives are gone and so is the world
    end
    stop_siren()
    if phase ~= "idle" then
        stop_mode("Unloaded")
    end
    restore_law()
    for _, order in ipairs(orphans) do
        try("VISE::_CREATE_RELEASE", "u32->", order.id)
    end
end)

-- HUD: no natives here -----------------------------------------------------------------
-- Runs on the drawing side, outside the game's script tick. It reads `hud` and nothing else.

local function edge(x, y, w, h, near, far, direction)
    vise.ui.draw_rect_gradient(x, y, w, h, 0.62, 0.78, 0.08, near, 0.62, 0.78, 0.08, far, direction)
end

vise.ui.on_hud(function()
    local w, h = vise.ui.viewport_size()
    if w <= 0 or h <= 0 then
        return
    end
    if hud.toast_t > 0 then
        vise.ui.draw_text_px(w / 2, h * 0.16, hud.toast, 26, 1.0, 1.0, 1.0, math.min(1.0, hud.toast_t), 1, 1)
    end
    if not hud.active then
        return
    end

    -- Venom: a flash on each bite over a glow that grows with every one.
    local glow = math.min(0.85, hud.pulse * 0.6 + hud.bites * 0.12)
    if glow > 0.01 then
        local size_x, size_y = w * 0.22, h * 0.28
        edge(0, 0, size_x, h, glow, 0.0, 0)
        edge(w - size_x, 0, size_x, h, 0.0, glow, 0)
        edge(0, 0, w, size_y, glow, 0.0, 1)
        edge(0, h - size_y, w, size_y, 0.0, glow, 1)
    end

    vise.ui.draw_text_px(w / 2, h * 0.05, "ROUND " .. hud.round, 30, 1.0, 1.0, 1.0, 0.95, 2, 1)
    vise.ui.draw_text_px(w / 2, h * 0.05 + 36, hud.line, 20, 0.85, 0.92, 0.7, 0.95, 0, 1)
    for i = 1, CONFIG.bites_to_die do
        local x = w / 2 + (i - (CONFIG.bites_to_die + 1) / 2) * 34 - 12
        local bitten = i <= hud.bites
        vise.ui.draw_rect(x, h * 0.05 + 68, 24, 10, bitten and 0.75 or 0.2, bitten and 0.9 or 0.2,
            bitten and 0.1 or 0.2, 0.9, 3.0)
    end
    if hud.taps ~= nil then
        vise.ui.draw_text_px(w / 2, h * 0.62, "GRABBED! TAP SPACE", 44, 1.0, 0.35, 0.15, 1.0, 2, 1)
        local width = 300
        vise.ui.draw_rect(w / 2 - width / 2, h * 0.62 + 56, width, 12, 0.1, 0.1, 0.1, 0.8, 4.0)
        vise.ui.draw_rect(w / 2 - width / 2, h * 0.62 + 56, width * hud.taps / CONFIG.taps_to_escape, 12,
            0.75, 0.9, 0.1, 0.95, 4.0)
    elseif hud.warn > 0.05 then
        vise.ui.draw_text_px(w / 2, h * 0.62, "MOVE!", 44, 1.0, 0.35, 0.15, hud.warn, 2, 1)
    end
end)

log("loaded: stand in a street, face along it and press F9")
