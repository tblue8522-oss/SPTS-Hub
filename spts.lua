-- ============================================================
-- SPTS Hub V2 — Matcha Edition
-- Full-featured hub using JDUI library on Matcha VM.
-- ============================================================

pcall(function() if writefile then writefile("spts_boot.txt", "started at " .. tostring(os.clock()) .. "\n") end end) -- proves the file at least parsed
-- A previous run of this script is shut down first (loops, UI, drawings), so reloads never stack up
if _G.SPTS_HUB_STOP then pcall(_G.SPTS_HUB_STOP) end
_G.SPTS_HUB_STOP = nil

-- [1] Load JDUI (sets _G.JDUI since loadstring drops returns)
do
    local okLoad, errLoad = pcall(function()
        local src = httpget("https://raw.githubusercontent.com/jdev-studio/jdui/refs/heads/main/JDUI")
        local fn = loadstring(src)
        assert(fn, "JDUI source could not be compiled")
        fn()
    end)
    if not okLoad then warn("[SPTS Hub] JDUI load error: " .. tostring(errLoad)) end
end
local ui = _G.JDUI
_G.SPTS_HUB_STOP = function() pcall(function() ui:Destroy() end) end -- closing the UI == full unload

-- Every event connection goes through bind() so the unload can disconnect it
local conns = {}
local function bind(sig, fn)
    local safe = function(...) local ok, e = pcall(fn, ...); if not ok and _G.SPTS_ONERR then _G.SPTS_ONERR("event", e) end end
    local ok, c = pcall(function() return sig:Connect(safe) end)
    if ok and c then conns[#conns + 1] = c end
    return c
end
-- Debug log (readable from C:\matcha\workspace\spts_hub_log.txt) - Notify alone is easy to miss
local LOG_FILE = "spts_hub_log.txt"
pcall(function() if writefile then writefile(LOG_FILE, "") end end)
local logBytes = 0
local function dbg(msg)
    pcall(function()
        if not appendfile then return end
        local line = string.format("[%.1f] %s\n", os.clock(), tostring(msg))
        logBytes = logBytes + #line
        if logBytes > 200000 then -- keep the file small: a huge log makes every append slower over a long session
            logBytes = #line
            writefile(LOG_FILE, "[log trimmed]\n")
        end
        appendfile(LOG_FILE, line)
    end)
end
dbg("script loaded")
-- Toggle state: GetValue returned nil for the Save=false toggles, so mirror them from their callbacks
local flagMirror = { smartFarm = false, autoKill = false, mouseDebug = false }
local function isOn(name)
    local v = ui:GetValue(name)
    if v == nil then v = flagMirror[name] end
    return v and true or false
end
local function setOn(name, v)
    flagMirror[name] = v and true or false
    pcall(function() ui:SetValue(name, v) end)
end
assert(ui, "JDUI failed to load — make sure Matcha Drawing API is available")

ui:SetTitle("SPTS Hub")
ui:SetSubtitle("Matcha v2.0")
ui:Center()

-- [2] Services
local Players     = game:GetService("Players")
local RunService  = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local LocalPlayer = Players.LocalPlayer

-- Matcha compatibility: wrap executor globals that may not exist
local _keypress   = typeof(keypress) == "function" and keypress or function() end
local _keyrelease = typeof(keyrelease) == "function" and keyrelease or function() end
local _firesignal = typeof(firesignal) == "function" and firesignal or function() end

-- [3] Constants
local ZERO = Vector3.new(0, 0, 0)
local SAFE_SPOT = Vector3.new(491.37, 249.19, 705.80)

local SUFFIXES = {
    K = 1e3, M = 1e6, B = 1e9, T = 1e12,
    QA = 1e15, QI = 1e18, SX = 1e21, SP = 1e24, OC = 1e27,
}
local ORDER = {
    {1e27,"Oc"},{1e24,"Sp"},{1e21,"Sx"},{1e18,"Qi"},
    {1e15,"Qa"},{1e12,"T"},{1e9,"B"},{1e6,"M"},{1e3,"K"},
}

-- [4] Stat Definitions
local STAT_KEYS  = { "BT", "FS", "PP", "MS", "JF" }
local STAT_NAMES = { "Body Toughness","Fist Strength","Psychic Power","Movement Speed","Jump Force" }
local KEY_TO_IDX = {}
local NAME_TO_KEY = {}
for i, k in ipairs(STAT_KEYS) do
    KEY_TO_IDX[k] = i
    NAME_TO_KEY[STAT_NAMES[i]] = k
end

local STATS = {
    { key="BT", name="Body Toughness", track="BodyToughness", info="BTTxt" },
    { key="FS", name="Fist Strength",  track="FistStrength",  info="FSTxt" },
    { key="PP", name="Psychic Power",  track="PsychicPower",  info="PPTxt" },
    { key="MS", name="Movement Speed", track="MovementSpeed", info="MSTxt" },
    { key="JF", name="Jump Force",     track="JumpForce",     info="JFTxt" },
}

-- [5] Training Areas — name, position, requirement, multiplier
-- Positions cross-checked with dump Training_Collisions + StarFSTraining
local SPOTS = {
    BT = {
        { "Water",           Vector3.new(367.01, 249.73, -444.98),   100,     5 },
        { "Fire Bath",       Vector3.new(356.39, 263.72, -493.12),   1e4,     10 },
        { "Ice Part",        Vector3.new(1635.67, 259.43, 2247.51),  1e5,     20 },
        { "Tornado",         Vector3.new(-2302.68, 977.26, 1070.85), 1e6,     50 },
        { "Lava",            Vector3.new(-2042.27, 714.27, -1891.71), 1e7,    100 }, -- lava lake (saved with PosSaver)
        { "Green Fire",      Vector3.new(-246.41, 286.79, 978.00),   1e9,     2000 },
        { "Acid",            Vector3.new(-283.85, 281.41, 990.84),   1e11,    4e4 },
        { "Red Acid Pool",   Vector3.new(-279.82, 281.42, 1008.83),  1e12,    8e5 },
    },
    FS = {
        { "Rock",            Vector3.new(434.52, 249.19, 989.29),    0,       10 },
        { "Crystal",         Vector3.new(-2271.60, 1943.37, 1047.42),0,       100 },
        { "Blue Star",       Vector3.new(1176.42, 4789.35, -2292.91),1e9,     2000 },
        { "Green Star",      Vector3.new(1379.38, 9274.39, 1649.02), 1e11,    4e4 },
        { "Red Star",        Vector3.new(-367.60, 15735.21, -9.66),  1e12,    8e5 },
    },
    PP = {
        { "Area 3",          Vector3.new(-2534.12, 5486.57, -534.72),1e6,     100 },
        { "Area 4",          Vector3.new(-2565.61, 5501.04, -441.12),1e9,     1e4 },
        { "Area 5",          Vector3.new(-2587.61, 5519.79, -504.72),1e12,    1e6 },
        { "Area 6",          Vector3.new(-2547.22, 5412.38, -490.26),1e15,    1e8 },
        { "Area 7",          Vector3.new(-2567.38, 5522.14, -543.51),1e17,    2e9 },
        { "Area 8",          Vector3.new(-2598.00, 5517.78, -452.64),1e19,    4e10 },
        { "Area 9",          Vector3.new(-2609.38, 5555.60, -557.43),1e21,    8e11 },
        { "Area 10",         Vector3.new(-2643.29, 5570.65, -430.28),2.5e23,  6e13 },
        { "Area 11",         Vector3.new(-2638.61, 5551.16, -506.82),6e25,    5e15 },
        { "Area 12",         Vector3.new(-2740.98, 5631.55, -545.51),1.5e28,  4e17 },
    },
    MS = { { "Gym Treadmill", Vector3.new(-525.10, 253.06, 1454.39), 0, 1 } }, -- Y lowered: the dump Y was ~12 studs above where the character rests
    JF = { { "Gym Trampoline", Vector3.new(-458.88, 252.29, 1485.72), 0, 1 } },
}

local ACTIVE_CHAIN = { level = 0 } -- (unused: chains are part of the BT ladder now)
local function spotReqRaw(statKey, idx)
    local sp = SPOTS[statKey] and SPOTS[statKey][idx]
    return sp and sp[3] or 0
end
-- "Safe Body Toughness farm" (Settings): an area only counts as usable at 3x its requirement
local function spotReq(statKey, idx)
    local r = spotReqRaw(statKey, idx)
    if statKey == "BT" and ui:GetValue("safeBT") == true then r = r * 3 end
    return r
end

-- [6] NPCs — all 10 tiers from MonsterSpawns dump
local NPCS = {
    Bully     = { tier=1,  mark="PrisonerBeard", safe=SAFE_SPOT,
                  spawn=Vector3.new(434.40, 246.69, 698.28), req="65M TP",  diff="EASY" },
    Gangster  = { tier=2,  mark="Dreadlocks",
                  safe=Vector3.new(-349.70, 248.69, -111.95),
                  spawn=Vector3.new(-349.70, 248.69, -111.95), req="12B TP", diff="EASY" },
    Crusher   = { tier=3,  mark=nil,
                  safe=Vector3.new(-316.46, 246.87, -670.98),
                  spawn=Vector3.new(-316.46, 246.87, -670.98), req="1.03T TP", diff="EASY" },
    Scarface  = { tier=4,  mark=nil,
                  safe=Vector3.new(-2277.04, 243.58, 636.30),
                  spawn=Vector3.new(-2277.04, 243.58, 636.30), req="7.8T TP", diff="EASY" },
    ["The Bolt"] = { tier=5, mark=nil,
                  safe=Vector3.new(497.47, 1245.02, 897.28),
                  spawn=Vector3.new(497.47, 1245.02, 897.28), req="420T TP", diff="EASY" },
    Primal    = { tier=6,  mark=nil,
                  safe=Vector3.new(782.09, 2675.26, -2899.48),
                  spawn=Vector3.new(782.09, 2675.26, -2899.48), req="41.5Qa TP", diff="HARD" },
    Rogue     = { tier=7,  mark=nil,
                  safe=Vector3.new(980.67, 244.84, -2311.55),
                  spawn=Vector3.new(980.67, 244.84, -2311.55), req="21.5Qi TP", diff="IMPOSSIBLE" },
    Slayer    = { tier=8,  mark=nil,
                  safe=Vector3.new(0,0,0),
                  spawn=Vector3.new(0,0,0), req="490Qi TP", diff="IMPOSSIBLE" },
    Champion  = { tier=9,  mark=nil,
                  safe=Vector3.new(-2241.96, 244.58, -1866.88),
                  spawn=Vector3.new(-2241.96, 244.58, -1866.88), req="60Sx TP", diff="IMPOSSIBLE" },
    Overlord  = { tier=10, mark=nil,
                  safe=Vector3.new(-2008.96, 245.08, -1878.03),
                  spawn=Vector3.new(-2008.96, 245.08, -1878.03), req="204Sp TP", diff="IMPOSSIBLE" },
}
local NPC_NAMES = {}
for n in pairs(NPCS) do NPC_NAMES[#NPC_NAMES+1] = n end
table.sort(NPC_NAMES, function(a,b) return (NPCS[a].tier or 0) < (NPCS[b].tier or 0) end)

-- [7] Main Quests (T1–T30)
local QUESTS = {
    { tier=1,  tasks={{stat="FS",target=20},{stat="BT",target=20}} },
    { tier=2,  tasks={{stat="MS",target=20},{stat="JF",target=20}},
      unlocks="Psychic Power tool" },
    { tier=3,  tasks={{stat="PP",target=100}},
      unlocks="Invisibility + the Rock" },
    { tier=4,  tasks={{stat="FS",target=1e3}},
      unlocks="Energy Sphere Punch" },
    { tier=5,  tasks={{stat="BT",target=1e3}},
      unlocks="Damage Reflection + key rebinding" },
    { tier=6,  tasks={{stat="MS",target=1e3},{stat="PP",target=1e3}},
      unlocks="Run On Water + leg weights" },
    { tier=7,  tasks={{stat="JF",target=1e3}},
      unlocks="Speed while AFK" },
    { tier=8,  tasks={{stat="MS",target=1e4}},
      unlocks="Teleport" },
    { tier=9,  tasks={{stat="JF",target=1e4},{stat="PP",target=1e4}},
      unlocks="Fly" },
    { tier=10, tasks={{stat="FS",target=1e5}},
      unlocks="Bullet Punch (Beam)" },
    { tier=11, tasks={{stat="PP",target=1e5}},
      unlocks="Soul Attack" },
    { tier=12, tasks={{stat="FS",target=1e6},{stat="BT",target=1e6},{stat="PP",target=1e6}},
      unlocks="Conceal Aura" },
    { tier=13, tasks={{stat="BT",target=1e7},{stat="PP",target=1e7}} },
    { tier=14, tasks={{stat="FS",target=5e7},{stat="MS",target=5e5}},
      unlocks="Dash" },
    { tier=15, tasks={{stat="BT",target=1e8},{action="defeat",npc="Bully",count=10}},
      unlocks="150 Shards" },
    { tier=16, tasks={{stat="PP",target=5e8}},
      unlocks="Collection Reward + Hide Equipment" },
    { tier=17, tasks={{stat="MS",target=1e6},{stat="JF",target=1e6},{stat="PP",target=1e9}},
      unlocks="Beginner Wings" },
    { tier=18, tasks={{stat="FS",target=1e9},{stat="BT",target=1e9}},
      unlocks="Hide Wings" },
    { tier=19, tasks={{stat="PP",target=1e11}},
      unlocks="Disciple Presence" },
    { tier=20, tasks={{stat="FS",target=1e10},{stat="BT",target=1e11}},
      unlocks="Hide Presence" },
    { tier=21, tasks={{stat="FS",target=1e11},{stat="BT",target=6e12},{stat="PP",target=5e11}} },
    { tier=22, tasks={{stat="FS",target=1e12},{stat="BT",target=2.5e13},{stat="PP",target=5e12}},
      unlocks="Chains" },
    { tier=23, tasks={{stat="FS",target=2.5e14},{stat="BT",target=2e14},{stat="PP",target=5e13}},
      unlocks="Dumbbells" },
    { tier=24, tasks={{stat="FS",target=5e15},{stat="BT",target=3e15},{stat="PP",target=2e15}},
      unlocks="Hammer Strike" },
    { tier=25, tasks={{stat="PP",target=1e17}},
      unlocks="Sword Array" },
    { tier=26, tasks={{stat="FS",target=2.5e17},{stat="PP",target=2e18},{stat="MS",target=1e8},{stat="JF",target=1e8}} },
    { tier=27, tasks={{stat="BT",target=2e17},{stat="PP",target=2e19}} },
    { tier=28, tasks={{stat="FS",target=1e19},{stat="BT",target=5e18},{action="defeat",npc="Rogue",count=10}} },
    { tier=29, tasks={{stat="BT",target=2.5e20},{stat="PP",target=1e21}},
      unlocks="Killing Intent" },
    { tier=30, tasks={{stat="FS",target=4e20},{stat="BT",target=2e21},{stat="PP",target=2.499e22}} },
}

-- [8] Skills — real internal names from SkillFrame dump
local SKILLS = {
    { name="Walk/Run",             internal="WalkRunToggle",    tier=0,  stat="MS" },
    { name="Punch",                internal="Punch",            tier=0,  stat="FS" },
    { name="Invisibility",         internal="Invisibility",     tier=3,  stat="PP",  key="T" },
    { name="Sphere Punch",         internal="SpherePunch",      tier=4,  stat="FS",  key="R" },
    { name="Damage Reflection",    internal="DamageReflection", tier=5,  stat="BT",  key="passive" },
    { name="Water Run",            internal="WaterRun",         tier=6,  stat="MS",  key="passive" },
    { name="Teleport",             internal="Teleport",         tier=8,  stat="MS",  key="V" },
    { name="Fly (Double Jump)",    internal="Fly",              tier=9,  stat="JF",  key="double jump" },
    { name="Bullet Punch",         internal="BulletPunch",      tier=10, stat="FS",  key="F" },
    { name="Soul Attack",          internal="SoulAttack",       tier=11, stat="PP",  key="B" },
    { name="Aura Toggle",          internal="AuraToggle",       tier=12 },
    { name="Killing Intent Aura",  internal="KillingIntentAura",tier=12 },
    { name="Dash",                 internal="Dash",             tier=14, key="shift" },
    { name="Soul Reap",            internal="SoulReap",         tier=0,  stat="PP" },
    { name="Hellfire",             internal="Hellfire",          tier=0,  stat="PP" },
    { name="Frost Wraith",         internal="FrostWraithSkill",  tier=0 },
    { name="Infernal Chain",       internal="InfernalChainSkill",tier=0 },
}

-- [9] Chains (BT loop): after Red Acid Pool, loop back to Ice Bath with next chain.
-- Chain raises all BT area requirements. Unlocks at Quest T22.
local CHAINS = {
    -- req = BT needed for BT area 1 while that chain is on (from the player): no chain 100, then:
    { name = "Chain I",    mult = 3e5,    req = 25e12 },    -- 25T BT
    { name = "Chain II",   mult = 8e7,    req = 60e15 },    -- 60Qa BT
    { name = "Chain III",  mult = 2e10,   req = 150e18 },   -- 150Qi BT
    { name = "Chain IV",   mult = 5e12,   req = 399.99e21 },-- 399.99Sx BT
}

-- BT ladder: every BT area alone, then every area again with Chain I..IV (each chain multiplies the area
-- requirement: area 1 = chain BT, x2.65 per area step). Entry = { name, pos, reqBT, mult, chainTier }.
-- The list is ascending by requirement, so "best area" and "next area" work on one simple ladder.
local BT_BASE = SPOTS.BT
local CHAIN_AREA_STEP = 2.464
-- Measured in game (Chain I): Acid shows "Min Req 5.597Qa+", Red Acid Pool "13.79Qa+" with Chain I base 25T:
-- 25T * step^6 = 5.597Qa and 25T * step^7 = 13.79Qa  =>  step = 2.464 (the old 2.65 put Red Acid Pool at 22.9Qa,
-- so the farm stayed in the green zone although the red one was already unlocked)
local function rebuildBTLadder() -- also called when the game's own chain requirements are read (learnChainReqs)
    local ladder = {}
    for _, sp in ipairs(BT_BASE) do ladder[#ladder + 1] = { sp[1], sp[2], sp[3], sp[4], 0 } end
    for c, ch in ipairs(CHAINS) do
        for i, sp in ipairs(BT_BASE) do
            ladder[#ladder + 1] = { ch.name .. " + " .. sp[1], sp[2], ch.req * CHAIN_AREA_STEP ^ (i - 1), sp[4] * ch.mult, c }
        end
    end
    SPOTS.BT = ladder
end
rebuildBTLadder()

-- [10] Dumbbells (FS boost): unlocks at Quest T23 (250T FS).
local DUMBBELLS = {
    { name = "Dumbbell I",    mult = 3.5e7,   req = 250e12 },  -- 250T FS
    { name = "Dumbbell II",   mult = 7e8,     req = 30e15 },   -- 30Qa FS
    { name = "Dumbbell III",  mult = 1.3e10,  req = 3e18 },    -- 3Qi FS
    { name = "Dumbbell IV",   mult = 2.5e11,  req = 300e18 },  -- 300Qi FS
    { name = "Dumbbell V",    mult = 5e12,    req = 35e21 },   -- 35Sx FS
    { name = "Dumbbell VI",   mult = 1e14,    req = 3.5e24 },  -- 3.5Sp FS
    { name = "Dumbbell VII",  mult = 1.8e15,  req = 400e24 },  -- 400Sp FS
}

-- [11] Weights (MS/JF boost): unlocks at Quest T6.
-- req = max(MS needed, JF needed) — both must be met in-game.
local WEIGHTS = {
    { name = "100 LB",    mult = 2,     reqMS = 100,  reqJF = 500 },
    { name = "1 TON",     mult = 5,     reqMS = 5e3,  reqJF = 1e4 },
    { name = "10 TON",    mult = 10,    reqMS = 1e4,  reqJF = 2e4 },
    { name = "100 TON",   mult = 20,    reqMS = 5e4,  reqJF = 5e4 },
    { name = "1K TON",    mult = 50,    reqMS = 2.5e5,reqJF = 2.5e5 },
    { name = "10K TON",   mult = 100,   reqMS = 1e6,  reqJF = 1e6 },
    { name = "100K TON",  mult = 250,   reqMS = 5e6,  reqJF = 5e6 },
    { name = "1M TON",    mult = 500,   reqMS = 25e6, reqJF = 25e6 },
    { name = "10M TON",   mult = 1000,  reqMS = 1e8,  reqJF = 1e8 },
}

-- [12] Gang tiers for shard farming (from MonsterSpawns CenterPart positions)
local GANGS = {}
for _, name in ipairs(NPC_NAMES) do
    local cfg = NPCS[name]
    GANGS[#GANGS+1] = { name = name, tier = cfg.tier, area = cfg.spawn, req = cfg.req, diff = cfg.diff }
end

-- ============================================================
-- Utility
-- ============================================================
local function parseNumber(s)
    if not s then return nil end
    s = tostring(s):gsub("<[^>]->",""):gsub(",",""):gsub("%s","")
    local n, suf = s:match("^([%d%.]+[eE]?[%+%-]?%d*)(%a*)$")
    n = tonumber(n)
    if not n then return nil end
    if suf == "" then return n end
    return n * (SUFFIXES[suf:upper()] or 1)
end

local function fmt(n)
    if not n or n == 0 then return "0" end
    for i, u in ipairs(ORDER) do
        if math.abs(n) >= u[1] then
            local txt = string.format("%.3g", n / u[1])
            -- 999.6K would print as "1e+03K": roll over into the next bigger unit
            if math.abs(tonumber(txt) or 0) >= 1000 and i > 1 then
                local up = ORDER[i - 1]
                return string.format("%.3g%s", n / up[1], up[2])
            end
            return txt .. u[2]
        end
    end
    return tostring(math.floor(n + 0.5))
end

local function fmtTime(m)
    if not m or m <= 0 then return "--" end
    if m > 525600 then return ">1y" end
    if m < 1 then return "<1m" end
    if m < 60 then return string.format("%.0fm", m) end
    return string.format("%dh %dm", math.floor(m/60), math.floor(m%60))
end

local function dist(a, b) return (a - b).Magnitude end

-- (0,0,0) is a placeholder for "position unknown" (e.g. Slayer) — never teleport there
local function validPos(v)
    return v ~= nil and v.Magnitude > 1
end

-- Screen projection: Matcha global WorldToScreen if present, camera method as fallback
local function w2s(pos)
    if typeof(WorldToScreen) == "function" then
        local ok, a, b = pcall(WorldToScreen, pos)
        if ok and a then
            return Vector2.new(a.X, a.Y), (b ~= false)
        end
    end
    local cam = workspace.CurrentCamera
    if not cam then return Vector2.new(0, 0), false end
    local ok, p3, on = pcall(function() return cam:WorldToScreenPoint(pos) end)
    if not ok or not p3 then return Vector2.new(0, 0), false end
    return Vector2.new(p3.X, p3.Y), on and p3.Z > 0
end

local function spotNames(statKey)
    local out = {}
    for _, sp in ipairs(SPOTS[statKey] or {}) do out[#out+1] = sp[1] end
    return out
end

local function spotByName(statKey, name)
    for i, sp in ipairs(SPOTS[statKey] or {}) do
        if sp[1] == name then return i, sp end
    end
    return 1, (SPOTS[statKey] or {})[1]
end

local readStat -- forward declaration

local function bestSpotForStat(statKey)
    local spots = SPOTS[statKey]
    if not spots or #spots == 0 then return 1 end
    local curVal = readStat and readStat(statKey) or 0
    local best = 1
    for i, sp in ipairs(spots) do
        if curVal >= spotReq(statKey, i) then best = i end
    end
    return best
end

-- True when the stat is below the requirement of even the first area: nothing to walk to, so the
-- character trains in place with the tool (push up for BT, meditate for PP) instead of standing in an area it cannot use
local function noAreaUsable(statKey)
    local spots = SPOTS[statKey]
    if not spots or #spots == 0 then return false end
    local v = readStat and readStat(statKey)
    if not v then return false end -- stats not read yet: keep the old behaviour
    return v < spotReq(statKey, 1)
end

-- Equipment helpers: find best equippable tier, equip tool by name




-- Combat calculator: can you one-shot this NPC?


-- ============================================================
-- Game Reading
-- ============================================================
local function getUI()
    local pg = LocalPlayer:FindFirstChild("PlayerGui")
    local sg = pg and pg:FindFirstChild("ScreenGui")
    local track = sg and sg:FindFirstChild("ProgressTrack_Frame")
    local menu  = sg and sg:FindFirstChild("MenuFrame")
    return track, menu and menu:FindFirstChild("InfoFrame")
end

readStat = function(key)
    local track, info = getUI()
    for _, st in ipairs(STATS) do
        if st.key == key then
            local t = track and track:FindFirstChild(st.track)
            local l = t and t:FindFirstChild("PercentLabel")
            if l then
                local v = parseNumber(l.Text:match(":%s*([^/]+)/"))
                if v then return v end
            end
            local m = info and info:FindFirstChild(st.info)
            if m then return parseNumber(m.Text:match(":%s*(.+)$")) end
        end
    end
end

local function readMult(key)
    local _, info = getUI()
    local m = info and info:FindFirstChild(key .. "MultiplierTxt")
    return m and m.Text or "x1"
end

-- ============================================================
-- Quest Progress — LIVE from GUI (MainQuestFrame > MaxFrame*)
-- Falls back to hardcoded QUESTS table when GUI is unavailable
-- ============================================================
local function getQuestFrame()
    local pg = LocalPlayer:FindFirstChild("PlayerGui")
    if not pg then return nil end
    for _, gui in ipairs(pg:GetChildren()) do
        if gui:IsA("ScreenGui") then
            local mqf = gui:FindFirstChild("MainQuestFrame")
            if mqf then return mqf, gui end
        end
    end
    return nil
end

local function readLiveQuests()
    local mqf = getQuestFrame()
    if not mqf then return nil end
    local tasks = {}
    local i = 1
    while ui.Alive do
        local frame = mqf:FindFirstChild("MaxFrame" .. i)
        if not frame then break end
        local questTxt = frame:FindFirstChild("QuestTxt")
        local progTxt  = frame:FindFirstChild("ProgTxt")
        local claimBtn = frame:FindFirstChild("ClaimBtn")
        if questTxt and progTxt then
            local qText = questTxt.Text or ""
            local pText = progTxt.Text or ""
            -- ClaimBtn.Text is ALWAYS "Done" (it's the button label, not a status).
            -- Completion is determined solely by cur >= target from ProgTxt.
            local cur, target = pText:match("^(.+)%s*/%s*(.+)$")
            cur = parseNumber(cur)
            target = parseNumber(target)
            local completed = cur ~= nil and target ~= nil and target > 0 and cur >= target
            local statKey = nil
            -- Aliases for quest text that doesn't match the full stat name
            local QUEST_ALIASES = {
                ["jump ability"] = "JF", ["jump force"] = "JF",
                ["run speed"] = "MS", ["movement speed"] = "MS",
                ["psychic"] = "PP", ["fist strength"] = "FS",
                ["body toughness"] = "BT",
            }
            local qLow = qText:lower()
            for alias, key in pairs(QUEST_ALIASES) do
                if qLow:find(alias, 1, true) then statKey = key; break end
            end
            if not statKey then
                for _, sn in ipairs(STAT_NAMES) do
                    if qLow:find(sn:lower(), 1, true) then
                        statKey = NAME_TO_KEY[sn]; break
                    end
                end
            end
            local isNpc = qText:lower():find("defeat") or qText:lower():find("kill")
            if isNpc then
                local count = target and math.floor(target) or 0
                local npcName = qText:match("[Dd]efeat%s+%d+%s+(.+)") or qText:match("[Kk]ill%s+%d+%s+(.+)") or "NPC"
                npcName = npcName:gsub("%s*$","")
                tasks[#tasks+1] = {
                    action = "defeat", npc = npcName, count = count,
                    cur = cur or 0, target = target or count,
                    done = completed,
                    raw = qText
                }
            elseif statKey then
                tasks[#tasks+1] = {
                    stat = statKey, cur = cur or 0, target = target or 0,
                    done = completed,
                    raw = qText
                }
            else
                tasks[#tasks+1] = {
                    raw = qText, cur = cur or 0, target = target or 0,
                    done = completed
                }
            end
        end
        i = i + 1
    end
    return #tasks > 0 and tasks or nil
end

local function getQuestProgress()
    local liveTasks = readLiveQuests()
    if liveTasks then
        local allDone = true
        for _, t in ipairs(liveTasks) do
            if not t.done then allDone = false; break end
        end
        -- allDone = quest finished but not claimed yet (not "all quests complete")
        return { tier = "LIVE", tasks = liveTasks, live = true, ready = allDone }, liveTasks
    end
    for _, q in ipairs(QUESTS) do
        local allDone = true
        local tasks = {}
        for _, t in ipairs(q.tasks) do
            if t.stat then
                local cur = readStat(t.stat) or 0
                local done = cur >= t.target
                tasks[#tasks+1] = { stat = t.stat, cur = cur, target = t.target, done = done }
                if not done then allDone = false end
            elseif t.action == "defeat" then
                tasks[#tasks+1] = { action = "defeat", npc = t.npc, count = t.count, done = false }
                allDone = false
            end
        end
        if not allDone then return q, tasks end
    end
    return nil, {}
end

-- First hardcoded quest whose stat tasks are not yet met (31 = all done).
-- Kill tasks cannot be read without the GUI, so they are treated as done here.
local function estimateQuestTier()
    for _, q in ipairs(QUESTS) do
        for _, t in ipairs(q.tasks) do
            if t.stat and (readStat(t.stat) or 0) < t.target then
                return q.tier
            end
        end
    end
    return 31
end

-- ============================================================
-- Movement & Noclip
-- ============================================================
local moveTarget   = nil
local moveTargetPin = false
local holdPos = nil -- pinned spots (floating stars): the character is held on the spot every frame
local noclipUserOn = false  -- user toggle (preserved across autoKill)
local noclipOn     = false  -- computed: moveTarget or noclipUserOn

local function refreshNoclip()
    noclipOn = (moveTarget ~= nil) or noclipUserOn
end

local function hrp()
    local c = LocalPlayer.Character
    return c and c:FindFirstChild("HumanoidRootPart")
end

local function alive()
    local c = LocalPlayer.Character
    local h = c and c:FindFirstChildOfClass("Humanoid")
    return h ~= nil and h.Health > 0
end

-- Matcha's CFrame.new only takes 0, 3, 6 or 12 numbers (no single Vector3 argument)
local function cfAt(v) return CFrame.new(v.X, v.Y, v.Z) end

local function setCFrame(part, cf)
    local ok = pcall(function() part.CFrame = cf end)
    if not ok then pcall(function() part:PivotTo(cf) end) end
end

local function setCharCollide(on)
    local c = LocalPlayer.Character
    if not c then return end
    for _, part in ipairs(c:GetDescendants()) do
        if part:IsA("BasePart") and part.Name ~= "Handle" then
            pcall(function() part.CanCollide = on end)
        end
    end
end

-- Arrived = within 3 studs (3D). The farm loop only re-sends the character when it drifted further away.
local ARRIVE_DIST, REMOVE_DIST = 3, 10
local function nearTarget(pos, target, r)
    return dist(pos, target) < (r or ARRIVE_DIST)
end

local function moveTo(pos, pin)
    moveTarget = pos
    moveTargetPin = pin == true
    if holdPos and (not moveTargetPin or dist(holdPos, pos) > 3) then holdPos = nil end
    refreshNoclip()
end
local function stopMove() moveTarget = nil; moveTargetPin = false; holdPos = nil; refreshNoclip() end
local function teleport(pos) moveTo(pos) end

local function speedFor(d)
    if d > 800 then return 1500
    elseif d > 400 then return 1200
    elseif d > 150 then return 800
    elseif d > 60 then return 400
    elseif d > 20 then return 180
    else return 85 end
end

local lastLoopErr = {}
local function loopErr(name, err)
    local msg = tostring(err)
    if lastLoopErr[name] ~= msg then
        lastLoopErr[name] = msg
        dbg("ERROR " .. name .. ": " .. msg)
        pcall(function() ui:Notify({ Title = name .. " error", Content = msg:sub(1, 160) }) end)
    end
end

-- Every background loop runs through spawnSafe: an uncaught error used to kill that loop for the rest of the
-- session (farming, watchdog or the banner just stopped after a while). Now it is logged once and the loop restarts.
local spawnSafe
do
    local raw = task.spawn
    spawnSafe = function(name, fn)
        return raw(function()
            local fails = 0
            while ui.Alive do
                local t0 = os.clock()
                local ok, err = pcall(fn)
                if ok then return end
                loopErr(name, err)
                fails = os.clock() - t0 > 30 and 1 or fails + 1
                task.wait(math.min(fails, 10))
            end
        end)
    end
    _G.SPTS_ONERR = function(name, err) loopErr(name, err) end
end

do
    -- stuck detection: no progress toward the same target for 3s -> hop up, then jump to target, then give up
    local stuck = { target = nil, lastD = 0, lastT = 0, strikes = 0 }
    local lastClock = os.clock()
    local function moveStep(dtArg)
        -- real elapsed time keeps the glide speed constant even when frames are slow
        local nowC = os.clock()
        local dt = math.min(math.max(nowC - lastClock, 1/240), 0.25)
        lastClock = nowC
        local okM, errM = pcall(function()
        local target = moveTarget
        if target then
            local p = hrp()
            if p and alive() then
                local d = dist(p.Position, target)
                if nowC - (stuck.logT or 0) > 1 then
                    stuck.logT = nowC
                    dbg(string.format("move d=%.1f pos=(%.0f,%.0f,%.0f) target=(%.0f,%.0f,%.0f) dt=%.4f",
                        d, p.Position.X, p.Position.Y, p.Position.Z, target.X, target.Y, target.Z, dt))
                end
                if d < ARRIVE_DIST then
                    -- within 3 studs: the move is done, collision goes back on and gravity does the rest
                    setCharCollide(true)
                    if moveTargetPin then holdPos = target end
                    moveTarget = nil; refreshNoclip()
                    stuck.target = nil
                else
                    local clk = os.clock()
                    if not stuck.target or (stuck.target - target).Magnitude > 0.5 then
                        stuck.target, stuck.lastD, stuck.lastT, stuck.strikes = target, d, clk, 0
                    elseif clk - stuck.lastT >= 3 then
                        if stuck.lastD - d < 3 then
                            stuck.strikes = stuck.strikes + 1
                            if stuck.strikes == 1 then
                                setCFrame(p, cfAt(p.Position + Vector3.new(0, 30, 0)))
                            elseif stuck.strikes == 2 then
                                setCFrame(p, cfAt(target))
                            else
                                moveTarget = nil; refreshNoclip()
                                stuck.target = nil
                                warn("[SPTS Hub] movement stuck, target dropped")
                            end
                        else
                            stuck.strikes = 0
                        end
                        stuck.lastD, stuck.lastT = d, clk
                    end
                    -- plain number math (no .Unit / vector*scalar): Matcha's CFrame.new rejects odd vector results
                    local pp = p.Position
                    local dx, dy, dz = target.X - pp.X, target.Y - pp.Y, target.Z - pp.Z
                    local len = math.sqrt(dx * dx + dy * dy + dz * dz)
                    if len > 0.001 then
                        local k = math.min(speedFor(d) * dt, len) / len
                        setCFrame(p, CFrame.new(pp.X + dx * k, pp.Y + dy * k, pp.Z + dz * k))
                    end
                    pcall(function() p.Velocity = ZERO end)
                end
            end
        else
            stuck.target = nil
            if holdPos then
                local p = hrp()
                if p and alive() then
                    local dh = dist(p.Position, holdPos)
                    if dh > 60 then holdPos = nil -- respawned / teleported away
                    elseif dh > 0.3 then
                        setCFrame(p, cfAt(holdPos))
                        pcall(function() p.Velocity = ZERO end)
                    end
                end
            end
        end
        end)
        if not okM then loopErr("Move loop", errM) end
    end
    -- Tween-like glide: tiny time-based steps driven by every frame source we have. moveStep uses the
    -- real elapsed time, so extra callers only make the steps smaller and the motion smoother.
    local RS = game:GetService("RunService")
    local lastMS = 0
    local function moveStepOnce() -- up to 4 frame sources call this; one step per ~12 ms is enough (moveStep uses real dt)
        local n = os.clock()
        if n - lastMS < 0.012 then return end
        lastMS = n
        moveStep()
    end
    for _, evName in ipairs({ "Heartbeat", "RenderStepped", "Stepped" }) do
        bind(RS[evName], moveStepOnce)
    end
    spawnSafe("move-pump", function() while ui.Alive do task.wait(); moveStepOnce() end end)
end

spawnSafe("loop@778", function()
    local wasNoclip = false
    while ui.Alive do
        task.wait(0.1)
        local nc = (moveTarget ~= nil) or noclipOn
        if nc then
            setCharCollide(false)
        elseif wasNoclip then
            setCharCollide(true) -- give the character its collision back, otherwise it sinks through the floor
        end
        wasNoclip = nc
    end
end)

-- ============================================================
-- Runtime State
-- ============================================================
local state = {
    mainTrain  = "BT",
    sideTrain  = "MS", -- second stat trained at its gym spot while the dumbbell (FS, spot-free) is held: "MS", "JF" or nil
    spotIndex  = 1,
    goalTarget = 1e6,
    targetNPC  = "Bully",
    killCount  = 0,
    killStart  = os.clock(),
    lockedPos  = nil,
    respawnHoldUntil = 0,
    sessionStart = os.clock(),
    -- Equipment
    chainLevel    = 0,
    dumbbellLevel = 0,
    weightLevel   = 0,
    -- Multi-stat rotation
    rotationOn    = false,
    rotationStats = { "BT", "FS", "PP" },
    rotationIdx   = 1,
    rotationTimer = 300,
    rotationLast  = 0,
    -- Training timer
    timerEnd      = 0,
    timerNotified = false,
    -- Stat snapshot
    snapshot      = nil,
    -- Speed/jump
    speedBoost    = false,
    infJump       = false,
    -- Safety pause, measured spot rates
    pauseUntil    = 0,
    spotRates     = {},
    spotMeter     = nil,
    spotSuggested = {},
    chainLoopPending = false,
    tierSel       = {},
    tierWarned    = {},
    toolSeen      = {},
    tierAt        = {},
    tierRef       = {},
    tierTries     = {},
}

-- ---- Active-tier check: the UI does not show which tier is on, but the gain rate of the trained stat does.
-- After a pick the rate must clearly rise (new tier works); later it must not fall (tier got lost).
local rateSamples = {}
spawnSafe("loop@841", function()
    while ui.Alive do
        task.wait(0.5)
        pcall(function()
            if not isOn("smartFarm") or not alive() then return end
            local v = readStat(state.mainTrain)
            if not v then return end
            local last = rateSamples[#rateSamples]
            if last and last.key ~= state.mainTrain then rateSamples = {} end
            rateSamples[#rateSamples + 1] = { t = os.clock(), v = v, key = state.mainTrain }
            while #rateSamples > 100 do table.remove(rateSamples, 1) end
        end)
    end
end)

local function rateBetween(t1, t2)
    local first, lastS
    for _, sm in ipairs(rateSamples) do
        if sm.t >= t1 and sm.t <= t2 then first = first or sm; lastS = sm end
    end
    if not first or lastS == first or lastS.t - first.t < 6 then return nil end
    return (lastS.v - first.v) / (lastS.t - first.t)
end

local function checkTier(kind)
    local ref = state.tierRef[kind]
    local now = os.clock()
    if not ref or now < state.pauseUntil then return end
    if not ref.verified then
        if now - ref.t0 < 12 then return end
        local after = rateBetween(ref.t0 + 2, now)
        if not after or after <= 0 then return end -- not training right now
        local tries = state.tierTries[kind] or 0
        if ref.pre and ref.pre > 0 and after < ref.pre * 1.25 and tries < 3 then
            state.tierTries[kind] = tries + 1
            dbg(string.format("tier %s %d: rate %.4g vs before %.4g -> not active, retry %d", kind, ref.level, after, ref.pre, tries + 1))
            state.tierSel[kind] = nil
            return
        end
        ref.verified, ref.rate = true, after
        dbg(string.format("tier %s %d verified, rate %.4g/s (before %s)", kind, ref.level, after, tostring(ref.pre)))
        return
    end
    if now - (ref.checkAt or 0) < 5 then return end
    ref.checkAt = now
    local cur = rateBetween(now - 10, now)
    if cur and cur > 0 and cur < ref.rate * 0.6 then
        dbg(string.format("tier %s %d lost: rate %.4g vs %.4g -> re-pick", kind, ref.level, cur, ref.rate))
        state.tierSel[kind] = nil
        state.tierTries[kind] = 0
    end
end

-- Respawn detection
spawnSafe("loop@895", function()
    local lastChar, lastHP = nil, nil
    while ui.Alive do
        task.wait(0.2)
        local char = LocalPlayer.Character
        if char ~= lastChar then
            lastChar = char; lastHP = nil
            stopMove() -- drop a stale target from the previous life
            state.tierSel = {}  -- tools are re-granted after respawn: pick tiers again
            if char then state.respawnHoldUntil = os.clock() + 2 end
        end
        if char then
            local hum = char:FindFirstChildOfClass("Humanoid")
            if hum then
                if lastHP and hum.Health <= 0 and lastHP > 0 then
                    state.respawnHoldUntil = os.clock() + 4
                    stopMove()
                end
                lastHP = hum.Health
            end
        else lastHP = nil end
    end
end)

-- ============================================================
-- Rate Tracking
-- ============================================================
local startStats, startTime = {}, nil

local function ensureBaseline()
    if startTime then return end
    local any = false
    for _, st in ipairs(STATS) do st.rateMin, st.rateHr = nil, nil end
    for _, st in ipairs(STATS) do
        local v = readStat(st.key)
        if v then startStats[st.key] = v; any = true
        else startStats[st.key] = 0 end
    end
    if any then startTime = os.clock() end
end

local function updateRates()
    ensureBaseline()
    if not startTime then return end
    local el = os.clock() - startTime
    if el < 1 then return end
    for _, st in ipairs(STATS) do
        local v = readStat(st.key)
        if v then
            local d = v - (startStats[st.key] or 0)
            if d > 0 then
                st.rateMin = d / el * 60
                st.rateHr  = d / el * 3600
            end
        end
    end
end

-- FPS via RenderStepped
local frameCount, fpsClockStart, currentFps = 0, os.clock(), 0
bind(RunService.RenderStepped, function() frameCount = frameCount + 1 end)

-- ============================================================
-- Drawing ESP — spot markers via WorldToScreen
-- ============================================================
local espDrawings = {}
for stat, spots in pairs(SPOTS) do
    espDrawings[stat] = {}
    for i, sp in ipairs(spots) do
        local lbl = Drawing.new("Text")
        lbl.Text = sp[1] .. " (x" .. fmt(sp[4]) .. ")"
        lbl.Color = Color3.fromRGB(0, 255, 140)
        lbl.Size = 13
        lbl.Center = true
        lbl.Outline = true
        lbl.Visible = false

        local dot = Drawing.new("Circle")
        dot.Color = Color3.fromRGB(0, 255, 140)
        dot.Radius = 4
        dot.Filled = true
        dot.NumSides = 16
        dot.Visible = false

        espDrawings[stat][i] = { lbl = lbl, dot = dot, pos = sp[2], idx = i }
    end
end

bind(RunService.Heartbeat, function()
    local show = ui:GetValue("spotEsp")
    for stat, drawings in pairs(espDrawings) do
        local visible = show and stat == state.mainTrain
        for _, d in ipairs(drawings) do
            if visible then
                local pos2d, onScreen = w2s(d.pos)
                d.lbl.Visible = onScreen
                d.dot.Visible = onScreen
                if onScreen then
                    d.dot.Position = pos2d
                    d.lbl.Position = Vector2.new(pos2d.X, pos2d.Y - 18)
                    if d.idx == state.spotIndex then
                        d.dot.Color = Color3.fromRGB(255, 220, 50)
                        d.lbl.Color = Color3.fromRGB(255, 220, 50)
                    else
                        d.dot.Color = Color3.fromRGB(0, 255, 140)
                        d.lbl.Color = Color3.fromRGB(0, 255, 140)
                    end
                end
            else
                d.lbl.Visible = false
                d.dot.Visible = false
            end
        end
    end
end)

-- ============================================================
-- GUI clicking (Matcha without Pro has no firesignal/FireServer: use the real mouse)
-- ============================================================
local HAS_FIRESIGNAL = typeof(firesignal) == "function"
local Util = {} -- alerts / stats / watchdog helpers, filled further down

-- Matcha cannot read GuiObject.Visible (nil), so "shown" = no explicit false AND a non-empty rectangle
-- inside the viewport (hidden quest buttons are parked off-screen, hidden GUIs have size 0)
local function isShown(obj)
    local cur = obj
    while cur and cur ~= game do
        local ok, vis = pcall(function() return cur.Visible end)
        if ok and vis == false then return false end
        local ok2, en = pcall(function() return cur.Enabled end)
        if ok2 and en == false then return false end
        cur = cur.Parent
    end
    local ok, inside = pcall(function()
        local pos, size = obj.AbsolutePosition, obj.AbsoluteSize
        local vp = workspace.CurrentCamera.ViewportSize
        return size.X > 0 and size.Y > 0 and pos.X + size.X > 0 and pos.Y + size.Y > 0
            and pos.X < vp.X and pos.Y < vp.Y
    end)
    return ok and inside == true
end

-- The script cannot read the screen, but the offset it has to correct is the Roblox top bar: AbsolutePosition
-- is measured below it, the cursor position is not. Ask the engine for its height instead of a hand-set number.
-- "Auto click offset" (default on) uses GuiService:GetGuiInset().Y (36 if the VM cannot answer) and the old
-- "GUI click Y offset" slider becomes a fine adjustment on top. Turn it off to use only the slider as before.
local function guiInsetAuto()
    local v
    pcall(function() v = game:GetService("GuiService"):GetGuiInset().Y end)
    if type(v) ~= "number" or v <= 0 or v > 120 then v = 36 end
    return v
end

-- Mouse scale: with Windows display scaling (125%) GetMouse() reports coordinates 1.25x larger than the
-- coordinates the GUI uses (AbsolutePosition), so steering the cursor until GetMouse == AbsolutePosition leaves
-- the real cursor at position / 1.25: left of and above the button, further off the farther it is from the
-- window corner. MouseCal measures that ratio once (MouseCal.run, defined below) and every click target is
-- converted from GUI space to mouse space with it.
local MouseCal = { s = 1, done = false, running = false, info = "not calibrated" }
function MouseCal.scale()
    if ui:GetValue("autoScale") == false then return tonumber(ui:GetValue("clickScale")) or 1 end
    return MouseCal.s
end

-- screen centre of a GuiObject in MOUSE space; AbsolutePosition excludes the top bar inset
local function guiCenter(obj)
    local ok, x, y = pcall(function()
        local pos, size = obj.AbsolutePosition, obj.AbsoluteSize
        return pos.X + size.X / 2, pos.Y + size.Y / 2
    end)
    if not ok or not x then return nil end
    -- Measured on a real screen (125% display scaling): GetMouse == 1.25 * AbsolutePosition on both axes and NO top
    -- bar inset is involved (the guessed +36 px made clicks land below the button), so the inset defaults to 0.
    local s = MouseCal.scale()
    local inset = ui:GetValue("clickOffsetY") or 0
    return math.floor(x * s + 0.5), math.floor((y + inset) * s + 0.5)
end

-- mousemoveabs ignores where the Roblox window sits (it lands on the primary monitor), but
-- Player:GetMouse() reports the real cursor in window space and mousemoverel is exact, so the
-- cursor is steered by feedback: works on any monitor / window position.
local MouseIO = {}
function MouseIO.read()
    MouseIO.obj = MouseIO.obj or LocalPlayer:GetMouse()
    local ok, mx, my = pcall(function() return MouseIO.obj.X, MouseIO.obj.Y end)
    if ok and type(mx) == "number" and type(my) == "number" then return mx, my end
end
-- Steering with feedback. Two things made the old loop overshoot ("cursor goes crazy"): it re-read the
-- cursor after a fixed 0.03 s, so at low FPS it still saw the OLD position and sent the same move twice,
-- and it assumed 1 command pixel = 1 reported pixel (Windows scaling / pointer acceleration break that).
-- Now: wait until the reported position actually changes, learn the real gain from each move, damp the
-- step, and give up cleanly if the cursor diverges instead of flinging it around.
MouseIO.gainX, MouseIO.gainY = 1, 1
function MouseIO.move(tx, ty)
    local mx, my = MouseIO.read()
    if not mx or typeof(mousemoverel) ~= "function" then
        if typeof(mousemoveabs) == "function" then pcall(mousemoveabs, tx, ty) end
        return false
    end
    local best = math.huge
    local worse = 0
    for _ = 1, 16 do
        local dx, dy = tx - mx, ty - my
        if math.abs(dx) <= 1 and math.abs(dy) <= 1 then return true end
        local err = math.abs(dx) + math.abs(dy)
        if err < best - 0.5 then best, worse = err, 0 else worse = worse + 1 end
        if worse >= 3 or (err <= 4 and worse >= 1) then -- not getting closer (or already as close as rounding allows): stop
            return math.abs(tx - mx) <= 3 and math.abs(ty - my) <= 3
        end
        local gx, gy = math.max(MouseIO.gainX, 0.2), math.max(MouseIO.gainY, 0.2)
        -- damped step (80% of the remaining distance, in command pixels); never more than 400 px at once
        local cx = math.max(-400, math.min(400, math.floor(dx * 0.8 / gx + (dx > 0 and 0.5 or -0.5))))
        local cy = math.max(-400, math.min(400, math.floor(dy * 0.8 / gy + (dy > 0 and 0.5 or -0.5))))
        if cx == 0 and dx ~= 0 then cx = dx > 0 and 1 or -1 end
        if cy == 0 and dy ~= 0 then cy = dy > 0 and 1 or -1 end
        pcall(mousemoverel, cx, cy)
        -- wait for GetMouse to report a new position (max ~0.25 s), then a short settle
        local t0, nx, ny = os.clock(), mx, my
        repeat
            task.wait(0.02)
            nx, ny = MouseIO.read()
            if not nx then return false end
        until nx ~= mx or ny ~= my or os.clock() - t0 > 0.25
        task.wait(0.02)
        nx, ny = MouseIO.read()
        if not nx then return false end
        -- measured gain (reported px per command px), smoothed; ignore tiny moves where rounding dominates
        if math.abs(cx) >= 8 and (nx - mx) * cx > 0 then
            MouseIO.gainX = MouseIO.gainX * 0.5 + math.min(4, (nx - mx) / cx) * 0.5
        end
        if math.abs(cy) >= 8 and (ny - my) * cy > 0 then
            MouseIO.gainY = MouseIO.gainY * 0.5 + math.min(4, (ny - my) / cy) * 0.5
        end
        mx, my = nx, ny
    end
    return math.abs(tx - mx) <= 3 and math.abs(ty - my) <= 3
end

-- Mouse scale = screen space (ViewportSize, Drawing, GetMouse: all agree) divided by the GUI space AbsolutePosition
-- is reported in. With Windows display scaling the GUI space is the "logical" one, e.g. 1536x864 at 125% on a
-- 1920x1080 screen. The GUI's own size is read from the PlayerGui ScreenGuis (the biggest AbsoluteSize.X), the result
-- is snapped to a standard Windows scale (1, 1.25, 1.5 ...) within 2.5% and rejected otherwise (scale stays 1).
-- No cursor movement is needed. If this cannot be read on your setup use "Calibrate from cursor" (settings), which
-- measures it from where you put the cursor, or set "Click scale (manual mode)" by hand (125% -> 1.25).
local KNOWN_SCALES = { 1, 1.1, 1.25, 1.5, 1.75, 2, 2.25, 2.5, 3 }
function MouseCal.snap(raw)
    local best, bestErr = raw, math.huge
    for _, k in ipairs(KNOWN_SCALES) do
        local e = math.abs(raw / k - 1)
        if e < bestErr then best, bestErr = k, e end
    end
    if bestErr <= 0.025 then return best, true end
    return raw, false
end
function MouseCal.run(force)
    if MouseCal.running or (MouseCal.done and not force) then return MouseCal.s end
    MouseCal.running = true
    local ok, err = pcall(function()
        local vp = workspace.CurrentCamera.ViewportSize
        local guiW, nGuis = 0, 0
        local pg = LocalPlayer:FindFirstChild("PlayerGui")
        for _, g in ipairs(pg and pg:GetChildren() or {}) do
            local okS, w = pcall(function() return g.AbsoluteSize.X end)
            if okS and type(w) == "number" and w > 0 then nGuis = nGuis + 1; guiW = math.max(guiW, w) end
        end
        if guiW <= 0 then MouseCal.s = 1; MouseCal.info = "REJECTED, no ScreenGui AbsoluteSize (use Calibrate from cursor)"; return end
        local raw = vp.X / guiW
        local snapped, good = MouseCal.snap(raw)
        local line = string.format("viewport=%.0fx%.0f guiWidth=%.0f (%d guis) raw=%.3f", vp.X, vp.Y, guiW, nGuis, raw)
        if good then
            MouseCal.s = snapped
            MouseCal.info = string.format("scale %.2f (%s)", snapped, line)
        else
            MouseCal.s = 1
            MouseCal.info = "REJECTED, scale stays 1 (" .. line .. ")"
        end
    end)
    MouseCal.done = true
    MouseCal.running = false
    if not ok then MouseCal.s = 1; MouseCal.info = "error: " .. tostring(err) end
    dbg("mouse calibration: " .. MouseCal.info)
    return MouseCal.s
end

local function guiMoveTo(obj)
    local x, y = guiCenter(obj)
    if not x then return false end
    MouseIO.move(x, y)
    return true
end

-- Our own overlays (hub window, stats box) can sit above a game button and swallow the click:
-- hide them for the duration of a click and bring them back afterwards.
local overlayHide, overlayShow -- assigned once the stats box exists
-- The old version hid the menu, waited 0.3 s and reopened it around EVERY click/key press, and the farm loops
-- retry every 0.3 s, so the menu flickered open/closed non-stop. Now the overlays are hidden once and stay
-- hidden while actions keep coming; they come back after 2 s without any (or at once if the farm is stopped).
local Overlay = { depth = 0, saved = nil, token = 0 }
local function withOverlaysHidden(fn)
    Overlay.token = Overlay.token + 1 -- cancels a pending "show again"
    Overlay.depth = Overlay.depth + 1
    if not Overlay.saved then
        local st = overlayHide and overlayHide() or nil
        if st then
            Overlay.saved = st
            task.wait(0.3) -- let the window fade out before the cursor goes there (first action of a burst only)
        end
    end
    local ok, res = pcall(fn)
    Overlay.depth = Overlay.depth - 1
    local token = Overlay.token
    task.spawn(function()
        local t0 = os.clock()
        while ui.Alive do
            task.wait(0.25)
            if Overlay.token ~= token then return end -- another action started: stay hidden
            local farming = isOn("smartFarm") or isOn("autoKill")
            if Overlay.depth == 0 and (os.clock() - t0 >= 2 or not farming) then break end
        end
        if Overlay.token == token and Overlay.depth == 0 and Overlay.saved then
            local st = Overlay.saved
            Overlay.saved = nil
            if overlayShow then pcall(overlayShow, st) end
        end
    end)
    if not ok then error(res) end
    return res
end

-- click only while Roblox is the foreground window and the button is really on screen
local ClickInfo = { msg = "no click yet", ok = nil, t = 0 } -- shown by the status banner
local function clickResult(ok, msg)
    ClickInfo.ok, ClickInfo.msg, ClickInfo.t = ok, msg, os.clock()
end

-- Input guard: never grab the cursor / keys while the user is using them himself
function MouseIO.userBusy()
    local function down(f, ...) local ok, r = pcall(f, ...); return ok and r == true end
    if typeof(ismouse1pressed) == "function" and down(ismouse1pressed) then return true end
    if typeof(ismouse2pressed) == "function" and down(ismouse2pressed) then return true end
    if typeof(iskeypressed) == "function" then
        for vk = 0x08, 0x87 do
            if vk ~= 0x7C and down(iskeypressed, vk) then return true end -- 0x7C = F13 (our anti-AFK key)
        end
        for vk = 0xA0, 0xA5 do if down(iskeypressed, vk) then return true end end
    end
    return false
end
-- waits (max `limit` s) until the user has been idle for 0.3 s; returns false if the limit was hit
function MouseIO.waitIdle(limit)
    if ui:GetValue("userGuard") == false then return true end
    limit = limit or 4
    local t0, idleSince = os.clock(), nil
    while os.clock() - t0 < limit do
        if MouseIO.userBusy() then
            idleSince = nil
            clickResult(false, "waiting: you are using mouse/keyboard")
        else
            idleSince = idleSince or os.clock()
            if os.clock() - idleSince >= 0.3 then MouseIO.streak = 0; return true end
        end
        task.wait(0.1)
    end
    -- a key that stays "pressed" must not block the hub forever: after 3 postponed tries go ahead anyway
    MouseIO.streak = (MouseIO.streak or 0) + 1
    if MouseIO.streak >= 3 then MouseIO.streak = 0; dbg("input guard: user busy for a long time, proceeding anyway"); return true end
    return false
end

local function guiClick(obj)
    if typeof(mouse1click) ~= "function" then clickResult(false, "no mouse functions"); return false end
    if typeof(isrbxactive) == "function" and not isrbxactive() then clickResult(false, "FAILED " .. tostring(obj.Name) .. ": window not in focus"); return false end
    if not isShown(obj) then clickResult(false, "FAILED " .. tostring(obj.Name) .. ": button not visible"); return false end
    if not MouseIO.waitIdle(4) then clickResult(false, "click postponed: you are using mouse/keyboard"); return false end
    -- after a failed attempt wait before trying the same button again (the farm loop retries every 0.3 s)
    MouseIO.cool = MouseIO.cool or {}
    local coolKey = tostring(obj.Name)
    if MouseIO.cool[coolKey] and os.clock() < MouseIO.cool[coolKey] then
        return false
    end
    return withOverlaysHidden(function()
    if ui:GetValue("autoScale") ~= false then MouseCal.run() end -- first click of the session measures the scale
    local x, y = guiCenter(obj)
    if not x then return false end
    -- Roblox only registers a button press after it has seen the cursor arrive (hover) and then a real down/up
    MouseIO.move(x - 3, y - 2)
    task.wait(0.06)
    local arrived = MouseIO.move(x, y)
    task.wait(0.15)
    -- NEVER click unless the cursor really is on the target: this is what sent clicks to random places
    local cx, cy = MouseIO.read()
    local onTarget = cx ~= nil and math.abs(cx - x) <= 4 and math.abs(cy - y) <= 4
    if not onTarget then
        MouseIO.cool[coolKey] = os.clock() + 3
        local msg = string.format("SAFE BLOCK: cursor not on %s (target=%d,%d cursor=%s,%s gain=%.2f,%.2f)",
            coolKey, x, y, tostring(cx and math.floor(cx)), tostring(cy and math.floor(cy)), MouseIO.gainX, MouseIO.gainY)
        dbg(msg)
        clickResult(false, msg)
        return false
    end
    if typeof(mouse1press) == "function" and typeof(mouse1release) == "function" then
        pcall(mouse1press)
        task.wait(0.09)
        pcall(mouse1release)
    else
        pcall(mouse1click)
    end
    task.wait(0.1)
    dbg("guiClick " .. tostring(obj.Name) .. " at " .. x .. "," .. y .. " cursor=" .. tostring(select(1, MouseIO.read())) .. "," .. tostring(select(2, MouseIO.read())) .. " arrived=" .. tostring(arrived))
    clickResult(arrived and true or false, (arrived and "clicked " or "clicked (cursor not exact) ") .. tostring(obj.Name))
    return true
    end)
end

local function activate(obj)
    if HAS_FIRESIGNAL then
        pcall(firesignal, obj.Activated)
        pcall(firesignal, obj.MouseButton1Click)
        return true
    end
    return guiClick(obj)
end

-- Auto Play: click the IntroGui Play button whenever the intro/respawn screen is actually up
local bootT = os.clock()
spawnSafe("loop@1319", function()
    while ui.Alive do
        task.wait(1.5)
        if ui:GetValue("autoPlay") ~= false and (isOn("smartFarm") or isOn("autoKill")) then
            pcall(function()
                local pg = LocalPlayer:FindFirstChild("PlayerGui")
                local ig = pg and pg:FindFirstChild("IntroGui")
                local btn = ig and ig:FindFirstChild("PlayBtn")
                -- Matcha cannot tell a hidden IntroGui from a visible one (Visible/Enabled read as nil), so PlayBtn always
                -- looked "shown" and the cursor was sent to it every 1.5 s. Only click it when the character is dead /
                -- missing (respawn screen) or right after the script started (join screen), and at most every 10 s.
                local respawn = not alive()
                local justJoined = os.clock() - bootT < 40
                if btn and isShown(btn) and (respawn or justJoined) and os.clock() - (state.playLast or 0) > 10 then
                    state.playLast = os.clock()
                    activate(btn)
                end
            end)
        end
    end
end)

-- ============================================================
-- Sath Quest Interaction (claim completed quests via UI)
-- ============================================================
local lastClaim = 0
local function claimQuest()
    -- cooldown: the finished quest stays on screen for a moment, don't spam the button
    if os.clock() - lastClaim < 8 then return false end
    local mqf, gui = getQuestFrame()
    if not mqf then return false end
    local allDone = true
    local taskCount = 0
    local i = 1
    while ui.Alive do
        local frame = mqf:FindFirstChild("MaxFrame" .. i)
        if not frame then break end
        local progTxt = frame:FindFirstChild("ProgTxt")
        if progTxt then
            taskCount = taskCount + 1
            local pText = progTxt.Text or ""
            local cur, target = pText:match("^(.+)%s*/%s*(.+)$")
            cur = parseNumber(cur)
            target = parseNumber(target)
            if not cur or not target or target <= 0 or cur < target then
                allDone = false
            end
        end
        i = i + 1
    end
    if taskCount == 0 or not allDone then return false end
    local rightBtn = mqf:FindFirstChild("RightBtn")
    if not (rightBtn and rightBtn:IsA("TextButton") and activate(rightBtn)) then return false end
    lastClaim = os.clock()
    return true
end

local function talkToSath()
    local pg = LocalPlayer:FindFirstChild("PlayerGui")
    if not pg then return end
    for _, gui in ipairs(pg:GetChildren()) do
        if gui:IsA("ScreenGui") then
            local talkBtn = gui:FindFirstChild("QuestTalkBtn")
            if talkBtn and talkBtn:IsA("TextButton") and isShown(talkBtn) then
                if not activate(talkBtn) then return false end
                dbg("talkToSath: talk button clicked")
                task.wait(0.5)
                local msgFrame = gui:FindFirstChild("QuestMsgFrame")
                if msgFrame then
                    local btn = msgFrame:FindFirstChild("Btn")
                    if btn then
                        for _ = 1, 10 do
                            activate(btn)
                            task.wait(0.3)
                            if not isShown(msgFrame) then break end
                        end
                    end
                end
                return true
            end
        end
    end
    return false
end

-- Sathopian (quest NPC): position from the dump (SathPart / QuestNPC.Sathopian)
local SATH_POS = Vector3.new(497.62, 250.5, 893.5)

-- Test button: walk to Sath, wait for the talk button, talk, report what happened
function Util.talkTest(quiet)
    if not alive() then if not quiet then ui:Notify({ Title = "Sath test", Content = "Character not alive" }) end; return false end
    moveTo(SATH_POS)
    local p = hrp()
    local t0 = os.clock()
    while ui.Alive and os.clock() - t0 < 8 do
        p = hrp()
        if p and dist(p.Position, SATH_POS) < 12 then break end
        task.wait(0.2)
    end
    p = hrp()
    local d = p and dist(p.Position, SATH_POS) or -1
    dbg("Sath test: arrived dist=" .. string.format("%.1f", d))
    local shown = false
    t0 = os.clock()
    while ui.Alive and os.clock() - t0 < 6 do
        local pg = LocalPlayer:FindFirstChild("PlayerGui")
        for _, gui in ipairs(pg and pg:GetChildren() or {}) do
            local tb = gui:IsA("ScreenGui") and gui:FindFirstChild("QuestTalkBtn")
            if tb and isShown(tb) then shown = true end
        end
        if shown then break end
        task.wait(0.3)
    end
    if not shown then
        dbg("Sath test: no talk button (not near Sath, or no quest to hand in)")
        if not quiet then ui:Notify({ Title = "Sath test", Content = "Arrived (dist " .. string.format("%.0f", d) .. ") but no talk button appeared" }) end
        return false, "nobutton"
    end
    local ok = talkToSath()
    dbg("Sath test: talkToSath -> " .. tostring(ok))
    if not quiet then ui:Notify({ Title = "Sath test", Content = ok and "Talked to Sath" or "Talk button found but click failed" }) end
    return ok
end

-- After a claimed quest: walk to Sath, talk, walk back to the training spot.
-- If Sath shows no talk button 3 times in a row, the claim arrow alone hands the quest in: stop trips for 10 min.
Util.sathMiss, Util.sathOffUntil = 0, 0
function Util.sathTrip()
    if os.clock() < Util.sathOffUntil then return end
    if not (isOn("smartFarm") and not isOn("autoKill") and alive()) then return end
    local oldPause = state.pauseUntil
    state.pauseUntil = os.clock() + 45 -- keeps the farm loop from walking back mid-conversation
    local ok, why = Util.talkTest(true)
    state.pauseUntil = (oldPause > os.clock()) and oldPause or 0 -- keep a flee pause that started meanwhile
    if ok then
        Util.sathMiss = 0
    elseif why == "nobutton" then
        Util.sathMiss = Util.sathMiss + 1
        if Util.sathMiss >= 3 then
            Util.sathOffUntil = os.clock() + 600
            Util.sathMiss = 0
            dbg("Sath trip: no talk button 3x, pausing trips for 10 min")
        end
    end
    local sp = Util.wantedSpot()
    if sp and alive() then moveTo(sp[2], sp[5] == true) end
end

-- Auto-claim quest completions
spawnSafe("loop@1460", function()
    while ui.Alive do
        task.wait(2)
        if ui:GetValue("autoQuest") then
            if claimQuest() then
                ui:Notify({ Title = "Quest", Content = "Claimed completed quest!" })
                task.wait(1)
                if not talkToSath() then pcall(Util.sathTrip) end
            end
        end
    end
end)

-- ============================================================
-- Auto-equip (checks if tool is already held before pressing key)
-- ============================================================
local EQUIP_TOOLS = {
    fist   = { name = "Fist Training",  vk = 0x31 },
    pushup = { name = "Push Up",        vk = 0x32 }, -- BT tool: only needed before the first BT area is usable
    med    = { name = "Meditate",       vk = 0x33 },
    weight = { name = "Weight",         vk = 0x34 }, -- leg weights (MS/JF), tier picked in WeightFrame
    chain  = { name = "BTWeight",       vk = 0x35 }, -- BT chains, tier picked in BTWeightFrame
    db     = { name = "Fist Training2", vk = 0x36 }, -- FS dumbbells, tier picked in FistUpgradeFrame
}

local function equippedToolName()
    local c = LocalPlayer.Character
    if not c then return nil end
    for _, x in ipairs(c:GetChildren()) do
        if x:IsA("Tool") then return x.Name end
    end
    return nil
end

local function smartEquip(e)
    if not alive() then return end
    if Util.spending then return end -- token menu is open
    if equippedToolName() == e.name then return end
    local active = typeof(isrbxactive) ~= "function" or isrbxactive()
    if not active then -- keys would go to another window: do nothing until Roblox is focused again
        clickResult(false, "equip " .. e.name .. " paused: window not in focus")
        return
    end
    if not MouseIO.waitIdle(4) then return end -- the user is typing: try again next loop
    -- A swap sometimes needs several key presses. From the 3rd miss on: unequip the held tool
    -- first (its own hotkey toggles it off), then press the wanted tool's key with a longer press.
    state.equipMiss = (state.equipMissFor == e.name) and (state.equipMiss or 0) or 0
    state.equipMissFor = e.name
    -- the open hub window can swallow the key presses (like it swallows clicks): hide it while pressing
    withOverlaysHidden(function()
        local held = equippedToolName()
        if held and state.equipMiss >= 2 then
            for _, t in pairs(EQUIP_TOOLS) do
                if t.name == held then
                    pcall(_keypress, t.vk); task.wait(0.08); pcall(_keyrelease, t.vk)
                    task.wait(0.35)
                    break
                end
            end
        end
        pcall(_keypress, e.vk); task.wait(0.1); pcall(_keyrelease, e.vk)
        task.wait(0.3)
    end)
    if equippedToolName() == e.name then state.equipMiss = 0; clickResult(true, "equipped " .. e.name) else state.equipMiss = state.equipMiss + 1 end
    state.equipTries = (state.equipTries or 0) + 1
    if state.equipTries <= 8 then
        dbg("smartEquip " .. e.name .. " key=" .. string.format("0x%X", e.vk) .. " rbxActive=" .. tostring(active)
            .. " held after key=" .. tostring(equippedToolName()))
    end
    if equippedToolName() ~= e.name then
        local bp = LocalPlayer:FindFirstChild("Backpack")
        local hum = LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
        local tool = bp and bp:FindFirstChild(e.name)
        if hum and tool then pcall(function() hum:EquipTool(tool) end) end
    end
end

-- Tool choice follows the trained stat (Smart Farm only, no manual toggles):
--  FS: best dumbbell once usable (spot irrelevant), else Fist Training at the spot
--  BT: best chain once usable, else Fist Training (trains FS at the same time); Push Up only while no area is usable
--  PP: Meditate    MS/JF: best weight once usable
-- The three equipment tools hold ONE item each; the tier is chosen in a ScreenGui frame that the
-- tool's own script shows on equip (Weight/WeightFrame, BTWeight/BTWeightFrame, Fist Training2/FistUpgradeFrame).
-- Probe facts: buttons TxtBtn1..N are only built once the tool was equipped; the first locked tier carries a
-- label like "*Req: +1Qa FS*"; extra TxtBtnN are parked on top of TxtBtn1 and must never be clicked.
local TIER_FRAMES = { chain = "BTWeightFrame", db = "FistUpgradeFrame", weight = "WeightFrame" }
local TIER_LABELS = { chain = "Chain", db = "Dumbbell", weight = "Leg Weight" }

local toolSeenAt = {}
local function hasTool(name)
    local c = LocalPlayer.Character
    local bp = LocalPlayer:FindFirstChild("Backpack")
    local found = (bp and bp:FindFirstChild(name) ~= nil) or (c and c:FindFirstChild(name) ~= nil) or false
    local now = os.clock()
    if found then toolSeenAt[name] = now; return true end
    -- a tool is briefly in neither place while it moves between Backpack and Character: do not call it lost
    return toolSeenAt[name] ~= nil and now - toolSeenAt[name] < 2
end

local function tierButtons(kind)
    local list = {}
    local pg = LocalPlayer:FindFirstChild("PlayerGui")
    local sg = pg and pg:FindFirstChild("ScreenGui")
    local fr = sg and sg:FindFirstChild(TIER_FRAMES[kind])
    if not fr then return list end
    local ok, first, firstPos = pcall(function()
        local b1 = fr:FindFirstChild("TxtBtn1", true)
        return b1, b1 and b1.AbsolutePosition
    end)
    if not ok or not first or not firstPos then return list end -- menu not built yet
    for i = 2, 12 do
        local ok2, b, bp = pcall(function()
            local bi = fr:FindFirstChild("TxtBtn" .. i, true)
            return bi, bi and bi.AbsolutePosition
        end)
        if not ok2 or not b or not bp then break end
        if math.abs((bp.X or 0) - (firstPos.X or 0)) + math.abs((bp.Y or 0) - (firstPos.Y or 0)) < 2 then break end
        list[i - 1] = b -- TxtBtn1 is the 'Unequip' button, so tier n = TxtBtn(n+1)
    end
    return list
end

-- A tier button carries a "*Req: +1Qa FS*" label; the label may stay after unlocking and Visible is
-- unreadable, so compare the parsed requirement with the real stat instead of trusting its presence.
local function buttonLocked(btn)
    local ok, locked = pcall(function()
        for _, d in ipairs(btn:GetDescendants()) do
            if d:IsA("TextLabel") then
                local t = tostring(d.Text or "")
                if t:lower():find("req", 1, true) then
                    local num, key = t:match("[Rr]eq:?%s*%+?%s*([%d%.,]+%s*%a*)%s+(%a%a)")
                    local need = parseNumber(num)
                    local have = key and readStat(key:upper())
                    if need and have then return have < need end
                    return true
                end
            end
        end
        return false
    end)
    if not ok then return true end
    return locked
end

-- The CHAINS table is outdated (game now has Chain XI): read each chain button's own "Req: +X BT" label and
-- rebuild the zone ladder from it, adding chains the table does not know.
local ROMAN = { "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X", "XI", "XII", "XIII", "XIV", "XV" }
local function learnChainReqs()
    local list = tierButtons("chain")
    if #list == 0 then return end
    local changed = false
    for i, b in ipairs(list) do
        local need
        pcall(function()
            for _, d in ipairs(b:GetDescendants()) do
                if d:IsA("TextLabel") then
                    local t = tostring(d.Text or "")
                    if t:lower():find("req", 1, true) then
                        local num, key = t:match("[Rr]eq:?%s*%+?%s*([%d%.,]+%s*%a*)%s+(%a%a)")
                        if key and key:upper() == "BT" then need = parseNumber(num) end
                        break
                    end
                end
            end
        end)
        if need and need > 0 then
            local ch = CHAINS[i]
            if not ch then
                if i > #CHAINS + 1 then break end
                CHAINS[i] = { name = "Chain " .. (ROMAN[i] or i), mult = (CHAINS[i - 1] and CHAINS[i - 1].mult or 1) * 30, req = need }
                changed = true
            elseif math.abs(ch.req - need) / need > 0.001 then
                ch.req = need
                changed = true
            end
        end
    end
    -- The game says tier N is unlocked, so BT >= its real requirement. If the table/label still claims more, the table
    -- is outdated: lower it to your current BT so that chain's zones become eligible (they were stuck on the old 60Qa).
    local bt = readStat("BT")
    if bt and bt > 0 then
        local unlocked = 0
        for i, b in ipairs(list) do
            if buttonLocked(b) then break end
            unlocked = i
        end
        local capC = tonumber(ui:GetValue("maxChain")) or 0
        if capC > 0 then unlocked = math.min(unlocked, capC) end
        for i = 1, math.min(unlocked, #CHAINS) do
            if CHAINS[i].req > bt then
                CHAINS[i].req = bt
                changed = true
            end
        end
    end
    if changed then
        rebuildBTLadder()
        local parts = {}
        for i, c in ipairs(CHAINS) do parts[#parts + 1] = c.name .. "=" .. fmt(c.req) end
        dbg("chain requirements from the game: " .. table.concat(parts, ", "))
    end
end
local lastTierDump
spawnSafe("chain-req-learner", function()
    while ui.Alive do
        task.wait(4)
        pcall(learnChainReqs)
        pcall(function() -- what the tier buttons say, so a missing "Req" label on locked chains can be seen in the log
            local list = tierButtons("chain")
            if #list == 0 then return end
            local parts = {}
            for i, b in ipairs(list) do
                local txt = {}
                for _, d in ipairs(b:GetDescendants()) do
                    if d:IsA("TextLabel") or d:IsA("TextButton") then txt[#txt + 1] = tostring(d.Text or ""):gsub("[\r\n]+", " ") end
                end
                parts[#parts + 1] = i .. "[" .. (buttonLocked(b) and "locked" or "open") .. "]=" .. table.concat(txt, "|")
            end
            local dump = table.concat(parts, "  ")
            if dump ~= lastTierDump then lastTierDump = dump; dbg("chain buttons: " .. dump) end
        end)
    end
end)

-- Usable tier = what the UI allows (first "Req" label that is not met), capped by the requirement tables:
-- the game cannot be asked which tiers are unlocked, so a tier above the table cap is never picked.
local function tableTier(kind)
    if kind == "chain" then
        local bt = readStat("BT") or 0
        local n = 0
        for i, c in ipairs(CHAINS) do if bt >= c.req then n = i end end
        return n
    elseif kind == "db" then
        local fs = readStat("FS") or 0
        local n = 0
        for i, d in ipairs(DUMBBELLS) do if fs >= d.req then n = i end end
        return n
    else
        local ms, jf = readStat("MS") or 0, readStat("JF") or 0
        local n = 0
        for i, w in ipairs(WEIGHTS) do if ms >= w.reqMS and jf >= w.reqJF then n = i end end
        return n
    end
end

local tierCache = {}
local function bestTier(kind)
    local c = tierCache[kind]
    if c and os.clock() - c.t < 1 then return c.res end
    local list = tierButtons(kind)
    local res = #list
    for i, b in ipairs(list) do
        if buttonLocked(b) then res = i - 1; break end
    end
    -- Chains: trust the game's own "Req: +X BT" label on each button (buttonLocked compares it with your real stat).
    -- The hard-coded CHAINS table is outdated (the game now has Chain XI), and capping by it kept the farm on Chain I.
    if #list > 0 and kind ~= "chain" then res = math.min(res, tableTier(kind)) end
    -- manual cap: if the game shows no "Req" label on locked chains, the script cannot tell which ones you own
    local capC = tonumber(ui:GetValue("maxChain")) or 0
    if kind == "chain" and capC > 0 then res = math.min(res, capC) end
    tierCache[kind] = { t = os.clock(), res = res }
    return res
end

local function selectTier(kind, i)
    local btn = tierButtons(kind)[i]
    if not btn then return false end
    return activate(btn)
end

local function toolWant(kind, level)
    local t = EQUIP_TOOLS[kind]
    return { name = t.name, vk = t.vk, kind = kind, level = level }
end

-- Side training: leg weights keep working once their tier is chosen, so with the dumbbell in hand
-- the character can stand on the treadmill/trampoline at the same time. This returns the Weight
-- tool request while its tier still has to be picked (nil = nothing to do).
local function weightPrelude()
    if not state.sideTrain or not hasTool(EQUIP_TOOLS.weight.name) then return nil end
    if not state.toolSeen.weight then return toolWant("weight", 0) end
    local wb = bestTier("weight")
    if wb <= 0 then return nil end
    if state.tierSel.weight == wb then state.sideSince = nil; return nil end
    state.sideSince = state.sideSince or os.clock()
    if os.clock() - state.sideSince > 25 then -- clicking keeps failing: give up and train FS only
        if not state.sideWarned then
            state.sideWarned = true
            ui:Notify({ Title = "Side training", Content = "Weight tier could not be selected, side training skipped" })
        end
        return nil
    end
    return toolWant("weight", wb)
end

local function sideReady()
    return state.sideTrain ~= nil and SPOTS[state.sideTrain] ~= nil
        and hasTool(EQUIP_TOOLS.weight.name) and state.toolSeen.weight == true
        and bestTier("weight") > 0 and state.tierSel.weight == bestTier("weight")
end

local function desiredTool()
    local key = state.mainTrain
    -- Body Toughness below the first area: no area trains it yet, so Push Up trains it in place.
    -- Inside the areas the area itself trains BT (Fist Training / chain are held on top of that).
    if key == "BT" and noAreaUsable("BT") then
        return { name = EQUIP_TOOLS.pushup.name, vk = EQUIP_TOOLS.pushup.vk }
    end
    if key == "PP" then return { name = EQUIP_TOOLS.med.name, vk = EQUIP_TOOLS.med.vk } end
    local fist = { name = EQUIP_TOOLS.fist.name, vk = EQUIP_TOOLS.fist.vk }
    local kind = (key == "FS" and "db") or (key == "BT" and "chain") or "weight"
    local fallback = (key == "FS" or key == "BT") and fist or nil
    local ladderChain = 0
    if key == "BT" then
        local sp = SPOTS.BT[state.spotIndex]
        ladderChain = sp and sp[5] or 0
        if ladderChain == 0 then return fist end -- plain area: no chain
    end
    if not hasTool(EQUIP_TOOLS[kind].name) then return fallback end
    -- equip once so the game builds its tier menu, then read what is usable
    if not state.toolSeen[kind] then return toolWant(kind, 0) end
    local b = bestTier(kind)
    if key == "BT" then
        -- the ladder entry decides the chain, as long as that tier really exists/unlocked
        if b >= ladderChain then return toolWant(kind, ladderChain) end
        return fallback
    end
    if b > 0 then
        -- leg weights keep working once the tier is chosen: the tool does not have to stay in hand
        if kind == "weight" and state.tierSel.weight == b then return nil end
        if kind == "db" then
            local w = weightPrelude()
            if w then return w end
        end
        return toolWant(kind, b)
    end
    return fallback
end

local function dumbbellActive()
    return state.mainTrain == "FS" and state.toolSeen.db == true
        and hasTool(EQUIP_TOOLS.db.name) and bestTier("db") > 0
end

-- Before the dumbbell was seen once, the stats already say whether it will be used: do not walk to the FS spot first
local function dumbbellExpected()
    return state.mainTrain == "FS" and not state.toolSeen.db
        and hasTool(EQUIP_TOOLS.db.name) and tableTier("db") > 0
end

spawnSafe("loop@1725", function()
    while ui.Alive do
        task.wait(0.3)
        if os.clock() - (state.gateLog or 0) > 5 then
            state.gateLog = os.clock()
            dbg("equip loop gate smartFarm=" .. tostring(isOn("smartFarm")) .. " autoKill=" .. tostring(isOn("autoKill"))
                .. " alive=" .. tostring(alive()) .. " train=" .. tostring(state.mainTrain))
        end
        if isOn("smartFarm") and not isOn("autoKill") and alive() then
            local okT, errT = pcall(function()
                for kind in pairs(state.tierRef) do
                    if state.tierSel[kind] and not (kind == "weight" and state.mainTrain == "FS") then checkTier(kind) end
                end
                local want = desiredTool()
                local dbgKey = tostring(state.mainTrain) .. "|" .. tostring(want and want.name) .. "|" .. tostring(want and want.level)
                if state.equipDbg ~= dbgKey then
                    state.equipDbg = dbgKey
                    dbg("equip want " .. dbgKey .. " held=" .. tostring(equippedToolName()) .. " hasTool(Weight)=" .. tostring(hasTool("Weight")))
                    ui:Notify({ Title = "Equip", Content = "train " .. tostring(state.mainTrain) .. " -> "
                        .. tostring(want and want.name or "no tool (not owned / no tier)") .. " (held: " .. tostring(equippedToolName()) .. ")" })
                end
                if not want then return end
                if equippedToolName() ~= want.name then
                    if want.kind then state.tierSel[want.kind] = nil end -- re-pick the tier after every re-equip
                    smartEquip(want)
                end
                if not want.kind or equippedToolName() ~= want.name then return end
                if want.level == 0 then
                    task.wait(0.8) -- give the game time to build the tier buttons
                    state.toolSeen[want.kind] = true
                    tierCache[want.kind] = nil
                    return
                end
                if state.tierSel[want.kind] ~= want.level then
                    if selectTier(want.kind, want.level) then
                        state.tierSel[want.kind] = want.level
                        state.tierAt[want.kind] = os.clock()
                        local nowT = os.clock()
                        state.tierRef[want.kind] = { level = want.level, t0 = nowT, pre = rateBetween(nowT - 16, nowT) }
                        if want.kind == "chain" then
                            state.chainLevel = want.level
                            ACTIVE_CHAIN.level = want.level
                        elseif want.kind == "db" then state.dumbbellLevel = want.level
                        else state.weightLevel = want.level end
                        ui:Notify({ Title = "Equipment", Content = TIER_LABELS[want.kind] .. " tier " .. want.level .. " selected" })
                    elseif not state.tierWarned[want.kind] then
                        state.tierWarned[want.kind] = true
                        ui:Notify({ Title = "Equipment", Content = TIER_LABELS[want.kind]
                            .. " tier " .. want.level .. " not clickable (Roblox must be the active window)" })
                    end
                end
            end)
            if not okT then loopErr("Equip loop", errT) end
        end
    end
end)

-- ============================================================
-- Farm / freeze loop + position lock
-- ============================================================
spawnSafe("loop@1785", function()
    local wasFarm = false
    while ui.Alive do
        task.wait(0.1)
        local okF, errF = pcall(function()
        -- Smart Farm switched off (also via keybind, which may skip the toggle callback)
        local farmOn = isOn("smartFarm") and true or false
        if wasFarm and not farmOn and not isOn("autoKill") then stopMove() end
        wasFarm = farmOn
        if state.lockedPos and alive() and os.clock() >= state.pauseUntil then
            local p = hrp()
            if p and dist(p.Position, state.lockedPos) > 1 then
                setCFrame(p, cfAt(state.lockedPos))
                pcall(function() p.Velocity = ZERO end)
            end
        elseif isOn("smartFarm") and not isOn("autoKill") and alive() then
            if os.clock() >= state.respawnHoldUntil and os.clock() >= state.pauseUntil then
                local spots = SPOTS[state.mainTrain]
                local sp = spots and spots[state.spotIndex]
                if dumbbellActive() or dumbbellExpected() then
                    -- dumbbell needs no spot: stand on the side-training spot instead (or stay put)
                    sp = sideReady() and SPOTS[state.sideTrain][1] or nil
                elseif noAreaUsable(state.mainTrain) then
                    sp = nil -- below every area: train in place with the tool
                    if state.inPlaceLog ~= state.mainTrain then
                        state.inPlaceLog = state.mainTrain
                        dbg("no usable area for " .. tostring(state.mainTrain) .. ": training in place")
                    end
                end
                local hp = hrp()
                if sp and not (hp and nearTarget(hp.Position, sp[2], REMOVE_DIST)) then moveTo(sp[2], sp[5] == true) end
            end
        end
        end)
        if not okF then loopErr("Farm loop", errF) end
    end
end)

-- ============================================================
-- Safety: flee to the safe spot on low HP / nearby player, then pause farming
-- ============================================================
spawnSafe("loop@1826", function()
    while ui.Alive do
        task.wait(0.2)
        local okS, errS = pcall(function()
        local now = os.clock()
        if (isOn("smartFarm") or isOn("autoKill")) and alive() and now >= state.pauseUntil then
            local reason
            local c = LocalPlayer.Character
            local h = c and c:FindFirstChildOfClass("Humanoid")
            local p = hrp()
            if ui:GetValue("fleeLowHp") and h and h.MaxHealth > 0 and h.Health / h.MaxHealth < 0.35 then
                reason = "low HP"
            end
            if not reason and ui:GetValue(isOn("autoKill") and "fleePlayersKill" or "fleePlayers") and p then
                for _, pl in ipairs(Players:GetPlayers()) do
                    if pl ~= LocalPlayer then
                        local oc = pl.Character
                        local oh = oc and oc:FindFirstChild("HumanoidRootPart")
                        if oh and dist(oh.Position, p.Position) < (tonumber(ui:GetValue("fleeRange")) or 150) then
                            reason = "player near: " .. pl.Name
                            break
                        end
                    end
                end
            end
            if reason and p then
                stopMove()
                state.pauseUntil = now + 15
                setCFrame(p, cfAt(SAFE_SPOT))
                pcall(function() p.Velocity = ZERO end)
                ui:Notify({ Title = "Safety", Content = "Fled (" .. reason .. "), paused 15s" })
            end
        end
        end)
        if not okS then loopErr("Safety loop", errS) end
    end
end)

-- ============================================================
-- Auto-kill loop
-- ============================================================
-- Skill keys from the SKILLS table (Bullet Punch F, Sphere Punch R, Soul Attack B).
-- Pressing a still-locked or cooling-down skill does nothing, so each key is just throttled.
local SKILL_KEYS = {
    { vk = 0x46, gap = 0.3 },
    { vk = 0x52, gap = 0.3 },
    { vk = 0x42, gap = 0.5 },
}
local skillLast = {}

local function spamAttack()
    if ui:GetValue("autoSkills") == false then return end
    local now = os.clock()
    for _, s in ipairs(SKILL_KEYS) do
        if now - (skillLast[s.vk] or 0) >= s.gap then
            skillLast[s.vk] = now
            pcall(_keypress, s.vk); pcall(_keyrelease, s.vk)
        end
    end
end

spawnSafe("loop@1887", function()
    local prevEnemyCount = 0
    while ui.Alive do
        if isOn("autoKill") and os.clock() >= state.pauseUntil then
            local p = hrp()
            if p and alive() then
                local enemies = {}
                local monsters = workspace:FindFirstChild("Monsters")
                local npcCfg = NPCS[state.targetNPC]
                if monsters then
                    for _, obj in ipairs(monsters:GetChildren()) do
                        local nh = obj:FindFirstChildOfClass("Humanoid")
                        local ph = obj:FindFirstChild("HumanoidRootPart")
                        if nh and ph and nh.Health > 0 then
                            if npcCfg and npcCfg.mark then
                                if obj:FindFirstChild(npcCfg.mark) then
                                    enemies[#enemies+1] = obj
                                end
                            elseif npcCfg and validPos(npcCfg.spawn) then
                                if dist(ph.Position, npcCfg.spawn) < 200 then
                                    enemies[#enemies+1] = obj
                                end
                            else
                                enemies[#enemies+1] = obj
                            end
                        end
                    end
                end

                if #enemies > 0 then
                    local best, bestDist = nil, math.huge
                    for _, enemy in ipairs(enemies) do
                        local ph = enemy:FindFirstChild("HumanoidRootPart")
                        if ph then
                            local d = dist(p.Position, ph.Position)
                            if d < bestDist then bestDist = d; best = enemy end
                        end
                    end
                    if best then
                        local ph = best:FindFirstChild("HumanoidRootPart")
                        if ph then
                            moveTo(Vector3.new(ph.Position.X, ph.Position.Y + 4, ph.Position.Z))
                            spamAttack()
                        end
                    end
                    prevEnemyCount = #enemies
                    task.wait(0.05)
                else
                    if prevEnemyCount > 0 then
                        state.killCount = state.killCount + prevEnemyCount
                        prevEnemyCount = 0
                    end
                    if ui:GetValue("useSafe") and npcCfg and validPos(npcCfg.safe) then
                        moveTo(npcCfg.safe)
                    end
                    task.wait(1)
                end
            else task.wait(0.5) end
        else
            prevEnemyCount = 0
            task.wait(1)
        end
    end
end)

spawnSafe("loop@1952", function()
    local wasOn = false
    while ui.Alive do
        task.wait(0.1)
        local on = isOn("autoKill") or false
        if on and not wasOn then
            local cfg = NPCS[state.targetNPC]
            if cfg and validPos(cfg.safe) then teleport(cfg.safe) end
        elseif not on and wasOn then
            stopMove()
        end
        wasOn = on
    end
end)

-- ============================================================
-- Anti-AFK
-- ============================================================
-- Background-safe path: Roblox's own Idled event + VirtualUser (works without window focus where Matcha allows it)
do
    local okVU, errVU = pcall(function()
        local vu = game:GetService("VirtualUser")
        local sig = LocalPlayer.Idled
        bind(sig, function()
            if ui:GetValue("antiAfk") then
                pcall(function() vu:CaptureController(); vu:ClickButton2(Vector2.new(0, 0)) end)
                dbg("antiAfk: Idled fired, VirtualUser click sent")
            end
        end)
    end)
    dbg("antiAfk VirtualUser/Idled hook: " .. (okVU and "ok" or ("unavailable: " .. tostring(errVU))))
end

spawnSafe("loop@1985", function()
    while ui.Alive do
        for _ = 1, 12 do
            if not ui.Alive then return end
            task.wait(5)
        end
        if ui:GetValue("antiAfk") then
            dbg("antiAfk tick, rbxActive=" .. tostring(typeof(isrbxactive) == "function" and isrbxactive()))
            -- no jumping (it disturbs training): a 2px cursor wiggle plus a tap of an unused key (F13)
            if typeof(mousemoverel) == "function" then
                pcall(mousemoverel, 2, 0); task.wait(0.05); pcall(mousemoverel, -2, 0)
            end
            pcall(_keypress, 0x7C); task.wait(0.05); pcall(_keyrelease, 0x7C)
        end
    end
end)

-- ============================================================
-- JDUI UI Setup
-- ============================================================

-- ---- Stats Tab ----
-- long tabs (Teleport, Farm) scroll instead of being cut into pages (drag the scrollbar on the right)
pcall(function() ui:SetOverflow("Scroll") end)
local L = {} -- UI labels (one table instead of ~30 top-level locals: Matcha limits locals per function)
local statsTab = ui:AddTab({ Title = "Stats" })

local overviewIsland = statsTab:AddIsland({ Title = "Overview" })
local statLabels = {}
for _, st in ipairs(STATS) do
    statLabels[st.key] = overviewIsland:AddLabel({ Title = st.name .. ": loading..." })
end

local extraIsland = statsTab:AddIsland({ Title = "Profile" })
L.rankLabel = extraIsland:AddLabel({ Title = "Rank: --" })
L.repLabel  = extraIsland:AddLabel({ Title = "Rep: --" })
L.statusLabel = extraIsland:AddLabel({ Title = "Status: --" })
L.killsLabel  = extraIsland:AddLabel({ Title = "Kills: --" })

local sessionIsland = statsTab:AddIsland({ Title = "Session" })
L.sessionLabel = sessionIsland:AddLabel({ Title = "Session: 0m | 0 fps | 0 ms" })
L.killLabel    = sessionIsland:AddLabel({ Title = "Kills: 0 (0/min)" })

local goalIsland = statsTab:AddIsland({ Title = "Goal Calculator" })
goalIsland:AddTextbox({
    Title = "Goal Target",
    Placeholder = "e.g. 1B, 500M, 10T",
    Flag = "goalText",
    Callback = function(text)
        local n = parseNumber(text)
        if n and n > 0 then state.goalTarget = n end
    end
})
local goalLabels = {}
for _, st in ipairs(STATS) do
    goalLabels[st.key] = goalIsland:AddLabel({ Title = st.name .. ": --" })
end

-- ---- Farm Tab ----
local farmTab = ui:AddTab({ Title = "Farm" })

local trainIsland = farmTab:AddIsland({ Title = "Training" })
local autoSelectArea -- assigned after the spot dropdown exists
trainIsland:AddToggle({
    Title = "Smart Farm", Flag = "smartFarm", Default = false, Save = false,
    Callback = function(v)
        flagMirror.smartFarm = v and true or false
        if v then
            if autoSelectArea then autoSelectArea(true) end
            -- every start re-equips and re-picks the tier (the old pick may be gone after tool changes)
            state.equipTries = 0
            state.chainLevel = 0
            ACTIVE_CHAIN.level = 0
            state.tierSel = {}
            state.tierRef = {}
            state.tierTries = {}
            state.tierWarned = {}
            state.equipDbg = nil
        end
        if v then
            local spots = SPOTS[state.mainTrain]
            local sp = spots and spots[state.spotIndex]
            local p = hrp()
            dbg("toggle smartFarm ON train=" .. tostring(state.mainTrain) .. " spot=" .. tostring(state.spotIndex)
                .. " target=" .. tostring(sp and sp[1]) .. " char=" .. tostring(p ~= nil) .. " alive=" .. tostring(alive()))
            ui:Notify({ Title = "Smart Farm ON", Content = tostring(state.mainTrain) .. " spot " .. tostring(state.spotIndex)
                .. " | target " .. tostring(sp and sp[1]) .. " | char " .. tostring(p ~= nil) .. " | alive " .. tostring(alive()) })
            -- with the dumbbell the farm loop picks the spot (side training), so no FS spot walk here
            if sp and not (dumbbellActive() or dumbbellExpected() or noAreaUsable(state.mainTrain)) then moveTo(sp[2], sp[5] == true) end
        else stopMove() end
    end
})
trainIsland:AddToggle({ Title = "Auto Select Area", Flag = "autoArea", Default = true,
    Description = "Always farms the best area your current stat allows (all stats)" })
trainIsland:AddToggle({ Title = "Auto-Progression", Flag = "autoProg", Default = true,
    Description = "Advances to next spot when stat reaches threshold" })
trainIsland:AddToggle({ Title = "Auto-Quest", Flag = "autoQuest", Default = true,
    Description = "Follows main quest line: stats first, NPC kills last. Fully autonomous." })

local spotDropdown
local statDropdown = trainIsland:AddDropdown({
    Title = "Stat to Train", Flag = "mainTrain",
    Options = STAT_NAMES,
    Default = STAT_NAMES[KEY_TO_IDX[state.mainTrain]],
    Callback = function(val)
        state.mainTrain = NAME_TO_KEY[val] or "BT"
        state.spotIndex = 1
        if spotDropdown then
            spotDropdown:SetOptions(spotNames(state.mainTrain))
            local names = spotNames(state.mainTrain)
            if names[1] then spotDropdown:SetValue(names[1]) end
        end
    end
})

state.sideDropdown = trainIsland:AddDropdown({
    Title = "Side training with Dumbbell", Flag = "sideTrain",
    Options = { "Off", "MS (Treadmill)", "JF (Trampoline)" },
    Default = "MS (Treadmill)",
    Callback = function(val)
        local v = tostring(val or "")
        state.sideTrain = (v:find("^MS") and "MS") or (v:find("^JF") and "JF") or nil
        state.tierSel.weight, state.sideSince, state.sideWarned = nil, nil, nil
        dbg("side training -> " .. tostring(state.sideTrain))
    end
})

spotDropdown = trainIsland:AddDropdown({
    Title = "Training Spot", Flag = "spotPicker",
    Options = spotNames(state.mainTrain),
    Default = (SPOTS[state.mainTrain] or {})[1] and (SPOTS[state.mainTrain])[1][1],
    Callback = function(val)
        local idx = spotByName(state.mainTrain, val)
        state.spotIndex = idx
        if isOn("smartFarm") then
            local sp = SPOTS[state.mainTrain] and SPOTS[state.mainTrain][idx]
            -- with the dumbbell the farm loop picks the spot (side training), so no FS spot walk here
            if sp and not (dumbbellActive() or dumbbellExpected() or noAreaUsable(state.mainTrain)) then moveTo(sp[2], sp[5] == true) end
        end
    end
})

autoSelectArea = function(force)
    if ui:GetValue("autoArea") == false then return end
    local spots = SPOTS[state.mainTrain]
    if not spots or #spots == 0 then return end
    local idx = bestSpotForStat(state.mainTrain)
    if idx ~= state.spotIndex then
        state.spotIndex = idx
        if spotDropdown then pcall(function() spotDropdown:SetValue(spots[idx][1]) end) end
        dbg("auto select area -> " .. spots[idx][1])
    end
end

L.spotInfoLabel = trainIsland:AddLabel({ Title = "Mult: --" })
L.spotRateLabel = trainIsland:AddLabel({ Title = "Best: --" })

local optIsland = farmTab:AddIsland({ Title = "Options" })
optIsland:AddToggle({ Title = "Anti AFK", Flag = "antiAfk", Default = false })
optIsland:AddToggle({ Title = "Auto Play (intro / respawn screen)", Flag = "autoPlay", Default = true,
    Description = "Clicks the Play button when it is on screen (Roblox must be the active window)" })
optIsland:AddToggle({ Title = "Flee on low HP (<35%)", Flag = "fleeLowHp", Default = true,
    Description = "Teleports to the safe spot and pauses farming for 15s" })
optIsland:AddToggle({ Title = "Flee near players (Auto Kill)", Flag = "fleePlayersKill", Default = true,
    Description = "While Auto Kill runs: other players within the range below send you to the safe spot" })
optIsland:AddToggle({ Title = "Flee near players (Smart Farm)", Flag = "fleePlayers", Default = false,
    Description = "Same for stat training (Smart Farm)" })
optIsland:AddSlider({ Title = "Player flee range", Flag = "fleeRange",
    Min = 30, Max = 500, Step = 10, Default = 150, Suffix = " studs" })
optIsland:AddDivider()
optIsland:AddToggle({ Title = "Noclip", Flag = "noclip", Default = false,
    Callback = function(v) noclipUserOn = v; refreshNoclip() end
})
optIsland:AddToggle({ Title = "Spot ESP", Flag = "spotEsp", Default = false,
    Description = "Shows training spots on screen with WorldToScreen" })
optIsland:AddDivider()
optIsland:AddButton({ Title = "Lock Position", Callback = function()
    local p = hrp()
    if p then
        state.lockedPos = p.Position
        ui:Notify({ Title = "SPTS Hub", Content = "Position locked" })
    end
end })
optIsland:AddButton({ Title = "Unlock Position", Callback = function()
    state.lockedPos = nil
    ui:Notify({ Title = "SPTS Hub", Content = "Position unlocked" })
end })

-- ---- NPC Tab ----
local npcTab = ui:AddTab({ Title = "NPCs" })

local killIsland = npcTab:AddIsland({ Title = "Auto Kill" })
killIsland:AddToggle({ Title = "Enable Auto Kill", Flag = "autoKill", Default = false, Save = false,
    Callback = function(v) flagMirror.autoKill = v and true or false end })
killIsland:AddToggle({ Title = "Auto Skills (F / R / B)", Flag = "autoSkills", Default = true,
    Description = "Throttled Bullet Punch, Sphere Punch, Soul Attack while killing" })
killIsland:AddDropdown({
    Title = "Target NPC", Flag = "targetNpc",
    Options = NPC_NAMES,
    Default = state.targetNPC,
    Callback = function(val)
        if NPCS[val] then
            state.targetNPC = val
            if isOn("autoKill") then
                local cfg = NPCS[val]
                if cfg and validPos(cfg.safe) then teleport(cfg.safe) end
            end
        end
    end
})
killIsland:AddToggle({ Title = "Return to Safe Spot", Flag = "useSafe", Default = true })
L.npcInfoLabel = killIsland:AddLabel({ Title = "NPC Info: --" })

local killStatsIsland = npcTab:AddIsland({ Title = "Kill Stats" })
L.npcKillLabel = killStatsIsland:AddLabel({ Title = "Kills: 0" })
L.npcRateLabel = killStatsIsland:AddLabel({ Title = "Rate: 0/min" })
killStatsIsland:AddButton({ Title = "Reset Counter", Callback = function()
    state.killCount = 0
    state.killStart = os.clock()
    ui:Notify({ Title = "SPTS Hub", Content = "Kill counter reset" })
end })
killStatsIsland:AddButton({ Title = "TP to Safe Spot", Callback = function()
    local cfg = NPCS[state.targetNPC]
    if cfg and validPos(cfg.safe) then teleport(cfg.safe)
    else ui:Notify({ Title = "SPTS Hub", Content = "No safe spot known for " .. tostring(state.targetNPC) }) end
end })

-- ---- Quest Tab ----
local questTab = ui:AddTab({ Title = "Quests" })

local questIsland = questTab:AddIsland({ Title = "Main Quest Progress" })
L.questTierLabel   = questIsland:AddLabel({ Title = "Current: loading..." })
questIsland:AddButton({ Title = "Test: go to Sath and talk", Callback = function()
    task.spawn(function() pcall(Util.talkTest) end)
end })
L.questTask1Label  = questIsland:AddLabel({ Title = "" })
L.questTask2Label  = questIsland:AddLabel({ Title = "" })
L.questTask3Label  = questIsland:AddLabel({ Title = "" })
L.questTask4Label  = questIsland:AddLabel({ Title = "" })
L.questUnlockLabel = questIsland:AddLabel({ Title = "" })
local questTaskLabels  = { L.questTask1Label, L.questTask2Label, L.questTask3Label, L.questTask4Label }

local previewIsland = questTab:AddIsland({ Title = "Quest Preview" })
L.previewEtaLabel  = previewIsland:AddLabel({ Title = "ETA: --" })
L.previewNextLabel = previewIsland:AddLabel({ Title = "Next: --" })

local skillIsland = questTab:AddIsland({ Title = "Skill Tracker" })
L.skillLabel = skillIsland:AddLabel({ Title = "Loading skill data..." })

-- ---- Teleport Tab ----
local tpTab = ui:AddTab({ Title = "Teleport" })

for _, statKey in ipairs(STAT_KEYS) do
    local spots = SPOTS[statKey]
    if spots and #spots > 0 then
        -- BT has 8 plain areas + 8 per chain: one island per group keeps the lists short
        local islands, order = {}, {}
        for _, sp in ipairs(spots) do
            local group, label = STAT_NAMES[KEY_TO_IDX[statKey]], sp[1]
            local chainName, area = sp[1]:match("^(Chain [IV]+) %+ (.+)$")
            if chainName then group, label = "BT " .. chainName, area end
            if not islands[group] then
                islands[group] = tpTab:AddIsland({ Title = group })
                order[#order + 1] = group
            end
            islands[group]:AddButton({
                Title = label .. " (x" .. fmt(sp[4]) .. ")",
                Callback = function() teleport(sp[2]) end
            })
        end
    end
end

local npcTpIsland = tpTab:AddIsland({ Title = "NPC Spawns" })
for _, name in ipairs(NPC_NAMES) do
    local cfg = NPCS[name]
    if cfg and validPos(cfg.spawn) then
        npcTpIsland:AddButton({
            Title = "T" .. cfg.tier .. " " .. name .. " (" .. (cfg.diff or "?") .. ")",
            Callback = function() teleport(cfg.spawn) end
        })
    end
end

local poiIsland = tpTab:AddIsland({ Title = "Points of Interest" })
poiIsland:AddButton({ Title = "Gym (Chains/Weights)", Callback = function()
    teleport(Vector3.new(-486, 266, 1480))
end })
poiIsland:AddButton({ Title = "Shop Keeper", Callback = function()
    teleport(Vector3.new(69.18, 270.54, 733.27))
end })
poiIsland:AddButton({ Title = "Psychic Island", Callback = function()
    teleport(Vector3.new(-2534, 5490, -535))
end })
poiIsland:AddButton({ Title = "Dumbbell Area", Callback = function()
    teleport(Vector3.new(-486, 249, 1503))
end })
poiIsland:AddButton({ Title = "Sath (quest NPC)", Callback = function()
    teleport(SATH_POS)
end })

-- ---- Equipment Tab ----
local equipTab = ui:AddTab({ Title = "Equipment" })

local chainIsland = equipTab:AddIsland({ Title = "Chains (BT Boost)" })
chainIsland:AddLabel({ Title = "Auto (Smart Farm): best chain, loops back to first BT spot" })
L.chainInfoLabel = chainIsland:AddLabel({ Title = "Best chain: --" })

local dbIsland = equipTab:AddIsland({ Title = "Dumbbells (FS Boost)" })
dbIsland:AddLabel({ Title = "Auto (Smart Farm): best dumbbell, spot ignored" })
L.dbInfoLabel = dbIsland:AddLabel({ Title = "Best dumbbell: --" })

local weightIsland = equipTab:AddIsland({ Title = "Weights (MS/JF Boost)" })
weightIsland:AddLabel({ Title = "Auto (Smart Farm): best weight for MS/JF" })
L.weightInfoLabel = weightIsland:AddLabel({ Title = "Best weight: --" })

-- ---- Combat Tab ----
local combatTab = ui:AddTab({ Title = "Combat" })

local calcIsland = combatTab:AddIsland({ Title = "Combat Calculator" })
L.calcOneShot = calcIsland:AddLabel({ Title = "One-Shot: need -- FS" })
L.calcTank    = calcIsland:AddLabel({ Title = "Tank hits: need -- BT" })
calcIsland:AddTextbox({
    Title = "Target BT/FS",
    Placeholder = "e.g. 1B, 500M",
    Flag = "combatTarget",
    Callback = function(text)
        local n = parseNumber(text)
        if n and n > 0 then
            L.calcOneShot:SetText("One-Shot: need " .. fmt(n * 10) .. " FS (you: " .. fmt(readStat("FS") or 0) .. ")")
            L.calcTank:SetText("Tank hits: need " .. fmt(n * 10) .. " BT (you: " .. fmt(readStat("BT") or 0) .. ")")
        end
    end
})

local espIsland = combatTab:AddIsland({ Title = "Player ESP" })
espIsland:AddToggle({ Title = "Show Players", Flag = "playerEsp", Default = false,
    Description = "Marks other players on screen with distance" })

local miscIsland = combatTab:AddIsland({ Title = "Movement" })
miscIsland:AddToggle({ Title = "Speed Boost", Flag = "speedBoost", Default = false,
    Callback = function(v)
        if not v then
            pcall(function()
                local c = LocalPlayer.Character
                local h = c and c:FindFirstChildOfClass("Humanoid")
                if h then h.WalkSpeed = 16; h.JumpPower = 50 end
            end)
        end
    end
})
miscIsland:AddToggle({ Title = "Infinite Jump", Flag = "infJump", Default = false })
miscIsland:AddSlider({
    Title = "Walk Speed", Flag = "walkSpeed",
    Min = 16, Max = 500, Step = 1, Default = 16, Suffix = " studs/s",
})
miscIsland:AddSlider({
    Title = "Jump Power", Flag = "jumpPower",
    Min = 50, Max = 500, Step = 1, Default = 50, Suffix = " studs",
})

-- ---- Utils Tab ----
local utilsTab = ui:AddTab({ Title = "Utils" })

local rotIsland = utilsTab:AddIsland({ Title = "Multi-Stat Rotation" })
rotIsland:AddToggle({ Title = "Enable Rotation", Flag = "rotation", Default = false,
    Description = "Rotates between stats on a timer for balanced training" })
rotIsland:AddSlider({
    Title = "Interval", Flag = "rotInterval",
    Min = 60, Max = 900, Step = 30, Default = 300, Suffix = " sec",
})
rotIsland:AddToggle({ Title = "Include BT", Flag = "rotBT", Default = true })
rotIsland:AddToggle({ Title = "Include FS", Flag = "rotFS", Default = true })
rotIsland:AddToggle({ Title = "Include PP", Flag = "rotPP", Default = true })
rotIsland:AddToggle({ Title = "Include MS", Flag = "rotMS", Default = false })
rotIsland:AddToggle({ Title = "Include JF", Flag = "rotJF", Default = false })

local timerIsland = utilsTab:AddIsland({ Title = "Training Timer" })
timerIsland:AddSlider({
    Title = "Timer Minutes", Flag = "timerMin",
    Min = 1, Max = 120, Step = 1, Default = 30, Suffix = " min",
})
timerIsland:AddButton({ Title = "Start Timer", Callback = function()
    state.timerEnd = os.clock() + (ui:GetValue("timerMin") or 30) * 60
    state.timerNotified = false
    ui:Notify({ Title = "Timer", Content = "Started: " .. (ui:GetValue("timerMin") or 30) .. " min" })
end })
timerIsland:AddButton({ Title = "Cancel Timer", Callback = function()
    state.timerEnd = 0
end })
L.timerLabel = timerIsland:AddLabel({ Title = "Timer: inactive" })

local snapIsland = utilsTab:AddIsland({ Title = "Stat Snapshot" })
local snapLabels = {}
snapIsland:AddButton({ Title = "Take Snapshot", Callback = function()
    state.snapshot = {}
    for _, st in ipairs(STATS) do state.snapshot[st.key] = readStat(st.key) or 0 end
    state.snapshotTime = os.clock()
    ui:Notify({ Title = "Snapshot", Content = "Stats captured" })
end })
snapIsland:AddButton({ Title = "Clear Snapshot", Callback = function()
    state.snapshot = nil
    for _, st in ipairs(STATS) do
        if snapLabels[st.key] then snapLabels[st.key]:SetText("") end
    end
end })
for _, st in ipairs(STATS) do
    snapLabels[st.key] = snapIsland:AddLabel({ Title = "" })
end

-- ============================================================
-- Player ESP Drawing
-- ============================================================
local playerEspDrawings = {}

bind(RunService.Heartbeat, function()
    local show = ui:GetValue("playerEsp")
    if not show then
        for _, d in pairs(playerEspDrawings) do
            d.lbl.Visible = false; d.dot.Visible = false
        end
        return
    end
    local seen = {}
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LocalPlayer then
            local char = plr.Character
            local head = char and char:FindFirstChild("Head")
            if head then
                seen[plr.Name] = true
                if not playerEspDrawings[plr.Name] then
                    local lbl = Drawing.new("Text")
                    lbl.Size = 14; lbl.Center = true; lbl.Outline = true
                    lbl.Color = Color3.fromRGB(255, 100, 100)
                    local dot = Drawing.new("Circle")
                    dot.Radius = 3; dot.Filled = true; dot.NumSides = 12
                    dot.Color = Color3.fromRGB(255, 100, 100)
                    playerEspDrawings[plr.Name] = { lbl = lbl, dot = dot }
                end
                local d = playerEspDrawings[plr.Name]
                local p2, onScreen = w2s(head.Position)
                d.lbl.Visible = onScreen; d.dot.Visible = onScreen
                if onScreen then
                    d.dot.Position = p2
                    d.lbl.Position = Vector2.new(p2.X, p2.Y - 20)
                    local myP = hrp()
                    local dd = myP and math.floor(dist(myP.Position, head.Position)) or 0
                    d.lbl.Text = plr.Name .. " [" .. dd .. "m]"
                end
            end
        end
    end
    for name, d in pairs(playerEspDrawings) do
        if not seen[name] then
            -- player left / no head: free the drawing objects instead of leaking them
            d.lbl.Visible = false; d.dot.Visible = false
            pcall(function() d.lbl:Remove() end)
            pcall(function() d.dot:Remove() end)
            playerEspDrawings[name] = nil
        end
    end
end)

-- ============================================================
-- Speed Boost + Infinite Jump
-- ============================================================
spawnSafe("loop@2451", function()
    while ui.Alive do
        task.wait(0.1)
        if ui:GetValue("speedBoost") then
            pcall(function()
                local c = LocalPlayer.Character
                local h = c and c:FindFirstChildOfClass("Humanoid")
                if h then
                    h.WalkSpeed = ui:GetValue("walkSpeed") or 100
                    h.JumpPower = ui:GetValue("jumpPower") or 50
                end
            end)
        end
    end
end)

pcall(function()
    local UIS = game:GetService("UserInputService")
    bind(UIS.JumpRequest, function()
        if ui:GetValue("infJump") then
            pcall(function()
                local c = LocalPlayer.Character
                local h = c and c:FindFirstChildOfClass("Humanoid")
                if h then h:ChangeState(Enum.HumanoidStateType.Jumping) end
            end)
        end
    end)
end)

-- Training rate for ETA: best measured spot rate, else the session average
local function trainRate(key)
    local best = 0
    for _, r in pairs(state.spotRates[key] or {}) do
        if r > best then best = r end
    end
    if best > 0 then return best, true end
    for _, st in ipairs(STATS) do
        if st.key == key and st.rateMin and st.rateMin > 0 then return st.rateMin, false end
    end
    return nil, false
end

local function questTasksText(q)
    local parts = {}
    for _, t in ipairs(q.tasks) do
        if t.stat then parts[#parts+1] = t.stat .. " " .. fmt(t.target)
        elseif t.action == "defeat" then parts[#parts+1] = "defeat " .. t.count .. " " .. t.npc end
    end
    return table.concat(parts, ", ")
end

-- ============================================================
-- Floating Stats Box (optional — JDUI may not support CreateBox)
-- ============================================================
local statsBox
pcall(function()
    statsBox = ui:CreateBox({ Title = "Stats" })
    statsBox:SetVisible(true)
end)

overlayHide = function()
    local st = { menu = ui.Visible, box = statsBox and statsBox.Visible }
    if not st.menu and not st.box then return nil end
    if st.menu then pcall(function() ui:SetOpen(false) end) end
    if st.box and statsBox then pcall(function() statsBox:SetVisible(false) end) end
    return st
end
overlayShow = function(st)
    -- the hub menu is NOT reopened by itself (it popped up right after the tier click); open it with its key
    if st.box and statsBox and ui.Alive then pcall(function() statsBox:SetVisible(true) end) end
end

-- ============================================================
-- Periodic Update Loop
-- ============================================================
spawnSafe("loop@2526", function()
    local lastRate = 0
    while ui.Alive do
        task.wait(0.3)
        -- pcall: one bad label/read must not kill the whole update loop for good
        local okTick, errTick = pcall(function()
        local now = os.clock()
        if now - lastRate > 5 then updateRates(); lastRate = now end

        -- FPS
        local elapsed = now - fpsClockStart
        if elapsed >= 1 then
            currentFps = math.floor(frameCount / elapsed)
            frameCount, fpsClockStart = 0, now
        end

        -- Ping
        local ping = 0
        pcall(function() ping = GetPingValue and GetPingValue() or 0 end)

        -- Update stat labels + floating box
        if statsBox then pcall(function() statsBox:Clear() end) end
        for _, st in ipairs(STATS) do
            local v = readStat(st.key)
            if v then
                local mult = readMult(st.key)
                local rate = ""
                if st.rateMin and st.rateMin > 0 then
                    rate = " (" .. fmt(st.rateMin) .. "/m)"
                end
                local text = st.key .. ": " .. fmt(v) .. " " .. mult .. rate
                statLabels[st.key]:SetText(text)
                if statsBox then pcall(function() statsBox:Text(st.key, fmt(v) .. " " .. mult .. rate) end) end

                local rem = math.max(0, state.goalTarget - v)
                local eta = st.rateMin and st.rateMin > 0 and (rem / st.rateMin) or nil
                goalLabels[st.key]:SetText(
                    st.name .. ": " .. fmt(v) .. " / " .. fmt(state.goalTarget)
                    .. " | ETA " .. fmtTime(eta))
            else
                statLabels[st.key]:SetText(st.name .. ": --")
                goalLabels[st.key]:SetText(st.name .. ": --")
            end
        end

        -- Profile info (Rank, Rep, Status, Kill counts from InfoFrame)
        local _, info2 = getUI()
        if info2 then
            local rt = info2:FindFirstChild("RankTxt")
            if rt then L.rankLabel:SetText(rt.Text or "Rank: --") end
            local rp = info2:FindFirstChild("RepTxt")
            if rp then L.repLabel:SetText(rp.Text or "Rep: --") end
            local st2 = info2:FindFirstChild("StatusTxt")
            if st2 then L.statusLabel:SetText(st2.Text or "Status: --") end
            local kt = info2:FindFirstChild("KilledTxt")
            if kt then L.killsLabel:SetText(kt.Text or "Kills: --") end
        end

        -- Session info
        local sesMin = (now - state.sessionStart) / 60
        L.sessionLabel:SetText("Session: " .. fmtTime(sesMin) .. " | "
            .. currentFps .. " fps | " .. math.floor(ping) .. " ms")

        -- Kill stats
        local killElapsed = now - state.killStart
        local kpm = killElapsed > 60 and (state.killCount / killElapsed * 60) or 0
        L.killLabel:SetText("Kills: " .. state.killCount .. " (" .. string.format("%.1f", kpm) .. "/min)")
        L.npcKillLabel:SetText("Kills: " .. state.killCount)
        L.npcRateLabel:SetText("Rate: " .. string.format("%.1f", kpm) .. "/min | Session: " .. fmtTime(killElapsed/60))

        -- NPC info update
        local npcCfg = NPCS[state.targetNPC]
        if npcCfg then
            L.npcInfoLabel:SetText("T" .. npcCfg.tier .. " " .. state.targetNPC
                .. " | " .. (npcCfg.req or "?") .. " | " .. (npcCfg.diff or "?"))
        end

        -- Spot info
        local sp = SPOTS[state.mainTrain] and SPOTS[state.mainTrain][state.spotIndex]
        if sp then
            local curVal = readStat(state.mainTrain) or 0
            local safeText = ""
            if state.mainTrain == "BT" and spotReqRaw("BT", state.spotIndex) > 0 then
                local ratio = curVal / spotReqRaw("BT", state.spotIndex)
                if ratio >= 4 then safeText = " | Safe AFK"
                elseif ratio >= 2 then safeText = " | Risky AFK"
                else safeText = " | NOT safe" end
            end
            if noAreaUsable(state.mainTrain) then
                L.spotInfoLabel:SetText("No area usable yet: training in place")
            else
                L.spotInfoLabel:SetText("Mult x" .. fmt(sp[4]) .. safeText)
            end
        end

        -- Quest progress display (live GUI or fallback)
        local quest, qTasks = getQuestProgress()
        if quest then
            local tierStr = quest.live and "LIVE" or ("Tier " .. quest.tier)
            L.questTierLabel:SetText("Main Quest — " .. tierStr .. (quest.ready and " (ready to claim)" or ""))
            for i = 1, 4 do
                local t = qTasks[i]
                if t then
                    if t.stat then
                        local pct = t.target > 0 and math.min(100, t.cur / t.target * 100) or 0
                        local mark = t.done and "[DONE]" or string.format("[%.0f%%]", pct)
                        questTaskLabels[i]:SetText(
                            mark .. " " .. t.stat .. ": " .. fmt(t.cur) .. " / " .. fmt(t.target))
                    elseif t.action == "defeat" then
                        local curK = t.cur and math.floor(t.cur) or 0
                        questTaskLabels[i]:SetText(
                            "[LAST] Defeat " .. (t.npc or "NPC") .. ": " .. curK .. "/" .. (t.count or "?"))
                    elseif t.raw then
                        local mark = t.done and "[DONE]" or "[??]"
                        questTaskLabels[i]:SetText(mark .. " " .. t.raw)
                    end
                else
                    questTaskLabels[i]:SetText("")
                end
            end
            L.questUnlockLabel:SetText(quest.unlocks and ("Unlocks: " .. quest.unlocks) or "")
        else
            L.questTierLabel:SetText("All quests complete!")
            for i = 1, 4 do questTaskLabels[i]:SetText("") end
            L.questUnlockLabel:SetText("")
        end

        -- Skill tracker
        -- live quests have no tier number: estimate it from the hardcoded table + current stats
        local questTier = (quest and type(quest.tier) == "number") and quest.tier or estimateQuestTier()
        local unlocked, locked = {}, {}
        for _, sk in ipairs(SKILLS) do
            if sk.tier < questTier then
                unlocked[#unlocked+1] = sk.name .. (sk.key and " [" .. sk.key .. "]" or "")
            else
                locked[#locked+1] = "T" .. sk.tier .. " " .. sk.name
            end
        end
        local skillText = "Unlocked: " .. (#unlocked > 0 and table.concat(unlocked, ", ") or "none")
        if #locked > 0 then
            skillText = skillText .. "\nNext: " .. locked[1]
        end
        L.skillLabel:SetText(skillText)

        -- Quest preview: sequential ETA for the open stat tasks + what the next quest asks for
        do
            local etaMin, pending, known, measured = 0, 0, true, true
            for _, t in ipairs(qTasks) do
                if t.stat and not t.done then
                    pending = pending + 1
                    local r, isMeasured = trainRate(t.stat)
                    if r then
                        etaMin = etaMin + math.max(0, (t.target or 0) - (t.cur or 0)) / r
                        if not isMeasured then measured = false end
                    else known = false end
                end
            end
            if not quest then
                L.previewEtaLabel:SetText("ETA: no open quest")
            elseif pending == 0 then
                L.previewEtaLabel:SetText("ETA: stat tasks done")
            elseif known then
                L.previewEtaLabel:SetText("ETA: ~" .. fmtTime(etaMin) .. (measured and "" or " (rough, session avg)"))
            else
                L.previewEtaLabel:SetText("ETA: measuring... (farm ~60s at a spot)")
            end
            local nextQ = QUESTS[estimateQuestTier() + 1]
            if nextQ then
                L.previewNextLabel:SetText("Then T" .. nextQ.tier .. ": " .. questTasksText(nextQ)
                    .. (nextQ.unlocks and (" -> " .. nextQ.unlocks) or ""))
            else
                L.previewNextLabel:SetText("Then: no further quests")
            end
        end

        -- Measured training rate per spot (stat gain/min while parked at the spot)
        do
            local key = state.mainTrain
            local spots = SPOTS[key]
            local spp = spots and spots[state.spotIndex]
            local p = hrp()
            local active = isOn("smartFarm") and not isOn("autoKill") and spp and p and alive()
                and now >= state.respawnHoldUntil and now >= state.pauseUntil
                and (dumbbellActive() or dist(p.Position, spp[2]) < 12)
            if active then
                local tool = equippedToolName()
                local tag = (tool and tool ~= "Fist Training" and tool ~= "Meditate") and (" [" .. tool .. "]") or ""
                local label = (dumbbellActive() and "Dumbbell" or spp[1]) .. tag
                local v = readStat(key)
                if v then
                    local mt = state.spotMeter
                    if not mt or mt.key ~= key or mt.label ~= label or v < mt.v0 then
                        state.spotMeter = { key = key, label = label, t0 = now, v0 = v }
                    elseif now - mt.t0 >= 60 then
                        state.spotRates[key] = state.spotRates[key] or {}
                        state.spotRates[key][label] = (v - mt.v0) / (now - mt.t0) * 60
                        mt.t0, mt.v0 = now, v
                    end
                end
            else
                state.spotMeter = nil
            end

            local rates = state.spotRates[key]
            if rates and next(rates) then
                local list = {}
                for l, r in pairs(rates) do list[#list+1] = { l = l, r = r } end
                table.sort(list, function(a, b) return a.r > b.r end)
                local parts = {}
                parts[1] = list[1].l:gsub("Chain ", "C"):gsub(" %+ ", "+") .. " " .. fmt(list[1].r) .. "/m"
                L.spotRateLabel:SetText("Best: " .. parts[1])
                local curL = state.spotMeter and state.spotMeter.label
                local curR = curL and rates[curL]
                if curR and list[1].l ~= curL and list[1].r > curR * 1.2 then
                    local flag = key .. "|" .. list[1].l .. "|" .. curL
                    if not state.spotSuggested[flag] then
                        state.spotSuggested[flag] = true
                        ui:Notify({ Title = "Better spot", Content = list[1].l .. " measured "
                            .. fmt(list[1].r) .. "/m vs " .. fmt(curR) .. "/m here" })
                    end
                end
            else
                L.spotRateLabel:SetText("Best: -- (60s per spot)")
            end
        end

        -- Auto-progression with chain loop
        if isOn("smartFarm") then autoSelectArea() end
        if ui:GetValue("autoProg") and isOn("smartFarm") then
            local spots = SPOTS[state.mainTrain]
            local curVal = readStat(state.mainTrain) or 0
            if spots then
                if state.mainTrain == "BT" and state.chainLoopPending then
                    -- a better chain just came into hand: restart the spot ladder
                    state.chainLoopPending = false
                    dbg("chain loop: new chain " .. tostring(state.chainLevel) .. " -> back to spot 1")
                    state.spotIndex = 1
                    if spotDropdown then spotDropdown:SetValue(spots[1][1]) end
                    ui:Notify({ Title = "Chain Loop", Content = "New chain equipped, back to " .. spots[1][1] })
                elseif state.spotIndex < #spots then
                    local nextSp = spots[state.spotIndex + 1]
                    if nextSp and curVal >= spotReq(state.mainTrain, state.spotIndex + 1) then
                        state.spotIndex = state.spotIndex + 1
                        if spotDropdown then spotDropdown:SetValue(nextSp[1]) end
                        ui:Notify({ Title = "Progression", Content = "Advanced to " .. nextSp[1] })
                    end
                end
            end
        end

        -- Auto-Quest: stats first, NPC kills LAST.
        if ui:GetValue("autoQuest") and isOn("smartFarm") then
            if quest then
                local statTasks, npcTasks, otherTasks = {}, {}, {}
                for _, t in ipairs(qTasks) do
                    if not t.done then
                        if t.stat then statTasks[#statTasks+1] = t
                        elseif t.action == "defeat" then npcTasks[#npcTasks+1] = t
                        else otherTasks[#otherTasks+1] = t end
                    end
                end

                if #statTasks > 0 then
                    local nextTask = statTasks[1]
                    if isOn("autoKill") then
                        setOn("autoKill", false)
                        stopMove()
                    end
                    if state.mainTrain ~= nextTask.stat then
                        state.mainTrain = nextTask.stat
                        local name = STAT_NAMES[KEY_TO_IDX[nextTask.stat]]
                        if statDropdown then statDropdown:SetValue(name) end
                        local spotIdx = bestSpotForStat(nextTask.stat)
                        state.spotIndex = spotIdx
                        local sp2 = SPOTS[nextTask.stat] and SPOTS[nextTask.stat][spotIdx]
                        if sp2 and spotDropdown then
                            spotDropdown:SetOptions(spotNames(nextTask.stat))
                            spotDropdown:SetValue(sp2[1])
                        end
                        local tierStr2 = quest.live and "LIVE" or ("T" .. quest.tier)
                        ui:Notify({ Title = "Auto-Quest",
                            Content = tierStr2 .. ": training " .. nextTask.stat
                            .. " (" .. #statTasks .. " stat tasks left)" })
                    end
                elseif #npcTasks > 0 then
                    local npcTask = npcTasks[1]
                    if not isOn("autoKill") then
                        local npcName = npcTask.npc or "Bully"
                        -- Try to match NPC name from quest text to our NPC table
                        if not NPCS[npcName] then
                            for n, cfg in pairs(NPCS) do
                                if npcName:lower():find(n:lower(), 1, true) then
                                    npcName = n; break
                                end
                            end
                        end
                        if NPCS[npcName] then state.targetNPC = npcName end
                        setOn("autoKill", true)
                        local tierStr2 = quest.live and "LIVE" or ("T" .. quest.tier)
                        ui:Notify({ Title = "Auto-Quest",
                            Content = tierStr2 .. ": stats done → killing "
                            .. (npcTask.npc or "NPCs") .. " (x" .. (npcTask.count or "?") .. ")" })
                    end
                elseif isOn("autoKill") then
                    -- nothing left to do for this quest (waiting for claim): stop killing
                    setOn("autoKill", false)
                    stopMove()
                end
            else
                if isOn("autoKill") then
                    setOn("autoKill", false)
                    stopMove()
                end
            end
        end

        -- Multi-stat rotation
        if ui:GetValue("rotation") and isOn("smartFarm") and not ui:GetValue("autoQuest") then
            local interval = ui:GetValue("rotInterval") or 300
            if state.rotationLast == 0 then state.rotationLast = now end -- start the first interval now
            if now - state.rotationLast >= interval then
                state.rotationLast = now
                local active = {}
                for _, k in ipairs(STAT_KEYS) do
                    if ui:GetValue("rot" .. k) then active[#active+1] = k end
                end
                if #active > 0 then
                    state.rotationIdx = (state.rotationIdx % #active) + 1
                    local nextKey = active[state.rotationIdx]
                    if nextKey ~= state.mainTrain then
                        state.mainTrain = nextKey
                        local name = STAT_NAMES[KEY_TO_IDX[nextKey]]
                        if statDropdown then statDropdown:SetValue(name) end
                        state.spotIndex = bestSpotForStat(nextKey)
                        local sp = SPOTS[nextKey] and SPOTS[nextKey][state.spotIndex]
                        if sp and spotDropdown then
                            spotDropdown:SetOptions(spotNames(nextKey))
                            spotDropdown:SetValue(sp[1])
                        end
                        ui:Notify({ Title = "Rotation", Content = "Switched to " .. name })
                    end
                end
            end
        end

        -- Training timer
        if state.timerEnd > 0 then
            local rem = state.timerEnd - now
            if rem <= 0 then
                if not state.timerNotified then
                    state.timerNotified = true
                    ui:Notify({ Title = "Timer Done!", Content = "Training timer finished" })
                    pcall(function()
                        ui:Dialog({
                            Title = "Timer Done",
                            Content = "Your training timer has finished!",
                            Buttons = {{ Title = "OK" }}
                        })
                    end)
                end
                L.timerLabel:SetText("Timer: DONE!")
            else
                L.timerLabel:SetText("Timer: " .. fmtTime(rem / 60) .. " left")
            end
        else
            L.timerLabel:SetText("Timer: inactive")
        end

        -- Equipment info labels (read from the game's own tier menus; needs each tool equipped once)
        local function tierText(kind, list)
            if not state.toolSeen[kind] then return "Equip once (Smart Farm does it) to read tiers" end
            local best = bestTier(kind)
            if best <= 0 then return "No " .. TIER_LABELS[kind]:lower() .. " tier usable yet" end
            local it = list[best]
            return "Best: tier " .. best .. (it and (" " .. it.name .. " (x" .. fmt(it.mult) .. ")") or "")
        end
        L.chainInfoLabel:SetText(tierText("chain", CHAINS))
        L.dbInfoLabel:SetText(tierText("db", DUMBBELLS))
        L.weightInfoLabel:SetText(tierText("weight", WEIGHTS))

        -- Stat snapshot diff
        if state.snapshot then
            local elapsed = (now - (state.snapshotTime or now)) / 60
            for _, st in ipairs(STATS) do
                local v = readStat(st.key) or 0
                local diff = v - (state.snapshot[st.key] or 0)
                local dpm = elapsed > 0 and (diff / elapsed) or 0
                snapLabels[st.key]:SetText(
                    st.key .. ": +" .. fmt(diff) .. " (" .. fmt(dpm) .. "/m, " .. fmtTime(elapsed) .. ")")
            end
        end

        -- Milestone notifications (once per quest threshold)
        if quest then
            for _, t in ipairs(qTasks) do
                if t.stat and not t.done then
                    local v = readStat(t.stat) or 0
                    local pct = t.target > 0 and (v / t.target * 100) or 0
                    if pct >= 90 and pct < 100 then
                        local tierTag = quest.live and "LIVE" or tostring(quest.tier)
                        -- include the target: every live quest shares the tag "LIVE"
                        local flag = "_milestone_" .. tierTag .. "_" .. t.stat .. "_" .. tostring(t.target)
                        if not state[flag] then
                            state[flag] = true
                            ui:Notify({ Title = "Almost There!",
                                Content = t.stat .. " at " .. string.format("%.0f%%", pct) .. " for " .. (quest.live and "current quest" or ("T" .. quest.tier)) })
                        end
                    end
                end
            end
        end
        end) -- pcall
        if not okTick then loopErr("Update loop", errTick) end
    end
end)

-- ============================================================
-- Settings Tab
-- ============================================================
local settingsTab = ui:AddTab({ Title = "Settings" })

local infoIsland = settingsTab:AddIsland({ Title = "Hub Info" })
infoIsland:AddLabel({ Title = "SPTS Hub V2 — Matcha Edition" })
infoIsland:AddLabel({ Title = "Live Quest Reading + 10 NPC Tiers" })
infoIsland:AddLabel({ Title = "Auto-claim + Sath interaction" })
infoIsland:AddDivider()
infoIsland:AddButton({ Title = "Reset All Counters", Callback = function()
    state.killCount = 0
    state.killStart = os.clock()
    state.snapshot = nil
    startTime = nil; startStats = {}
    for _, st in ipairs(STATS) do st.rateMin, st.rateHr = nil, nil end
    ui:Notify({ Title = "Reset", Content = "All counters reset" })
end })

-- ---- Session: rejoin / server hop / config ----
-- Best effort: depends on TeleportService / queue_on_teleport being usable in Matcha.
local SCRIPT_PATH = "SPTS_Hub_V2.lua" -- local fallback: readfile is relative to C:\\matcha\\workspace
local SCRIPT_URL = "https://raw.githubusercontent.com/Xeltic69/SPTS/refs/heads/main/SPTS"

local function queueReload()
    if typeof(queue_on_teleport) == "function" then
        -- the published loader has no local file: reload from the repo, fall back to the workspace copy
        pcall(queue_on_teleport, 'local ok, src = pcall(httpget, "' .. SCRIPT_URL .. '")'
            .. ' if ok and type(src) == "string" and #src > 1000 then loadstring(src)() else loadstring(readfile("' .. SCRIPT_PATH .. '"))() end')
    end
end

local function rejoin()
    queueReload()
    local ok, err = pcall(function()
        game:GetService("TeleportService"):Teleport(game.PlaceId, LocalPlayer)
    end)
    if not ok then warn("[SPTS Hub] rejoin failed: " .. tostring(err)) end
    return ok
end

local function serverHop()
    local ok, err = pcall(function()
        local url = "https://games.roblox.com/v1/games/" .. game.PlaceId
            .. "/servers/Public?sortOrder=Asc&limit=100"
        local data = HttpService:JSONDecode(httpget(url))
        local pick
        for _, sv in ipairs(data.data or {}) do
            if sv.id ~= game.JobId and sv.playing and sv.maxPlayers and sv.playing < sv.maxPlayers then
                pick = sv.id; break
            end
        end
        assert(pick, "no other server found")
        queueReload()
        game:GetService("TeleportService"):TeleportToPlaceInstance(game.PlaceId, pick, LocalPlayer)
    end)
    if not ok then
        ui:Notify({ Title = "Server Hop", Content = "Failed: " .. tostring(err) })
    end
end

local sessIsland = settingsTab:AddIsland({ Title = "Session" })
sessIsland:AddToggle({ Title = "Auto Rejoin on kick / disconnect", Flag = "autoRejoin", Default = false,
    Description = "Reloads the hub after rejoin if queue_on_teleport exists" })
sessIsland:AddToggle({ Title = "Pause clicks while I use mouse/keys", Flag = "userGuard", Default = true,
    Description = "Hub waits (max 4s) instead of grabbing the cursor or keys while you use them" })
sessIsland:AddSlider({ Title = "Max chain tier I own (0 = auto)", Flag = "maxChain", Min = 0, Max = 11, Step = 1, Default = 0,
    Description = "Set it to your highest unlocked chain if the script tries a chain you do not have" })
sessIsland:AddToggle({ Title = "Safe Body Toughness farm (3x req)", Flag = "safeBT", Default = false,
    Description = "BT areas (incl. chain areas) are only used once your BT is 3x their requirement" })
sessIsland:AddToggle({ Title = "Auto spend tokens", Flag = "autoSpend", Default = true,
    Description = "Upgrades stat multipliers with tokens: quest stats first, then the trained stat" })
sessIsland:AddToggle({ Title = "Stall watchdog", Flag = "watchdog", Default = true,
    Description = "No stat gain for 3/6/9 min: re-equips, resets, then alerts" })
sessIsland:AddToggle({ Title = "Send alerts to webhook", Flag = "webhookOn", Default = false,
    Description = "Posts stall alerts to the URL below (your own webhook, off by default)" })
sessIsland:AddTextbox({ Title = "Webhook URL", Placeholder = "https://...", Flag = "webhookUrl", Callback = function() end })
sessIsland:AddButton({ Title = "Write session stats now", Callback = function()
    Util.writeStats(false)
    ui:Notify({ Title = "Stats", Content = "Saved to workspace\\spts_session_stats.txt" })
end })
sessIsland:AddToggle({ Title = "Auto focus Roblox window", Flag = "autoFocus", Default = true,
    Description = "While farming, clicks an empty spot in the Roblox window when it lost focus" })
sessIsland:AddButton({ Title = "Server Hop (emptiest server)", Callback = serverHop })
local autoScaleCtl = sessIsland:AddToggle({ Title = "Auto mouse scale", Flag = "autoScale", Default = true,
    Description = "Reads the GUI size to get the display scaling (125% -> 1.25). Off = use the manual scale below" })
local clickScaleCtl = sessIsland:AddSlider({ Title = "Click scale (manual mode)", Flag = "clickScale",
    Min = 0.5, Max = 3, Step = 0.05, Default = 1, Description = "Only used when Auto mouse scale is off. 125% -> 1.25" })
sessIsland:AddButton({ Title = "Detect scale now", ButtonText = "Detect",
    Description = "Re-reads the scale from the GUI size (no cursor movement)",
    Callback = function()
        MouseCal.run(true)
        ui:Notify({ Title = "Mouse scale", Content = MouseCal.info:sub(1, 120), Duration = 8 })
    end })
sessIsland:AddButton({ Title = "Calibrate from cursor", ButtonText = "Start",
    Description = "Open a tier menu, press Start, then put the cursor on the CENTER of any tier button (tier 1, 2, 3...) within 6 s",
    Callback = function()
        -- every visible tier button of any menu is a candidate: you may put the cursor on tier 1, 2, 3...
        local cands = {}
        for _, kind in ipairs({ "chain", "db", "weight" }) do
            for _, b in ipairs(tierButtons(kind)) do
                if isShown(b) then cands[#cands + 1] = b end
            end
        end
        if #cands == 0 then
            ui:Notify({ Title = "Calibrate from cursor", Content = "Open a tier menu first (equip the chain)", Duration = 6 })
            return
        end
        local msg
        withOverlaysHidden(function() -- the hub window hides so the buttons are visible
            task.wait(6.5)
            local mx, my = MouseIO.read()
            if not mx then msg = "could not read the cursor"; return end
            local best, bestErr, report
            for _, b in ipairs(cands) do
                local okP, ax, ay = pcall(function()
                    local p, sz = b.AbsolutePosition, b.AbsoluteSize
                    return p.X + sz.X / 2, p.Y + sz.Y / 2
                end)
                if okP and ax and ay and ax > 50 and ay > 50 then
                    local sx, sy = mx / ax, my / ay
                    local avg = (sx + sy) / 2
                    local err = math.abs(sx - sy) / avg
                    report = report or string.format("cursor %d,%d vs first button %d,%d (x=%.3f y=%.3f)", mx, my, ax, ay, sx, sy)
                    if err <= 0.08 and avg >= 0.8 and avg <= 3.2 and (not bestErr or err < bestErr) then
                        best, bestErr = { sx = sx, sy = sy, avg = avg }, err
                    end
                end
            end
            if not best then
                msg = "no tier button is under the cursor: " .. tostring(report) .. ". Put the cursor on the CENTER of a tier button and retry"
                return
            end
            local snapped, good = MouseCal.snap(best.avg)
            local s = good and snapped or (math.floor(best.avg * 20 + 0.5) / 20)
            MouseCal.s, MouseCal.done = s, true
            MouseCal.info = string.format("from cursor: scale %.2f (x=%.3f y=%.3f)", s, best.sx, best.sy)
            pcall(function() autoScaleCtl:SetValue(false) end) -- keep it manual so it survives the next session
            pcall(function() clickScaleCtl:SetValue(s) end)
            msg = MouseCal.info
        end)
        dbg("calibrate from cursor: " .. tostring(msg))
        ui:Notify({ Title = "Calibrate from cursor", Content = tostring(msg):sub(1, 120), Duration = 9 })
    end })
sessIsland:AddToggle({ Title = "Mouse debug overlay", Flag = "mouseDebug", Default = false, Save = false,
    Callback = function(v) flagMirror.mouseDebug = v and true or false end, -- never saved: always starts hidden
    Description = "Red = where GetMouse says the cursor is, green = button, orange = click target. Take a photo of it" })
sessIsland:AddSlider({ Title = "GUI click Y offset", Flag = "clickOffsetY",
    Min = -60, Max = 80, Step = 1, Default = 0, Suffix = " px",
    Description = "Normally 0. + moves clicks down, - up (in GUI px, scaled like the rest)" })
sessIsland:AddButton({ Title = "Save Config Now", Callback = function()
    pcall(function() ui:SaveConfig() end)
    ui:Notify({ Title = "Config", Content = "Saved (needs writefile in Matcha)" })
end })

spawnSafe("loop@3085", function()
    while ui.Alive do
        task.wait(3)
        if ui:GetValue("autoRejoin") then
            local gone = false
            pcall(function()
                if LocalPlayer.Parent == nil then gone = true end
                local msg = game:GetService("GuiService"):GetErrorMessage()
                if msg and msg ~= "" then gone = true end
            end)
            if gone then rejoin(); task.wait(30) end
        end
    end
end)

-- ============================================================
-- Config (JDUI built-in + custom state)
-- ============================================================
ui:SetConfig("SPTS_Hub")
for _, f in ipairs({ "autoProg", "autoQuest", "rotation", "antiAfk", "autoPlay", "fleeLowHp", "fleePlayers", "fleePlayersKill", "fleeRange", "autoSkills", "mainTrain", "sideTrain", "clickOffsetY", "autoScale", "clickScale", "autoFocus", "userGuard", "safeBT", "autoSpend", "noclip" }) do
    dbg("flag " .. f .. " = " .. tostring(ui:GetValue(f)))
end
dbg("click offset: autoScale=" .. tostring(ui:GetValue("autoScale") ~= false) .. " scale=" .. tostring(ui:GetValue("clickScale")) .. " offsetY=" .. tostring(ui:GetValue("clickOffsetY")))

-- ============================================================
-- Unload: runs when the UI is closed ("Yes, unload") or a newer copy of the script starts
-- ============================================================
-- ============================================================
-- Alerts, session stats and the stall watchdog
-- ============================================================
-- Notify in the UI and (only if the user enabled it and entered an https URL) post to his own webhook
function Util.alert(msg)
    msg = tostring(msg)
    dbg("alert: " .. msg)
    pcall(function() ui:Notify({ Title = "Hub alert", Content = msg:sub(1, 150) }) end)
    if ui:GetValue("webhookOn") ~= true then return end
    local url = ui:GetValue("webhookUrl")
    if type(url) ~= "string" or not url:find("^https://") then return end
    task.spawn(function()
        pcall(function()
            httppost(url, HttpService:JSONEncode({ content = "[SPTS Hub] " .. msg }), "application/json")
        end)
    end)
end

-- Gains per stat since the hub started + measured spot rates -> workspace\spts_session_stats.txt
function Util.writeStats(final)
    if not startTime then return end
    local el = os.clock() - startTime
    local lines = { string.format("SPTS Hub session stats (%s), running %s", final and "final" or "autosave", fmtTime(el / 60)) }
    for _, st in ipairs(STATS) do
        local v = readStat(st.key)
        if v then
            local d = v - (startStats[st.key] or 0)
            lines[#lines + 1] = string.format("%-15s start %s | now %s | gain %s | per hour %s",
                st.name, fmt(startStats[st.key] or 0), fmt(v), fmt(d), el > 0 and fmt(d / el * 3600) or "--")
        end
    end
    lines[#lines + 1] = "-- measured spot rates (gain per minute while parked)"
    for key, rates in pairs(state.spotRates) do
        for label, r in pairs(rates) do lines[#lines + 1] = string.format("%s | %s | %s/m", key, label, fmt(r)) end
    end
    pcall(function() writefile("spts_session_stats.txt", table.concat(lines, "\n") .. "\n") end)
end

-- Where the farm loop wants the character right now (side spot while the dumbbell is held)
function Util.wantedSpot()
    local sp = SPOTS[state.mainTrain] and SPOTS[state.mainTrain][state.spotIndex]
    if dumbbellActive() or dumbbellExpected() then
        sp = sideReady() and SPOTS[state.sideTrain][1] or nil
    end
    return sp
end

-- ============================================================
-- Auto spend tokens: upgrade stat multipliers (Menu > Info > plus button > Confirm)
-- Order: stats of the open quest tasks (biggest gap first), then the trained stat.
-- Each stat is upgraded until the multiplier stops changing (= not enough tokens).
-- ============================================================
Util.tokenFails = {}
Util.spendLast = 0
Util.minPrice = 200

function Util.tokenCount()
    local pg = LocalPlayer:FindFirstChild("PlayerGui")
    local sg = pg and pg:FindFirstChild("ScreenGui")
    local g = sg and sg:FindFirstChild("CurrentGemImgBtn")
    local a = g and g:FindFirstChild("AmountTxtBtn")
    if not a then return nil end
    local ok, t = pcall(function() return a.Text end)
    return ok and parseNumber(t) or nil
end

function Util.spendOrder()
    local order, seen = {}, {}
    local _, tasks = getQuestProgress()
    local open = {}
    for _, t in ipairs(tasks or {}) do
        if t.stat and not t.done and t.target and t.target > 0 then
            open[#open + 1] = { stat = t.stat, gap = t.target / math.max(t.cur or 1, 1) }
        end
    end
    table.sort(open, function(a, b) return a.gap > b.gap end)
    for _, o in ipairs(open) do
        if not seen[o.stat] then seen[o.stat] = true; order[#order + 1] = o.stat end
    end
    if state.mainTrain and not seen[state.mainTrain] then order[#order + 1] = state.mainTrain end
    return order
end

function Util.spendTokens()
    local pg = LocalPlayer:FindFirstChild("PlayerGui")
    local sg = pg and pg:FindFirstChild("ScreenGui")
    local menu = sg and sg:FindFirstChild("MenuFrame")
    local info = menu and menu:FindFirstChild("InfoFrame")
    if not (sg and menu and info) then return 0 end
    local order = Util.spendOrder()
    local bought, actions = 0, 0
    Util.spending = true
    for _, stat in ipairs(order) do
        local before, tries = readMult(stat), 0
        while ui.Alive and actions < 60 and tries < 12 do
            actions = actions + 1
            local frame = info:FindFirstChild("UpgradeStatFrame")
            if frame and isShown(frame) then
                local sv = frame:FindFirstChild("Stat")
                local cancel = frame:FindFirstChild("CancelTxtBtn")
                local confirm = frame:FindFirstChild("ConfirmTxtBtn")
                local price = nil
                pcall(function() price = parseNumber(frame.GemImgBtn.AmountTxt.Text) end)
                if sv and sv.Value ~= "" and sv.Value ~= stat and cancel then
                    guiClick(cancel); task.wait(0.4)
                else
                    local tok = Util.tokenCount()
                    if price and tok and tok < price then
                        dbg("spend: " .. stat .. " costs " .. fmt(price) .. ", have " .. fmt(tok))
                        if cancel then guiClick(cancel) end
                        task.wait(0.4)
                        break
                    end
                    if not (confirm and guiClick(confirm)) then break end
                    task.wait(0.7)
                    tries = tries + 1
                    local after = readMult(stat)
                    if after ~= before then
                        bought = bought + 1
                        if price and price < Util.minPrice then Util.minPrice = price end
                        dbg("spend: " .. stat .. " " .. before .. " -> " .. after .. " for " .. tostring(price and fmt(price)))
                        before = after
                    else
                        local f2 = info:FindFirstChild("UpgradeStatFrame")
                        if f2 and isShown(f2) and cancel then guiClick(cancel); task.wait(0.4) end
                        break -- no change: not enough tokens for this stat
                    end
                end
            elseif isShown(info) then
                local plus = info:FindFirstChild(stat .. "UpgradeImgBtn")
                if not (plus and guiClick(plus)) then break end
                task.wait(0.6)
            elseif isShown(menu) then
                local b = menu:FindFirstChild("InfoBtn")
                if not (b and guiClick(b)) then break end
                task.wait(0.6)
            else
                local b = sg:FindFirstChild("MenuBtn")
                if not (b and guiClick(b)) then break end
                task.wait(0.7)
            end
        end
    end
    -- close the menu again so the tool clicks keep working
    for _ = 1, 3 do
        if not isShown(menu) then break end
        local frame = info:FindFirstChild("UpgradeStatFrame")
        if frame and isShown(frame) and frame:FindFirstChild("CancelTxtBtn") then guiClick(frame.CancelTxtBtn); task.wait(0.4) end
        local b = menu:FindFirstChild("CloseBtn") or sg:FindFirstChild("MenuBtn")
        if b then guiClick(b) end
        task.wait(0.6)
    end
    Util.spending = false
    return bought
end

spawnSafe("loop@3268", function()
    local lastTok = nil
    while ui.Alive do
        task.wait(10)
        pcall(function()
            if ui:GetValue("autoSpend") == false then return end
            if not (isOn("smartFarm") and alive() and os.clock() >= state.pauseUntil) then return end
            if typeof(isrbxactive) == "function" and not isrbxactive() then return end
            if MouseIO.userBusy() then return end
            local now = os.clock()
            local tok = Util.tokenCount()
            local go
            if tok then
                go = tok >= Util.minPrice and (tok ~= lastTok or now - Util.spendLast > 600)
            else
                go = now - Util.spendLast > 300 -- token counter not readable: try every 5 min
            end
            if not go then return end
            Util.spendLast = now
            lastTok = tok
            local n = Util.spendTokens()
            Util.spending = false
            if n > 0 then ui:Notify({ Title = "Tokens", Content = "Bought " .. n .. " upgrade(s)" }) end
            lastTok = Util.tokenCount() or lastTok
        end)
        Util.spending = false
    end
end)

-- Stall watchdog: the trained stat has not grown for minutes although Smart Farm is on
spawnSafe("loop@3298", function()
    local last = { key = nil, v = nil, t = os.clock() }
    local step, lastSave = 0, os.clock()
    while ui.Alive do
        task.wait(5)
        pcall(function()
            local now = os.clock()
            if now - lastSave > 300 then lastSave = now; Util.writeStats(false) end
            local farming = isOn("smartFarm") and not isOn("autoKill") and alive() and now >= state.pauseUntil
            local key = state.mainTrain
            local v = readStat(key)
            if not farming or not v or last.key ~= key then
                last = { key = key, v = v, t = now }; step = 0; return
            end
            if v > (last.v or 0) then last.v, last.t = v, now; step = 0; return end
            if ui:GetValue("watchdog") == false then return end
            if now - last.t < 180 * (step + 1) then return end
            step = step + 1
            local why = (typeof(isrbxactive) == "function" and not isrbxactive()) and " (Roblox not in focus)" or ""
            if step == 1 then
                dbg("watchdog 1: no " .. key .. " gain for 3 min" .. why .. " -> reset tiers, re-equip")
                state.tierSel, state.tierRef, state.tierTries, state.equipTries, state.equipMiss = {}, {}, {}, 0, 0
                local held = equippedToolName()
                if held and typeof(isrbxactive) == "function" and isrbxactive() then
                    for _, t in pairs(EQUIP_TOOLS) do
                        if t.name == held then pcall(_keypress, t.vk); task.wait(0.1); pcall(_keyrelease, t.vk) end
                    end
                end
                ui:Notify({ Title = "Watchdog", Content = key .. " did not grow for 3 min" .. why .. ": re-equipping" })
            elseif step == 2 then
                dbg("watchdog 2: no gain for 6 min" .. why .. " -> reset tool state, re-pick area, re-send spot")
                state.toolSeen, state.tierSel, state.tierRef = {}, {}, {}
                pcall(function() if autoSelectArea then autoSelectArea(true) end end)
                local sp = Util.wantedSpot()
                if sp then moveTo(sp[2]) end
                ui:Notify({ Title = "Watchdog", Content = key .. " still not growing (6 min): resetting tools + spot" })
            else
                Util.alert(key .. " has not grown for " .. math.floor((now - last.t) / 60) .. " min" .. why)
                if ui:GetValue("autoRejoin") == true then rejoin() end
            end
        end)
    end
end)

-- Status banner at the top of the screen: focus + last click result
local banner = { main = Drawing.new("Text"), sub = Drawing.new("Text"), info = Drawing.new("Text") }
for _, t in pairs(banner) do
    t.Center = true; t.Outline = true; t.Visible = false
end
banner.main.Size = 22
banner.sub.Size = 15
banner.info.Size = 14
banner.info.Color = Color3.fromRGB(200, 200, 255)
spawnSafe("loop@3351", function()
    while ui.Alive do
        task.wait(0.25)
        -- side training only exists for Fist Strength (dumbbell): hide its dropdown for other stats
        pcall(function() if state.sideDropdown then state.sideDropdown:SetVisible(state.mainTrain == "FS") end end)
        pcall(function()
            local farming = isOn("smartFarm") or isOn("autoKill")
            if not farming then banner.main.Visible = false; banner.sub.Visible = false; banner.info.Visible = false; return end
            local vs = workspace.CurrentCamera.ViewportSize
            local focused = typeof(isrbxactive) ~= "function" or isrbxactive()
            banner.main.Position = Vector2.new(vs.X / 2, 10)
            banner.sub.Position = Vector2.new(vs.X / 2, 38)
            banner.info.Position = Vector2.new(vs.X / 2, 58)
            do -- stat, gain rate and time to the next area
                local key = state.mainTrain
                local cur = readStat(key)
                local rate = rateBetween(os.clock() - 120, os.clock())
                local txt = key .. " " .. fmt(cur or 0)
                if rate and rate > 0 then
                    txt = txt .. " | +" .. fmt(rate * 3600) .. "/h"
                    local nx = SPOTS[key] and SPOTS[key][state.spotIndex + 1]
                    if nx and cur then
                        local need = spotReq(key, state.spotIndex + 1) - cur
                        if need > 0 then txt = txt .. " | next area in " .. fmtTime(need / rate / 60) end
                    end
                else
                    txt = txt .. " | measuring rate..."
                end
                banner.info.Text = txt
            end
            if focused then
                banner.main.Text = "Roblox in focus - clicks work"
                banner.main.Color = Color3.fromRGB(80, 255, 120)
            else
                banner.main.Text = "WINDOW NOT IN FOCUS - clicks do not work"
                banner.main.Color = Color3.fromRGB(255, 70, 70)
            end
            local age = os.clock() - ClickInfo.t
            banner.sub.Text = ClickInfo.t == 0 and "no click yet"
                or string.format("last click: %s (%ds ago)", ClickInfo.msg, math.floor(age))
            banner.sub.Color = (ClickInfo.ok == false) and Color3.fromRGB(255, 170, 60) or Color3.fromRGB(220, 220, 220)
            banner.main.Visible = true
            banner.sub.Visible = true
            banner.info.Visible = true
        end)
    end
end)

-- Auto focus: when Roblox lost focus while farming, click an empty spot at the top of the Roblox window.
-- (Cursor is steered into the window by Mouse feedback, so this works on any monitor.)
pcall(function() if setrobloxinput then setrobloxinput(true); dbg("setrobloxinput(true) called, rbxActive=" .. tostring(isrbxactive and isrbxactive())) end end)
spawnSafe("loop@3402", function()
    local lostAt, lastTry = nil, 0
    while ui.Alive do
        task.wait(0.5)
        pcall(function()
            local farming = isOn("smartFarm") or isOn("autoKill")
            local focused = typeof(isrbxactive) ~= "function" or isrbxactive()
            if focused or not farming then lostAt = nil; return end
            lostAt = lostAt or os.clock()
            if ui:GetValue("autoFocus") == false then return end
            if os.clock() - lostAt < 2 or os.clock() - lastTry < 6 then return end
            if not MouseIO.waitIdle(2) then return end
            lastTry = os.clock()
            local vs = workspace.CurrentCamera.ViewportSize
            local arrived = MouseIO.move(math.floor(vs.X / 2), 40)
            task.wait(0.1)
            pcall(mouse2press); task.wait(0.08); pcall(mouse2release) -- right click: focuses the window but triggers nothing in game
            task.wait(0.4)
            dbg("autoFocus click, arrived=" .. tostring(arrived) .. " rbxActive now=" .. tostring(isrbxactive and isrbxactive()))
        end)
    end
end)

-- Mouse debug overlay (Settings > Session > "Mouse debug overlay"): draws, in the same space as the status banner,
-- where the script THINKS things are, so one photo of the screen shows which coordinate space is off:
--   RED    cross = where GetMouse() says the cursor is   -> should sit exactly under the real cursor
--   ORANGE crosses T1, T2, ... = the click target for each tier button (mouse space, scaled): T2 must sit on the 2nd button
local dbgDraw = { lines = {}, texts = {} }
local function dbgCross(i, x, y, color, label, labelDy)
    local l1, l2, t = dbgDraw.lines[i * 2 - 1], dbgDraw.lines[i * 2], dbgDraw.texts[i]
    if not l1 then
        l1, l2, t = Drawing.new("Line"), Drawing.new("Line"), Drawing.new("Text")
        l1.Thickness = 2; l2.Thickness = 2
        t.Size = 13; t.Outline = true; t.Center = true
        dbgDraw.lines[i * 2 - 1], dbgDraw.lines[i * 2], dbgDraw.texts[i] = l1, l2, t
    end
    if not x then l1.Visible = false; l2.Visible = false; t.Visible = false; return end
    l1.Color = color; l2.Color = color; t.Color = color
    l1.From = Vector2.new(x - 16, y); l1.To = Vector2.new(x + 16, y)
    l2.From = Vector2.new(x, y - 16); l2.To = Vector2.new(x, y + 16)
    t.Position = Vector2.new(x, y + (labelDy or 18)); t.Text = label
    l1.Visible = true; l2.Visible = true; t.Visible = true
end
local function dbgOverlayHide()
    for i = 1, 12 do dbgCross(i, nil) end
    if dbgDraw.info then dbgDraw.info.Visible = false end
end
spawnSafe("loop@3451", function()
    while ui.Alive do
        task.wait(0.05)
        if not isOn("mouseDebug") then
            if dbgDraw.shown then dbgDraw.shown = false; pcall(dbgOverlayHide) end
        else
            dbgDraw.shown = true
            pcall(function()
                local mx, my = MouseIO.read()
                dbgCross(1, mx, my, Color3.fromRGB(255, 50, 50), string.format("GetMouse %d,%d", mx or 0, my or 0), -34)
                -- one numbered ORANGE cross per tier button of the open menu: this is exactly where the script would
                -- click tier 1, 2, 3 ... (before, only the first button was drawn, so it always looked like "Chains I")
                local list
                for _, kind in ipairs({ "chain", "db", "weight" }) do
                    local l = tierButtons(kind)
                    for _, b in ipairs(l) do
                        if isShown(b) then list = l; break end
                    end
                    if list then break end
                end
                for i = 2, 12 do
                    local b = list and list[i - 1]
                    if b then
                        local tx, ty = guiCenter(b)
                        if tx then dbgCross(i, tx, ty, Color3.fromRGB(255, 150, 40), "T" .. (i - 1), 18) else dbgCross(i, nil) end
                    else
                        dbgCross(i, nil)
                    end
                end
                if not dbgDraw.info then
                    dbgDraw.info = Drawing.new("Text")
                    dbgDraw.info.Size = 14; dbgDraw.info.Outline = true; dbgDraw.info.Color = Color3.fromRGB(255, 255, 255)
                end
                local vs = workspace.CurrentCamera.ViewportSize
                dbgDraw.info.Position = Vector2.new(12, vs.Y - 70)
                dbgDraw.info.Text = string.format("viewport %dx%d | mouse scale %.2f (%s) | offsetY %s | gain %.2f,%.2f\n%s",
                    vs.X, vs.Y, MouseCal.scale(), ui:GetValue("autoScale") == false and "manual" or "auto",
                    tostring(ui:GetValue("clickOffsetY")), MouseIO.gainX, MouseIO.gainY,
                    MouseCal.info:sub(1, 150))
                dbgDraw.info.Visible = true
            end)
        end
    end
    pcall(dbgOverlayHide)
    for _, d in pairs(dbgDraw.lines) do pcall(function() d:Remove() end) end
    for _, d in pairs(dbgDraw.texts) do pcall(function() d:Remove() end) end
    if dbgDraw.info then pcall(function() dbgDraw.info:Remove() end) end
end)

task.spawn(function() -- one line a minute: if the script dies, the last line shows when and the memory it used
    local t0 = os.clock()
    while ui.Alive do
        task.wait(60)
        dbg(string.format("alive %d min | lua mem %.1f MB | connections %d | farm=%s", math.floor((os.clock() - t0) / 60),
            collectgarbage("count") / 1024, #conns, tostring(isOn("smartFarm"))))
        if collectgarbage("count") > 300 * 1024 then collectgarbage() end
    end
end)

spawnSafe("loop@3509", function()
    while ui.Alive do task.wait(0.3) end
    dbg("unloading")
    pcall(Util.writeStats, true)
    for _, t in pairs(banner) do pcall(function() t:Remove() end) end
    for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
    pcall(stopMove)
    state.lockedPos = nil
    noclipUserOn = false
    pcall(refreshNoclip)
    for _, list in pairs(espDrawings) do
        for _, d in ipairs(list) do pcall(function() d.lbl:Remove() end); pcall(function() d.dot:Remove() end) end
    end
    for _, d in pairs(playerEspDrawings) do pcall(function() d.lbl:Remove() end); pcall(function() d.dot:Remove() end) end
    if _G.SPTS_HUB_STOP then _G.SPTS_HUB_STOP = nil end
    dbg("unloaded")
end)

-- ============================================================
-- Init
-- ============================================================
ui:Notify({ Title = "SPTS Hub V2", Content = "Loaded! Live quests + 10 NPC tiers." })
