-- A small fake GTA VI, so the mod can be tested in plain Lua 5.4 without the game.
--
-- PURPOSE OF THIS FILE
--   Stands in for everything the mod talks to: VISE's `vise` table, Luau's buffer library,
--   and the natives the mod calls, each reduced to the behaviour the mod relies on.
--   tests/run.lua makes a fresh one per test and steps it 60 times a second.
--
-- IT IS STRICT ON PURPOSE
--   These are recorded as faults, and any fault fails the test:
--     * a native whose name is not in VISE's catalog for this game build
--     * a wrong number of arguments for the signature
--     * a native called from the HUD
--     * any native called on a deleted entity (in the real game: a crash)
--     * a burning car that is left alone long enough to explode
--
-- WHAT IT CANNOT TELL YOU
--   Whether the real game behaves this way. How fast a fire eats a car and how the AI moves
--   are guesses here. When the game proves one wrong, fix the fake first, then the mod.
--
-- USEFUL SWITCHES ON G (see Fake.new): los, follow_works, fight_works, kill_works, faded,
--   cutscene, no_player, paused, bad_models, explode (name of a native that should error).

local Fake = {}

local function read_names(path)
    local names = {}
    local f = assert(io.open(path, "rb"), "native catalog not found: " .. path)
    for name in f:read("a"):gmatch('"name"%s*:%s*"([^"]+)"') do names[name] = true end
    f:close()
    return names
end

local function handle(n) return string.pack("<I8I8", n, 0xABCD) end
local NONE = string.rep("\0", 16)

-- Luau's buffer library, as far as the mod uses it.
buffer = {
    create = function(n) return { data = string.rep("\0", n) } end,
    writestring = function(b, at, s) b.data = b.data:sub(1, at) .. s .. b.data:sub(at + #s + 1) end,
    writef32 = function(b, at, v) buffer.writestring(b, at, string.pack("<f", v)) end,
    readu32 = function(b, at) return (string.unpack("<I4", b.data, at + 1)) end,
}

function Fake.new(options)
    local names = options.names
    local G = {
        time = 0, faults = {}, logs = {}, calls = {}, ents = {}, requests = {}, next_id = 100,
        clock = { 9, 30, 0 }, clock_paused = false, keys = {}, spawn_delay = 0.2,
        los = true, ground = 10.0, cutscene = false, no_player = false, paused = false,
        follow_works = true, fight_works = true, kill_works = true, faded = false,
        bank = 100000, wallet = 500, max_wanted = 6, wanted = 0, score = 4.0, breaks = 0, ignored = false,
        witnesses_off = false, melee = 1.0, density = nil, sounds = {}, last_car = nil, explosions = 0, bad_models = {}, listeners = {}, menu = {},
        texts = {}, in_hud = false, native_on = true,
    }
    local function fault(text) table.insert(G.faults, text) end
    local function add(kind, x, y, z)
        G.next_id = G.next_id + 1
        local h = handle(G.next_id)
        G.ents[h] = { kind = kind, x = x, y = y, z = z, h = h }
        return h
    end
    G.player = add("player", 0, 0, 11)
    local P = G.ents[G.player]

    function G.alive(kind)
        local list = {}
        for _, e in pairs(G.ents) do
            if e.kind == kind and not e.deleted then table.insert(list, e) end
        end
        table.sort(list, function(a, b) return a.h < b.h end)
        return list
    end

    -- A car that belongs to the game, with or without a driver.
    function G.street_car(x, y, driven)
        local h = add("street", x, y, 10.5)
        local e = G.ents[h]
        e.engine, e.tank = 1.0, 1.0
        if driven then e.driver = add("driver", x, y, 10.5) end
        return e
    end

    local N = {}
    local function ent(h, name)
        local e = G.ents[h]
        if not e then fault(name .. " on an unknown handle"); return {} end
        if e.deleted then fault(name .. " on a DELETED entity") end
        return e
    end
    N["PLAYER::PLAYER_PED_ID"] = function() return G.no_player and NONE or G.player end
    N["ENTITY::GET_ENTITY_COORDS"] = function(h) local e = ent(h, "coords"); return e.x, e.y, e.z end
    N["ENTITY::GET_ENTITY_HEADING"] = function(h) ent(h, "heading"); return 0.0 end
    N["ENTITY::DOES_ENTITY_EXIST"] = function(h) local e = ent(h, "exist"); return not e.vanished end
    N["ENTITY::IS_ENTITY_DEAD"] = function(h) return ent(h, "dead").dead == true end
    N["ENTITY::SET_ENTITY_VISIBLE"] = function(h, on) ent(h, "visible").visible = on end
    N["ENTITY::SET_ENTITY_ALPHA"] = function(h, a) ent(h, "alpha").alpha = a end
    N["ENTITY::SET_ENTITY_AS_MISSION_ENTITY"] = function(h) ent(h, "mission").mission = true end
    N["ENTITY::SET_ENTITY_HEALTH"] = function(h, hp)
        if G.kill_works and hp == 0 then ent(h, "health").dead = true end
    end
    N["ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY"] = function(a, b) ent(a, "los"); ent(b, "los"); return G.los end
    N["ENTITY::HAS_ENTITY_CLEAR_LOS_TO_COORD"] = function(a) ent(a, "los"); return true end
    local function delete(kind) return function(ref)
        local e = ent(ref.data, "delete")
        if e.kind ~= kind then fault("deleted a " .. tostring(e.kind) .. " as a " .. kind) end
        if not e.mission then fault("deleted an entity that is not a mission entity") end
        e.deleted = true
        ref.data = NONE
    end end
    N["PED::DELETE_PED"] = delete("ped")
    N["ENTITY::DELETE_ENTITY"] = delete("car")
    N["PED::IS_PED_IN_ANY_VEHICLE"] = function(h) return ent(h, "vehicle").in_vehicle == true end
    N["PED::IS_PED_RAGDOLL"] = function(h) return ent(h, "ragdoll").ragdoll == true end
    N["PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS"] = function(h) ent(h, "blocking") end
    N["PED::SET_PED_KEEP_TASK"] = function(h) ent(h, "keep") end
    N["TASK::TASK_COMBAT_PED"] = function(h, target)
        ent(target, "combat")
        local e = ent(h, "combat")
        e.fights, e.goal = (e.fights or 0) + 1, G.fight_works and "follow" or nil
    end
    N["PED::SET_PED_COMBAT_ATTRIBUTES"] = function(h, id)
        if id < 0 or id > 162 then fault("combat attribute out of range") end
        ent(h, "attributes")
    end
    N["PED::SET_PED_MAX_MOVE_BLEND_RATIO"] = function(h, v) ent(h, "max speed").max_speed = v end
    N["PED::_CLEAR_PED_MAX_MOVE_BLEND_RATIO"] = function(h) ent(h, "max speed").max_speed = nil end
    N["PED::SET_AI_MELEE_WEAPON_DAMAGE_MODIFIER"] = function(v) G.melee = v end
    N["PED::RESET_AI_MELEE_WEAPON_DAMAGE_MODIFIER"] = function() G.melee = 1.0 end
    N["PED::IS_PED_FLEEING"] = function(h) return ent(h, "fleeing").fleeing == true end
    N["TASK::TASK_FLEE_PED"] = function(h, threat) ent(threat, "flee"); ent(h, "flee").fleeing = true end
    N["TASK::TASK_LEAVE_ANY_VEHICLE"] = function(h)
        ent(h, "leave").bailed = true
        for _, e in pairs(G.ents) do if e.driver == h then e.driver = nil end end
    end
    N["ENTITY::IS_ENTITY_A_MISSION_ENTITY"] = function(h) return ent(h, "is mission").mission == true end
    N["ENTITY::GET_ENTITY_MODEL"] = function(h) return ent(h, "model").model or "car" end
    N["VEHICLE::IS_THIS_MODEL_A_TRAIN"] = function(m) return m == "train" end
    N["VEHICLE::IS_THIS_MODEL_A_BOAT"] = function(m) return m == "boat" end
    N["VEHICLE::IS_VEHICLE_SEAT_FREE"] = function(h) return ent(h, "seat").driver == nil end
    N["VEHICLE::GET_VEHICLE_NUMBER_OF_PASSENGERS"] = function(h) return ent(h, "passengers").passengers or 0 end
    N["VEHICLE::GET_PED_IN_VEHICLE_SEAT"] = function(h) return ent(h, "driver").driver or NONE end
    N["VEHICLE::GET_VEHICLE_ENGINE_HEALTH"] = function(h) return ent(h, "engine").engine end
    N["PLAYER::GET_PLAYERS_LAST_VEHICLE"] = function() return G.last_car or NONE end
    N["FIRE::STOP_ENTITY_FIRE"] = function(h) ent(h, "douse") end

    N["PLAYER::GET_MAX_WANTED_LEVEL"] = function() return G.max_wanted end
    N["PLAYER::SET_MAX_WANTED_LEVEL"] = function(v) G.max_wanted = v end
    N["PLAYER::GET_PLAYER_WANTED_LEVEL"] = function(h) ent(h, "wanted"); return G.wanted end
    N["PLAYER::CLEAR_PLAYER_WANTED_LEVEL"] = function(h) ent(h, "wanted"); G.wanted = 0 end
    N["PLAYER::SET_POLICE_IGNORE_PLAYER"] = function(h, on) ent(h, "ignore"); G.ignored = on end
    N["LAW::_SUPPRESS_WITNESSES_FOR_PED"] = function(h, on) ent(h, "witnesses"); G.witnesses_off = on end
    N["PLAYER::_GET_CURRENT_PLAYER_ID"] = function() return 77 end
    N["PLAYER::_GET_STORY_CHARACTER_TEMPERAMENT_VALUE"] = function() return G.score end
    N["PLAYER::_SET_STORY_CHARACTER_TEMPERAMENT_VALUE"] = function(_, v) G.score = v end
    N["PLAYER::_GET_STORY_CHARACTER_TEMPERAMENT_CONDITION"] = function() return G.breaks end
    N["PLAYER::_SET_STORY_CHARACTER_TEMPERAMENT_CONDITION"] = function(_, v) G.breaks = v end
    N["VISE::_GET_BANK_BALANCE"] = function() return G.bank end
    -- The game books a credit a moment later, so a balance read straight after is still the old one.
    N["VISE::_BANK_CREDIT"] = function(v) G.credits = (G.credits or 0) + 1; G.booking = { v, G.time + 2.0 }; return v end
    N["VISE::_ADD_CASH"] = function(bucket, v)
        if bucket ~= 0x96F2DE61 then fault("cash into the wrong bucket") end
        G.wallet = G.wallet + v
        return G.wallet
    end
    N["CAMERA::IS_SCREEN_FADED_OUT"] = function() return G.faded end
    N["DLC::GET_IS_LOADING_SCREEN_ACTIVE"] = function() return false end
    N["TASK::TASK_GO_TO_ENTITY"] = function(h, target)
        ent(target, "go to")
        ent(h, "go to").goal = G.follow_works and "follow" or nil
    end
    N["TASK::TASK_GO_STRAIGHT_TO_COORD"] = function(h, xy, z, speed, _, heading)
        local function halves(c)
            local v = math.tointeger(tonumber(c))
            return v & 0xFFFFFFFF, (v >> 32) & 0xFFFFFFFF
        end
        local function f(bits) return (string.unpack("<f", string.pack("<I4", bits))) end
        local lx, ly = halves(xy)
        local sp, timeout = halves(speed)
        if timeout == 0 then fault("go straight: timeout 0 cancels the task") end
        if f(sp) ~= 1.0 then fault("go straight: speed is " .. f(sp)) end
        if f((halves(heading))) ~= 40000.0 then fault("go straight: bad heading") end
        ent(h, "go straight").goal = { f(lx), f(ly), f((halves(z))) }
    end
    for name, key in pairs({ SET_VEHICLE_ENGINE_HEALTH = "engine", SET_VEHICLE_DIRT_LEVEL = "dirt",
        SET_VEHICLE_PETROL_TANK_HEALTH = "tank" }) do
        N["VEHICLE::" .. name] = function(h, v)
            ent(h, name)[key] = v
            if v < 0 or v > 1 then fault(name .. " takes 0..1") end
        end
    end
    N["VEHICLE::SET_VEHICLE_UNDRIVEABLE"] = function(h) ent(h, "undriveable") end
    N["VEHICLE::SET_VEHICLE_DOORS_LOCKED"] = function(h) ent(h, "locked") end
    local function noop() end
    for _, name in ipairs({
        "VEHICLE::_SET_VEHICLE_DENSITY_MULTIPLIER_ON_ROADS_THIS_FRAME",
        "PED::SET_PED_DENSITY_MULTIPLIER_THIS_FRAME",
        "PED::SET_SCENARIO_PED_DENSITY_MULTIPLIER_THIS_FRAME",
        "PED::_SET_WANDERING_PED_DENSITY_MULTIPLIER_THIS_FRAME",
        "STREAMING::REQUEST_MODEL", "STREAMING::SET_MODEL_AS_NO_LONGER_NEEDED",
    }) do N[name] = noop end
    N["VEHICLE::SET_VEHICLE_DENSITY_MULTIPLIER_THIS_FRAME"] = function(v) G.density = v end
    N["CLOCK::GET_CLOCK_HOURS"] = function() return G.clock[1] end
    N["CLOCK::GET_CLOCK_MINUTES"] = function() return G.clock[2] end
    N["CLOCK::GET_CLOCK_SECONDS"] = function() return G.clock[3] end
    N["CLOCK::SET_CLOCK_TIME"] = function(h, m, s) G.clock = { h, m, s } end
    N["CLOCK::PAUSE_CLOCK"] = function(on) G.clock_paused = on end
    N["CLOCK::_IS_CLOCK_PAUSED"] = function() return G.clock_paused end
    N["CAMERA::GET_GAMEPLAY_CAM_ROT"] = function() return 0, 0, 0 end
    N["ANIMSCENE::_IS_CUTSCENE_PLAYING"] = function() return G.cutscene end
    N["MISC::GET_GAME_TIMER"] = function() return math.floor(G.time * 1000) end
    local function model_ok(m) return not G.bad_models[m] end
    N["STREAMING::IS_MODEL_VALID"] = model_ok
    N["STREAMING::IS_MODEL_A_PED"] = model_ok
    N["STREAMING::IS_MODEL_A_VEHICLE"] = model_ok
    N["STREAMING::HAS_MODEL_LOADED"] = function() return true end
    local function create(kind) return function(_, x, y, z)
        G.next_id = G.next_id + 1
        G.requests[G.next_id] = { kind = kind, x = x, y = y, z = z, at = G.time + G.spawn_delay }
        return G.next_id
    end end
    N["VISE::_CREATE_PED_TRACKED"] = create("ped")
    N["VISE::_CREATE_VEHICLE_TRACKED"] = create("car")
    N["VISE::_CREATE_RESULT"] = function(id)
        local r = G.requests[id]
        if not r then return 0, NONE end
        if G.time < r.at then return 1, NONE end
        r.made = r.made or add(r.kind, r.x, r.y, r.z)
        return 2, r.made
    end
    N["VISE::_CREATE_RELEASE"] = function(id) G.requests[id] = nil end

    local WIDTH = { v3 = 3 }
    vise = {
        log = function(t) table.insert(G.logs, t) end,
        version = function() return { version = "fake", abi_major = 1, abi_minor = 1 } end,
        mm3_64 = function(s) return s end,
        native = {
            available = function() return G.native_on end,
            resolve = function(n) return (names[n] or n:find("^VISE::")) and "0x1" or nil end,
            handle_valid = function(h) return type(h) == "string" and #h == 16 and h ~= NONE end,
            call = function(name, sig, ...)
                if G.in_hud then fault(name .. " called from the HUD") end
                if G.explode == name then error("fake failure in " .. name) end
                if not names[name] and not name:find("^VISE::") then fault("no such native: " .. name) end
                local want = 0
                for token in sig:match("^(.-)%->"):gmatch("[^,]+") do want = want + (WIDTH[token] or 1) end
                if select("#", ...) ~= want then
                    fault(string.format("%s wants %d values, got %d", name, want, select("#", ...)))
                end
                G.calls[name] = (G.calls[name] or 0) + 1
                if not N[name] then fault("the fake game lacks " .. name); return end
                return N[name](...)
            end,
        },
        input = {
            just_pressed = function(k) return G.keys[k] == "new" end,
            is_down = function(k) return G.keys[k] ~= nil end,
            pad_just_pressed = function(k) return G.keys["PAD_" .. k] == "new" end,
        },
        events = { on = function(n, f) G.listeners[n] = f end },
        audio = {
            play_at = function(file, _, _, _, o)
                if G.in_hud then fault("sound from the HUD") end
                if G.no_sound then return nil end
                table.insert(G.sounds, { file = file, volume = o.volume, ends = G.time + 34 })
                return #G.sounds
            end,
            playing = function(id) return not G.sounds[id].stopped and G.time < G.sounds[id].ends end,
            stop = function(id) G.sounds[id].stopped = true end,
        },
        on_tick = function(f) G.tick = f end,
        on_unload = function(f) G.unload = f end,
        ui = {
            on_hud = function(f) G.hud = f end,
            viewport_size = function() return 1920, 1080 end,
            draw_rect = noop, draw_rect_gradient = function() return true end,
            draw_text = function(_, _, t) table.insert(G.texts, t) end,
            draw_text_px = function(_, _, t) table.insert(G.texts, t); return true end,
        },
    }

    package.loaded.menu_bridge = { new = function()
        local page = {}
        function page:add_action(id, _, _, f) G.menu[id] = f end
        function page:add_toggle(id, _, _, _, f) G.menu[id] = f end
        return { add_menu = function() return page end, sync = noop, poll = noop }
    end }
    package.loaded.world_nav = {
        dist2d = function(ax, ay, bx, by) return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2) end,
        resolve_ground_z = function() return G.ground, true end,
    }

    package.loaded.world_helpers = {
        get_all_vehicles = function()
            local list = {}
            for _, kind in ipairs({ "street", "car" }) do
                for _, e in ipairs(G.alive(kind)) do table.insert(list, e.h) end
            end
            return list
        end,
    }

    function G.siren() -- the volume it plays at now, or nil
        local s = G.sounds[#G.sounds]
        if s and not s.stopped and G.time < s.ends then return s.volume end
    end

    function G.step(dt)
        if not G.paused then
            G.time = G.time + dt
            if G.booking and G.time >= G.booking[2] then G.bank, G.booking = G.bank + G.booking[1], nil end
            for _, e in pairs(G.ents) do -- a burning engine eats itself, then the car explodes
                if (e.kind == "street" or e.kind == "car") and not e.deleted and (e.engine or 1) <= 0.15 then
                    e.engine = e.engine - dt * 0.02
                    if e.engine <= 0 and not e.exploded then
                        e.exploded = true
                        G.explosions = G.explosions + 1
                        fault("a car exploded")
                    end
                end
            end
            for _, e in pairs(G.ents) do
                if e.kind == "ped" and e.goal and not e.deleted and not e.dead then
                    local tx, ty = P.x, P.y
                    if e.goal ~= "follow" then tx, ty = e.goal[1], e.goal[2] end
                    local dx, dy = tx - e.x, ty - e.y
                    local d = math.sqrt(dx * dx + dy * dy)
                    if d > 0.9 then
                        local s = math.min(1.4 * dt, d) / d
                        e.x, e.y = e.x + dx * s, e.y + dy * s
                    end
                end
            end
        end
        G.tick(dt)
        for k in pairs(G.keys) do if G.keys[k] == "new" then G.keys[k] = nil end end
        G.texts, G.in_hud = {}, true
        G.hud()
        G.in_hud = false
    end
    function G.run(seconds, each)
        for _ = 1, math.floor(seconds * 60 + 0.5) do
            G.step(1 / 60)
            if each and each() then return true end
        end
        return false
    end
    function G.press(k) G.keys[k] = "new"; G.step(1 / 60) end
    function G.logged(text)
        local n = 0
        for _, l in ipairs(G.logs) do if l:find(text, 1, true) then n = n + 1 end end
        return n
    end
    function G.shows(text)
        for _, t in ipairs(G.texts) do if t:find(text, 1, true) then return true end end
        return false
    end
    return G
end

Fake.read_names = read_names
return Fake
