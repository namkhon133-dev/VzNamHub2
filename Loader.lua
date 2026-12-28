-- ============================================================
-- Outer Loader + QoS/Stealth -> nạp code gốc chạy sau
-- ============================================================
if _G.NetLoaderActive then return end
_G.NetLoaderActive = true

local CFG = {
    -- ĐIỀN LINK RAW FILE CODE GỐC VÀO ĐÂY
    OriginalURLs = {
        "https://raw.githubusercontent.com/USER/REPO/refs/heads/main/VzNamHub_1File.lua",
        "https://cdn.jsdelivr.net/gh/USER/REPO@main/VzNamHub_1File.lua",
    },
    RetryPerURL = 2,
    RetryDelay  = 2,
    MinSize     = 100,
    CacheFile   = "orig_cache.lua",
    CacheEnable = true,

    -- Lớp ngoài
    Enabled        = true,
    Verbose        = false,
    BlockKick      = true,
    LimitFire      = true,
    FirePerSecond  = 25,
    Burst          = 40,
    LimitInvoke    = false,
    WaitJitter     = 0.15,
    IdleGuard      = false, -- code gốc đã có Anti-AFK
    SessionGuard   = true,
    SessionMinutes = 90,
    BreakMinutes   = 5,

    -- Nhận diện UI code gốc để dọn hook khi user xoá hẳn menu
    UIKey           = "vznam",
    UIStatusKey     = "_CoreUI", -- code gốc nên gán _G._CoreUI = gui chính
    UITimeout       = 8,
    MonitorInterval = 1,
}

local function log(lv, ...)
    if not CFG.Verbose and lv > 1 then return end
    print("[Outer]", ...)
end

local Players     = game:GetService("Players")
local StarterGui  = game:GetService("StarterGui")
local LocalPlayer = Players.LocalPlayer

local function notify(t, x, d)
    pcall(function()
        StarterGui:SetCore("SendNotification", { Title = t, Text = x, Duration = d or 8 })
    end)
end

-- ================= HTTP =================
local function httpGet(url)
    if type(game.HttpGet) == "function" then
        local ok, r = pcall(function() return game:HttpGet(url) end)
        if ok and type(r) == "string" and #r > 0 then return r end
    end
    if type(game.HttpGetAsync) == "function" then
        local ok, r = pcall(function() return game:HttpGetAsync(url) end)
        if ok and type(r) == "string" and #r > 0 then return r end
    end
    if type(request) == "function" then
        local ok, r = pcall(function()
            local t = request({ Url = url, Method = "GET" })
            return t and t.Body
        end)
        if ok and type(r) == "string" and #r > 0 then return r end
    end
    if type(http_request) == "function" then
        local ok, r = pcall(function()
            local t = http_request({ Url = url, Method = "GET" })
            return t and t.Body
        end)
        if ok and type(r) == "string" and #r > 0 then return r end
    end
    return nil
end

local function saveCache(code)
    if not CFG.CacheEnable or type(writefile) ~= "function" then return end
    pcall(writefile, CFG.CacheFile, code)
end

local function loadCache()
    if not CFG.CacheEnable or type(readfile) ~= "function" then return nil end
    local ok, code = pcall(readfile, CFG.CacheFile)
    if ok and type(code) == "string" and #code > CFG.MinSize then return code end
    return nil
end

-- ================= QoS / Stealth =================
local QoS = {}
QoS.__index = QoS

local nc  = newcclosure or function(f) return f end
local grm = getrawmetatable or getmetatable
local ro  = setreadonly or function() end
local gnm = getnamecallmethod or function() return nil end

local function newQoS()
    local self = setmetatable({}, QoS)
    self.cfg = {
        Enabled        = CFG.Enabled,
        Verbose        = CFG.Verbose,
        BlockKick      = CFG.BlockKick,
        LimitFire      = CFG.LimitFire,
        FirePerSecond  = CFG.FirePerSecond,
        Burst          = CFG.Burst,
        LimitInvoke    = CFG.LimitInvoke,
        WaitJitter     = CFG.WaitJitter,
        IdleGuard      = CFG.IdleGuard,
        SessionGuard   = CFG.SessionGuard,
        SessionMinutes = CFG.SessionMinutes,
        BreakMinutes   = CFG.BreakMinutes,
        BreakCallback  = function()
            if type(_G.CorePauseFarm) == "function" then pcall(_G.CorePauseFarm) end
        end,
        ResumeCallback = function()
            if type(_G.CoreResumeFarm) == "function" then pcall(_G.CoreResumeFarm) end
        end,
    }
    self.stats   = { blocked = 0, limited = 0, fired = 0, start = tick() }
    self.buckets = {}
    self.hooks   = {}
    self.dead    = false
    self.ready   = false

    self.VU = game:GetService("VirtualUser")

    if self.cfg.Enabled then self:Enable() end
    return self
end

function QoS:allow(remote)
    if not self.cfg.LimitFire then return true end
    local key = tostring(remote)
    local now = tick()
    local b = self.buckets[key]
    if not b then
        b = { tokens = self.cfg.Burst, last = now }
        self.buckets[key] = b
    end
    local dt = now - b.last
    b.last = now
    b.tokens = math.min(self.cfg.Burst, b.tokens + dt * self.cfg.FirePerSecond)
    if b.tokens >= 1 then
        b.tokens = b.tokens - 1
        return true
    end
    return false
end

function QoS:hookNamecall()
    if self.hooks.nc then return end
    local mt = grm(game)
    if not mt or not mt.__namecall then return end
    local old = mt.__namecall
    local ref = self
    ro(mt, false)
    mt.__namecall = nc(function(obj, ...)
        if ref.cfg.Enabled then
            local m = gnm()
            if m == "Kick" and ref.cfg.BlockKick then
                ref.stats.blocked = ref.stats.blocked + 1
                log(2, "blocked kick")
                return nil
            end
            if m == "FireServer" then
                ref.stats.fired = ref.stats.fired + 1
                if not ref:allow(obj) then
                    ref.stats.limited = ref.stats.limited + 1
                    return nil
                end
            end
            if m == "InvokeServer" and ref.cfg.LimitInvoke then
                if not ref:allow(obj) then
                    ref.stats.limited = ref.stats.limited + 1
                    return nil
                end
            end
        end
        return old(obj, ...)
    end)
    ro(mt, true)
    self.hooks.nc = { mt = mt, old = old }
end

function QoS:hookWait()
    if self.hooks.wait then return end
    local old = task.wait
    local ref = self
    task.wait = function(t)
        if ref.cfg.Enabled then
            local j = ref.cfg.WaitJitter
            if type(t) == "number" and t > 0 and j > 0 then
                t = t * (1 - j + math.random() * (2 * j))
            end
        end
        return old(t)
    end
    self.hooks.wait = { old = old }
end

function QoS:hookIdle()
    if self.hooks.idle then return end
    self.hooks.idle = LocalPlayer.Idled:Connect(function()
        if not self.cfg.Enabled or not self.cfg.IdleGuard then return end
        pcall(function()
            self.VU:CaptureController()
            local r = Random.new()
            self.VU:ClickButton2(Vector2.new(r:NextInteger(-40, 40), r:NextInteger(-40, 40)))
            task.wait(r:NextNumber(0.08, 0.35))
            self.VU:ClickButton2(Vector2.new())
        end)
    end)
end

function QoS:sessionLoop()
    if self.hooks.session then return end
    local ref = self
    self.hooks.session = task.spawn(function()
        while not ref.dead do
            task.wait(10)
            if ref.cfg.Enabled and ref.cfg.SessionGuard then
                local lim = ref.cfg.SessionMinutes * 60
                if lim > 0 and (tick() - ref.stats.start) >= lim then
                    notify("Thông báo", "Tạm nghỉ " .. ref.cfg.BreakMinutes .. " phút", 8)
                    if type(ref.cfg.BreakCallback) == "function" then pcall(ref.cfg.BreakCallback) end
                    task.wait(ref.cfg.BreakMinutes * 60)
                    ref.stats.start = tick()
                    if type(ref.cfg.ResumeCallback) == "function" then pcall(ref.cfg.ResumeCallback) end
                end
            end
        end
    end)
end

function QoS:Enable()
    if self.dead then return end
    self.cfg.Enabled = true
    if not self.ready then
        pcall(function() self:hookNamecall() end)
        pcall(function() self:hookWait() end)
        pcall(function() self:hookIdle() end)
        pcall(function() self:sessionLoop() end)
        self.ready = true
    end
end

function QoS:Disable() self.cfg.Enabled = false end
function QoS:Toggle()
    if self.cfg.Enabled then self:Disable() return false end
    self:Enable() return true
end
function QoS:IsEnabled() return self.cfg.Enabled end
function QoS:GetStats() return self.stats end

function QoS:Sleep(base)
    base = base or 0
    local j = self.cfg.WaitJitter
    if self.cfg.Enabled and j > 0 then
        base = base * (1 - j + math.random() * (2 * j))
    end
    return task.wait(base)
end

function QoS:Rand(a, b)
    if not b then return math.random() * a end
    return a + math.random() * (b - a)
end

function QoS:SafeFire(remote, ...)
    if self.cfg.Enabled and not self:allow(remote) then
        self.stats.limited = self.stats.limited + 1
        return false
    end
    return pcall(function() remote:FireServer(...) end)
end

function QoS:BindToggle(obj, onChange)
    if not obj then return end
    local function apply(state)
        if state then self:Enable() else self:Disable() end
        if type(onChange) == "function" then pcall(onChange, state) end
    end
    if pcall(function() obj:OnChanged(function(s) apply(s) end) end) then
        pcall(function() apply(obj.Value) end)
        return
    end
    if pcall(function()
        obj.Changed:Connect(function(p) if p == "Value" then apply(obj.Value) end end)
    end) then
        pcall(function() apply(obj.Value) end)
        return
    end
    pcall(function()
        if obj:IsA("GuiButton") then
            obj.MouseButton1Click:Connect(function()
                local cur = not (obj:GetAttribute("Enabled") or false)
                obj:SetAttribute("Enabled", cur)
                apply(cur)
            end)
        end
    end)
end

function QoS:Destroy()
    if self.dead then return end
    self.dead = true
    self.cfg.Enabled = false
    if self.hooks.nc then
        local h = self.hooks.nc
        pcall(function()
            ro(h.mt, false)
            h.mt.__namecall = h.old
            ro(h.mt, true)
        end)
        self.hooks.nc = nil
    end
    if self.hooks.wait then
        pcall(function() task.wait = self.hooks.wait.old end)
        self.hooks.wait = nil
    end
    if self.hooks.idle then
        pcall(function() self.hooks.idle:Disconnect() end)
        self.hooks.idle = nil
    end
    self.hooks.session = nil
end

-- ================= Nạp code gốc =================
local function fetchOriginal()
    for _, url in ipairs(CFG.OriginalURLs) do
        local delay = CFG.RetryDelay
        for attempt = 1, CFG.RetryPerURL do
            log(2, "fetch", url, attempt)
            local code = httpGet(url)
            if code and #code >= CFG.MinSize then
                return code, url
            end
            task.wait(delay)
            delay = delay * 2
        end
    end
    return nil, nil
end

local NetBridge = newQoS()
_G.NetBridge = NetBridge

local function loadOriginalOnce()
    local code, src = fetchOriginal()
    if not code then
        log(1, "mạng lỗi, dùng cache")
        code = loadCache()
        if code then src = "cache" end
    end
    if not code then
        notify("Lỗi tải", "Không tải được code gốc", 8)
        return false
    end
    if src ~= "cache" then saveCache(code) end

    local fn, err = (loadstring or load)(code, "original")
    if not fn then
        warn("[Outer] compile error:", err)
        return false
    end
    local ok, rerr = pcall(fn)
    if not ok then
        warn("[Outer] runtime error:", rerr)
        return false
    end
    log(2, "đã chạy code gốc từ", src)
    return true
end

local function hasUI()
    local ref = _G[CFG.UIStatusKey] or _G.VzNamUI
    if ref and typeof(ref) == "Instance" and ref.Parent then return true end
    local pg = LocalPlayer:FindFirstChild("PlayerGui")
    if not pg then return false end
    for _, g in ipairs(pg:GetChildren()) do
        if g:IsA("ScreenGui")
           and (g:GetAttribute("CoreUI") or g.Name:lower():find(CFG.UIKey, 1, true)) then
            return true
        end
    end
    return false
end

local function waitUI(timeout)
    local t0 = tick()
    while tick() - t0 < timeout do
        if hasUI() then return true end
        task.wait(0.2)
    end
    return false
end

_G.CoreUnload = function()
    pcall(function() NetBridge:Destroy() end)
    _G.NetBridge = nil
    _G.NetLoaderActive = nil
end

-- ================= Chạy =================
task.spawn(function()
    task.wait(1)

    -- 1) Lớp ngoài đã bật trong newQoS() trước khi code gốc chạy
    local ok = loadOriginalOnce()
    if not ok then
        for _ = 1, 2 do
            task.wait(5)
            if loadOriginalOnce() then ok = true break end
        end
        if not ok then return end
    end

    -- 2) Chờ UI xuất hiện
    if not waitUI(CFG.UITimeout) then
        log(2, "không thấy UI, vẫn giữ hook chạy")
    end

    -- 3) Theo dõi: nếu user xoá hẳn UI thì dọn hook
    --    KHÔNG reload code gốc khi nhân vật chết
    local miss = 0
    while task.wait(CFG.MonitorInterval) do
        if hasUI() then
            miss = 0
        else
            miss = miss + 1
            if miss >= 3 then
                log(2, "UI đã bị xoá, dọn hook")
                _G.CoreUnload()
                break
            end
        end
    end
end)
