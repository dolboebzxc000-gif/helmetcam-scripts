-- ESP для HELMETCAM: бокс противника + ник + дистанция.
-- Тимчек через Player.Team (ALPHA / BRAVO): своих и без команды не рисуем.
-- Позиции проецируются вручную (Head -> ступни), без GetBoundingBox.
-- F5 — вкл/выкл, F6 — выгрузка.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local G = getgenv()
local C = G.HelmetEsp
if type(C) ~= "table" then
	C = {}
	G.HelmetEsp = C
end
local DEFAULTS = {
	Enabled = true,
	TeamCheck = true,
	MaxDist = 3000,       -- studs, дальше не рисуем
	BoxW = 0.62,          -- ширина бокса как доля высоты
	Color = Color3.fromRGB(255, 70, 70),
	ColorTeamless = Color3.fromRGB(200, 200, 200),
	HpColor = Color3.fromRGB(0, 230, 120),
	ShowHp = true,
	ShowName = true,
	ShowDist = true,
	ToggleKey = Enum.KeyCode.F5,
	UnloadKey = Enum.KeyCode.F6,
}
for k, v in pairs(DEFAULTS) do
	if C[k] == nil then
		C[k] = v
	end
end

local lp = Players.LocalPlayer
local State = {drawn = 0}
G.HelmetEspState = State

local pool = {} -- [player] = {box, name, dist, hpBg, hp}
local M = {alive = true, unload = nil :: any}

local function newEntry()
	local box = Drawing.new("Square")
	box.Thickness = 1
	box.Filled = false
	box.Color = C.Color
	box.Visible = false

	local text = {}
	if C.ShowName ~= false then
		local name = Drawing.new("Text")
		name.Size = 13
		name.Center = true
		name.Outline = true
		name.Color = Color3.fromRGB(255, 255, 255)
		name.Visible = false
		text.name = name
	end
	if C.ShowDist ~= false then
		local dist = Drawing.new("Text")
		dist.Size = 12
		dist.Center = true
		dist.Outline = true
		dist.Color = Color3.fromRGB(255, 255, 255)
		dist.Visible = false
		text.dist = dist
	end

	local hpBg, hp
	if C.ShowHp ~= false then
		hpBg = Drawing.new("Square")
		hpBg.Thickness = 1
		hpBg.Filled = true
		hpBg.Color = Color3.fromRGB(20, 20, 20)
		hpBg.Visible = false

		hp = Drawing.new("Square")
		hp.Thickness = 1
		hp.Filled = true
		hp.Color = C.HpColor
		hp.Visible = false
	end

	local e = {box = box, hpBg = hpBg, hp = hp}
	for k, v in pairs(text) do
		e[k] = v
	end
	return e
end

local function hideEntry(e)
	for _, d in pairs(e) do
		if d then
			d.Visible = false
		end
	end
end

local function removeEntry(e)
	hideEntry(e)
	for _, d in pairs(e) do
		if d then
			d:Remove()
		end
	end
end

-- кого вообще можно рисовать: живой, не я, в команде, команда не моя
local function validTarget(p)
	if p == lp then
		return false
	end
	local ch = p.Character
	if not ch then
		return false
	end
	local head = ch:FindFirstChild("Head")
	local root = ch:FindFirstChild("HumanoidRootPart")
	local hum = ch:FindFirstChildOfClass("Humanoid")
	if not (head and root and hum) or hum.Health <= 0 then
		return false
	end
	if C.TeamCheck ~= false then
		local team, mine = p.Team, lp.Team
		-- голосование / загрузка раунда: у всех Team = nil, резать нечего — рисуем всех
		if mine ~= nil then
			if team == nil or team == mine then
				return false
			end
		end
	end
	return head, root, hum
end

local acc, hz = 0, 0
local PERIOD = 1 / 60

local function step(dt)
	if not M.alive or C.Enabled == false then
		for p, e in pairs(pool) do
			hideEntry(e)
		end
		State.drawn = 0
		return
	end
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end

	acc = acc + dt
	if acc < PERIOD then
		return
	end
	acc = 0
	hz = hz + 1

	local maxDist = tonumber(C.MaxDist) or 3000
	local camPos = camera.CFrame.Position
	local players = Players:GetPlayers()
	local drawn = 0

	for _, p in ipairs(players) do
		local head, root, hum = validTarget(p)
		local e = pool[p]

		if head and (camPos - root.Position).Magnitude <= maxDist then
			-- габариты всей тушки, а не отдельный Head: у него Y в разы меньше и бокс схлопывается
			local okBox, cf, size = pcall(function()
				return p.Character:GetBoundingBox()
			end)
			local headScreen, headOn, feetScreen, feetOn
			if okBox then
				local top = cf.Position + Vector3.new(0, size.Y / 2, 0)
				local bottom = cf.Position - Vector3.new(0, size.Y / 2, 0)
				headScreen, headOn = camera:WorldToViewportPoint(top)
				feetScreen, feetOn = camera:WorldToViewportPoint(bottom)
			else
				headScreen, headOn = camera:WorldToViewportPoint(head.Position)
				feetScreen, feetOn = camera:WorldToViewportPoint(root.Position - Vector3.new(0, 2.8, 0))
			end

			if headOn or feetOn then
				local topY = math.min(headScreen.Y, feetScreen.Y)
				local botY = math.max(headScreen.Y, feetScreen.Y)
				local h = botY - topY

				if h >= 6 then
					if not e then
						e = newEntry()
						pool[p] = e
					end

					local cx = (headScreen.X + feetScreen.X) / 2
					local w = h * (tonumber(C.BoxW) or 0.62)
					local left = cx - w / 2

					local teamless = p.Team == nil
					e.box.Color = if teamless then C.ColorTeamless else C.Color
					e.box.Position = Vector2.new(left, topY)
					e.box.Size = Vector2.new(w, h)
					e.box.Thickness = math.clamp(math.floor(h / 260) + 1, 1, 3)
					e.box.Visible = true

					if e.name then
						e.name.Text = p.Name
						e.name.Position = Vector2.new(cx, topY - 16)
						e.name.Visible = true
					end
					if e.dist then
						e.dist.Text = math.floor((camPos - root.Position).Magnitude + 0.5) .. "m"
						e.dist.Position = Vector2.new(cx, botY + 2)
						e.dist.Visible = true
					end
					if e.hpBg and e.hp then
						local frac = math.clamp(hum.Health / math.max(hum.MaxHealth, 1), 0, 1)
						local bw = 3
						local bx = left - bw - 3
						e.hpBg.Position = Vector2.new(bx, topY)
						e.hpBg.Size = Vector2.new(bw, h)
						e.hpBg.Visible = true
						e.hp.Position = Vector2.new(bx, topY + h * (1 - frac))
						e.hp.Size = Vector2.new(bw, h * frac)
						e.hp.Color = C.HpColor
						e.hp.Visible = true
					end

					drawn = drawn + 1
					continue
				end
			end
		end

		if e then
			hideEntry(e)
		end
	end

	-- сносим тех, кого уже нет в игре
	for p, e in pairs(pool) do
		if not p.Parent then
			removeEntry(e)
			pool[p] = nil
		end
	end

	State.drawn = drawn
end

local renderConn = RunService.RenderStepped:Connect(step)

-- ---------------------------------------------------------------------------
-- клавиши
-- ---------------------------------------------------------------------------

local UIS = game:GetService("UserInputService")

local inputConn = UIS.InputBegan:Connect(function(input, gp)
	if M.alive == false or gp then
		return
	end
	if input.KeyCode == C.ToggleKey then
		C.Enabled = C.Enabled == false
		print("[esp] " .. (if C.Enabled then "вкл" else "выкл"))
	elseif input.KeyCode == C.UnloadKey then
		M.unload()
	end
end)

-- ---------------------------------------------------------------------------
-- выгрузка
-- ---------------------------------------------------------------------------

local function unload()
	if M.alive == false then
		return
	end
	M.alive = false
	renderConn:Disconnect()
	inputConn:Disconnect()
	for p, e in pairs(pool) do
		removeEntry(e)
		pool[p] = nil
	end
	G.HelmetEspLoading = nil
	print("[esp] выгружен")
end

M.unload = unload
C.unload = function()
	M.unload()
end
G.HelmetEspLoading = M

print("[esp] loaded | side=" .. tostring(lp.Team) .. " | F5 вкл/выкл, F6 выгрузка")
