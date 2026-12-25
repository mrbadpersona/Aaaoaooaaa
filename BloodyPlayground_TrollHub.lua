--[[
	Bloody Playground - Troll Hub (mobile-first)
	Remote layout comes from the user's pasted dump (ReplicatedStorage.Remotes.Swing / .Fire).
	Anything not seen in that dump is marked [UNVERIFIED] below.
]]

local env = (getgenv and getgenv()) or _G
if env.BPHubUnload then pcall(env.BPHubUnload) end

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local LocalPlayer = Players.LocalPlayer

-- CONFIG -------------------------------------------------------------------
local CONFIG = {
	RemotesFolder = "Remotes", -- [dump]
	SwingRemote = "Swing", -- [dump]
	FireRemote = "Fire", -- [dump]
	HumansFolder = "Humans", -- [dump] workspace.Humans.<model>
	FistTools = { "Uber Combat", "Combat" }, -- [dump]
	FistComboParts = { "Head", "Right Arm", "Left Arm" }, -- [dump] hit 1/2/3, 3rd = knockback
	-- Projectile speed = |velocity| seen in the dump (pistols ~5000, rest ~2000). [inferred]
	Guns = { AR = 2000, AK47 = 2000, Remington = 2000, ["Spas 12"] = 2000, Deagle = 5000, P250 = 5000 },
	GunOrder = { "AR", "AK47", "Remington", "Spas 12", "Deagle", "P250" },
	NadeTools = { "Frag Grenade", "Flashbang" }, -- [dump]
	-- [dump] last line was cut off at "FireServer(unpack("; ("ThrowingOut") is inferred from the args table.
	WheelchairPath = { "Vehicles", "Wheelchair", "Remote" },
}

local MODES = { "Nearest", "All", "Selected" }

local State = {
	Mode = "Nearest", Range = 25, IncludeNPCs = false, Selected = nil,
	FistAura = false, FistDelay = 0.12,
	KickSpam = false, BackKickSpam = false, GrabSpam = false,
	GunAura = false, Gun = "AR", GunDelay = 0.15,
	Speed = false, SpeedValue = 40, InfJump = false, Noclip = false,
	Fly = false, FlySpeed = 60, ESP = false, TouchFling = false,
}

local alive = true
local connections = {}
local function track(conn)
	connections[#connections + 1] = conn
	return conn
end

-- REMOTES ------------------------------------------------------------------
local remotesFolder = ReplicatedStorage:WaitForChild(CONFIG.RemotesFolder, 10)
local SwingRemote = remotesFolder and remotesFolder:WaitForChild(CONFIG.SwingRemote, 10)
local FireRemote = remotesFolder and remotesFolder:WaitForChild(CONFIG.FireRemote, 10)
if not (SwingRemote and FireRemote) then
	warn("[BPHub] Swing/Fire remotes not found under ReplicatedStorage." .. CONFIG.RemotesFolder .. " - wrong game or renamed.")
	return
end

local function fire(remote, ...)
	return pcall(remote.FireServer, remote, ...)
end

-- HELPERS ------------------------------------------------------------------
local function getRoot(model)
	return model and (model:FindFirstChild("HumanoidRootPart") or model:FindFirstChild("Torso"))
end

local function getHumanoid()
	local char = LocalPlayer.Character
	return char and char:FindFirstChildOfClass("Humanoid")
end

local function collect()
	local myRoot = getRoot(LocalPlayer.Character)
	local out = {}
	if not myRoot then return out end
	local seen = {}
	local function consider(m)
		if not m or seen[m] or m == LocalPlayer.Character or not m:IsA("Model") then return end
		seen[m] = true
		local hum = m:FindFirstChildOfClass("Humanoid")
		local r = getRoot(m)
		if not (hum and r) or hum.Health <= 0 then return end
		local plr = Players:GetPlayerFromCharacter(m)
		if not plr and not State.IncludeNPCs then return end
		out[#out + 1] = { model = m, player = plr, dist = (r.Position - myRoot.Position).Magnitude }
	end
	local folder = Workspace:FindFirstChild(CONFIG.HumansFolder)
	if folder then
		for _, m in ipairs(folder:GetChildren()) do consider(m) end
	end
	for _, p in ipairs(Players:GetPlayers()) do consider(p.Character) end
	table.sort(out, function(a, b) return a.dist < b.dist end)
	return out
end

local function resolveTargets()
	local list = collect()
	local out = {}
	if State.Mode == "Selected" then
		for _, t in ipairs(list) do
			if t.player and t.player.Name == State.Selected then out[#out + 1] = t end
		end
		return out
	end
	for _, t in ipairs(list) do
		if t.dist <= State.Range then out[#out + 1] = t end
	end
	if State.Mode == "Nearest" then return { out[1] } end
	return out
end

local function pickTarget()
	local list = collect()
	if State.Selected then
		for _, t in ipairs(list) do
			if t.player and t.player.Name == State.Selected then return t.model end
		end
	end
	return list[1] and list[1].model
end

local function findFist()
	local char = LocalPlayer.Character
	local hum = getHumanoid()
	if not (char and hum) then return nil end
	for _, name in ipairs(CONFIG.FistTools) do
		local t = char:FindFirstChild(name)
		if t then return t end
	end
	local bp = LocalPlayer:FindFirstChildOfClass("Backpack")
	if bp then
		for _, name in ipairs(CONFIG.FistTools) do
			local t = bp:FindFirstChild(name)
			if t then
				pcall(hum.EquipTool, hum, t)
				return t
			end
		end
	end
	return nil
end

-- GUI ----------------------------------------------------------------------
local C = {
	panel = Color3.fromRGB(40, 46, 68),
	text = Color3.fromRGB(236, 240, 248),
	sub = Color3.fromRGB(150, 160, 182),
	accent = Color3.fromRGB(110, 160, 255),
	on = Color3.fromRGB(80, 210, 140),
	off = Color3.fromRGB(70, 76, 98),
	danger = Color3.fromRGB(255, 90, 100),
}

local function new(class, props, children)
	local inst = Instance.new(class)
	for k, v in pairs(props or {}) do
		if k ~= "Parent" then inst[k] = v end
	end
	for _, child in ipairs(children or {}) do child.Parent = inst end
	if props and props.Parent then inst.Parent = props.Parent end
	return inst
end

local function guiParent()
	local ok, hui = pcall(function() return gethui and gethui() end)
	if ok and hui then return hui end
	return LocalPlayer:WaitForChild("PlayerGui")
end

local Gui = new("ScreenGui", {
	Name = "BPHub", ResetOnSpawn = false, IgnoreGuiInset = true, DisplayOrder = 999,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
})
Gui.Parent = guiParent()

local Window = new("Frame", {
	Name = "Window", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(440, 300), BackgroundColor3 = Color3.new(1, 1, 1),
	BackgroundTransparency = 0.12, BorderSizePixel = 0, ClipsDescendants = true, Parent = Gui,
}, {
	new("UICorner", { CornerRadius = UDim.new(0, 16) }),
	new("UIStroke", { Color = Color3.new(1, 1, 1), Transparency = 0.72, Thickness = 1 }),
	new("UIGradient", { Rotation = 70, Color = ColorSequence.new(Color3.fromRGB(46, 54, 84), Color3.fromRGB(14, 16, 26)) }),
})
local Scale = new("UIScale", { Parent = Window })

local function rescale()
	local cam = Workspace.CurrentCamera
	if not cam then return end
	local vs = cam.ViewportSize
	Scale.Scale = math.clamp(math.min(vs.X / 480, vs.Y / 340), 0.55, 1.15)
end
rescale()
track(Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(rescale))
if Workspace.CurrentCamera then
	track(Workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(rescale))
end

local TopBar = new("Frame", { Size = UDim2.new(1, 0, 0, 38), BackgroundTransparency = 1, Parent = Window })
new("TextLabel", {
	Text = "Bloody Playground  •  Troll Hub", Font = Enum.Font.GothamBold, TextSize = 15,
	TextColor3 = C.text, TextXAlignment = Enum.TextXAlignment.Left, BackgroundTransparency = 1,
	Position = UDim2.fromOffset(14, 0), Size = UDim2.new(1, -110, 1, 0), Parent = TopBar,
})

local function topButton(text, xOff, color, cb)
	local b = new("TextButton", {
		Text = text, Font = Enum.Font.GothamBold, TextSize = 18, TextColor3 = C.text,
		BackgroundColor3 = color, BackgroundTransparency = 0.3, Size = UDim2.fromOffset(36, 28),
		Position = UDim2.new(1, xOff, 0, 5), Parent = TopBar,
	}, { new("UICorner", { CornerRadius = UDim.new(0, 8) }) })
	b.Activated:Connect(cb)
	return b
end

local function makeDraggable(handle, target)
	local dragging, startMouse, startPos = false, nil, nil
	handle.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			startMouse = input.Position
			startPos = target.Position
			input.Changed:Connect(function()
				if input.UserInputState == Enum.UserInputState.End then dragging = false end
			end)
		end
	end)
	track(UserInputService.InputChanged:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			local d = input.Position - startMouse
			local s = Scale.Scale
			target.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X / s, startPos.Y.Scale, startPos.Y.Offset + d.Y / s)
		end
	end))
end
makeDraggable(TopBar, Window)

local Body = new("Frame", {
	BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 40), Size = UDim2.new(1, 0, 1, -72), Parent = Window,
})
local TabBar = new("Frame", {
	BackgroundTransparency = 1, Position = UDim2.fromOffset(8, 0), Size = UDim2.new(0, 96, 1, 0), Parent = Body,
}, { new("UIListLayout", { Padding = UDim.new(0, 6) }) })
local Content = new("Frame", {
	BackgroundTransparency = 1, Position = UDim2.fromOffset(112, 0), Size = UDim2.new(1, -120, 1, 0), Parent = Body,
})
local Status = new("TextLabel", {
	Text = "Ready.", Font = Enum.Font.Gotham, TextSize = 12, TextColor3 = C.sub,
	TextXAlignment = Enum.TextXAlignment.Left, BackgroundTransparency = 1,
	Position = UDim2.new(0, 14, 1, -28), Size = UDim2.new(1, -28, 0, 24), Parent = Window,
})
local function notify(text) Status.Text = text end

local pages, tabButtons = {}, {}
local function selectTab(name)
	for n, p in pairs(pages) do p.Visible = (n == name) end
	for n, b in pairs(tabButtons) do
		b.BackgroundColor3 = (n == name) and C.accent or C.panel
		b.BackgroundTransparency = (n == name) and 0.15 or 0.4
	end
end
local function addTab(name)
	local page = new("ScrollingFrame", {
		BackgroundTransparency = 1, BorderSizePixel = 0, Size = UDim2.fromScale(1, 1),
		CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollBarThickness = 3, ScrollBarImageColor3 = C.accent, Visible = false, Parent = Content,
	}, {
		new("UIListLayout", { Padding = UDim.new(0, 6) }),
		new("UIPadding", { PaddingBottom = UDim.new(0, 6) }),
	})
	local btn = new("TextButton", {
		Text = name, Font = Enum.Font.GothamBold, TextSize = 13, TextColor3 = C.text,
		BackgroundColor3 = C.panel, BackgroundTransparency = 0.4, Size = UDim2.new(1, 0, 0, 42), Parent = TabBar,
	}, { new("UICorner", { CornerRadius = UDim.new(0, 10) }) })
	pages[name] = page
	tabButtons[name] = btn
	btn.Activated:Connect(function() selectTab(name) end)
	return page
end

local ROW_H = 40

local function makeButton(page, text, cb, color)
	local b = new("TextButton", {
		Text = text, Font = Enum.Font.GothamMedium, TextSize = 14, TextColor3 = C.text,
		BackgroundColor3 = color or C.panel, BackgroundTransparency = 0.3,
		Size = UDim2.new(1, -6, 0, ROW_H), Parent = page,
	}, { new("UICorner", { CornerRadius = UDim.new(0, 10) }) })
	b.Activated:Connect(function() cb(b) end)
	return b
end

local function makeToggle(page, text, initial, cb)
	local row = new("TextButton", {
		Text = "", AutoButtonColor = false, BackgroundColor3 = C.panel, BackgroundTransparency = 0.3,
		Size = UDim2.new(1, -6, 0, ROW_H), Parent = page,
	}, { new("UICorner", { CornerRadius = UDim.new(0, 10) }) })
	new("TextLabel", {
		Text = text, Font = Enum.Font.GothamMedium, TextSize = 14, TextColor3 = C.text,
		TextXAlignment = Enum.TextXAlignment.Left, BackgroundTransparency = 1,
		Position = UDim2.fromOffset(12, 0), Size = UDim2.new(1, -70, 1, 0), Parent = row,
	})
	local pill = new("Frame", {
		Size = UDim2.fromOffset(44, 22), Position = UDim2.new(1, -56, 0.5, -11), BackgroundColor3 = C.off, Parent = row,
	}, { new("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	local knob = new("Frame", {
		Size = UDim2.fromOffset(18, 18), Position = UDim2.fromOffset(2, 2), BackgroundColor3 = Color3.new(1, 1, 1), Parent = pill,
	}, { new("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	local state = initial and true or false
	local function render()
		TweenService:Create(pill, TweenInfo.new(0.15), { BackgroundColor3 = state and C.on or C.off }):Play()
		TweenService:Create(knob, TweenInfo.new(0.15), { Position = state and UDim2.fromOffset(24, 2) or UDim2.fromOffset(2, 2) }):Play()
	end
	row.Activated:Connect(function()
		state = not state
		render()
		cb(state)
	end)
	render()
end

local function makeSlider(page, text, min, max, default, step, cb)
	local row = new("Frame", {
		BackgroundColor3 = C.panel, BackgroundTransparency = 0.3, Size = UDim2.new(1, -6, 0, 54), Parent = page,
	}, { new("UICorner", { CornerRadius = UDim.new(0, 10) }) })
	local label = new("TextLabel", {
		Text = "", Font = Enum.Font.GothamMedium, TextSize = 14, TextColor3 = C.text,
		TextXAlignment = Enum.TextXAlignment.Left, BackgroundTransparency = 1,
		Position = UDim2.fromOffset(12, 4), Size = UDim2.new(1, -24, 0, 18), Parent = row,
	})
	local hit = new("TextButton", {
		Text = "", AutoButtonColor = false, BackgroundTransparency = 1,
		Position = UDim2.fromOffset(12, 24), Size = UDim2.new(1, -24, 0, 26), Parent = row,
	})
	local bar = new("Frame", {
		BackgroundColor3 = C.off, Size = UDim2.new(1, 0, 0, 6), Position = UDim2.new(0, 0, 0.5, -3), Parent = hit,
	}, { new("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	local fill = new("Frame", {
		BackgroundColor3 = C.accent, Size = UDim2.fromScale(0, 1), Parent = bar,
	}, { new("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	local knob = new("Frame", {
		BackgroundColor3 = Color3.new(1, 1, 1), Size = UDim2.fromOffset(18, 18),
		AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0, 0.5), Parent = bar,
	}, { new("UICorner", { CornerRadius = UDim.new(1, 0) }) })

	local value = default
	local function render()
		local rel = (value - min) / (max - min)
		fill.Size = UDim2.fromScale(rel, 1)
		knob.Position = UDim2.fromScale(rel, 0.5)
		label.Text = text .. ": " .. tostring(value)
	end
	local function setFromX(x)
		local rel = math.clamp((x - bar.AbsolutePosition.X) / math.max(bar.AbsoluteSize.X, 1), 0, 1)
		local v = math.floor((min + (max - min) * rel) / step + 0.5) * step
		value = math.clamp(tonumber(string.format("%.3f", v)), min, max)
		render()
		cb(value)
	end
	local dragging = false
	hit.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			page.ScrollingEnabled = false
			setFromX(input.Position.X)
		end
	end)
	track(UserInputService.InputChanged:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			setFromX(input.Position.X)
		end
	end))
	track(UserInputService.InputEnded:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch) then
			dragging = false
			page.ScrollingEnabled = true
		end
	end))
	render()
end

local OpenButton = new("TextButton", {
	Text = "BP", Font = Enum.Font.GothamBold, TextSize = 16, TextColor3 = C.text,
	BackgroundColor3 = C.accent, BackgroundTransparency = 0.15, Size = UDim2.fromOffset(46, 46),
	AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -12, 0, 64), Visible = false, Parent = Gui,
}, {
	new("UICorner", { CornerRadius = UDim.new(1, 0) }),
	new("UIStroke", { Color = Color3.new(1, 1, 1), Transparency = 0.6 }),
})
OpenButton.Activated:Connect(function()
	Window.Visible = true
	OpenButton.Visible = false
end)

-- FEATURES -----------------------------------------------------------------
local function loop(delayGetter, fn)
	task.spawn(function()
		while alive do
			local ok, err = pcall(fn)
			if not ok then warn("[BPHub] " .. tostring(err)) end
			task.wait(math.max(0.03, delayGetter()))
		end
	end)
end

-- Fist aura: Swing:FireServer(tool, "Hit", part), cycling Head -> Right Arm -> Left Arm (3rd = knockback).
-- [UNVERIFIED] The dump only captured the Uber Combat *swing*; its "Hit" packet is assumed identical to Combat's.
local comboIndex = 1
loop(function() return State.FistDelay end, function()
	if not State.FistAura then return end
	local tool = findFist()
	if not tool then return end
	local partName = CONFIG.FistComboParts[comboIndex]
	for _, t in ipairs(resolveTargets()) do
		if tool.Name == "Uber Combat" then fire(SwingRemote, tool) end
		local part = t.model:FindFirstChild(partName) or getRoot(t.model)
		if part then fire(SwingRemote, tool, "Hit", part) end
	end
	comboIndex = comboIndex % #CONFIG.FistComboParts + 1
end)

loop(function() return 0.25 end, function()
	if State.KickSpam then fire(SwingRemote, "Kick") end
	if State.BackKickSpam then fire(SwingRemote, "Back Kick") end
	if State.GrabSpam then fire(SwingRemote, "Grabmove") end
end)

-- Forged gun hit: Fire:FireServer(gunName, "Hit", {normal, velocity, hit, position}).
-- [UNVERIFIED] Whether the server requires the gun to be equipped / distance checks.
local function gunHit(gunName, model)
	local myRoot = getRoot(LocalPlayer.Character)
	local part = model:FindFirstChild("Head") or getRoot(model)
	if not (myRoot and part) then return end
	local origin = myRoot.Position + Vector3.new(0, 1.5, 0)
	local diff = part.Position - origin
	if diff.Magnitude < 0.1 then return end
	local dir = diff.Unit
	fire(FireRemote, gunName, "Hit", {
		normal = -dir,
		velocity = dir * CONFIG.Guns[gunName],
		hit = part,
		position = part.Position,
	})
end

loop(function() return State.GunDelay end, function()
	if not State.GunAura then return end
	for i, t in ipairs(resolveTargets()) do
		if i > 6 then break end
		gunHit(State.Gun, t.model)
	end
end)

-- Grenade: Fire:FireServer(tool, "Throw", {direction, origin}).
-- [UNVERIFIED] In the dump "direction" looks like a world-space aim point, not a unit vector.
local function throwNade()
	local char = LocalPlayer.Character
	local root = getRoot(char)
	local target = pickTarget()
	if not (char and root and target) then notify("No target in range list.") return end
	local tool
	for _, name in ipairs(CONFIG.NadeTools) do
		tool = tool or char:FindFirstChild(name)
	end
	if not tool then notify("Hold a Frag Grenade or Flashbang first.") return end
	local tr = getRoot(target)
	if not tr then return end
	fire(FireRemote, tool, "Throw", { direction = tr.Position, origin = root.Position + Vector3.new(0, 2, 0) })
	notify("Threw " .. tool.Name .. " at " .. target.Name)
end

local function wheelchairLaunch()
	local node = Workspace
	for _, name in ipairs(CONFIG.WheelchairPath) do
		node = node and node:FindFirstChild(name)
	end
	if not node then notify("Wheelchair remote not found.") return end
	fire(node, "ThrowingOut")
	notify("Wheelchair remote fired.")
end

-- Movement / misc (generic Roblox, not game-specific)
local defaultWalkSpeed
track(RunService.Heartbeat:Connect(function()
	local hum = getHumanoid()
	if hum and State.Speed then hum.WalkSpeed = State.SpeedValue end
end))

track(UserInputService.JumpRequest:Connect(function()
	local hum = getHumanoid()
	if State.InfJump and hum then hum:ChangeState(Enum.HumanoidStateType.Jumping) end
end))

track(RunService.Stepped:Connect(function()
	if not State.Noclip then return end
	local char = LocalPlayer.Character
	if not char then return end
	for _, d in ipairs(char:GetDescendants()) do
		if d:IsA("BasePart") and d.CanCollide then d.CanCollide = false end
	end
end))

local controls
pcall(function()
	controls = require(LocalPlayer:WaitForChild("PlayerScripts"):WaitForChild("PlayerModule", 5)):GetControls()
end)
local function moveVector()
	if controls then
		local ok, v = pcall(controls.GetMoveVector, controls)
		if ok and v then return v end
	end
	return Vector3.zero
end

local flyBV
local function stopFly()
	if flyBV then flyBV:Destroy() flyBV = nil end
	local hum = getHumanoid()
	if hum then hum.PlatformStand = false end
end
track(RunService.Heartbeat:Connect(function()
	local root = getRoot(LocalPlayer.Character)
	local hum = getHumanoid()
	local cam = Workspace.CurrentCamera
	if State.Fly and root and hum and cam then
		if not flyBV or flyBV.Parent ~= root then
			if flyBV then flyBV:Destroy() end
			flyBV = Instance.new("BodyVelocity")
			flyBV.MaxForce = Vector3.new(1e9, 1e9, 1e9)
			flyBV.Velocity = Vector3.zero
			flyBV.Parent = root
		end
		hum.PlatformStand = true
		flyBV.Velocity = cam.CFrame:VectorToWorldSpace(moveVector()) * State.FlySpeed
	elseif flyBV then
		stopFly()
	end
end))

local espObjs = {}
local function clearESP()
	for _, h in pairs(espObjs) do h:Destroy() end
	table.clear(espObjs)
end
loop(function() return 0.5 end, function()
	if not State.ESP then
		if next(espObjs) then clearESP() end
		return
	end
	local seen = {}
	for _, p in ipairs(Players:GetPlayers()) do
		local char = p.Character
		if p ~= LocalPlayer and char then
			seen[char] = true
			local h = espObjs[char]
			if not h or not h.Parent then
				h = Instance.new("Highlight")
				h.FillColor = Color3.fromRGB(255, 60, 60)
				h.FillTransparency = 0.6
				h.OutlineColor = Color3.new(1, 1, 1)
				h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
				h.Adornee = char
				h.Parent = char
				espObjs[char] = h
			end
		end
	end
	for m, h in pairs(espObjs) do
		if not seen[m] then
			h:Destroy()
			espObjs[m] = nil
		end
	end
end)

-- Touch fling (walk-fling). [UNVERIFIED] depends on this game's network ownership / anti-fling.
task.spawn(function()
	while alive do
		RunService.Heartbeat:Wait()
		if State.TouchFling then
			local root = getRoot(LocalPlayer.Character)
			if root then
				local vel = root.AssemblyLinearVelocity
				root.AssemblyLinearVelocity = vel * 1e6 + Vector3.new(0, 1e6, 0)
				RunService.RenderStepped:Wait()
				root.AssemblyLinearVelocity = vel
				RunService.Stepped:Wait()
				root.AssemblyLinearVelocity = vel + Vector3.new(0, 0.1, 0)
			end
		end
	end
end)

local flinging = false
local function flingTarget()
	if flinging then return end
	local model = pickTarget()
	local root = getRoot(LocalPlayer.Character)
	local tr = getRoot(model)
	if not (root and tr) then notify("No target to fling.") return end
	flinging = true
	notify("Flinging " .. model.Name .. "...")
	local back = root.CFrame
	local t0 = os.clock()
	while alive and os.clock() - t0 < 1.5 and model.Parent and tr.Parent and root.Parent do
		root.CFrame = tr.CFrame
		local vel = root.AssemblyLinearVelocity
		root.AssemblyLinearVelocity = Vector3.new(0, 1e6, 0)
		root.AssemblyAngularVelocity = Vector3.new(0, 1e5, 0)
		RunService.RenderStepped:Wait()
		root.AssemblyLinearVelocity = vel
		RunService.Stepped:Wait()
	end
	if root.Parent then
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
		root.CFrame = back
	end
	flinging = false
	notify("Done.")
end

local function teleportToTarget()
	local model = pickTarget()
	local root = getRoot(LocalPlayer.Character)
	local tr = getRoot(model)
	if not (root and tr) then notify("No target.") return end
	root.CFrame = tr.CFrame * CFrame.new(0, 0, 3)
	notify("Teleported to " .. model.Name)
end

local function cycleSelected()
	local names = {}
	for _, p in ipairs(Players:GetPlayers()) do
		if p ~= LocalPlayer then names[#names + 1] = p.Name end
	end
	table.sort(names)
	if #names == 0 then State.Selected = nil return end
	local idx = table.find(names, State.Selected)
	State.Selected = names[(idx or 0) % #names + 1]
end

local function unload()
	alive = false
	State.Speed, State.Fly, State.ESP, State.TouchFling = false, false, false, false
	for _, c in ipairs(connections) do pcall(function() c:Disconnect() end) end
	stopFly()
	clearESP()
	local hum = getHumanoid()
	if hum and defaultWalkSpeed then hum.WalkSpeed = defaultWalkSpeed end
	Gui:Destroy()
	env.BPHubUnload = nil
end
env.BPHubUnload = unload

topButton("-", -84, C.panel, function()
	Window.Visible = false
	OpenButton.Visible = true
end)
topButton("X", -44, C.danger, unload)

-- PAGES --------------------------------------------------------------------
local pTarget = addTab("Target")
local pCombat = addTab("Combat")
local pGuns = addTab("Guns")
local pFun = addTab("Fun")

makeButton(pTarget, "Mode: " .. State.Mode, function(b)
	local i = table.find(MODES, State.Mode) or 1
	State.Mode = MODES[i % #MODES + 1]
	b.Text = "Mode: " .. State.Mode
end)
makeButton(pTarget, "Selected: none  >", function(b)
	cycleSelected()
	b.Text = "Selected: " .. (State.Selected or "none") .. "  >"
end)
makeSlider(pTarget, "Range (studs)", 5, 300, State.Range, 5, function(v) State.Range = v end)
makeToggle(pTarget, "Include NPCs", State.IncludeNPCs, function(v) State.IncludeNPCs = v end)

makeToggle(pCombat, "Fist Aura (Uber Combat)", false, function(v) State.FistAura = v end)
makeSlider(pCombat, "Fist delay (s)", 0.05, 0.5, State.FistDelay, 0.01, function(v) State.FistDelay = v end)
makeToggle(pCombat, "Kick spam", false, function(v) State.KickSpam = v end)
makeToggle(pCombat, "Back kick spam", false, function(v) State.BackKickSpam = v end)
makeToggle(pCombat, "Grab spam", false, function(v) State.GrabSpam = v end)
makeButton(pCombat, "Wheelchair launch", function() wheelchairLaunch() end)

makeButton(pGuns, "Gun: " .. State.Gun, function(b)
	local i = table.find(CONFIG.GunOrder, State.Gun) or 1
	State.Gun = CONFIG.GunOrder[i % #CONFIG.GunOrder + 1]
	b.Text = "Gun: " .. State.Gun
end)
makeToggle(pGuns, "Gun Aura (headshots)", false, function(v) State.GunAura = v end)
makeSlider(pGuns, "Gun delay (s)", 0.05, 1, State.GunDelay, 0.05, function(v) State.GunDelay = v end)
makeButton(pGuns, "Throw nade at target", function() throwNade() end)

makeToggle(pFun, "Speed", false, function(v)
	local hum = getHumanoid()
	if v and hum and not State.Speed then defaultWalkSpeed = hum.WalkSpeed end
	State.Speed = v
	if not v and hum and defaultWalkSpeed then hum.WalkSpeed = defaultWalkSpeed end
end)
makeSlider(pFun, "Speed value", 16, 150, State.SpeedValue, 2, function(v) State.SpeedValue = v end)
makeToggle(pFun, "Infinite jump", false, function(v) State.InfJump = v end)
makeToggle(pFun, "Noclip", false, function(v) State.Noclip = v end)
makeToggle(pFun, "Fly", false, function(v) State.Fly = v end)
makeSlider(pFun, "Fly speed", 20, 200, State.FlySpeed, 5, function(v) State.FlySpeed = v end)
makeToggle(pFun, "Player ESP", false, function(v) State.ESP = v end)
makeToggle(pFun, "Touch fling", false, function(v) State.TouchFling = v end)
makeButton(pFun, "Teleport to target", function() teleportToTarget() end)
makeButton(pFun, "Fling target", function() task.spawn(flingTarget) end)

selectTab("Target")
notify("Loaded. Hold your fists, pick a mode, enable Fist Aura.")
