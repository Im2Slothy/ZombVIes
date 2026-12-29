-- The offline tests.
--
-- PURPOSE OF THIS FILE
--   Plays the mod from start to finish against tests/fake_game.lua and checks what a player
--   would notice: who appears, when bites land, and that stopping gives everything back.
--   The mod file is loaded exactly as it ships.
--
-- RUN IT from the project folder, with the native catalog that VISE installs:
--   lua tests/run.lua <path to natives.1.0.2.1.json>
--
-- ADDING A TEST
--   test("what should be true", function(G) ... end). G is the fake game: G.press("F9"),
--   G.run(seconds), until_logged(G, "text", limit). End with is_clean(G) after a stop.

package.path = "tests/?.lua;" .. package.path
local Fake = require("fake_game")
local names = Fake.read_names(assert(arg[1], "pass the path of natives.1.0.2.1.json"))
local passed, failed = 0, 0

local function test(title, fn, script)
    math.randomseed(7)
    local G = Fake.new({ names = names })
    local ok, err = pcall(function()
        dofile(script or "mod/zombvies.luau")
        fn(G)
        assert(#G.faults == 0, "fault: " .. tostring(G.faults[1]) .. " (" .. #G.faults .. " in all)")
    end)
    if ok then passed = passed + 1 else failed = failed + 1 end
    print((ok and "PASS  " or "FAIL  ") .. title .. (ok and "" or "\n      " .. tostring(err)))
end
local function eq(a, b, what) assert(a == b, (what or "value") .. ": expected " .. tostring(b) .. ", got " .. tostring(a)) end
local function until_logged(G, text, limit, n)
    assert(G.run(limit, function() return G.logged(text) >= (n or 1) end), "never logged: " .. text)
end
local function is_clean(G)
    eq(#G.alive("ped"), 0, "infected left"); eq(#G.alive("car"), 0, "wrecks left")
    eq(next(G.requests), nil, "spawn requests left")
    eq(table.concat(G.clock, ":"), "9:30:0", "clock"); eq(G.clock_paused, false, "clock paused")
    eq(G.max_wanted, 6, "wanted cap"); eq(G.ignored, false, "police ignoring the player")
    eq(G.witnesses_off, false, "witnesses"); eq(G.melee, 1.0, "melee damage")
    eq(G.siren(), nil, "siren"); eq(G.ents[G.player].max_speed, nil, "player held in place")
end

test("idle does nothing to the game", function(G)
    G.run(3)
    eq(next(G.calls), nil, "natives called while idle")
end)

test("start brings six infected, four wrecks and a held sunset", function(G)
    G.press("F9"); G.run(6)
    eq(#G.alive("ped"), 6, "infected"); eq(#G.alive("car"), 4, "wrecks")
    eq(G.clock[1], 18); eq(G.clock[2], 45); eq(G.clock_paused, true)
    for _, e in ipairs(G.alive("ped")) do assert(e.visible and e.alpha == 255 and e.mission, "hidden infected") end
end)

test("three bites kill, with the protection gap between them", function(G)
    G.press("F9")
    local times = {}
    until_logged(G, "bite 1 of 3", 60); times[1] = G.time
    eq(G.logged("bite 2 of 3"), 0, "two bites at once")
    until_logged(G, "bite 2 of 3", 20); times[2] = G.time
    until_logged(G, "bite 3 of 3", 20); times[3] = G.time
    assert(times[2] - times[1] >= 1.5 and times[3] - times[2] >= 1.5, "bites too close together")
    eq(G.ents[G.player].dead, true, "player dead")
end)

test("three rounds in a row through the normal respawn", function(G)
    G.press("F9")
    for n = 1, 3 do
        until_logged(G, "player died in round " .. n, 90)
        G.run(3)
        eq(#G.alive("ped"), 0, "infected left after death"); eq(#G.alive("car"), 0, "wrecks left after death")
        local p = G.ents[G.player]
        p.dead, p.x = false, p.x + 300 -- respawned somewhere else
        until_logged(G, "round " .. (n + 1), 20)
        assert(G.shows("ROUND " .. (n + 1)), "HUD round")
    end
    G.press("F9"); G.run(2); is_clean(G)
end)

test("a new round starts with no bites", function(G)
    G.press("F9"); until_logged(G, "player died in round 1", 90); G.run(3)
    G.ents[G.player].dead = false
    until_logged(G, "bite 1 of 3", 90, 2)
end)

test("stepping away during the windup dodges the bite", function(G)
    G.press("F9")
    assert(G.run(60, function() return G.shows("MOVE!") end), "no warning shown")
    G.ents[G.player].x = G.ents[G.player].x + 6
    G.run(0.8); eq(G.logged("bite 1"), 0, "bites")
end)

test("a vehicle, a closed door and a knockdown each stop the bite", function(G)
    G.press("F9")
    assert(G.run(60, function() return G.shows("MOVE!") end))
    G.ents[G.player].in_vehicle = true; G.run(3); eq(G.logged("bite 1"), 0, "bite in a vehicle")
    G.ents[G.player].in_vehicle = false; G.los = false; G.run(4)
    eq(G.logged("bite 1"), 0, "bite through a door"); assert(G.logged("bite blocked") > 0)
    G.los = true
    for _, e in ipairs(G.alive("ped")) do e.ragdoll = true end
    G.run(4); eq(G.logged("bite 1"), 0, "bite while knocked over")
end)

test("nothing bites while the game is paused", function(G)
    G.press("F9")
    assert(G.run(60, function() return G.shows("MOVE!") end))
    G.paused = true; G.run(10); eq(G.logged("bite 1"), 0, "bites while paused")
    G.paused = false; until_logged(G, "bite 1", 5)
end)

test("a death from something else also leads to the next round", function(G)
    G.press("F9"); G.run(6)
    G.ents[G.player].dead = true; G.run(3); eq(#G.alive("ped"), 0)
    G.ents[G.player].dead = false; until_logged(G, "round 2", 20)
    eq(G.logged("player died"), 1, "deaths counted")
end)

test("stop with spawns still on their way leaves nobody behind", function(G)
    G.spawn_delay = 3; G.press("F9"); G.run(1)
    assert(next(G.requests), "test needs spawns in flight")
    G.press("F9"); G.run(6); is_clean(G)
end)

test("stop mid-round, restart, menu stop and restore_all all clean up", function(G)
    G.press("F9"); G.run(12); G.press("F9"); G.run(2); is_clean(G)
    G.press("F9"); G.run(8); G.keys.SHIFT = "held"; G.press("F9"); G.keys.SHIFT = nil
    G.run(6); eq(#G.alive("ped"), 6, "infected after restart"); eq(#G.alive("car"), 4)
    G.menu.start_stop(); G.run(2); is_clean(G)
    G.press("F9"); G.run(8); G.listeners["vise.mods.restore_all"](); G.run(2); is_clean(G)
end)

test("the hospital's loading screen and scene do not end the run", function(G)
    G.press("F9"); until_logged(G, "player died in round 1", 120)
    G.faded = true; G.run(2); G.cutscene = true; G.ents[G.player].dead = false; G.run(6)
    G.faded = false; G.run(3); eq(G.logged("Stopped"), 0, "stops")
    G.cutscene = false; until_logged(G, "round 2", 10); until_logged(G, "bite 1 of 3", 90, 2)
end)

test("the hospital bill is paid back once, however late it is charged", function(G)
    for i, late in ipairs({ 0, 9 }) do
        G.bank = 100000
        G.press("F9"); until_logged(G, "player died", 120, i); G.run(3)
        G.ents[G.player].dead = false; G.run(late); G.bank = G.bank - 15000
        G.run(20); eq(G.bank, 100000, "bank"); eq(G.credits, i, "credits")
        G.press("F9"); G.run(1)
    end
end)

test("stopping right after a death still pays the bill back", function(G)
    G.press("F9"); until_logged(G, "player died", 120); G.run(3)
    G.ents[G.player].dead = false; G.bank, G.wallet = G.bank - 15000, G.wallet - 100
    G.press("F9"); G.run(10); eq(G.bank, 100000); eq(G.wallet, 500); is_clean(G)
end)

test("another save's money, or no bill at all, is left alone", function(G)
    G.press("F9"); until_logged(G, "player died", 120); G.run(3); G.ents[G.player].dead = false
    G.bank = 20; G.run(40); eq(G.bank, 20); eq(G.credits, nil, "credits")
end)

test("no police and no rating loss while it runs, all given back after", function(G)
    G.max_wanted = 5; G.score, G.breaks = -20.0, 1
    G.press("F9"); G.run(6); eq(G.max_wanted, 0); eq(G.ignored, true); eq(G.witnesses_off, true)
    G.wanted, G.score, G.breaks = 3, -45.0, 2; G.run(0.5)
    eq(G.wanted, 0, "wanted"); eq(G.score, -20.0, "score"); eq(G.breaks, 1, "breaking points")
    G.score = -60.0; G.press("F9"); eq(G.score, -20.0); eq(G.max_wanted, 5)
    G.max_wanted = 6; G.run(1); is_clean(G)
end)

test("a better rating earned meanwhile is kept", function(G)
    G.score = -20.0; G.press("F9"); G.run(3); G.score = -10.0; G.run(2); G.press("F9"); eq(G.score, -10.0)
end)

test("police settings wait for a player to be given back to", function(G)
    G.press("F9"); G.run(6); G.no_player = true; G.press("F9"); G.run(1); eq(G.max_wanted, 0)
    G.no_player = false; G.run(1); is_clean(G)
end)

test("empty street cars burn without ever exploding, and stop puts them out", function(G)
    local near, far, mine = G.street_car(20, 0), G.street_car(55, 0), G.street_car(10, 5)
    local close, train, story = G.street_car(3, 0), G.street_car(0, 25), G.street_car(25, 5)
    G.last_car, train.model, story.mission = mine.h, "train", true
    G.los = false -- nobody can bite, so the player lives through the whole test
    G.press("F9"); G.run(30)
    assert(near.engine <= 0.1, "the near car is not burning")
    for name, e in pairs({ far = far, mine = mine, close = close, train = train, story = story }) do
        eq(e.engine, 1.0, name .. " car engine")
    end
    G.ents[G.player].y = 1000; G.run(1); G.ents[G.player].y = 0
    G.press("F9"); G.run(20); eq(near.engine, 1.0, "engine after stop"); is_clean(G)
end)

test("street cars do not explode while the player lies dead or after a respawn", function(G)
    local car = G.street_car(20, 0); G.press("F9"); until_logged(G, "player died", 120)
    assert(car.engine <= 0.1, "not burning"); G.run(12); eq(car.engine, 1.0, "engine after the round")
end)

test("no more than twelve street cars burn at once", function(G)
    for i = 1, 30 do G.street_car(8 + i, 0) end
    G.press("F9"); G.run(10)
    local n = 0
    for _, e in ipairs(G.alive("street")) do if e.engine <= 0.15 then n = n + 1 end end
    eq(n, 12, "burning")
end)

test("drivers panic: some bail out and leave a burning car, the rest drive off", function(G)
    for i = 1, 10 do G.street_car(10 + 3 * i, 3, true) end
    G.press("F9"); G.run(4)
    local ran, bailed = 0, 0
    for _, e in ipairs(G.alive("driver")) do
        if e.fleeing then ran = ran + 1 end
        if e.bailed then bailed = bailed + 1 end
    end
    assert(ran > 0 and bailed > 0, "ran " .. ran .. ", bailed " .. bailed); eq(ran + bailed, 10, "panicking")
    for _, e in ipairs(G.alive("street")) do if e.driver then eq(e.engine, 1.0, "a driven car burns") end end
    assert(G.density > 0, "no traffic left to panic")
end)

test("a street car the game deletes is never touched again", function(G)
    local e = G.street_car(20, 0); G.press("F9"); G.run(5); e.deleted = true; G.run(5); G.press("F9"); G.run(1)
end)

test("close infected fight, and tapping out breaks a grab", function(G)
    G.press("F9"); until_logged(G, "grabbed", 60); G.run(0.05)
    eq(G.ents[G.player].max_speed, 0.0, "held"); assert(G.shows("GRABBED!"), "no prompt")
    local fighting = 0
    for _, e in ipairs(G.alive("ped")) do if e.fights then fighting = fighting + 1 end end
    assert(fighting > 0, "nobody is fighting")
    for i = 1, 5 do G.press(i % 2 == 0 and "SPACE" or "PAD_A") end
    eq(G.logged("broke free"), 1); eq(G.logged("bite 1"), 0, "bites"); eq(G.ents[G.player].max_speed, nil)
    G.run(1.5); eq(G.logged("grabbed"), 1, "grabbed again too soon")
    until_logged(G, "bite 1", 20)
end)

test("a grab ends when the infected dies, falls, or the mode stops", function(G)
    local function grabber()
        for _, e in ipairs(G.alive("ped")) do e.ragdoll = nil end
        local n = G.logged("grabbed"); until_logged(G, "grabbed", 60, n + 1)
    end
    G.press("F9"); grabber()
    for _, e in ipairs(G.alive("ped")) do e.ragdoll = true end
    G.run(0.1); eq(G.ents[G.player].max_speed, nil, "after a fall")
    grabber(); G.press("F9"); eq(G.ents[G.player].max_speed, nil, "after stop"); G.run(1); is_clean(G)
    G.press("F9"); grabber()
    for _, e in ipairs(G.alive("ped")) do e.dead = true end
    G.run(0.1); eq(G.ents[G.player].max_speed, nil, "after death"); eq(G.logged("bite 1"), 0, "bites")
end)

test("the siren loops quietly, stops on pause and stop, and follows the menu", function(G)
    G.press("F9"); G.run(2); eq(G.siren(), 0.12); eq(G.sounds[1].file, "zombvies/siren.wav")
    G.run(36); assert(G.siren(), "did not repeat")
    G.menu.siren_up(); G.run(0.1); assert(G.siren() > 0.12, "not louder")
    G.menu.siren_down(); G.menu.siren_down(); G.run(0.1); assert(G.siren() < 0.12, "not quieter")
    G.paused = true; G.run(1); eq(G.siren(), nil, "while paused"); G.paused = false; G.run(1); assert(G.siren())
    G.menu.siren(false); G.run(0.1); eq(G.siren(), nil); G.menu.siren(true); G.run(0.1); assert(G.siren())
    G.press("F9"); G.run(1); eq(G.siren(), nil)
end)

test("a missing siren file is reported once and changes nothing else", function(G)
    G.no_sound = true; G.press("F9"); G.run(8); eq(G.logged("siren could not play"), 1); eq(#G.alive("ped"), 6)
end)

test("a cutscene stops the mode", function(G)
    G.press("F9"); G.run(8); G.cutscene = true; G.run(1); is_clean(G)
end)

test("losing the player for a while resets the round", function(G)
    G.press("F9"); G.run(8); G.no_player = true; G.run(4); eq(#G.alive("ped"), 0)
    G.no_player = false; until_logged(G, "round 2", 20)
end)

test("reloading the script cleans up", function(G)
    G.press("F9"); G.run(8); G.unload("reload"); is_clean(G)
end)

test("killing all six clears the round and keeps the wrecks", function(G)
    G.press("F9"); G.run(6)
    for _, e in ipairs(G.alive("ped")) do e.dead = true end
    until_logged(G, "Round 1 cleared", 3); until_logged(G, "round 2", 10); G.run(5)
    eq(#G.alive("ped"), 6, "infected in round 2"); eq(#G.alive("car"), 4, "wrecks in round 2")
end)

test("an infected the game removes, or one left far behind, is replaced", function(G)
    G.press("F9"); G.run(6)
    G.alive("ped")[1].vanished = true; G.run(3); eq(#G.alive("ped"), 7) -- the fake keeps the vanished one
    G.ents[G.player].x = 500; G.run(6)
    local near = 0
    for _, e in ipairs(G.alive("ped")) do if math.abs(e.x - 500) < 75 then near = near + 1 end end
    eq(near, 6, "infected near the player")
end)

test("infected that cannot follow fight, then walk straight", function(G)
    G.follow_works = false; G.press("F9"); until_logged(G, "now using fight", 10); until_logged(G, "bite 1", 60)
end)

test("with neither following nor fighting they still arrive", function(G)
    G.follow_works, G.fight_works = false, false; G.press("F9"); until_logged(G, "straight line", 15)
end)

test("rejected models: zombies fall back to civilians, none at all stops", function(G)
    for _, m in ipairs({ "ag_beuz_m_00", "ag_beuz_m_01", "ag_beuz_f_00" }) do G.bad_models[m] = true end
    G.menu.zombie_models(true); G.press("F9"); G.run(6); eq(#G.alive("ped"), 6)
    G.press("F9"); G.run(2)
    setmetatable(G.bad_models, { __index = function() return true end })
    G.press("F9"); G.run(2); is_clean(G); assert(G.logged("no infected models") == 1)
end)

test("a kill call that does nothing restarts the round", function(G)
    G.kill_works = false; G.press("F9"); until_logged(G, "did not die", 90); until_logged(G, "round 2", 20)
end)

test("a failing native is logged once and does not end the mod", function(G)
    G.explode = "PED::SET_PED_KEEP_TASK"; G.press("F9"); G.run(8)
    eq(#G.alive("ped"), 6); eq(G.logged("SET_PED_KEEP_TASK failed"), 1)
end)

test("starting in a vehicle or without a player is refused", function(G)
    G.ents[G.player].in_vehicle = true; G.press("F9"); G.run(1); is_clean(G)
    G.ents[G.player].in_vehicle = false; G.no_player = true; G.press("F9"); G.run(1); is_clean(G)
end)

test("smoke test reports and changes nothing", function(G)
    G.run(3)
    eq(G.logged("FAIL"), 0, "failures"); eq(G.logged("PASS"), 3, "passes")
    for name in pairs(G.calls) do
        assert(name:find("::GET_") or name:find("::IS_") or name:find("PLAYER_PED_ID"), "not read-only: " .. name)
    end
end, "mod/zombvies_smoke.luau")

print(string.format("\n%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
