--!nocheck
--[[
	HELMETCAM silent aim + no-spread / no-recoil / (опц.) wallbang + auto-reload
	place 124079485347539 | universe 10775238060 | RocoreRuntime 1.5.0

	Сайлент висит на `Control.muzzleCFrame` (WeaponControlServiceClient): пуля
	рождается на клиенте из CFrame дула, поэтому подмена этого CFrame уводит
	выстрел в цель, не двигая камеру и вьюмодель.

	Обвязка на `Control.fire`: без неё `muzzleCFrame` может зваться несколько
	раз за выстрел, и цель рероллится. С обвязкой цель фиксируется на выстрел.

	Тюнинг на лету:
		getgenv().HelmetSilent            -- конфиг (создаётся при запуске)
		getgenv().HelmetSilentState        -- счётчики/цель
		getgenv().HelmetSilentModule.unload() -- снять хуки
	F2 -- вкл/выкл сайлент. F3 -- выгрузка.
]]

if not game:IsLoaded() then
	game.Loaded:Wait()
end

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local lp = Players.LocalPlayer
local G = getgenv()

local PREV = G.HelmetSilentModule
if type(PREV) == "table" and type(PREV.unload) == "function" then
	pcall(PREV.unload)
end

local function req(path)
	local ok, mod = pcall(require, path)
	if not ok then
		warn("[helmet] require " .. path.Name .. " -> " .. tostring(mod))
		return nil
	end
	return mod
end

-- RocoreRuntime может дорендериться по репликации: ждём до 20 с, потом сдаёмся
local function systemsTree()
	local ok, tree = pcall(function()
		return RS.RocoreRuntime.Systems
	end)
	return ok and tree or nil
end

local systems = systemsTree()
local waited = 0
while not systems and waited < 20 do
	task.wait(0.5)
	waited += 0.5
	systems = systemsTree()
end
if not systems then
	warn("[helmet] RocoreRuntime.Systems не дождались (20 с) — стоп")
	return
end
if waited > 0 then
	print(string.format("[helmet] RocoreRuntime появился через %.1f с", waited))
end

local W = systems:FindFirstChild("WeaponSystem")
local Control = W and req(W:FindFirstChild("WeaponControlServiceClient"))
local View = W and req(W:FindFirstChild("ViewmodelServiceClient"))
local Ballistics = W and req(W:FindFirstChild("Ballistics"))
local WeaponConfig = W and req(W:FindFirstChild("WeaponConfig"))
if not (Control and Ballistics and WeaponConfig) then
	warn("[helmet] модули WeaponSystem не поднялись — стоп")
	return
end

-- ---------------------------------------------------------------------------
-- конфиг
-- ---------------------------------------------------------------------------

local C = G.HelmetSilent
if type(C) ~= "table" then
	C = {}
	G.HelmetSilent = C
end
local DEFAULTS = {
	Enabled = true,
	Silent = true,
	Fov = 300,          -- px от центра вьюпорта
	HeadOnly = true,     -- true = цель только голова, тело не рассматривается вообще
	HeadChance = 100,   -- % хедшотов, 0 = только корпус
	MaxDist = 1000,
	HitParts = { "Head" },
	TeamCheck = true,
	VisibleOnly = true,
	Prediction = true,
	MaxTravel = 1,
	NoSpread = true,
	NoRecoil = true,
	Wallbang = false,
	AutoReload = true,
	BindFire = true,
	Indicator = true,
	ToggleKey = Enum.KeyCode.F2,
	UnloadKey = Enum.KeyCode.F3,
}
for k, v in pairs(DEFAULTS) do
	if C[k] == nil then
		C[k] = v
	end
end
-- конфиг переживает перезагрузку скрипта: старый список частей тела (без HeadOnly) не тащим дальше
if C.HeadOnly ~= false then
	C.HeadOnly = true
	C.HeadChance = 100
	C.HitParts = { "Head" }
end

local State = {
	target = nil, part = nil, aim = nil,
	fires = 0, redirected = 0, spread = 0, recoil = 0, walls = 0, hits = 0,
}

local M = {
	alive = true,
	restores = {},
	connections = {},
	drawings = {},
	firing = false,
	shotResolved = false,
	shotTarget = nil,
	fires = 0,
	redirected = 0,
	spread = 0,
	recoil = 0,
	walls = 0,
	hits = 0,
}
M.state = State
G.HelmetSilentModule = M
G.HelmetSilentState = State

local rng = Random.new()

-- ---------------------------------------------------------------------------
-- утилиты
-- ---------------------------------------------------------------------------

local function patch(object, key: string, replacement: (...any) -> ...any): ((...any) -> ...any)?
	local original: any = object[key]
	if type(original) ~= "function" then
		warn("[helmet] " .. key .. " недоступен — хук пропущен")
		return nil
	end
	if clonefunction then
		original = clonefunction(original)
	end
	object[key] = replacement
	table.insert(M.restores, function()
		if object[key] == replacement then
			object[key] = original
		end
	end)
	return original
end

local function connect(signal, cb)
	if signal == nil then
		return nil
	end
	local c = signal:Connect(cb)
	table.insert(M.connections, c)
	return c
end

local function draw(kind, props)
	local ok, obj = pcall(function()
		return Drawing.new(kind)
	end)
	if not ok or obj == nil then
		return nil
	end
	for k, v in pairs(props) do
		obj[k] = v
	end
	table.insert(M.drawings, obj)
	return obj
end

local function enemy(p)
	if p == lp then
		return false
	end
	if C.TeamCheck == false then
		return true
	end
	if p.Neutral then
		return true
	end
	if lp.Team and p.Team then
		return lp.Team ~= p.Team
	end
	return lp.TeamColor ~= p.TeamColor
end

local function body(p)
	local ch = p.Character
	if not ch or not ch.Parent then
		return nil, nil
	end
	local hum = ch:FindFirstChildOfClass("Humanoid")
	local root = ch:FindFirstChild("HumanoidRootPart")
	if not hum or hum.Health <= 0 or not root then
		return nil, nil
	end
	if ch:FindFirstChildOfClass("ForceField") then
		return nil, nil
	end
	return ch, root
end

local debris = {}
for _, name in ipairs({ "BloodFX", "Corpses", "GlassSolids", "GrassBlades" }) do
	local f = workspace:FindFirstChild(name)
	if f then
		table.insert(debris, f)
	end
end

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.IgnoreWater = true

local function lineOfSight(origin, part)
	local ex = {}
	if lp.Character then
		table.insert(ex, lp.Character)
	end
	for _, f in ipairs(debris) do
		table.insert(ex, f)
	end
	rayParams.FilterDescendantsInstances = ex
	local hit = workspace:Raycast(origin, part.Position - origin, rayParams)
	return not hit or hit.Instance:IsDescendantOf(part.Parent)
end

local function choosePart(parts)
	local head, rest = nil, {}
	for _, part in ipairs(parts) do
		if part.Name == "Head" then
			head = part
		else
			table.insert(rest, part)
		end
	end
	if C.HeadOnly ~= false then
		return head
	end
	if head and rng:NextNumber(0, 100) < math.clamp(tonumber(C.HeadChance) or 0, 0, 100) then
		return head
	end
	if #rest == 0 then
		return head
	end
	return rest[rng:NextInteger(1, #rest)]
end

local function findTarget(origin)
	local cam = workspace.CurrentCamera
	if not cam then
		return nil
	end
	local center = cam.ViewportSize / 2
	local fov = tonumber(C.Fov) or 300
	local bestParts, bestDist = nil, fov

	for _, p in ipairs(Players:GetPlayers()) do
		if enemy(p) then
			local ch, root = body(p)
			if ch and root and (root.Position - origin).Magnitude <= (tonumber(C.MaxDist) or 1000) then
				local parts = {}
				local closest = fov
				for _, name in ipairs(C.HitParts) do
					local part = ch:FindFirstChild(name)
					if part and part:IsA("BasePart") then
						local point, onScreen = cam:WorldToViewportPoint(part.Position)
						if onScreen and point.Z > 0 then
							local dist = (Vector2.new(point.X, point.Y) - center).Magnitude
							if dist < fov and (C.VisibleOnly == false or lineOfSight(origin, part)) then
								table.insert(parts, part)
								closest = math.min(closest, dist)
							end
						end
					end
				end
				if #parts > 0 and closest < bestDist then
					bestParts, bestDist = parts, closest
				end
			end
		end
	end
	if bestParts then
		local only = C.HeadOnly ~= false
		if only and not bestParts[1] then
			-- в списке только голова: тела нет — цель не берём
			return nil
		end
		return choosePart(bestParts)
	end
	return nil
end

local function predict(cf, part, session)
	local aim = part.Position
	if C.Prediction == false then
		return aim
	end
	local profile = session and session.profile
	local speed = profile and tonumber(profile.muzzleVelocity)
	if not speed then
		return aim
	end
	speed = speed * (WeaponConfig.studsPerMetre or 1)
	local travel = math.min((aim - cf.Position).Magnitude / math.max(speed, 1), tonumber(C.MaxTravel) or 1)
	local g = Vector3.new(0, 0, 0)
	local ok, gv = pcall(function()
		return WeaponConfig.gravity()
	end)
	if ok then
		if typeof(gv) == "Vector3" then
			g = gv
		elseif type(gv) == "number" then
			g = Vector3.new(0, gv, 0)
		end
	end
	return aim + part.AssemblyLinearVelocity * travel - g * (0.5 * travel * travel)
end

-- ---------------------------------------------------------------------------
-- ХУКИ
-- ---------------------------------------------------------------------------

-- 1) muzzleCFrame: точка рождения пули -> цель
local H = {
	muzzle = nil,
	fire = nil,
	spread = nil,
	launch = nil,
}

H.muzzle = patch(Control, "muzzleCFrame", function(session)
	local cf = H.muzzle(session)
	if not M.alive or C.Enabled == false or C.Silent == false or typeof(cf) ~= "CFrame" then
		return cf
	end
	local target
	if M.firing and M.shotResolved and M.shotTarget and M.shotTarget.Parent then
		target = M.shotTarget
	else
		target = findTarget(cf.Position)
		if M.firing and target then
			M.shotTarget = target
			M.shotResolved = true
		end
	end
	if not target or not target.Parent then
		State.target = nil
		State.part = nil
		return cf
	end
	local aim = predict(cf, target, session)
	if (aim - cf.Position).Magnitude < 0.001 then
		return cf
	end
	M.redirected = M.redirected + 1
	State.target = target.Parent
	State.part = target
	State.aim = aim
	State.redirected = M.redirected
	return CFrame.lookAt(cf.Position, aim)
end)

-- 2) fire: фиксируем цель на выстрел, чистим после
H.fire = patch(Control, "fire", function(self, ...)
	local prevFiring, prevResolved, prevTarget = M.firing, M.shotResolved, M.shotTarget
	M.firing = true
	M.shotResolved = false
	M.shotTarget = nil
	M.fires = M.fires + 1
	local res = table.pack(pcall(H.fire, self, ...))
	M.firing, M.shotResolved, M.shotTarget = prevFiring, prevResolved, prevTarget
	if not res[1] then
		error(res[2], 0)
	end
	return table.unpack(res, 2, res.n)
end)

-- 3) spread: во время выстрела разброс не накидывается
H.spread = patch(Ballistics, "spread", function(cf, angle, rnd)
	local result = H.spread(cf, angle, rnd)
	if M.alive and C.NoSpread ~= false and M.firing and typeof(cf) == "CFrame" then
		M.spread = M.spread + 1
		State.spread = M.spread
		return cf.LookVector
	end
	return result
end)

-- 4) recoil: View.kick гасим целиком
-- в игре ViewmodelServiceClient статит все камерные толчки (shake/cameraKick/joltTilt),
-- отдельного модуля RecoilController в этом билде нет — режем kick ещё и там на всякий
H.kick = nil
if View then
	H.kick = patch(View, "kick", function(...)
		if M.alive and C.NoRecoil ~= false then
			M.recoil = M.recoil + 1
			State.recoil = M.recoil
			return
		end
		return H.kick(...)
	end)
end

-- 5) wallbang: projectile._perforate отдаёт "pierce" вместо удара по геометрии
H.launch = patch(Ballistics, "launch", function(arguments)
	local projectile = H.launch(arguments)
	if not M.alive or C.Wallbang == false or M.firing ~= true or type(projectile) ~= "table" then
		return projectile
	end
	local perforate = projectile._perforate
	local stepElapsed, stepEnd = -1, Vector3.zero
	projectile._perforate = function(hit, bullet)
		local regular = if perforate then perforate(hit, bullet) else nil
		if not M.alive or C.Wallbang == false or not hit or not hit.Instance then
			return regular
		end
		local hum = hit.Instance.Parent and hit.Instance.Parent:FindFirstChildOfClass("Humanoid")
		if hum then
			return regular
		end
		local u = nil
		if typeof(bullet.velocity) == "Vector3" and bullet.velocity.Magnitude > 0.01 then
			u = bullet.velocity.Unit
		else
			return regular
		end
		local timestep = WeaponConfig.ballistics and WeaponConfig.ballistics.timeStep or 0.02
		if stepElapsed ~= bullet.elapsed then
			stepElapsed = bullet.elapsed
			local g = Vector3.new(0, 0, 0)
			if typeof(bullet.gravity) == "Vector3" then
				g = bullet.gravity
			end
			stepEnd = bullet.position + bullet.velocity * timestep + g * (0.5 * timestep * timestep)
		end
		local position = hit.Position + u * 0.015
		local filter = table.clone(bullet._ignored or {})
		table.insert(filter, hit.Instance)
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = filter
		params.IgnoreWater = true
		params.CollisionGroup = bullet.params and bullet.params.CollisionGroup
		local remainder = stepEnd - position
		local follow = nil
		if remainder:Dot(u) > 0.001 then
			follow = workspace:Raycast(position, remainder, params)
		end
		bullet.events = 0
		M.walls = M.walls + 1
		State.walls = M.walls
		return {
			kind = "pierce",
			position = position,
			velocity = bullet.velocity,
			follow = follow,
			exit = position,
			exitNormal = u,
			glass = regular and regular.glass,
		}
	end
	return projectile
end)

-- 6) статистика подтверждённых хитов
local hitSig = Control.hitConfirmed
if hitSig and hitSig.Connect then
	connect(hitSig, function()
		if M.alive then
			M.hits = M.hits + 1
			State.hits = M.hits
		end
	end)
end

-- 6) статистика подтверждённых хитов
local hitSig = Control.hitConfirmed
if hitSig then
	connect(hitSig, function()
		if M.alive then
			M.hits = M.hits + 1
			State.hits = M.hits
		end
	end)
elseif type(Control.hitConfirmed) == "function" then
	-- старый API: сигнал создаётся через вызов
	local ok, sig = pcall(Control.hitConfirmed, Control)
	if ok and sig and sig.Connect then
		connect(sig, function()
			M.hits = M.hits + 1
			State.hits = M.hits
		end)
	end
end

-- ---------------------------------------------------------------------------
-- индикатор
-- ---------------------------------------------------------------------------

local circle, label
if C.Indicator ~= false then
	circle = draw("Circle", { Thickness = 1, Filled = false, Transparency = 0.8, Color = Color3.fromRGB(125, 183, 255) })
	label = draw("Text", { Size = 15, Outline = true, Position = Vector2.new(16, 40), Color = Color3.fromRGB(125, 183, 255) })
end

local renderConn = connect(RunService.RenderStepped, function()
	if not M.alive then
		return
	end
	if circle then
		local cam = workspace.CurrentCamera
		if cam then
			local vp = cam.ViewportSize
			circle.Position = Vector2.new(vp.X * 0.5, vp.Y * 0.5)
			circle.Radius = tonumber(C.Fov) or 300
		end
		local on = C.Enabled ~= false and C.Silent ~= false
		circle.Visible = on
		circle.Color = State.part and Color3.fromRGB(125, 255, 160) or Color3.fromRGB(125, 183, 255)
	end
	if label then
		label.Visible = true
		label.Text = string.format(
			"[helmet] %s fov=%d tgt=%s fires=%d aim=%d spread=%d recoil=%d hits=%d",
			(C.Enabled ~= false and C.Silent ~= false) and "ON" or "OFF",
			math.floor(tonumber(C.Fov) or 300),
			State.target and State.target.Name or "-",
			M.fires, M.redirected, M.spread, M.recoil, M.hits
		)
	end
end)

-- ---------------------------------------------------------------------------
-- клавиши / выгрузка
-- ---------------------------------------------------------------------------

function M.unload()
	if not M.alive then
		return
	end
	M.alive = false
	for _, c in ipairs(M.connections) do
		pcall(function()
			c:Disconnect()
		end)
	end
	for i = #M.restores, 1, -1 do
		pcall(M.restores[i])
	end
	for _, d in ipairs(M.drawings) do
		pcall(function()
			d.Visible = false
			d:Remove()
		end)
	end
	M.drawings = {}
	State.aim = nil
	State.part = nil
	State.target = nil
	if G.HelmetSilentModule == M then
		G.HelmetSilentModule = nil
	end
	print("[helmet] выгружен, хуки сняты")
end

connect(UIS.InputBegan, function(input, gpe)
	if gpe or not M.alive then
		return
	end
	if input.KeyCode == (C.ToggleKey or Enum.KeyCode.F2) then
		C.Enabled = not (C.Enabled ~= false)
		print("[helmet] " .. (C.Enabled and "ON" or "OFF"))
	elseif input.KeyCode == (C.UnloadKey or Enum.KeyCode.F3) then
		M.unload()
	elseif input.KeyCode == Enum.KeyCode.F4 then
		-- разведка: перечислить функции Control / Ballistics / WeaponConfig
		local function dump(name, obj)
			local keys = {}
			for k, v in pairs(obj) do
				if type(v) == "function" then
					table.insert(keys, k)
				end
			end
			table.sort(keys)
			print(string.format("[helmet] %s (%d fn): %s", name, #keys, table.concat(keys, ", ")))
		end
		dump("Control", Control)
		dump("Ballistics", Ballistics)
		dump("WeaponConfig", WeaponConfig)
		if View then
			dump("View", View)
		end
		local s = Control.session
		print("[helmet] session=" .. tostring(s) .. " profile.muzzleVelocity=" .. tostring(s and s.profile and s.profile.muzzleVelocity))
	end
end)

print(string.format(
	"[helmet] loaded | muzzleCFrame=%s fire=%s spread=%s recoil=%s wallbang=%s | F2 оn/off, F3 выгрузка",
	tostring(H.muzzle ~= nil), tostring(H.fire ~= nil), tostring(H.spread ~= nil),
	tostring(View ~= nil), tostring(C.Wallbang == true)
))
