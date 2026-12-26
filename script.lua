local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local CoreGui = game:GetService("CoreGui")
local UserInputService = game:GetService("UserInputService")
local HttpService = game:GetService("HttpService")
local TeleportService = game:GetService("TeleportService")

local LocalPlayer = Players.LocalPlayer
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")

-- Running the hub again first removes the running copy completely, including everything it changed.
local HUB_ENV = type(getgenv) == "function" and getgenv() or shared
if type(HUB_ENV.JSHubDestroy) == "function" then
	pcall(HUB_ENV.JSHubDestroy)
end

local okRayfield, Rayfield = pcall(function()
	return loadstring(game:HttpGet("https://sirius.menu/rayfield"))()
end)

if not okRayfield or not Rayfield then
	warn("[JumpShowdownHub] Failed to load Rayfield:", Rayfield)
	return
end

local GlobalConfig = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("Shared"):WaitForChild("GlobalConfig"))

-- These getters run several times per Heartbeat. They use FindFirstChild (never WaitForChild, which would park a new
-- thread every frame whenever a module is missing) and cache the result for a short time.
local getPlayerModule
do
	local cached, cachedAt = nil, -math.huge
	getPlayerModule = function()
		local now = os.clock()
		if now - cachedAt < 0.25 then
			return cached
		end
		cachedAt = now
		cached = nil
		local modules = ReplicatedStorage:FindFirstChild("Modules")
		local playerScript = modules and modules:FindFirstChild("Player")
		if playerScript then
			local ok, mod = pcall(function()
				return require(playerScript).Get()
			end)
			cached = ok and mod or nil
		end
		return cached
	end
end

local function getCombat()
	local plr = getPlayerModule()
	return plr and plr.Character and plr.Character.Combat or nil
end

local function getDash()
	local combat = getCombat()
	return combat and combat.ClientHandlers and combat.ClientHandlers.Dash or nil
end

local function getQuicktimeModule()
	local ok, mod = pcall(function()
		local node = ReplicatedStorage
		for _, name in ipairs({ "Modules", "Player", "Character", "Combat", "Quicktime" }) do
			node = node:FindFirstChild(name)
			if not node then
				return nil
			end
		end
		return require(node)
	end)
	return ok and mod or nil
end

local getFlightHandler
do
	local cachedMod, nextTry = nil, 0
	getFlightHandler = function()
		if cachedMod then
			return cachedMod
		end
		local now = os.clock()
		if now < nextTry then
			return nil
		end
		nextTry = now + 1
		local ok, mod = pcall(function()
			local tools = ReplicatedStorage:FindFirstChild("BuildTools")
			local script = tools and tools:FindFirstChild("FlightHandler")
			return script and require(script) or nil
		end)
		cachedMod = ok and mod or nil
		return cachedMod
	end
end

local function getFlightModule()
	local ok, mod = pcall(function()
		return require(ReplicatedStorage:WaitForChild("BuildTools"):WaitForChild("FlightHandler"):WaitForChild("Flight"))
	end)
	return ok and mod or nil
end

local function getClientReplicator()
	local ok, mod = pcall(function()
		return require(ReplicatedStorage:WaitForChild("MovementReplicator"):WaitForChild("ClientReplicator"))
	end)
	return ok and mod or nil
end

local FLIGHT_ANIM_PRESETS = {
	["Default (PS Flight)"] = {
		Idle = "rbxassetid://136794638371392",
		Forward = "rbxassetid://123530723275671",
		ActionPriority = false,
	},
	["JumperV2 Fly (121480079324172)"] = {
		Idle = "rbxassetid://136794638371392",
		Forward = "rbxassetid://121480079324172",
		ActionPriority = true,
	},
}

local INVIS_ANIM_ID = "rbxassetid://83555998356899"

-- Every value the Configs tab saves lives in this table. Keys without a control (themeHex, the four key binds) are saved too.
local state = {
	-- Movement: dashes
	allClientNoCooldown = false,
	infDashes = {}, -- "No Cooldowns" multi-select; drives allClientNoCooldown, noWallRunCooldown and the four inf* flags
	infSideDash = false,
	infBackDash = false,
	infFrontDash = false,
	infEvasive = false,
	dashCooldownOverride = false,
	dashCooldownValue = 0.35,
	noWallRunCooldown = false,
	noJumpFatigue = false,

	-- Movement: velocity multiplier
	velMultEnabled = false,
	jsdDashParity = true,
	velMultValue = 1.0,
	velMultApply = { "Front Dash", "Side Dash", "Back Dash", "Evasive", "Ragdoll" }, -- drives the velMult* flags below
	velMultFrontDash = true,
	velMultSideDash = true,
	velMultBackDash = true,
	velMultEvasive = true,
	velMultRagdoll = true,
	velMultRagdollSeparate = false,
	velMultRagdollValue = 1.0,

	-- Movement: speed, jump, abilities
	tpWalkEnabled = false,
	tpWalkSpeed = 20, -- extra studs/s on top of normal movement
	jumpPowerEnabled = false,
	jumpPowerValue = 50,
	hasFlight = false,
	flightAnimPreset = "Default (PS Flight)",
	noclip = false,

	-- Combat
	antiStun = false,
	antiRagdoll = false,
	lockOnEnabled = false,
	autoQTE = true,
	wallComboAnywhere = false,
	stickBehind = false,
	stickAxis = "Z (behind)", -- which offset the distance slider edits
	stickX = 0, -- studs right of the target (negative = left)
	stickY = 0, -- studs above (negative = below)
	stickZ = 3.5, -- studs behind (negative = in front)
	selectedTargetName = "Nearest",
	lockTargetName = "Nearest", -- Camera Lock-On only

	-- Items
	itemEspEnabled = false,
	espWindowOpen = false,
	espSound = true,
	espSoundVolume = 1,
	espBackpack = true,
	espWinKey = "LeftAlt",
	spectateItem = false, -- no control any more; the code that reads it stays inert

	-- Visuals
	espEnabled = false,
	brightnessValue = -1, -- Lighting.Brightness chosen on the slider; -1 = follow the game's own value
	weatherChoice = "Game default",
	worldScene = "Normal",
	auraM1 = false,
	lowQuality = false,
	lowQualityFar = false, -- same clean-up, render quality left as the player has it
	noFog = false,
	noShake = false,
	noCutscene = false,
	noFovChange = false,
	noFlash = false,
	noScreenFx = false, -- master: switches the four above on, and removes post effects, letterbox bars and camera offset
	screenMemory = {}, -- what the four toggles were before the master switched them on
	fovOverride = false,
	fovValue = 70,
	timeOverride = false,
	clockTimeValue = 12,

	-- Glitches (dummy + animator)
	holdOwnership = false,
	dummyName = "M1ing Dummy",
	dummyTarget = "myself (self)",
	dummyOffset = 3, -- studs behind the target
	npcName = "None",
	animCategory = "Attacks (PS / Exclusive)",
	animAsset = "",
	animLoop = true,
	animSpeed = 1,
	slipCount = 5, -- GoofySlip burst size, any whole number >= 1
	blockCount = 10, -- Block clack burst size, any whole number >= 1
	filterSpam = false, -- incoming filter: ignore GoofySlip and rate-limit block clack per player

	-- Utility
	invisEnabled = false,
	invisDepth = 45,
	invisShowTopLeftUI = true,
	ignoreInCombatReset = true,
	instantRespawn = false,
	instantRespawnInPlace = true,
	voidRespawnY = -60,
	fpsUnlock = false,
	fpsCap = 240,
	choppyRate = 6, -- pose changes per second

	-- Hub
	uiW = 460, -- hub window size
	uiH = 410,
	blockNotifs = true,
	keyHide = "K",
	keyInvis = "I",
	keyRespawn = "", -- unbound by default
	keyInstantRespawn = "Equals",
	themeHex = "B43CFF", -- ESP window theme (R=180 G=60 B=255 is the colour of the original JSD ESP window)
}


-- If the game's own setting already turns something off, the matching hub toggle starts on.
state.noShake = LocalPlayer:GetAttribute("Camera_Shake") == 0
state.noCutscene = LocalPlayer:GetAttribute("Cutscenes") == false

-- Tracking state
local safeGroundedCFrame = nil
local noclipOrigCollide = {}
local espInstances = {}
local itemEspInstances = {}
local lastVoidRespawn = 0
local voidResetting = false

-- Velocity multiplier tracking
local activeDashKind = nil
local activeDashExpireAt = 0
local scaledVelMap = setmetatable({}, { __mode = "k" })
local wasRagdolledForVel = false
local lastNonRagdollVel = Vector3.zero
local lastRagdollImpulseAt = 0

-- Invisibility tracking
local invisTrack = nil
local invisTrackChar = nil
local invisTrackAnimator = nil
local invisOrigTrans = {}
local invisRenderBound = false
local invisGhostModel = nil
local invisGhostMirrorTracks = {}
local invisRagdollHiding = false
local invisSurfaceCF = nil
local invisPreRagdollAntiFling = nil
local invisHudGui = nil
local invisHudButton = nil
local invisHudStatus = nil
local invisRayfieldToggle = nil

local origLighting = {
	ClockTime = Lighting.ClockTime,
}

local hookedDashObj = nil
local hookedWallRunObj = nil
local hookedCombatObj = nil
local hookedVaultObj = nil
local hookedFlightModule = false
local hookedQuicktime = false
local lastFlightObj = nil
local lastFlightIdleState = nil
local CD_TRACK = { lastByGroup = {}, lastAny = 0 }
-- Interval at or below this means uncapped: cooldowns and dash locks are cleared every Heartbeat.
local DASH_CD_UNTHROTTLED = 0.01

-- Teardown bookkeeping used by the Destroy GUI button.
local SCRIPT_DESTROYED = false
local TRACKED_CONNS = {}
local HOOK_UNDO = {}
local function track(conn)
	TRACKED_CONNS[#TRACKED_CONNS + 1] = conn
	return conn
end
local statBackup = { jp = nil }
local CFG_MGR = {
	folder = "JumpShowdownHubConfigs",
	autoloadFile = "JumpShowdownHubConfigs/_autoload.txt",
	configName = "default",
	selectedConfig = nil,
	bindings = {},
	controls = {},
}


local function getNearestLivingRoot(maxRange, frontOnly)
	local myChar = LocalPlayer.Character
	local myRoot = myChar and myChar:FindFirstChild("HumanoidRootPart")
	if not myRoot then
		return nil, nil
	end
	local bestRoot, bestModel = nil, nil
	local bestDist = maxRange or math.huge
	local look = myRoot.CFrame.LookVector

	local function considerModel(m)
		if not m or m == myChar or m.Name == "JSHubInvisGhost" then
			return
		end
		local r = m:FindFirstChild("HumanoidRootPart") or m.PrimaryPart or m:FindFirstChild("Torso")
		local h = m:FindFirstChildOfClass("Humanoid")
		if r and h and h.Health > 0 then
			local offset = r.Position - myRoot.Position
			local d = offset.Magnitude
			if d < bestDist then
				if not frontOnly or (d > 0.01 and look:Dot(offset.Unit) > 0.25) then
					bestDist = d
					bestRoot = r
					bestModel = m
				end
			end
		end
	end

	for _, p in ipairs(Players:GetPlayers()) do
		if p ~= LocalPlayer and p.Character then
			considerModel(p.Character)
		end
	end
	local modelsFolder = workspace:FindFirstChild("Models")
	if modelsFolder then
		for _, m in ipairs(modelsFolder:GetChildren()) do
			considerModel(m)
		end
	end
	for _, c in ipairs(workspace:GetChildren()) do
		if c:IsA("Model") and c:FindFirstChildOfClass("Humanoid") then
			considerModel(c)
		end
	end
	return bestRoot, bestModel
end

local function getTargetPlayer(maxRange, frontOnly, selection)
	selection = selection or state.selectedTargetName
	local myChar = LocalPlayer.Character
	local myRoot = myChar and myChar:FindFirstChild("HumanoidRootPart")
	if not myRoot then
		return nil, nil, nil
	end

	if not frontOnly and selection == "Closest Dummy" then
		local bestModel, bestRoot, bestDist = nil, nil, maxRange or math.huge
		local models = workspace:FindFirstChild("Models")
		for _, m in ipairs(models and models:GetChildren() or {}) do
			local r = m:FindFirstChild("HumanoidRootPart")
			local h = m:FindFirstChildOfClass("Humanoid")
			if r and h and h.Health > 0 and m.Name:find("Dummy") and not Players:GetPlayerFromCharacter(m) then
				local d = (r.Position - myRoot.Position).Magnitude
				if d < bestDist then
					bestModel, bestRoot, bestDist = m, r, d
				end
			end
		end
		-- No fallback: a dummy selection must never turn into a player.
		return nil, bestModel, bestRoot
	end

	if not frontOnly and selection and selection ~= "Nearest" then
		local chosen = Players:FindFirstChild(selection)
		if chosen and chosen ~= LocalPlayer and chosen.Character then
			local cRoot = chosen.Character:FindFirstChild("HumanoidRootPart")
			local cHum = chosen.Character:FindFirstChildOfClass("Humanoid")
			if cRoot and cHum and cHum.Health > 0 then
				if not maxRange or (cRoot.Position - myRoot.Position).Magnitude <= maxRange then
					return chosen, chosen.Character, cRoot
				end
			end
		end
	end

	local bestPlayer, bestChar, bestRoot = nil, nil, nil
	local bestDist = maxRange or math.huge
	local look = myRoot.CFrame.LookVector

	for _, p in ipairs(Players:GetPlayers()) do
		if p ~= LocalPlayer and p.Character then
			local pRoot = p.Character:FindFirstChild("HumanoidRootPart")
			local pHum = p.Character:FindFirstChildOfClass("Humanoid")
			if pRoot and pHum and pHum.Health > 0 then
				local offset = pRoot.Position - myRoot.Position
				local d = offset.Magnitude
				if d < bestDist then
					if not frontOnly or (d > 0.01 and look:Dot(offset.Unit) > 0.25) then
						bestDist = d
						bestPlayer = p
						bestChar = p.Character
						bestRoot = pRoot
					end
				end
			end
		end
	end

	return bestPlayer, bestChar, bestRoot
end

-- Camera Lock-On: hard snap after every game camera step. The game's LockOn is not used, so no rings and no smoothing.
do
	local BIND = "JSHubCamLock"
	local heldRoot, heldSelection = nil, nil

	local function stripRings(root)
		local fx = root and root:FindFirstChild("LockOn")
		if fx and fx:IsA("BillboardGui") then
			fx:Destroy()
		end
	end

	local function isHeldValid(selection)
		if not heldRoot or heldSelection ~= selection or not heldRoot:IsDescendantOf(workspace) then
			return false
		end
		local hum = heldRoot.Parent:FindFirstChildOfClass("Humanoid")
		return hum ~= nil and hum.Health > 0
	end

	local function acquire(selection)
		local _, model, root = getTargetPlayer(nil, false, selection)
		if selection ~= "Nearest" and selection ~= "Closest Dummy" then
			-- A named player is held or nothing: never jump to someone else while they respawn.
			local chosen = Players:FindFirstChild(selection)
			if not chosen or chosen.Character ~= model then
				return nil
			end
		end
		return root
	end

	RunService:UnbindFromRenderStep(BIND)
	RunService:BindToRenderStep(BIND, Enum.RenderPriority.Last.Value + 1, function()
		if SCRIPT_DESTROYED or not state.lockOnEnabled then
			heldRoot = nil
			return
		end
		local plr = getPlayerModule()
		local character = plr and plr.Character
		local combat = character and character.Combat
		local gameLock = combat and combat.LockOn
		if gameLock and gameLock.lock_on then
			local old = gameLock.lock_on_target
			pcall(gameLock.reset_lock_on, gameLock)
			stripRings(old)
		end

		local selection = state.lockTargetName
		if not isHeldValid(selection) then
			heldRoot, heldSelection = acquire(selection), selection
		end
		local cam = workspace.CurrentCamera
		local myHum = character and character.Humanoid
		if not (heldRoot and cam and myHum and myHum.Health > 0) then
			return
		end
		stripRings(heldRoot)
		if cam.CameraType == Enum.CameraType.Scriptable or LocalPlayer:GetAttribute("InCameraAnimation")
			or heldRoot:GetAttribute("CantLockOn") then
			return
		end

		local camPos = cam.CFrame.Position
		local offset = heldRoot.Position - camPos
		-- Straight up or down has no stable yaw.
		if offset.Magnitude < 0.5 or math.abs(offset.Unit.Y) > 0.995 then
			return
		end
		-- Aiming from the camera's own position keeps the shiftlock shoulder offset, so screen centre lands on the target.
		cam.CFrame = CFrame.lookAt(camPos, heldRoot.Position)

		if character.InShiftlock and character:ConditionsToShiftlockRoot() and not combat:GetState("Grabbed") then
			local myRoot = character.RootPart
			local flat = Vector3.new(heldRoot.Position.X, myRoot.Position.Y, heldRoot.Position.Z)
			if (flat - myRoot.Position).Magnitude > 0.5 then
				myRoot.CFrame = CFrame.lookAt(myRoot.Position, flat)
			end
		end
	end)
end

local function isLocalRagdolled(char, hum, combat)
	if combat and combat.GetState then
		local ok, val = pcall(function()
			return combat:GetState("Ragdolled")
		end)
		if ok and val then
			return true
		end
	end
	if hum then
		if hum:GetAttribute("Ragdoll") then
			return true
		end
		if hum:GetState() == Enum.HumanoidStateType.Physics then
			return true
		end
	end
	local rep = LocalPlayer:FindFirstChild("Replicator")
	if rep and rep:GetAttribute("Ragdoll") then
		return true
	end
	if char then
		local rc = char:FindFirstChild("RagdollComponents")
		local rw = rc and rc:FindFirstChild("RagdollWeld")
		if rw and rw.Enabled then
			return true
		end
	end
	return false
end

local function clearInCombatState()
	local combat = getCombat()
	if combat then
		if combat.ResetStack and combat.ResetStack.Reset then
			pcall(function()
				combat.ResetStack:Reset()
			end)
		end
		if combat.AttributeValues then
			pcall(function()
				combat.AttributeValues:SetAttribute("InCombat", false)
			end)
		end
	end
end

local function triggerReset()
	if state.ignoreInCombatReset then
		clearInCombatState()
	end

	local oldChar = LocalPlayer.Character
	local plr = getPlayerModule()
	local firedRemote = false

	if plr and plr.Remotes and plr.Remotes:FindFirstChild("OnPlayerTryReset") then
		plr.Remotes.OnPlayerTryReset:FireServer()
		firedRemote = true
	else
		local remote = ReplicatedStorage:FindFirstChild("PlayerRemotes")
			and ReplicatedStorage.PlayerRemotes:FindFirstChild("OnPlayerTryReset")
		if remote then
			remote:FireServer()
			firedRemote = true
		end
	end

	if state.ignoreInCombatReset and firedRemote then
		task.delay(0.4, function()
			if LocalPlayer.Character == oldChar and oldChar and oldChar.Parent then
				local hum = oldChar:FindFirstChildOfClass("Humanoid")
				if hum and hum.Health > 0 then
					pcall(function()
						hum:SetStateEnabled(Enum.HumanoidStateType.Dead, true)
					end)
					hum.Health = 0
				end
			end
		end)
		return
	end

	if not firedRemote then
		local hum = oldChar and oldChar:FindFirstChildOfClass("Humanoid")
		if hum then
			pcall(function()
				hum:SetStateEnabled(Enum.HumanoidStateType.Dead, true)
			end)
			hum.Health = 0
		end
	end
end

local function isAnyVelMultOverOne()
	if not state.velMultEnabled then
		return false
	end
	if state.velMultValue > 1 then
		return true
	end
	if state.velMultRagdoll and state.velMultRagdollSeparate and state.velMultRagdollValue > 1 then
		return true
	end
	return false
end

local function getCurrentCharacterName()
	local combat = getCombat()
	if combat and type(combat.CurrentCharacter) == "string" and combat.CurrentCharacter ~= "" then
		return combat.CurrentCharacter
	end
	local attr = LocalPlayer:GetAttribute("CurrentCharacter")
	if type(attr) == "string" and attr ~= "" then
		return attr
	end
	local char = LocalPlayer.Character
	local cAttr = char and char:GetAttribute("Character")
	if type(cAttr) == "string" and cAttr ~= "" then
		return cAttr
	end
	return "Gojo"
end

local function triggerVoidRespawnLegacy()
	if voidResetting then
		return
	end
	local char = LocalPlayer.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if not char or not root then
		return
	end

	voidResetting = true
	if state.ignoreInCombatReset then
		clearInCombatState()
	end

	local prevAntiFling = LocalPlayer:GetAttribute("AntiFling_Immunity")
	LocalPlayer:SetAttribute("AntiFling_Immunity", true)

	local oldChar = char
	local origCF = root.CFrame
	local cam = workspace.CurrentCamera
	local origCamType = cam and cam.CameraType or nil
	local origCamCF = cam and cam.CFrame or nil
	local targetVoidY = math.min(-10050, (workspace.FallenPartsDestroyHeight or -10000) - 50)
	local triedRemote = false
	local startedAt = os.clock()
	local conn

	local function pushToVoid()
		if not oldChar.Parent or LocalPlayer.Character ~= oldChar then
			return
		end
		if cam and origCamCF then
			cam.CameraType = Enum.CameraType.Scriptable
			cam.CFrame = origCamCF
		end
		local r = oldChar:FindFirstChild("HumanoidRootPart")
		local voidCF = CFrame.new(origCF.Position.X, targetVoidY, origCF.Position.Z)
		local rep = getClientReplicator()
		local myRep = rep and rep.my_replicators and rep.my_replicators[LocalPlayer]
		if myRep and myRep.write_replicate_buffer then
			pcall(function()
				local pkt = myRep:write_replicate_buffer(voidCF, Vector3.new(0, -250, 0))
				local rem = ReplicatedStorage:FindFirstChild("MovementReplicator")
					and ReplicatedStorage.MovementReplicator:FindFirstChild("Remotes")
					and ReplicatedStorage.MovementReplicator.Remotes:FindFirstChild("ReplicateFromClient")
				if rem and pkt and pkt.buffer then
					rem:FireServer(pkt.buffer)
				end
			end)
		end
		if r then
			r.AssemblyLinearVelocity = Vector3.new(0, -250, 0)
			r.AssemblyAngularVelocity = Vector3.zero
			oldChar:PivotTo(voidCF)
		end
		if not triedRemote and os.clock() - startedAt > 0.2 then
			triedRemote = true
			local plr = getPlayerModule()
			if plr and plr.Remotes and plr.Remotes:FindFirstChild("OnPlayerTryReset") then
				pcall(function()
					plr.Remotes.OnPlayerTryReset:FireServer()
				end)
			end
		end
	end

	pushToVoid()
	conn = RunService.Heartbeat:Connect(function()
		local timedOut = os.clock() - startedAt > 1.35
		if LocalPlayer.Character ~= oldChar or not oldChar.Parent or timedOut then
			if conn then
				conn:Disconnect()
				conn = nil
			end
			if timedOut and LocalPlayer.Character == oldChar and oldChar.Parent then
				local r = oldChar:FindFirstChild("HumanoidRootPart")
				if r then
					r.AssemblyLinearVelocity = Vector3.zero
					oldChar:PivotTo(origCF)
				end
			end
			if cam and origCamType then
				cam.CameraType = origCamType
			end
			if not state.invisEnabled and not isAnyVelMultOverOne() then
				LocalPlayer:SetAttribute("AntiFling_Immunity", prevAntiFling)
			end
			voidResetting = false
			return
		end
		pushToVoid()
	end)
end

local function triggerInstantRespawn(allowFallbackVoid)
	if voidResetting then
		return
	end
	if state.ignoreInCombatReset then
		clearInCombatState()
	end

	local oldChar = LocalPlayer.Character
	local oldRoot = oldChar and oldChar:FindFirstChild("HumanoidRootPart")
	local savedCF = nil
	if oldRoot then
		if oldRoot.Position.Y > state.voidRespawnY then
			savedCF = oldRoot.CFrame
		elseif safeGroundedCFrame then
			savedCF = safeGroundedCFrame
		end
	elseif safeGroundedCFrame then
		savedCF = safeGroundedCFrame
	end

	local switchRemote = ReplicatedStorage:FindFirstChild("Remotes")
		and ReplicatedStorage.Remotes:FindFirstChild("Combat")
		and ReplicatedStorage.Remotes.Combat:FindFirstChild("SwitchCharacter")
	if not switchRemote then
		if allowFallbackVoid ~= false then
			triggerVoidRespawnLegacy()
		end
		return
	end

	voidResetting = true
	local charName = getCurrentCharacterName()
	local info = GlobalConfig.CharacterInfo and GlobalConfig.CharacterInfo[charName]
	local iconId = info and info.IconId or 0

	local done = false
	local charConn
	charConn = LocalPlayer.CharacterAdded:Connect(function(newChar)
		if charConn then
			charConn:Disconnect()
			charConn = nil
		end
		done = true
		if state.instantRespawnInPlace and savedCF then
			local newRoot = newChar:WaitForChild("HumanoidRootPart", 4)
			if newRoot then
				task.wait()
				pcall(function()
					newChar:PivotTo(savedCF)
					newRoot.AssemblyLinearVelocity = Vector3.zero
					newRoot.AssemblyAngularVelocity = Vector3.zero
				end)
			end
		end
		voidResetting = false
	end)

	pcall(function()
		switchRemote:FireServer(charName, iconId)
	end)

	task.delay(0.85, function()
		if not done then
			if charConn then
				charConn:Disconnect()
				charConn = nil
			end
			voidResetting = false
			if allowFallbackVoid then
				triggerVoidRespawnLegacy()
			end
		end
	end)
end

local function triggerVoidRespawn()
	triggerInstantRespawn(true)
end


local function triggerWallComboInFront(allowAnywhere)
	local plr = getPlayerModule()
	local char = LocalPlayer.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if not (plr and plr.Remotes and root) then
		return false
	end

	local tRoot = getNearestLivingRoot(26, true)
	if not tRoot and allowAnywhere then
		tRoot = getNearestLivingRoot(26, false)
	end

	local pos, norm
	if tRoot then
		local dir = tRoot.Position - root.Position
		local unit = dir.Magnitude > 0.05 and dir.Unit or root.CFrame.LookVector
		pos = tRoot.Position + unit * 2.5
		norm = -unit
	else
		pos = root.Position + root.CFrame.LookVector * 5.5
		norm = -root.CFrame.LookVector
	end

	plr.Remotes.Combat.AttackInput:FireServer("Dash", true, {
		DashDirection = "Front",
		WallCombo = {
			Position = pos,
			Normal = norm,
		},
	})
	return true
end

-- Invisibility helpers (JumperV2 83555998356899 + Half-Transparent + Anti-Ragdoll Surface Lock)
local function destroyInvisGhost()
	for _, entry in ipairs(invisGhostMirrorTracks) do
		if entry.ghostTrack then
			pcall(function()
				entry.ghostTrack:Stop(0)
				entry.ghostTrack:Destroy()
			end)
		end
	end
	table.clear(invisGhostMirrorTracks)
	if invisGhostModel then
		invisGhostModel:Destroy()
		invisGhostModel = nil
	end
end

local function restoreInvisTransparency()
	for inst, orig in pairs(invisOrigTrans) do
		if inst and inst.Parent then
			pcall(function()
				inst.Transparency = orig
			end)
		end
	end
	table.clear(invisOrigTrans)
end

local function applyHalfTransparentToChar(char)
	if not char then
		return
	end
	local stand = char:FindFirstChild("JSHubStand") -- it copies your transparency itself (setStandVisible)
	for _, d in ipairs(char:GetDescendants()) do
		if stand and d:IsDescendantOf(stand) then
			continue
		end
		if d:IsA("BasePart") and d.Name ~= "HumanoidRootPart" and not d:HasTag("RagdollCollider") then
			if d.Parent and d.Parent.Name ~= "RagdollComponents" then
				if invisOrigTrans[d] == nil then
					invisOrigTrans[d] = d.Transparency
				end
				if d.Transparency < 0.5 then
					d.Transparency = 0.5
				end
			end
		elseif d:IsA("Decal") then
			if invisOrigTrans[d] == nil then
				invisOrigTrans[d] = d.Transparency
			end
			if d.Transparency < 0.5 then
				d.Transparency = 0.5
			end
		end
	end
end

local function createInvisGhostAt(char, targetCF)
	destroyInvisGhost()
	if not char or not char.Parent then
		return nil
	end

	local prevArch = char.Archivable
	char.Archivable = true
	local ok, clone = pcall(function()
		return char:Clone()
	end)
	char.Archivable = prevArch
	if not ok or not clone then
		return nil
	end

	clone.Name = "JSHubInvisGhost"
	for _, d in ipairs(clone:GetDescendants()) do
		if d:IsA("Script") or d:IsA("LocalScript") or d:IsA("ModuleScript") or d:IsA("BillboardGui") or d:IsA("Highlight") then
			d:Destroy()
		elseif d:IsA("BasePart") then
			d.CanCollide = false
			d.CanTouch = false
			d.CanQuery = false
			d.Massless = true
			if d.Name == "HumanoidRootPart" then
				d.Anchored = true
				d.Transparency = 1
			else
				if d.Transparency < 0.5 then
					d.Transparency = 0.5
				end
			end
		elseif d:IsA("Decal") then
			if d.Transparency < 0.5 then
				d.Transparency = 0.5
			end
		elseif d:IsA("BallSocketConstraint") or (d:IsA("Weld") and d.Name == "RagdollWeld") then
			d.Enabled = false
		elseif d:IsA("Motor6D") then
			d.Enabled = true
		elseif d:IsA("Humanoid") then
			d.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
			d.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
			d.PlatformStand = true
		end
	end

	clone:PivotTo(targetCF)
	clone.Parent = workspace
	invisGhostModel = clone
	return clone
end

local function ensureInvisTrack(char)
	if not char then
		return nil
	end
	local hum = char:FindFirstChildOfClass("Humanoid")
	local animator = hum and hum:FindFirstChildOfClass("Animator")
	if not animator then
		return nil
	end
	if invisTrack and invisTrackChar == char and invisTrackAnimator == animator and animator.Parent == hum and hum.Parent == char then
		return invisTrack
	end
	if invisTrack then
		pcall(function()
			invisTrack:Stop(0)
			invisTrack:Destroy()
		end)
		invisTrack = nil
		invisTrackChar = nil
		invisTrackAnimator = nil
	end
	local animObj = Instance.new("Animation")
	animObj.Name = "JSHubInvisAnim"
	animObj.AnimationId = INVIS_ANIM_ID
	local ok, track = pcall(function()
		return animator:LoadAnimation(animObj)
	end)
	animObj:Destroy()
	if ok and track then
		track.Priority = Enum.AnimationPriority.Action4
		track.Looped = true
		invisTrack = track
		invisTrackChar = char
		invisTrackAnimator = animator
		return track
	end
	return nil
end

local function updateInvisHUDVisual()
	if not invisHudGui or not invisHudButton or not invisHudStatus then
		return
	end
	invisHudGui.Enabled = state.invisShowTopLeftUI
	if state.invisEnabled then
		invisHudButton.BackgroundColor3 = Color3.fromRGB(22, 48, 42)
		invisHudStatus.Text = "INVISIBILITY: ON"
		invisHudStatus.TextColor3 = Color3.fromRGB(85, 255, 175)
	else
		invisHudButton.BackgroundColor3 = Color3.fromRGB(28, 30, 38)
		invisHudStatus.Text = "INVISIBILITY: OFF"
		invisHudStatus.TextColor3 = Color3.fromRGB(215, 220, 230)
	end
end

local function setInvisibilityEnabled(enabled, fromToggle)
	state.invisEnabled = enabled
	updateInvisHUDVisual()

	if not fromToggle and invisRayfieldToggle and invisRayfieldToggle.Set then
		pcall(function()
			invisRayfieldToggle:Set(enabled)
		end)
	end

	local char = LocalPlayer.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = char and char:FindFirstChild("HumanoidRootPart")

	if enabled then
		invisPreRagdollAntiFling = LocalPlayer:GetAttribute("AntiFling_Immunity")
		LocalPlayer:SetAttribute("AntiFling_Immunity", true)
		if char then
			applyHalfTransparentToChar(char)
		end
		if not invisRenderBound then
			invisRenderBound = true
			-- Priority 0 (First) runs BEFORE Shiftlock & Camera RenderStep so Shift-Lock OFF never reads underground Head
			RunService:BindToRenderStep("JSHubInvisPreRender", Enum.RenderPriority.First.Value, function()
				if not state.invisEnabled then
					return
				end
				if not invisRagdollHiding and invisTrack and invisTrack.IsPlaying then
					invisTrack:Stop(0)
				end
				local curChar = LocalPlayer.Character
				if curChar then
					applyHalfTransparentToChar(curChar)
				end
			end)
		end
	else
		if invisRenderBound then
			invisRenderBound = false
			pcall(function()
				RunService:UnbindFromRenderStep("JSHubInvisPreRender")
			end)
		end
		if invisTrack then
			pcall(function()
				invisTrack:Stop(0)
				invisTrack:Destroy()
			end)
			invisTrack = nil
			invisTrackChar = nil
			invisTrackAnimator = nil
		end
		if invisRagdollHiding and char and root and invisSurfaceCF then
			root.AssemblyLinearVelocity = Vector3.zero
			root.AssemblyAngularVelocity = Vector3.zero
			char:PivotTo(invisSurfaceCF)
		end
		invisRagdollHiding = false
		invisSurfaceCF = nil
		destroyInvisGhost()
		restoreInvisTransparency()
		if hum and workspace.CurrentCamera and not state.spectateItem then
			workspace.CurrentCamera.CameraSubject = hum
		end
		if not isAnyVelMultOverOne() then
			LocalPlayer:SetAttribute("AntiFling_Immunity", invisPreRagdollAntiFling)
		end
	end
end

local function createTopLeftInvisHUD()
	if invisHudGui and invisHudGui.Parent then
		return
	end
	local parentGui = (gethui and gethui()) or CoreGui or PlayerGui
	local sg = Instance.new("ScreenGui")
	sg.Name = "JSHubInvisHUD"
	sg.ResetOnSpawn = false
	sg.IgnoreGuiInset = false
	sg.DisplayOrder = 100
	sg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	local okParent = pcall(function()
		sg.Parent = parentGui
	end)
	if not okParent or not sg.Parent then
		sg.Parent = PlayerGui
	end

	local btn = Instance.new("TextButton")
	btn.Name = "InvisPill"
	btn.Position = UDim2.fromOffset(14, 12)
	btn.Size = UDim2.fromOffset(172, 34)
	btn.BackgroundColor3 = Color3.fromRGB(28, 30, 38)
	btn.BackgroundTransparency = 0.15
	btn.BorderSizePixel = 0
	btn.AutoButtonColor = true
	btn.Modal = false
	btn.Selectable = false
	btn.Text = ""
	btn.Parent = sg

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = btn

	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 1.2
	stroke.Color = Color3.fromRGB(90, 105, 130)
	stroke.Transparency = 0.35
	stroke.Parent = btn

	local lbl = Instance.new("TextLabel")
	lbl.Size = UDim2.fromScale(1, 1)
	lbl.BackgroundTransparency = 1
	lbl.Font = Enum.Font.GothamBold
	lbl.TextSize = 13
	lbl.Text = "INVISIBILITY: OFF"
	lbl.TextColor3 = Color3.fromRGB(215, 220, 230)
	lbl.Selectable = false
	lbl.Parent = btn

	track(btn.MouseButton1Click:Connect(function()
		setInvisibilityEnabled(not state.invisEnabled, false)
	end))

	invisHudGui = sg
	invisHudButton = btn
	invisHudStatus = lbl
	updateInvisHUDVisual()
end

createTopLeftInvisHUD()

local function restoreNoclip()
	for part, canCol in pairs(noclipOrigCollide) do
		if part and part.Parent then
			part.CanCollide = canCol
		end
	end
	table.clear(noclipOrigCollide)
end

local function clearESP()
	for _, entry in pairs(espInstances) do
		if entry.highlight then
			entry.highlight:Destroy()
		end
		if entry.billboard then
			entry.billboard:Destroy()
		end
	end
	table.clear(espInstances)
end

local function updateESP()
	if not state.espEnabled then
		clearESP()
		return
	end
	local myChar = LocalPlayer.Character
	local myRoot = myChar and myChar:FindFirstChild("HumanoidRootPart")

	for p, entry in pairs(espInstances) do
		if not p.Parent or not p.Character or not p.Character.Parent then
			if entry.highlight then
				entry.highlight:Destroy()
			end
			if entry.billboard then
				entry.billboard:Destroy()
			end
			espInstances[p] = nil
		end
	end

	for _, p in ipairs(Players:GetPlayers()) do
		if p ~= LocalPlayer and p.Character then
			local char = p.Character
			local root = char:FindFirstChild("HumanoidRootPart")
			local head = char:FindFirstChild("Head")
			local hum = char:FindFirstChildOfClass("Humanoid")
			if root and head and hum then
				local entry = espInstances[p]
				if not entry or entry.char ~= char then
					if entry then
						if entry.highlight then
							entry.highlight:Destroy()
						end
						if entry.billboard then
							entry.billboard:Destroy()
						end
					end
					local hl = Instance.new("Highlight")
					hl.Name = "JSHubESP"
					hl.FillColor = Color3.fromRGB(255, 70, 70)
					hl.OutlineColor = Color3.fromRGB(255, 255, 255)
					hl.FillTransparency = 0.65
					hl.OutlineTransparency = 0.1
					hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
					hl.Adornee = char
					hl.Parent = char

					local bb = Instance.new("BillboardGui")
					bb.Name = "JSHubESPInfo"
					bb.Size = UDim2.fromOffset(180, 46)
					bb.StudsOffset = Vector3.new(0, 3.2, 0)
					bb.AlwaysOnTop = true
					bb.Adornee = head
					bb.Parent = head

					local lbl = Instance.new("TextLabel")
					lbl.Size = UDim2.fromScale(1, 1)
					lbl.BackgroundTransparency = 1
					lbl.TextColor3 = Color3.fromRGB(255, 255, 255)
					lbl.TextStrokeTransparency = 0.2
					lbl.Font = Enum.Font.GothamBold
					lbl.TextSize = 13
					lbl.TextYAlignment = Enum.TextYAlignment.Center
					lbl.Parent = bb

					entry = { char = char, highlight = hl, billboard = bb, label = lbl }
					espInstances[p] = entry
				end
				local dist = myRoot and math.floor((root.Position - myRoot.Position).Magnitude) or 0
				local rep = p:FindFirstChild("Replication")
				local charName = rep and rep:GetAttribute("CurrentCharacter") or "?"
				entry.label.Text = string.format(
					"%s [%s]\nHP: %d/%d | %dm",
					p.DisplayName,
					tostring(charName),
					math.floor(hum.Health),
					math.floor(hum.MaxHealth),
					dist
				)
			end
		end
	end
end

-- Item helpers (workspace.Visuals spawned Tools)
local function getSpawnedItems()
	local items = {}
	local visuals = workspace:FindFirstChild("Visuals")
	if visuals then
		for _, child in ipairs(visuals:GetChildren()) do
			if child:IsA("Tool") then
				local part = child:FindFirstChild("Handle") or child:FindFirstChildWhichIsA("BasePart")
				if part then
					table.insert(items, { tool = child, part = part })
				end
			end
		end
	end
	for _, child in ipairs(workspace:GetChildren()) do
		if child:IsA("Tool") then
			local part = child:FindFirstChild("Handle") or child:FindFirstChildWhichIsA("BasePart")
			if part then
				table.insert(items, { tool = child, part = part })
			end
		end
	end
	return items
end

-- Item colours. Provenance: read from the live "Autofind" list of the JSD ESP window (JSDItemESP_GUI) in this game.
-- True Meeseeks Box, Boogie Bomb, Impulse Grenade and Grenade are in the game's item list but not in that window,
-- so they use the fallback colour until you give me theirs.
local ITEM_COLORS = {
	["Stand Arrow"] = Color3.fromRGB(0, 220, 80),
	["Temp V"] = Color3.fromRGB(160, 50, 255),
	["Helmet of Peace"] = Color3.fromRGB(160, 160, 160),
	["Railgun"] = Color3.fromRGB(100, 220, 255),
	["Death Note"] = Color3.fromRGB(255, 50, 50),
	["Magic Rod"] = Color3.fromRGB(255, 80, 80),
	["Molly Hammer"] = Color3.fromRGB(255, 105, 180),
	["Daybreak"] = Color3.fromRGB(255, 220, 0),
	["C4"] = Color3.fromRGB(255, 140, 0),
	["Frisbee"] = Color3.fromRGB(0, 210, 170),
	["Heavy Rifle"] = Color3.fromRGB(180, 180, 60),
	["Meeseeks Box"] = Color3.fromRGB(100, 200, 255),
	["Cursed Technique Scroll"] = Color3.fromRGB(255, 80, 80),
}
local ITEM_COLOR_FALLBACK = Color3.fromRGB(210, 170, 255)

-- Priority read from the JSD ESP dropdown order (rows there sort by priority * 1000 + index).
local ITEM_PRIORITY = {
	["Stand Arrow"] = 1, ["Temp V"] = 2, ["Helmet of Peace"] = 3, ["Railgun"] = 4, ["Death Note"] = 5,
	["Magic Rod"] = 6, ["Molly Hammer"] = 7, ["Daybreak"] = 8, ["C4"] = 10, ["Frisbee"] = 11,
	["Heavy Rifle"] = 12, ["Meeseeks Box"] = 13, ["Cursed Technique Scroll"] = 14,
}

local function getItemColor(name)
	return ITEM_COLORS[name] or ITEM_COLOR_FALLBACK
end

local function clearItemESP()
	for key, entry in pairs(itemEspInstances) do
		entry.billboard:Destroy()
		itemEspInstances[key] = nil
	end
end

-- Billboard values (220x40, offset 2.5, 10000 studs, GothamBold 14) were read from the JSD ESP labels in game.
local function itemBillboard(key, adornee, text, color, offset)
	local entry = itemEspInstances[key]
	if entry and (entry.adornee ~= adornee or not entry.billboard.Parent) then
		entry.billboard:Destroy()
		entry = nil
	end
	if not entry then
		local bb = Instance.new("BillboardGui")
		bb.Name = "JSHubItemInfo"
		bb.Size = UDim2.fromOffset(220, 40)
		bb.StudsOffset = Vector3.new(0, offset, 0)
		bb.AlwaysOnTop = true
		bb.MaxDistance = 10000
		bb.Adornee = adornee
		bb.Parent = adornee
		local lbl = Instance.new("TextLabel")
		lbl.Size = UDim2.fromScale(1, 1)
		lbl.BackgroundTransparency = 1
		lbl.TextStrokeTransparency = 0
		lbl.Font = Enum.Font.GothamBold
		lbl.TextSize = 14
		lbl.Parent = bb
		entry = { billboard = bb, label = lbl, adornee = adornee }
		itemEspInstances[key] = entry
	end
	entry.label.Text = text
	-- The rainbow loop owns the scroll's colour.
	if text ~= "Cursed Technique Scroll" then
		entry.label.TextColor3 = color
	end
end

local function updateItemESP()
	if not state.itemEspEnabled then
		clearItemESP()
		return
	end
	local active = {}
	for _, info in ipairs(getSpawnedItems()) do
		active[info.tool] = true
		itemBillboard(info.tool, info.part, info.tool.Name, getItemColor(info.tool.Name), 2.5)
	end
	-- Items other players carry, shown over their head.
	if state.espBackpack then
		for _, p in ipairs(Players:GetPlayers()) do
			local char = p ~= LocalPlayer and p.Character
			local head = char and char:FindFirstChild("Head")
			if head then
				local names = {}
				for _, holder in ipairs({ p:FindFirstChildOfClass("Backpack") or char, char }) do
					for _, tool in ipairs(holder:GetChildren()) do
						if tool:IsA("Tool") and ITEM_PRIORITY[tool.Name] and not table.find(names, tool.Name) then
							names[#names + 1] = tool.Name
						end
					end
				end
				if #names > 0 then
					table.sort(names, function(a, b)
						return ITEM_PRIORITY[a] < ITEM_PRIORITY[b]
					end)
					active[p] = true
					itemBillboard(p, head, table.concat(names, ", "), getItemColor(names[1]), 3.5)
				end
			end
		end
	end
	for key, entry in pairs(itemEspInstances) do
		if not active[key] then
			entry.billboard:Destroy()
			itemEspInstances[key] = nil
		end
	end
end

-- Rainbow Cursed Technique Scroll: a highlight on the world item, its ESP label and its window row dot.
local RAINBOW = { dots = setmetatable({}, { __mode = "k" }), glows = {} }
do
	function RAINBOW.clear()
		for tool, hl in pairs(RAINBOW.glows) do
			hl:Destroy()
			RAINBOW.glows[tool] = nil
		end
	end
	track(RunService.Heartbeat:Connect(function()
		if SCRIPT_DESTROYED then
			return
		end
		local color = Color3.fromHSV(os.clock() * 0.4 % 1, 0.9, 1)
		local live = {}
		for _, info in ipairs(getSpawnedItems()) do
			local tool = info.tool
			if tool.Name == "Cursed Technique Scroll" then
				live[tool] = true
				local hl = RAINBOW.glows[tool]
				if not hl or hl.Parent ~= tool then
					hl = Instance.new("Highlight")
					hl.Name = "JSHubScrollRainbow"
					hl.FillTransparency = 0.35
					hl.Adornee = tool
					hl.Parent = tool
					RAINBOW.glows[tool] = hl
				end
				hl.FillColor, hl.OutlineColor = color, color
				hl.DepthMode = state.itemEspEnabled and Enum.HighlightDepthMode.AlwaysOnTop or Enum.HighlightDepthMode.Occluded
				local entry = itemEspInstances[tool]
				if entry then
					entry.label.TextColor3 = color
				end
			end
		end
		for tool, hl in pairs(RAINBOW.glows) do
			if not live[tool] then
				hl:Destroy()
				RAINBOW.glows[tool] = nil
			end
		end
		for dot in pairs(RAINBOW.dots) do
			dot.BackgroundColor3 = color
		end
	end))
	HOOK_UNDO[#HOOK_UNDO + 1] = RAINBOW.clear
end

-- PS Flight animation patching & hover synchronization (never mutates frozen Flight module table)
local function applyFlightAnimToInstance(flightObj)
	local preset = FLIGHT_ANIM_PRESETS[state.flightAnimPreset] or FLIGHT_ANIM_PRESETS["Default (PS Flight)"]
	local flightScript = ReplicatedStorage:FindFirstChild("BuildTools")
		and ReplicatedStorage.BuildTools:FindFirstChild("FlightHandler")
		and ReplicatedStorage.BuildTools.FlightHandler:FindFirstChild("Flight")

	if flightScript then
		local idleAnim = flightScript:FindFirstChild("Idle")
		local fwdAnim = flightScript:FindFirstChild("Forward")
		if idleAnim and idleAnim:IsA("Animation") then
			idleAnim.AnimationId = preset.Idle
		end
		if fwdAnim and fwdAnim:IsA("Animation") then
			fwdAnim.AnimationId = preset.Forward
		end
	end

	if flightObj and flightObj.active and flightObj.animator and flightScript then
		local idleAnim = flightScript:FindFirstChild("Idle")
		local fwdAnim = flightScript:FindFirstChild("Forward")
		if type(flightObj.animations) == "table" then
			for _, tr in pairs(flightObj.animations) do
				pcall(function()
					tr:Stop(0.1)
					tr:Destroy()
				end)
			end
			table.clear(flightObj.animations)
			if idleAnim then
				local tr = flightObj.animator:LoadAnimation(idleAnim)
				tr.Priority = Enum.AnimationPriority.Idle
				tr.Looped = true
				tr:Play()
				flightObj.animations.idle = tr
			end
			if fwdAnim then
				local tr = flightObj.animator:LoadAnimation(fwdAnim)
				if preset.ActionPriority then
					tr.Priority = Enum.AnimationPriority.Action
				end
				tr.Looped = true
				tr:Play()
				flightObj.animations.forward = tr
			end
		end
		lastFlightIdleState = nil
	end
end

local function syncFlightHoverAnimation(char, hum)
	local fh = getFlightHandler()
	local flightObj = fh and fh.flight or nil
	if not (flightObj and flightObj.active) then
		lastFlightObj = nil
		lastFlightIdleState = nil
		return
	end

	local preset = FLIGHT_ANIM_PRESETS[state.flightAnimPreset] or FLIGHT_ANIM_PRESETS["Default (PS Flight)"]
	if not FLIGHT_ANIM_PRESETS[state.flightAnimPreset] then
		state.flightAnimPreset = "Default (PS Flight)"
	end

	local anims = flightObj.animations
	local curIdleId = anims and anims.idle and anims.idle.Animation and anims.idle.Animation.AnimationId or nil
	local curFwdId = anims and anims.forward and anims.forward.Animation and anims.forward.Animation.AnimationId or nil
	if flightObj ~= lastFlightObj or curIdleId ~= preset.Idle or curFwdId ~= preset.Forward then
		lastFlightObj = flightObj
		applyFlightAnimToInstance(flightObj)
	end

	if preset.Idle ~= preset.Forward and anims then
		local isMoving = (hum and hum.MoveDirection.Magnitude > 0.05)
			or UserInputService:IsKeyDown(Enum.KeyCode.W)
			or UserInputService:IsKeyDown(Enum.KeyCode.A)
			or UserInputService:IsKeyDown(Enum.KeyCode.S)
			or UserInputService:IsKeyDown(Enum.KeyCode.D)
			or UserInputService:IsKeyDown(Enum.KeyCode.Space)
			or UserInputService:IsKeyDown(Enum.KeyCode.LeftControl)
		local isHoveringStill = not isMoving
		if isHoveringStill ~= lastFlightIdleState then
			lastFlightIdleState = isHoveringStill
			if anims.idle then
				pcall(function()
					if isHoveringStill then
						anims.idle.Priority = Enum.AnimationPriority.Action
						if not anims.idle.IsPlaying then
							anims.idle:Play(0.1)
						end
						anims.idle:AdjustWeight(1)
					else
						anims.idle.Priority = Enum.AnimationPriority.Idle
						anims.idle:AdjustWeight(0.001)
					end
				end)
			end
			if anims.forward then
				pcall(function()
					if isHoveringStill then
						anims.forward:Stop(0.1)
					else
						anims.forward.Priority = Enum.AnimationPriority.Action
						if not anims.forward.IsPlaying then
							anims.forward:Play(0.1)
						end
						anims.forward:AdjustWeight(1)
					end
				end)
			end
		end
	end
end

local function installFlightHook()
	if hookedFlightModule then
		return
	end
	hookedFlightModule = true
	local flightMod = getFlightModule()
	if flightMod and type(flightMod.enable) == "function" and not (table.isfrozen and table.isfrozen(flightMod)) then
		local origEnable = flightMod.enable
		HOOK_UNDO[#HOOK_UNDO + 1] = function() flightMod.enable = origEnable end
		pcall(function()
			flightMod.enable = function(self, ...)
				applyFlightAnimToInstance(nil)
				local res = origEnable(self, ...)
				lastFlightObj = self
				lastFlightIdleState = nil
				return res
			end
		end)
	end
end

-- Flight granted by the hub. Switching it off has to stop a flight that is already in the air, not only remove the
-- permission, and it has to work without the window (another UI may already have destroyed it).
local HUB_FLIGHT = { granted = false, original = nil }

function HUB_FLIGHT.stop()
	local char = LocalPlayer.Character
	local fh = getFlightHandler()
	if fh and fh.flight then
		pcall(function()
			fh.flight:disable()
		end)
	end
	-- The game's own FlightHandler can be a different instance from the one require() gives this script.
	if type(getgc) == "function" then
		for _, object in ipairs(getgc(true)) do
			if type(object) == "table" and rawget(object, "active") == true and rawget(object, "character") == char
				and rawget(object, "fly_connection") then
				pcall(function()
					object:disable()
				end)
			end
		end
	end
end

function HUB_FLIGHT.set(on)
	if on then
		if not HUB_FLIGHT.granted then
			HUB_FLIGHT.granted = true
			HUB_FLIGHT.original = LocalPlayer:GetAttribute("HasFlight")
		end
		LocalPlayer:SetAttribute("HasFlight", true)
	elseif HUB_FLIGHT.granted then
		HUB_FLIGHT.granted = false
		HUB_FLIGHT.stop()
		LocalPlayer:SetAttribute("HasFlight", HUB_FLIGHT.original)
	end
end

-- Anti Ragdoll leaves NoRagdoll set on the game's combat state; this clears it again.
local function restoreRagdollState()
	local combat = getCombat()
	if combat and combat.AttributeStates then
		pcall(function()
			combat.AttributeStates:SetAttribute("NoRagdoll", false)
		end)
	end
end

-- Velocity Multiplier helpers
local function getActiveMultiplierForMover(mover, isRagdolled)
	if not state.velMultEnabled then
		return nil
	end
	if isRagdolled and mover.Name ~= "FrontDash" and mover.Name ~= "Dash" then
		if not state.velMultRagdoll then
			return nil
		end
		return state.velMultRagdollSeparate and state.velMultRagdollValue or state.velMultValue
	end
	local kind = (os.clock() <= activeDashExpireAt) and activeDashKind or nil
	if kind == "Evasive" then
		return state.velMultEvasive and state.velMultValue or nil
	elseif kind == "Front" or mover.Name == "FrontDash" then
		return state.velMultFrontDash and state.velMultValue or nil
	elseif kind == "Back" then
		return state.velMultBackDash and state.velMultValue or nil
	elseif kind == "Side" or mover.Name == "Dash" then
		return state.velMultSideDash and state.velMultValue or nil
	elseif isRagdolled then
		if not state.velMultRagdoll then
			return nil
		end
		return state.velMultRagdollSeparate and state.velMultRagdollValue or state.velMultValue
	end
	return nil
end

local function scaleMoverVelocity(mover, mult, isRagdolled)
	local info = scaledVelMap[mover]
	if not info then
		local okMF, mf = pcall(function()
			return mover.MaxForce
		end)
		info = { origMaxForce = okMF and mf or nil }
		scaledVelMap[mover] = info
	end

	if mult == 0 then
		if mover:IsA("BodyVelocity") then
			if not info.lastSet or not mover.Velocity:FuzzyEq(Vector3.zero) then
				mover.Velocity = Vector3.zero
				info.lastSet = Vector3.zero
			end
		elseif mover:IsA("LinearVelocity") then
			if not info.lastSet or not mover.VectorVelocity:FuzzyEq(Vector3.zero) then
				mover.VectorVelocity = Vector3.zero
				info.lastSet = Vector3.zero
			end
		end
		return
	end

	if mult > 1 then
		local baseMF = info.origMaxForce
		if typeof(baseMF) == "Vector3" then
			local boost = math.max(1, mult)
			pcall(function()
				mover.MaxForce = Vector3.new(
					baseMF.X * boost,
					(isRagdolled and baseMF.Y == 0) and (80000 * boost) or (baseMF.Y * boost),
					baseMF.Z * boost
				)
			end)
		elseif typeof(baseMF) == "number" then
			pcall(function()
				mover.MaxForce = baseMF * mult
			end)
		end
	elseif info.origMaxForce ~= nil then
		pcall(function()
			mover.MaxForce = info.origMaxForce
		end)
	end

	if mover:IsA("BodyVelocity") then
		local cur = mover.Velocity
		if not info.lastSet or not cur:FuzzyEq(info.lastSet) or info.lastMult ~= mult then
			local base = (info.lastSet and info.lastMult and info.lastMult ~= 0 and cur:FuzzyEq(info.lastSet))
				and (info.lastBase or cur)
				or cur
			local scaled = base * mult
			info.lastBase = base
			info.lastMult = mult
			info.lastSet = scaled
			mover.Velocity = scaled
		end
	elseif mover:IsA("LinearVelocity") then
		local cur = mover.VectorVelocity
		if not info.lastSet or not cur:FuzzyEq(info.lastSet) or info.lastMult ~= mult then
			local base = (info.lastSet and info.lastMult and info.lastMult ~= 0 and cur:FuzzyEq(info.lastSet))
				and (info.lastBase or cur)
				or cur
			local scaled = base * mult
			info.lastBase = base
			info.lastMult = mult
			info.lastSet = scaled
			mover.VectorVelocity = scaled
		end
	end
end

local function getDashCooldownGroup(dir, isEvasive)
	if isEvasive then
		return "Evasive"
	end
	if dir == "Left" or dir == "Right" then
		return "Side"
	end
	if dir == "Back" then
		return "Back"
	end
	return "Front"
end

-- nil = the game's own cooldown. A dash picked in "No Cooldowns" is always 0; Override only paces the others.
local function getEffectiveDashCooldown(group)
	if state.allClientNoCooldown
		or (group == "Side" and state.infSideDash)
		or (group == "Back" and state.infBackDash)
		or (group == "Front" and state.infFrontDash)
		or (group == "Evasive" and state.infEvasive)
	then
		return 0
	end
	-- An interval of 0 counts as "no override", so it cannot silently remove the cooldown of unselected dashes.
	if state.dashCooldownOverride and (state.dashCooldownValue or 0) > DASH_CD_UNTHROTTLED then
		return state.dashCooldownValue
	end
	return nil
end

-- Clears "Side Dash" plus every named variant that starts with "Side Dash".
local function removeSideDashCooldowns(combat)
	combat:RemoveCooldown("Side Dash")
	local cds = combat.Cooldowns
	if type(cds) ~= "table" then
		return
	end
	local variants = {}
	for cdName in pairs(cds) do
		if cdName ~= "Side Dash" and string.sub(tostring(cdName), 1, 9) == "Side Dash" then
			variants[#variants + 1] = cdName
		end
	end
	for _, cdName in ipairs(variants) do
		pcall(combat.RemoveCooldown, combat, cdName)
	end
end

local function clearAllClientCooldowns(combat, dash)
	local plr = getPlayerModule()
	local rep = plr and plr.Replication
	local repAttrs = rep and rep.Attributes
	if repAttrs and repAttrs:GetAttribute("DisabledClientCooldowns") ~= true then
		pcall(function()
			repAttrs:SetAttribute("DisabledClientCooldowns", true)
		end)
	end

	if combat then
		if combat.Cooldowns then
			for cdName in pairs(combat.Cooldowns) do
				pcall(function()
					combat:RemoveCooldown(cdName)
				end)
			end
		end

		if combat.UI and combat.UI.CurrentHotbar then
			for _, slot in pairs(combat.UI.CurrentHotbar) do
				if type(slot) == "table" and slot.RemoveCooldown and slot.RemoveCooldown.Fire then
					pcall(function()
						slot.RemoveCooldown:Fire()
					end)
				end
			end
		end

		if type(combat.ResetJumpFatigue) == "function" then
			pcall(function()
				combat:ResetJumpFatigue()
			end)
		end
		combat.JumpLocked = false
		combat.PredictedJumpLockUntil = 0

		local wr = combat.ClientHandlers and combat.ClientHandlers.WallRun
		if wr then
			wr.WallRuns = 0
			wr.OnCooldown = false
			if wr.WallCooldowns then
				table.clear(wr.WallCooldowns)
			end
			if wr.WallRunReset and coroutine.status(wr.WallRunReset) == "suspended" then
				pcall(task.cancel, wr.WallRunReset)
				wr.WallRunReset = nil
			end
		end

		local vault = combat.ClientHandlers and combat.ClientHandlers.Vault
		if vault then
			vault.OnCooldown = false
			vault.LastRollAt = 0
			if type(vault.LedgeCooldowns) == "table" then
				table.clear(vault.LedgeCooldowns)
			end
			if type(vault.Cooldowns) == "table" then
				table.clear(vault.Cooldowns)
			end
		end
	end

	if dash then
		dash.CannotDash = false
	end
end

-- Hooks for Wall Combo Anywhere, Anti-Stun Dash, No Wallrun Cooldown, Dash Cooldown Pacing, Auto QTE, Dash Velocity tracking, and Flight Animation
-- The game's side dash adds the current forward speed to its own speed, so momentum left over from a hit or a
-- skill makes the escape faster. Trim it to what normal walking or running would give.
local function limitDashCarry(dash)
	local model = dash.LuaCharacter and dash.LuaCharacter.Model
	local root = model and model:FindFirstChild("HumanoidRootPart")
	if not root then
		return
	end
	local plr = getPlayerModule()
	local mov = plr and plr.Character and plr.Character.Movement
	local limit = 21 * ((mov and mov.Running) and (mov.RunSpeedMultiplier or 1.75) or 1)
	local v = root.AssemblyLinearVelocity
	local flat = Vector3.new(v.X, 0, v.Z)
	if flat.Magnitude > limit then
		flat = flat.Unit * limit
		root.AssemblyLinearVelocity = Vector3.new(flat.X, v.Y, flat.Z)
	end
end

-- JSD dash parity for the older copy. Values observed on the live game (place 18519254033, version 11161) and
-- compared with the copy (place 74659601498946, version 5). Every part is off when the toggle is off.
CD_TRACK.jsd = {
	sideSpeed = 176.5, -- base side dash speed, same on both builds
	sidePenalty = 30, -- speed lost at zero health (live only)
	backSpeed = 110, -- second backdash burst
	backPenalty = 60, -- live only
	backBurstDelay = 0.47, -- 0.125 + 0.345 seconds after the backdash starts
	evasiveCooldown = 28, -- copy uses 35
}

function CD_TRACK.installJsdParity(dash)
	local cfg = CD_TRACK.jsd

	local function wrap(object, name, build)
		local original = object and object[name]
		if type(original) ~= "function" then
			return
		end
		HOOK_UNDO[#HOOK_UNDO + 1] = function() object[name] = original end
		object[name] = build(original)
	end

	local function missingHealth()
		local hum = dash.LuaCharacter and dash.LuaCharacter.Humanoid
		if not hum or hum.MaxHealth <= 0 then
			return 0
		end
		return math.clamp(1 - hum.Health / hum.MaxHealth, 0, 1)
	end

	-- The dash code rewrites the mover every PreSimulation, so the correction is deferred to run after it.
	local function scaleMover(getFactor)
		local root = dash.LuaCharacter and dash.LuaCharacter.RootPart
		local mover = root and root:FindFirstChild("Dash")
		if not mover or not mover:IsA("BodyVelocity") then
			return
		end
		local lastSet = nil
		local conn
		conn = RunService.PreSimulation:Connect(function()
			task.defer(function()
				if not mover.Parent or not state.jsdDashParity then
					conn:Disconnect()
					return
				end
				if mover.Velocity ~= lastSet then
					lastSet = mover.Velocity * getFactor()
					mover.Velocity = lastSet
				end
			end)
		end)
		track(conn)
	end

	wrap(dash, "SideDashFunction", function(original)
		return function(self, dir, ...)
			if not state.jsdDashParity or self.Dashing then
				return original(self, dir, ...)
			end
			local root = self.LuaCharacter.RootPart
			local carry = math.max(0, -root.CFrame:VectorToObjectSpace(root.AssemblyLinearVelocity).Z)
			local penalty = cfg.sidePenalty * missingHealth()
			local result = original(self, dir, ...)
			local full = carry + cfg.sideSpeed
			scaleMover(function() return (full - penalty) / full end)
			return result
		end
	end)

	wrap(dash, "BackdashFunction", function(original)
		return function(self, ...)
			if not state.jsdDashParity then
				return original(self, ...)
			end
			local started = os.clock()
			original(self, ...)
			scaleMover(function()
				if os.clock() - started < cfg.backBurstDelay then
					return 1
				end
				return (cfg.backSpeed - cfg.backPenalty * missingHealth()) / cfg.backSpeed
			end)
		end
	end)

	-- Live game: NoDash blocks dashing, and AllowDashInAttacking lets you dash during a move.
	wrap(dash, "CanActivate", function(original)
		return function(self, ...)
			if state.jsdDashParity then
				local combat = self.Combat
				if combat:GetState("NoDash") then
					return false
				end
				if combat:GetState("Attacking") and combat:GetState("AllowDashInAttacking") then
					return not (combat:GetState("Stunned") or combat:GetState("Ragdolled")
						or combat:GetState("Dashing") or combat:GetState("Backdashing")
						or self.Dashing or self.SentFrontDashToServer or self.CannotDash
						or workspace:GetAttribute("IsRankedLobby"))
						and combat.AttributeValues:GetAttribute("CombatEnabled") == true
				end
			end
			return original(self, ...)
		end
	end)

	wrap(dash, "Evasive", function(original)
		return function(self, dir, ...)
			if state.jsdDashParity then
				local model = self.LuaCharacter.Model
				local meter = model:GetAttribute("EvasivePercentage")
				if self.Combat:GetState("Attacking") or self.Combat:GetState("NoEvasive")
					or (meter ~= nil and meter < 100) then
					return
				end
			end
			return original(self, dir, ...)
		end
	end)

	wrap(dash.Combat, "AddCooldown", function(original)
		return function(self, name, duration, ...)
			if state.jsdDashParity and name == "Evasive" then
				duration = cfg.evasiveCooldown
			end
			return original(self, name, duration, ...)
		end
	end)
end

local function installCombatHooks(combat, dash)
	if SCRIPT_DESTROYED then
		return
	end
	if combat and hookedCombatObj ~= combat then
		hookedCombatObj = combat
		if type(combat.AddCooldown) == "function" then
			local origAddCooldown = combat.AddCooldown
			HOOK_UNDO[#HOOK_UNDO + 1] = function() combat.AddCooldown = origAddCooldown end
			combat.AddCooldown = function(self, cdName, duration, ...)
				local dashGroup = nil
				if cdName == "Side Dash" or string.sub(tostring(cdName), 1, 9) == "Side Dash" then
					dashGroup = "Side"
				elseif cdName == "Front&Back Dash" then
					dashGroup = CD_TRACK.sharedOwner or "Front"
				elseif cdName == "Evasive" then
					dashGroup = "Evasive"
				end

				if dashGroup then
					local effCd = getEffectiveDashCooldown(dashGroup)
					if effCd ~= nil then
						if effCd <= DASH_CD_UNTHROTTLED then
							-- Skip, don't remove: the shared entry may belong to the other, unselected dash.
							if cdName ~= "Front&Back Dash" then
								self:RemoveCooldown(cdName)
							end
							return
						end
						if cdName == "Front&Back Dash" then
							CD_TRACK.sharedEntry = dashGroup
						end
						return origAddCooldown(self, cdName, effCd, ...)
					end
				elseif state.allClientNoCooldown then
					self:RemoveCooldown(cdName)
					return
				end
				if cdName == "Front&Back Dash" then
					CD_TRACK.sharedEntry = dashGroup
				end
				return origAddCooldown(self, cdName, duration, ...)
			end
		end
	end

	local wallRun = combat and combat.ClientHandlers and combat.ClientHandlers.WallRun
	if wallRun and hookedWallRunObj ~= wallRun then
		hookedWallRunObj = wallRun
		local origWrCanAct = wallRun.CanActivate
		HOOK_UNDO[#HOOK_UNDO + 1] = function() wallRun.CanActivate = origWrCanAct end
		wallRun.CanActivate = function(self, ...)
			if state.noWallRunCooldown or state.allClientNoCooldown then
				self.WallRuns = 0
				self.OnCooldown = false
				if self.WallCooldowns then
					table.clear(self.WallCooldowns)
				end
				if self.Combat then
					self.Combat:RemoveCooldown("WallRun")
				end
			end
			return origWrCanAct(self, ...)
		end
	end

	local vault = combat and combat.ClientHandlers and combat.ClientHandlers.Vault
	if vault and hookedVaultObj ~= vault then
		hookedVaultObj = vault
		if type(vault.CanActivate) == "function" then
			local origVaultCanAct = vault.CanActivate
			HOOK_UNDO[#HOOK_UNDO + 1] = function() vault.CanActivate = origVaultCanAct end
			vault.CanActivate = function(self, ...)
				if state.allClientNoCooldown then
					self.OnCooldown = false
					self.LastRollAt = 0
					if type(self.LedgeCooldowns) == "table" then
						table.clear(self.LedgeCooldowns)
					end
					if self.Combat then
						self.Combat:RemoveCooldown("Vault")
					end
				end
				return origVaultCanAct(self, ...)
			end
		end
	end

	if dash and hookedDashObj ~= dash then
		hookedDashObj = dash

		if type(dash.DirectionOnCooldown) == "function" then
			local origDirOnCd = dash.DirectionOnCooldown
			HOOK_UNDO[#HOOK_UNDO + 1] = function() dash.DirectionOnCooldown = origDirOnCd end
			dash.DirectionOnCooldown = function(self, dir, ...)
				local group = getDashCooldownGroup(dir, false)
				local effCd = getEffectiveDashCooldown(group)
				if effCd ~= nil then
					return (os.clock() - (CD_TRACK.lastByGroup[group] or 0)) < effCd
				end
				return origDirOnCd(self, dir, ...)
			end
		end

		local origCanActivate = dash.CanActivate
		HOOK_UNDO[#HOOK_UNDO + 1] = function() dash.CanActivate = origCanActivate end
		dash.CanActivate = function(self, dir, isEvasive, ...)
			local group = getDashCooldownGroup(dir, isEvasive)
			local effCd = getEffectiveDashCooldown(group)
			if effCd ~= nil and (os.clock() - (CD_TRACK.lastByGroup[group] or 0)) < effCd then
				return false, false
			end
			if state.antiStun and dir ~= "Front" and self.Combat then
				if not self.Combat:GetState("Grabbed") and not self.Combat:GetState("Timestopped") and not self.Combat:IsDisabled("Dash", dir) then
					if not self.Dashing and not self.Combat:GetState("Dashing") and not self.Combat:GetState("Backdashing") then
						return true, false
					end
				end
			end
			if state.antiRagdoll and self.Combat and not self.Combat:GetState("Grabbed") then
				self.Combat.AttributeStates:SetAttribute("Ragdolled", false)
			end
			-- A free Front / Back dash ignores the other one's shared cooldown without clearing it.
			local cds = effCd == 0 and (group == "Front" or group == "Back") and self.Combat and self.Combat.Cooldowns
			local held = cds and cds["Front&Back Dash"]
			if not held then
				return origCanActivate(self, dir, isEvasive, ...)
			end
			cds["Front&Back Dash"] = nil
			local result = table.pack(pcall(origCanActivate, self, dir, isEvasive, ...))
			if cds["Front&Back Dash"] == nil then
				cds["Front&Back Dash"] = held
			end
			if not result[1] then
				error(result[2], 0)
			end
			return table.unpack(result, 2, result.n)
		end

		if type(dash.Dash) == "function" then
			local origDash = dash.Dash
			HOOK_UNDO[#HOOK_UNDO + 1] = function() dash.Dash = origDash end
			dash.Dash = function(self, dir, ...)
				if dir == "Front" or dir == "Back" then
					CD_TRACK.sharedOwner = dir
				end
				return origDash(self, dir, ...)
			end
		end

		local origFrontDash = dash.FrontDash
		HOOK_UNDO[#HOOK_UNDO + 1] = function() dash.FrontDash = origFrontDash end
		dash.FrontDash = function(self, ...)
			CD_TRACK.sharedOwner = "Front"
			if state.wallComboAnywhere and not self.Dashing and not self.Combat:CooldownExists("Wall Combo") then
				if triggerWallComboInFront(true) then
					return
				end
			end
			return origFrontDash(self, ...)
		end

		local origFrontFn = dash.FrontDashFunction
		HOOK_UNDO[#HOOK_UNDO + 1] = function() dash.FrontDashFunction = origFrontFn end
		dash.FrontDashFunction = function(self, ...)
			CD_TRACK.lastByGroup.Front = os.clock()
			CD_TRACK.lastAny = CD_TRACK.lastByGroup.Front
			activeDashKind = "Front"
			activeDashExpireAt = os.clock() + 1.15
			return origFrontFn(self, ...)
		end

		local origBackFn = dash.BackdashFunction
		HOOK_UNDO[#HOOK_UNDO + 1] = function() dash.BackdashFunction = origBackFn end
		dash.BackdashFunction = function(self, ...)
			CD_TRACK.sharedOwner = "Back"
			CD_TRACK.lastByGroup.Back = os.clock()
			CD_TRACK.lastAny = CD_TRACK.lastByGroup.Back
			if activeDashKind ~= "Evasive" or os.clock() > activeDashExpireAt then
				activeDashKind = "Back"
			end
			activeDashExpireAt = os.clock() + 1.25
			return origBackFn(self, ...)
		end

		local origSideFn = dash.SideDashFunction
		HOOK_UNDO[#HOOK_UNDO + 1] = function() dash.SideDashFunction = origSideFn end
		dash.SideDashFunction = function(self, dir, f, b, ...)
			if state.antiStun then
				limitDashCarry(self)
			end
			local grp = (dir == "Back") and "Back" or "Side"
			CD_TRACK.lastByGroup[grp] = os.clock()
			CD_TRACK.lastAny = CD_TRACK.lastByGroup[grp]
			if activeDashKind ~= "Evasive" or os.clock() > activeDashExpireAt then
				activeDashKind = grp
			end
			activeDashExpireAt = os.clock() + 0.65
			return origSideFn(self, dir, f, b, ...)
		end

		local origSmoothEvasive = dash.SmoothEvasive
		HOOK_UNDO[#HOOK_UNDO + 1] = function() dash.SmoothEvasive = origSmoothEvasive end
		dash.SmoothEvasive = function(self, dir, ...)
			if dir then
				CD_TRACK.lastByGroup.Evasive = os.clock()
				CD_TRACK.lastAny = CD_TRACK.lastByGroup.Evasive
				activeDashKind = "Evasive"
				activeDashExpireAt = os.clock() + 0.85
			end
			return origSmoothEvasive(self, dir, ...)
		end

		if type(dash.SandyTeleport) == "function" then
			local origSandy = dash.SandyTeleport
			HOOK_UNDO[#HOOK_UNDO + 1] = function() dash.SandyTeleport = origSandy end
			dash.SandyTeleport = function(self, dir, ...)
				local grp = getDashCooldownGroup(dir, false)
				CD_TRACK.lastByGroup[grp] = os.clock()
				CD_TRACK.lastAny = CD_TRACK.lastByGroup[grp]
				return origSandy(self, dir, ...)
			end
		end

		CD_TRACK.installJsdParity(dash)
	end

	if not hookedQuicktime and os.clock() >= (CD_TRACK.nextQtTry or 0) then
		CD_TRACK.nextQtTry = os.clock() + 2 -- was retried (module lookup + require) every single frame
		local qtMod = getQuicktimeModule()
		if qtMod and type(qtMod.Bind) == "function" then
			hookedQuicktime = true
			if not (table.isfrozen and table.isfrozen(qtMod)) then
				local origBind = qtMod.Bind
				HOOK_UNDO[#HOOK_UNDO + 1] = function() qtMod.Bind = origBind end
				pcall(function()
					qtMod.Bind = function(self, ...)
						origBind(self, ...)
						if state.autoQTE and self.Active then
							local fireAt = math.max(0.01, (self.StartRange or 0.1) + 0.025)
							task.delay(fireAt, function()
								if state.autoQTE and self.Active and self.OnPressed then
									self.OnPressed:Fire()
								end
							end)
						end
					end
				end)
			end
		end
	end

	installFlightHook()
	if HUB_ENV.JSHubShouts then
		HUB_ENV.JSHubShouts(getCombat())
	end
end

-- Shouts (the quote wheel on V) at any time: the wheel asks Combat:GetState("NoEmote") before opening and before
-- firing, so only that module is told "no". Everything else in the game still sees the real state.
do
	local UIS = game:GetService("UserInputService")
	local hooked, wasOpen = nil, false

	HUB_ENV.JSHubShouts = function(combat)
		if not combat or combat == hooked or type(combat.GetState) ~= "function" then
			return
		end
		hooked = combat
		local own, original = rawget(combat, "GetState"), combat.GetState
		combat.GetState = function(self, name, ...)
			if name == "NoEmote" then
				local caller = debug.info(2, "s")
				if caller and string.find(caller, "Icons.Quotes", 1, true) then
					return false
				end
			end
			return original(self, name, ...)
		end
		HOOK_UNDO[#HOOK_UNDO + 1] = function()
			rawset(combat, "GetState", own)
		end
	end

	track(RunService.Heartbeat:Connect(function()
		local gui = PlayerGui:FindFirstChild("Quotes")
		wasOpen = gui ~= nil and gui.Enabled
	end))
	-- Moves that bind V themselves (mechs) or build mode can swallow the key; toggle the wheel if the game did not.
	track(UIS.InputBegan:Connect(function(input)
		if input.KeyCode ~= Enum.KeyCode.V or UIS:GetFocusedTextBox() then
			return
		end
		local before = wasOpen
		-- Signals are deferred here: task.defer ran before the game's own V handler, so both toggled and the wheel
		-- closed again. Waiting for the next step lets the game go first.
		task.spawn(function()
			task.wait()
			local gui = PlayerGui:FindFirstChild("Quotes")
			if gui and gui.Enabled == before then
				gui.Enabled = not before
			end
		end)
	end))
end

-- Shout wheel: every shout on one ring, with a slider for how many are shown. The server drops a shout sent less
-- than about 2 s after the previous one, and repeats sent in that time restart the wait (measured, place version
-- 11161), so a pick made too early is held and sent once, as soon as the server will take it.
;(function()
	local UIS = game:GetService("UserInputService")
	local SoundService = game:GetService("SoundService")
	local SERVER_COOLDOWN = 2.1 -- seconds: 1.85 was dropped, 2.05 accepted

	local ok, wiki = pcall(function()
		return require(ReplicatedStorage.Modules.Shared.Game.QuotesWiki)
	end)
	local remotes = ReplicatedStorage:FindFirstChild("Remotes")
	local quoteRemotes = remotes and remotes:FindFirstChild("Quotes")
	local request = quoteRemotes and quoteRemotes:FindFirstChild("Request")
	if not (ok and type(wiki) == "table" and request) then
		warn("[JumpShowdownHub] shout wheel: QuotesWiki or Remotes.Quotes.Request not found")
		return
	end
	local ids = {}
	for id in pairs(wiki) do
		if type(id) == "number" then
			ids[#ids + 1] = id
		end
	end
	table.sort(ids)
	if #ids == 0 then
		return
	end

	state.shoutCount = #ids
	local function shownCount()
		return math.clamp(math.floor(state.shoutCount), 1, #ids)
	end

	local ui -- everything built for the current Quotes ScreenGui
	local queued, lastSent, dragging = nil, -math.huge, false

	local function teardown()
		if not ui then
			return
		end
		for _, b in ipairs(ui.buttons) do
			b:Destroy()
		end
		ui.panel:Destroy()
		if ui.circle.Parent then
			ui.circle.Size = ui.circleSize
			for _, b in ipairs(ui.originals) do
				b.Visible = true
			end
		end
		ui, dragging = nil, false
	end
	HOOK_UNDO[#HOOK_UNDO + 1] = teardown

	-- The 8 equipped slots come first, in the game's order, then every other shout.
	local function order()
		local list, used = {}, {}
		local folder = LocalPlayer:FindFirstChild("Quotes")
		local page = folder and folder:FindFirstChild("page_1")
		for slot = 1, 8 do
			local id = page and page:GetAttribute("slot_" .. slot)
			if wiki[id] then
				list[#list + 1] = { id = id, slot = slot }
				used[id] = true
			end
		end
		for _, id in ipairs(ids) do
			if not used[id] then
				list[#list + 1] = { id = id }
			end
		end
		return list
	end

	local function build(gui)
		local holder = gui:FindFirstChild("Holder")
		local circle = holder and holder:FindFirstChild("QuoteCircle")
		local listHolder = holder and holder:FindFirstChild("ListHolder")
		local originals = {}
		for slot = 1, 8 do
			originals[slot] = circle and circle:FindFirstChild(tostring(slot))
			if not originals[slot] then
				return -- the game has not finished filling the wheel
			end
		end
		if not listHolder then
			return
		end
		listHolder.ZIndex = 20 -- the bigger circle reaches under the slot list
		ui = { gui = gui, holder = holder, circle = circle, circleSize = circle.Size, listHolder = listHolder,
			originals = originals, buttons = {}, items = {} }

		local entries = order()
		for i = 1, #entries do
			local button = originals[1]:Clone() -- a clone carries no connections of the game's
			button.Name = "JSHubShout" .. i
			button.Visible = false
			button.Parent = circle
			ui.buttons[i] = button
			button.MouseButton1Down:Connect(function()
				local item = ui and ui.items[i]
				if item and not listHolder.Visible then
					queued = item.id
					pcall(function()
						SoundService.GUI.Success:Play()
					end)
				end
			end)
			button.MouseButton2Down:Connect(function()
				local item = ui and ui.items[i]
				-- Changing what an equipped slot holds stays the game's job.
				if item and item.slot and type(firesignal) == "function" then
					firesignal(originals[item.slot].MouseButton2Down)
				end
			end)
		end

		local panel = Instance.new("Frame")
		panel.Name = "JSHubShoutPanel"
		panel.AnchorPoint, panel.Position = Vector2.new(0.5, 0), UDim2.new(0.5, 0, 0, 8)
		panel.Size, panel.ZIndex = UDim2.fromOffset(320, 56), 50
		panel.BackgroundColor3, panel.BackgroundTransparency = Color3.fromRGB(25, 25, 28), 0.3
		panel.BorderSizePixel, panel.Active = 0, true
		Instance.new("UICorner", panel)
		local label = Instance.new("TextLabel")
		label.Position, label.Size = UDim2.fromOffset(10, 8), UDim2.new(1, -20, 0, 14)
		label.BackgroundTransparency, label.TextXAlignment = 1, Enum.TextXAlignment.Left
		label.Font, label.TextSize, label.TextColor3 = Enum.Font.GothamMedium, 13, Color3.new(1, 1, 1)
		label.Parent = panel
		local bar = Instance.new("TextButton")
		bar.Text, bar.AutoButtonColor, bar.BorderSizePixel = "", false, 0
		bar.Position, bar.Size = UDim2.fromOffset(10, 34), UDim2.new(1, -84, 0, 10)
		bar.BackgroundColor3 = Color3.fromRGB(70, 70, 76)
		bar.Parent = panel
		local fill = Instance.new("Frame")
		fill.BorderSizePixel, fill.BackgroundColor3 = 0, Color3.new(1, 1, 1)
		fill.Parent = bar
		local box = Instance.new("TextBox")
		box.Position, box.Size = UDim2.new(1, -66, 0, 26), UDim2.fromOffset(56, 24)
		box.BackgroundColor3, box.BorderSizePixel = Color3.fromRGB(45, 45, 52), 0
		box.Font, box.TextSize, box.TextColor3 = Enum.Font.GothamMedium, 13, Color3.new(1, 1, 1)
		box.ClearTextOnFocus = false
		box.Parent = panel
		box.FocusLost:Connect(function()
			local value = tonumber(box.Text)
			if value and value == value then
				state.shoutCount = math.clamp(math.floor(value + 0.5), 1, #ids)
			end
		end)
		bar.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1
				or input.UserInputType == Enum.UserInputType.Touch then
				dragging = true
				local alpha = math.clamp((input.Position.X - bar.AbsolutePosition.X) / math.max(bar.AbsoluteSize.X, 1), 0, 1)
				state.shoutCount = math.floor(1 + alpha * (#ids - 1) + 0.5)
			end
		end)
		panel.Parent = gui
		ui.panel, ui.label, ui.bar, ui.fill, ui.box = panel, label, bar, fill, box
	end

	local function layout()
		local screen = ui.holder.AbsoluteSize
		if screen.X <= 0 or screen.Y <= 0 then
			return
		end
		local entries = order()
		local count = math.min(shownCount(), #entries, #ui.buttons)
		-- The game's own size up to 8 shouts, then growing with the count.
		local normal = math.min(ui.circleSize.X.Scale * screen.X, ui.circleSize.Y.Scale * screen.Y)
		local largest = math.max(normal, math.min(screen.X, screen.Y) * 0.78)
		local diameter = normal + (largest - normal) * math.clamp((count - 8) / math.max(#ids - 8, 1), 0, 1)
		ui.circle.Size = UDim2.fromOffset(diameter, diameter)
		local icon = normal * 0.225
		if count > 1 then
			icon = math.min(icon, 2 * (diameter / 2.3) * math.sin(math.pi / count) * 0.72)
		end
		for i, button in ipairs(ui.buttons) do
			local item = i <= count and entries[i] or nil
			ui.items[i] = item
			button.Visible = item ~= nil
			if item then
				local angle = (i - 1) / count * 2 * math.pi - math.pi / 2
				button.Position = UDim2.fromScale(math.cos(angle) / 2.25 + 0.5, math.sin(angle) / 2.35 + 0.5)
				button.Size = UDim2.fromOffset(icon, icon)
				local quote = wiki[item.id]
				button.Image = "rbxassetid://" .. tostring(quote.decal or wiki[1].decal)
				local vanity = button:FindFirstChild("Vanity")
				if vanity then
					vanity.Text = quote.vanity or "NO VANITY"
					vanity.TextScaled = true
				end
			end
		end
		for _, b in ipairs(ui.originals) do
			b.Visible = false
		end
	end

	track(RunService.PreRender:Connect(function()
		local gui = PlayerGui:FindFirstChild("Quotes")
		if ui and (ui.gui ~= gui or not ui.panel.Parent) then
			teardown()
		end
		if gui and not ui then
			build(gui)
		end
		local wait_ = SERVER_COOLDOWN - (os.clock() - lastSent)
		if queued and wait_ <= 0 then
			request:FireServer(queued)
			queued, lastSent, wait_ = nil, os.clock(), SERVER_COOLDOWN
		end
		if not (ui and ui.gui.Enabled) then
			dragging = false
			return
		end
		layout()
		ui.label.Text = "Shouts shown" .. (queued and ("   (next in %.1f s)"):format(math.max(wait_, 0)) or "")
		ui.fill.Size = UDim2.fromScale(#ids > 1 and (shownCount() - 1) / (#ids - 1) or 1, 1)
		if not ui.box:IsFocused() then
			ui.box.Text = tostring(shownCount())
		end
	end))

	track(UIS.InputChanged:Connect(function(input)
		if dragging and ui and (input.UserInputType == Enum.UserInputType.MouseMovement
			or input.UserInputType == Enum.UserInputType.Touch) then
			local alpha = math.clamp((input.Position.X - ui.bar.AbsolutePosition.X) / math.max(ui.bar.AbsoluteSize.X, 1), 0, 1)
			state.shoutCount = math.floor(1 + alpha * (#ids - 1) + 0.5)
		end
	end))
	track(UIS.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = false
		end
	end))
end)()

track(LocalPlayer.CharacterAdded:Connect(function()
	invisTrack = nil
	invisTrackChar = nil
	invisTrackAnimator = nil
	table.clear(invisOrigTrans)
	invisRagdollHiding = false
	invisSurfaceCF = nil
	destroyInvisGhost()
	wasRagdolledForVel = false
	activeDashKind = nil
	activeDashExpireAt = 0
	statBackup.jp = nil
	table.clear(scaledVelMap)
end))

track(RunService.Stepped:Connect(function()
	if state.noclip and LocalPlayer.Character then
		for _, d in ipairs(LocalPlayer.Character:GetDescendants()) do
			if d:IsA("BasePart") and d.CanCollide then
				if noclipOrigCollide[d] == nil then
					noclipOrigCollide[d] = true
				end
				d.CanCollide = false
			end
		end
	end
end))

local function clearRagdollConstraints(char, hum, combat)
	if not char then
		return
	end
	local rep = LocalPlayer:FindFirstChild("Replicator")
	if rep and rep:GetAttribute("Ragdoll") then
		rep:SetAttribute("Ragdoll", false)
	end
	if hum then
		if hum:GetAttribute("Ragdoll") then
			hum:SetAttribute("Ragdoll", false)
		end
		local stopRot = hum:FindFirstChild("StopAutoRotate")
		if stopRot then
			stopRot:Destroy()
		end
		hum.PlatformStand = false
		local plr = getPlayerModule()
		hum.AutoRotate = not (plr and plr.Character and plr.Character.InShiftlock)
		local hs = hum:GetState()
		if hs == Enum.HumanoidStateType.Physics or hs == Enum.HumanoidStateType.Ragdoll or hs == Enum.HumanoidStateType.FallingDown then
			hum:ChangeState(Enum.HumanoidStateType.GettingUp)
		end
	end
	if combat and combat.AttributeStates then
		combat.AttributeStates:SetAttribute("Ragdolled", false)
		combat.AttributeStates:SetAttribute("NoRagdoll", true)
	end
	local rc = char:FindFirstChild("RagdollComponents")
	if rc then
		for _, item in ipairs(rc:GetChildren()) do
			if item:IsA("BallSocketConstraint") or (item:IsA("Weld") and item.Name == "RagdollWeld") then
				if item.Enabled then
					item.Enabled = false
				end
			elseif item:IsA("BasePart") and item.CanCollide then
				item.CanCollide = false
			end
		end
	end
	for _, d in ipairs(char:GetDescendants()) do
		if d:IsA("Motor6D") and not d:HasTag("DontModifyOnRagdoll") and not d.Enabled then
			d.Enabled = true
		end
	end
end

track(RunService.PreSimulation:Connect(function()
	local char = LocalPlayer.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not root then
		return
	end
	local combat = getCombat()
	local rawRagdolled = isLocalRagdolled(char, hum, combat)

	-- Keep locks cleared right before Dash:OnInput runs on PostSimulation
	if combat and combat.AttributeStates then
		if state.antiStun and not combat:GetState("Grabbed") then
			combat.AttributeStates:SetAttribute("Stunned", false)
			combat.AttributeStates:SetAttribute("CannotDash", false)
			combat.AttributeStates:SetAttribute("NoDash", false)
			combat.AttributeStates:SetAttribute("Spinning", false)
		end
	end

	-- Anti Ragdoll: let player stand upright & control movement while ragdolled
	if state.antiRagdoll and not invisRagdollHiding then
		if rawRagdolled then
			clearRagdollConstraints(char, hum, combat)
		end
		if hum and rawRagdolled and hum.MoveDirection.Magnitude > 0.05 then
			local moveSpd = 21
			local curV = root.AssemblyLinearVelocity
			root.AssemblyLinearVelocity = Vector3.new(hum.MoveDirection.X * moveSpd, curV.Y, hum.MoveDirection.Z * moveSpd)
		end
	end

	if not state.velMultEnabled then
		return
	end

	local hasVelocityMover = false
	for _, child in ipairs(root:GetChildren()) do
		if child:IsA("BodyVelocity") or child:IsA("LinearVelocity") then
			hasVelocityMover = true
			local mult = getActiveMultiplierForMover(child, rawRagdolled)
			if mult ~= nil then
				scaleMoverVelocity(child, mult, rawRagdolled)
			end
		end
	end

	-- Handle direct AssemblyLinearVelocity knockback impulses when ragdolled without a BodyVelocity
	if state.velMultRagdoll and rawRagdolled and not hasVelocityMover then
		local rMult = state.velMultRagdollSeparate and state.velMultRagdollValue or state.velMultValue
		local curVel = root.AssemblyLinearVelocity
		if rMult == 0 then
			root.AssemblyLinearVelocity = Vector3.new(0, math.min(0, curVel.Y), 0)
		elseif not wasRagdolledForVel or ((curVel - lastNonRagdollVel).Magnitude > 25 and os.clock() - lastRagdollImpulseAt > 0.2) then
			if curVel.Magnitude > 5 then
				lastRagdollImpulseAt = os.clock()
				root.AssemblyLinearVelocity = curVel * rMult
			end
		end
	else
		lastNonRagdollVel = root.AssemblyLinearVelocity
	end
	wasRagdolledForVel = rawRagdolled
end))

local function tpWalkStep(char, hum, root, dt)
	local dir = Vector3.new(hum.MoveDirection.X, 0, hum.MoveDirection.Z)
	if dir.Magnitude < 0.05 then
		return
	end
	-- dt is capped so a frame hitch cannot turn into one long teleport.
	local step = dir.Unit * state.tpWalkSpeed * math.min(dt, 1 / 20)
	if not state.noclip then
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = { char }
		params.RespectCanCollide = true
		params.CollisionGroup = root.CollisionGroup
		if workspace:Blockcast(root.CFrame, Vector3.new(2, 2, 1), step + dir.Unit * 0.5, params) then
			return
		end
	end
	root.CFrame += step
end

track(RunService.Heartbeat:Connect(function(dt)
	local combat = getCombat()
	local dash = getDash()

	installCombatHooks(combat, dash)

	if state.allClientNoCooldown then
		clearAllClientCooldowns(combat, dash)
	else
		local plr = getPlayerModule()
		local repAttrs = plr and plr.Replication and plr.Replication.Attributes
		if repAttrs and repAttrs:GetAttribute("DisabledClientCooldowns") == true then
			pcall(function()
				repAttrs:SetAttribute("DisabledClientCooldowns", false)
			end)
		end
	end

	if combat then
		local sideEff = getEffectiveDashCooldown("Side")
		if sideEff ~= nil and (sideEff <= DASH_CD_UNTHROTTLED or (os.clock() - (CD_TRACK.lastByGroup.Side or 0)) >= sideEff) then
			removeSideDashCooldowns(combat)
		end
		local shared = CD_TRACK.sharedEntry
		local sharedEff = shared and getEffectiveDashCooldown(shared)
		if sharedEff ~= nil and (os.clock() - (CD_TRACK.lastByGroup[shared] or 0)) >= sharedEff then
			combat:RemoveCooldown("Front&Back Dash")
		end
		local evEff = getEffectiveDashCooldown("Evasive")
		if evEff ~= nil and (os.clock() - (CD_TRACK.lastByGroup.Evasive or 0)) >= evEff then
			combat:RemoveCooldown("Evasive")
		end
		if state.noWallRunCooldown then
			combat:RemoveCooldown("WallRun")
			local wr = combat.ClientHandlers and combat.ClientHandlers.WallRun
			if wr then
				wr.WallRuns = 0
				wr.OnCooldown = false
				if wr.WallCooldowns then
					table.clear(wr.WallCooldowns)
				end
				if wr.WallRunReset and coroutine.status(wr.WallRunReset) == "suspended" then
					task.cancel(wr.WallRunReset)
					wr.WallRunReset = nil
				end
			end
		end
		if state.noJumpFatigue then
			combat:ResetJumpFatigue()
			combat.JumpLocked = false
			combat.PredictedJumpLockUntil = 0
		end
		if combat.AttributeStates then
			if state.antiStun and not combat:GetState("Grabbed") then
				combat.AttributeStates:SetAttribute("Stunned", false)
				combat.AttributeStates:SetAttribute("CannotDash", false)
				combat.AttributeStates:SetAttribute("NoDash", false)
				combat.AttributeStates:SetAttribute("Spinning", false)
			end
		end

	end

	local char = LocalPlayer.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = char and char:FindFirstChild("HumanoidRootPart")

	if dash and (state.allClientNoCooldown or state.dashCooldownOverride or state.infSideDash or state.infBackDash or state.infFrontDash or state.infEvasive) then
		dash.CannotDash = false
		dash.SentFrontDashToServer = false
		-- Release the dash lock by the rule of the dash that was last used, not of any selected one.
		local lastEff = nil
		for group, at in pairs(CD_TRACK.lastByGroup) do
			if at == CD_TRACK.lastAny then
				lastEff = getEffectiveDashCooldown(group)
			end
		end
		if lastEff ~= nil and (os.clock() - CD_TRACK.lastAny) >= lastEff then
			dash.Dashing = false
			if combat and combat.AttributeStates then
				combat.AttributeStates:SetAttribute("Dashing", false)
				combat.AttributeStates:SetAttribute("Backdashing", false)
			end
		end
	end

	-- Read raw ragdoll BEFORE antiRagdoll clears it so Invis surface lock still triggers
	local rawRagdolled = (char and root and hum) and isLocalRagdolled(char, hum, combat) or false

	if char and hum then
		syncFlightHoverAnimation(char, hum)
	end

	if hum then
		if combat then
			local plr = getPlayerModule()
			local mov = plr and plr.Character and plr.Character.Movement
			local isRunning = mov and mov.Running or false
			local runMult = (mov and mov.RunSpeedMultiplier) or 1.75
			local normalMaxWS = 21 * (isRunning and runMult or 1)
			if state.antiStun and hum.WalkSpeed < 16 and not combat:GetState("Blocking") and not combat:GetState("Grabbed") then
				combat.SpeedMultiplier = 1
				hum.WalkSpeed = normalMaxWS
			elseif hum.WalkSpeed > normalMaxWS + 2.5 and (state.antiStun or (combat.SpeedMultiplier or 1) > 1.05 or os.clock() - CD_TRACK.lastAny < 1.2) then
				combat.SpeedMultiplier = 1
				hum.WalkSpeed = normalMaxWS
			end
		end
		if state.jumpPowerEnabled then
			if statBackup.jp == nil then
				statBackup.jp = hum.JumpPower
			end
			hum.JumpPower = state.jumpPowerValue
		elseif statBackup.jp ~= nil then
			hum.JumpPower = statBackup.jp
			statBackup.jp = nil
		end
	end

	if root and not state.velMultEnabled and not rawRagdolled and os.clock() - CD_TRACK.lastAny < 0.75 then
		local hasDashMover = false
		for _, child in ipairs(root:GetChildren()) do
			if (child:IsA("BodyVelocity") or child:IsA("LinearVelocity")) then
				hasDashMover = true
				break
			end
		end
		if not hasDashMover then
			local v = root.AssemblyLinearVelocity
			local horizSpeed = Vector3.new(v.X, 0, v.Z).Magnitude
			if horizSpeed > 65 then
				local capped = Vector3.new(v.X, 0, v.Z).Unit * 38
				root.AssemblyLinearVelocity = Vector3.new(capped.X, v.Y, capped.Z)
			end
		end
	end

	if state.antiRagdoll and char and hum and hum.Health > 0 and not state.invisEnabled and rawRagdolled then
		clearRagdollConstraints(char, hum, combat)
	end

	if root then
		-- Instant Void / Death Respawn
		if state.instantRespawn and not voidResetting then
			local inVoid = root.Position.Y <= state.voidRespawnY and not invisRagdollHiding
			local dead = hum and hum.Health <= 0
			if inVoid and os.clock() - lastVoidRespawn > 1.0 then
				lastVoidRespawn = os.clock()
				triggerVoidRespawn()
			elseif dead and os.clock() - lastVoidRespawn > 1.0 then
				lastVoidRespawn = os.clock()
				triggerReset()
			end
		end

		-- Last grounded position, used by Instant Respawn (In Place) after a void fall.
		if state.instantRespawn and not voidResetting and not invisRagdollHiding then
			if root.Position.Y > -20 and root.AssemblyLinearVelocity.Magnitude < 90 then
				safeGroundedCFrame = root.CFrame
			end
		end

		-- TP Walk: CFrame steps along MoveDirection; WalkSpeed is never written.
		if state.tpWalkEnabled and hum and hum.Health > 0 and not hum.SeatPart and not root.Anchored
			and not voidResetting and not invisRagdollHiding and not state.stickBehind
			and (not rawRagdolled or state.antiRagdoll) then
			tpWalkStep(char, hum, root, dt)
		end

		-- Stick Behind Target
		if state.stickBehind then
			local _, _, tRoot = getTargetPlayer()
			if tRoot then
				-- Offsets follow the target's heading only, so a ragdolled (tipped over) target does not swing them.
				local look = tRoot.CFrame.LookVector
				local yaw = math.atan2(-look.X, -look.Z)
				local frame = CFrame.new(tRoot.Position) * CFrame.Angles(0, yaw, 0)
				local pos = (frame * CFrame.new(state.stickX, state.stickY, state.stickZ)).Position
				local aim = Vector3.new(tRoot.Position.X, pos.Y, tRoot.Position.Z)
				root.AssemblyLinearVelocity = Vector3.zero
				if (aim - pos).Magnitude > 0.05 then
					char:PivotTo(CFrame.lookAt(pos, aim))
				else
					char:PivotTo(CFrame.new(pos) * CFrame.Angles(0, yaw, 0))
				end
			end
		end
	end

	-- Invisibility (JumperV2 83555998356899 + Half-Transparent Local Character + Anti-Ragdoll Surface Lock)
	if state.invisEnabled and char and root and hum and hum.Health > 0 and not voidResetting then
		if LocalPlayer:GetAttribute("AntiFling_Immunity") ~= true then
			LocalPlayer:SetAttribute("AntiFling_Immunity", true)
		end

		local track = ensureInvisTrack(char)
		local ragdolled = rawRagdolled

		if ragdolled then
			-- Prevent RagdollWeld from snapping Torso up to surface; also hide real HRP underground while keeping a half-transparent surface clone!
			local rc = char:FindFirstChild("RagdollComponents")
			local rw = rc and rc:FindFirstChild("RagdollWeld")
			if rw and rw.Enabled then
				rw.Enabled = false
			end
			if not invisRagdollHiding then
				invisRagdollHiding = true
				invisSurfaceCF = root.CFrame
				local ghost = createInvisGhostAt(char, invisSurfaceCF)
				if ghost and not state.spectateItem and workspace.CurrentCamera then
					local gHum = ghost:FindFirstChildOfClass("Humanoid")
					if gHum then
						workspace.CurrentCamera.CameraSubject = gHum
					end
				end
			end
			if invisSurfaceCF then
				if invisGhostModel and invisGhostModel.Parent then
					invisGhostModel:PivotTo(invisSurfaceCF)
				end
				root.AssemblyLinearVelocity = Vector3.zero
				root.AssemblyAngularVelocity = Vector3.zero
				char:PivotTo(CFrame.new(invisSurfaceCF.Position - Vector3.new(0, state.invisDepth, 0)) * invisSurfaceCF.Rotation)
			end
			if track then
				track.Priority = Enum.AnimationPriority.Action4
				if not track.IsPlaying then
					track:Play(0, 1, 0)
				end
				track:AdjustSpeed(0)
				track.TimePosition = 10
			end
		else
			if invisRagdollHiding then
				invisRagdollHiding = false
				destroyInvisGhost()
				if invisSurfaceCF then
					root.AssemblyLinearVelocity = Vector3.zero
					root.AssemblyAngularVelocity = Vector3.zero
					char:PivotTo(invisSurfaceCF)
				end
				invisSurfaceCF = nil
				if not state.spectateItem and workspace.CurrentCamera then
					workspace.CurrentCamera.CameraSubject = hum
				end
			end
			if track then
				track.Priority = Enum.AnimationPriority.Action4
				if not track.IsPlaying then
					track:Play(0, 1, 0)
				end
				track:AdjustSpeed(0)
				track.TimePosition = 10
			end
		end
	elseif invisRagdollHiding then
		invisRagdollHiding = false
		destroyInvisGhost()
		invisSurfaceCF = nil
		if hum and not state.spectateItem and workspace.CurrentCamera then
			workspace.CurrentCamera.CameraSubject = hum
		end
	end

	-- Visuals & Lighting
	if state.fovOverride and workspace.CurrentCamera then
		workspace.CurrentCamera.FieldOfView = state.fovValue
	end

	if state.timeOverride then
		Lighting.ClockTime = state.clockTimeValue
	end

	if state.espEnabled then
		updateESP()
	end

	if state.itemEspEnabled then
		updateItemESP()
	end
end))

-- =====================================================================================================================
-- Hub window (Rayfield)
-- =====================================================================================================================
-- Every notification Rayfield shows (its own "Enjoying this UI library", the hide/show hints, this script's messages) goes
-- through Rayfield:Notify. Replacing it before CreateWindow runs catches all of them. state.blockNotifs defaults to true.
do
	local origNotify = Rayfield.Notify
	Rayfield.Notify = function(self, data)
		if state.blockNotifs then
			return
		end
		return origNotify(self, data)
	end
end

local Window = Rayfield:CreateWindow({
	Name = "Jump Showdown Hub",
	LoadingTitle = "Jump Showdown",
	LoadingSubtitle = "",
	-- Rayfield's own hide key is parked on a key nobody presses; the real hide key is the "keyHide" bind (Utility tab).
	ToggleUIKeybind = "F15",
	ConfigurationSaving = { Enabled = false },
})

-- Window size, drag line and corner resizing.
-- Measured on this Rayfield build: Main is 500x475 (anchor 0.5,0.5), Elements is {1,0},{1,-100} so it grows with Main, and the
-- drag line is a separate ScreenGui child that Rayfield keeps 255 px below Main's centre while you drag.
-- Rayfield hard-codes 500x475 when it shows or maximises the window, so that exact size is swapped back to the chosen size.
local HUB_LAYOUT = {}
local okLayout, errLayout = pcall(function()
	local MIN_W, MIN_H = 380, 300
	local BAR_GAP = 18 -- the drag line's centre sits this far below the window's bottom edge
	local RAYFIELD_W, RAYFIELD_H = 500, 475

	local function findGui()
		local roots = {}
		if type(gethui) == "function" then
			local ok, h = pcall(gethui)
			if ok and h then
				roots[#roots + 1] = h
			end
		end
		roots[#roots + 1] = CoreGui
		roots[#roots + 1] = PlayerGui
		for _, root in ipairs(roots) do
			for _, g in ipairs(root:GetChildren()) do
				if g:IsA("ScreenGui") and g.Name ~= "Rayfield-Old" and g:FindFirstChild("Drag") then
					local m = g:FindFirstChild("Main")
					local top = m and m:FindFirstChild("Topbar")
					local title = top and top:FindFirstChild("Title")
					if title and title:IsA("TextLabel") and title.Text == "Jump Showdown Hub" then
						return g
					end
				end
			end
		end
		return nil
	end

	local gui
	for _ = 1, 50 do
		gui = findGui()
		if gui then
			break
		end
		task.wait(0.1)
	end
	local main = gui and gui:FindFirstChild("Main")
	local dragBar = gui and gui:FindFirstChild("Drag")
	local elements = main and main:FindFirstChild("Elements")
	if not (main and dragBar and elements) then
		warn("[JumpShowdownHub] Rayfield window not found; resizing and the drag line fix are unavailable.")
		return
	end
	CFG_MGR.mainFrame = main

	local sizeW, sizeH = state.uiW, state.uiH

	local function syncDragBar()
		if not Rayfield:IsVisible() then
			return
		end
		local p = main.Position
		local want = UDim2.new(p.X.Scale, p.X.Offset, p.Y.Scale, p.Y.Offset + main.Size.Y.Offset / 2 + BAR_GAP)
		if dragBar.Position ~= want then
			dragBar.Position = want
		end
	end

	track(main:GetPropertyChangedSignal("Size"):Connect(function()
		local s = main.Size
		if s.X.Scale == 0 and s.Y.Scale == 0 and s.X.Offset == RAYFIELD_W and s.Y.Offset == RAYFIELD_H
			and (sizeW ~= RAYFIELD_W or sizeH ~= RAYFIELD_H) then
			main.Size = UDim2.fromOffset(sizeW, sizeH)
			return
		end
		syncDragBar()
	end))
	track(main:GetPropertyChangedSignal("Position"):Connect(syncDragBar))
	track(dragBar:GetPropertyChangedSignal("Position"):Connect(syncDragBar))

	-- Changes the window size keeping the centre where it is (used by the config loader).
	function HUB_LAYOUT.apply(w, h)
		sizeW = math.clamp(tonumber(w) or sizeW, MIN_W, 1400)
		sizeH = math.clamp(tonumber(h) or sizeH, MIN_H, 1000)
		state.uiW, state.uiH = sizeW, sizeH
		main.Size = UDim2.fromOffset(sizeW, sizeH)
		syncDragBar()
	end
	HUB_LAYOUT.apply(sizeW, sizeH)

	-- Four invisible corner handles. The window is resized by changing its real Size (so more of the tab fits when it is
	-- bigger) and Position is only nudged by half of the size change, so the opposite corner stays under the cursor.
	local corners = {
		{ name = "NW", dx = -1, dy = -1, pos = UDim2.new(0, 0, 0, 0), anchor = Vector2.new(0, 0) },
		{ name = "NE", dx = 1, dy = -1, pos = UDim2.new(1, 0, 0, 0), anchor = Vector2.new(1, 0) },
		{ name = "SW", dx = -1, dy = 1, pos = UDim2.new(0, 0, 1, 0), anchor = Vector2.new(0, 1) },
		{ name = "SE", dx = 1, dy = 1, pos = UDim2.new(1, 0, 1, 0), anchor = Vector2.new(1, 1) },
	}
	local active = nil
	for _, c in ipairs(corners) do
		local old = main:FindFirstChild("JSHubResize" .. c.name)
		if old then
			old:Destroy()
		end
		local handle = Instance.new("TextButton")
		handle.Name = "JSHubResize" .. c.name
		handle.AnchorPoint = c.anchor
		handle.Position = c.pos
		handle.Size = UDim2.fromOffset(14, 14)
		handle.BackgroundTransparency = 1
		handle.AutoButtonColor = false
		handle.Text = ""
		handle.ZIndex = 999
		handle.Parent = main
		track(handle.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 then
				active = {
					dx = c.dx,
					dy = c.dy,
					mouse = UserInputService:GetMouseLocation(),
					w = sizeW,
					h = sizeH,
					pos = main.Position,
				}
			end
		end))
	end

	track(UserInputService.InputChanged:Connect(function(input)
		if not active or input.UserInputType ~= Enum.UserInputType.MouseMovement then
			return
		end
		local cam = workspace.CurrentCamera
		local vp = cam and cam.ViewportSize or Vector2.new(1920, 1080)
		local d = UserInputService:GetMouseLocation() - active.mouse
		local newW = math.clamp(active.w + active.dx * d.X, MIN_W, math.max(MIN_W, vp.X - 40))
		local newH = math.clamp(active.h + active.dy * d.Y, MIN_H, math.max(MIN_H, vp.Y - 40))
		sizeW, sizeH = newW, newH
		state.uiW, state.uiH = newW, newH
		main.Size = UDim2.fromOffset(newW, newH)
		main.Position = UDim2.new(
			active.pos.X.Scale,
			active.pos.X.Offset + active.dx * (newW - active.w) / 2,
			active.pos.Y.Scale,
			active.pos.Y.Offset + active.dy * (newH - active.h) / 2
		)
	end))
	track(UserInputService.InputEnded:Connect(function(input)
		if active and input.UserInputType == Enum.UserInputType.MouseButton1 then
			active = nil
		end
	end))

	-- Rayfield re-centres the window when it is shown again.
	local hiddenAt = nil
	track(main:GetPropertyChangedSignal("Visible"):Connect(function()
		if not main.Visible then
			hiddenAt = main.Position
		elseif hiddenAt then
			main.Position = hiddenAt
			task.delay(0.6, syncDragBar)
		end
	end))

	-- Rayfield tweens the top bar to a fixed width on show / hide, which would ignore resizing.
	local topbar = main:FindFirstChild("Topbar")
	if topbar then
		local function fitTopbar()
			local want = UDim2.new(1, 0, 0, topbar.Size.Y.Offset)
			if topbar.Size ~= want then
				topbar.Size = want
			end
		end
		track(topbar:GetPropertyChangedSignal("Size"):Connect(fitTopbar))
		fitTopbar()
	end

	-- The game's M1 is an InputAction that fires through GUI, so it is off while the cursor is on the hub.
	local inputs = ReplicatedStorage:FindFirstChild("Inputs")
	local combatContext = inputs and inputs:FindFirstChild("Combat")
	local m1 = combatContext and combatContext:FindFirstChild("Move_M1")
	if m1 then
		local blocking = false
		local function isOver(object, mouse)
			local pos, size = object.AbsolutePosition, object.AbsoluteSize
			return object.Visible and mouse.X >= pos.X and mouse.X <= pos.X + size.X
				and mouse.Y >= pos.Y and mouse.Y <= pos.Y + size.Y
		end
		local function setBlocking(on)
			if on ~= blocking then
				blocking = on
				m1.Enabled = not on
			end
		end
		track(RunService.RenderStepped:Connect(function()
			-- A held button keeps the state it started with, so dragging the window never turns into a hit.
			if UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) then
				return
			end
			local mouse = UserInputService:GetMouseLocation()
			if not gui.IgnoreGuiInset then
				mouse -= game:GetService("GuiService"):GetGuiInset()
			end
			-- In shiftlock the cursor is pinned to the centre and cannot use the UI.
			setBlocking(gui.Enabled and UserInputService.MouseBehavior ~= Enum.MouseBehavior.LockCenter
				and (isOver(main, mouse) or isOver(dragBar, mouse)))
		end))
		HOOK_UNDO[#HOOK_UNDO + 1] = function()
			setBlocking(false)
		end
	end

	-- The top bar's hide button gets the same instant hide, as long as there is a key to bring the window back.
	local hideButton = topbar and topbar:FindFirstChild("Hide")
	if hideButton and type(getconnections) == "function" then
		for _, connection in ipairs(getconnections(hideButton.MouseButton1Click)) do
			connection:Disable()
		end
		track(hideButton.MouseButton1Click:Connect(function()
			if state.keyHide ~= "" then
				gui.Enabled = false
			else
				Rayfield:SetVisibility(false)
			end
		end))
	end

	-- Slider tracks are CanvasGroups that draw past the scroll area, so one that is not fully inside is hidden.
	local canvasGroups = {}
	local function addCanvasGroup(object)
		if object:IsA("CanvasGroup") then
			canvasGroups[object] = true
		end
	end
	for _, object in ipairs(elements:GetDescendants()) do
		addCanvasGroup(object)
	end
	track(elements.DescendantAdded:Connect(addCanvasGroup))
	track(RunService.RenderStepped:Connect(function()
		if not gui.Enabled or not main.Visible then
			return
		end
		local low = elements.AbsolutePosition
		local high = low + elements.AbsoluteSize
		for group in pairs(canvasGroups) do
			if not group.Parent then
				canvasGroups[group] = nil
			else
				local pos, size = group.AbsolutePosition, group.AbsoluteSize
				local inside = pos.X >= low.X - 1 and pos.Y >= low.Y - 1
					and pos.X + size.X <= high.X + 1 and pos.Y + size.Y <= high.Y + 1
				if group.Visible ~= inside then
					group.Visible = inside
				end
			end
		end
	end))
end)
if not okLayout then
	warn("[JumpShowdownHub] Window layout setup failed:", errLayout)
end

-- =====================================================================================================================
-- Control helpers: every control below registers itself in CFG_MGR.bindings, so the Configs tab saves and restores it.
-- =====================================================================================================================
local function reg(key, kind, obj)
	if obj then
		CFG_MGR.bindings[key] = { kind = kind, obj = obj }
	end
	return obj
end

local function addToggle(tab, name, key, onChange)
	return reg(key, "Toggle", tab:CreateToggle({
		Name = name,
		CurrentValue = state[key],
		Callback = function(val)
			state[key] = val
			if onChange then
				onChange(val)
			end
		end,
	}))
end

local function addSlider(tab, name, key, minV, maxV, step, onChange, suffix)
	return reg(key, "Slider", tab:CreateSlider({
		Name = name,
		Range = { minV, maxV },
		Increment = step,
		Suffix = suffix or "",
		CurrentValue = state[key],
		Callback = function(val)
			state[key] = val
			if onChange then
				onChange(val)
			end
		end,
	}))
end

-- multi = true keeps a list of strings in state[key]; otherwise a single string.
local function addDropdown(tab, name, key, options, multi, onChange)
	local current = state[key]
	if type(current) ~= "table" then
		current = { current }
	end
	return reg(key, "Dropdown", tab:CreateDropdown({
		Name = name,
		Options = options,
		CurrentOption = current,
		MultipleOptions = multi == true,
		Callback = function(opt)
			if multi then
				state[key] = type(opt) == "table" and opt or { opt }
			else
				state[key] = type(opt) == "table" and opt[1] or opt
			end
			if onChange then
				onChange(state[key])
			end
		end,
	}))
end

-- Free-number text box: any whole number >= minV, no upper limit. Text that is not a valid number restores the last good value.
local function addNumberInput(tab, name, key, minV, onChange)
	local ctrl
	local function restore()
		if ctrl then
			pcall(function()
				ctrl:Set(tostring(state[key]))
			end)
		end
	end
	ctrl = reg(key, "Input", tab:CreateInput({
		Name = name,
		CurrentValue = tostring(state[key]),
		PlaceholderText = tostring(state[key]),
		RemoveTextAfterFocusLost = false,
		Callback = function(text)
			local n = tonumber(text)
			if not n or n ~= n or n == math.huge or n == -math.huge or n < minV then
				if tostring(text) ~= tostring(state[key]) then
					restore()
				end
				return
			end
			n = math.floor(n)
			state[key] = n
			if onChange then
				onChange(n)
			end
		end,
	}))
	restore()
	return ctrl
end

-- Rebuilds a single-choice dropdown's options and falls back when the saved choice no longer exists.
local function refreshChoice(ctrl, key, options, fallback)
	if not ctrl then
		return
	end
	pcall(function()
		ctrl:Refresh(options)
	end)
	if not table.find(options, state[key]) then
		state[key] = fallback
		pcall(function()
			ctrl:Set({ fallback })
		end)
	end
end

-- =====================================================================================================================
-- Key binds (Utility tab). Names are KeyCode names; "" means unbound.
-- =====================================================================================================================
local KEY_BUTTONS = {} -- stateKey -> { btn = ..., title = ... }
local keyListening = false
local lastBindAt = 0

local function keyLabel(title, key)
	local name = state[key]
	return string.format("%s: %s", title, (name ~= nil and name ~= "") and name or "None")
end

local function refreshKeyLabels()
	for key, info in pairs(KEY_BUTTONS) do
		pcall(function()
			info.btn:Set(keyLabel(info.title, key))
		end)
	end
end

local function addKeybindButton(tab, title, key)
	local btn
	btn = tab:CreateButton({
		Name = keyLabel(title, key),
		Callback = function()
			if keyListening then
				return
			end
			keyListening = true
			pcall(function()
				btn:Set(title .. ": press a key (Esc = none)")
			end)
			local conn
			conn = UserInputService.InputBegan:Connect(function(input)
				if input.UserInputType ~= Enum.UserInputType.Keyboard then
					return
				end
				conn:Disconnect()
				if input.KeyCode == Enum.KeyCode.Escape then
					state[key] = ""
				else
					state[key] = input.KeyCode.Name
				end
				lastBindAt = os.clock()
				keyListening = false
				pcall(function()
					btn:Set(keyLabel(title, key))
				end)
			end)
		end,
	})
	KEY_BUTTONS[key] = { btn = btn, title = title }
	return btn
end

local KEY_ACTIONS = {
	keyHide = function()
		pcall(function()
			local gui = CFG_MGR.mainFrame and CFG_MGR.mainFrame.Parent
			-- Switching the ScreenGui is instant; Rayfield's own show / hide tweens the whole window.
			if gui and Rayfield:IsVisible() then
				gui.Enabled = not gui.Enabled
			else
				Rayfield:SetVisibility(not Rayfield:IsVisible())
			end
		end)
	end,
	keyInvis = function()
		setInvisibilityEnabled(not state.invisEnabled, false)
	end,
	keyRespawn = function()
		triggerReset()
	end,
	keyInstantRespawn = function()
		triggerInstantRespawn(true)
	end,
}

track(UserInputService.InputBegan:Connect(function(input, processed)
	if processed or keyListening or os.clock() - lastBindAt < 0.3 then
		return
	end
	if input.UserInputType ~= Enum.UserInputType.Keyboard then
		return
	end
	local name = input.KeyCode.Name
	for stateKey, action in pairs(KEY_ACTIONS) do
		if state[stateKey] ~= "" and state[stateKey] == name then
			task.spawn(action)
		end
	end
end))

local function rejoinCurrentServer()
	Rayfield:Notify({
		Title = "Server",
		Content = "Rejoining current server...",
		Duration = 3,
	})
	task.defer(function()
		local ok = false
		if game.JobId and game.JobId ~= "" then
			ok = pcall(function()
				TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, LocalPlayer)
			end)
		end
		if not ok then
			pcall(function()
				TeleportService:Teleport(game.PlaceId, LocalPlayer)
			end)
		end
	end)
end

-- Live portal as seen in this game: workspace.Visuals.Portal, an invisible Part with a "PortalLoop" sound and enabled
-- particle emitters.
local function findActiveConqueredPortal()
	local visuals = workspace:FindFirstChild("Visuals")
	for _, part in ipairs(visuals and visuals:GetChildren() or {}) do
		if part.Name == "Portal" and part:IsA("BasePart") and part:FindFirstChild("PortalLoop") then
			for _, d in ipairs(part:GetDescendants()) do
				if d:IsA("ParticleEmitter") and d.Enabled then
					return part, part.CFrame
				end
			end
		end
	end
	return nil, nil
end

-- =====================================================================================================================
-- ESP window: same layout as the JSD ESP window (header, Items / Settings tabs, item rows with a TP button).
-- Only the Items tab is kept (no Autofind). The Settings tab has one control: the window colour.
-- Layout numbers (230x272 window, 28 px header, 24 px tab bar, 28 px rows, 40x18 TP button, 6x6 colour square) were read from
-- the live JSD ESP window. The font is not known, so GothamBold / Gotham are used.
-- =====================================================================================================================
local ESP_WIN = { gui = nil, conns = {}, token = 0, themed = {}, theme = nil }

do
	local GuiService = game:GetService("GuiService")
	local WIN_W, HEAD_H, TAB_H, BODY_H = 230, 28, 24, 220
	local PAL_H, PAL_ROWS = 110, 24

	local function hexToColor(hex)
		local r, g, b = tostring(hex or ""):match("^#?(%x%x)(%x%x)(%x%x)$")
		if not r then
			return Color3.fromRGB(180, 60, 255)
		end
		return Color3.fromRGB(tonumber(r, 16), tonumber(g, 16), tonumber(b, 16))
	end

	local function colorToHex(c)
		return string.format("%02X%02X%02X", math.floor(c.R * 255 + 0.5), math.floor(c.G * 255 + 0.5), math.floor(c.B * 255 + 0.5))
	end

	-- One picked colour drives the whole window. Saturation and brightness are clamped so outlines stay vibrant.
	local function buildTheme(raw)
		local h, s, v = raw:ToHSV()
		s = math.clamp(s, 0.55, 1)
		v = math.clamp(v, 0.6, 1)
		return {
			accent = Color3.fromHSV(h, s, v),
			sep = Color3.fromHSV(h, math.min(1, s + 0.09), 0.78 * v),
			btn = Color3.fromHSV(h, 1, 0.51 * v),
			bg = Color3.fromHSV(h, 0.75, 0.063),
			header = Color3.fromHSV(h, 0.89, 0.149),
			tabbar = Color3.fromHSV(h, 0.92, 0.094),
			row = Color3.fromHSV(h, 0.85, 0.102),
			text = Color3.fromHSV(h, 0.33, 1),
			muted = Color3.fromHSV(h, 0.5, 0.71),
		}
	end

	-- Palette: x = hue, top half goes white -> full colour, bottom half goes full colour -> black.
	local function paletteColor(x, y)
		local h = math.clamp(x, 0, 0.9999)
		if y < 0.5 then
			return Color3.fromHSV(h, y * 2, 1)
		end
		return Color3.fromHSV(h, 1, 1 - (y - 0.5) * 2)
	end

	ESP_WIN.theme = buildTheme(hexToColor(state.themeHex))

	-- World-event weapons crate. From the game's DeadDrop / HotProperty modules: the client drops a part named
	-- "fallingcrate" into workspace.Visuals, tweens it onto the landing spot, and players carry "HoldingCrate".
	do
		local landedClone, cratePart = nil, nil
		local visuals = workspace:FindFirstChild("Visuals")

		local function findPartAt(pos)
			local skip = { visuals, workspace:FindFirstChild("Map") }
			for _, p in ipairs(game:GetService("Players"):GetPlayers()) do
				if p.Character then
					skip[#skip + 1] = p.Character
				end
			end
			local params = OverlapParams.new()
			params.FilterType = Enum.RaycastFilterType.Exclude
			params.FilterDescendantsInstances = skip
			local best, bestDist = nil, math.huge
			for _, part in ipairs(workspace:GetPartBoundsInRadius(pos, 6, params)) do
				local dist = (part.Position - pos).Magnitude
				if part.Transparency == 0 and dist < bestDist then
					best, bestDist = part, dist
				end
			end
			return best
		end

		local function watch(obj)
			if obj.Name ~= "fallingcrate" or not obj:IsA("BasePart") then
				return
			end
			task.spawn(function()
				local prev = obj.Position
				while obj.Parent do
					task.wait(0.25)
					local now = obj.Position
					if (now - prev).Magnitude < 0.05 then
						landedClone = obj
						cratePart = findPartAt(now)
						return
					end
					prev = now
				end
			end)
		end

		if visuals then
			track(visuals.ChildAdded:Connect(watch))
			for _, child in ipairs(visuals:GetChildren()) do
				watch(child)
			end
		end

		-- Returns cframe, description while a crate is in the map, otherwise nil.
		function ESP_WIN.findCrate()
			for _, p in ipairs(game:GetService("Players"):GetPlayers()) do
				local root = p ~= LocalPlayer and p:GetAttribute("HoldingCrate") and p.Character
					and p.Character:FindFirstChild("HumanoidRootPart")
				if root then
					return root.CFrame, "carried by " .. p.Name
				end
			end
			if cratePart and cratePart:IsDescendantOf(workspace) then
				return cratePart.CFrame, "crate"
			end
			if landedClone and landedClone:IsDescendantOf(workspace) then
				return landedClone.CFrame, "landing spot"
			end
			return nil
		end
	end

	local function guiParent()
		if type(gethui) == "function" then
			local ok, h = pcall(gethui)
			if ok and h then
				return h
			end
		end
		local okCore = pcall(function()
			return CoreGui.Name
		end)
		if okCore then
			return CoreGui
		end
		return PlayerGui
	end

	local function newInst(class, props, parent)
		local inst = Instance.new(class)
		for k, v in pairs(props) do
			inst[k] = v
		end
		inst.Parent = parent
		return inst
	end

	-- Re-colours the open window from state.themeHex. Item rows are rebuilt by the refresh loop.
	function ESP_WIN.applyTheme()
		ESP_WIN.theme = buildTheme(hexToColor(state.themeHex))
		if not ESP_WIN.gui then
			return
		end
		for _, t in ipairs(ESP_WIN.themed) do
			if t[1].Parent then
				t[1][t[2]] = ESP_WIN.theme[t[3]]
			end
		end
		if ESP_WIN.onTheme then
			ESP_WIN.onTheme()
		end
	end

	function ESP_WIN.destroy()
		ESP_WIN.token += 1
		for _, c in ipairs(ESP_WIN.conns) do
			pcall(function()
				c:Disconnect()
			end)
		end
		table.clear(ESP_WIN.conns)
		table.clear(ESP_WIN.themed)
		ESP_WIN.onTheme = nil
		if ESP_WIN.releaseKeyListen then
			ESP_WIN.releaseKeyListen()
			ESP_WIN.releaseKeyListen = nil
		end
		if ESP_WIN.gui then
			pcall(function()
				ESP_WIN.gui:Destroy()
			end)
			ESP_WIN.gui = nil
		end
		state.espWindowOpen = false
	end

	-- Sound id, volume 1 and speed 1 were captured from the JSD ESP window detecting a test item.
	function ESP_WIN.playDetectSound()
		if state.espSoundVolume <= 0 then
			return
		end
		local sound = newInst("Sound", {
			Name = "JSHubItemDetect",
			SoundId = "rbxassetid://140047654906018",
			Volume = math.clamp(state.espSoundVolume, 0, 3),
		}, game:GetService("SoundService"))
		sound:Play()
		game:GetService("Debris"):AddItem(sound, 10)
	end

	function ESP_WIN.create()
		if ESP_WIN.gui then
			return
		end
		local parent = guiParent()
		local old = parent:FindFirstChild("JSHubEspWindow")
		if old then
			old:Destroy()
		end

		ESP_WIN.token += 1
		local myToken = ESP_WIN.token
		local themed = ESP_WIN.themed
		table.clear(themed)

		local function T(inst, prop, key)
			themed[#themed + 1] = { inst, prop, key }
			inst[prop] = ESP_WIN.theme[key]
			return inst
		end

		local gui = newInst("ScreenGui", {
			Name = "JSHubEspWindow",
			ResetOnSpawn = false,
			IgnoreGuiInset = true,
			DisplayOrder = 100,
			ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		}, parent)
		ESP_WIN.gui = gui
		state.espWindowOpen = true

		local main = newInst("Frame", {
			Name = "Main",
			Size = UDim2.fromOffset(WIN_W, HEAD_H + TAB_H + BODY_H),
			Position = UDim2.new(1, -248, 0.5, -136),
			BackgroundTransparency = 0.38,
			BorderSizePixel = 0,
			Active = true,
		}, gui)
		T(main, "BackgroundColor3", "bg")
		local stroke = newInst("UIStroke", { Thickness = 1.5 }, main)
		T(stroke, "Color", "accent")

		-- Header (drag handle, title, minimise)
		local header = newInst("Frame", {
			Name = "Header",
			Size = UDim2.new(1, 0, 0, HEAD_H),
			BackgroundTransparency = 0.28,
			BorderSizePixel = 0,
		}, main)
		T(header, "BackgroundColor3", "header")
		local headLine = newInst("Frame", {
			Size = UDim2.new(1, 0, 0, 1),
			Position = UDim2.new(0, 0, 1, -1),
			BorderSizePixel = 0,
		}, header)
		T(headLine, "BackgroundColor3", "accent")
		local title = newInst("TextLabel", {
			Size = UDim2.new(1, -30, 1, 0),
			Position = UDim2.fromOffset(8, 0),
			BackgroundTransparency = 1,
			Text = "JSD ESP",
			Font = Enum.Font.GothamBold,
			TextSize = 12,
			TextXAlignment = Enum.TextXAlignment.Left,
		}, header)
		T(title, "TextColor3", "accent")
		local minBtn = newInst("TextButton", {
			Size = UDim2.fromOffset(22, 18),
			Position = UDim2.new(1, -24, 0.5, -9),
			BackgroundTransparency = 1,
			Text = "_",
			Font = Enum.Font.GothamBold,
			TextSize = 14,
			AutoButtonColor = false,
		}, header)
		T(minBtn, "TextColor3", "muted")

		-- Tab bar
		local tabBar = newInst("Frame", {
			Name = "TabBar",
			Position = UDim2.fromOffset(0, HEAD_H),
			Size = UDim2.new(1, 0, 0, TAB_H),
			BackgroundTransparency = 0.3,
			BorderSizePixel = 0,
		}, main)
		T(tabBar, "BackgroundColor3", "tabbar")

		T(newInst("Frame", {
			Size = UDim2.new(1, 0, 0, 1),
			Position = UDim2.new(0, 0, 1, -1),
			BackgroundTransparency = 0.4,
			BorderSizePixel = 0,
		}, tabBar), "BackgroundColor3", "sep")

		local body = newInst("Frame", {
			Name = "Body",
			Position = UDim2.fromOffset(0, HEAD_H + TAB_H),
			Size = UDim2.new(1, 0, 0, BODY_H),
			BackgroundTransparency = 1,
			ClipsDescendants = true,
		}, main)

		local pages, tabButtons = {}, {}
		local shows = {} -- settings controls that re-read state after a config load
		local activeTab = "Items"
		local function selectTab(name)
			activeTab = name
			for tabName, b in pairs(tabButtons) do
				local on = tabName == name
				b.label.TextColor3 = on and ESP_WIN.theme.accent or ESP_WIN.theme.muted
				b.underline.Visible = on
				b.underline.BackgroundColor3 = ESP_WIN.theme.accent
				pages[tabName].Visible = on
			end
		end
		local TAB_NAMES = { "Items", "Settings" }
		for i, tabName in ipairs(TAB_NAMES) do
			local btn = newInst("TextButton", {
				Size = UDim2.fromOffset(76, TAB_H),
				Position = UDim2.fromOffset((i - 1) * 77, 0),
				BackgroundTransparency = 1,
				Text = "",
				AutoButtonColor = false,
			}, tabBar)
			local label = newInst("TextLabel", {
				Size = UDim2.fromScale(1, 1),
				BackgroundTransparency = 1,
				Text = tabName,
				Font = Enum.Font.GothamBold,
				TextSize = 11,
			}, btn)
			local underline = newInst("Frame", {
				Size = UDim2.new(0.7, 0, 0, 2),
				Position = UDim2.new(0.15, 0, 1, -2),
				BorderSizePixel = 0,
			}, btn)
			local sepLine = newInst("Frame", {
				Size = UDim2.new(0, 1, 0.5, 0),
				Position = UDim2.new(1, 0, 0.25, 0),
				BackgroundTransparency = 0.5,
				BorderSizePixel = 0,
			}, btn)
			T(sepLine, "BackgroundColor3", "sep")
			tabButtons[tabName] = { label = label, underline = underline }
			table.insert(ESP_WIN.conns, btn.MouseButton1Click:Connect(function()
				selectTab(tabName)
			end))
			pages[tabName] = newInst("Frame", {
				Name = tabName,
				Size = UDim2.fromScale(1, 1),
				BackgroundTransparency = 1,
				Visible = false,
			}, body)
		end

		-- ---------------------------------------------------------------------------------------------------------
		-- Items page
		-- ---------------------------------------------------------------------------------------------------------
		local scroll = newInst("ScrollingFrame", {
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ScrollBarThickness = 3,
			CanvasSize = UDim2.new(),
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
		}, pages.Items)
		T(scroll, "ScrollBarImageColor3", "accent")
		newInst("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder }, scroll)

		local lastSig = nil
		local function clearRows()
			for _, c in ipairs(scroll:GetChildren()) do
				if c:IsA("GuiObject") then
					c:Destroy()
				end
			end
		end

		-- Momentum must not survive a TP, and anti-fling immunity is only borrowed for the jump.
		local immunityToken, immunityBefore, immunityHeld = 0, nil, false
		local function pivotStill(char, cf)
			if not immunityHeld then
				immunityBefore = LocalPlayer:GetAttribute("AntiFling_Immunity")
				immunityHeld = true
			end
			immunityToken += 1
			local token = immunityToken
			LocalPlayer:SetAttribute("AntiFling_Immunity", true)
			local root = char:FindFirstChild("HumanoidRootPart")
			local function stop()
				if root and root.Parent then
					root.AssemblyLinearVelocity = Vector3.zero
					root.AssemblyAngularVelocity = Vector3.zero
				end
			end
			stop()
			char:PivotTo(cf)
			stop()
			task.delay(1.5, function()
				if token ~= immunityToken then
					return
				end
				immunityHeld = false
				local stillNeeded = isAnyVelMultOverOne() or state.invisEnabled
				LocalPlayer:SetAttribute("AntiFling_Immunity", stillNeeded and true or immunityBefore)
			end)
		end

		local function teleportToItem(info)
			local char = LocalPlayer.Character
			if char and info.part and info.part.Parent then
				pivotStill(char, info.part.CFrame + Vector3.new(0, 2.5, 0))
			end
		end

		local function refreshItems(force)
			local list = {}
			for idx, info in ipairs(getSpawnedItems()) do
				list[#list + 1] = { info = info, name = info.tool.Name, idx = idx }
			end
			table.sort(list, function(a, b)
				local pa, pb = ITEM_PRIORITY[a.name] or 999, ITEM_PRIORITY[b.name] or 999
				if pa ~= pb then
					return pa < pb
				end
				if a.name ~= b.name then
					return a.name < b.name
				end
				return a.idx < b.idx
			end)
			local parts = {}
			for _, e in ipairs(list) do
				parts[#parts + 1] = e.name
			end
			local hasPortal = findActiveConqueredPortal() ~= nil
			local hasCrate = ESP_WIN.findCrate() ~= nil
			local sig = table.concat(parts, "\n") .. "|" .. tostring(hasPortal) .. tostring(hasCrate)
			-- Same names in the same order: only the instances can differ, so compare them too.
			local same = not force and sig == lastSig and ESP_WIN.lastList and #ESP_WIN.lastList == #list
			if same then
				for i, e in ipairs(list) do
					if ESP_WIN.lastList[i].info.tool ~= e.info.tool then
						same = false
						break
					end
				end
			end
			if same then
				return
			end
			lastSig = sig
			ESP_WIN.lastList = list
			clearRows()

			local th = ESP_WIN.theme
			local function addRow(order, name, color, onTp)
				local row = newInst("Frame", {
					Size = UDim2.new(1, 0, 0, 28),
					BackgroundColor3 = th.row,
					BackgroundTransparency = 0.42,
					BorderSizePixel = 0,
					LayoutOrder = order,
				}, scroll)
				newInst("Frame", {
					Size = UDim2.new(1, 0, 0, 1),
					Position = UDim2.new(0, 0, 1, -1),
					BackgroundColor3 = th.sep,
					BackgroundTransparency = 0.6,
					BorderSizePixel = 0,
				}, row)
				local dot = newInst("Frame", {
					Size = UDim2.fromOffset(6, 6),
					Position = UDim2.new(0, 7, 0.5, -3),
					BackgroundColor3 = color,
					BorderSizePixel = 0,
				}, row)
				if name == "Cursed Technique Scroll" then
					RAINBOW.dots[dot] = true
				end
				newInst("TextLabel", {
					Size = UDim2.new(1, -66, 1, 0),
					Position = UDim2.fromOffset(18, 0),
					BackgroundTransparency = 1,
					Text = name,
					Font = Enum.Font.GothamBold,
					TextSize = 11,
					TextXAlignment = Enum.TextXAlignment.Left,
					TextTruncate = Enum.TextTruncate.AtEnd,
					TextColor3 = th.text,
				}, row)
				local tp = newInst("TextButton", {
					Size = UDim2.fromOffset(40, 18),
					Position = UDim2.new(1, -44, 0.5, -9),
					BackgroundColor3 = th.btn,
					BackgroundTransparency = 0.3,
					BorderSizePixel = 0,
					Text = "TP",
					Font = Enum.Font.GothamBold,
					TextSize = 10,
					TextColor3 = th.text,
					AutoButtonColor = true,
				}, row)
				newInst("UIStroke", { Color = th.accent, Thickness = 1 }, tp)
				-- Not stored in ESP_WIN.conns: destroying the row disconnects it, so rebuilds do not pile up connections.
				tp.MouseButton1Click:Connect(onTp)
			end

			local function teleportTo(cf)
				local char = LocalPlayer.Character
				if not char then
					return false
				end
				pivotStill(char, cf + Vector3.new(0, 3, 0))
				return true
			end

			-- World teleports are pinned above the items, listed only while the object is in the map.
			if hasPortal then
				addRow(1, "Conquered Portal", Color3.fromRGB(0, 255, 255), function()
					local portal, cf = findActiveConqueredPortal()
					if not (portal and cf and teleportTo(cf)) then
						Rayfield:Notify({ Title = "Portal", Content = "The portal is no longer in the map.", Duration = 3 })
					end
				end)
			end
			if hasCrate then
				addRow(2, "Crate (World Event)", Color3.fromRGB(150, 90, 40), function()
					local cf, what = ESP_WIN.findCrate()
					if cf and teleportTo(cf) then
						Rayfield:Notify({ Title = "Crate", Content = "Teleported: " .. what .. ".", Duration = 3 })
					else
						Rayfield:Notify({ Title = "Crate", Content = "The crate is no longer in the map.", Duration = 3 })
					end
				end)
			end

			if #list == 0 and not (hasPortal or hasCrate) then
				newInst("TextLabel", {
					Size = UDim2.new(1, 0, 0, 28),
					BackgroundTransparency = 1,
					Text = "No items found",
					Font = Enum.Font.Gotham,
					TextSize = 11,
					TextColor3 = th.muted,
					LayoutOrder = 3,
				}, scroll)
				return
			end
			for i, e in ipairs(list) do
				addRow(i + 2, e.name, getItemColor(e.name), function()
					teleportToItem(e.info)
				end)
			end
		end

		-- ---------------------------------------------------------------------------------------------------------
		-- Settings page: one colour square; pressing it opens the palette, pressing the palette sets the theme.
		-- ---------------------------------------------------------------------------------------------------------
		local setPage = newInst("ScrollingFrame", {
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ScrollBarThickness = 3,
			CanvasSize = UDim2.new(),
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
		}, pages.Settings)
		T(setPage, "ScrollBarImageColor3", "accent")
		newInst("UIListLayout", { Padding = UDim.new(0, 10), SortOrder = Enum.SortOrder.LayoutOrder }, setPage)
		newInst("UIPadding", {
			PaddingTop = UDim.new(0, 10),
			PaddingBottom = UDim.new(0, 10),
			PaddingLeft = UDim.new(0, 10),
			PaddingRight = UDim.new(0, 10),
		}, setPage)

		local order = 0
		local function place(class, props)
			order += 1
			props.LayoutOrder = order
			props.BorderSizePixel = 0
			return newInst(class, props, setPage)
		end
		local function section(text)
			T(place("TextLabel", {
				Size = UDim2.new(1, 0, 0, 14),
				BackgroundTransparency = 1,
				Text = text,
				Font = Enum.Font.GothamBold,
				TextSize = 10,
				TextXAlignment = Enum.TextXAlignment.Left,
			}), "TextColor3", "muted")
		end
		local function settingRow(text, height)
			local row = place("Frame", { Size = UDim2.new(1, 0, 0, height or 30), BackgroundTransparency = 0.42 })
			T(row, "BackgroundColor3", "row")
			T(newInst("UIStroke", { Thickness = 1 }, row), "Color", "sep")
			T(newInst("TextLabel", {
				Size = UDim2.new(1, -80, 0, 30),
				Position = UDim2.fromOffset(8, 0),
				BackgroundTransparency = 1,
				Text = text,
				Font = Enum.Font.Gotham,
				TextSize = 11,
				TextXAlignment = Enum.TextXAlignment.Left,
			}, row), "TextColor3", "text")
			return row
		end
		local function rowButton(row, width)
			local b = newInst("TextButton", {
				Size = UDim2.fromOffset(width, 20),
				Position = UDim2.new(1, -width - 6, 0, 5),
				BackgroundTransparency = 0.2,
				BorderSizePixel = 0,
				Font = Enum.Font.GothamBold,
				TextSize = 11,
				AutoButtonColor = false,
			}, row)
			T(b, "BackgroundColor3", "btn")
			T(b, "TextColor3", "accent")
			T(newInst("UIStroke", { Thickness = 1, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, b), "Color", "accent")
			return b
		end
		local function onOff(text, key)
			local b = rowButton(settingRow(text), 52)
			local function show()
				b.Text = state[key] and "ON" or "OFF"
				b.BackgroundTransparency = state[key] and 0.2 or 0.7
			end
			show()
			shows[#shows + 1] = show
			table.insert(ESP_WIN.conns, b.MouseButton1Click:Connect(function()
				state[key] = not state[key]
				show()
			end))
		end

		section("HIDE KEYBIND")
		local keyBtn = rowButton(settingRow("Toggle GUI"), 68)
		local listening = false
		local function showKey()
			keyBtn.Text = listening and "..." or (state.espWinKey ~= "" and state.espWinKey or "None")
		end
		shows[#shows + 1] = showKey
		showKey()
		table.insert(ESP_WIN.conns, keyBtn.MouseButton1Click:Connect(function()
			if not keyListening then
				listening, keyListening = true, true
				showKey()
			end
		end))
		table.insert(ESP_WIN.conns, UserInputService.InputBegan:Connect(function(input)
			if listening and input.UserInputType == Enum.UserInputType.Keyboard then
				-- Escape keeps the old key, Backspace unbinds.
				if input.KeyCode == Enum.KeyCode.Backspace then
					state.espWinKey = ""
				elseif input.KeyCode ~= Enum.KeyCode.Escape then
					state.espWinKey = input.KeyCode.Name
				end
				listening, lastBindAt = false, os.clock()
				keyListening = false
				showKey()
			end
		end))
		ESP_WIN.releaseKeyListen = function()
			if listening then
				listening, keyListening = false, false
			end
		end

		section("BACKPACK ESP")
		onOff("Show in backpacks", "espBackpack")

		section("DETECTION SOUND")
		onOff("Item sound", "espSound")
		local volRow = settingRow("Volume", 46)
		local volText = T(newInst("TextLabel", {
			Size = UDim2.fromOffset(60, 30),
			Position = UDim2.new(1, -68, 0, 0),
			BackgroundTransparency = 1,
			Font = Enum.Font.GothamBold,
			TextSize = 11,
			TextXAlignment = Enum.TextXAlignment.Right,
		}, volRow), "TextColor3", "accent")
		local bar = newInst("TextButton", {
			Size = UDim2.new(1, -16, 0, 14),
			Position = UDim2.fromOffset(8, 28),
			BackgroundTransparency = 1,
			Text = "",
			AutoButtonColor = false,
		}, volRow)
		T(newInst("Frame", { Size = UDim2.new(1, 0, 0, 4), Position = UDim2.new(0, 0, 0.5, -2), BorderSizePixel = 0 }, bar),
			"BackgroundColor3", "btn")
		local fill = T(newInst("Frame", { Position = UDim2.new(0, 0, 0.5, -2), BorderSizePixel = 0 }, bar),
			"BackgroundColor3", "accent")
		local function showVolume()
			local v = math.clamp(state.espSoundVolume, 0, 3)
			volText.Text = string.format("%.1fx", v)
			fill.Size = UDim2.new(v / 3, 0, 0, 4)
		end
		shows[#shows + 1] = showVolume
		showVolume()
		local sliding = false
		local function slide(x)
			if bar.AbsoluteSize.X > 0 then
				local rel = math.clamp((x - bar.AbsolutePosition.X) / bar.AbsoluteSize.X, 0, 1)
				state.espSoundVolume = math.floor(rel * 30 + 0.5) / 10
				showVolume()
			end
		end
		table.insert(ESP_WIN.conns, bar.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 then
				sliding = true
				slide(input.Position.X)
			end
		end))
		table.insert(ESP_WIN.conns, UserInputService.InputChanged:Connect(function(input)
			if sliding and input.UserInputType == Enum.UserInputType.MouseMovement then
				slide(input.Position.X)
			end
		end))
		table.insert(ESP_WIN.conns, UserInputService.InputEnded:Connect(function(input)
			if sliding and input.UserInputType == Enum.UserInputType.MouseButton1 then
				sliding = false
				ESP_WIN.playDetectSound() -- preview at the chosen volume
			end
		end))

		section("WINDOW")
		local swatch = rowButton(settingRow("Window color"), 20)
		swatch.Text = ""
		swatch.BackgroundTransparency = 0
		T(swatch, "BackgroundColor3", "accent")

		local palette = place("Frame", {
			Name = "Palette",
			Size = UDim2.new(1, 0, 0, PAL_H),
			BackgroundColor3 = Color3.new(0, 0, 0),
			Visible = false,
			ClipsDescendants = true,
		})
		T(newInst("UIStroke", { Thickness = 1 }, palette), "Color", "sep")
		for r = 1, PAL_ROWS do
			local y = (r - 0.5) / PAL_ROWS
			local keys = {}
			for i = 0, 18 do
				local t = i / 18
				keys[#keys + 1] = ColorSequenceKeypoint.new(t, paletteColor(t, y))
			end
			local band = newInst("Frame", {
				Size = UDim2.new(1, 0, 1 / PAL_ROWS, 1),
				Position = UDim2.new(0, 0, (r - 1) / PAL_ROWS, 0),
				BackgroundColor3 = Color3.new(1, 1, 1),
				BorderSizePixel = 0,
			}, palette)
			newInst("UIGradient", { Color = ColorSequence.new(keys) }, band)
		end
		local catcher = newInst("TextButton", {
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Text = "",
			AutoButtonColor = false,
			ZIndex = 5,
		}, palette)
		local marker = newInst("Frame", {
			Size = UDim2.fromOffset(10, 10),
			AnchorPoint = Vector2.new(0.5, 0.5),
			BackgroundTransparency = 1,
			Visible = false,
			ZIndex = 6,
		}, palette)
		newInst("UIStroke", { Color = Color3.new(1, 1, 1), Thickness = 2 }, marker)
		newInst("UICorner", { CornerRadius = UDim.new(1, 0) }, marker)

		local hexLbl = place("TextLabel", {
			Size = UDim2.new(1, 0, 0, 14),
			BackgroundTransparency = 1,
			Font = Enum.Font.Gotham,
			TextSize = 11,
			TextXAlignment = Enum.TextXAlignment.Left,
			Visible = false,
		})
		T(hexLbl, "TextColor3", "muted")
		local function updateHexLabel()
			hexLbl.Text = "#" .. tostring(state.themeHex)
		end
		updateHexLabel()

		table.insert(ESP_WIN.conns, swatch.MouseButton1Click:Connect(function()
			palette.Visible = not palette.Visible
			hexLbl.Visible = palette.Visible
		end))

		local picking = false
		local function pickAt()
			local m = UserInputService:GetMouseLocation() - GuiService:GetGuiInset()
			local rel = m - catcher.AbsolutePosition
			local sz = catcher.AbsoluteSize
			if sz.X <= 0 or sz.Y <= 0 then
				return
			end
			local x = math.clamp(rel.X / sz.X, 0, 1)
			local y = math.clamp(rel.Y / sz.Y, 0, 1)
			state.themeHex = colorToHex(paletteColor(x, y))
			marker.Position = UDim2.fromScale(x, y)
			marker.Visible = true
			updateHexLabel()
			ESP_WIN.applyTheme()
		end
		table.insert(ESP_WIN.conns, catcher.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 then
				picking = true
				pickAt()
			end
		end))
		table.insert(ESP_WIN.conns, UserInputService.InputChanged:Connect(function(input)
			if picking and input.UserInputType == Enum.UserInputType.MouseMovement then
				pickAt()
			end
		end))
		table.insert(ESP_WIN.conns, UserInputService.InputEnded:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 then
				picking = false
			end
		end))

		ESP_WIN.onTheme = function()
			for _, show in ipairs(shows) do
				show()
			end
			selectTab(activeTab)
			updateHexLabel()
			refreshItems(true)
		end

		-- ---------------------------------------------------------------------------------------------------------
		-- Window behaviour: delta-based drag on the header (no jumping), minimise button, item refresh loop.
		-- ---------------------------------------------------------------------------------------------------------
		local drag = nil
		table.insert(ESP_WIN.conns, header.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 then
				drag = { mouse = UserInputService:GetMouseLocation(), pos = main.Position }
			end
		end))
		table.insert(ESP_WIN.conns, UserInputService.InputChanged:Connect(function(input)
			if drag and input.UserInputType == Enum.UserInputType.MouseMovement then
				local d = UserInputService:GetMouseLocation() - drag.mouse
				main.Position = UDim2.new(drag.pos.X.Scale, drag.pos.X.Offset + d.X, drag.pos.Y.Scale, drag.pos.Y.Offset + d.Y)
			end
		end))
		table.insert(ESP_WIN.conns, UserInputService.InputEnded:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 then
				drag = nil
			end
		end))

		local minimized = false
		table.insert(ESP_WIN.conns, minBtn.MouseButton1Click:Connect(function()
			minimized = not minimized
			tabBar.Visible = not minimized
			body.Visible = not minimized
			main.Size = UDim2.fromOffset(WIN_W, minimized and HEAD_H or (HEAD_H + TAB_H + BODY_H))
			minBtn.Text = minimized and "+" or "_"
		end))

		selectTab("Items")
		refreshItems(true)

		-- Items already in the map when the window opens are silent; anything that appears later plays the sound.
		local known = {}
		local function detect(silent)
			local now, found = {}, false
			for _, info in ipairs(getSpawnedItems()) do
				now[info.tool] = true
				found = found or not known[info.tool]
			end
			known = now
			if found and not silent and state.espSound and gui.Enabled then
				ESP_WIN.playDetectSound()
			end
		end
		detect(true)

		-- Spawns and pickups update the list at once instead of on the next timer tick.
		local queued = false
		local function changed()
			if queued then
				return
			end
			queued = true
			task.defer(function()
				queued = false
				if ESP_WIN.token == myToken then
					detect(false)
					refreshItems(false)
				end
			end)
		end
		local function watch(container)
			table.insert(ESP_WIN.conns, container.ChildAdded:Connect(function(child)
				if child:IsA("Tool") then
					-- The Handle can replicate after the Tool.
					child.ChildAdded:Once(changed)
					changed()
				end
			end))
			table.insert(ESP_WIN.conns, container.ChildRemoved:Connect(function(child)
				if child:IsA("Tool") then
					changed()
				end
			end))
		end
		watch(workspace)
		local visuals = workspace:FindFirstChild("Visuals")
		if visuals then
			watch(visuals)
		end

		task.spawn(function()
			while ESP_WIN.token == myToken and gui.Parent do
				pcall(detect, false)
				if not minimized and activeTab == "Items" then
					pcall(refreshItems, false)
				end
				task.wait(0.4)
			end
		end)
	end

	function ESP_WIN.toggle()
		if ESP_WIN.gui then
			ESP_WIN.destroy()
		else
			ESP_WIN.create()
		end
	end

	HOOK_UNDO[#HOOK_UNDO + 1] = ESP_WIN.destroy
	KEY_ACTIONS.espWinKey = function()
		if ESP_WIN.gui then
			ESP_WIN.gui.Enabled = not ESP_WIN.gui.Enabled
		end
	end
end

-- =====================================================================================================================
-- Tab: Movement (most impactful first: dashes, velocity, speed and jump, abilities)
-- =====================================================================================================================
local MoveTab = Window:CreateTab("Movement", 4483362458)

MoveTab:CreateSection("Dashes")

addToggle(MoveTab, "JSD Dash Parity (older copy only)", "jsdDashParity")

addDropdown(MoveTab, "No Cooldowns", "infDashes", { "Everything", "Side Dash", "Back Dash", "Front Dash", "Evasive", "Wall Run" }, true, function(list)
	local set = {}
	for _, name in ipairs(list) do
		set[name] = true
	end
	state.allClientNoCooldown = set["Everything"] == true
	state.noWallRunCooldown = set["Wall Run"] == true
	state.infSideDash = set["Side Dash"] == true
	state.infBackDash = set["Back Dash"] == true
	state.infFrontDash = set["Front Dash"] == true
	state.infEvasive = set["Evasive"] == true
end)

local dashCooldownSlider = nil

addToggle(MoveTab, "Override Dash Cooldown", "dashCooldownOverride", function()
	-- Switching the override on only uses the interval the slider shows; it never writes 0.
	local shown = dashCooldownSlider and tonumber(dashCooldownSlider.CurrentValue)
	if shown then
		state.dashCooldownValue = shown
	end
end)

dashCooldownSlider = addSlider(MoveTab, "Dash Cooldown Interval (Override only, 0 = game default)", "dashCooldownValue", 0, 6, 0.05, nil, " s")

MoveTab:CreateSection("Velocity Multiplier")

addToggle(MoveTab, "Velocity Multiplier", "velMultEnabled", function(val)
	if isAnyVelMultOverOne() then
		LocalPlayer:SetAttribute("AntiFling_Immunity", true)
	elseif not val and not state.invisEnabled then
		LocalPlayer:SetAttribute("AntiFling_Immunity", nil)
	end
end)

local function velSliderSideEffect()
	if isAnyVelMultOverOne() then
		LocalPlayer:SetAttribute("AntiFling_Immunity", true)
	elseif state.velMultEnabled and not state.invisEnabled then
		LocalPlayer:SetAttribute("AntiFling_Immunity", nil)
	end
end

addSlider(MoveTab, "Multiplier", "velMultValue", 0, 20, 0.1, velSliderSideEffect, "x")

addDropdown(MoveTab, "Multiply", "velMultApply", { "Front Dash", "Side Dash", "Back Dash", "Evasive", "Ragdoll" }, true, function(list)
	local set = {}
	for _, name in ipairs(list) do
		set[name] = true
	end
	state.velMultFrontDash = set["Front Dash"] == true
	state.velMultSideDash = set["Side Dash"] == true
	state.velMultBackDash = set["Back Dash"] == true
	state.velMultEvasive = set["Evasive"] == true
	state.velMultRagdoll = set["Ragdoll"] == true
end)

addToggle(MoveTab, "Separate Ragdoll Multiplier", "velMultRagdollSeparate")
addSlider(MoveTab, "Ragdoll Multiplier", "velMultRagdollValue", 0, 20, 0.1, velSliderSideEffect, "x")

MoveTab:CreateSection("Speed & Jump")

addToggle(MoveTab, "TP Walk", "tpWalkEnabled")
addSlider(MoveTab, "TP Walk Speed (extra)", "tpWalkSpeed", 1, 150, 1, nil, " studs/s")

addToggle(MoveTab, "Override JumpPower", "jumpPowerEnabled", function(val)
	local hum = LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
	if val then
		if hum and statBackup.jp == nil then
			statBackup.jp = hum.JumpPower
		end
	else
		if hum then
			hum.JumpPower = statBackup.jp or 45.5
		end
		statBackup.jp = nil
	end
end)
addSlider(MoveTab, "JumpPower", "jumpPowerValue", 50, 200, 5)
addToggle(MoveTab, "No Jump Fatigue", "noJumpFatigue")

MoveTab:CreateSection("Abilities")

addToggle(MoveTab, "PS Flight (Double-Tap Space)", "hasFlight", function(val)
	applyFlightAnimToInstance(nil)
	HUB_FLIGHT.set(val)
end)

addDropdown(MoveTab, "PS Flight Animation", "flightAnimPreset", { "Default (PS Flight)", "JumperV2 Fly (121480079324172)" }, false, function(chosen)
	if not FLIGHT_ANIM_PRESETS[chosen] then
		state.flightAnimPreset = "Default (PS Flight)"
	end
	local fh = getFlightHandler()
	applyFlightAnimToInstance(fh and fh.flight or nil)
end)

addToggle(MoveTab, "No-Clip", "noclip", function(val)
	if not val then
		restoreNoclip()
	end
end)

----- Teleport to Spot -----
-- Coordinates were read from the live game (place 18519254033, version 11161). They are ground points in world studs.
;(function()
	local V = Vector3.new
	local KALI_SPOT = nil -- unknown: no fixed position was found. Set to V(x, y, z) once you know it.
	local SKY_Y = 450 -- above the highest part of the main map

	-- Emote maps only exist as templates, so a local copy is built. offset keeps it clear of the main map.
	local COPIES = {
		showdown = { path = { "Modules", "Player", "Replication", "VFX", "Emotes", "The Final Showdown", "Map" }, offset = V(0, 0, 0) },
		matchup = { path = { "Modules", "Player", "Replication", "VFX", "Emotes", "Final Matchup", "Map" }, offset = V(-30000, 0, 0) },
		fated = { path = { "MVP", "Fated Battle Between Brothers", "Map" }, offset = V(-35000, 0, 0) },
	}

	-- Scene templates: `stand` is a floor point inside the template, `slot` is where that point ends up.
	local VFX = { "Modules", "Player", "Replication", "VFX" }
	local function scene(name, stand, index, ...)
		local path = table.clone(VFX)
		for _, part in ipairs({ ... }) do
			path[#path + 1] = part
		end
		local slot = V(-12000 + index * 6000, 5, 40000)
		COPIES[name] = { path = path, offset = slot - stand }
		return slot
	end
	local linkClick = scene("linkclick", V(-816, -256.7, 34), 0, "Emotes", "Link Click", "Parts", "City")
	local jackpot = { "Hakari", "Idle Death Gamble", "scenarios" }
	local subway = scene("subway", V(-145, 611.6, -40), 1, jackpot[1], jackpot[2], jackpot[3], "Subway", "Main")
	local bathroom = scene("bathroom", V(-167, 32.5, -544), 2, jackpot[1], jackpot[2], jackpot[3], "Bathroom", "Main")
	local train = scene("train", V(-231, 315.8, 69), 3, jackpot[1], jackpot[2], jackpot[3], "Train", "Model")
	local court = scene("court", V(-2982, 2.8, -47), 4, "Items", "Deadly Sentencing", "higuruma", "HiguramaDomain")
	local shrine = scene("shrine", V(102, 504, 235), 5, "Yuji", "Malevolant Shrine", "DomainBG")
	local shower = V(24000, 5, 40000)
	COPIES.shower = {
		path = { "Domains", "DomainHandler", "BaseDomain", "InfiniteOil", "Domain", "ShowerRoom" },
		offset = shower - V(-145, 621.9, -91),
	}

	local SPOTS = {
		{ "Middle", V(328, 1, 54) },
		{ "Arena Pillars", V(242, 2, 358) },
		{ "Arcade", V(1060, 2, 43) },
		{ "Cave", V(281, 5, -720) },
		{ "Above Cave", V(331, SKY_Y, -756), air = true },
		{ "Kali", kali = true },
		{ "Football Field", V(642, 1, -516) },
		{ "Havocs", V(960, 2, 20) },
		{ "Black Market", V(300, 6, -640) },
		{ "News Boy", V(205, 0, 445) },
		{ "NPC Hangout", V(360, 5, -815) },
		{ "Cabin", V(-230, 2, -540) },
		{ "Sky Above Middle", V(328, SKY_Y, 54), air = true },
		{ "[Far] David's Moon", V(-43975, -20, 5415) },
		{ "[Far] Maine Map", V(243, 111832, -215648) },
		{ "[Far] Eradicate Map", V(65, 0, 19924) },
		{ "[Far] Invincible Map", V(1, 3, -19989) },
	}

	-- Maps built as local copies: they exist on this client only.
	local LOCAL_SPOTS = {
		{ "[Far] Last Showdown Arena", V(-10275, 1, -214), copy = "showdown" },
		{ "[Far] Final Matchup Pitch", V(-30000, -2, -102), copy = "matchup" },
		{ "[Far] Fated Battle Map", V(-34989, 1, -44), copy = "fated" },
		{ "[Far] Link Click City", linkClick, copy = "linkclick" },
		{ "[Far] Jackpot Subway", subway, copy = "subway" },
		{ "[Far] Jackpot Bathroom", bathroom, copy = "bathroom" },
		{ "[Far] Jackpot Train", train, copy = "train" },
		{ "[Far] Sentencing Courtroom", court, copy = "court" },
		{ "[Far] Malevolent Shrine", shrine, copy = "shrine" },
		{ "[Far] Infinite Oil Shower Room", shower, copy = "shower" },
	}

	local folder, pad

	local function getFolder()
		if not (folder and folder.Parent) then
			folder = Instance.new("Folder")
			folder.Name = "HubPlaces"
			folder.Parent = workspace
		end
		return folder
	end

	local function ensureCopy(name)
		if getFolder():FindFirstChild(name) then
			return true
		end
		local entry = COPIES[name]
		local source = ReplicatedStorage
		for _, part in ipairs(entry.path) do
			source = source and source:FindFirstChild(part)
		end
		if not source then
			return false
		end
		local copy = source:Clone()
		copy.Name = name
		for _, d in ipairs(copy:GetChildren()) do
			if d:IsA("Model") and (d.Name == "Rig" or d.Name == "Rig2") then
				d:Destroy()
			end
		end
		local all = copy:GetDescendants()
		all[#all + 1] = copy
		for _, d in ipairs(all) do
			if d:IsA("BasePart") then
				d.Anchored = true
				d.CFrame += entry.offset
				-- Invisible non-colliding parts are effect volumes; making them solid can trap the character.
				if d.CanCollide or d.Transparency < 0.95 then
					d.CanCollide = true
					d.CanQuery = true
				end
			elseif d:IsA("LuaSourceContainer") and d ~= copy then
				d:Destroy()
			end
		end
		copy.Parent = getFolder()
		return true
	end

	local function castDown(point, collidableOnly)
		local roots = { getFolder() }
		for _, name in ipairs({ "Map", "Visuals" }) do
			roots[#roots + 1] = workspace:FindFirstChild(name)
		end
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Include
		params.FilterDescendantsInstances = roots
		params.RespectCanCollide = collidableOnly
		return workspace:Raycast(point + V(0, 20, 0), V(0, -200, 0), params)
	end

	local function placePad(topCentre)
		if not (pad and pad.Parent) then
			pad = Instance.new("Part")
			pad.Name = "StandPad"
			pad.Size = V(6, 1, 6)
			pad.Anchored = true
			pad.Transparency = 1
			pad.CastShadow = false
			pad.Parent = getFolder()
		end
		pad.CFrame = CFrame.new(topCentre - V(0, 0.5, 0))
	end

	local function kaliPosition()
		local models = workspace:FindFirstChild("Models")
		local live = models and models:FindFirstChild("Kali")
		local part = live and live:FindFirstChild("HumanoidRootPart")
		return part and part.Position or KALI_SPOT
	end

	local function teleport(spot)
		local char = LocalPlayer.Character
		local root = char and char:FindFirstChild("HumanoidRootPart")
		if not root then
			return
		end
		local target = spot[2]
		if spot.kali then
			target = kaliPosition()
			if target and spot.air then
				target = V(target.X, SKY_Y, target.Z)
			end
		end
		if not target then
			Rayfield:Notify({ Title = "Teleport", Content = "Kali's position is unknown until Kali has spawned.", Duration = 4 })
			return
		end
		if spot.copy and not ensureCopy(spot.copy) then
			Rayfield:Notify({ Title = "Teleport", Content = "That map's assets were not found.", Duration = 4 })
			return
		end

		local ground
		local solid = not spot.air and castDown(target, true)
		if solid then
			ground = solid.Position
		else
			-- Nothing to stand on: use the visible surface if there is one, and put the pad there.
			local visible = not spot.air and castDown(target, false)
			ground = visible and visible.Position or target
			placePad(ground)
		end

		local previous = LocalPlayer:GetAttribute("AntiFling_Immunity")
		LocalPlayer:SetAttribute("AntiFling_Immunity", true)
		char:PivotTo(CFrame.new(ground + V(0, 3.5, 0)) * root.CFrame.Rotation)
		root.AssemblyLinearVelocity = Vector3.zero
		task.delay(1.5, function()
			if not state.invisEnabled and not isAnyVelMultOverOne() then
				LocalPlayer:SetAttribute("AntiFling_Immunity", previous)
			end
		end)
	end

	-- Each choice survives an unload and reload. It is not part of configs, and picking never teleports.
	local function addSpotPicker(spots, suffix, envKey, file)
		local names = {}
		for _, spot in ipairs(spots) do
			names[#names + 1] = spot[1]
		end

		local selected = HUB_ENV[envKey]
		if not selected and readfile and isfile then
			local ok, saved = pcall(function()
				return isfile(file) and readfile(file) or nil
			end)
			selected = ok and saved or nil
		end
		if not table.find(names, selected) then
			selected = nil
		end

		MoveTab:CreateDropdown({
			Name = "Teleport Spot" .. suffix,
			Options = names,
			CurrentOption = selected and { selected } or {},
			MultipleOptions = false,
			Callback = function(option)
				local choice = type(option) == "table" and option[1] or option
				if not table.find(names, choice) then
					return
				end
				selected = choice
				HUB_ENV[envKey] = choice
				if writefile then
					pcall(writefile, file, choice)
				end
			end,
		})

		MoveTab:CreateButton({
			Name = "Teleport" .. suffix,
			Callback = function()
				for _, spot in ipairs(spots) do
					if spot[1] == selected then
						teleport(spot)
						return
					end
				end
				Rayfield:Notify({ Title = "Teleport", Content = "Pick a spot first.", Duration = 3 })
			end,
		})
	end

	addSpotPicker(SPOTS, "", "JSHubSpot", "JSHub_teleport_spot.txt")
	addSpotPicker(LOCAL_SPOTS, " (LOCAL ONLY!!! ONLY YOU SEE IT)", "JSHubLocalSpot", "JSHub_teleport_local_spot.txt")

	HOOK_UNDO[#HOOK_UNDO + 1] = function()
		if folder then
			folder:Destroy()
		end
	end
end)()

-- =====================================================================================================================
-- Tab: Combat
-- =====================================================================================================================
local CombatTab = Window:CreateTab("Combat", 4483362458)

CombatTab:CreateSection("Defense")

addToggle(CombatTab, "Anti Stun (Dash Out of M1s & Skills)", "antiStun")
addToggle(CombatTab, "Anti Ragdoll (Move While Ragdolled)", "antiRagdoll", function(val)
	if not val then
		restoreRagdollState()
	end
end)

CombatTab:CreateSection("Offense")

local function getPlayerOptions()
	local list = { "Nearest" }
	for _, p in ipairs(Players:GetPlayers()) do
		if p ~= LocalPlayer then
			table.insert(list, p.Name)
		end
	end
	table.insert(list, "Closest Dummy")
	return list
end

addToggle(CombatTab, "Camera Lock-On", "lockOnEnabled", function(val)
	local combat = getCombat()
	if not val and combat and combat.LockOn then
		pcall(function()
			combat.LockOn:reset_lock_on()
		end)
	end
end)

local lockTargetCtrl = addDropdown(CombatTab, "Lock-On Target", "lockTargetName", getPlayerOptions(), false)

addToggle(CombatTab, "Auto QTE (Perfect Timing)", "autoQTE")
addToggle(CombatTab, "Wall Combo Anywhere (Dash Anywhere After 4 M1s)", "wallComboAnywhere")

CombatTab:CreateSection("Target")

local targetCtrl = addDropdown(CombatTab, "Target Player", "selectedTargetName", getPlayerOptions(), false)

do
	local queued = false
	local lastSig = table.concat(getPlayerOptions(), "\1")
	local function queueRefresh()
		if queued then
			return
		end
		queued = true
		task.delay(0.6, function()
			queued = false
			if SCRIPT_DESTROYED then
				return
			end
			local opts = getPlayerOptions()
			local sig = table.concat(opts, "\1")
			if sig ~= lastSig then
				lastSig = sig
				refreshChoice(targetCtrl, "selectedTargetName", opts, "Nearest")
				refreshChoice(lockTargetCtrl, "lockTargetName", opts, "Nearest")
			end
		end)
	end
	track(Players.PlayerAdded:Connect(queueRefresh))
	track(Players.PlayerRemoving:Connect(queueRefresh))
end

addToggle(CombatTab, "Stick to player (distance)", "stickBehind")

local STICK_AXES = { ["X (side)"] = "stickX", ["Y (height)"] = "stickY", ["Z (behind)"] = "stickZ" }
local stickSlider = nil

local function syncStickSlider()
	local key = STICK_AXES[state.stickAxis]
	if key and stickSlider then
		pcall(function()
			stickSlider:Set(state[key])
		end)
	end
end

addDropdown(CombatTab, "Stick Distance Axis", "stickAxis", { "X (side)", "Y (height)", "Z (behind)" }, false, syncStickSlider)

-- Not registered for configs: it only edits stickX / stickY / stickZ, which are saved themselves.
stickSlider = CombatTab:CreateSlider({
	Name = "Stick Distance",
	Range = { -20, 20 },
	Increment = 0.5,
	Suffix = " studs",
	CurrentValue = state.stickZ,
	Callback = function(val)
		local key = STICK_AXES[state.stickAxis]
		if key then
			state[key] = val
		end
	end,
})

CombatTab:CreateSection("ESP")

addToggle(CombatTab, "Player ESP (Box, Name, HP, Character, Distance)", "espEnabled", function(val)
	if not val then
		clearESP()
	end
end)

-- =====================================================================================================================
-- Tab: Items
-- =====================================================================================================================
local ItemTab = Window:CreateTab("Items", 4483362458)

ItemTab:CreateSection("Item ESP")

addToggle(ItemTab, "Item ESP", "itemEspEnabled", function(val)
	if not val then
		clearItemESP()
	end
end)

ItemTab:CreateButton({
	Name = "ESP window",
	Callback = function()
		ESP_WIN.toggle()
		local itemToggle = CFG_MGR.bindings.itemEspEnabled
		if ESP_WIN.gui and not state.itemEspEnabled and itemToggle then
			itemToggle.obj:Set(true)
		end
	end,
})

----- Tab: Glitches (Dummy ownership / teleport + server-replicated Animator with favourites) -----
-- Ported from Dummy.lua: dummy ownership, instant teleport, glue, NPC targeting,
-- and the Animator that plays ReplicatedStorage.Animations on your own character.
-- "Animation Asset" is a normal Rayfield dropdown. Every option row gets a clickable star (grey -> yellow, favourites sort to
-- the top) and a filter box is the first row of the list. Both are attached to Rayfield's own dropdown frame after it is
-- created; if that frame can't be found the dropdown still works as a plain Rayfield dropdown.
-- Wrapped in pcall so an error in this block can never stop the Utility / Configs tabs and the rest of the hub from loading.
-- Cleanup is registered in HOOK_UNDO, so the existing "Destroy GUI" button removes everything made here.
do
local okGlitches, errGlitches = pcall(function()
	local ContentProvider = game:GetService("ContentProvider")

	local function notify(title, content, duration)
		Rayfield:Notify({
			Title = title,
			Content = content,
			Duration = duration or 4,
		})
	end

	-- Registers a teardown function; the hub's Destroy GUI button runs everything in HOOK_UNDO.
	local function onCleanup(fn)
		HOOK_UNDO[#HOOK_UNDO + 1] = fn
	end

	----- Dummy config -----
	local Config = {
		SimRadius = 9e9, -- the engine may clamp it
		SimRadiusInterval = 0.5, -- seconds between sim-radius pumps
		ReclaimTimeout = 2, -- seconds to wait for the server to hand ownership over
		SettleFrames = 3, -- frames the goal is re-applied after arrival
		GlueInterval = 1 / 20, -- seconds between glue teleports
	}

	----- Dummy state -----
	local selectedDummyName = "M1ing Dummy"
	local selectedTargetName = nil
	local selectedNpcName = nil

	local dummyOffset = 3 -- studs behind the target

	local SELF_OPTION = "myself (self)"
	local ALL_DUMMIES = "All Dummies"
	-- NPCs that stay selectable as targets but are never moved. Lower-case model names;
	-- "kali" matches this script's own lookup, "chara" is assumed.
	local NOT_DUMMIES = { kali = true, chara = true }

	local holdEnabled = false
	local holdConn = nil
	local lastSimPump = 0

	local lastOwned = nil
	local lastOwnedNotify = 0
	local statusLabel = nil

	local teleporting = false
	local teleportToken = 0
	local waitForAll = false
	local waitToggle = nil
	local glueToken = 0
	local glueToggle = nil

	----- Getters -----
	local function getOtherPlayerNames()
		local names = {}
		for _, p in ipairs(Players:GetPlayers()) do
			if p ~= LocalPlayer then
				table.insert(names, p.Name)
			end
		end
		table.sort(names)
		table.insert(names, 1, SELF_OPTION)
		return names
	end

	local function resolveTargetPlayer(name)
		if name == SELF_OPTION then
			return LocalPlayer
		end
		if not name or name == "None" then
			return nil
		end
		return Players:FindFirstChild(tostring(name))
	end

	local function getNpcNames()
		local names = {}
		local models = workspace:FindFirstChild("Models")
		if models then
			for _, m in ipairs(models:GetChildren()) do
				if m:IsA("Model") and not Players:GetPlayerFromCharacter(m) and m:FindFirstChild("HumanoidRootPart") then
					table.insert(names, m.Name)
				end
			end
		end
		table.sort(names)
		if #names == 0 then
			table.insert(names, "None")
		end
		return names
	end

	local function getDummyNames()
		local names = { ALL_DUMMIES }
		for _, name in ipairs(getNpcNames()) do
			if name ~= "None" and not NOT_DUMMIES[string.lower(name)] then
				table.insert(names, name)
			end
		end
		return names
	end

	local function getDummy()
		local models = workspace:FindFirstChild("Models")
		if not models then
			return nil, nil
		end
		local dummy = selectedDummyName and models:FindFirstChild(selectedDummyName)
		if not dummy or NOT_DUMMIES[string.lower(dummy.Name)] then
			dummy = models:FindFirstChild("M1ing Dummy")
		end
		local hrp = dummy and (dummy:FindFirstChild("HumanoidRootPart") or dummy.PrimaryPart or dummy:FindFirstChild("Torso"))
		return dummy, hrp
	end

	local function collectDummies(skipModel)
		local list = {}
		if selectedDummyName ~= ALL_DUMMIES then
			local dummy, hrp = getDummy()
			if dummy and hrp and dummy ~= skipModel then
				list[1] = { model = dummy, root = hrp }
			end
			return list
		end
		local models = workspace:FindFirstChild("Models")
		if not models then
			return list
		end
		for _, m in ipairs(models:GetChildren()) do
			if
				m ~= skipModel
				and m:IsA("Model")
				and not NOT_DUMMIES[string.lower(m.Name)]
				and not Players:GetPlayerFromCharacter(m)
				and m:FindFirstChild("HumanoidRootPart")
			then
				list[#list + 1] = { model = m, root = m.HumanoidRootPart }
			end
		end
		return list
	end

	local function getLivingRoot(model)
		local hrp = model and model:FindFirstChild("HumanoidRootPart")
		local hum = model and model:FindFirstChildOfClass("Humanoid")
		if hrp and hum and hum.Health > 0 then
			return hrp
		end
		return nil
	end

	local function getSelectedNpc()
		if not selectedNpcName or selectedNpcName == "None" then
			return nil
		end
		local models = workspace:FindFirstChild("Models")
		return models and models:FindFirstChild(selectedNpcName)
	end

	----- Ownership -----
	-- The client cannot call BasePart:SetNetworkOwner (CanSetNetworkOwnership() is false client-side).
	-- Ownership is the server's decision, driven by the simulation radius and proximity, so this only
	-- pumps the radius, verifies the result every frame, and refuses to move the dummy when it is not
	-- owned (a local-only move would desync from the server).
	local function ownsPart(part)
		if not (part and part.Parent) then
			return false
		end
		if typeof(isnetworkowner) == "function" then
			local ok, owned = pcall(isnetworkowner, part)
			if ok then
				return owned == true
			end
		end
		local okAge, age = pcall(function()
			return part.ReceiveAge
		end)
		return okAge and age == 0
	end

	-- The original radii are remembered the first time they are raised and put back by restoreSimRadius (hold off / Destroy GUI).
	local origSimRadius, origMaxSimRadius = nil, nil

	local function readPlayerProp(prop)
		local ok, v = pcall(function()
			return LocalPlayer[prop]
		end)
		if ok and type(v) == "number" then
			return v
		end
		if typeof(gethiddenproperty) == "function" then
			local ok2, v2 = pcall(gethiddenproperty, LocalPlayer, prop)
			if ok2 and type(v2) == "number" then
				return v2
			end
		end
		return nil
	end

	local function restoreSimRadius()
		local r, rMax = origSimRadius, origMaxSimRadius
		origSimRadius, origMaxSimRadius = nil, nil
		if r and typeof(setsimulationradius) == "function" then
			pcall(setsimulationradius, r, rMax or r)
		end
		if typeof(sethiddenproperty) == "function" then
			if r then
				pcall(sethiddenproperty, LocalPlayer, "SimulationRadius", r)
			end
			if rMax then
				pcall(sethiddenproperty, LocalPlayer, "MaximumSimulationRadius", rMax)
			end
		end
	end

	local function pumpSimRadius(force)
		local now = os.clock()
		if not force and now - lastSimPump < Config.SimRadiusInterval then
			return
		end
		lastSimPump = now

		if origSimRadius == nil then
			origSimRadius = readPlayerProp("SimulationRadius")
			origMaxSimRadius = readPlayerProp("MaximumSimulationRadius")
		end

		local r = Config.SimRadius
		local pumped = false
		if typeof(setsimulationradius) == "function" then
			pumped = pcall(setsimulationradius, r, r) or pumped
		end
		if typeof(sethiddenproperty) == "function" then
			pumped = pcall(sethiddenproperty, LocalPlayer, "SimulationRadius", r) or pumped
			pcall(sethiddenproperty, LocalPlayer, "MaximumSimulationRadius", r)
		end
		if not pumped then
			pcall(function()
				LocalPlayer.SimulationRadius = r
				LocalPlayer.MaximumSimulationRadius = r
			end)
		end
	end

	-- Executor-provided only; nil on some executors. Harmless when absent.
	local function requestOwnership(part)
		if typeof(setnetworkowner) == "function" then
			pcall(setnetworkowner, part, LocalPlayer)
		end
	end

	-- `silent` = update the status label only (used by the background hold loop when there is no dummy on this map).
	local function reportOwnership(owned, silent)
		if owned == lastOwned then
			return
		end
		lastOwned = owned
		pcall(function()
			if statusLabel then
				statusLabel:Set(owned and "Ownership: held" or "Ownership: NOT held")
			end
		end)
		if silent then
			return
		end
		local now = os.clock()
		if now - lastOwnedNotify > 2 then
			lastOwnedNotify = now
			notify(
				"Ownership",
				owned and "Dummy ownership held; movement replicates." or "Dummy ownership lost; movement is blocked until reclaimed.",
				3
			)
		end
	end

	local function ensureOwned(hrp, timeout)
		if not (hrp and hrp.Parent) or hrp.Anchored then
			return false
		end
		pumpSimRadius()
		local deadline = os.clock() + (timeout or 0)
		while true do
			if ownsPart(hrp) then
				return true
			end
			requestOwnership(hrp)
			if os.clock() >= deadline then
				return false
			end
			RunService.Heartbeat:Wait()
			if not hrp.Parent then
				return false
			end
		end
	end

	local lastStatusText = nil
	local function setStatus(text)
		lastOwned = nil -- the next single-dummy report must overwrite this text
		if text == lastStatusText then
			return
		end
		lastStatusText = text
		pcall(function()
			if statusLabel then
				statusLabel:Set(text)
			end
		end)
	end

	local function holdTick()
		if selectedDummyName == ALL_DUMMIES then
			pumpSimRadius()
			local owned, total = 0, 0
			for _, d in ipairs(collectDummies()) do
				if not d.root.Anchored then
					total += 1
					if not ownsPart(d.root) then
						requestOwnership(d.root)
					end
					if ownsPart(d.root) then
						owned += 1
					end
				end
			end
			setStatus(string.format("Ownership: %d/%d dummies held", owned, total))
			return
		end
		lastStatusText = nil
		local _, hrp = getDummy()
		if not hrp or hrp.Anchored then
			reportOwnership(false, true)
			return
		end
		pumpSimRadius()
		local owned = ownsPart(hrp)
		if not owned then
			requestOwnership(hrp)
			owned = ownsPart(hrp)
		end
		reportOwnership(owned)
	end

	local function startHold()
		if holdEnabled then
			return
		end
		holdEnabled = true
		holdConn = RunService.Heartbeat:Connect(holdTick)
	end

	local function stopHold()
		holdEnabled = false
		if holdConn then
			holdConn:Disconnect()
			holdConn = nil
		end
		restoreSimRadius()
	end

	----- Dummy movement -----
	local function setDummyCF(dummy, hrp, cf)
		return pcall(function()
			hrp.CFrame = cf
			dummy:PivotTo(cf)
			hrp.AssemblyLinearVelocity = Vector3.zero
			hrp.AssemblyAngularVelocity = Vector3.zero
		end)
	end

	local function acquireDummy()
		local dummy, hrp = getDummy()
		if not (dummy and hrp) then
			return nil, nil, "Dummy not found."
		end
		if hrp.Anchored then
			return nil, nil, "Dummy is Anchored on the server; it cannot be owned."
		end
		if not ensureOwned(hrp, Config.ReclaimTimeout) then
			reportOwnership(false)
			return nil, nil, "Dummy is not owned, so movement would not replicate. Turn on Hold Ownership or move closer."
		end
		reportOwnership(true)
		return dummy, hrp
	end

	local function behindGoal(model)
		local t = getLivingRoot(model)
		if not t then
			return nil
		end
		local pos = t.Position - t.CFrame.LookVector * dummyOffset
		if (pos - t.Position).Magnitude < 0.1 then
			return CFrame.new(t.Position) * t.CFrame.Rotation
		end
		return CFrame.lookAt(pos, t.Position)
	end

	-- Instant teleport: the goal is applied immediately, then re-applied for Config.SettleFrames
	-- heartbeats so physics / server correction does not undo it. Ownership is re-verified before
	-- every write. Shares the `teleporting` lock so two
	-- one-shot teleports cannot overlap.
	local function teleportLoop(goalFn)
		local dummy, hrp, err = acquireDummy()
		if not dummy then
			return false, err
		end

		for frame = 0, Config.SettleFrames do
			if frame > 0 then
				RunService.Heartbeat:Wait()
				dummy, hrp = getDummy()
				if not (dummy and hrp) then
					return false, "Dummy disappeared mid-teleport."
				end
				if hrp.Anchored then
					return false, "Dummy was anchored mid-teleport."
				end
			end
			if not ownsPart(hrp) then
				reportOwnership(false)
				return false, "Ownership lost mid-teleport."
			end
			local goal = goalFn()
			if not goal then
				return false, "Target lost mid-teleport."
			end
			local ok, setErr = setDummyCF(dummy, hrp, goal)
			if not ok then
				return false, tostring(setErr)
			end
		end
		return true
	end

	-- Requests ownership of every listed dummy. Returns owned, ownable and anchored counts.
	local function claimDummies(list)
		local owned, ownable, anchored = 0, 0, 0
		for _, d in ipairs(list) do
			if d.root.Anchored then
				anchored += 1
			else
				ownable += 1
				if not ownsPart(d.root) then
					requestOwnership(d.root)
				end
				if ownsPart(d.root) then
					owned += 1
				end
			end
		end
		return owned, ownable, anchored
	end

	-- No timeout by design: returns true once every non-anchored dummy is owned at the same time.
	local function waitForOwnership(skipModel, cancelled)
		local lastText = nil
		while not cancelled() do
			pumpSimRadius()
			local owned, ownable, anchored = claimDummies(collectDummies(skipModel))
			if ownable == 0 then
				return false, "No dummy can be owned (none found, or all anchored)."
			end
			if owned == ownable then
				setStatus(string.format("Ownership: all %d held (%d anchored skipped)", owned, anchored))
				return true
			end
			local text = string.format("Ownership: waiting %d/%d (%d anchored skipped)", owned, ownable, anchored)
			if text ~= lastText then
				lastText = text
				setStatus(text)
			end
			RunService.Heartbeat:Wait()
		end
		return false
	end

	-- Returns how many owned dummies were moved and how many are listed.
	local function moveOwned(goal, skipModel)
		local list = collectDummies(skipModel)
		local moved = 0
		for _, d in ipairs(list) do
			if not d.root.Anchored and ownsPart(d.root) then
				if setDummyCF(d.model, d.root, goal) then
					moved += 1
				end
			end
		end
		return moved, #list
	end

	-- A new press, a selection change or switching the wait toggle cancels the previous run.
	local function teleportAll(goalFn, skipModel)
		teleportToken += 1
		local token = teleportToken
		local function cancelled()
			return token ~= teleportToken or SCRIPT_DESTROYED or selectedDummyName ~= ALL_DUMMIES
		end

		pumpSimRadius(true)
		if waitForAll then
			local ok, err = waitForOwnership(skipModel, cancelled)
			if not ok then
				return err == nil, err
			end
		else
			-- Only waits while nothing at all is owned yet.
			local deadline = os.clock() + Config.ReclaimTimeout
			while claimDummies(collectDummies(skipModel)) == 0 and os.clock() < deadline do
				RunService.Heartbeat:Wait()
				if cancelled() then
					return true
				end
			end
		end

		local best, total = 0, 0
		for frame = 0, Config.SettleFrames do
			if frame > 0 then
				RunService.Heartbeat:Wait()
			end
			if cancelled() then
				return true
			end
			local goal = goalFn()
			if not goal then
				return false, "Target lost mid-teleport."
			end
			local moved, count = moveOwned(goal, skipModel)
			best, total = math.max(best, moved), count
		end
		if best == 0 then
			return false, "You do not own any dummy."
		end
		notify("Dummy", string.format("Teleported %d of %d dummies.", best, total), 3)
		return true
	end

	local function teleportDummy(goalFn)
		if teleporting then
			return false, "A teleport is already running."
		end
		teleporting = true
		local ok, res, err = pcall(teleportLoop, goalFn)
		teleporting = false
		if not ok then
			return false, tostring(res)
		end
		return res, err
	end

	local function teleportDummyToModel(model)
		if not getLivingRoot(model) then
			return false, "Target has no living HumanoidRootPart."
		end
		local function goalFn()
			return behindGoal(model)
		end
		if selectedDummyName == ALL_DUMMIES then
			return teleportAll(goalFn, model)
		end
		return teleportDummy(goalFn)
	end

	local function teleportDummyToSelectedPlayer()
		local plr = resolveTargetPlayer(selectedTargetName)
		if not (plr and plr.Character) then
			return false, "No target player with a character selected."
		end
		return teleportDummyToModel(plr.Character)
	end

	----- Glue (live follow) -----
	local function stopGlue()
		glueToken += 1
	end

	local function startGlue()
		glueToken += 1
		local token = glueToken
		local function cancelled()
			return token ~= glueToken or SCRIPT_DESTROYED
		end
		local function targetGoal()
			local plr = resolveTargetPlayer(selectedTargetName)
			return plr and behindGoal(plr.Character)
		end
		local function fail(err)
			notify("Glue", err, 3)
			pcall(function()
				if glueToggle then
					glueToggle:Set(false)
				end
			end)
		end
		task.spawn(function()
			if not targetGoal() then
				fail("No living target selected.")
				return
			end
			if selectedDummyName == ALL_DUMMIES then
				pumpSimRadius(true)
				if waitForAll then
					local ok, err = waitForOwnership(nil, function()
						return cancelled() or not waitForAll or selectedDummyName ~= ALL_DUMMIES
					end)
					if not ok then
						if not cancelled() then
							fail(err or "Wait cancelled.")
						end
						return
					end
				end
			else
				local dummy, _, err = acquireDummy()
				if cancelled() then
					return
				end
				if not dummy then
					fail(err)
					return
				end
			end

			local nextTeleport = os.clock()
			while not cancelled() do
				local now = os.clock()
				if now >= nextTeleport then
					-- Keeps a 20 Hz average on any frame rate; drops missed ticks after a hitch.
					nextTeleport = math.max(nextTeleport + Config.GlueInterval, now)
					local goal = targetGoal()
					if selectedDummyName == ALL_DUMMIES then
						pumpSimRadius()
						claimDummies(collectDummies())
					end
					if goal then
						moveOwned(goal)
					end
				end
				RunService.Heartbeat:Wait()
			end
		end)
	end

	----- Teleport (you, explicit button only) -----
	local function teleportLocalToPart(targetHrp)
		local char = LocalPlayer.Character
		local hrp = char and char:FindFirstChild("HumanoidRootPart")
		if not (hrp and targetHrp) then
			return false, "Character or target HumanoidRootPart missing."
		end
		local destPos = targetHrp.Position + targetHrp.CFrame.LookVector * 4
		local ok, err = pcall(function()
			char:PivotTo(CFrame.lookAt(destPos, targetHrp.Position))
			hrp.AssemblyLinearVelocity = Vector3.zero
			hrp.AssemblyAngularVelocity = Vector3.zero
		end)
		if not ok then
			return false, tostring(err)
		end
		return true
	end

	----- Animator state -----
	-- Calls Humanoid.Animator:LoadAnimation(anim) at Action4 priority using assets from
	-- ReplicatedStorage.Animations; Roblox replicates Animator tracks to other players natively.
	local FAV_CATEGORY = "Favourites (all categories)"
	local ALL_CATEGORY = "All Animations"
	local MAX_ENTRIES = 600 -- cap for the normal categories; "All Animations" is paged instead
	local PAGE_SIZE = 100

	local psCharFolders = {
		["Heian Sukuna"] = true,
		["Chara"] = true,
		["Gebura Red Mist"] = true,
		["Stardust Crusader"] = true,
		["Yuji"] = true,
		["Hakari"] = true,
		["Higuruma"] = true,
		["Walter"] = true,
		["Jimpee"] = true,
		["John Skill Builder"] = true,
		["Meaty Michael"] = true,
		["Invincible"] = true,
		["Leon"] = true,
		["Sanji"] = true,
		["Ryu"] = true,
		["Mobs"] = true,
		["Powers"] = true,
	}

	local selectedAnimCategory = "Attacks (PS / Exclusive)"
	local animSearchText = ""
	local selectedAnimName = nil
	local entries = {} -- sorted array of { name, key, obj }; favourites first
	local entryByName = {}
	local totalMatches = 0
	local animLoop = true
	local animSpeed = 1
	local activeTrack = nil
	local animDropdown = nil
	local animList = nil -- Rayfield's option list for the dropdown, found after the dropdown is created
	local animFilterBox = nil
	local animListConn = nil
	local allEntries = {} -- the whole "All Animations" list; `entries` holds only the current page
	local animPage, pageCount = 1, 1
	local searchToken = 0
	local showPage -- defined after the dropdown row code

	----- Favourites (persisted to JumpShowdownHubConfigs/_animfavs.txt as a JSON array) -----
	-- Key = path under ReplicatedStorage.Animations, e.g. "Attacks.Chara.Atonement.Hit".
	local FAV_FOLDER = "JumpShowdownHubConfigs"
	local FAV_FILE = FAV_FOLDER .. "/_animfavs.txt"
	local favs = {}

	local function loadFavs()
		if type(readfile) ~= "function" or type(isfile) ~= "function" then
			return
		end
		local okIs, exists = pcall(isfile, FAV_FILE)
		if not (okIs and exists) then
			return
		end
		local okRead, raw = pcall(readfile, FAV_FILE)
		if not okRead or type(raw) ~= "string" then
			return
		end
		local okDec, list = pcall(function()
			return HttpService:JSONDecode(raw)
		end)
		if okDec and type(list) == "table" then
			for _, k in ipairs(list) do
				if type(k) == "string" then
					favs[k] = true
				end
			end
		end
	end

	local function saveFavs()
		if type(writefile) ~= "function" then
			return
		end
		if type(makefolder) == "function" and type(isfolder) == "function" then
			local okF, has = pcall(isfolder, FAV_FOLDER)
			if okF and not has then
				pcall(makefolder, FAV_FOLDER)
			end
		end
		local list = {}
		for k in pairs(favs) do
			list[#list + 1] = k
		end
		table.sort(list)
		local okEnc, encoded = pcall(function()
			return HttpService:JSONEncode(list)
		end)
		if okEnc then
			pcall(writefile, FAV_FILE, encoded)
		end
	end

	loadFavs()

	-- Favourites first, then alphabetical.
	local function animOrder(a, b)
		local fa, fb = favs[a.key] == true, favs[b.key] == true
		if fa ~= fb then
			return fa
		end
		return a.name < b.name
	end

	local function sortEntries()
		table.sort(entries, animOrder)
	end

	-- Sorts and filters the whole list, then copies one page of it into `entries`.
	local function fillPage()
		table.sort(allEntries, animOrder)
		local query = string.lower(animSearchText or "")
		local matches = {}
		for _, e in ipairs(allEntries) do
			if query == "" or string.find(string.lower(e.name), query, 1, true) then
				matches[#matches + 1] = e
			end
		end
		totalMatches = #matches
		pageCount = math.max(1, math.ceil(#matches / PAGE_SIZE))
		animPage = math.clamp(animPage, 1, pageCount)
		table.clear(entries)
		for i = (animPage - 1) * PAGE_SIZE + 1, math.min(animPage * PAGE_SIZE, #matches) do
			entries[#entries + 1] = matches[i]
		end
	end

	local function buildEntries()
		table.clear(entries)
		table.clear(entryByName)
		totalMatches = 0

		local root = ReplicatedStorage:FindFirstChild("Animations")
		if not root then
			return
		end
		local rootCut = #root:GetFullName() + 2

		-- keepDupes: two Animation objects with the same full path both get a row (second one gets " (2)", ...), so nothing is dropped.
		local function addFromFolder(folder, prefix, favOnly, keepDupes)
			if not folder then
				return
			end
			local folderCut = #folder:GetFullName() + 2
			for _, d in ipairs(folder:GetDescendants()) do
				if d:IsA("Animation") and d.AnimationId ~= "" then
					local full = d:GetFullName()
					local key = full:sub(rootCut)
					if not favOnly or favs[key] then
						local name = favOnly and key or (prefix .. full:sub(folderCut))
						if keepDupes and entryByName[name] then
							local n = 2
							while entryByName[name .. " (" .. n .. ")"] do
								n += 1
							end
							name = name .. " (" .. n .. ")"
						end
						if not entryByName[name] then
							local e = { name = name, key = key, obj = d }
							entryByName[name] = e
							entries[#entries + 1] = e
						end
					end
				end
			end
		end

		if selectedAnimCategory == ALL_CATEGORY then
			addFromFolder(root, "", false, true)
		elseif selectedAnimCategory == FAV_CATEGORY then
			addFromFolder(root, "", true)
		elseif selectedAnimCategory == "Attacks (PS / Exclusive)" then
			local atk = root:FindFirstChild("Attacks")
			if atk then
				for _, child in ipairs(atk:GetChildren()) do
					if psCharFolders[child.Name] then
						addFromFolder(child, child.Name .. ".", false)
					end
				end
			end
		else
			addFromFolder(root:FindFirstChild(selectedAnimCategory), "", false)
		end

		sortEntries()

		totalMatches = #entries
		if selectedAnimCategory == ALL_CATEGORY then
			allEntries = table.clone(entries)
			fillPage()
		else
			table.clear(allEntries)
			for i = #entries, MAX_ENTRIES + 1, -1 do
				entryByName[entries[i].name] = nil
				entries[i] = nil
			end
		end
	end

	-- Rebuilds the entries for the selected category, keeps the selection when it still exists, and returns the
	-- dropdown options plus the option that should show as selected.
	local function computeAnimOptions()
		local prev = selectedAnimName
		buildEntries()
		if not (prev and entryByName[prev]) then
			selectedAnimName = entries[1] and entries[1].name or nil
		end
		local opts = {}
		for _, e in ipairs(entries) do
			opts[#opts + 1] = e.name
		end
		local current = selectedAnimName
		if #opts == 0 then
			opts[1] = "(None)"
			current = "(None)"
		end
		return opts, current
	end

	-- Called after the category changes. Rayfield re-creates the option rows; the stars / filter are re-attached
	-- by the ChildAdded hook below.
	local function refreshAnimList()
		local opts, current = computeAnimOptions()
		if animDropdown then
			pcall(function()
				animDropdown:Refresh(opts, { current })
			end)
		end
	end

	local function stopCustomAnim()
		if activeTrack then
			pcall(function()
				activeTrack:Stop(0.1)
				activeTrack:Destroy()
			end)
			activeTrack = nil
		end
	end

	local function playAnimObject(animObj)
		if not (animObj and animObj:IsA("Animation")) then
			return false, "Animation object missing."
		end
		local char = LocalPlayer.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		local animator = hum and hum:FindFirstChildOfClass("Animator")
		if not animator then
			return false, "LocalPlayer Animator missing."
		end

		stopCustomAnim()
		pcall(function()
			ContentProvider:PreloadAsync({ animObj })
		end)

		local ok, tr = pcall(function()
			return animator:LoadAnimation(animObj)
		end)
		if not ok or not tr then
			return false, "Failed to load animation."
		end

		tr.Priority = Enum.AnimationPriority.Action4
		tr.Looped = animLoop
		tr:Play(0.05, 1, animSpeed)
		activeTrack = tr
		return true
	end

	----- Animation Asset dropdown: clickable stars + filter box inside Rayfield's list -----
	-- Rayfield builds a dropdown as a frame named after the element ("Animation Asset") that holds a "List" with one
	-- row per option (rows are named after the option text). A star button is added to every row and a filter TextBox is
	-- added as the first row. The filter only hides / shows rows, so typing never rebuilds the list.
	local STAR_ON = Color3.fromRGB(255, 205, 40)
	local STAR_OFF = Color3.fromRGB(110, 116, 132)
	local desiredVisible = setmetatable({}, { __mode = "k" })

	local function findDropdownList(name)
		local roots = {}
		local okH, h = pcall(function()
			return gethui and gethui() or nil
		end)
		if okH and h then
			roots[#roots + 1] = h
		end
		roots[#roots + 1] = CoreGui
		roots[#roots + 1] = PlayerGui
		for _, root in ipairs(roots) do
			local okD, descendants = pcall(function()
				return root:GetDescendants()
			end)
			if okD then
				for _, d in ipairs(descendants) do
					if d.Name == name and d:IsA("GuiObject") then
						local list = d:FindFirstChild("List")
						if list and list:IsA("GuiObject") then
							return list
						end
					end
				end
			end
		end
		return nil
	end

	local function rowEntry(row)
		if not row:IsA("GuiObject") or row == animFilterBox then
			return nil
		end
		local e = entryByName[row.Name]
		if e then
			return e
		end
		local title = row:FindFirstChild("Title")
		if title and title:IsA("TextLabel") then
			return entryByName[title.Text]
		end
		return nil
	end

	local function rowMatches(e)
		if selectedAnimCategory == FAV_CATEGORY and not favs[e.key] then
			return false
		end
		local query = string.lower(animSearchText or "")
		return query == "" or string.find(string.lower(e.name), query, 1, true) ~= nil
	end

	-- Order (favourites first), visibility (filter) and star colour for every row.
	local function applyRowState()
		if not (animList and animList.Parent) then
			return
		end
		for i, e in ipairs(entries) do
			e.order = i
		end
		for _, row in ipairs(animList:GetChildren()) do
			local e = rowEntry(row)
			if e then
				row.LayoutOrder = e.order
				local show = rowMatches(e)
				desiredVisible[row] = show
				if row.Visible ~= show then
					row.Visible = show
				end
				local star = row:FindFirstChild("JSHubStar")
				if star then
					star.TextColor3 = favs[e.key] and STAR_ON or STAR_OFF
				end
			end
		end
	end

	local function attachRow(row, e)
		if not row:FindFirstChild("JSHubStar") then
			local interact = row:FindFirstChild("Interact")
			local z = ((interact and interact:IsA("GuiObject")) and interact.ZIndex or row.ZIndex) + 5
			local star = Instance.new("TextButton")
			star.Name = "JSHubStar"
			star.AnchorPoint = Vector2.new(1, 0.5)
			star.Position = UDim2.new(1, -6, 0.5, 0)
			star.Size = UDim2.fromOffset(26, 26)
			star.BackgroundTransparency = 1
			star.AutoButtonColor = false
			star.Font = Enum.Font.GothamBold
			star.TextSize = 18
			star.Text = "\u{2605}"
			star.TextColor3 = favs[e.key] and STAR_ON or STAR_OFF
			star.ZIndex = z
			star.Parent = row
			star.MouseButton1Click:Connect(function()
				local cur = rowEntry(row) or e
				if favs[cur.key] then
					favs[cur.key] = nil
				else
					favs[cur.key] = true
				end
				saveFavs()
				sortEntries()
				applyRowState()
			end)
		end
		-- If Rayfield re-shows a row the filter hid, hide it again.
		if not row:GetAttribute("JSHubVisHook") then
			row:SetAttribute("JSHubVisHook", true)
			row:GetPropertyChangedSignal("Visible"):Connect(function()
				local want = desiredVisible[row]
				if want ~= nil and row.Visible ~= want then
					row.Visible = want
				end
			end)
		end
	end

	-- A TextBox (not a Frame) so Rayfield's own "for every Frame in the list" loops leave it alone.
	local function ensureFilterBox()
		if animFilterBox and animFilterBox.Parent == animList then
			return
		end
		local tb = Instance.new("TextBox")
		tb.Name = "JSHubAnimFilter"
		tb.LayoutOrder = -100
		tb.Size = UDim2.new(1, -8, 0, 28)
		tb.BackgroundColor3 = Color3.fromRGB(34, 36, 46)
		tb.BorderSizePixel = 0
		tb.ClearTextOnFocus = false
		tb.Font = Enum.Font.Gotham
		tb.TextSize = 13
		tb.TextXAlignment = Enum.TextXAlignment.Left
		tb.TextColor3 = Color3.fromRGB(225, 229, 238)
		tb.PlaceholderColor3 = Color3.fromRGB(140, 148, 165)
		tb.PlaceholderText = "Filter animations (e.g. Sukuna, Chara, Void)"
		tb.Text = animSearchText or ""
		tb.ZIndex = 60

		local pad = Instance.new("UIPadding")
		pad.PaddingLeft = UDim.new(0, 8)
		pad.PaddingRight = UDim.new(0, 8)
		pad.Parent = tb

		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 6)
		corner.Parent = tb

		tb.Parent = animList
		tb:GetPropertyChangedSignal("Text"):Connect(function()
			animSearchText = tb.Text
			if selectedAnimCategory ~= ALL_CATEGORY then
				applyRowState()
				return
			end
			searchToken += 1
			local token = searchToken
			task.delay(0.3, function()
				if token == searchToken and selectedAnimCategory == ALL_CATEGORY and not SCRIPT_DESTROYED then
					showPage(1, "top")
				end
			end)
		end)
		animFilterBox = tb
	end

	local injectQueued = false
	local function injectRows()
		injectQueued = false
		if not (animList and animList.Parent) then
			return
		end
		local layout = animList:FindFirstChildOfClass("UIListLayout")
		if layout and layout.SortOrder ~= Enum.SortOrder.LayoutOrder then
			layout.SortOrder = Enum.SortOrder.LayoutOrder
		end
		if animList:IsA("ScrollingFrame") then
			animList.AutomaticCanvasSize = Enum.AutomaticSize.Y
			animList.CanvasSize = UDim2.new(0, 0, 0, 0)
		end
		ensureFilterBox()
		for _, row in ipairs(animList:GetChildren()) do
			local e = rowEntry(row)
			if e then
				attachRow(row, e)
			end
		end
		sortEntries()
		applyRowState()
	end

	local function queueInject()
		if injectQueued then
			return
		end
		injectQueued = true
		task.defer(injectRows)
	end

	local function attachToDropdown()
		for _ = 1, 20 do
			animList = findDropdownList("Animation Asset")
			if animList then
				break
			end
			task.wait(0.25)
		end
		if not animList then
			notify("Animations", "Could not find the Animation Asset dropdown list, so the star buttons and filter box are unavailable.", 6)
			return
		end
		animListConn = animList.ChildAdded:Connect(queueInject)
		injectRows()
	end

	----- Pages (All Animations only) -----
	local scrollToken = 0

	-- Waits for the new rows to be laid out. A closed dropdown is scrolled once it is opened.
	local function scrollList(edge)
		scrollToken += 1
		local token = scrollToken
		task.spawn(function()
			local wasClosed = false
			while token == scrollToken and animList and animList.Parent and not animList.Visible do
				wasClosed = true
				task.wait(0.1)
			end
			task.wait(wasClosed and 0.6 or 0.1)
			if token ~= scrollToken or not (animList and animList.Parent) then
				return
			end
			local y = 0
			if edge == "bottom" then
				y = math.max(0, animList.AbsoluteCanvasSize.Y - animList.AbsoluteWindowSize.Y)
			end
			animList.CanvasPosition = Vector2.new(0, y)
		end)
	end

	showPage = function(page, edge)
		animPage = page
		fillPage()
		local opts = {}
		for _, e in ipairs(entries) do
			opts[#opts + 1] = e.name
		end
		if #opts == 0 then
			opts[1] = "(None)"
		end
		if animDropdown then
			pcall(function()
				animDropdown:Refresh(opts, { selectedAnimName or opts[1] })
			end)
		end
		scrollList(edge)
	end

	local function turnPage(step)
		if selectedAnimCategory ~= ALL_CATEGORY then
			return
		end
		local page = animPage + step
		if page < 1 or page > pageCount then
			notify("Animations", step > 0 and "This is the last page." or "This is the first page.", 2)
			return
		end
		showPage(page, step > 0 and "top" or "bottom")
		notify("Animations", string.format("Page %d of %d (%d animations)", animPage, pageCount, totalMatches), 2)
	end

	----- Cleanup (runs from the hub's Destroy GUI button) -----
	onCleanup(function()
		teleportToken += 1
		searchToken += 1
		scrollToken += 1
		stopGlue()
		stopHold()
		stopCustomAnim()
		if animListConn then
			animListConn:Disconnect()
			animListConn = nil
		end
	end)

	----- UI: Glitches tab -----
	-- Order inside the tab: what you use most first (dummy control), then setup, NPC, animator and the sound bursts.
	local GlitchesTab = Window:CreateTab("Glitches", 4483362458)

	-- The locals declared in the logic above stay the live values; every control copies its value into `state` (so the
	-- Configs tab saves it) and into the matching local.
	selectedDummyName = state.dummyName
	selectedTargetName = state.dummyTarget
	dummyOffset = state.dummyOffset
	do
		local npcNames = getNpcNames()
		if state.npcName == "None" and npcNames[1] ~= "None" then
			state.npcName = npcNames[1]
		end
		selectedNpcName = state.npcName
	end

	-- ------------------------------------------------------------------------------------------------------------
	GlitchesTab:CreateSection("Dummy Control")

	local targetCtrl = addDropdown(GlitchesTab, "Dummy Target Player", "dummyTarget", getOtherPlayerNames(), false, function(v)
		selectedTargetName = v
	end)

	GlitchesTab:CreateButton({
		Name = "Teleport Dummy to Target (Instant)",
		Callback = function()
			task.spawn(function()
				local ok, err = teleportDummyToSelectedPlayer()
				if not ok then
					notify("Dummy", err or "Failed to teleport dummy.", 3)
				end
			end)
		end,
	})

	-- Not saved in configs: loading a config must never start the dummy moving by itself.
	glueToggle = GlitchesTab:CreateToggle({
		Name = "Glue Dummy to Target",
		CurrentValue = false,
		Callback = function(val)
			if val then
				startGlue()
			else
				stopGlue()
			end
		end,
	})

	GlitchesTab:CreateButton({
		Name = "TP to Dummy",
		Callback = function()
			local _, hrp = getDummy()
			local ok, err = teleportLocalToPart(hrp)
			if not ok then
				notify("Dummy", err or "Failed to teleport.", 3)
			end
		end,
	})

	-- ------------------------------------------------------------------------------------------------------------
	GlitchesTab:CreateSection("Dummy Setup")

	local WAIT_NAME = "Wait for ALL Ownership"

	-- Rayfield has no show/hide call, so the element's own frame is toggled. `marker` is a child that only that
	-- kind of element has. Returns a function that re-applies the rule.
	local function showOnlyWhen(name, marker, wanted)
		local frame = nil
		local function apply()
			if frame then
				frame.Visible = wanted()
			end
		end
		task.spawn(function()
			for _ = 1, 20 do
				local roots = { CoreGui, PlayerGui }
				local okH, h = pcall(function()
					return gethui and gethui() or nil
				end)
				if okH and h then
					table.insert(roots, 1, h)
				end
				for _, root in ipairs(roots) do
					pcall(function()
						for _, d in ipairs(root:GetDescendants()) do
							if d.Name == name and d:IsA("GuiObject") and d:FindFirstChild(marker) then
								frame = d
							end
						end
					end)
				end
				if frame then
					break
				end
				task.wait(0.25)
			end
			if not frame then
				notify("Glitches", "Could not find \"" .. name .. "\", so it stays visible.", 4)
				return
			end
			-- Rayfield's search box makes elements visible again; keep it hidden when it is not wanted.
			track(frame:GetPropertyChangedSignal("Visible"):Connect(function()
				if frame.Visible and not wanted() then
					frame.Visible = false
				end
			end))
			apply()
		end)
		return apply
	end

	local applyWaitVisibility = nil
	local dummyCtrl = addDropdown(GlitchesTab, "Active Dummy", "dummyName", getDummyNames(), false, function(v)
		selectedDummyName = v
		teleportToken += 1
		if v ~= ALL_DUMMIES and waitForAll and waitToggle then
			waitToggle:Set(false)
		end
		if applyWaitVisibility then
			applyWaitVisibility()
		end
	end)

	-- Not saved in configs, like the glue toggle.
	waitToggle = GlitchesTab:CreateToggle({
		Name = WAIT_NAME,
		CurrentValue = false,
		Callback = function(val)
			waitForAll = val
			teleportToken += 1
		end,
	})

	applyWaitVisibility = showOnlyWhen(WAIT_NAME, "Switch", function()
		return selectedDummyName == ALL_DUMMIES
	end)

	statusLabel = GlitchesTab:CreateLabel("Ownership: hold is off (enable it below to monitor)")

	-- Off by default: holding raises the simulation radius to 9e9 and checks ownership every frame, which loads the client
	-- for the whole session. The dummy buttons raise the radius themselves when you press them.
	addToggle(GlitchesTab, "Hold Ownership (re-pump sim radius, check every frame)", "holdOwnership", function(val)
		if val then
			startHold()
		else
			stopHold()
		end
	end)

	addSlider(GlitchesTab, "Dummy Offset Behind Target", "dummyOffset", 0, 20, 0.5, function(v)
		dummyOffset = v
	end, " studs")

	-- ------------------------------------------------------------------------------------------------------------
	GlitchesTab:CreateSection("NPC")

	local npcCtrl = addDropdown(GlitchesTab, "Target NPC", "npcName", getNpcNames(), false, function(v)
		selectedNpcName = v
	end)

	GlitchesTab:CreateButton({
		Name = "TP to Selected NPC",
		Callback = function()
			local npc = getSelectedNpc()
			if not npc then
				notify("NPC TP", "No NPC selected.", 3)
				return
			end
			local ok, err = teleportLocalToPart(npc:FindFirstChild("HumanoidRootPart"))
			if not ok then
				notify("NPC TP", err or "Failed to teleport to NPC.", 3)
			end
		end,
	})

	GlitchesTab:CreateButton({
		Name = "Teleport Dummy to Selected NPC (Instant)",
		Callback = function()
			local npc = getSelectedNpc()
			if not npc then
				notify("NPC Dummy", "No NPC selected.", 3)
				return
			end
			task.spawn(function()
				local ok, err = teleportDummyToModel(npc)
				if not ok then
					notify("NPC Dummy", err or "Failed to teleport dummy to NPC.", 3)
				end
			end)
		end,
	})

	-- The three lists above refresh themselves when players join or leave and when NPC models appear or go.
	do
		local queued = false
		local lastSig = {}
		local function sigOf(list)
			return table.concat(list, "\1")
		end
		local function refreshLists()
			if SCRIPT_DESTROYED then
				return
			end
			local players, npcs = getOtherPlayerNames(), getNpcNames()
			if sigOf(players) ~= lastSig.players then
				lastSig.players = sigOf(players)
				refreshChoice(targetCtrl, "dummyTarget", players, SELF_OPTION)
			end
			if sigOf(npcs) ~= lastSig.npcs then
				lastSig.npcs = sigOf(npcs)
				refreshChoice(dummyCtrl, "dummyName", getDummyNames(), "M1ing Dummy")
				refreshChoice(npcCtrl, "npcName", npcs, npcs[1])
			end
		end
		local function queueRefresh()
			if queued then
				return
			end
			queued = true
			task.delay(0.6, function()
				queued = false
				pcall(refreshLists)
			end)
		end
		lastSig.players = sigOf(getOtherPlayerNames())
		lastSig.npcs = sigOf(getNpcNames())
		track(Players.PlayerAdded:Connect(queueRefresh))
		track(Players.PlayerRemoving:Connect(queueRefresh))
		local models = workspace:FindFirstChild("Models")
		if models then
			track(models.ChildAdded:Connect(queueRefresh))
			track(models.ChildRemoved:Connect(queueRefresh))
		end
	end

	-- ------------------------------------------------------------------------------------------------------------
	GlitchesTab:CreateSection("Server-Replicated Animator (PS / MVPs / Emotes / Bosses)")

	GlitchesTab:CreateButton({
		Name = "Play/Stop animation",
		Callback = function()
			local playing = false
			if activeTrack then
				local okP, isPlaying = pcall(function()
					return activeTrack.IsPlaying
				end)
				playing = okP and isPlaying == true
			end
			if playing then
				stopCustomAnim()
				return
			end
			local e = selectedAnimName and entryByName[selectedAnimName]
			if not e then
				notify("Animations", "No valid animation selected.", 3)
				return
			end
			task.spawn(function()
				local ok, err = playAnimObject(e.obj)
				if not ok then
					notify("Animations", err or "Failed.", 3)
				end
			end)
		end,
	})

	local pageButtons = {}

	local categoryCtrl = nil
	categoryCtrl = addDropdown(GlitchesTab, "Animation Category", "animCategory", {
		ALL_CATEGORY,
		"Attacks (PS / Exclusive)",
		"MVPs",
		"CharacterSpawnAnimations",
		"WorldEvents",
		"Emotes",
		"Global",
		"Parries",
		"Items",
		FAV_CATEGORY,
	}, false, function(v)
		-- Configs saved before the rename still hold the old label.
		if v == "All Animations (Super Laggy)" then
			state.animCategory = ALL_CATEGORY
			categoryCtrl:Set({ ALL_CATEGORY })
			return
		end
		selectedAnimCategory = v
		animPage = 1
		searchToken += 1
		refreshAnimList()
		for _, apply in ipairs(pageButtons) do
			apply()
		end
	end)

	local initialOpts, initialCurrent = computeAnimOptions()

	-- The star / filter row code finds this dropdown by its name, "Animation Asset".
	animDropdown = reg("animAsset", "Dropdown", GlitchesTab:CreateDropdown({
		Name = "Animation Asset",
		Options = initialOpts,
		CurrentOption = { initialCurrent or initialOpts[1] },
		MultipleOptions = false,
		Callback = function(opt)
			local chosen = type(opt) == "table" and opt[1] or opt
			if chosen and entryByName[chosen] then
				selectedAnimName = chosen
				state.animAsset = chosen
			end
		end,
	}))

	for _, button in ipairs({ { "Previous Page", -1 }, { "Next Page", 1 } }) do
		GlitchesTab:CreateButton({
			Name = button[1],
			Callback = function()
				turnPage(button[2])
			end,
		})
		pageButtons[#pageButtons + 1] = showOnlyWhen(button[1], "Interact", function()
			return selectedAnimCategory == ALL_CATEGORY
		end)
	end

	addToggle(GlitchesTab, "Loop Animation", "animLoop", function(val)
		animLoop = val
		if activeTrack then
			pcall(function()
				activeTrack.Looped = val
			end)
		end
	end)

	-- 0x freezes the pose, 1x is normal speed, 3x is triple speed. Takes effect on the playing animation immediately.
	addSlider(GlitchesTab, "Animation Speed (0x = freeze)", "animSpeed", 0, 3, 0.05, function(val)
		animSpeed = val
		if activeTrack then
			pcall(function()
				activeTrack:AdjustSpeed(val)
			end)
		end
	end, "x")

	-- ------------------------------------------------------------------------------------------------------------
	-- Sounds: both bursts fire the AttackInput remote. The sizes are free numbers (no cap); a burst is spread over frames so a
	-- huge number never freezes the client, and pressing the burst button again stops it.
	-- The old loop toggles never ran: the loop tested a variable that was still empty on its first pass. These loops use a
	-- generation counter instead, so each toggle can start and stop cleanly.
	-- ------------------------------------------------------------------------------------------------------------
	GlitchesTab:CreateSection("Sounds")

	local SOUND_FIRES_PER_FRAME = 100000 -- one fire = 2 remote calls; raise this for faster bursts

	local function getAttackInput()
		local remotes = LocalPlayer:FindFirstChild("Remotes")
		local combat = remotes and remotes:FindFirstChild("Combat")
		return combat and combat:FindFirstChild("AttackInput")
	end

	local function fireSoundBurst(kind, count, cancelled)
		local atk = getAttackInput()
		if not atk then
			return false, "AttackInput remote not found."
		end
		local total = math.floor(tonumber(count) or 0)
		if total < 1 then
			return false, "Enter a number of 1 or more."
		end
		local done = 0
		while done < total do
			local chunk = math.min(SOUND_FIRES_PER_FRAME, total - done)
			for _ = 1, chunk do
				if kind == "slip" then
					-- GoofySlip: a WallRun slip without a wall stacks the slip sound for everyone.
					atk:FireServer("WallRun", true)
					atk:FireServer("WallRun", false, { Slipped = true })
				else
					-- Block clack: Block toggled faster than a hand can, 3D SFX for clients within ~100 studs.
					atk:FireServer("Block", true)
					atk:FireServer("Block", false)
				end
			end
			done += chunk
			if done < total then
				RunService.Heartbeat:Wait()
				if cancelled() or SCRIPT_DESTROYED or not atk.Parent then
					return false, "Stopped."
				end
			end
		end
		return true
	end

	local function addSoundGroup(kind, countKey, countName, onceName, loopName, loopInterval)
		local onceGen, loopGen, onceRunning = 0, 0, false
		local onceBtn, loopToggle

		addNumberInput(GlitchesTab, countName, countKey, 1)

		onceBtn = GlitchesTab:CreateButton({
			Name = onceName,
			Callback = function()
				if onceRunning then
					onceGen += 1 -- pressing again stops the running burst
					return
				end
				onceRunning = true
				onceGen += 1
				local my = onceGen
				pcall(function()
					onceBtn:Set("Stop: " .. onceName)
				end)
				task.spawn(function()
					local ok, err = fireSoundBurst(kind, state[countKey], function()
						return my ~= onceGen
					end)
					onceRunning = false
					pcall(function()
						onceBtn:Set(onceName)
					end)
					if not ok and err ~= "Stopped." then
						notify("Sounds", err or "Failed.", 3)
					end
				end)
			end,
		})

		-- Not saved in configs: loading a config must never start a sound loop by itself.
		loopToggle = GlitchesTab:CreateToggle({
			Name = loopName,
			CurrentValue = false,
			Callback = function(val)
				loopGen += 1
				if not val then
					return
				end
				local my = loopGen
				task.spawn(function()
					while my == loopGen and not SCRIPT_DESTROYED do
						local ok, err = fireSoundBurst(kind, state[countKey], function()
							return my ~= loopGen
						end)
						if my ~= loopGen then
							return
						end
						if not ok then
							notify("Sounds", err or "Failed.", 3)
							task.defer(function()
								pcall(function()
									loopToggle:Set(false)
								end)
							end)
							return
						end
						task.wait(loopInterval)
					end
				end)
			end,
		})

		onCleanup(function()
			onceGen += 1
			loopGen += 1
		end)
	end

	addSoundGroup("slip", "slipCount", "GoofySlip Burst Size (any number)", "Fire GoofySlip Sound Burst", "GoofySlip Loop", 0.35)
	addSoundGroup("block", "blockCount", "Block Clack Burst Size (any number)", "Fire Block Clack Burst", "Block Clack Loop", 0.15)

	-- ------------------------------------------------------------------------------------------------------------
	-- Incoming spam filter: drops GoofySlip / Block-clack effects on this client before the game does any work for them.
	-- Hook point: Modules.Player.Replication.FireEffect(effectPath, effectName, ...). Needs hookfunction + restorefunction.
	-- ------------------------------------------------------------------------------------------------------------
	GlitchesTab:CreateSection("Incoming Spam Filter (client-side)")

	do
		local BLOCK_GUARD_INTERVAL = 0.1 -- seconds between blocks per player
		local stats = { slip = 0, blockDropped = 0 }
		local lastBlockStart = setmetatable({}, { __mode = "k" })
		local blockShown = setmetatable({}, { __mode = "k" })
		local hookTarget, refreshToken = nil, 0
		local filterStatus = nil
		local spamCtrl

		local function formatStats()
			return string.format("Dropped locally: GoofySlip %d | Block Start/Stop %d", stats.slip, stats.blockDropped)
		end

		local function installHook()
			if hookTarget then
				return true
			end
			if typeof(hookfunction) ~= "function" or typeof(restorefunction) ~= "function" then
				return false, "Executor has no hookfunction/restorefunction."
			end
			local okReq, Rep = pcall(function()
				return require(ReplicatedStorage.Modules.Player.Replication)
			end)
			if not (okReq and type(Rep) == "table" and typeof(Rep.FireEffect) == "function") then
				return false, "Replication.FireEffect not found (game update?)."
			end
			local target = Rep.FireEffect
			local original
			original = hookfunction(target, function(self, effectPath, effectName, ...)
				if effectPath == "Global/Impact" then
					if state.filterSpam and effectName == "GoofySlip" then
						stats.slip += 1
						return
					end
				elseif effectPath == "Global/Block" and state.filterSpam then
					if effectName == "Start" or effectName == "Stop" then
						local src = ... -- the player's HumanoidRootPart, same instance for Start and Stop
						if typeof(src) == "Instance" then
							if effectName == "Start" then
								local now = os.clock()
								local prev = lastBlockStart[src]
								if prev and now - prev < BLOCK_GUARD_INTERVAL then
									stats.blockDropped += 1
									return
								end
								lastBlockStart[src] = now
								blockShown[src] = true
							else
								-- Drop a Stop only when this source's Start was dropped, so a block that began before the
								-- guard was enabled can still end.
								if lastBlockStart[src] ~= nil and not blockShown[src] then
									stats.blockDropped += 1
									return
								end
								blockShown[src] = nil
							end
						end
					end
				end
				return original(self, effectPath, effectName, ...)
			end)
			hookTarget = target
			refreshToken += 1
			local my = refreshToken
			task.spawn(function()
				local lastText = ""
				while my == refreshToken and hookTarget do
					task.wait(1)
					local text = formatStats()
					if text ~= lastText and filterStatus then
						lastText = text
						pcall(function()
							filterStatus:Set(text)
						end)
					end
				end
			end)
			return true
		end

		onCleanup(function()
			refreshToken += 1
			if hookTarget then
				pcall(restorefunction, hookTarget)
				hookTarget = nil
			end
		end)

		-- Turning the filter on installs the hook; if that fails the toggle switches itself back off.
		local function onFilter(val)
			table.clear(lastBlockStart)
			table.clear(blockShown)
			if not val then
				return
			end
			local ok, err = installHook()
			if not ok then
				notify("Spam Filter", err or "Spam filter unavailable.", 4)
				task.defer(function()
					pcall(function()
						spamCtrl:Set(false)
					end)
				end)
			end
		end

		filterStatus = GlitchesTab:CreateLabel(formatStats())
		spamCtrl = addToggle(GlitchesTab, "Ignore GoofySlip + Block Spam", "filterSpam", onFilter)
	end


	----- Boot -----
	task.spawn(attachToDropdown)
end)
if not okGlitches then
	warn("[JumpShowdownHub] Glitches tab failed to load:", errGlitches)
	pcall(function()
		Rayfield:Notify({
			Title = "Glitches tab",
			Content = "Failed to load: " .. tostring(errGlitches),
			Duration = 6,
		})
	end)
end
end

-- =====================================================================================================================
-- Tab: Cosmetics (client-only Stardust Crusader skin: outfit, stand, idle/run, M1s, front dash)
-- =====================================================================================================================
;(function() -- own function: a do-block here overflows the local limit
	local Players = game:GetService("Players")
	local RS = game:GetService("ReplicatedStorage")
	local RunService = game:GetService("RunService")
	local me = Players.LocalPlayer
	state.stardustSkin = false
	state.stardustLocalOnly = false

	local env = type(getgenv) == "function" and getgenv() or _G
	local look = env.JSHubStardustLook -- survives re-running the hub in the same session
	local conns, tracks, added, userAuras = {}, {}, {}, {}
	local shadowWM, shadowModel, shadowAnimator, shadowConn = nil, nil, nil, nil
	local shadowPairs = {}
	local suppressedTracks = setmetatable({}, { __mode = "k" })
	local shouldShadowDrive
	local stand, standUntil = nil, 0
	local status
	local standSummoned = false -- toggled with Z
	local attack = {
		untilTime = 0,
		dashUntil = 0,
		dashSeq = 0,
		dashFinished = true,
		parryUntil = 0,
		emoting = false,
		mirrors = {},
		dashCopies = {}, -- local-only: shadow rig copies of the game's side dash, vault and wall run tracks
		ids = nil,
		module = nil,
		originals = {},
		blockModule = nil,
		blockOriginal = nil,
	}
	-- Stand offsets from the character, read from the Stand's "Mover" joint on a Stardust character (place version 5 copy).
	-- The joint runs from the stand to the character, so these are the inverse of where the stand ends up.
	local STAND_IDLE = Vector3.new(-1.5, -1, -1.5) -- right, up and behind
	local STAND_ATTACK = Vector3.new(0, 0, 3) -- 3 studs ahead
	local STAND_HIDDEN = Vector3.new(0, 1, 0.25) -- inside the torso; summoning slides out of here
	local STAND_EMOTE = Vector3.new(4, 0, 0) -- beside the character when mirroring an emote
	local STAND_DASH = Vector3.zero -- front dash on the copy: the stand's own animation carries it forward
	local STAND_DASH_HIT_DELAY = 0.84 -- fallback if ForwardDash attribute never clears
	-- Run and jump as the copy (place version 5) plays them: its Movement module and tracks measured there.
	attack.RUN_ANIM_SPEED = 1.05 -- times the Run animation's SpeedMultiplier attribute
	attack.RUN_ANIM_STUDS = 28 -- horizontal speed at which the run plays at exactly that rate
	attack.AIR_RUN_ANIM_SPEED = 0.5 -- replaces RUN_ANIM_SPEED during a running jump
	attack.JUMP_ANIM_ID = "rbxassetid://125750702" -- the copy's Animations.Movement.Jump

	local function find(root, ...)
		for _, name in ipairs({ ... }) do
			root = root and root:FindFirstChild(name)
		end
		return root
	end

	local function setStatus(text)
		if status then
			pcall(function()
				status:Set(text)
			end)
		end
	end

	----- Saved look -----
	-- Read from the executor workspace (JSHub_StardustLook.json).
	local LOOK_FILE = "JSHub_StardustLook.json"
	local HttpService = game:GetService("HttpService")

	local function unpackValue(v)
		if type(v) ~= "table" then
			return v
		end
		local tag = v[1]
		if tag == "v3" then
			return Vector3.new(v[2], v[3], v[4])
		elseif tag == "v2" then
			return Vector2.new(v[2], v[3])
		elseif tag == "cf" then
			return CFrame.new(table.unpack(v, 2))
		elseif tag == "c3" then
			return Color3.new(v[2], v[3], v[4])
		elseif tag == "nr" then
			return NumberRange.new(v[2], v[3])
		elseif tag == "en" then
			return Enum[v[2]][v[3]]
		end
		local keys = {}
		for _, k in ipairs(v[2]) do
			keys[#keys + 1] = tag == "ns" and NumberSequenceKeypoint.new(k[1], k[2], k[3])
				or ColorSequenceKeypoint.new(k[1], Color3.new(k[2], k[3], k[4]))
		end
		return tag == "ns" and NumberSequence.new(keys) or ColorSequence.new(keys)
	end

	local function unpackTree(data)
		local byId, refs = {}, {}
		local function node(n)
			local inst
			if n.c == "MeshPart" then
				inst = game:GetService("AssetService"):CreateMeshPartAsync(n.mesh)
			else
				inst = Instance.new(n.c == "ManualWeld" and "Weld" or n.c)
			end
			inst.Name = n.n
			byId[n.i] = inst
			for prop, v in pairs(n.p) do
				if type(v) == "table" and (v[1] == "ref" or v[1] == "ext") then
					refs[#refs + 1] = { inst, prop, v[1], v[2] }
				else
					pcall(function()
						inst[prop] = unpackValue(v)
					end)
				end
			end
			for k, v in pairs(n.a or {}) do
				inst:SetAttribute(k, unpackValue(v))
			end
			for _, tag in ipairs(n.t or {}) do
				inst:AddTag(tag)
			end
			for _, child in ipairs(n.ch) do
				node(child).Parent = inst
			end
			return inst
		end
		local root = node(data)
		for _, r in ipairs(refs) do
			local inst, prop, kind, target = table.unpack(r)
			if kind == "ref" then
				inst[prop] = byId[target]
			else
				inst:SetAttribute("Ext" .. prop, target)
			end
		end
		return root
	end

	local function buildLook(data)
		local built = { from = data.from, parts = {}, auras = {}, stand = unpackTree(data.stand) }
		for _, tree in ipairs(data.parts) do
			built.parts[#built.parts + 1] = unpackTree(tree)
		end
		for _, aura in ipairs(data.auras) do
			built.auras[#built.auras + 1] = { part = aura.part, emitter = unpackTree(aura.tree) }
		end
		return built
	end

	local EMBEDDED_LOOK = [=[{"stand":{"i":1,"p":{"PrimaryPart":["ref",20]},"c":"Model","ch":[{"i":2,"p":[],"c":"AnimationController","ch":[{"i":3,"p":[],"c":"Animator","ch":[],"n":"Animator"}],"n":"Humanoid"},{"i":4,"p":{"Reflectance":0,"CanCollide":false,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"CFrame":["cf",380.7577209472656,10.748434066772461,389.4159851074219,-0.7905979752540588,0.45416104793548586,-0.41072240471839907,0.11177178472280503,0.7665113806724548,0.6324297785758972,0.6020483374595642,0.45409059524536135,-0.656764805316925],"Transparency":1,"CastShadow":true,"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"Shape":["en","PartType","Block"],"Size":["v3",2.0012664794921877,1.0006332397460938,1.0006332397460938]},"c":"Part","a":{"Invisible":true},"ch":[{"i":5,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974110709","CFrame":["cf",380.7987060546875,11.857461929321289,389.2725524902344,0.7905979752540588,0.45416104793548586,0.41072240471839907,-0.11177178472280503,0.7665113806724548,-0.6324297785758972,-0.6020483374595642,0.45409059524536135,0.656764805316925],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",2.063034772872925,2.5837364196777345,2.9611237049102785]},"c":"MeshPart","ch":[{"i":6,"p":{"C1":["cf",0.005205271299928427,0.8035671710968018,0.7787474989891052,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",4],"Part0":["ref",5]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974110567","n":"Meshes/sprefaite_HAIR.001"},{"i":7,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9981308988","CFrame":["cf",381.1717834472656,10.564366340637207,389.9935302734375,0.7905979752540588,0.45416104793548586,0.41072240471839907,-0.11177178472280503,0.7665113806724548,-0.6324297785758972,-0.6020483374595642,0.45409059524536135,0.656764805316925],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",0.1438121348619461,0.2043965756893158,0.056778497993946078]},"c":"MeshPart","ch":[{"i":8,"p":{"C1":["cf",-0.0002154384710593149,0.30920806527137759,-0.6657743453979492,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",4],"Part0":["ref",7]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974111817","n":"Meshes/sprefaite_Circle.007"},{"i":9,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974111586","CFrame":["cf",381.06744384765627,10.717934608459473,389.8280029296875,0.7905979752540588,0.45416104793548586,0.41072240471839907,-0.11177178472280503,0.7665113806724548,-0.6324297785758972,-0.6020483374595642,0.45409059524536135,0.656764805316925],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",1.3590867519378663,0.27960285544395449,0.48057374358177187]},"c":"MeshPart","ch":[{"i":10,"p":{"C1":["cf",-0.0002154384710593149,0.30437174439430239,-0.4170888662338257,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",4],"Part0":["ref",9]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974111396","n":"Meshes/sprefaite_Plane.023"},{"i":11,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974104947","CFrame":["cf",380.79827880859377,10.77570915222168,389.4638366699219,0.7905979752540588,0.45416104793548586,0.41072240471839907,-0.11177178472280503,0.7665113806724548,-0.6324297785758972,-0.6020483374595642,0.45409059524536135,0.656764805316925],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",1.3116827011108399,0.41824668645858767,0.4182468056678772]},"c":"MeshPart","ch":[{"i":12,"p":{"C1":["cf",-0.0002154384710593149,0.06105031073093414,-0.030828548595309259,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",4],"Part0":["ref",11]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974104758","n":"Meshes/sprefaite_Circle.002"},{"i":13,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974111123","CFrame":["cf",381.1473388671875,10.601997375488282,389.9544372558594,0.7905979752540588,0.45416104793548586,0.41072240471839907,-0.11177178472280503,0.7665113806724548,-0.6324297785758972,-0.6020483374595642,0.45409059524536135,0.656764805316925],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",0.21065329015254975,0.2993960976600647,0.08681568503379822]},"c":"MeshPart","ch":[{"i":14,"p":{"C1":["cf",-0.0002154384710593149,0.30920806527137759,-0.6062715649604797,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",4],"Part0":["ref",13]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974110991","n":"Meshes/sprefaite_Circle.044"},{"i":15,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9981486940","CFrame":["cf",380.7685241699219,10.729065895080567,389.43341064453127,0.7905979752540588,0.45416104793548586,0.41072240471839907,-0.11177178472280503,0.7665113806724548,-0.6324297785758972,-0.6020483374595642,0.45409059524536135,0.656764805316925],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",1.20729660987854,1.2121686935424805,1.200903058052063]},"c":"MeshPart","ch":[{"i":16,"p":{"C1":["cf",-0.0002154384710593149,-0.002025382127612829,-0.02813209407031536,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",4],"Part0":["ref",15]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974112102","n":"Meshes/sprefaite_Circle.001"},{"i":17,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":0.5,"FlipbookFramerate":["nr",1,1],"Drag":0,"FlipbookStartRandom":false,"TimeScale":1,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",1,2],"Speed":["nr",1,1],"Brightness":2,"FlipbookLayout":["en","ParticleFlipbookLayout","Grid8x8"],"Size":["ns",[[0,1.9036288261413575,0],[1,1.9036288261413575,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","OneShot"],"RotSpeed":["nr",0,0],"Texture":"rbxassetid://12683695494","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":8,"SpreadAngle":["v2",5,5],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.25,0.800000011920929,0],[0.6000000238418579,0.8999999761581421,0],[0.8999999761581421,0.949999988079071,0],[1,1,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",0,360],"LightEmission":1,"Acceleration":["v3",0,0.5,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.06666667014360428,0,1],[1,0.06666667014360428,0,1]]]},"c":"ParticleEmitter","ch":[],"n":"AuraCloud"},{"i":18,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":0.5,"FlipbookFramerate":["nr",60,60],"Drag":1,"FlipbookStartRandom":false,"TimeScale":0.25,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",0.75,1.5],"Speed":["nr",0,5],"Brightness":5,"FlipbookLayout":["en","ParticleFlipbookLayout","Grid8x8"],"Size":["ns",[[0,0.4000000059604645,0.10000000149011612],[1,0.20000000298023225,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","OneShot"],"RotSpeed":["nr",-30,30],"Texture":"rbxassetid://10536437810","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":15,"SpreadAngle":["v2",360,360],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.10000000149011612,0.30000001192092898,0],[1,0.5,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",0,360],"LightEmission":1,"Acceleration":["v3",0,5,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.14901961386203767,0,1],[1,0.14901961386203767,0,1]]]},"c":"ParticleEmitter","a":{"EmitCount":9},"ch":[],"n":"JoeStars"},{"i":19,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":-2,"FlipbookFramerate":["nr",1,1],"Drag":0,"FlipbookStartRandom":false,"TimeScale":1,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",1,1],"Speed":["nr",0,0],"Brightness":3,"FlipbookLayout":["en","ParticleFlipbookLayout","None"],"Size":["ns",[[0,0.4311484396457672,0],[0.4000000059604645,1.207215666770935,0],[0.699999988079071,1.5090197324752808,0],[0.875,1.207215666770935,0],[1,0.646722674369812,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","Loop"],"RotSpeed":["nr",-45,45],"Texture":"rbxassetid://7130084926","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":25,"SpreadAngle":["v2",0,0],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.20000000298023225,0.800000011920929,0],[0.5,0.8500000238418579,0],[1,1,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",-90,90],"LightEmission":1,"Acceleration":["v3",0,1,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.06666667014360428,0,1],[1,0.06666667014360428,0,1]]]},"c":"ParticleEmitter","ch":[],"n":"Aura"}],"n":"Head"},{"i":20,"p":{"Reflectance":0,"CanCollide":false,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"CFrame":["cf",379.9189147949219,9.369697570800782,388.6488342285156,0.498088538646698,-2.0561287783493755e-8,-0.8671262264251709,1.3632466711044345e-8,1,-1.5881324699762446e-8,0.8671262264251709,-3.9107646010450029e-9,0.498088538646698],"Transparency":1,"CastShadow":true,"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"Shape":["en","PartType","Block"],"Size":["v3",2.0012664794921877,2.0012664794921877,1.0006332397460938]},"c":"Part","a":{"Invisible":true},"ch":[{"i":21,"p":{"C1":["cf",0,0,0,-1,0,0,0,0,1,0,1,-0],"C0":["cf",0,0,0,-1,0,0,0,0,1,0,1,-0],"Part1":["ref",110],"Part0":["ref",20]},"c":"Motor6D","ch":[],"n":"Root Hip"},{"i":22,"p":{"CFrame":["cf",0,0,0,1,0,0,0,1,0,0,0,1]},"c":"Attachment","ch":[],"n":"RootAttachment"},{"i":23,"p":{"C1":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"C0":["cf",-1.5,-1,-1.5,1,0,0,0,1,0,0,0,1],"Part1":["ext","HumanoidRootPart"],"Part0":["ref",20]},"c":"Motor6D","a":{"Speed":10,"Offset":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Aggression":0.04},"t":["StandJoint"],"ch":[],"n":"Mover"}],"n":"HumanoidRootPart"},{"i":24,"p":{"Reflectance":0,"CanCollide":false,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"CFrame":["cf",381.249267578125,9.23958683013916,388.6964111328125,-0.42602983117103579,-0.7310171127319336,-0.5330227017402649,0.8481176495552063,-0.1176014095544815,-0.5165913701057434,0.3149528503417969,-0.6721493005752564,0.6700902581214905],"Transparency":1,"CastShadow":true,"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"Shape":["en","PartType","Block"],"Size":["v3",1.0006332397460938,2.0012664794921877,1.0006332397460938]},"c":"Part","a":{"Invisible":true},"ch":[{"i":25,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974118753","CFrame":["cf",382.22198486328127,8.793304443359375,389.0855407714844,0.42602983117103579,-0.7310171127319336,0.5330227017402649,-0.8481176495552063,-0.1176014095544815,0.5165913701057434,-0.3149528503417969,-0.6721493005752564,-0.6700902581214905],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",0.031835343688726428,0.18405809998512269,0.20117947459220887]},"c":"MeshPart","ch":[{"i":26,"p":{"C1":["cf",-0.67034912109375,-0.9201400279998779,-0.02718353271484375,0,0,-1,0,1,0,1,0,0],"C0":["cf",0,0,0,0,0,1,0,1,-0,-1,0,0],"Part1":["ref",24],"Part0":["ref",25]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974118508","n":"Meshes/sprefaite_Sphere.001"},{"i":27,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974119136","CFrame":["cf",381.57366943359377,8.740837097167969,388.5279846191406,0.42602983117103579,-0.7310171127319336,0.5330227017402649,-0.8481176495552063,-0.1176014095544815,0.5165913701057434,-0.3149528503417969,-0.6721493005752564,-0.6700902581214905],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",0.06093401089310646,0.4162466824054718,0.42695116996765139]},"c":"MeshPart","ch":[{"i":28,"p":{"C1":["cf",-0.6142425537109375,-0.06527459621429444,-0.02811431884765625,0,0,-1,0,1,0,1,0,0],"C0":["cf",0,0,0,0,0,1,0,1,-0,-1,0,0],"Part1":["ref",24],"Part0":["ref",27]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974119034","n":"Meshes/sprefaite_Circle.011"},{"i":29,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974119409","CFrame":["cf",381.60321044921877,8.68198013305664,388.5061340332031,0.42602983117103579,-0.7310171127319336,0.5330227017402649,-0.8481176495552063,-0.1176014095544815,0.5165913701057434,-0.3149528503417969,-0.6721493005752564,-0.6700902581214905],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",0.13390713930130006,0.3255574107170105,0.3339296579360962]},"c":"MeshPart","ch":[{"i":30,"p":{"C1":["cf",-0.6836395263671875,-0.06527459621429444,-0.02811431884765625,0,0,-1,0,1,0,1,0,0],"C0":["cf",0,0,0,0,0,1,0,1,-0,-1,0,0],"Part1":["ref",24],"Part0":["ref",29]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974119324","n":"Meshes/sprefaite_Circle.012"},{"i":31,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"","CFrame":["cf",380.56402587890627,9.063570022583008,387.9254150390625,0.42602983117103579,-0.7310171127319336,0.5330227017402649,-0.8481176495552063,-0.1176014095544815,0.5165913701057434,-0.3149528503417969,-0.6721493005752564,-0.6700902581214905],"Transparency":0,"Color":["c3",0.9725490212440491,0.9725490212440491,0.9725490212440491],"Anchored":false,"Massless":true,"Material":["en","Material","SmoothPlastic"],"CastShadow":true,"Size":["v3",1.0775460004806519,0.37479275465011599,1.0630930662155152]},"c":"MeshPart","ch":[{"i":32,"p":{"C1":["cf",-0.1001739501953125,1.0398521423339844,-0.060455322265625,0,0,-1,0,1,0,1,0,0],"C0":["cf",0,0,0,0,0,1,0,1,-0,-1,0,0],"Part1":["ref",24],"Part0":["ref",31]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974120089","n":"Meshes/sprefaite_Cube.018"},{"i":33,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974118183","CFrame":["cf",381.8609619140625,9.285360336303711,389.17633056640627,0.42602983117103579,-0.7310171127319336,0.5330227017402649,-0.8481176495552063,-0.1176014095544815,0.5165913701057434,-0.3149528503417969,-0.6721493005752564,-0.6700902581214905],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",1.2003822326660157,0.11263974010944367,1.2782950401306153]},"c":"MeshPart","ch":[{"i":34,"p":{"C1":["cf",-0.0706329345703125,-0.7751202583312988,-0.02811431884765625,0,0,-1,0,1,0,1,0,0],"C0":["cf",0,0,0,0,0,1,0,1,-0,-1,0,0],"Part1":["ref",24],"Part0":["ref",33]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974118039","n":"Meshes/sprefaite_Cube.016"},{"i":35,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974119845","CFrame":["cf",380.62603759765627,9.132490158081055,388.0319519042969,0.42602983117103579,-0.7310171127319336,0.5330227017402649,-0.8481176495552063,-0.1176014095544815,0.5165913701057434,-0.3149528503417969,-0.6721493005752564,-0.6700902581214905],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",1.5449857711791993,0.631517767906189,1.3380186557769776]},"c":"MeshPart","ch":[{"i":36,"p":{"C1":["cf",-0.0345916748046875,0.9148099422454834,-0.05773162841796875,0,0,-1,0,1,0,1,0,0],"C0":["cf",0,0,0,0,0,1,0,1,-0,-1,0,0],"Part1":["ref",24],"Part0":["ref",35]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974119614","n":"Meshes/sprefaite_Cube.017"},{"i":37,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974117781","CFrame":["cf",381.7751770019531,9.266230583190918,389.09332275390627,0.42602983117103579,-0.7310171127319336,0.5330227017402649,-0.8481176495552063,-0.1176014095544815,0.5165913701057434,-0.3149528503417969,-0.6721493005752564,-0.6700902581214905],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",1.2361522912979127,0.7209040522575378,1.317336082458496]},"c":"MeshPart","ch":[{"i":38,"p":{"C1":["cf",-0.076446533203125,-0.6543792486190796,-0.02811431884765625,0,0,-1,0,1,0,1,0,0],"C0":["cf",0,0,0,0,0,1,0,1,-0,-1,0,0],"Part1":["ref",24],"Part0":["ref",37]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974117626","n":"Meshes/sprefaite_Cube.015"},{"i":39,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974117439","CFrame":["cf",381.30743408203127,9.26771354675293,388.722412109375,0.42602983117103579,-0.7310171127319336,0.5330227017402649,-0.8481176495552063,-0.1176014095544815,0.5165913701057434,-0.3149528503417969,-0.6721493005752564,-0.6700902581214905],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",1.27943754196167,0.3834618628025055,1.1665505170822144]},"c":"MeshPart","ch":[{"i":40,"p":{"C1":["cf",0.00726318359375,-0.06328964233398438,-0.02811431884765625,0,0,-1,0,1,0,1,0,0],"C0":["cf",0,0,0,0,0,1,0,1,-0,-1,0,0],"Part1":["ref",24],"Part0":["ref",39]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974117257","n":"Meshes/sprefaite_Cube.014"},{"i":41,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974117000","CFrame":["cf",381.2413635253906,9.25939655303955,388.6634521484375,0.42602983117103579,-0.7310171127319336,0.5330227017402649,-0.8481176495552063,-0.1176014095544815,0.5165913701057434,-0.3149528503417969,-0.6721493005752564,-0.6700902581214905],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",1.2701756954193116,2.0272233486175539,1.1218035221099854]},"c":"MeshPart","ch":[{"i":42,"p":{"C1":["cf",0.0097808837890625,0.025592327117919923,-0.02811431884765625,0,0,-1,0,1,0,1,0,0],"C0":["cf",0,0,0,0,0,1,0,1,-0,-1,0,0],"Part1":["ref",24],"Part0":["ref",41]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974116830","n":"Meshes/sprefaite_Cube.013"},{"i":43,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974113876","CFrame":["cf",380.9035339355469,9.352021217346192,388.46539306640627,-0.42602983117103579,-0.7310171127319336,-0.5330227017402649,0.8481176495552063,-0.1176014095544815,-0.5165913701057434,0.3149528503417969,-0.6721493005752564,0.6700902581214905],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",0.6264445781707764,0.7896834015846252,1.1498435735702515]},"c":"MeshPart","ch":[{"i":44,"p":{"C1":["cf",0.169891357421875,0.39480453729629519,-0.02860260009765625,0,0,-1,0,1,0,1,0,0],"C0":["cf",0,0,0,0,0,-1,0,1,0,1,0,0],"Part1":["ref",24],"Part0":["ref",43]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974113710","n":"Meshes/sprefaite_Cube.009"},{"i":45,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":0.5,"FlipbookFramerate":["nr",1,1],"Drag":0,"FlipbookStartRandom":false,"TimeScale":1,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",1,2],"Speed":["nr",1,1],"Brightness":2,"FlipbookLayout":["en","ParticleFlipbookLayout","Grid8x8"],"Size":["ns",[[0,1.9036288261413575,0],[1,1.9036288261413575,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","OneShot"],"RotSpeed":["nr",0,0],"Texture":"rbxassetid://12683695494","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":8,"SpreadAngle":["v2",5,5],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.25,0.800000011920929,0],[0.6000000238418579,0.8999999761581421,0],[0.8999999761581421,0.949999988079071,0],[1,1,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",0,360],"LightEmission":1,"Acceleration":["v3",0,0.5,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.06666667014360428,0,1],[1,0.06666667014360428,0,1]]]},"c":"ParticleEmitter","ch":[],"n":"AuraCloud"},{"i":46,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":0.5,"FlipbookFramerate":["nr",60,60],"Drag":1,"FlipbookStartRandom":false,"TimeScale":0.25,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",0.75,1.5],"Speed":["nr",0,5],"Brightness":5,"FlipbookLayout":["en","ParticleFlipbookLayout","Grid8x8"],"Size":["ns",[[0,0.4000000059604645,0.10000000149011612],[1,0.20000000298023225,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","OneShot"],"RotSpeed":["nr",-30,30],"Texture":"rbxassetid://10536437810","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":15,"SpreadAngle":["v2",360,360],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.10000000149011612,0.30000001192092898,0],[1,0.5,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",0,360],"LightEmission":1,"Acceleration":["v3",0,5,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.14901961386203767,0,1],[1,0.14901961386203767,0,1]]]},"c":"ParticleEmitter","a":{"EmitCount":9},"ch":[],"n":"JoeStars"},{"i":47,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":-2,"FlipbookFramerate":["nr",1,1],"Drag":0,"FlipbookStartRandom":false,"TimeScale":1,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",1,1],"Speed":["nr",0,0],"Brightness":3,"FlipbookLayout":["en","ParticleFlipbookLayout","None"],"Size":["ns",[[0,0.4311484396457672,0],[0.4000000059604645,1.207215666770935,0],[0.699999988079071,1.5090197324752808,0],[0.875,1.207215666770935,0],[1,0.646722674369812,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","Loop"],"RotSpeed":["nr",-45,45],"Texture":"rbxassetid://7130084926","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":25,"SpreadAngle":["v2",0,0],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.20000000298023225,0.800000011920929,0],[0.5,0.8500000238418579,0],[1,1,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",-90,90],"LightEmission":1,"Acceleration":["v3",0,1,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.06666667014360428,0,1],[1,0.06666667014360428,0,1]]]},"c":"ParticleEmitter","ch":[],"n":"Aura"}],"n":"Left Arm"},{"i":48,"p":{"Reflectance":0,"CanCollide":false,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"CFrame":["cf",380.9571228027344,8.235390663146973,389.3579406738281,-0.8890095353126526,0.27674251794815066,-0.36479586362838747,0.10833550244569779,0.9011958837509155,0.41965389251708987,0.4448885917663574,0.3335559368133545,-0.8311527967453003],"Transparency":1,"CastShadow":true,"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"Shape":["en","PartType","Block"],"Size":["v3",1.0006332397460938,2.0012664794921877,1.0006332397460938]},"c":"Part","a":{"Invisible":true},"ch":[{"i":49,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974114673","CFrame":["cf",380.9707946777344,8.260581970214844,389.407958984375,0.8890095353126526,0.27674251794815066,0.36479586362838747,-0.10833550244569779,0.9011958837509155,-0.41965389251708987,-0.4448885917663574,0.3335559368133545,0.8311527967453003],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",1.062682032585144,2.041604995727539,1.1566929817199708]},"c":"MeshPart","ch":[{"i":50,"p":{"C1":["cf",0.012822064571082592,0.04316859319806099,-0.03598517179489136,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",48],"Part0":["ref",49]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974114470","n":"Meshes/sprefaite_BSurfaceMesh.003"},{"i":51,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974114990","CFrame":["cf",380.992431640625,8.278158187866211,389.4205322265625,0.8890095353126526,0.27674251794815066,0.36479586362838747,-0.10833550244569779,0.9011958837509155,-0.41965389251708987,-0.4448885917663574,0.3335559368133545,0.8311527967453003],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",1.1708482503890992,0.38310402631759646,1.2818973064422608]},"c":"MeshPart","ch":[{"i":52,"p":{"C1":["cf",0.0010980413062497974,0.06919461488723755,-0.0469655767083168,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",48],"Part0":["ref",51]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974114893","n":"Meshes/sprefaite_Cube.010"},{"i":53,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974115255","CFrame":["cf",380.812255859375,7.6233110427856449,389.23126220703127,0.8890095353126526,0.27674251794815066,0.36479586362838747,-0.10833550244569779,0.9011958837509155,-0.41965389251708987,-0.4448885917663574,0.3335559368133545,0.8311527967453003],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",1.3628590106964112,0.9074638485908508,1.533121943473816]},"c":"MeshPart","ch":[{"i":54,"p":{"C1":["cf",0.006122622173279524,-0.6339554190635681,-0.09871252626180649,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",48],"Part0":["ref",53]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974115144","n":"Meshes/sprefaite_Cube.011"},{"i":55,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974115958","CFrame":["cf",381.2189025878906,8.015697479248047,389.9370422363281,0.8890095353126526,0.27674251794815066,0.36479586362838747,-0.10833550244569779,0.9011958837509155,-0.41965389251708987,-0.4448885917663574,0.3335559368133545,0.8311527967453003],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",0.4285241663455963,0.4177802503108978,0.06115831062197685]},"c":"MeshPart","ch":[{"i":56,"p":{"C1":["cf",0.0010980413062497974,0.06762270629405976,-0.6690128445625305,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",48],"Part0":["ref",55]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974115821","n":"Meshes/sprefaite_Circle.010"},{"i":57,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974115581","CFrame":["cf",381.24432373046877,7.986474514007568,389.9949035644531,0.8890095353126526,0.27674251794815066,0.36479586362838747,-0.10833550244569779,0.9011958837509155,-0.41965389251708987,-0.4448885917663574,0.3335559368133545,0.8311527967453003],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",0.33515995740890505,0.3267568051815033,0.13440042734146119]},"c":"MeshPart","ch":[{"i":58,"p":{"C1":["cf",0.0010980413062497974,0.06762270629405976,-0.7386481165885925,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",48],"Part0":["ref",57]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974115407","n":"Meshes/sprefaite_Circle.009"},{"i":59,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974116625","CFrame":["cf",381.0130310058594,7.450435161590576,389.6830139160156,0.8890095353126526,0.27674251794815066,0.36479586362838747,-0.10833550244569779,0.9011958837509155,-0.41965389251708987,-0.4448885917663574,0.3335559368133545,0.8311527967453003],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",0.09113144874572754,0.5048202276229858,0.16099177300930024]},"c":"MeshPart","ch":[{"i":60,"p":{"C1":["cf",0.009875422343611718,-0.5834894180297852,-0.6200040578842163,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",48],"Part0":["ref",59]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974116526","n":"Meshes/sprefaite_Cube.012"},{"i":61,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974116339","CFrame":["cf",381.2568054199219,8.426526069641114,389.65863037109377,0.8890095353126526,0.27674251794815066,0.36479586362838747,-0.10833550244569779,0.9011958837509155,-0.41965389251708987,-0.4448885917663574,0.3335559368133545,0.8311527967453003],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",0.8049375414848328,1.3090784549713135,0.6128686666488648]},"c":"MeshPart","ch":[{"i":62,"p":{"C1":["cf",-0.11194460093975067,0.35548117756843569,-0.2790275514125824,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",48],"Part0":["ref",61]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974116195","n":"Meshes/sprefaite_Plane.002"},{"i":63,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":0.5,"FlipbookFramerate":["nr",1,1],"Drag":0,"FlipbookStartRandom":false,"TimeScale":1,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",1,2],"Speed":["nr",1,1],"Brightness":2,"FlipbookLayout":["en","ParticleFlipbookLayout","Grid8x8"],"Size":["ns",[[0,1.9036288261413575,0],[1,1.9036288261413575,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","OneShot"],"RotSpeed":["nr",0,0],"Texture":"rbxassetid://12683695494","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":8,"SpreadAngle":["v2",5,5],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.25,0.800000011920929,0],[0.6000000238418579,0.8999999761581421,0],[0.8999999761581421,0.949999988079071,0],[1,1,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",0,360],"LightEmission":1,"Acceleration":["v3",0,0.5,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.06666667014360428,0,1],[1,0.06666667014360428,0,1]]]},"c":"ParticleEmitter","ch":[],"n":"AuraCloud"},{"i":64,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":0.5,"FlipbookFramerate":["nr",60,60],"Drag":1,"FlipbookStartRandom":false,"TimeScale":0.25,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",0.75,1.5],"Speed":["nr",0,5],"Brightness":5,"FlipbookLayout":["en","ParticleFlipbookLayout","Grid8x8"],"Size":["ns",[[0,0.4000000059604645,0.10000000149011612],[1,0.20000000298023225,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","OneShot"],"RotSpeed":["nr",-30,30],"Texture":"rbxassetid://10536437810","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":15,"SpreadAngle":["v2",360,360],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.10000000149011612,0.30000001192092898,0],[1,0.5,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",0,360],"LightEmission":1,"Acceleration":["v3",0,5,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.14901961386203767,0,1],[1,0.14901961386203767,0,1]]]},"c":"ParticleEmitter","a":{"EmitCount":9},"ch":[],"n":"JoeStars"},{"i":65,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":-2,"FlipbookFramerate":["nr",1,1],"Drag":0,"FlipbookStartRandom":false,"TimeScale":1,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",1,1],"Speed":["nr",0,0],"Brightness":3,"FlipbookLayout":["en","ParticleFlipbookLayout","None"],"Size":["ns",[[0,0.4311484396457672,0],[0.4000000059604645,1.207215666770935,0],[0.699999988079071,1.5090197324752808,0],[0.875,1.207215666770935,0],[1,0.646722674369812,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","Loop"],"RotSpeed":["nr",-45,45],"Texture":"rbxassetid://7130084926","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":25,"SpreadAngle":["v2",0,0],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.20000000298023225,0.800000011920929,0],[0.5,0.8500000238418579,0],[1,1,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",-90,90],"LightEmission":1,"Acceleration":["v3",0,1,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.06666667014360428,0,1],[1,0.06666667014360428,0,1]]]},"c":"ParticleEmitter","ch":[],"n":"Aura"}],"n":"Left Leg"},{"i":66,"p":{"Reflectance":0,"CanCollide":false,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"CFrame":["cf",379.25701904296877,9.410844802856446,388.9378356933594,0.3755975365638733,0.6574162244796753,0.6532461643218994,-0.8873201012611389,0.45857757329940798,0.048678237944841388,-0.2675621807575226,-0.5979219079017639,0.7555792927742004],"Transparency":1,"CastShadow":true,"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"Shape":["en","PartType","Block"],"Size":["v3",1.0006332397460938,2.0012664794921877,1.0006332397460938]},"c":"Part","a":{"Invisible":true},"ch":[{"i":67,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974108291","CFrame":["cf",379.42626953125,8.83487606048584,388.7913818359375,-0.3755975365638733,0.6574162244796753,-0.6532461643218994,0.8873201012611389,0.45857757329940798,-0.048678237944841388,0.2675621807575226,-0.5979219079017639,-0.7555792927742004],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",0.060933761298656467,0.4162467122077942,0.42695116996765139]},"c":"MeshPart","ch":[{"i":68,"p":{"C1":["cf",0.6138327717781067,-0.06527421623468399,-0.02813209407031536,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",66],"Part0":["ref",67]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974108189","n":"Meshes/sprefaite_Circle.003"},{"i":69,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974108807","CFrame":["cf",379.45233154296877,8.773321151733399,388.7727966308594,-0.3755975365638733,0.6574162244796753,-0.6532461643218994,0.8873201012611389,0.45857757329940798,-0.048678237944841388,0.2675621807575226,-0.5979219079017639,-0.7555792927742004],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",0.1339069902896881,0.3255574107170105,0.3339296579360962]},"c":"MeshPart","ch":[{"i":70,"p":{"C1":["cf",0.6832039952278137,-0.06527421623468399,-0.02813209407031536,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",66],"Part0":["ref",69]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974108579","n":"Meshes/sprefaite_Circle.004"},{"i":71,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"","CFrame":["cf",379.95660400390627,9.797588348388672,388.2645263671875,-0.3755975365638733,0.6574162244796753,-0.6532461643218994,0.8873201012611389,0.45857757329940798,-0.048678237944841388,0.2675621807575226,-0.5979219079017639,-0.7555792927742004],"Transparency":0,"Color":["c3",0.9725490212440491,0.9725490212440491,0.9725490212440491],"Anchored":false,"Massless":true,"Material":["en","Material","SmoothPlastic"],"CastShadow":true,"Size":["v3",1.0775458812713624,0.3747928738594055,1.0630930662155152]},"c":"MeshPart","ch":[{"i":72,"p":{"C1":["cf",0.09974800795316696,1.0398523807525635,-0.03289953991770744,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",66],"Part0":["ref",71]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974107643","n":"Meshes/sprefaite_Cube.004"},{"i":73,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974106166","CFrame":["cf",379.8480224609375,9.798263549804688,388.3547668457031,-0.3755975365638733,0.6574162244796753,-0.6532461643218994,0.8873201012611389,0.45857757329940798,-0.048678237944841388,0.2675621807575226,-0.5979219079017639,-0.7555792927742004],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",1.5449861288070679,0.631517767906189,1.3380184173583985]},"c":"MeshPart","ch":[{"i":74,"p":{"C1":["cf",0.03421302139759064,0.9148097038269043,-0.03562379628419876,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",66],"Part0":["ref",73]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974105898","n":"Meshes/sprefaite_Cube.001"},{"i":75,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974112471","CFrame":["cf",378.8859558105469,8.393129348754883,389.2882080078125,-0.3755975365638733,0.6574162244796753,-0.6532461643218994,0.8873201012611389,0.45857757329940798,-0.048678237944841388,0.2675621807575226,-0.5979219079017639,-0.7555792927742004],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",0.031835343688726428,0.18405809998512269,0.20117947459220887]},"c":"MeshPart","ch":[{"i":76,"p":{"C1":["cf",0.6699232459068298,-0.920139491558075,-0.027186941355466844,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",66],"Part0":["ref",75]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974112326","n":"Meshes/sprefaite_Sphere.003"},{"i":77,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974106814","CFrame":["cf",378.8370056152344,9.041942596435547,389.2875061035156,-0.3755975365638733,0.6574162244796753,-0.6532461643218994,0.8873201012611389,0.45857757329940798,-0.048678237944841388,0.2675621807575226,-0.5979219079017639,-0.7555792927742004],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",1.236152172088623,0.7209040522575378,1.317336082458496]},"c":"MeshPart","ch":[{"i":78,"p":{"C1":["cf",0.07601502537727356,-0.6543785929679871,-0.02813209407031536,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",66],"Part0":["ref",77]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974106698","n":"Meshes/sprefaite_Cube"},{"i":79,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974107180","CFrame":["cf",378.75543212890627,8.991722106933594,389.36126708984377,-0.3755975365638733,0.6574162244796753,-0.6532461643218994,0.8873201012611389,0.45857757329940798,-0.048678237944841388,0.2675621807575226,-0.5979219079017639,-0.7555792927742004],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",1.2003823518753052,0.11263974010944367,1.2782950401306153]},"c":"MeshPart","ch":[{"i":80,"p":{"C1":["cf",0.07021208852529526,-0.7751197218894959,-0.02813209407031536,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",66],"Part0":["ref",79]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974107047","n":"Meshes/sprefaite_Cube.002"},{"i":81,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974104072","CFrame":["cf",379.25164794921877,9.430257797241211,388.90399169921877,-0.3755975365638733,0.6574162244796753,-0.6532461643218994,0.8873201012611389,0.45857757329940798,-0.048678237944841388,0.2675621807575226,-0.5979219079017639,-0.7555792927742004],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",1.2701756954193116,2.0272233486175539,1.1218035221099854]},"c":"MeshPart","ch":[{"i":82,"p":{"C1":["cf",-0.010195104405283928,0.025593090802431108,-0.02813209407031536,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",66],"Part0":["ref",81]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974103933","n":"Meshes/sprefaite_Cube.006"},{"i":83,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974107496","CFrame":["cf",379.19415283203127,9.387253761291504,388.95648193359377,-0.3755975365638733,0.6574162244796753,-0.6532461643218994,0.8873201012611389,0.45857757329940798,-0.048678237944841388,0.2675621807575226,-0.5979219079017639,-0.7555792927742004],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",1.27943754196167,0.3834618628025055,1.1665501594543458]},"c":"MeshPart","ch":[{"i":84,"p":{"C1":["cf",-0.007665439508855343,-0.0632893368601799,-0.02813209407031536,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",66],"Part0":["ref",83]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974107351","n":"Meshes/sprefaite_Cube.003"},{"i":85,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974113876","CFrame":["cf",379.4339599609375,9.742024421691895,388.7262878417969,-0.3755975365638733,0.6574162244796753,-0.6532461643218994,0.8873201012611389,0.45857757329940798,-0.048678237944841388,0.2675621807575226,-0.5979219079017639,-0.7555792927742004],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",0.6264445781707764,0.7896834015846252,1.1498435735702515]},"c":"MeshPart","ch":[{"i":86,"p":{"C1":["cf",-0.17080794274806977,0.39467209577560427,-0.02813209407031536,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",66],"Part0":["ref",85]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974113710","n":"Meshes/sprefaite_Cube.009"},{"i":87,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"","CFrame":["cf",378.53228759765627,8.533432960510254,389.16351318359377,-0.6532461643218994,-0.6574162244796753,-0.3755975365638733,-0.048678237944841388,-0.45857757329940798,0.8873201012611389,-0.7555792927742004,0.5979219079017639,0.2675621807575226],"Transparency":1,"Color":["c3",0.6941176652908325,0.6549019813537598,1],"Anchored":false,"Massless":true,"Material":["en","Material","SmoothPlastic"],"CastShadow":true,"Size":["v3",0.44859907031059267,0.24113258719444276,0.21108780801296235]},"c":"MeshPart","a":{"Invisible":true},"ch":[{"i":88,"p":{"C1":["cf",0.44595763087272646,-1.0137462615966797,-0.3456049859523773,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,0,0,1,0,-1,0,1,0,-0],"Part1":["ref",66],"Part0":["ref",87]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://10041737648","n":"Finger"},{"i":89,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":0.5,"FlipbookFramerate":["nr",1,1],"Drag":0,"FlipbookStartRandom":false,"TimeScale":1,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",1,2],"Speed":["nr",1,1],"Brightness":2,"FlipbookLayout":["en","ParticleFlipbookLayout","Grid8x8"],"Size":["ns",[[0,1.9036288261413575,0],[1,1.9036288261413575,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","OneShot"],"RotSpeed":["nr",0,0],"Texture":"rbxassetid://12683695494","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":8,"SpreadAngle":["v2",5,5],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.25,0.800000011920929,0],[0.6000000238418579,0.8999999761581421,0],[0.8999999761581421,0.949999988079071,0],[1,1,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",0,360],"LightEmission":1,"Acceleration":["v3",0,0.5,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.06666667014360428,0,1],[1,0.06666667014360428,0,1]]]},"c":"ParticleEmitter","ch":[],"n":"AuraCloud"},{"i":90,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":0.5,"FlipbookFramerate":["nr",60,60],"Drag":1,"FlipbookStartRandom":false,"TimeScale":0.25,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",0.75,1.5],"Speed":["nr",0,5],"Brightness":5,"FlipbookLayout":["en","ParticleFlipbookLayout","Grid8x8"],"Size":["ns",[[0,0.4000000059604645,0.10000000149011612],[1,0.20000000298023225,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","OneShot"],"RotSpeed":["nr",-30,30],"Texture":"rbxassetid://10536437810","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":15,"SpreadAngle":["v2",360,360],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.10000000149011612,0.30000001192092898,0],[1,0.5,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",0,360],"LightEmission":1,"Acceleration":["v3",0,5,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.14901961386203767,0,1],[1,0.14901961386203767,0,1]]]},"c":"ParticleEmitter","a":{"EmitCount":9},"ch":[],"n":"JoeStars"},{"i":91,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":-2,"FlipbookFramerate":["nr",1,1],"Drag":0,"FlipbookStartRandom":false,"TimeScale":1,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",1,1],"Speed":["nr",0,0],"Brightness":3,"FlipbookLayout":["en","ParticleFlipbookLayout","None"],"Size":["ns",[[0,0.4311484396457672,0],[0.4000000059604645,1.207215666770935,0],[0.699999988079071,1.5090197324752808,0],[0.875,1.207215666770935,0],[1,0.646722674369812,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","Loop"],"RotSpeed":["nr",-45,45],"Texture":"rbxassetid://7130084926","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":25,"SpreadAngle":["v2",0,0],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.20000000298023225,0.800000011920929,0],[0.5,0.8500000238418579,0],[1,1,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",-90,90],"LightEmission":1,"Acceleration":["v3",0,1,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.06666667014360428,0,1],[1,0.06666667014360428,0,1]]]},"c":"ParticleEmitter","ch":[],"n":"Aura"}],"n":"Right Arm"},{"i":92,"p":{"Reflectance":0,"CanCollide":false,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"CFrame":["cf",379.4828796386719,7.721047401428223,389.2724304199219,-0.7839788794517517,0.18667657673358918,0.5920551419258118,0.17922349274158479,0.9811669588088989,-0.07204314321279526,-0.5943538546562195,0.04962988197803497,-0.8026710152626038],"Transparency":1,"CastShadow":true,"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"Shape":["en","PartType","Block"],"Size":["v3",1.0006332397460938,2.0012664794921877,1.0006332397460938]},"c":"Part","a":{"Invisible":true},"ch":[{"i":93,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974110257","CFrame":["cf",379.01495361328127,7.1913652420043949,389.74725341796877,0.7839788794517517,0.18667657673358918,-0.5920551419258118,-0.17922349274158479,0.9811669588088989,0.07204314321279526,0.5943538546562195,0.04962988197803497,0.8026710152626038],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",0.09113148599863053,0.5048202276229858,0.16099177300930024]},"c":"MeshPart","ch":[{"i":94,"p":{"C1":["cf",-0.010306296870112419,-0.5834897756576538,-0.6199901700019836,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",92],"Part0":["ref",93]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974110095","n":"Meshes/sprefaite_Cube.008"},{"i":95,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974108027","CFrame":["cf",379.31121826171877,7.104969024658203,389.3240966796875,0.7839788794517517,0.18667657673358918,-0.5920551419258118,-0.17922349274158479,0.9811669588088989,0.07204314321279526,0.5943538546562195,0.04962988197803497,0.8026710152626038],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",1.3628588914871216,0.9074638485908508,1.533121943473816]},"c":"MeshPart","ch":[{"i":96,"p":{"C1":["cf",-0.006546549033373594,-0.633955717086792,-0.09871252626180649,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",92],"Part0":["ref",95]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974107849","n":"Meshes/sprefaite_Cube.005"},{"i":97,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974109543","CFrame":["cf",379.1006164550781,7.8353190422058109,389.8136901855469,0.7839788794517517,0.18667657673358918,-0.5920551419258118,-0.17922349274158479,0.9811669588088989,0.07204314321279526,0.5943538546562195,0.04962988197803497,0.8026710152626038],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",0.4285241365432739,0.4177802503108978,0.06115831062197685]},"c":"MeshPart","ch":[{"i":98,"p":{"C1":["cf",-0.001528918044641614,0.0676225945353508,-0.6689988970756531,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",92],"Part0":["ref",97]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974109422","n":"Meshes/sprefaite_Circle.005"},{"i":99,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974109820","CFrame":["cf",379.05938720703127,7.840335845947266,389.86956787109377,0.7839788794517517,0.18667657673358918,-0.5920551419258118,-0.17922349274158479,0.9811669588088989,0.07204314321279526,0.5943538546562195,0.04962988197803497,0.8026710152626038],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",0.33515992760658266,0.3267568051815033,0.13440042734146119]},"c":"MeshPart","ch":[{"i":100,"p":{"C1":["cf",-0.001528918044641614,0.0676225945353508,-0.7386342287063599,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",92],"Part0":["ref",99]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974109681","n":"Meshes/sprefaite_Circle.006"},{"i":101,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974109226","CFrame":["cf",379.4692077636719,7.792047500610352,389.314453125,0.7839788794517517,0.18667657673358918,-0.5920551419258118,-0.17922349274158479,0.9811669588088989,0.07204314321279526,0.5943538546562195,0.04962988197803497,0.8026710152626038],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",1.1708481311798096,0.38310402631759646,1.2818973064422608]},"c":"MeshPart","ch":[{"i":102,"p":{"C1":["cf",-0.001528918044641614,0.06919461488723755,-0.04695168510079384,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",92],"Part0":["ref",101]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974109058","n":"Meshes/sprefaite_Cube.007"},{"i":103,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974104581","CFrame":["cf",379.48004150390627,7.763620376586914,389.3113098144531,0.7839788794517517,0.18667657673358918,-0.5920551419258118,-0.17922349274158479,0.9811669588088989,0.07204314321279526,0.5943538546562195,0.04962988197803497,0.8026710152626038],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",1.062682032585144,2.04160475730896,1.1566931009292603]},"c":"MeshPart","ch":[{"i":104,"p":{"C1":["cf",-0.013252940028905869,0.0431697852909565,-0.035971272736787799,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",92],"Part0":["ref",103]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974104424","n":"Meshes/sprefaite_BSurfaceMesh.002"},{"i":105,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974114209","CFrame":["cf",379.296630859375,8.109920501708985,389.44775390625,0.7839788794517517,0.18667657673358918,-0.5920551419258118,-0.17922349274158479,0.9811669588088989,0.07204314321279526,0.5943538546562195,0.04962988197803497,0.8026710152626038],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",0.8049375414848328,1.3090784549713135,0.61286860704422]},"c":"MeshPart","ch":[{"i":106,"p":{"C1":["cf",0.11151371896266937,0.3554813265800476,-0.27901363372802737,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",92],"Part0":["ref",105]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974114115","n":"Meshes/sprefaite_Plane.001"},{"i":107,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":0.5,"FlipbookFramerate":["nr",1,1],"Drag":0,"FlipbookStartRandom":false,"TimeScale":1,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",1,2],"Speed":["nr",1,1],"Brightness":2,"FlipbookLayout":["en","ParticleFlipbookLayout","Grid8x8"],"Size":["ns",[[0,1.9036288261413575,0],[1,1.9036288261413575,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","OneShot"],"RotSpeed":["nr",0,0],"Texture":"rbxassetid://12683695494","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":8,"SpreadAngle":["v2",5,5],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.25,0.800000011920929,0],[0.6000000238418579,0.8999999761581421,0],[0.8999999761581421,0.949999988079071,0],[1,1,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",0,360],"LightEmission":1,"Acceleration":["v3",0,0.5,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.06666667014360428,0,1],[1,0.06666667014360428,0,1]]]},"c":"ParticleEmitter","ch":[],"n":"AuraCloud"},{"i":108,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":0.5,"FlipbookFramerate":["nr",60,60],"Drag":1,"FlipbookStartRandom":false,"TimeScale":0.25,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",0.75,1.5],"Speed":["nr",0,5],"Brightness":5,"FlipbookLayout":["en","ParticleFlipbookLayout","Grid8x8"],"Size":["ns",[[0,0.4000000059604645,0.10000000149011612],[1,0.20000000298023225,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","OneShot"],"RotSpeed":["nr",-30,30],"Texture":"rbxassetid://10536437810","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":15,"SpreadAngle":["v2",360,360],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.10000000149011612,0.30000001192092898,0],[1,0.5,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",0,360],"LightEmission":1,"Acceleration":["v3",0,5,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.14901961386203767,0,1],[1,0.14901961386203767,0,1]]]},"c":"ParticleEmitter","a":{"EmitCount":9},"ch":[],"n":"JoeStars"},{"i":109,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":-2,"FlipbookFramerate":["nr",1,1],"Drag":0,"FlipbookStartRandom":false,"TimeScale":1,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",1,1],"Speed":["nr",0,0],"Brightness":3,"FlipbookLayout":["en","ParticleFlipbookLayout","None"],"Size":["ns",[[0,0.4311484396457672,0],[0.4000000059604645,1.207215666770935,0],[0.699999988079071,1.5090197324752808,0],[0.875,1.207215666770935,0],[1,0.646722674369812,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","Loop"],"RotSpeed":["nr",-45,45],"Texture":"rbxassetid://7130084926","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":25,"SpreadAngle":["v2",0,0],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.20000000298023225,0.800000011920929,0],[0.5,0.8500000238418579,0],[1,1,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",-90,90],"LightEmission":1,"Acceleration":["v3",0,1,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.06666667014360428,0,1],[1,0.06666667014360428,0,1]]]},"c":"ParticleEmitter","ch":[],"n":"Aura"}],"n":"Right Leg"},{"i":110,"p":{"Reflectance":0,"CanCollide":false,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"CFrame":["cf",380.3428649902344,9.38242244720459,389.161865234375,-0.9553866386413574,0.18752752244472505,-0.22818873822689057,0.17596572637557984,0.9818907976150513,0.07018880546092987,0.2372187227010727,0.02690405398607254,-0.9710838198661804],"Transparency":1,"CastShadow":true,"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"Shape":["en","PartType","Block"],"Size":["v3",2.0012664794921877,2.0012664794921877,1.0006332397460938]},"c":"Part","a":{"Invisible":true},"ch":[{"i":111,"p":{"C1":["cf",-0.5003166794776917,1.0006333589553834,0,0,0,-1,0,1,0,1,0,0],"C0":["cf",-1.0006333589553834,-1.0006333589553834,0,0,0,-1,0,1,0,1,0,0],"Part1":["ref",48],"Part0":["ref",110]},"c":"Motor6D","ch":[],"n":"Left Hip"},{"i":112,"p":{"C1":["cf",0.5003166794776917,1.0006333589553834,0,0,0,1,0,1,-0,-1,0,0],"C0":["cf",1.0006333589553834,-1.0006333589553834,0,0,0,1,0,1,-0,-1,0,0],"Part1":["ref",92],"Part0":["ref",110]},"c":"Motor6D","ch":[],"n":"Right Hip"},{"i":113,"p":{"C1":["cf",0.5003166794776917,0.5003166794776917,0,0,0,-1,0,1,0,1,0,0],"C0":["cf",-1.0006333589553834,0.5003166794776917,0,0,0,-1,0,1,0,1,0,0],"Part1":["ref",24],"Part0":["ref",110]},"c":"Motor6D","ch":[],"n":"Left Shoulder"},{"i":114,"p":{"C1":["cf",-0.5003166794776917,0.5003166794776917,0,0,0,1,0,1,-0,-1,0,0],"C0":["cf",1.0006333589553834,0.5003166794776917,0,0,0,1,0,1,-0,-1,0,0],"Part1":["ref",66],"Part0":["ref",110]},"c":"Motor6D","ch":[],"n":"Right Shoulder"},{"i":115,"p":{"C1":["cf",0,-0.5003166794776917,0,-1,0,0,0,0,1,0,1,-0],"C0":["cf",0,1.0006333589553834,0,-1,0,0,0,0,1,0,1,-0],"Part1":["ref",4],"Part0":["ref",110]},"c":"Motor6D","ch":[],"n":"Neck"},{"i":116,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974112985","CFrame":["cf",380.16876220703127,8.434101104736329,389.1632080078125,0.9553866386413574,0.18752752244472505,0.22818873822689057,-0.17596572637557984,0.9818907976150513,-0.07018880546092987,-0.2372187227010727,0.02690405398607254,0.9710838198661804],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",0.8317626714706421,0.19469521939754487,1.4506754875183106]},"c":"MeshPart","ch":[{"i":117,"p":{"C1":["cf",-0.0002154384710593149,-0.9637622833251953,-0.02813209407031536,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",110],"Part0":["ref",116]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974112756","n":"Meshes/sprefaite_Circle.008"},{"i":118,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974106550","CFrame":["cf",380.1908874511719,8.550040245056153,389.1663818359375,0.9553866386413574,0.18752752244472505,0.22818873822689057,-0.17596572637557984,0.9818907976150513,-0.07018880546092987,-0.2372187227010727,0.02690405398607254,0.9710838198661804],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",2.1166772842407228,0.4099678695201874,1.3762191534042359]},"c":"MeshPart","ch":[{"i":119,"p":{"C1":["cf",-0.0002154384710593149,-0.8456846475601196,-0.02813209407031536,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",110],"Part0":["ref",118]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974106456","n":"Meshes/sprefaite_BezierCurve"},{"i":120,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974113425","CFrame":["cf",380.09490966796877,8.03727912902832,389.1518859863281,0.9553866386413574,0.18752752244472505,0.22818873822689057,-0.17596572637557984,0.9818907976150513,-0.07018880546092987,-0.2372187227010727,0.02690405398607254,0.9710838198661804],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",0.9220114946365356,1.0041764974594117,1.7990350723266602]},"c":"MeshPart","ch":[{"i":121,"p":{"C1":["cf",-0.002168283797800541,-1.3675520420074463,-0.02813209407031536,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",110],"Part0":["ref",120]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974113206","n":"Meshes/sprefaite_Plane.022"},{"i":122,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974105365","CFrame":["cf",380.3602294921875,9.344965934753418,389.25872802734377,0.9553866386413574,0.18752752244472505,0.22818873822689057,-0.17596572637557984,0.9818907976150513,-0.07018880546092987,-0.2372187227010727,0.02690405398607254,0.9710838198661804],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",1.9165568351745606,2.0698204040527345,1.364278793334961]},"c":"MeshPart","ch":[{"i":123,"p":{"C1":["cf",-0.0002154384710593149,-0.03091433458030224,-0.10064451396465302,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",110],"Part0":["ref",122]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974105211","n":"Meshes/sprefaite_Plane"},{"i":124,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974103508","CFrame":["cf",380.3541564941406,9.37905502319336,389.20892333984377,0.9553866386413574,0.18752752244472505,0.22818873822689057,-0.17596572637557984,0.9818907976150513,-0.07018880546092987,-0.2372187227010727,0.02690405398607254,0.9710838198661804],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",2.043412685394287,2.0656418800354006,1.4497272968292237]},"c":"MeshPart","ch":[{"i":125,"p":{"C1":["cf",-0.0002154384710593149,0.00007774896948831156,-0.048522304743528369,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",110],"Part0":["ref",124]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974103200","n":"Meshes/sprefaite_BSurfaceMesh.001"},{"i":126,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://9974105642","CFrame":["cf",380.5652160644531,10.343401908874512,389.2604064941406,0.9553866386413574,0.18752752244472505,0.22818873822689057,-0.17596572637557984,0.9818907976150513,-0.07018880546092987,-0.2372187227010727,0.02690405398607254,0.9710838198661804],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",1.616275429725647,0.7103404402732849,1.4752646684646607]},"c":"MeshPart","ch":[{"i":127,"p":{"C1":["cf",-0.019938480108976365,0.9879225492477417,-0.07898947596549988,-1,0,0,0,1,0,0,0,-1],"C0":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",110],"Part0":["ref",126]},"c":"ManualWeld","ch":[],"n":"Weld"}],"mesh":"rbxassetid://9974105495","n":"Meshes/sprefaite_Circle"},{"i":128,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":0.5,"FlipbookFramerate":["nr",1,1],"Drag":0,"FlipbookStartRandom":false,"TimeScale":1,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",1,2],"Speed":["nr",1,1],"Brightness":2,"FlipbookLayout":["en","ParticleFlipbookLayout","Grid8x8"],"Size":["ns",[[0,1.9036288261413575,0],[1,1.9036288261413575,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","OneShot"],"RotSpeed":["nr",0,0],"Texture":"rbxassetid://12683695494","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":8,"SpreadAngle":["v2",5,5],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.25,0.800000011920929,0],[0.6000000238418579,0.8999999761581421,0],[0.8999999761581421,0.949999988079071,0],[1,1,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",0,360],"LightEmission":1,"Acceleration":["v3",0,0.5,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.06666667014360428,0,1],[1,0.06666667014360428,0,1]]]},"c":"ParticleEmitter","ch":[],"n":"AuraCloud"},{"i":129,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":0.5,"FlipbookFramerate":["nr",60,60],"Drag":1,"FlipbookStartRandom":false,"TimeScale":0.25,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",0.75,1.5],"Speed":["nr",0,5],"Brightness":5,"FlipbookLayout":["en","ParticleFlipbookLayout","Grid8x8"],"Size":["ns",[[0,0.4000000059604645,0.10000000149011612],[1,0.20000000298023225,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","OneShot"],"RotSpeed":["nr",-30,30],"Texture":"rbxassetid://10536437810","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":15,"SpreadAngle":["v2",360,360],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.10000000149011612,0.30000001192092898,0],[1,0.5,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",0,360],"LightEmission":1,"Acceleration":["v3",0,5,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.14901961386203767,0,1],[1,0.14901961386203767,0,1]]]},"c":"ParticleEmitter","a":{"EmitCount":9},"ch":[],"n":"JoeStars"},{"i":130,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":-2,"FlipbookFramerate":["nr",1,1],"Drag":0,"FlipbookStartRandom":false,"TimeScale":1,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",1,1],"Speed":["nr",0,0],"Brightness":3,"FlipbookLayout":["en","ParticleFlipbookLayout","None"],"Size":["ns",[[0,0.4311484396457672,0],[0.4000000059604645,1.207215666770935,0],[0.699999988079071,1.5090197324752808,0],[0.875,1.207215666770935,0],[1,0.646722674369812,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","Loop"],"RotSpeed":["nr",-45,45],"Texture":"rbxassetid://7130084926","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":25,"SpreadAngle":["v2",0,0],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.20000000298023225,0.800000011920929,0],[0.5,0.8500000238418579,0],[1,1,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",-90,90],"LightEmission":1,"Acceleration":["v3",0,1,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.06666667014360428,0,1],[1,0.06666667014360428,0,1]]]},"c":"ParticleEmitter","ch":[],"n":"Aura"}],"n":"Torso"}],"n":"Stand"},"auras":[{"part":"Head","tree":{"i":1,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":0.5,"FlipbookFramerate":["nr",1,1],"Drag":0,"FlipbookStartRandom":false,"TimeScale":1,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",1,2],"Speed":["nr",1,1],"Brightness":2,"FlipbookLayout":["en","ParticleFlipbookLayout","Grid8x8"],"Size":["ns",[[0,1.9036288261413575,0],[1,1.9036288261413575,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","OneShot"],"RotSpeed":["nr",0,0],"Texture":"rbxassetid://12683695494","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":8,"SpreadAngle":["v2",5,5],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.25,0.800000011920929,0],[0.6000000238418579,0.8999999761581421,0],[0.8999999761581421,0.949999988079071,0],[1,1,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",0,360],"LightEmission":1,"Acceleration":["v3",0,0.5,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.06666667014360428,0,1],[1,0.06666667014360428,0,1]]]},"c":"ParticleEmitter","ch":[],"n":"AuraCloud"}},{"part":"Head","tree":{"i":1,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":0.5,"FlipbookFramerate":["nr",60,60],"Drag":1,"FlipbookStartRandom":false,"TimeScale":0.25,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",0.75,1.5],"Speed":["nr",0,5],"Brightness":5,"FlipbookLayout":["en","ParticleFlipbookLayout","Grid8x8"],"Size":["ns",[[0,0.4000000059604645,0.10000000149011612],[1,0.20000000298023225,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","OneShot"],"RotSpeed":["nr",-30,30],"Texture":"rbxassetid://10536437810","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":15,"SpreadAngle":["v2",360,360],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.10000000149011612,0.30000001192092898,0],[1,0.5,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",0,360],"LightEmission":1,"Acceleration":["v3",0,5,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.14901961386203767,0,1],[1,0.14901961386203767,0,1]]]},"c":"ParticleEmitter","a":{"EmitCount":9},"ch":[],"n":"JoeStars"}},{"part":"Head","tree":{"i":1,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":-2,"FlipbookFramerate":["nr",1,1],"Drag":0,"FlipbookStartRandom":false,"TimeScale":1,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",1,1],"Speed":["nr",0,0],"Brightness":3,"FlipbookLayout":["en","ParticleFlipbookLayout","None"],"Size":["ns",[[0,0.4311484396457672,0],[0.4000000059604645,1.207215666770935,0],[0.699999988079071,1.5090197324752808,0],[0.875,1.207215666770935,0],[1,0.646722674369812,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","Loop"],"RotSpeed":["nr",-45,45],"Texture":"rbxassetid://7130084926","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":25,"SpreadAngle":["v2",0,0],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.20000000298023225,0.800000011920929,0],[0.5,0.8500000238418579,0],[1,1,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",-90,90],"LightEmission":1,"Acceleration":["v3",0,1,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.06666667014360428,0,1],[1,0.06666667014360428,0,1]]]},"c":"ParticleEmitter","ch":[],"n":"Aura"}},{"part":"Torso","tree":{"i":1,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":0.5,"FlipbookFramerate":["nr",1,1],"Drag":0,"FlipbookStartRandom":false,"TimeScale":1,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",1,2],"Speed":["nr",1,1],"Brightness":2,"FlipbookLayout":["en","ParticleFlipbookLayout","Grid8x8"],"Size":["ns",[[0,1.9036288261413575,0],[1,1.9036288261413575,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","OneShot"],"RotSpeed":["nr",0,0],"Texture":"rbxassetid://12683695494","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":8,"SpreadAngle":["v2",5,5],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.25,0.800000011920929,0],[0.6000000238418579,0.8999999761581421,0],[0.8999999761581421,0.949999988079071,0],[1,1,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",0,360],"LightEmission":1,"Acceleration":["v3",0,0.5,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.06666667014360428,0,1],[1,0.06666667014360428,0,1]]]},"c":"ParticleEmitter","ch":[],"n":"AuraCloud"}},{"part":"Torso","tree":{"i":1,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":0.5,"FlipbookFramerate":["nr",60,60],"Drag":1,"FlipbookStartRandom":false,"TimeScale":0.25,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",0.75,1.5],"Speed":["nr",0,5],"Brightness":5,"FlipbookLayout":["en","ParticleFlipbookLayout","Grid8x8"],"Size":["ns",[[0,0.4000000059604645,0.10000000149011612],[1,0.20000000298023225,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","OneShot"],"RotSpeed":["nr",-30,30],"Texture":"rbxassetid://10536437810","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":15,"SpreadAngle":["v2",360,360],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.10000000149011612,0.30000001192092898,0],[1,0.5,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",0,360],"LightEmission":1,"Acceleration":["v3",0,5,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.14901961386203767,0,1],[1,0.14901961386203767,0,1]]]},"c":"ParticleEmitter","a":{"EmitCount":9},"ch":[],"n":"JoeStars"}},{"part":"Torso","tree":{"i":1,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":-2,"FlipbookFramerate":["nr",1,1],"Drag":0,"FlipbookStartRandom":false,"TimeScale":1,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",1,1],"Speed":["nr",0,0],"Brightness":3,"FlipbookLayout":["en","ParticleFlipbookLayout","None"],"Size":["ns",[[0,0.4311484396457672,0],[0.4000000059604645,1.207215666770935,0],[0.699999988079071,1.5090197324752808,0],[0.875,1.207215666770935,0],[1,0.646722674369812,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","Loop"],"RotSpeed":["nr",-45,45],"Texture":"rbxassetid://7130084926","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":25,"SpreadAngle":["v2",0,0],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.20000000298023225,0.800000011920929,0],[0.5,0.8500000238418579,0],[1,1,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",-90,90],"LightEmission":1,"Acceleration":["v3",0,1,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.06666667014360428,0,1],[1,0.06666667014360428,0,1]]]},"c":"ParticleEmitter","ch":[],"n":"Aura"}},{"part":"Left Arm","tree":{"i":1,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":0.5,"FlipbookFramerate":["nr",1,1],"Drag":0,"FlipbookStartRandom":false,"TimeScale":1,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",1,2],"Speed":["nr",1,1],"Brightness":2,"FlipbookLayout":["en","ParticleFlipbookLayout","Grid8x8"],"Size":["ns",[[0,1.9036288261413575,0],[1,1.9036288261413575,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","OneShot"],"RotSpeed":["nr",0,0],"Texture":"rbxassetid://12683695494","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":8,"SpreadAngle":["v2",5,5],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.25,0.800000011920929,0],[0.6000000238418579,0.8999999761581421,0],[0.8999999761581421,0.949999988079071,0],[1,1,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",0,360],"LightEmission":1,"Acceleration":["v3",0,0.5,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.06666667014360428,0,1],[1,0.06666667014360428,0,1]]]},"c":"ParticleEmitter","ch":[],"n":"AuraCloud"}},{"part":"Left Arm","tree":{"i":1,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":0.5,"FlipbookFramerate":["nr",60,60],"Drag":1,"FlipbookStartRandom":false,"TimeScale":0.25,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",0.75,1.5],"Speed":["nr",0,5],"Brightness":5,"FlipbookLayout":["en","ParticleFlipbookLayout","Grid8x8"],"Size":["ns",[[0,0.4000000059604645,0.10000000149011612],[1,0.20000000298023225,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","OneShot"],"RotSpeed":["nr",-30,30],"Texture":"rbxassetid://10536437810","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":15,"SpreadAngle":["v2",360,360],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.10000000149011612,0.30000001192092898,0],[1,0.5,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",0,360],"LightEmission":1,"Acceleration":["v3",0,5,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.14901961386203767,0,1],[1,0.14901961386203767,0,1]]]},"c":"ParticleEmitter","a":{"EmitCount":9},"ch":[],"n":"JoeStars"}},{"part":"Left Arm","tree":{"i":1,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":-2,"FlipbookFramerate":["nr",1,1],"Drag":0,"FlipbookStartRandom":false,"TimeScale":1,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",1,1],"Speed":["nr",0,0],"Brightness":3,"FlipbookLayout":["en","ParticleFlipbookLayout","None"],"Size":["ns",[[0,0.4311484396457672,0],[0.4000000059604645,1.207215666770935,0],[0.699999988079071,1.5090197324752808,0],[0.875,1.207215666770935,0],[1,0.646722674369812,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","Loop"],"RotSpeed":["nr",-45,45],"Texture":"rbxassetid://7130084926","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":25,"SpreadAngle":["v2",0,0],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.20000000298023225,0.800000011920929,0],[0.5,0.8500000238418579,0],[1,1,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",-90,90],"LightEmission":1,"Acceleration":["v3",0,1,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.06666667014360428,0,1],[1,0.06666667014360428,0,1]]]},"c":"ParticleEmitter","ch":[],"n":"Aura"}},{"part":"Right Arm","tree":{"i":1,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":0.5,"FlipbookFramerate":["nr",1,1],"Drag":0,"FlipbookStartRandom":false,"TimeScale":1,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",1,2],"Speed":["nr",1,1],"Brightness":2,"FlipbookLayout":["en","ParticleFlipbookLayout","Grid8x8"],"Size":["ns",[[0,1.9036288261413575,0],[1,1.9036288261413575,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","OneShot"],"RotSpeed":["nr",0,0],"Texture":"rbxassetid://12683695494","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":8,"SpreadAngle":["v2",5,5],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.25,0.800000011920929,0],[0.6000000238418579,0.8999999761581421,0],[0.8999999761581421,0.949999988079071,0],[1,1,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",0,360],"LightEmission":1,"Acceleration":["v3",0,0.5,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.06666667014360428,0,1],[1,0.06666667014360428,0,1]]]},"c":"ParticleEmitter","ch":[],"n":"AuraCloud"}},{"part":"Right Arm","tree":{"i":1,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":0.5,"FlipbookFramerate":["nr",60,60],"Drag":1,"FlipbookStartRandom":false,"TimeScale":0.25,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",0.75,1.5],"Speed":["nr",0,5],"Brightness":5,"FlipbookLayout":["en","ParticleFlipbookLayout","Grid8x8"],"Size":["ns",[[0,0.4000000059604645,0.10000000149011612],[1,0.20000000298023225,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","OneShot"],"RotSpeed":["nr",-30,30],"Texture":"rbxassetid://10536437810","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":15,"SpreadAngle":["v2",360,360],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.10000000149011612,0.30000001192092898,0],[1,0.5,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",0,360],"LightEmission":1,"Acceleration":["v3",0,5,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.14901961386203767,0,1],[1,0.14901961386203767,0,1]]]},"c":"ParticleEmitter","a":{"EmitCount":9},"ch":[],"n":"JoeStars"}},{"part":"Right Arm","tree":{"i":1,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":-2,"FlipbookFramerate":["nr",1,1],"Drag":0,"FlipbookStartRandom":false,"TimeScale":1,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",1,1],"Speed":["nr",0,0],"Brightness":3,"FlipbookLayout":["en","ParticleFlipbookLayout","None"],"Size":["ns",[[0,0.4311484396457672,0],[0.4000000059604645,1.207215666770935,0],[0.699999988079071,1.5090197324752808,0],[0.875,1.207215666770935,0],[1,0.646722674369812,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","Loop"],"RotSpeed":["nr",-45,45],"Texture":"rbxassetid://7130084926","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":25,"SpreadAngle":["v2",0,0],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.20000000298023225,0.800000011920929,0],[0.5,0.8500000238418579,0],[1,1,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",-90,90],"LightEmission":1,"Acceleration":["v3",0,1,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.06666667014360428,0,1],[1,0.06666667014360428,0,1]]]},"c":"ParticleEmitter","ch":[],"n":"Aura"}},{"part":"Left Leg","tree":{"i":1,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":0.5,"FlipbookFramerate":["nr",1,1],"Drag":0,"FlipbookStartRandom":false,"TimeScale":1,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",1,2],"Speed":["nr",1,1],"Brightness":2,"FlipbookLayout":["en","ParticleFlipbookLayout","Grid8x8"],"Size":["ns",[[0,1.9036288261413575,0],[1,1.9036288261413575,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","OneShot"],"RotSpeed":["nr",0,0],"Texture":"rbxassetid://12683695494","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":8,"SpreadAngle":["v2",5,5],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.25,0.800000011920929,0],[0.6000000238418579,0.8999999761581421,0],[0.8999999761581421,0.949999988079071,0],[1,1,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",0,360],"LightEmission":1,"Acceleration":["v3",0,0.5,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.06666667014360428,0,1],[1,0.06666667014360428,0,1]]]},"c":"ParticleEmitter","ch":[],"n":"AuraCloud"}},{"part":"Left Leg","tree":{"i":1,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":0.5,"FlipbookFramerate":["nr",60,60],"Drag":1,"FlipbookStartRandom":false,"TimeScale":0.25,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",0.75,1.5],"Speed":["nr",0,5],"Brightness":5,"FlipbookLayout":["en","ParticleFlipbookLayout","Grid8x8"],"Size":["ns",[[0,0.4000000059604645,0.10000000149011612],[1,0.20000000298023225,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","OneShot"],"RotSpeed":["nr",-30,30],"Texture":"rbxassetid://10536437810","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":15,"SpreadAngle":["v2",360,360],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.10000000149011612,0.30000001192092898,0],[1,0.5,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",0,360],"LightEmission":1,"Acceleration":["v3",0,5,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.14901961386203767,0,1],[1,0.14901961386203767,0,1]]]},"c":"ParticleEmitter","a":{"EmitCount":9},"ch":[],"n":"JoeStars"}},{"part":"Left Leg","tree":{"i":1,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":-2,"FlipbookFramerate":["nr",1,1],"Drag":0,"FlipbookStartRandom":false,"TimeScale":1,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",1,1],"Speed":["nr",0,0],"Brightness":3,"FlipbookLayout":["en","ParticleFlipbookLayout","None"],"Size":["ns",[[0,0.4311484396457672,0],[0.4000000059604645,1.207215666770935,0],[0.699999988079071,1.5090197324752808,0],[0.875,1.207215666770935,0],[1,0.646722674369812,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","Loop"],"RotSpeed":["nr",-45,45],"Texture":"rbxassetid://7130084926","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":25,"SpreadAngle":["v2",0,0],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.20000000298023225,0.800000011920929,0],[0.5,0.8500000238418579,0],[1,1,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",-90,90],"LightEmission":1,"Acceleration":["v3",0,1,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.06666667014360428,0,1],[1,0.06666667014360428,0,1]]]},"c":"ParticleEmitter","ch":[],"n":"Aura"}},{"part":"Right Leg","tree":{"i":1,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":0.5,"FlipbookFramerate":["nr",1,1],"Drag":0,"FlipbookStartRandom":false,"TimeScale":1,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",1,2],"Speed":["nr",1,1],"Brightness":2,"FlipbookLayout":["en","ParticleFlipbookLayout","Grid8x8"],"Size":["ns",[[0,1.9036288261413575,0],[1,1.9036288261413575,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","OneShot"],"RotSpeed":["nr",0,0],"Texture":"rbxassetid://12683695494","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":8,"SpreadAngle":["v2",5,5],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.25,0.800000011920929,0],[0.6000000238418579,0.8999999761581421,0],[0.8999999761581421,0.949999988079071,0],[1,1,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",0,360],"LightEmission":1,"Acceleration":["v3",0,0.5,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.06666667014360428,0,1],[1,0.06666667014360428,0,1]]]},"c":"ParticleEmitter","ch":[],"n":"AuraCloud"}},{"part":"Right Leg","tree":{"i":1,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":0.5,"FlipbookFramerate":["nr",60,60],"Drag":1,"FlipbookStartRandom":false,"TimeScale":0.25,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",0.75,1.5],"Speed":["nr",0,5],"Brightness":5,"FlipbookLayout":["en","ParticleFlipbookLayout","Grid8x8"],"Size":["ns",[[0,0.4000000059604645,0.10000000149011612],[1,0.20000000298023225,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","OneShot"],"RotSpeed":["nr",-30,30],"Texture":"rbxassetid://10536437810","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":15,"SpreadAngle":["v2",360,360],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.10000000149011612,0.30000001192092898,0],[1,0.5,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",0,360],"LightEmission":1,"Acceleration":["v3",0,5,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.14901961386203767,0,1],[1,0.14901961386203767,0,1]]]},"c":"ParticleEmitter","a":{"EmitCount":9},"ch":[],"n":"JoeStars"}},{"part":"Right Leg","tree":{"i":1,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":-2,"FlipbookFramerate":["nr",1,1],"Drag":0,"FlipbookStartRandom":false,"TimeScale":1,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",1,1],"Speed":["nr",0,0],"Brightness":3,"FlipbookLayout":["en","ParticleFlipbookLayout","None"],"Size":["ns",[[0,0.4311484396457672,0],[0.4000000059604645,1.207215666770935,0],[0.699999988079071,1.5090197324752808,0],[0.875,1.207215666770935,0],[1,0.646722674369812,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","Loop"],"RotSpeed":["nr",-45,45],"Texture":"rbxassetid://7130084926","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":25,"SpreadAngle":["v2",0,0],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.20000000298023225,0.800000011920929,0],[0.5,0.8500000238418579,0],[1,1,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",-90,90],"LightEmission":1,"Acceleration":["v3",0,1,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.06666667014360428,0,1],[1,0.06666667014360428,0,1]]]},"c":"ParticleEmitter","ch":[],"n":"Aura"}}],"parts":[{"i":1,"p":{"LeftLegColor3":["c3",0.4313725531101227,0.6000000238418579,0.7921568751335144],"LeftArmColor3":["c3",0.8980392217636108,0.8941176533699036,0.8745098114013672],"RightLegColor3":["c3",0.4313725531101227,0.6000000238418579,0.7921568751335144],"RightArmColor3":["c3",0.8980392217636108,0.8941176533699036,0.8745098114013672],"HeadColor3":["c3",0.8980392217636108,0.8941176533699036,0.8745098114013672],"TorsoColor3":["c3",0.10588235408067703,0.16470588743686677,0.2078431397676468]},"c":"BodyColors","ch":[],"n":"Body Colors"},{"i":1,"p":{"OverlayTextureId":0,"MeshId":81487710,"BaseTextureId":0,"BodyPart":["en","BodyPart","RightLeg"]},"c":"CharacterMesh","ch":[],"n":"CharacterMesh"},{"i":1,"p":{"OverlayTextureId":0,"MeshId":81487640,"BaseTextureId":0,"BodyPart":["en","BodyPart","LeftLeg"]},"c":"CharacterMesh","ch":[],"n":"CharacterMesh"},{"i":1,"p":{"OverlayTextureId":0,"MeshId":82907945,"BaseTextureId":0,"BodyPart":["en","BodyPart","Torso"]},"c":"CharacterMesh","ch":[],"n":"CharacterMesh"},{"i":1,"p":{"OverlayTextureId":0,"MeshId":82907977,"BaseTextureId":0,"BodyPart":["en","BodyPart","LeftArm"]},"c":"CharacterMesh","ch":[],"n":"CharacterMesh"},{"i":1,"p":{"Color3":["c3",1,1,1],"ShirtTemplate":"http://www.roblox.com/asset/?id=144076357"},"c":"Shirt","ch":[],"n":"Shirt"},{"i":1,"p":{"OverlayTextureId":0,"MeshId":82908019,"BaseTextureId":0,"BodyPart":["en","BodyPart","RightArm"]},"c":"CharacterMesh","ch":[],"n":"CharacterMesh"},{"i":1,"p":{"Color3":["c3",1,1,1],"PantsTemplate":"http://www.roblox.com/asset/?id=144076759"},"c":"Pants","ch":[],"n":"Pants"},{"i":1,"p":{"AttachmentPoint":["cf",0,0.25,0.25,1,0,0,0,1,0,0,0,1]},"c":"Accessory","ch":[{"i":2,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://6858317867","CFrame":["cf",380.6665954589844,9.883498191833496,386.333251953125,0.40843987464904787,0.14786311984062196,-0.9007293581962586,0.12970541417598725,0.9673768877983093,0.21761950850486756,0.9035227298736572,-0.2057139277458191,0.37593668699264529],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","Plastic"],"CastShadow":true,"Size":["v3",1.7598299980163575,1.324947714805603,1.9481749534606934]},"c":"MeshPart","a":{"RBXRefinementScale":["v3",1,1,1]},"ch":[{"i":3,"p":{"CFrame":["cf",8.657480066176504e-9,0.34999990463256838,0.2497277557849884,1,0,0,0,1,0,0,0,1]},"c":"Attachment","ch":[{"i":4,"p":{"Value":["v3",8.657480066176504e-9,0.34999990463256838,0.2497277557849884]},"c":"Vector3Value","ch":[],"n":"OriginalPosition"}],"n":"HairAttachment"},{"i":5,"p":{"Value":["v3",1.7598299980163575,1.324947714805603,1.9481749534606934]},"c":"Vector3Value","ch":[],"n":"OriginalSize"},{"i":6,"p":{"C1":["cf",0,0.6000000238418579,0,1,0,0,0,1,0,0,0,1],"C0":["cf",8.657480066176504e-9,0.34999990463256838,0.2497277557849884,1,0,0,0,1,0,0,0,1],"Part1":["ext","Head"],"Part0":["ref",2]},"c":"Weld","ch":[],"n":"AccessoryWeld"}],"mesh":"http://www.roblox.com/asset/?id=83293901","n":"Handle"}],"n":"Pal Hair"},{"i":1,"p":{"Reflectance":0,"CanCollide":false,"TextureID":"rbxassetid://3847981575","CFrame":["cf",380.42828369140627,9.85030460357666,386.4457702636719,0.40843987464904787,0.14786311984062196,-0.9007293581962586,0.12970541417598725,0.9673768877983093,0.21761950850486756,0.9035227298736572,-0.2057139277458191,0.37593668699264529],"Transparency":0,"Color":["c3",0.6392157077789307,0.6352941393852234,0.6470588445663452],"Anchored":false,"Massless":true,"Material":["en","Material","SmoothPlastic"],"CastShadow":true,"Size":["v3",1.6408588886260987,1.9972660541534424,2.3055689334869386]},"c":"MeshPart","a":{"EmitDelay":0,"Transparency":0,"Roation":0,"CFrame":0,"TimeBeforeReset":0,"Duration":0,"Size":0},"ch":[{"i":2,"p":{"C1":["cf",0,0,0,1,0,0,0,1,0,0,0,1],"C0":["cf",0,0.15950918197631837,0,1,0,0,0,1,0,0,0,1],"Part1":["ref",1],"Part0":["ext","Head"]},"c":"Motor6D","ch":[],"n":"Weld"},{"i":3,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":0.5,"FlipbookFramerate":["nr",1,1],"Drag":0,"FlipbookStartRandom":false,"TimeScale":1,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",1,2],"Speed":["nr",1,1],"Brightness":2,"FlipbookLayout":["en","ParticleFlipbookLayout","Grid8x8"],"Size":["ns",[[0,1.9036288261413575,0],[1,1.9036288261413575,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","OneShot"],"RotSpeed":["nr",0,0],"Texture":"rbxassetid://12683695494","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":8,"SpreadAngle":["v2",5,5],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.25,0.800000011920929,0],[0.6000000238418579,0.8999999761581421,0],[0.8999999761581421,0.949999988079071,0],[1,1,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",0,360],"LightEmission":1,"Acceleration":["v3",0,0.5,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.06666667014360428,0,1],[1,0.06666667014360428,0,1]]]},"c":"ParticleEmitter","ch":[],"n":"AuraCloud"},{"i":4,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":0.5,"FlipbookFramerate":["nr",60,60],"Drag":1,"FlipbookStartRandom":false,"TimeScale":0.25,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",0.75,1.5],"Speed":["nr",0,5],"Brightness":5,"FlipbookLayout":["en","ParticleFlipbookLayout","Grid8x8"],"Size":["ns",[[0,0.4000000059604645,0.10000000149011612],[1,0.20000000298023225,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","OneShot"],"RotSpeed":["nr",-30,30],"Texture":"rbxassetid://10536437810","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":15,"SpreadAngle":["v2",360,360],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.10000000149011612,0.30000001192092898,0],[1,0.5,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",0,360],"LightEmission":1,"Acceleration":["v3",0,5,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.14901961386203767,0,1],[1,0.14901961386203767,0,1]]]},"c":"ParticleEmitter","a":{"EmitCount":9},"ch":[],"n":"JoeStars"},{"i":5,"p":{"ShapeStyle":["en","ParticleEmitterShapeStyle","Volume"],"ZOffset":-2,"FlipbookFramerate":["nr",1,1],"Drag":0,"FlipbookStartRandom":false,"TimeScale":1,"LightInfluence":0,"VelocityInheritance":0,"ShapeInOut":["en","ParticleEmitterShapeInOut","Outward"],"Lifetime":["nr",1,1],"Speed":["nr",0,0],"Brightness":3,"FlipbookLayout":["en","ParticleFlipbookLayout","None"],"Size":["ns",[[0,0.4311484396457672,0],[0.4000000059604645,1.207215666770935,0],[0.699999988079071,1.5090197324752808,0],[0.875,1.207215666770935,0],[1,0.646722674369812,0]]],"Enabled":true,"FlipbookMode":["en","ParticleFlipbookMode","Loop"],"RotSpeed":["nr",-45,45],"Texture":"rbxassetid://7130084926","Squash":["ns",[[0,0,0],[1,0,0]]],"LockedToPart":true,"Rate":25,"SpreadAngle":["v2",0,0],"EmissionDirection":["en","NormalId","Top"],"Transparency":["ns",[[0,1,0],[0.20000000298023225,0.800000011920929,0],[0.5,0.8500000238418579,0],[1,1,0]]],"Orientation":["en","ParticleOrientation","FacingCamera"],"Rotation":["nr",-90,90],"LightEmission":1,"Acceleration":["v3",0,1,0],"Shape":["en","ParticleEmitterShape","Box"],"Color":["cs",[[0,0.06666667014360428,0,1],[1,0.06666667014360428,0,1]]]},"c":"ParticleEmitter","ch":[],"n":"Aura"}],"mesh":"rbxassetid://3847981083","n":"Handle"}],"from":"rtuofx23"}]=]

	local function loadSavedLook()
		if look then
			return
		end
		local ok, result = pcall(function()
			-- A local file overrides the built-in look; everyone else gets the built-in one.
			local json = isfile and readfile and isfile(LOOK_FILE) and readfile(LOOK_FILE) or EMBEDDED_LOOK
			return buildLook(HttpService:JSONDecode(json))
		end)
		if ok then
			look = result
			env.JSHubStardustLook = look
		else
			warn("[JumpShowdownHub] Saved Stardust look failed to load: " .. tostring(result))
		end
	end

	----- Apply / remove -----
	local function rejoin(root, char)
		for _, d in ipairs(root:GetDescendants()) do
			for _, side in ipairs({ "Part0", "Part1" }) do
				local name = d:GetAttribute("Ext" .. side)
				if name then
					d[side] = char:FindFirstChild(name)
				end
			end
		end
	end

	local function setStandVisible(visible)
		if not stand then
			return
		end
		-- The stand is as see-through as you are (solid or half), but stays visible when your body is fully invisible.
		local char = me.Character
		local fade = 1
		for _, name in ipairs({ "Torso", "Head", "Left Leg" }) do
			local part = char and char:FindFirstChild(name)
			fade = part and math.min(fade, part.Transparency) or fade
		end
		if fade >= 0.99 then
			fade = state.invisEnabled and 0.5 or 0
		end
		local alpha = visible and fade or 1
		visible = alpha < 0.99
		for _, d in ipairs(stand:GetDescendants()) do
			if not d:GetAttribute("Invisible") then
				if d:IsA("BasePart") and d.Name ~= "HumanoidRootPart" then
					d.Transparency = visible and alpha or 1
				elseif d:IsA("ParticleEmitter") then
					-- As on the copy, turn emitters off without clearing so particles drift back into your character.
					d.Enabled = visible
				elseif d:HasTag("Aura") then
					pcall(function()
						d.Visible = visible
					end)
				end
			end
		end
		for _, emitter in ipairs(userAuras) do
			if emitter and emitter.Parent then
				emitter.Enabled = visible
			end
		end
	end

	-- A drawn weapon (and its trails, frost, light and draw sound) is forced off for as long as it is on your character:
	-- the game turns these back on in the middle of a swing. saved.old follows the game's latest value for restoring.
	attack.weaponSets = {}

	attack.releaseWeapon = function(obj)
		local set = attack.weaponSets[obj]
		if not set then
			return
		end
		attack.weaponSets[obj] = nil
		for _, c in ipairs(set.conns) do
			c:Disconnect()
		end
		for _, saved in ipairs(set.saved) do
			pcall(function()
				saved.inst[saved.prop] = saved.old
			end)
		end
	end

	local function hideWeaponObject(obj)
		if not obj or obj == stand or obj.Name == "JSHubStand" or attack.weaponSets[obj] then
			return
		end
		local isWeapon = obj:IsA("Tool") or (obj:IsA("Model") and obj.Name ~= "Stand")
		if not isWeapon or table.find(added, obj) then
			return
		end
		-- Kratos' axe on the back: it stays where it is (see hideWeapons).
		if obj:IsA("Model") and obj.Name == "Axe" and obj:FindFirstChild("Axe") then
			attack.backAxe = obj
			return
		end
		local set = { conns = {}, saved = {} }
		attack.weaponSets[obj] = set

		local function hold(d, prop, value)
			local saved = { inst = d, prop = prop, old = d[prop] }
			set.saved[#set.saved + 1] = saved
			local function force()
				if d[prop] ~= value then
					saved.old = d[prop]
					d[prop] = value
				end
			end
			force()
			set.conns[#set.conns + 1] = d:GetPropertyChangedSignal(prop):Connect(force)
		end
		local function hideDesc(d)
			if d:IsA("BasePart") then
				hold(d, "Transparency", 1)
				hold(d, "LocalTransparencyModifier", 1)
			elseif d:IsA("Decal") or d:IsA("Texture") then
				hold(d, "Transparency", 1)
			elseif d:IsA("ParticleEmitter") or d:IsA("Trail") or d:IsA("Beam") or d:IsA("Highlight") or d:IsA("Light") then
				hold(d, "Enabled", false)
			elseif d:IsA("Sound") then
				hold(d, "Volume", 0)
			end
		end
		for _, d in ipairs(obj:GetDescendants()) do
			hideDesc(d)
		end
		set.conns[#set.conns + 1] = obj.DescendantAdded:Connect(hideDesc)
	end

	local function hideWeapons(char)
		if attack.weaponConns then
			for _, c in ipairs(attack.weaponConns) do
				c:Disconnect()
			end
		end
		attack.weaponConns = {}
		attack.backAxe = nil
		for _, child in ipairs(char:GetChildren()) do
			hideWeaponObject(child)
		end
		attack.weaponConns[#attack.weaponConns + 1] = char.ChildAdded:Connect(function(child)
			if state.stardustSkin then
				hideWeaponObject(child)
			end
		end)
		attack.weaponConns[#attack.weaponConns + 1] = char.ChildRemoved:Connect(attack.releaseWeapon)
		-- Last step before drawing, so nothing else gets the final word on the back axe or the stand.
		attack.weaponConns[#attack.weaponConns + 1] = RunService.PreRender:Connect(function()
			local axe = attack.backAxe
			local mesh = axe and axe.Parent == char and axe:FindFirstChild("Axe")
			local torso = char:FindFirstChild("Torso")
			-- The game hides this mesh while the axe is drawn; it follows your torso instead.
			if mesh and torso and mesh.Transparency ~= torso.Transparency then
				mesh.Transparency = torso.Transparency
			end
			if stand then
				setStandVisible(standSummoned or os.clock() < standUntil)
			end
		end)
	end

	local function destroyShadowRig()
		if shadowConn then
			shadowConn:Disconnect()
			shadowConn = nil
		end
		table.clear(shadowPairs)
		shadowAnimator = nil
		if shadowModel then
			shadowModel:Destroy()
			shadowModel = nil
		end
		if shadowWM then
			shadowWM:Destroy()
			shadowWM = nil
		end
	end

	local function restoreSuppressedAnimations()
		if attack.stopBlockCopies then
			attack.stopBlockCopies()
		end
		for t in pairs(suppressedTracks) do
			pcall(function()
				if t.IsPlaying and t.WeightTarget < 0.01 then
					t:AdjustWeight(1, 0.05)
				end
			end)
		end
		table.clear(suppressedTracks)
	end

	local function buildShadowRig(char)
		destroyShadowRig()
		local wm = Instance.new("WorldModel")
		wm.Name = "JSHubStardustShadowWM"
		wm.Parent = workspace.CurrentCamera or workspace

		local model = Instance.new("Model")
		model.Name = "ShadowRig"
		local parts = {}
		for _, name in ipairs({ "HumanoidRootPart", "Torso", "Head", "Left Arm", "Right Arm", "Left Leg", "Right Leg" }) do
			local p = Instance.new("Part")
			p.Name = name
			p.Size = Vector3.new(1, 1, 1)
			p.Transparency = 1
			p.CanCollide = false
			p.CanTouch = false
			p.CanQuery = false
			p.Massless = true
			p.Anchored = (name == "HumanoidRootPart")
			p.Parent = model
			parts[name] = p
		end
		model.PrimaryPart = parts.HumanoidRootPart

		for _, parentName in ipairs({ "HumanoidRootPart", "Torso" }) do
			local realParent = char:FindFirstChild(parentName)
			if realParent then
				for _, child in ipairs(realParent:GetChildren()) do
					if child:IsA("Motor6D") and child.Part0 and child.Part1
						and parts[child.Part0.Name] and parts[child.Part1.Name]
					then
						local m = Instance.new("Motor6D")
						m.Name = child.Name
						m.C0 = child.C0
						m.C1 = child.C1
						m.Part0 = parts[child.Part0.Name]
						m.Part1 = parts[child.Part1.Name]
						m.Parent = parts[parentName]
						shadowPairs[#shadowPairs + 1] = { real = child, shadow = m }
					end
				end
			end
		end

		local ac = Instance.new("AnimationController")
		ac.Name = "ShadowController"
		ac.Parent = model
		local anim = Instance.new("Animator")
		anim.Parent = ac
		model.Parent = wm

		shadowWM = wm
		shadowModel = model
		shadowAnimator = anim
		return anim
	end

	local function removeSkin()
		destroyShadowRig()
		restoreSuppressedAnimations()
		for _, t in pairs(tracks) do
			pcall(function()
				t:Stop(0.1)
				t:Destroy()
			end)
		end
		table.clear(tracks)
		table.clear(attack.mirrors) -- their tracks go with the stand
		table.clear(attack.dashCopies) -- and these with the shadow rig
		table.clear(userAuras)
		if attack.weaponConns then
			for _, c in ipairs(attack.weaponConns) do
				c:Disconnect()
			end
			table.clear(attack.weaponConns)
		end
		for _, obj in ipairs(added) do
			obj:Destroy()
		end
		table.clear(added)
		for obj in pairs(attack.weaponSets) do
			attack.releaseWeapon(obj)
		end
		stand = nil
	end

	local function load(animator, key, anim, priority, looped)
		if animator and anim then
			local t = animator:LoadAnimation(anim)
			t.Priority = priority
			t.Looped = looped
			tracks[key] = t
		end
	end

	-- Adds the Stand, the hat and your aura; your own clothes, body colors and accessories stay as they are.
	local function applyLook(char)
		stand = look.stand:Clone()
		stand.Name = "JSHubStand" -- the game looks up "Stand" for real stand users
		for _, d in ipairs(stand:GetDescendants()) do
			if d:IsA("BasePart") then
				d.CanCollide, d.CanTouch, d.CanQuery, d.Massless, d.Anchored = false, false, false, true, false
			end
		end
		rejoin(stand, char)
		-- The game's CharacterTransparency skips "Transparent" parts. Without this its reset to 0 also reveals the
		-- stand's hidden rig blocks (the white boxes).
		for _, d in ipairs(stand:GetDescendants()) do
			d:SetAttribute("Transparent", true)
		end
		stand.Parent = char
		added[#added + 1] = stand

		-- The hat is the loose "Handle" MeshPart of the saved look (not an Accessory); it carries its own aura.
		for _, part in ipairs(look.parts) do
			if part.Name == "Handle" and part:IsA("MeshPart") then
				local hat = part:Clone()
				hat.CanCollide, hat.CanTouch, hat.CanQuery, hat.Massless, hat.Anchored = false, false, false, true, false
				rejoin(hat, char)
				hat.Parent = char
				added[#added + 1] = hat
			end
		end
		-- Your aura mirrors the stand's active state, just like on the copy.
		for _, aura in ipairs(look.auras) do
			local body = char:FindFirstChild(aura.part)
			if body then
				local emitter = aura.emitter:Clone()
				emitter.Enabled = standSummoned
				emitter.Parent = body
				added[#added + 1] = emitter
				userAuras[#userAuras + 1] = emitter
			end
		end
	end

	local function apply()
		if attack.fwdDashConn then
			attack.fwdDashConn:Disconnect()
			attack.fwdDashConn = nil
		end
		if attack.defDashConn then
			attack.defDashConn:Disconnect()
			attack.defDashConn = nil
		end
		attack.dashSeq += 1
		attack.dashFinished = true
		attack.emoting = false
		removeSkin()
		if not state.stardustSkin or SCRIPT_DESTROYED then
			return
		end
		local char = me.Character
		local hum = char and char:WaitForChild("Humanoid", 5)
		local animator = hum and hum:WaitForChild("Animator", 5)
		if not animator or not state.stardustSkin or SCRIPT_DESTROYED or me.Character ~= char then
			return
		end

		local userAnimator = state.stardustLocalOnly and buildShadowRig(char) or animator

		local move = find(RS, "Animations", "Movement", "Stardust Crusader")
		load(userAnimator, "idle", find(move, "Idle"), Enum.AnimationPriority.Movement, true)
		load(userAnimator, "run", find(move, "Run"), Enum.AnimationPriority.Movement, true)
		local walk = find(RS, "Animations", "Movement")
		local walkAnim = find(walk, "Walk")
		-- On the copy, WalkBack reuses Walk played in reverse (-speed).
		load(userAnimator, "walk", walkAnim, Enum.AnimationPriority.Movement, true)
		load(userAnimator, "back", walkAnim, Enum.AnimationPriority.Movement, true)
		load(userAnimator, "left", find(walk, "WalkLeft"), Enum.AnimationPriority.Movement, true)
		load(userAnimator, "right", find(walk, "WalkRight"), Enum.AnimationPriority.Movement, true)
		local run = find(move, "Run")
		attack.runMultiplier = run and run:GetAttribute("SpeedMultiplier") or 1
		local jump = Instance.new("Animation")
		jump.AnimationId = attack.JUMP_ANIM_ID
		load(userAnimator, "jump", jump, Enum.AnimationPriority.Movement, false)
		attack.jumpPlayed = false
		local holster = find(RS, "Animations", "Attacks", "Kratos", "Weapons", "AxeHolster")
		attack.holsterId = holster and holster.AnimationId
		local sp = find(RS, "Animations", "Attacks", "Stardust Crusader", "Star Platinum")
		load(userAnimator, "dashUser", find(sp, "Dash", "User"), Enum.AnimationPriority.Action4, false)
		-- Load Default M1 and Dash animations on the user so weapon characters' broken M1s / Stand-off dashes match the copy.
		local defM1 = find(RS, "Animations", "Attacks", "Global", "M1", "Default")
		attack.defM1Ids = {}
		if defM1 then
			for _, step in ipairs({ "1", "2", "3", "4", "Up", "Down" }) do
				local a = find(defM1, step)
				if a and a:IsA("Animation") then
					attack.defM1Ids[a.AnimationId] = true
					local prio = (step == "Up" or step == "Down") and Enum.AnimationPriority.Action2 or Enum.AnimationPriority.Action
					load(userAnimator, "def_m1_" .. step, a, prio, false)
				end
			end
		end
		local defDash = find(RS, "Animations", "Attacks", "Global", "Dash", "Default")
		attack.defDashIds = {}
		if defDash then
			local dLoop = find(defDash, "Loop")
			local dHit = find(defDash, "Hit")
			if dLoop and dLoop:IsA("Animation") then
				attack.defDashIds[dLoop.AnimationId] = true
				load(userAnimator, "def_loop", dLoop, Enum.AnimationPriority.Action2, false)
			end
			if dHit and dHit:IsA("Animation") then
				attack.defDashIds[dHit.AnimationId] = true
				load(userAnimator, "def_dash", dHit, Enum.AnimationPriority.Action2, false)
			end
		end
		if state.stardustLocalOnly then
			shadowConn = track(RunService.PreSimulation:Connect(function()
				if not state.stardustSkin or not state.stardustLocalOnly or SCRIPT_DESTROYED then
					return
				end
				if shadowWM and workspace.CurrentCamera and shadowWM.Parent ~= workspace.CurrentCamera then
					shadowWM.Parent = workspace.CurrentCamera
				end
				local curChar = me.Character
				local curHum = curChar and curChar:FindFirstChildOfClass("Humanoid")
				if not shouldShadowDrive(curChar, curHum) then
					return
				end
				attack.applyShadowPose(curHum)
			end))
		end
		hideWeapons(char)

		loadSavedLook()
		if not look then
			setStatus("Idle/run active. JSHub_StardustLook.json is missing, so no stand.")
			return
		end
		applyLook(char)

		local standAnimator = stand:FindFirstChildWhichIsA("Animator", true)
		local replication = me:FindFirstChild("Replication")
		local character = replication and replication:GetAttribute("CurrentCharacter")
		for _, folder in ipairs({
			find(sp, "M1"),
			find(RS, "Animations", "Attacks", "Global", "M1", "Default"),
			character and find(RS, "Animations", "Attacks", "Global", "M1", character),
		}) do
			for _, d in ipairs(folder:GetDescendants()) do
				if d:IsA("Animation") then
					attack.hitTime(d)
				end
			end
		end
		if standAnimator then
			load(standAnimator, "standIdle", find(sp, "Idle"), Enum.AnimationPriority.Idle, true)
			for _, step in ipairs({ "1", "2", "3", "4", "Up", "Down" }) do
				local prio = (step == "Up" or step == "Down") and Enum.AnimationPriority.Action2 or Enum.AnimationPriority.Action
				load(standAnimator, "m1_" .. step, find(sp, "M1", step), prio, false)
			end
			load(standAnimator, "standFly", find(sp, "Fly"), Enum.AnimationPriority.Movement, true)
			load(standAnimator, "dashFinish", find(sp, "Dash", "Hit"), Enum.AnimationPriority.Action2, false)
			load(standAnimator, "dashStand", find(sp, "Dash", "Stand"), Enum.AnimationPriority.Action, false)
			if tracks.standIdle then
				tracks.standIdle:Play()
			end
		end
		-- Starts inside the torso, so the first summon slides out like any other.
		local mover = find(stand, "HumanoidRootPart", "Mover")
		if mover then
			mover.C0 = CFrame.new(STAND_HIDDEN) * mover.C0.Rotation
		end
		attack.offset, attack.mover = STAND_HIDDEN, mover
		setStandVisible(false)
		setStatus("Mod active" .. (standAnimator and "" or "; stand has no Animator"))
	end

	----- Following the real character's attacks -----
	local function showStand(seconds)
		standUntil = math.max(standUntil, os.clock() + seconds)
		setStandVisible(true)
	end

	-- EmitEffects plays the callout's SFX and one Random voice line itself; do not play them again.
	local function summonEffects()
		local callout = find(RS, "Modules", "Player", "Replication", "VFX", "Stardust Crusader", "Stand", "Callout")
		local root = me.Character and me.Character:FindFirstChild("HumanoidRootPart")
		if not (callout and root) then
			return
		end
		local standRoot = stand and stand:FindFirstChild("HumanoidRootPart")
		if standRoot then
			local ok, err = pcall(function()
				require(RS.Modules.Player.Replication.EffectUtility).EmitEffects(callout, standRoot)
			end)
			if not ok then
				warn("[JumpShowdownHub] Summon effect failed: " .. tostring(err))
			end
		end
	end

	local function flashStandSlot()
		local slot = attack.slot
		local button = slot and slot:FindFirstChild("Button")
		if not button then
			return
		end
		attack.flashSeq = (attack.flashSeq or 0) + 1
		local mySeq = attack.flashSeq
		local av = button:FindFirstChild("Available")
		local ov = button:FindFirstChild("Overlay")
		local TS = game:GetService("TweenService")
		if av then
			av.Visible = true
			av.BackgroundTransparency = 0.25
			TS:Create(av, TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				BackgroundTransparency = 1,
			}):Play()
		end
		if ov then
			ov.Visible = true
			ov.ImageTransparency = 0
			TS:Create(ov, TweenInfo.new(0.28, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				ImageTransparency = 1,
			}):Play()
		end
		task.delay(0.3, function()
			if attack.flashSeq == mySeq and attack.slot == slot then
				if av then
					av.Visible = false
					av.BackgroundTransparency = 0.5
				end
				if ov then
					ov.Visible = false
					ov.ImageTransparency = 0
				end
			end
		end)
	end

	local function toggleStand()
		if not stand then
			setStatus("No stand loaded.")
			return
		end
		flashStandSlot()
		standSummoned = not standSummoned
		standUntil = 0
		if standSummoned then
			summonEffects()
		else
			-- Brief aura burst on the user's limbs as the stand retracts back into the torso.
			for _, emitter in ipairs(userAuras) do
				if emitter and emitter.Parent then
					local count = emitter:GetAttribute("EmitCount") or 4
					pcall(function()
						emitter:Emit(math.max(2, math.min(count, 9)))
					end)
				end
			end
		end
	end

	-- Copy parity:
	--   Stand OFF: Global.M1 uses Stardust Crusader (Hit sound 5886412948 + shockwave/impacto + hit-4 blood).
	--   Stand ON:  Suppress Stand-off Swing/Hit SFX on regular M1s (Heavy Barrage.BarrageHit handles them).
	--              SpecialSwing / Uppercut / Down Slam still route through Stardust Crusader.
	local function restoreHitEffects()
		for name, original in pairs(attack.originals) do
			attack.module[name] = original
		end
		table.clear(attack.originals)
		if attack.blockModule and attack.blockOriginal then
			attack.blockModule.Parry = attack.blockOriginal
		end
		attack.blockModule, attack.blockOriginal = nil, nil
		attack.fxGeneration = (attack.fxGeneration or 0) + 1
		for _, entry in ipairs(attack.fxOriginals or {}) do
			entry.module[entry.name] = entry.original
		end
		attack.fxOriginals = {}
	end

	-- Characters such as Accelerator (Unhinged Esper), Edward and Edgerunner have their own dash / ultimate M1 effect
	-- modules. While the skin is on, yours are swapped for the default dash effects or dropped. Other players are untouched.
	-- The first argument is taken to be the attacker.
	attack.hookCharacterEffects = function()
		local generation = attack.fxGeneration
		local vfx = find(RS, "Modules", "Player", "Replication", "VFX")
		local globalDash = find(vfx, "Global", "Dashing", "Forward Dash")
		if not globalDash then
			return
		end

		local function isMine(value)
			local char = me.Character
			return state.stardustSkin and char and typeof(value) == "Instance"
				and (value == char or value:IsDescendantOf(char))
		end

		local function wrap(module, name, replacement)
			local original = type(module[name]) == "function" and module[name]
			if original then
				attack.fxOriginals[#attack.fxOriginals + 1] = { module = module, name = name, original = original }
				module[name] = function(...)
					return replacement(original, ...)
				end
			end
		end

		task.spawn(function()
			local ok, default = pcall(require, globalDash)
			if not ok or generation ~= attack.fxGeneration then
				return
			end
			-- One default start per dash, even if the server sends both the default and the character's effect.
			local last, originals = {}, {}
			local function playOnce(name, ...)
				if originals[name] and os.clock() - (last[name] or 0) > 0.3 then
					last[name] = os.clock()
					originals[name](...)
				end
			end
			for _, name in ipairs({ "Start", "DefaultStart" }) do
				originals[name] = default[name]
				wrap(default, name, function(original, part, ...)
					if isMine(part) then
						return playOnce(name, part, ...)
					end
					return original(part, ...)
				end)
			end
			originals.Hit = default.Hit

			local streamer = find(RS, "VFXStreamer", "ClientStreamer")
			local wrapped = {}
			-- Loads an effect module the way the game does and wraps every function in it. rule returns true when the
			-- call was handled here and the character's own effect must not play.
			local function cover(folder, source, rule)
				if wrapped[source] or not source:IsA("ModuleScript") then
					return
				end
				wrapped[source] = true
				task.spawn(function()
					local loaded, module = pcall(function()
						if streamer then
							require(streamer):load(folder.Name .. "/" .. source.Name)
						end
						return require(source)
					end)
					if not loaded or type(module) ~= "table" or table.isfrozen(module) or generation ~= attack.fxGeneration then
						return
					end
					local names = {}
					for name, value in pairs(module) do
						if type(name) == "string" and type(value) == "function" then
							names[#names + 1] = name
						end
					end
					for _, name in ipairs(names) do
						wrap(module, name, function(original, part, ...)
							if isMine(part) and rule(name, part, ...) then
								return
							end
							return original(part, ...)
						end)
					end
				end)
			end

			-- Dash and ultimate M1 modules of every character: none of your calls get through.
			local function dashRule(name, part, ...)
				if name == "Start" or name == "DefaultStart" then
					playOnce(name, part, ...)
				elseif name == "Hit" and not standSummoned then
					playOnce("Hit", part, ...) -- with the stand out, onTrack plays the Stardust hit
				end
				return true
			end
			for _, folder in ipairs(vfx:GetChildren()) do
				if folder.Name ~= "Global" and folder.Name ~= "Stardust Crusader" then
					for _, moduleName in ipairs({ "Forward Dash", "UltimateM1S" }) do
						local source = folder:FindFirstChild(moduleName)
						if source then
							cover(folder, source, dashRule)
						end
					end
				end
			end

			-- Any other module of the character you are on (Accelerator's Vector Punch charge, for one) is dropped only
			-- while you are dashing, so the moves keep their effects.
			local function whileDashing()
				local rep = me:FindFirstChild("Replication")
				return rep and rep:GetAttribute("ForwardDash") and true or false
			end
			local function coverCurrent()
				local rep = me:FindFirstChild("Replication")
				local name = rep and rep:GetAttribute("CurrentCharacter")
				local folder = name and name ~= "Stardust Crusader" and vfx:FindFirstChild(name)
				for _, source in ipairs(folder and folder:GetChildren() or {}) do
					cover(folder, source, whileDashing)
				end
			end
			local rep = me:FindFirstChild("Replication")
			if rep and generation == attack.fxGeneration then
				conns[#conns + 1] = rep:GetAttributeChangedSignal("CurrentCharacter"):Connect(coverCurrent)
				coverCurrent()
			end
		end)
	end

	local triggerParryCounterIfArmed

	local function hookHitEffects()
		local ok, module = pcall(function()
			return require(RS.Modules.Player.Replication.VFX.Global.M1)
		end)
		if not ok then
			warn("[JumpShowdownHub] M1 effects module failed to load: " .. tostring(module))
			return
		end
		attack.module = module
		-- function name -> which argument is the attacker, which is the character name. Uppercut and Down Slam get the
		-- victim's part first and your character model third.
		local signatures = {
			Swing = { 1, 3 },
			SpecialSwing = { 1, 3 },
			Hit = { 1, 4 },
			Uppercut = { 3, 2 },
			["Down Slam"] = { 3, 2 },
		}
		for name, signature in pairs(signatures) do
			local original = module[name]
			if type(original) == "function" then
				attack.originals[name] = original
				module[name] = function(...)
					local args = table.pack(...)
					local char = me.Character
					local root = char and char:FindFirstChild("HumanoidRootPart")
					local attacker, index = args[signature[1]], signature[2]
					if root and (attacker == root or attacker == char) and state.stardustSkin and not state.auraM1 then
						if standSummoned then
							if name == "Swing" then
								return
							elseif name == "Hit" then
								local victimRoot = args[2]
								local victimModel = victimRoot and victimRoot.Parent
								if victimModel and triggerParryCounterIfArmed(victimModel) then
									return
								end
								local torso = (victimModel and victimModel:FindFirstChild("Torso")) or victimRoot
								if torso then
									pcall(function()
										require(RS.Modules.Player.Replication.VFX["Stardust Crusader"]["Heavy Barrage"]).BarrageHit(torso)
									end)
								end
								return
							end
						end
						args[index] = "Stardust Crusader"
						args.n = math.max(args.n, index)
					end
					return original(table.unpack(args, 1, args.n))
				end
			end
		end
		-- Track natural Black Flash triggers so our parry-counter Black Flash never double-fires.
		if type(module["Black Flash"]) == "function" then
			local origBF = module["Black Flash"]
			attack.originals["Black Flash"] = origBF
			module["Black Flash"] = function(...)
				local args = table.pack(...)
				if state.stardustSkin and os.clock() < attack.parryUntil then
					attack.parryUntil = 0
				end
				return origBF(table.unpack(args, 1, args.n))
			end
		end
		-- Hook Block.Parry so perfect blocks use Stardust (no voice line) and arm the shared Black Flash counter hit.
		local okB, blockMod = pcall(function()
			return require(RS.Modules.Player.Replication.VFX.Global.Block)
		end)
		if okB and type(blockMod.Parry) == "function" then
			attack.blockModule = blockMod
			attack.blockOriginal = blockMod.Parry
			blockMod.Parry = function(...)
				local args = table.pack(...)
				local root = me.Character and me.Character:FindFirstChild("HumanoidRootPart")
				if root and args[1] == root and state.stardustSkin then
					args[2] = "Stardust Crusader" -- no CharacterParry entry -> no voice effect
					args.n = math.max(args.n, 2)
					attack.parryUntil = os.clock() + 3.0
				end
				return attack.blockOriginal(table.unpack(args, 1, args.n))
			end
		end
	end

	-- Tracks started by the server carry a generic Animation object, so they are recognised by id, not by path.
	-- Walk up to the M1 / Dash root folder so nested weapon/form folders (Kratos.Axe, Edward.Blade, Guts.Ult, etc.) are included.
	local function attackIds()
		local ids = {}
		local m1Root = find(RS, "Animations", "Attacks", "Global", "M1")
		local dashRoot = find(RS, "Animations", "Attacks", "Global", "Dash")
		local validM1 = { ["1"] = true, ["2"] = true, ["3"] = true, ["4"] = true, Up = true, Down = true }
		if m1Root then
			for _, d in ipairs(m1Root:GetDescendants()) do
				if d:IsA("Animation") and validM1[d.Name] then
					local parentName = d.Parent and d.Parent.Name or ""
					if parentName ~= "Grabbed" then
						ids[d.AnimationId] = "m1_" .. d.Name
					end
				end
			end
		end
		if dashRoot then
			for _, d in ipairs(dashRoot:GetDescendants()) do
				if d:IsA("Animation") and (d.Name == "Hit" or d.Name == "Loop") then
					local isWallCombo = false
					local p = d.Parent
					while p and p ~= dashRoot do
						if p.Name == "WallCombo" then
							isWallCombo = true
							break
						end
						p = p.Parent
					end
					if not isWallCombo then
						ids[d.AnimationId] = d.Name == "Hit" and "dash" or "loop"
					end
				end
			end
		end
		return ids
	end

	local function isTargetHittable(model)
		if not model or model == me.Character then
			return false
		end
		local humanoid = model:FindFirstChildOfClass("Humanoid")
		if not humanoid or humanoid.Health <= 0 or not model.PrimaryPart then
			return false
		end
		if model:FindFirstChildOfClass("ForceField") then
			return false
		end
		if model:GetAttribute("Ragdolled") or model:GetAttribute("Invincible") or model:GetAttribute("IFrame") then
			return false
		end
		local humState = humanoid:GetState()
		if humState == Enum.HumanoidStateType.Physics or humState == Enum.HumanoidStateType.FallingDown or humState == Enum.HumanoidStateType.Dead then
			return false
		end
		local plr = Players:GetPlayerFromCharacter(model)
		local rep = plr and plr:FindFirstChild("Replication")
		if rep and (rep:GetAttribute("Ragdolled") or rep:GetAttribute("Invincible") or rep:GetAttribute("IFrame")) then
			return false
		end
		return true
	end

	local function candidatesInFront(radius, maxDist)
		local root = me.Character and me.Character:FindFirstChild("HumanoidRootPart")
		if not root then
			return {}
		end
		local seen, list = {}, {}
		for _, part in ipairs(workspace:GetPartBoundsInRadius(root.Position + root.CFrame.LookVector * 4, radius or 8)) do
			local model = part:FindFirstAncestorOfClass("Model")
			if model and not seen[model] and isTargetHittable(model) then
				seen[model] = true
				local distance = (model.PrimaryPart.Position - root.Position).Magnitude
				if distance < (maxDist or 12) then
					list[#list + 1] = model
				end
			end
		end
		return list
	end

	-- Triggers callback(victim) ONLY when a hittable target in front actually loses health.
	local function watchForConfirmedHit(timeout, callback)
		local candidates = candidatesInFront(8, 13)
		if #candidates == 0 then
			return
		end
		local fired = false
		local watchConns = {}
		local function cleanup()
			for _, c in ipairs(watchConns) do
				c:Disconnect()
			end
			table.clear(watchConns)
		end
		for _, victim in ipairs(candidates) do
			local humanoid = victim:FindFirstChildOfClass("Humanoid")
			local health = humanoid.Health
			watchConns[#watchConns + 1] = humanoid.HealthChanged:Connect(function(now)
				if fired then
					return
				end
				if now >= health then
					health = now
					return
				end
				fired = true
				cleanup()
				callback(victim)
			end)
		end
		task.delay(timeout or 0.7, cleanup)
	end

	-- Watch for confirmed M1 hit:
	--   Stand ON  -> Heavy Barrage.BarrageHit (copy's exact Stand M1 hit SFX/VFX)
	--   Stand OFF -> Stardust Global.M1.Hit + blood (copy's exact Stand-off M1 hit SFX/VFX)
	--   Right after Perfect Block -> force Black Flash counter-hit VFX/SFX even for non-BF characters.
	triggerParryCounterIfArmed = function(victim)
		if os.clock() < attack.parryUntil and victim and victim.PrimaryPart then
			attack.parryUntil = 0
			pcall(function()
				local m1Mod = attack.module or require(RS.Modules.Player.Replication.VFX.Global.M1)
				local bf = (attack.originals and attack.originals["Black Flash"]) or m1Mod["Black Flash"]
				if type(bf) == "function" then
					bf(victim.PrimaryPart, nil)
				end
			end)
			return true
		end
		return false
	end

	local function watchForHit(isStandOn, isFinisher)
		watchForConfirmedHit(0.75, function(victim)
			if state.auraM1 then
				return -- Aura M1ing replaces these
			end
			if triggerParryCounterIfArmed(victim) then
				return
			end
			local ok, err = pcall(function()
				local replication = RS.Modules.Player.Replication
				if isStandOn then
					local torso = victim:FindFirstChild("Torso") or victim.PrimaryPart
					if torso then
						require(replication.VFX["Stardust Crusader"]["Heavy Barrage"]).BarrageHit(torso)
					end
				else
					local head = victim:FindFirstChild("Head")
					if isFinisher and head then
						require(replication.Global.Blood).BloodRaysWithoutPreset(
							head,
							{ Amount = Vector2.new(2, 4), Spread = Vector2.new(55, 55), Face = Enum.NormalId.Front }
						)
					end
					require(replication.EffectUtility).EmitEffects(
						replication.VFX.Global.M1.Hit["Stardust Crusader"],
						victim.PrimaryPart
					)
				end
			end)
			if not ok then
				warn("[JumpShowdownHub] Hit effect failed: " .. tostring(err))
			end
		end)
	end

	-- Time of the "hit" marker in an animation; nil while it is loading or when there is none.
	attack.hitTimes = {}
	attack.hitTime = function(anim)
		local id = anim and anim.AnimationId
		if not id then
			return nil
		end
		if attack.hitTimes[id] == nil then
			attack.hitTimes[id] = false
			task.spawn(function()
				local ok, clip = pcall(function()
					return game:GetService("AnimationClipProvider"):GetAnimationClipAsync(id)
				end)
				if not ok then
					attack.hitTimes[id] = nil -- try again on the next swing
					return
				end
				local first
				for _, d in ipairs(clip:GetDescendants()) do
					if d:IsA("KeyframeMarker") and d.Name == "hit" then
						first = math.min(first or d.Parent.Time, d.Parent.Time)
					end
				end
				attack.hitTimes[id] = first or false
			end)
		end
		return attack.hitTimes[id] or nil
	end

	-- A replacement punch lands when the real swing hits. It is not stretched over a slow swing (Kratos): it holds its
	-- first frame, then plays at no less than 0.75 of the real swing's speed. Without markers, lengths are matched.
	local function matchSwingSpeed()
		local swing, source = attack.swing, attack.source
		if not (swing and source and swing.IsPlaying) then
			return
		end
		if not source.IsPlaying then
			if swing.Speed == 0 then
				swing:Stop(0.1) -- the swing was cancelled before the punch started
			end
			return
		end
		local swingHit, sourceHit = attack.hitTime(swing.Animation), attack.hitTime(source.Animation)
		local speed
		if swingHit and sourceHit and swingHit > 0 and sourceHit > 0 then
			local rate = math.max(0.75, swingHit / sourceHit)
			speed = source.TimePosition >= sourceHit - swingHit / rate and source.Speed * rate or 0
		elseif source.Length > 0 and swing.Length > 0 then
			speed = source.Speed * math.max(0.75, swing.Length / source.Length)
		end
		if speed and math.abs(swing.Speed - speed) > 0.001 then
			swing:AdjustSpeed(speed)
		end
	end

	-- Fades out the previous punch, so two punches are never blended into one pose.
	attack.stopSwings = function(keep)
		for key, t in pairs(tracks) do
			if t ~= keep and t.IsPlaying and (string.sub(key, 1, 3) == "m1_" or string.sub(key, 1, 7) == "def_m1_") then
				t:Stop(0.1)
			end
		end
	end

	local function removeButton()
		if attack.slot then
			attack.slot:Destroy()
			attack.slot = nil
		end
	end

	-- The Z slot is a clone of one of the game's own move slots, placed cleanly after the last visible move.
	local function updateButton()
		local main = me:FindFirstChild("PlayerGui") and me.PlayerGui:FindFirstChild("Main")
		local hotbar = find(main, "Holder", "Hotbar")
		if not hotbar then
			return
		end
		local slots = {}
		local maxLO = 0
		for _, child in ipairs(hotbar:GetChildren()) do
			if child ~= attack.slot and child:IsA("GuiObject") and child.Visible and child.AbsoluteSize.X > 20 and find(child, "Button", "Skill", "Key") then
				slots[#slots + 1] = child
				if child.LayoutOrder > maxLO then
					maxLO = child.LayoutOrder
				end
			end
		end
		if #slots == 0 then
			return
		end
		table.sort(slots, function(a, b)
			return a.Position.X.Offset < b.Position.X.Offset
		end)
		local template, right = slots[1], slots[#slots]
		local step = 74
		if #slots >= 2 then
			local diff = right.Position.X.Offset - slots[#slots - 1].Position.X.Offset
			if diff >= 50 and diff <= 120 then
				step = diff
			end
		end
		if not attack.slot or attack.slot.Parent ~= hotbar then
			removeButton()
			local slot = template:Clone()
			slot.Name = "JSHubStandSlot"
			slot.Visible = true
			slot.AnchorPoint = right.AnchorPoint
			slot.Size = right.Size
			slot.ZIndex = right.ZIndex
			local button = slot.Button
			button.Skill.Key.Text = "Z"
			button.Skill.DisplayName.Text = "Stand Summon"
			button.Skill.Visible = true
			for _, name in ipairs({ "Overlay", "Available", "Cooldown", "CooldownValue" }) do
				local extra = button:FindFirstChild(name)
				if extra then
					extra.Visible = false
				end
			end
			local tip = button.Skill:FindFirstChild("Tip")
			if tip then
				tip.Visible = false
			end
			button.Activated:Connect(toggleStand)
			slot.Parent = hotbar
			attack.slot = slot
		end
		attack.slot.LayoutOrder = maxLO + 10
		attack.slot.Position = UDim2.new(
			right.Position.X.Scale,
			right.Position.X.Offset + step,
			right.Position.Y.Scale,
			right.Position.Y.Offset
		)
	end

	-- Emotes you play are played by the stand too, kept at the same point in the animation.
	local function mirrorEmotes(hum)
		local animator = hum:FindFirstChildOfClass("Animator")
		local standAnimator = stand and stand:FindFirstChildWhichIsA("Animator", true)
		if not (animator and standAnimator) then
			return
		end
		if not attack.emoteIds then
			attack.emoteIds = {}
			for _, d in ipairs(RS.Animations.Emotes:GetDescendants()) do
				if d:IsA("Animation") and d.Name ~= "Camera" and d.Name ~= "Victim" then
					attack.emoteIds[d.AnimationId] = d
				end
			end
		end
		local playing = {}
		local anyEmote = false
		for _, source in ipairs(animator:GetPlayingAnimationTracks()) do
			local anim = source.IsPlaying and source.Animation and attack.emoteIds[source.Animation.AnimationId]
			if anim then
				anyEmote = true
				playing[source] = true
				local copy = attack.mirrors[source]
				if not copy then
					copy = standAnimator:LoadAnimation(anim)
					copy.Priority = Enum.AnimationPriority.Action4
					copy.Looped = source.Looped
					copy:Play(0.1, 1, source.Speed)
					attack.mirrors[source] = copy
				end
				if copy.Speed ~= source.Speed then
					copy:AdjustSpeed(source.Speed)
				end
				if copy.Length > 0 and math.abs(copy.TimePosition - source.TimePosition) > 0.15 then
					copy.TimePosition = source.TimePosition
				end
			end
		end
		attack.emoting = anyEmote
		for source, copy in pairs(attack.mirrors) do
			if not playing[source] then
				copy:Stop(0.1)
				copy:Destroy()
				attack.mirrors[source] = nil
			end
		end
	end

	local function finishDash(seq)
		if seq ~= attack.dashSeq or attack.dashFinished then
			return
		end
		attack.dashFinished = true
		attack.dashUntil = math.min(attack.dashUntil, os.clock() + 0.5)
		attack.untilTime = math.max(os.clock() + 0.45, math.min(attack.untilTime, os.clock() + 0.55))
		if tracks.dashStand and tracks.dashStand.IsPlaying then
			tracks.dashStand:Stop(0.05)
		end
		if tracks.dashFinish and state.stardustSkin then
			tracks.dashFinish:Play(0.05)
		end
	end

	local function onTrack(track)
		local anim = track.Animation
		if not state.stardustSkin or not anim then
			return
		end
		-- AnimationPlayed also reports the replacement tracks played below. Handling one would drop attack.source and
		-- leave a punch that is still held at speed 0 frozen.
		for _, ours in pairs(tracks) do
			if ours == track then
				return
			end
		end
		attack.ids = attack.ids or attackIds()
		local kind = attack.ids[anim.AnimationId]
		if not kind then
			return
		end
		local swing = tracks[kind]
		if swing then
			if standSummoned then
				-- Stand ON: Stand punches (m1_1..4, Up, Down). Hit SFX/VFX is driven authoritatively in Global.M1.Hit hook.
				attack.dashSeq += 1
				attack.dashFinished = true
				local isSpecial = (kind == "m1_Up" or kind == "m1_Down")
				local duration = track.Length > 0 and track.Speed > 0 and track.Length / track.Speed or 0.6
				attack.stopSwings(swing)
				swing:Play(0.05, 1, 1)
				if not isSpecial then
					attack.swing, attack.source = swing, track
					attack.hitTime(track.Animation)
					matchSwingSpeed()
				else
					attack.swing, attack.source = nil, nil
				end
				attack.untilTime = os.clock() + math.max(duration, swing.Length > 0 and swing.Length or 0.58)
				attack.dashPose = false
			else
				-- Stand OFF: hide weapon/custom M1s and override with Default M1s; Stand stays hidden; Stardust Stand-off hit SFX/VFX plays.
				attack.swing, attack.source = nil, nil
				local defTrack = tracks["def_" .. kind]
				local isDefault = attack.defM1Ids and attack.defM1Ids[anim.AnimationId]
				if defTrack and not isDefault then
					local isSpecial = (kind == "m1_Up" or kind == "m1_Down")
					attack.stopSwings(defTrack)
					defTrack:Play(0.05, 1, 1)
					if not isSpecial then
						attack.swing, attack.source = defTrack, track
						matchSwingSpeed()
					end
				end
				watchForHit(false, kind == "m1_4")
			end
		elseif kind == "loop" or kind == "dash" then
			if not standSummoned then
				-- Stand OFF: do NOT show the Stand dummy; play Default dash animation at normal speed (never throttled by matchSwingSpeed).
				attack.swing, attack.source = nil, nil
				local defTrack = tracks["def_" .. kind]
				local isDefDash = attack.defDashIds and attack.defDashIds[anim.AnimationId]
				if kind == "loop" then
					if defTrack and not isDefDash then
						defTrack:Play(0.05, 1, 1)
						defTrack.TimePosition = 0.05
						-- A held frame never ends by itself, so stop it even if no end signal arrives.
						attack.defLoopSeq = (attack.defLoopSeq or 0) + 1
						local loopSeq = attack.defLoopSeq
						task.delay(1.5, function()
							if attack.defLoopSeq == loopSeq and defTrack.IsPlaying then
								defTrack:Stop(0.1)
							end
						end)
						local rep = me:FindFirstChild("Replication")
						if rep then
							if attack.defDashConn then
								attack.defDashConn:Disconnect()
							end
							attack.defDashConn = rep:GetAttributeChangedSignal("ForwardDash"):Connect(function()
								if not rep:GetAttribute("ForwardDash") then
									if attack.defDashConn then
										attack.defDashConn:Disconnect()
										attack.defDashConn = nil
									end
									if defTrack.IsPlaying then
										defTrack:Stop(0.1)
									end
								end
							end)
						end
					end
				elseif kind == "dash" then
					if attack.defDashConn then
						attack.defDashConn:Disconnect()
						attack.defDashConn = nil
					end
					if tracks.def_loop and tracks.def_loop.IsPlaying then
						tracks.def_loop:Stop(0.1)
					end
					if defTrack and not isDefDash then
						defTrack:Play(0.1, 1, 1)
					end
				end
				return
			end
			-- Stand ON: front dash is one user animation plus the stand's, started with the dash itself.
			if kind == "loop" or os.clock() >= attack.dashUntil then
				attack.dashSeq += 1
				attack.dashFinished = false
				local mySeq = attack.dashSeq
				attack.dashUntil = os.clock() + 1.15
				attack.untilTime = attack.dashUntil
				attack.dashPose = true
				showStand(1.4)
				if tracks.dashUser then
					tracks.dashUser:Play(0.05) -- weight 1: a heavier track holds its last frame, then snaps
				end
				if tracks.dashStand then
					tracks.dashStand:Play(0.05)
				end
				-- Sync finisher with ForwardDash ending (handles instant M1->Dash ~0.31s, close dash ~0.35s, whiff ~0.81s).
				local rep = me:FindFirstChild("Replication")
				if rep then
					if attack.fwdDashConn then
						attack.fwdDashConn:Disconnect()
					end
					attack.fwdDashConn = rep:GetAttributeChangedSignal("ForwardDash"):Connect(function()
						if not rep:GetAttribute("ForwardDash") then
							if attack.fwdDashConn then
								attack.fwdDashConn:Disconnect()
								attack.fwdDashConn = nil
							end
							finishDash(mySeq)
						end
					end)
				end
				task.delay(STAND_DASH_HIT_DELAY, function()
					if state.stardustSkin then
						finishDash(mySeq)
					end
				end)
			end
			-- The game plays your "Hit" animation when a dash collides; finish immediately and ONLY emit VFX/SFX on confirmed HP loss.
			if kind == "dash" then
				finishDash(attack.dashSeq)
				watchForConfirmedHit(0.5, function(victim)
					if victim:FindFirstChild("Head") and victim.PrimaryPart then
						local ok, err = pcall(function()
							local replication = RS.Modules.Player.Replication
							local effects = require(replication.VFX["Stardust Crusader"]["Forward Dash"])
							effects.Hit(me.Character, victim, false)
							-- Extra blood spray + continuous post-hit bleed matching the copy's Heavy Barrage.Bleed.
							local blood = require(replication.Global.Blood)
							local head = victim.Head
							local mouth = head:FindFirstChild("MouthAttachment")
							if mouth then
								blood.BloodRays("SpitOut", mouth)
							end
							blood.BloodRaysWithoutPreset(head, {
								Power = 35,
								Amount = Vector2.new(10, 14),
								Spread = Vector2.new(65, 65),
								Face = Enum.NormalId.Front,
								Color = Color3.fromRGB(66, 0, 0),
								PoolSize = 1.6,
								PoolDuration = 5,
								PoolDurationTransition = 1.5,
							})
							local heavyBarrage = require(replication.VFX["Stardust Crusader"]["Heavy Barrage"])
							if type(heavyBarrage.Bleed) == "function" then
								heavyBarrage.Bleed(victim.PrimaryPart, 10, 0.2)
							end
							triggerParryCounterIfArmed(victim)
						end)
						if not ok then
							warn("[JumpShowdownHub] Dash hit effect failed: " .. tostring(err))
						end
					end
				end)
			end
		end
	end

	local function ensureFallIds()
		if not attack.fallIds then
			attack.fallIds = {}
			local movement = find(RS, "Animations", "Movement")
			for _, anim in ipairs(movement and movement:GetDescendants() or {}) do
				if anim:IsA("Animation") and (anim.Name == "Jump" or anim.Name == "Fall" or anim.Name == "FallStart") then
					attack.fallIds[anim.AnimationId] = true
				end
			end
		end
	end

	local GAME_MOVES = { Walk = "walk", WalkBack = "back", WalkLeft = "left", WalkRight = "right", Run = "run" }

	local function ensureMoveIds()
		if not attack.moveIds then
			attack.moveIds = {}
			for _, d in ipairs(RS.Animations.Movement:GetDescendants()) do
				if d:IsA("Animation") and GAME_MOVES[d.Name] then
					attack.moveIds[d.AnimationId] = GAME_MOVES[d.Name]
				end
			end
		end
	end

	-- Stardust Crusader has no block set of its own, so the game gives it Global.Block.Default. Every other block
	-- hold, windup and blocked-hit animation is mapped to that set: AnimationId -> Default Animation.
	attack.blockMap = function()
		if attack.blocks then
			return attack.blocks
		end
		local root = find(RS, "Animations", "Attacks", "Global", "Block")
		local default = root and root:FindFirstChild("Default")
		if not default then
			return {}
		end
		local map, holds = {}, {}
		for _, d in ipairs(root:GetDescendants()) do
			if d:IsA("Animation") and not d:IsDescendantOf(default) then
				if d.Name == "Windup" then
					map[d.AnimationId] = find(default, "Windup")
				elseif tonumber(d.Name) then
					map[d.AnimationId] = find(default, "Reactions", d.Name) or find(default, "Reactions", "1")
				elseif string.sub(d.Name, -4) == "Hold" then
					holds[#holds + 1] = d
				end
			end
		end
		for _, name in ipairs({ "Block", "MechBlock" }) do
			holds[#holds + 1] = find(RS, "Animations", "Attacks", "Edgerunner", "Misc", name)
		end
		-- Last, because some characters use one animation as both windup and hold.
		for _, d in ipairs(holds) do
			map[d.AnimationId] = find(default, "Hold")
		end
		-- false: hidden without a replacement, so it does not play over the block hold.
		for _, path in ipairs({ { "Guts", "PerfectBlock" }, { "Kratos", "ShieldParry" } }) do
			local d = find(root, table.unpack(path))
			if d then
				map[d.AnimationId] = false
			end
		end
		for _, d in ipairs(default:GetDescendants()) do
			if d:IsA("Animation") then
				map[d.AnimationId] = nil
			end
		end
		attack.blocks = map
		return map
	end

	attack.blockCopies = {} -- the game's block track -> our Default copy of it

	attack.stopBlockCopies = function()
		for source, copy in pairs(attack.blockCopies) do
			copy:Stop(0.1)
			attack.blockCopies[source] = nil
		end
	end

	-- The game's track keeps playing at almost no weight, so its markers still fire.
	attack.replaceBlocks = function(animator)
		local map = attack.blockMap()
		for _, source in ipairs(animator:GetPlayingAnimationTracks()) do
			local replacement = source.Animation and map[source.Animation.AnimationId]
			if replacement ~= nil and source.WeightTarget > 0 then
				if replacement and not attack.blockCopies[source] then
					local copy = animator:LoadAnimation(replacement)
					copy.Priority = source.Priority
					copy.Looped = source.Looped
					copy:Play(0.1, 1, source.Speed)
					attack.blockCopies[source] = copy
				end
				if source.WeightTarget > 0.001 then
					suppressedTracks[source] = true
					source:AdjustWeight(0.001, 0)
				end
			end
		end
		for source, copy in pairs(attack.blockCopies) do
			if not (source.IsPlaying and source.WeightTarget > 0) then
				copy:Stop(0.1)
				attack.blockCopies[source] = nil
			end
		end
	end

	-- Your own swings (only while Stand is ON), dash, jump and falling poses are weighted to (almost) nothing.
	-- They keep playing, so their markers, which drive the real hits, still fire.
	local function hideOwnAnimations()
		if not state.stardustSkin or SCRIPT_DESTROYED or state.stardustLocalOnly then
			return
		end
		local hum = me.Character and me.Character:FindFirstChildOfClass("Humanoid")
		local animator = hum and hum:FindFirstChildOfClass("Animator")
		if not animator then
			return
		end
		attack.replaceBlocks(animator)
		attack.ids = attack.ids or attackIds()
		ensureFallIds()
		for _, t in ipairs(animator:GetPlayingAnimationTracks()) do
			local id = t.Animation and t.Animation.AnimationId
			if id then
				local kind = attack.ids[id]
				local isAnyDash = kind == "loop" or kind == "dash"
				local isCustomDash = isAnyDash and not (attack.defDashIds and attack.defDashIds[id])
				local hideDash = isAnyDash and (standSummoned or isCustomDash)
				local isAnyM1 = kind and string.sub(kind, 1, 3) == "m1_"
				local isWeaponM1 = isAnyM1 and not (attack.defM1Ids and attack.defM1Ids[id])
				local hideM1 = isAnyM1 and (standSummoned or isWeaponM1)
				if (hideDash or hideM1 or attack.fallIds[id] or id == attack.holsterId) and t.WeightTarget > 0.001 then
					suppressedTracks[t] = true
					t:AdjustWeight(0.001, 0)
				end
			end
		end
	end

	-- True while the game plays a side or back dash, vault or wall run (excluding the final blendout tail).
	local function isSideDashing(hum)
		local animator = hum:FindFirstChildOfClass("Animator")
		if not attack.sideIds then
			attack.sideIds = {}
			-- The game plays vaults and wall runs at Movement priority, the same as our run, so they must be listed
			-- here or they count as ordinary movement and ours covers them.
			for _, action in ipairs({ "Dash", "Vault", "WallRun" }) do
				local folder = find(RS, "Animations", "ClientActions", action)
				for _, d in ipairs(folder and folder:GetDescendants() or {}) do
					if d:IsA("Animation") then
						attack.sideIds[d.AnimationId] = true
					end
				end
			end
		end
		for _, t in ipairs(animator and animator:GetPlayingAnimationTracks() or {}) do
			-- WeightTarget drops to 0 when the game starts fading the dash out, which is when ours has to fade back in.
			if t.IsPlaying and t.Animation and attack.sideIds[t.Animation.AnimationId] and t.WeightTarget > 0 then
				return true
			end
		end
		return false
	end

	-- The shadow rig plays its own copy of those game moves, so local-only mode never has to read the pose off
	-- the real joints, where an M1 thrown during a dash is also playing.
	attack.applyShadowPose = function(hum)
		isSideDashing(hum) -- fills attack.sideIds
		local animator = hum:FindFirstChildOfClass("Animator")
		local playing = {}
		for _, source in ipairs(animator and animator:GetPlayingAnimationTracks() or {}) do
			local block = source.Animation and attack.blockMap()[source.Animation.AnimationId]
			if source.Animation and (block or attack.sideIds[source.Animation.AnimationId]) and shadowAnimator then
				playing[source] = true
				local weight = math.max(source.WeightCurrent, 0.001)
				local copy = attack.dashCopies[source]
				if not copy then
					copy = shadowAnimator:LoadAnimation(block or source.Animation)
					copy.Priority = Enum.AnimationPriority.Action -- above the stand-user idle / run / walk
					copy.Looped = source.Looped
					copy:Play(0, weight, 0) -- speed 0: time and weight follow the game's track
					attack.dashCopies[source] = copy
				end
				copy:AdjustWeight(weight, 0)
				if copy.Length > 0 then
					copy.TimePosition = math.min(source.TimePosition, copy.Length - 0.001)
				end
			end
		end
		for source, copy in pairs(attack.dashCopies) do
			if not playing[source] then
				copy:Stop(0)
				copy:Destroy()
				attack.dashCopies[source] = nil
			end
		end
		for _, pair in ipairs(shadowPairs) do
			local realMotor, shadowMotor = pair.real, pair.shadow
			if realMotor.Parent and realMotor.Enabled then
				realMotor.Transform = shadowMotor.Transform
			end
		end
	end

	shouldShadowDrive = function(char, hum)
		if not (char and hum and hum.Health > 0) then
			return false
		end
		local st = hum:GetState()
		if st == Enum.HumanoidStateType.Physics
			or st == Enum.HumanoidStateType.Dead
			or st == Enum.HumanoidStateType.Seated
			or st == Enum.HumanoidStateType.Climbing
		then
			return false
		end
		if isLocalRagdolled(char, hum, getCombat()) then
			return false
		end
		if attack.emoting then
			return false
		end
		local realAnimator = hum:FindFirstChildOfClass("Animator")
		if not realAnimator then
			return true
		end
		attack.ids = attack.ids or attackIds()
		ensureFallIds()
		ensureMoveIds()
		for _, t in ipairs(realAnimator:GetPlayingAnimationTracks()) do
			if t ~= invisTrack and t.IsPlaying and t.WeightCurrent > 0.01 then
				local id = t.Animation and t.Animation.AnimationId
				local kind = id and attack.ids[id]
				local isAnyDash = kind == "loop" or kind == "dash"
				local isCustomDash = isAnyDash and not (attack.defDashIds and attack.defDashIds[id])
				local suppressedDash = isAnyDash and (standSummoned or isCustomDash)
				local isAnyM1 = kind and string.sub(kind, 1, 3) == "m1_"
				local isWeaponM1 = isAnyM1 and not (attack.defM1Ids and attack.defM1Ids[id])
				local suppressedM1 = isAnyM1 and (standSummoned or isWeaponM1)
				local isMovementOrFall = (id and attack.moveIds and attack.moveIds[id])
					or (id and attack.sideIds and attack.sideIds[id])
					or (id and attack.blockMap()[id] ~= nil)
					or (id and attack.fallIds and attack.fallIds[id])
					or (id and id == attack.holsterId)
					or t.Priority == Enum.AnimationPriority.Core
					or t.Priority == Enum.AnimationPriority.Idle
					or t.Priority == Enum.AnimationPriority.Movement
				if not suppressedDash and not suppressedM1 and not isMovementOrFall then
					return false
				end
			end
		end
		return true
	end

	-- Whatever walk or run the game itself is weighting most; nil when it is playing none of them.
	local function gameMovementKey(hum)
		local animator = hum:FindFirstChildOfClass("Animator")
		if not animator then
			return nil
		end
		ensureMoveIds()
		local ours = {}
		for _, t in pairs(tracks) do
			ours[t] = true
		end
		local best, weight = nil, 0.05
		for _, t in ipairs(animator:GetPlayingAnimationTracks()) do
			local key = not ours[t] and t.IsPlaying and t.Animation and attack.moveIds[t.Animation.AnimationId]
			-- Walk plays underneath the run at about the same weight, so a playing run wins outright.
			if key == "run" and t.WeightCurrent > 0.05 then
				return key
			end
			if key and t.WeightCurrent > weight then
				best, weight = key, t.WeightCurrent
			end
		end
		return best
	end

	local function placeStand(running)
		local standRoot = stand and stand:FindFirstChild("HumanoidRootPart")
		local mover = standRoot and standRoot:FindFirstChild("Mover")
		if not mover then
			return
		end
		local attacking = os.clock() < attack.untilTime
		local wanted = standSummoned or os.clock() < standUntil
		local offset = not wanted and STAND_HIDDEN
			or attacking and (attack.dashPose and STAND_DASH or STAND_ATTACK)
			or attack.emoting and STAND_EMOTE
			or STAND_IDLE
		-- As on the copy, unsummoning hides the stand immediately while letting emitters fade naturally.
		setStandVisible(wanted)
		-- As on the copy: no velocity drag (the StandJoint module) while the front dash plays, or it pulls the stand into you.
		local dashing = wanted and attacking and attack.dashPose or false
		mover:SetAttribute("Disabled", dashing or nil)
		if dashing then
			mover.Transform = CFrame.identity
		end
		if attack.offset ~= offset or attack.mover ~= mover then
			attack.offset, attack.mover = offset, mover
			game:GetService("TweenService")
				:Create(mover, TweenInfo.new(0.5, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
					C0 = CFrame.new(offset) * mover.C0.Rotation,
				})
				:Play()
		end
		local fly = tracks.standFly
		if fly then
			if wanted and running and not attacking and not attack.emoting then
				if not fly.IsPlaying then
					fly:Play(0.2)
				end
			elseif fly.IsPlaying then
				fly:Stop(0.2)
			end
		end
	end

	local function onHeartbeat()
		if not state.stardustSkin or SCRIPT_DESTROYED then
			return
		end
		local hum = me.Character and me.Character:FindFirstChildOfClass("Humanoid")
		local root = me.Character and me.Character:FindFirstChild("HumanoidRootPart")
		if not (hum and root and tracks.idle and tracks.run) then
			return
		end
		matchSwingSpeed()
		-- The default dash loop is shorter than a whiffed dash. Hold its last frame, or it fades back to idle
		-- and the finisher then blends on top of that fade.
		local dashLoop = tracks.def_loop
		if dashLoop and dashLoop.IsPlaying and dashLoop.Speed > 0 and dashLoop.Length > 0
			and dashLoop.TimePosition >= dashLoop.Length - 0.08 then
			dashLoop:AdjustSpeed(0)
		end
		mirrorEmotes(hum)
		updateButton()

		local st = hum:GetState()
		local inAir = (st == Enum.HumanoidStateType.Freefall or st == Enum.HumanoidStateType.Jumping)
		local vel = root.AssemblyLinearVelocity
		local horizSpeed = Vector3.new(vel.X, 0, vel.Z).Magnitude
		local rel = root.CFrame:VectorToObjectSpace(hum.MoveDirection)
		local moving = hum.MoveDirection.Magnitude > 0.05 and horizSpeed > 1
		local gameKey = gameMovementKey(hum)
		-- Local-only mode keeps the shadow rig animating through the dash, so there is a live pose to blend back to.
		local sideDashing = not state.stardustLocalOnly and isSideDashing(hum)
		if sideDashing then
			attack.sideDashAt = os.clock()
		end
		-- Coming out of a side dash, match the game's 0.3 s fade-out so the two cross-fade.
		local resumeFade = os.clock() - (attack.sideDashAt or 0) < 0.1 and 0.3 or nil

		local mode
		if sideDashing then
			mode = "sideDash"
		elseif not state.stardustLocalOnly
			and (st == Enum.HumanoidStateType.Climbing or st == Enum.HumanoidStateType.Seated) then
			mode = "gamePose" -- the game's climb / sit is lower priority than our tracks, so play none of ours
		elseif attack.emoting then
			mode = "emote"
		elseif inAir then
			if gameKey == "run" then
				mode = "run"
			elseif attack.jumped and tracks.jump and (not attack.jumpPlayed or tracks.jump.IsPlaying) then
				mode = "jump"
			else
				mode = "idle"
			end
		else
			attack.jumped = false
			if not moving then
				mode = "idle"
			elseif gameKey == "run" or (rel.Z < -0.5 and horizSpeed > 18) then
				mode = "run"
			else
				mode = "walkBlend"
			end
		end

		-- Copy's Movement module blends all 4 walk directions continuously with VectorToObjectSpace (no X-flip on backpedal).
		local isWalking = (mode == "walkBlend")
		for _, key in ipairs({ "walk", "back", "left", "right" }) do
			local t = tracks[key]
			if t then
				if isWalking then
					if not t.IsPlaying then
						t:Play(resumeFade or 0.2, 0.001, 1)
					end
				elseif t.IsPlaying then
					t:Stop(sideDashing and 0.12 or 0.2)
				end
			end
		end
		if isWalking then
			local wF = math.clamp(-rel.Z, 0.001, 1)
			local wB = math.clamp(rel.Z, 0.001, 1)
			local wL = math.clamp(-rel.X, 0.001, 1)
			local wR = math.clamp(rel.X, 0.001, 1)
			local walkSpeed = inAir and 1 or (horizSpeed / 12)
			if tracks.walk then
				tracks.walk:AdjustWeight(wF, 0.08)
				tracks.walk:AdjustSpeed(walkSpeed)
			end
			if tracks.back then
				tracks.back:AdjustWeight(wB, 0.08)
				tracks.back:AdjustSpeed(-walkSpeed)
			end
			if tracks.left then
				tracks.left:AdjustWeight(wL, 0.08)
				tracks.left:AdjustSpeed(walkSpeed)
			end
			if tracks.right then
				tracks.right:AdjustWeight(wR, 0.08)
				tracks.right:AdjustSpeed(walkSpeed)
			end
		end

		for _, key in ipairs({ "idle", "run", "jump" }) do
			local t = tracks[key]
			if t then
				if key == mode and not t.IsPlaying then
					t:Play(resumeFade or (key == "jump" and 0.1 or 0.2), 1)
					if key == "jump" then
						attack.jumpPlayed = true
					end
				elseif key ~= mode and t.IsPlaying then
					t:Stop(sideDashing and 0.12 or 0.15)
				end
			end
		end
		-- After Play calls: Play resets a track's speed to 1.
		local speed = attack.RUN_ANIM_SPEED
		if attack.jumped and inAir then
			speed = attack.AIR_RUN_ANIM_SPEED
		else
			speed *= horizSpeed / attack.RUN_ANIM_STUDS
		end
		speed *= attack.runMultiplier or 1
		if mode == "run" and math.abs(tracks.run.Speed - speed) > 0.01 then
			tracks.run:AdjustSpeed(speed)
		end
		if stand then
			placeStand(mode == "run")
		end
	end

	local animConn
	local function disconnectAllStardust()
		for _, c in pairs(conns) do
			c:Disconnect()
		end
		table.clear(conns)
		if animConn then
			animConn:Disconnect()
			animConn = nil
		end
		if attack.stateConn then
			attack.stateConn:Disconnect()
			attack.stateConn = nil
		end
		if attack.fwdDashConn then
			attack.fwdDashConn:Disconnect()
			attack.fwdDashConn = nil
		end
		if attack.defDashConn then
			attack.defDashConn:Disconnect()
			attack.defDashConn = nil
		end
	end
	HOOK_UNDO[#HOOK_UNDO + 1] = function()
		disconnectAllStardust()
		removeSkin()
		standSummoned = false
		restoreHitEffects()
		removeButton()
	end
	local function hookCharacter(char)
		if animConn then
			animConn:Disconnect()
			animConn = nil
		end
		if attack.stateConn then
			attack.stateConn:Disconnect()
			attack.stateConn = nil
		end
		attack.jumped = false
		local hum = char:WaitForChild("Humanoid", 5)
		local animator = hum and hum:WaitForChild("Animator", 5)
		if not state.stardustSkin or SCRIPT_DESTROYED or me.Character ~= char then
			return
		end
		if animator then
			animConn = animator.AnimationPlayed:Connect(onTrack)
			attack.stateConn = hum.StateChanged:Connect(function(_, new)
				if new == Enum.HumanoidStateType.Jumping then
					attack.jumped, attack.jumpPlayed = true, false
				end
			end)
		end
		task.wait(1) -- the server finishes dressing the character after spawn
		if state.stardustSkin and not SCRIPT_DESTROYED and me.Character == char then
			apply()
		end
	end

	local function setEnabled(on)
		disconnectAllStardust()
		attack.dashSeq += 1
		attack.dashFinished = true
		attack.emoting = false
		removeSkin()
		standSummoned = false
		restoreHitEffects()
		removeButton()
		if not on then
			setStatus("Off")
			return
		end
		hookHitEffects()
		attack.hookCharacterEffects()
		conns[#conns + 1] = track(RunService.PreAnimation:Connect(hideOwnAnimations))
		conns[#conns + 1] = track(me.CharacterAdded:Connect(hookCharacter))
		local input = game:GetService("UserInputService")
		conns[#conns + 1] = track(input.InputBegan:Connect(function(key)
			if key.KeyCode == Enum.KeyCode.Z and not input:GetFocusedTextBox() then
				toggleStand()
			end
		end))
		conns[#conns + 1] = track(RunService.Heartbeat:Connect(onHeartbeat))
		if me.Character then
			task.spawn(hookCharacter, me.Character)
		end
	end

	----- Choppy animations -----
	-- Anime-style stepped motion. Each track is held at speed 0 and its TimePosition is stepped a few times a second.
	-- Both replicate through your Animator, so others see the same steps. Roblox does not fire animation markers on
	-- a TimePosition jump, so the markers that were stepped over are fired here; moves depend on them.
	local CHOPPY_MIN_WEIGHT = 0.05 -- invisible blend tracks are left alone
	state.choppyAnims = false
	local choppyConns, choppyTracks = {}, {}
	local choppyMarkers = {} -- AnimationId -> list of markers, or false while loading / if unreadable

	local function markersFor(id)
		local list = choppyMarkers[id]
		if list == nil then
			choppyMarkers[id] = false
			task.spawn(function()
				local ok, clip = pcall(function()
					return game:GetService("AnimationClipProvider"):GetAnimationClipAsync(id)
				end)
				if ok and clip:IsA("KeyframeSequence") then
					local found = {}
					for _, d in ipairs(clip:GetDescendants()) do
						if d:IsA("KeyframeMarker") then
							found[#found + 1] = { time = d.Parent.Time, name = d.Name, value = d.Value }
						end
					end
					table.sort(found, function(a, b)
						return a.time < b.time
					end)
					choppyMarkers[id] = found
				end
			end)
		end
		return choppyMarkers[id]
	end

	-- Fires markers with from < time <= to.
	local function fireMarkers(t, list, from, to)
		for _, m in ipairs(list) do
			if m.time > from and m.time <= to then
				firesignal(t:GetMarkerReachedSignal(m.name), m.value)
			end
		end
	end

	local function releaseTrack(t, info)
		if not info.done and t.Speed == 0 then
			t:AdjustSpeed(info.base)
		end
	end

	local function setChoppyAnims(on)
		for _, c in ipairs(choppyConns) do
			c:Disconnect()
		end
		table.clear(choppyConns)
		for t, info in pairs(choppyTracks) do
			pcall(releaseTrack, t, info)
		end
		table.clear(choppyTracks)
		if not on or SCRIPT_DESTROYED then
			return
		end
		if not firesignal then
			Rayfield:Notify({ Title = "Choppy Animations", Content = "Executor has no firesignal.", Duration = 4 })
			return
		end

		local clock, newPose = 0, true

		choppyConns[1] = track(RunService.PreAnimation:Connect(function(dt)
			local char = me.Character
			local animator = char and find(char, "Humanoid", "Animator")
			if not animator then
				return
			end
			local interval = 1 / math.clamp(state.choppyRate, 1, 12)
			clock += dt
			local step = clock >= interval
			if step then
				clock %= interval
				newPose = true
			end

			local playing = {}
			for _, t in ipairs(animator:GetPlayingAnimationTracks()) do
				if t ~= invisTrack and t.IsPlaying and t.WeightCurrent >= CHOPPY_MIN_WEIGHT and t.Length > 0 then
					local markers = t.Animation and markersFor(t.Animation.AnimationId)
					local info = choppyTracks[t]
					if info and info.done and t.TimePosition < info.pos then
						info = nil -- the same track was played again
					end
					if not info and markers and t.Speed > 0 then
						info = { base = t.Speed, time = t.TimePosition, pos = t.TimePosition }
						choppyTracks[t] = info
						t:AdjustSpeed(0)
					end
					if info then
						playing[t] = true
						if not info.done then
							if t.Speed ~= 0 then -- the game changed the speed
								info.base = t.Speed
								t:AdjustSpeed(0)
							end
							if math.abs(t.TimePosition - info.pos) > 0.05 then -- the game moved the track
								info.time, info.pos = t.TimePosition, t.TimePosition
							end
							info.time += info.base * dt
							if not t.Looped and info.time >= t.Length - info.base * interval then
								-- Hand the last step back to Roblox so the track ends and Stopped fires as usual.
								info.done = true
								t:AdjustSpeed(info.base)
							elseif step then
								local from, to = info.pos, info.time
								if to >= t.Length then
									fireMarkers(t, markers, from, t.Length)
									to %= t.Length
									from, info.time = -1, to
								end
								t.TimePosition = to
								info.pos = t.TimePosition
								fireMarkers(t, markers, from, to)
							end
						end
					end
				end
			end
			for t, info in pairs(choppyTracks) do
				if not playing[t] then
					pcall(releaseTrack, t, info)
					choppyTracks[t] = nil
				end
			end
		end))

		-- Local joint hold, in step with the pose changes. It also covers the client-only stand.
		local held = setmetatable({}, { __mode = "k" })
		local motors, lastChar, nextScan = {}, nil, 0
		choppyConns[2] = track(RunService.PreSimulation:Connect(function()
			local char = me.Character
			if not char then
				return
			end
			local now = os.clock()
			if char ~= lastChar or now >= nextScan then
				lastChar, nextScan = char, now + 0.5
				table.clear(motors)
				for _, d in ipairs(char:GetDescendants()) do
					if d:IsA("Motor6D") then
						motors[#motors + 1] = d
					end
				end
			end
			for _, motor in ipairs(motors) do
				if newPose or not held[motor] then
					held[motor] = motor.Transform
				else
					motor.Transform = held[motor]
				end
			end
			newPose = false
		end))
	end

	local CosmeticsTab = Window:CreateTab("Cosmetics", 4483362458)
	CosmeticsTab:CreateSection("Stardust Crusader Mod (look is local; Z calls the stand)")
	addToggle(CosmeticsTab, "Stardust Crusader Mod", "stardustSkin", setEnabled)
	addToggle(CosmeticsTab, "Local only", "stardustLocalOnly", function()
		if state.stardustSkin and me.Character then
			apply()
		end
	end)
	status = CosmeticsTab:CreateLabel("Off")
	CosmeticsTab:CreateSection("Animation Style")
	addToggle(CosmeticsTab, "Choppy Animations", "choppyAnims", setChoppyAnims)
	addSlider(CosmeticsTab, "Choppy Poses Per Second", "choppyRate", 1, 12, 1)

	----- Aura M1ing: your own M1s use Star Platinum's stand hit sound and effect, bass boosted, with heavy blood -----
	do
		local Aura = {}

		local function play(victimPart)
			local victim = victimPart and victimPart.Parent
			if not victim or me:DistanceFromCharacter(victimPart.Position) > 75 then
				return
			end
			local ok, err = pcall(function()
				local rs = game:GetService("ReplicatedStorage")
				local replication = rs.Modules.Player.Replication
				local effects = require(replication.EffectUtility)
				local blood = require(replication.Global.Blood)
				local shake = require(replication.Global.CameraShake)
				local barrage = replication.VFX["Stardust Crusader"]["Heavy Barrage"]
				local torso = victim:FindFirstChild("Torso") or victimPart

				-- Stand M1 hit sound (template volume 0.75), doubled, with the low band stacked three times.
				local sound = barrage.SFX.BarrageHit:Clone()
				sound.Volume = 1.6
				for priority = 1, 3 do
					local eq = Instance.new("EqualizerSoundEffect")
					eq.LowGain, eq.MidGain, eq.HighGain = 10, -2, -4
					eq.Priority = priority
					eq.Parent = sound
				end
				sound.Parent = torso
				sound:Play()
				game:GetService("Debris"):AddItem(sound, 3)

				effects.CloneAndEmit(rs.Effects.Characters["Stardust Crusader"].VFX.BarrageHit, torso)
				shake(2, 30, 0.01, 0.065, Vector3.new(0.8, 0.8, 0.8))

				local head = victim:FindFirstChild("Head")
				if not head then
					return
				end
				-- The stand dash hit's blood, with a bigger spray out of both sides.
				local mouth = head:FindFirstChild("MouthAttachment")
				if mouth then
					blood.BloodRays("SpitOut", mouth)
				end
				for _, face in ipairs({ Enum.NormalId.Front, Enum.NormalId.Back }) do
					blood.BloodRaysWithoutPreset(head, {
						DontHaveRange = true,
						Power = 40,
						Amount = Vector2.new(18, 24),
						Spread = Vector2.new(70, 70),
						Face = face,
						Color = Color3.fromRGB(66, 0, 0),
						PoolSize = 1.8,
						PoolDuration = 5,
						PoolDurationTransition = 1.5,
					})
				end
				require(barrage).Bleed(torso, 12, 0.1)
			end)
			if not ok then
				warn("[JumpShowdownHub] Aura M1ing: " .. tostring(err))
			end
		end

		local function mine(value)
			local char = me.Character
			return state.auraM1 and char and typeof(value) == "Instance" and (value == char or value:IsDescendantOf(char))
		end

		-- M1 effect function -> argument holding the attacker, argument holding the victim part (nil: a swing, muted).
		local SIGNATURES = {
			Swing = { 1 },
			SpecialSwing = { 1 },
			Hit = { 1, 2 },
			Uppercut = { 3, 1 },
			["Down Slam"] = { 3, 1 },
		}

		-- Installed once at load, so the Stardust mod wraps on top of it and restores back to it.
		function Aura.install()
			local module = require(game:GetService("ReplicatedStorage").Modules.Player.Replication.VFX.Global.M1)
			for name, signature in pairs(SIGNATURES) do
				local original = module[name]
				if type(original) == "function" then
					local function wrapper(...)
						local args = { ... }
						if mine(args[signature[1]]) then
							if signature[2] then
								task.spawn(play, args[signature[2]])
							end
							return
						end
						return original(...)
					end
					module[name] = wrapper
					HOOK_UNDO[#HOOK_UNDO + 1] = function()
						module[name] = original
					end
				end
			end
		end

		local ok, err = pcall(Aura.install)
		if not ok then
			warn("[JumpShowdownHub] Aura M1ing could not hook the M1 effects: " .. tostring(err))
		end

		CosmeticsTab:CreateSection("Aura M1ing (look and sound are local)")
		addToggle(CosmeticsTab, "Aura M1ing", "auraM1")
	end
	----- Christmas skins: Anubis Candycane and Pink Chara on your own character, this client only -----
	;(function()
		state.candySkin = false
		state.candyMode = "Off"
		state.pinkChara = false
		-- Pink Chara knife, read from a live pink knife (place version 11161).
		local skin = {
			["81728571676469"] = { sa = { c = "122981466261619", n = "139467786422597", m = "87120960216006", r = "", tint = "ff99d8", mode = "Transparency" } },
			["134565329079684"] = { color = "a75e9b" }, -- inner blade (neon)
		}
		local TRAIL_FROM, TRAIL_TO = Color3.fromHex("ff0000"), Color3.fromHex("ff00ff")

		local applied = {} -- [instance] = undo function

		local function digits(s)
			return string.match(s or "", "%d+$") or ""
		end

		local function uri(id)
			return id ~= "" and "rbxassetid://" .. id or ""
		end

		local function swapAppearance(part, data)
			local original = part:FindFirstChildOfClass("SurfaceAppearance")
			if not original then
				return nil
			end
			-- A fresh copy is parented after its maps are set, so the renderer picks them up.
			local copy = original:Clone()
			copy.AlphaMode = Enum.AlphaMode[data.mode]
			copy.ColorMap = uri(data.c)
			copy.NormalMap = uri(data.n)
			copy.MetalnessMap = uri(data.m)
			copy.RoughnessMap = uri(data.r)
			copy.Color = Color3.fromHex(data.tint)
			original.Parent = nil
			copy.Parent = part
			return function()
				copy:Destroy()
				if part.Parent then
					original.Parent = part
				end
			end
		end

		local function dress(part, data)
			local undo = {}
			if data.sa then
				undo[#undo + 1] = swapAppearance(part, data.sa)
			end
			if data.tex then
				local old = part.TextureID
				part.TextureID = uri(data.tex)
				undo[#undo + 1] = function()
					part.TextureID = old
				end
			end
			if data.color then
				local old = part.Color
				part.Color = Color3.fromHex(data.color)
				undo[#undo + 1] = function()
					part.Color = old
				end
			end
			return function()
				for _, f in ipairs(undo) do
					pcall(f)
				end
			end
		end

		local function pinkTrail(trail)
			local old, keys, hit = trail.Color, {}, false
			for _, k in ipairs(old.Keypoints) do
				local red = k.Value == TRAIL_FROM
				hit = hit or red
				keys[#keys + 1] = ColorSequenceKeypoint.new(k.Time, red and TRAIL_TO or k.Value)
			end
			if not hit then
				return nil
			end
			trail.Color = ColorSequence.new(keys)
			return function()
				trail.Color = old
			end
		end

		local function apply()
			for inst, undo in pairs(applied) do
				if not inst:IsDescendantOf(game) then
					pcall(undo)
					applied[inst] = nil
				end
			end
			local char = me.Character
			if not char then
				return
			end
			for _, d in ipairs(char:GetDescendants()) do
				if not applied[d] then
					if d:IsA("MeshPart") then
						local data = skin[digits(d.MeshId)]
						if data then
							local ok, undo = pcall(dress, d, data)
							if ok then
								applied[d] = undo
							end
						end
					elseif d:IsA("Trail") and d:FindFirstAncestor("Knife") then
						applied[d] = pinkTrail(d)
					end
				end
			end
		end

		local function restore()
			for inst, undo in pairs(applied) do
				pcall(undo)
				applied[inst] = nil
			end
		end

		-- Candycane effects: EffectUtility paints Anubis moves red and white while your Replication says
		-- AnubisSkin = "Candy". Written on this client only, and put back when the switch goes off.
		local candy = { conns = {} }

		candy.stop = function()
			for _, c in ipairs(candy.conns) do
				c:Disconnect()
			end
			table.clear(candy.conns)
			if candy.folder then
				candy.folder:SetAttribute("AnubisSkin", candy.server)
				candy.folder = nil
			end
		end

		candy.start = function()
			candy.stop()
			local folder = me:FindFirstChild("Replication")
			if not folder then
				warn("[JumpShowdownHub] Replication folder not found; Candycane effects stay off.")
				return
			end
			candy.folder, candy.server = folder, folder:GetAttribute("AnubisSkin")
			local function force()
				local current = folder:GetAttribute("AnubisSkin")
				if current ~= "Candy" then
					candy.server = current
					folder:SetAttribute("AnubisSkin", "Candy")
				end
			end
			candy.conns[1] = track(folder:GetAttributeChangedSignal("AnubisSkin"):Connect(force))
			force()
		end

		CosmeticsTab:CreateSection("Christmas Skins (look is local)")
		addToggle(CosmeticsTab, "Anubis Candycane VFX", "candySkin", function(on)
			if on then
				candy.start()
			else
				candy.stop()
			end
		end)

		-- Candy cane skins: one local look at a time, held in place of the Anubis blade. Everything is built in Handle
		-- space, where the blade runs from z = -4.7 (tip) to z = 0.8 (pommel) and its width is along Y.
		do
			local BIG = "NORMAL skin :)"
			local OFF, CANE, TEXTURED = "Off", "Candy Cane", "Normal Sword (candy texture)"
			local TIP_Z, END_Z = -4.7, 0.8
			local TUBE, HOOK = 0.12, 0.28 -- tube radius and hook radius, studs
			local STRIPE = 0.8 -- one red plus one white stripe, studs
			local SIDES, BAND = 32, 8 -- BAND: faces per stripe; SIDES must be a multiple of 2 * BAND
			local RED, WHITE = Color3.fromRGB(235, 35, 45), Color3.new(1, 1, 1)
			local BLADE = { "Cube.003", "Cube", "Cube.005", "Circle.002" }
			local SHEATH = { "Cube.004", "Circle.001" } -- the holder: MeshParts in character.Sheathe
			local TEX_W, TEX_H = 1024, 256

			local assets = game:GetService("AssetService")
			local pieces, owner = {}, nil -- pieces: { part, weld, source } currently on the sword
			local hidden = {}
			local templates = {} -- [mode] = { { part, offset, source }, ... }
			local building, failed = {}, {}
			local sheathTemplate, sheathOwner
			local sheathPieces = {}

			local function unhide()
				for part in pairs(hidden) do
					part.LocalTransparencyModifier = 0
					hidden[part] = nil
				end
			end

			local function remove()
				for _, piece in ipairs(pieces) do
					piece.part:Destroy()
				end
				table.clear(pieces)
				owner = nil
				for _, piece in ipairs(sheathPieces) do
					piece.part:Destroy()
				end
				table.clear(sheathPieces)
				sheathOwner = nil
				unhide()
			end

			local function finish(part)
				part.Material = Enum.Material.SmoothPlastic
				part.Color = WHITE
				part.CanCollide, part.CanQuery, part.CanTouch = false, false, false
				part.Massless = true
				part.CastShadow = false
				return part
			end

			-- Straight shaft from the tip, then a half circle curling up behind the hand.
			local function path()
				local bend = END_Z - TUBE - HOOK
				local points = {}
				local steps = math.ceil((bend - TIP_Z) / 0.1)
				for i = 0, steps - 1 do
					points[#points + 1] = { Vector3.new(0, 0, TIP_Z + (bend - TIP_Z) * i / steps), Vector3.zAxis }
				end
				for i = 0, 12 do
					local a = math.pi * i / 12
					points[#points + 1] = {
						Vector3.new(0, HOOK - HOOK * math.cos(a), bend + HOOK * math.sin(a)),
						Vector3.new(0, math.sin(a), math.cos(a)),
					}
				end
				return points
			end

			local function buildCane()
				local mesh = assets:CreateEditableMesh()
				local points = path()
				local lo, hi = Vector3.one * math.huge, -Vector3.one * math.huge
				local positions, rings, length = {}, {}, 0
				for i, point in ipairs(points) do
					if i > 1 then
						length = length + (point[1] - points[i - 1][1]).Magnitude
					end
					local side = point[2]:Cross(Vector3.xAxis)
					-- The rings turn with the stripes, so every stripe edge is a mesh edge instead of a staircase.
					local twist = -2 * math.pi * length / (STRIPE * SIDES / (2 * BAND))
					positions[i] = {}
					for j = 0, SIDES - 1 do
						local a = 2 * math.pi * j / SIDES + twist
						local pos = point[1] + (Vector3.xAxis * math.cos(a) + side * math.sin(a)) * TUBE
						positions[i][j] = pos
						lo, hi = lo:Min(pos), hi:Max(pos)
					end
				end
				-- A MeshPart is centred on its bounds, so the vertices are stored around that centre.
				local center = (lo + hi) / 2
				for i = 1, #points do
					rings[i] = {}
					for j = 0, SIDES - 1 do
						rings[i][j] = mesh:AddVertex(positions[i][j] - center)
					end
				end
				local red, white = mesh:AddColor(RED, 1), mesh:AddColor(WHITE, 1)
				local function triangle(a, b, c, color)
					mesh:SetFaceColors(mesh:AddTriangle(a, b, c), { color, color, color })
				end
				for i = 1, #points - 1 do
					for j = 0, SIDES - 1 do
						local k = (j + 1) % SIDES
						local color = math.floor(j / BAND) % 2 == 0 and red or white
						triangle(rings[i][j], rings[i][k], rings[i + 1][k], color)
						triangle(rings[i][j], rings[i + 1][k], rings[i + 1][j], color)
					end
				end
				local first = mesh:AddVertex(points[1][1] - center)
				local last = mesh:AddVertex(points[#points][1] - center)
				for j = 0, SIDES - 1 do
					local k = (j + 1) % SIDES
					triangle(first, rings[1][k], rings[1][j], white)
					triangle(last, rings[#points][j], rings[#points][k], red)
				end
				-- The part reads its geometry from this EditableMesh, so the mesh must not be destroyed.
				local part = finish(assets:CreateMeshPartAsync(Content.fromObject(mesh)))
				part.Name = "JSHubCandyCane"
				return { { part = part, offset = CFrame.new(center) } }
			end

			-- The thick rounded cane from the reference picture, 5x the length of the 5.5-stud cane. Held on the shaft
			-- just above the hook, soft-edged stripes, hemispherical ends.
			local function buildBig()
				local R, BEND_R = 1.55, 4.8 -- tube radius, hook centreline radius
				local SHAFT, GRIP = 19.5, 4.6 -- straight length; hand-to-hook distance
				local PERIOD, SOFT = 4.2, 0.16 -- one red plus one white stripe; edge softness (fraction of PERIOD)
				local AROUND, STEP, CAP = 40, 0.2, 8
				local mesh = assets:CreateEditableMesh()

				local path = {} -- { position, unit tangent }
				local tipZ = GRIP - SHAFT
				local count = math.ceil(SHAFT / STEP)
				for i = 0, count - 1 do
					path[#path + 1] = { Vector3.new(0, 0, tipZ + SHAFT * i / count), Vector3.zAxis }
				end
				local turns = math.ceil(math.pi * BEND_R / STEP)
				for i = 0, turns do
					local a = math.pi * i / turns
					path[#path + 1] = {
						Vector3.new(0, BEND_R - BEND_R * math.cos(a), GRIP + BEND_R * math.sin(a)),
						Vector3.new(0, math.sin(a), math.cos(a)),
					}
				end

				-- { centre, tangent, ring radius, arc length }, including the two rounded ends
				local sections, length = {}, 0
				local first, last = path[1], path[#path]
				for i = 1, CAP - 1 do
					local a = math.pi / 2 * (1 - i / CAP)
					sections[#sections + 1] = { first[1] - first[2] * (R * math.sin(a)), first[2], R * math.cos(a), -R * a }
				end
				for i, point in ipairs(path) do
					if i > 1 then
						length = length + (point[1] - path[i - 1][1]).Magnitude
					end
					sections[#sections + 1] = { point[1], point[2], R, length }
				end
				for i = 1, CAP - 1 do
					local a = math.pi / 2 * (i / CAP)
					sections[#sections + 1] = { last[1] + last[2] * (R * math.sin(a)), last[2], R * math.cos(a), length + R * a }
				end

				local shades = {}
				local function shade(s, j)
					local phase = (s / PERIOD + j / AROUND) % 1
					local amount = math.clamp(0.5 + (0.25 - math.abs(phase - 0.5)) / SOFT, 0, 1)
					local step = math.floor(amount * 24 + 0.5)
					if not shades[step] then
						shades[step] = mesh:AddColor(WHITE:Lerp(RED, step / 24), 1)
					end
					return shades[step]
				end

				local lo, hi = Vector3.one * math.huge, -Vector3.one * math.huge
				local positions = {}
				local function place(pos, s, j)
					lo, hi = lo:Min(pos), hi:Max(pos)
					positions[#positions + 1] = { pos, shade(s, j) }
					return #positions
				end
				local rings = {}
				for i, section in ipairs(sections) do
					local side = section[2]:Cross(Vector3.xAxis)
					rings[i] = {}
					for j = 0, AROUND - 1 do
						local a = 2 * math.pi * j / AROUND
						local pos = section[1] + (Vector3.xAxis * math.cos(a) + side * math.sin(a)) * section[3]
						rings[i][j] = place(pos, section[4], j)
					end
				end
				local nose = place(first[1] - first[2] * R, -R * math.pi / 2, 0)
				local tail = place(last[1] + last[2] * R, length + R * math.pi / 2, 0)

				local center = (lo + hi) / 2
				local ids = {}
				for i, v in ipairs(positions) do
					ids[i] = mesh:AddVertex(v[1] - center)
				end
				local function triangle(a, b, c)
					local face = mesh:AddTriangle(ids[a], ids[b], ids[c])
					mesh:SetFaceColors(face, { positions[a][2], positions[b][2], positions[c][2] })
				end
				for i = 1, #sections - 1 do
					for j = 0, AROUND - 1 do
						local k = (j + 1) % AROUND
						triangle(rings[i][j], rings[i][k], rings[i + 1][k])
						triangle(rings[i][j], rings[i + 1][k], rings[i + 1][j])
					end
				end
				for j = 0, AROUND - 1 do
					local k = (j + 1) % AROUND
					triangle(nose, rings[1][k], rings[1][j])
					triangle(tail, rings[#sections][j], rings[#sections][k])
				end

				-- The part reads its geometry from this EditableMesh, so the mesh must not be destroyed.
				local part = finish(assets:CreateMeshPartAsync(Content.fromObject(mesh)))
				part.Name = "JSHubCandyBig"
				part.Reflectance = 0.04
				return { { part = part, offset = CFrame.new(center) } }
			end

			-- Antialiased diagonal stripes over the box (z0..z1, y0..y1), computed in studs.
			local function paint(z0, z1, y0, y1)
				local pixels = buffer.create(TEX_W * TEX_H * 4)
				local edge = (z1 - z0) / TEX_W * 1.2 -- soft edge width, studs
				for py = 0, TEX_H - 1 do
					local y = y0 + (y1 - y0) * (py + 0.5) / TEX_H
					for px = 0, TEX_W - 1 do
						local z = z0 + (z1 - z0) * (px + 0.5) / TEX_W
						local phase = ((z + y) / STRIPE) % 1
						-- signed distance into the red half of the period
						local d = (0.25 - math.abs(((phase + 0.25) % 1) - 0.5)) * STRIPE / math.sqrt(2)
						local color = WHITE:Lerp(RED, math.clamp(0.5 + d / edge, 0, 1))
						local at = (py * TEX_W + px) * 4
						buffer.writeu8(pixels, at, math.floor(color.R * 255 + 0.5))
						buffer.writeu8(pixels, at + 1, math.floor(color.G * 255 + 0.5))
						buffer.writeu8(pixels, at + 2, math.floor(color.B * 255 + 0.5))
						buffer.writeu8(pixels, at + 3, 255)
					end
				end
				local size = Vector2.new(TEX_W, TEX_H)
				local result = assets:CreateEditableImage({ Size = size })
				result:WritePixelsBuffer(Vector2.zero, size, pixels)
				return result
			end

			-- The game's own meshes, with new planar UVs so one stripe texture runs across all of a model's parts.
			-- Stripes are laid over the model's longest (length) and second longest (width) axes in handle space.
			local function buildTextured(model, handle, names)
				local loaded = {}
				local low, high = Vector3.one * math.huge, -Vector3.one * math.huge
				for _, name in ipairs(names) do
					local source = model:FindFirstChild(name)
					if not source or not source:IsA("MeshPart") then
						error("part missing: " .. name)
					end
					local mesh = assets:CreateEditableMeshAsync(Content.fromUri(source.MeshId), { FixedSize = false })
					local verts = mesh:GetVertices()
					local lo, hi = Vector3.one * math.huge, -Vector3.one * math.huge
					for _, v in ipairs(verts) do
						local p = mesh:GetPosition(v)
						lo, hi = lo:Min(p), hi:Max(p)
					end
					local center, extent = (lo + hi) / 2, hi - lo
					local scale = source.Size / extent
					local offset = handle.CFrame:ToObjectSpace(source.CFrame)
					local points = {}
					for _, v in ipairs(verts) do
						local p = offset * ((mesh:GetPosition(v) - center) * scale)
						points[v] = p
						low, high = low:Min(p), high:Max(p)
					end
					loaded[#loaded + 1] = { name = name, mesh = mesh, points = points, offset = offset, size = source.Size }
				end
				local span = high - low
				local axes = { "X", "Y", "Z" }
				table.sort(axes, function(m, n)
					return span[m] > span[n]
				end)
				local long, wide = axes[1], axes[2]
				local image = paint(low[long], high[long], low[wide], high[wide])
				local list = {}
				for _, item in ipairs(loaded) do
					local mesh = item.mesh
					local white = mesh:AddColor(WHITE, 1)
					local uvs = {}
					for v, p in pairs(item.points) do
						uvs[v] = mesh:AddUV(Vector2.new((p[long] - low[long]) / span[long], (p[wide] - low[wide]) / span[wide]))
					end
					for _, face in ipairs(mesh:GetFaces()) do
						local v = mesh:GetFaceVertices(face)
						mesh:SetFaceUVs(face, { uvs[v[1]], uvs[v[2]], uvs[v[3]] })
						mesh:SetFaceColors(face, { white, white, white })
					end
					local part = finish(assets:CreateMeshPartAsync(Content.fromObject(mesh)))
					part.Name = "JSHubCandyBlade"
					part.Size = item.size
					part.TextureContent = Content.fromObject(image)
					list[#list + 1] = { part = part, offset = item.offset, source = item.name }
				end
				return list
			end

			local function build(mode, sword, handle)
				if building[mode] or failed[mode] then
					return
				end
				building[mode] = true
				task.spawn(function()
					local builders = { [CANE] = buildCane, [TEXTURED] = buildTextured, [BIG] = buildBig }
					local ok, result = pcall(builders[mode], sword, handle, BLADE)
					building[mode] = nil
					if ok then
						templates[mode] = result
					else
						failed[mode] = true -- retried when the skin is picked again
						warn("[JumpShowdownHub] " .. mode .. " failed to build: " .. tostring(result))
					end
				end)
			end

			-- Puts one set of skin parts on a model, welded to its handle.
			local function attach(list, model, handle, into)
				for _, template in ipairs(list) do
					local part = template.part:Clone()
					part.CFrame = handle.CFrame * template.offset
					local weld = Instance.new("Weld")
					weld.Part0, weld.Part1, weld.C0 = handle, part, template.offset
					weld.Parent = part
					part.Parent = model
					into[#into + 1] = { part = part, source = template.source }
				end
			end

			-- The holder only gets the texture, and only with the normal sword skin.
			local function updateSheath(char)
				local sheath = char and char:FindFirstChild("Sheathe")
				local handle = sheath and sheath:FindFirstChild("SheatheHandle")
				if not handle then
					return
				end
				if not sheathTemplate then
					if building.sheath or failed.sheath then
						return
					end
					building.sheath = true
					task.spawn(function()
						local ok, result = pcall(buildTextured, sheath, handle, SHEATH)
						building.sheath = nil
						if ok then
							sheathTemplate = result
						else
							failed.sheath = true
							warn("[JumpShowdownHub] Holder texture failed to build: " .. tostring(result))
						end
					end)
					return
				end
				if sheathOwner ~= handle or not sheathPieces[1] or sheathPieces[1].part.Parent ~= sheath then
					for _, piece in ipairs(sheathPieces) do
						piece.part:Destroy()
					end
					table.clear(sheathPieces)
					sheathOwner = handle
					attach(sheathTemplate, sheath, handle, sheathPieces)
				end
				for _, piece in ipairs(sheathPieces) do
					local source = sheath:FindFirstChild(piece.source)
					if source then
						source.LocalTransparencyModifier = 1
						hidden[source] = true
						piece.part.Transparency = source.Transparency
					end
				end
			end

			local function update()
				local mode = state.candyMode
				if mode == OFF then
					return
				end
				local char = me.Character
				if mode == TEXTURED then
					updateSheath(char)
				end
				local sword = char and char:FindFirstChild("Anubis")
				local handle = sword and sword:FindFirstChild("Handle")
				if not handle then
					for _, piece in ipairs(pieces) do
						piece.part:Destroy()
					end
					table.clear(pieces)
					owner = nil
					return
				end
				if not templates[mode] then
					build(mode, sword, handle)
					return
				end
				if owner ~= handle or not pieces[1] or pieces[1].part.Parent ~= sword then
					for _, piece in ipairs(pieces) do
						piece.part:Destroy()
					end
					table.clear(pieces)
					owner = handle
					attach(templates[mode], sword, handle, pieces)
				end
				local blade
				for _, name in ipairs(BLADE) do
					local part = sword:FindFirstChild(name)
					if part then
						blade = blade or part
						part.LocalTransparencyModifier = 1
						hidden[part] = true
					end
				end
				-- Follows the sword, so the skin disappears whenever the game hides the blade.
				for _, piece in ipairs(pieces) do
					local source = piece.source and sword:FindFirstChild(piece.source) or blade
					piece.part.Transparency = source and source.Transparency or 0
				end
			end

			addDropdown(CosmeticsTab, "Candy cane skin", "candyMode", { OFF, CANE, TEXTURED, BIG }, false, function()
				remove()
				table.clear(failed)
			end)
			track(RunService.PreRender:Connect(update))
			HOOK_UNDO[#HOOK_UNDO + 1] = remove
		end

		addToggle(CosmeticsTab, "Pink Chara skin", "pinkChara", function(on)
			if on then
				apply()
			else
				restore()
			end
		end)

		local nextApply = 0
		track(RunService.Heartbeat:Connect(function()
			local now = os.clock()
			if state.pinkChara and now >= nextApply then
				nextApply = now + 0.25
				apply()
			end
		end))
		HOOK_UNDO[#HOOK_UNDO + 1] = function()
			candy.stop()
			restore()
		end
	end)()

	----- Emotes (local): every emote in ReplicatedStorage.Animations.Emotes, played by this client -----
	;(function()
		local Players = game:GetService("Players")
		local RS = game:GetService("ReplicatedStorage")
		local RunService = game:GetService("RunService")
		local SoundService = game:GetService("SoundService")
		local UIS = game:GetService("UserInputService")
		local Http = game:GetService("HttpService")
		local me = Players.LocalPlayer
		local Anims = RS:WaitForChild("Animations"):WaitForChild("Emotes")
		local VFX = RS.Modules.Player.Replication.VFX.Emotes
		local DATA_FILE = "JumpShowdownEmoteMotion.json"
		local PAL_HAIR = "63690008" -- the bacon hair; asset name checked with GetProductInfo

		state.emoteName = ""
		state.emoteLocal = true
		state.emoteCancel = true
		state.emoteCutscene = true
		state.emotePartner = "Random friend"
		state.emoteRate = 1
		-- Measured on a real emote in place version 11161: walking is multiplied by 0.02 (16 -> 0.32), and
		-- "Boneyard March" also pushes the character forward at 10 studs/s. Other auto-movement is learned by watching.
		local SLOW = 0.02
		-- Erased, Boombox and FEEL LIKE A MONSTER come from the movement learner's saved file (place version 11161).
		local AUTO_MOVE = { ["Boneyard March"] = { x = 0, z = -10 }, Erased = { x = 0, z = -28 },
			Boombox = { x = 0, z = 16 }, ["FEEL LIKE A MONSTER"] = { x = -0.1, z = -16 } }
		-- Paired clips carry their own offsets, so the partner normally shares your CFrame. These pairs would overlap
		-- there; the game places them server-side, so these positions are estimates.
		local FACING = CFrame.new(0, 0, -3) * CFrame.Angles(0, math.pi, 0)
		local BESIDE = CFrame.new(4, 0, 0)
		local PLACEMENT = { UNO = FACING, ["Rock Paper Scissors"] = FACING, Handshake = FACING, Hug = FACING, Emperor = BESIDE, ["Get Jiggy"] = BESIDE,
			["Jitter Bugging"] = BESIDE, Mesmerizer = BESIDE, ["The Moon"] = BESIDE, ["Those Who Know"] = BESIDE,
			-- Their clips put both torsos on the same spot (or there is no partner clip).
			Shadowbox = CFrame.new(0, 0, -4) * CFrame.Angles(0, math.pi, 0), ["Yuta Drag"] = FACING }
		local ACTION = { [Enum.AnimationPriority.Action] = true, [Enum.AnimationPriority.Action2] = true,
			[Enum.AnimationPriority.Action3] = true, [Enum.AnimationPriority.Action4] = true }

		-- Emotes whose VFX Start takes more than the character. Read from each module's Start in place version 11161.
		local VICTIM = { ["Combat Gods"] = true, ["Lets Talk"] = true, Conquest = true,
			["Enuma Elish"] = true, ["I Got This"] = true, ["Judgement Cut End"] = true, Overdrive = true,
			["Projection Sorcery"] = true, ["The Final Showdown"] = true, ["Final Matchup"] = true }
		-- These modules build their own extra characters, so no dummy is spawned for them.
		local OWN_RIGS = { ["Hermit Purple"] = true, ["Link Click"] = true }
		local SOUND_ALIAS = { ["Do Tha Thing"] = "Do The Thing" }

		local names, emoteOfAnim = {}, {}
		for _, c in ipairs(Anims:GetChildren()) do
			names[#names + 1] = c.Name
			for _, d in ipairs(c:IsA("Animation") and { c } or c:GetDescendants()) do
				if d:IsA("Animation") and d.Name ~= "Camera" then
					emoteOfAnim[d.AnimationId] = c.Name
				end
			end
		end
		table.sort(names, function(a, b)
			return a:lower() < b:lower()
		end)

		local learned, props = {}, {}
		if readfile and isfile and isfile(DATA_FILE) then
			local ok, data = pcall(function()
				return Http:JSONDecode(readfile(DATA_FILE))
			end)
			if ok and type(data) == "table" then
				learned = data
			end
		end

		local session, token, loading = nil, 0, false
		local emoteSfx = {} -- cut / allow, filled in by the cutscene SFX block
		-- Seconds of near-silence at the start of the Scenario audio (PlaybackLoudness, place version 11161).
		local SCENARIO_LEAD_IN = 0.35

		local function parts(char)
			local hum = char and char:FindFirstChildOfClass("Humanoid")
			local root = char and char:FindFirstChild("HumanoidRootPart")
			local animator = hum and hum:FindFirstChildOfClass("Animator")
			return hum, root, animator
		end

		local function anim(folder, path)
			local node = folder
			for piece in path:gmatch("[^/]+") do
				node = node and node:FindFirstChild(piece)
			end
			return node and node:IsA("Animation") and node or nil
		end

		local function first(folder, list)
			for _, p in ipairs(list) do
				local a = anim(folder, p)
				if a then
					return a
				end
			end
		end

		-- Emotes where "User" / "Victim" belong to the cutscene's own copies and travel up to 877 studs from the
		-- root: played on your real body they drag your torso across the map. These are the clips for the real
		-- characters. "seconds" ends an emote whose body clip loops.
		local BODY_CLIPS = {
			-- Windup first; the slap fight is what your real bodies do once the cutscene has started. The cutscene
			-- begins at 1.76 s (StartMain) and its black screen at 34.8 s of the User clip; the game's cleanup runs
			-- only when the emote stops, so "once" ends it there even with Cancelable off (place version 11161).
			["The Final Showdown"] = { user = "WindupUser", userLoop = "Bicker/Player1", partner = "WindupVictim",
				partnerLoop = "Bicker/Player2", seconds = 45, once = true }, -- fallback; see BlackScreen in start()
			["Final Matchup"] = { user = "Start", partner = "Start", loop = true, seconds = 83.3 },
			["Link Click"] = { user = "Start" },
			["My World"] = { user = "Start" },
			["Hermit Purple"] = { user = "Start" },
		}
		PLACEMENT["Final Matchup"] = BESIDE

		-- Which animations the user plays and which each partner plays.
		local function plan(name)
			local e = Anims:FindFirstChild(name)
			if not e then
				return nil
			end
			if e:IsA("Animation") then
				return { user = { intro = e }, partners = {} }
			end
			local user
			if name == "Piggy Back" then
				user = { intro = anim(e, "AcceptedUser"), loop = anim(e, "LoopUser") }
			elseif name == "Hug" then
				user = { intro = anim(e, "InitUser"), loop = anim(e, "UserLoop") }
			else
				user = {
					intro = first(e, { "User", "Start", "Guy", "Start2" }),
					loop = first(e, { "Loop", "Idle", "Loop1", "Idle1", "StandIdle" }),
				}
			end
			if not user.intro then
				user.intro, user.loop = user.loop, nil
			end
			local partners = {}
			if not OWN_RIGS[name] then
				for _, spec in ipairs({
					{ "Friend", "FriendLoop" }, { "Victim" }, { "Duo", "DuoLoop" }, { "AcceptedFriend", "LoopFriend" },
					{ "InitTarget", "TargetLoop" }, { "Girl" }, { "Left", "Left Loop" }, { "Right", "Right Loop" },
					{ "Friend1" }, { "Friend2" }, { "Friend3" }, { "Friend4" },
				}) do
					local intro, loop = anim(e, spec[1]), spec[2] and anim(e, spec[2]) or nil
					if intro or loop then
						partners[#partners + 1] = { intro = intro or loop, loop = intro and loop or nil }
					end
				end
			end
			if name == "Shadowbox" then
				partners = { { intro = anim(e, "Start"), loop = anim(e, "Idle") } }
			end
			if name == "UNO" then
				partners = { { intro = anim(e, "Idle") } }
			elseif name == "Rock Paper Scissors" then
				partners = { { intro = anim(e, "Start") } }
			end
			if VICTIM[name] and #partners == 0 then
				partners[1] = {}
			end
			-- Join-in emotes: "Start" is the waiting pose. Once a partner joins, both switch to their role and the
			-- "Collab" sound starts. Which of Guy / Girl the starter gets is an assumption.
			local waiting = anim(e, "Start")
			local guy, girl, duo = anim(e, "Guy"), anim(e, "Girl"), anim(e, "Duo")
			if waiting and guy and girl then
				user, partners = { intro = guy }, { { intro = girl } }
			elseif waiting and duo then
				user, partners = { intro = duo }, { { intro = duo } }
			elseif name ~= "Handshake" then
				waiting = nil
			end
			local body = BODY_CLIPS[name]
			if body then
				local mine = anim(e, body.user)
				if mine then
					user = { intro = mine, loop = body.userLoop and anim(e, body.userLoop) or body.loop and mine or nil }
				end
				local theirs = body.partner and anim(e, body.partner)
				if theirs then
					partners = { { intro = theirs,
						loop = body.partnerLoop and anim(e, body.partnerLoop) or body.loop and theirs or nil } }
				end
			end
			return { user = user, partners = partners, folder = e, waiting = waiting,
				seconds = body and body.seconds, once = body and body.once, ownBody = body ~= nil }
		end

		----- Partner: a random friend, a bacon, or a grey blocky rig -----
		local friends, templates = nil, {}
		local function friendList()
			if friends then
				return friends
			end
			local list = {}
			local ok = pcall(function()
				local pages = Players:GetFriendsAsync(me.UserId)
				while true do
					for _, f in ipairs(pages:GetCurrentPage()) do
						list[#list + 1] = f
					end
					if pages.IsFinished then
						break
					end
					pages:AdvanceToNextPageAsync()
				end
			end)
			if ok then
				friends = list
			end
			return list
		end

		local function plainDescription(grey)
			local d = Instance.new("HumanoidDescription")
			local skin = grey and Color3.fromRGB(163, 162, 165) or Color3.fromRGB(234, 184, 146)
			d.HeadColor, d.LeftArmColor, d.RightArmColor = skin, skin, skin
			d.TorsoColor = grey and skin or Color3.fromRGB(13, 105, 172)
			d.LeftLegColor = grey and skin or Color3.fromRGB(39, 70, 45)
			d.RightLegColor = d.LeftLegColor
			if not grey then
				d.HairAccessory = PAL_HAIR
			end
			return d
		end

		local nextFriend -- rolled ahead of time so its model is ready when an emote starts

		local function partnerTemplate(key, choice, userId)
			if not templates[key] then
				local ok, model = pcall(function()
					local desc = userId and Players:GetHumanoidDescriptionFromUserId(userId)
						or plainDescription(choice == "Grey blocky")
					return Players:CreateHumanoidModelFromDescription(desc, Enum.HumanoidRigType.R6)
				end)
				if not ok then
					warn("[JumpShowdownHub] partner model: " .. tostring(model))
					return nil
				end
				local animate = model:FindFirstChild("Animate")
				if animate then
					animate:Destroy()
				end
				templates[key] = model
			end
			return templates[key]
		end

		local function warmPartner()
			local choice = state.emotePartner
			if choice == "Random friend" then
				local list = friendList()
				if #list > 0 then
					nextFriend = nextFriend or list[math.random(#list)]
					partnerTemplate(nextFriend.Id, choice, nextFriend.Id)
					return
				end
				choice = "Bacon"
			end
			partnerTemplate(choice, choice, nil)
		end

		local function buildPartner()
			local choice, key, label, userId = state.emotePartner, nil, nil, nil
			if choice == "Random friend" then
				local list = friendList()
				if #list > 0 then
					local f = nextFriend or list[math.random(#list)]
					nextFriend = nil
					key, label, userId = f.Id, f.DisplayName or f.Username, f.Id
				else
					choice = "Bacon"
				end
			end
			key = key or choice
			label = label or choice
			if not partnerTemplate(key, choice, userId) then
				return nil
			end
			task.spawn(warmPartner)
			local model = templates[key]:Clone()
			model.Name = label
			for _, p in ipairs(model:GetDescendants()) do
				if p:IsA("BasePart") then
					p.CanCollide, p.CanTouch, p.CanQuery, p.Massless = false, false, false, true
				end
			end
			model.HumanoidRootPart.Anchored = true
			return model, userId
		end

		----- Shadow rig: fully local playback. The pose is written to Motor6D.Transform, which never replicates. -----
		local function buildShadow(char)
			local wm = Instance.new("WorldModel")
			wm.Name = "JSHubEmoteShadow"
			local model = Instance.new("Model")
			local rig, pairsList = {}, {}
			for _, n in ipairs({ "HumanoidRootPart", "Torso", "Head", "Left Arm", "Right Arm", "Left Leg", "Right Leg" }) do
				local p = Instance.new("Part")
				p.Name, p.Size, p.Transparency = n, Vector3.one, 1
				p.CanCollide, p.CanTouch, p.CanQuery = false, false, false
				p.Anchored = n == "HumanoidRootPart"
				p.Parent = model
				rig[n] = p
			end
			for _, parentName in ipairs({ "HumanoidRootPart", "Torso" }) do
				local real = char:FindFirstChild(parentName)
				for _, j in ipairs(real and real:GetChildren() or {}) do
					if j:IsA("Motor6D") and j.Part0 and j.Part1 and rig[j.Part0.Name] and rig[j.Part1.Name] then
						local m = Instance.new("Motor6D")
						m.Name, m.C0, m.C1 = j.Name, j.C0, j.C1
						m.Part0, m.Part1 = rig[j.Part0.Name], rig[j.Part1.Name]
						m.Parent = rig[parentName]
						pairsList[#pairsList + 1] = { j, m }
					end
				end
			end
			local controller = Instance.new("AnimationController")
			local animator = Instance.new("Animator")
			animator.Parent = controller
			controller.Parent = model
			model.Parent = wm
			wm.Parent = workspace.CurrentCamera
			return wm, animator, pairsList
		end

		-- VFX modules add their own Motor6Ds to the character (rocks, wings, camera). With the pose playing on the
		-- shadow rig those joints need a twin there, or they stay frozen in their rest pose on your body.
		local function followRigJoints(s, char)
			local twin, pending = {}, {} -- real part -> shadow part, joints still to mirror
			for _, pair in ipairs(s.pairs) do
				twin[pair[1].Part0], twin[pair[1].Part1] = pair[2].Part0, pair[2].Part1
			end
			local model = s.shadow:FindFirstChildOfClass("Model")
			local function selfAnimated(motor)
				local node = motor.Parent
				while node and node ~= char do
					if node:FindFirstChildOfClass("AnimationController") or node:FindFirstChildOfClass("Humanoid") then
						return true
					end
					node = node.Parent
				end
				return false
			end
			s.conns[#s.conns + 1] = char.DescendantAdded:Connect(function(d)
				if d:IsA("Motor6D") then
					pending[d] = true
				end
			end)
			-- Runs before the pose copy below, which connects after this one.
			s.conns[#s.conns + 1] = RunService.PreSimulation:Connect(function()
				local progressed = true
				while progressed do -- chains: a joint can hang off a part another new joint adds
					progressed = false
					for motor in pairs(pending) do
						local p0, p1 = motor.Part0, motor.Part1
						if not motor:IsDescendantOf(char) or selfAnimated(motor) then
							pending[motor] = nil
						elseif p0 and p1 and twin[p0] then
							pending[motor] = nil
							progressed = true
							if not twin[p1] then
								local part = Instance.new("Part")
								part.Name, part.Size, part.Transparency = p1.Name, Vector3.one, 1
								part.CanCollide, part.CanTouch, part.CanQuery, part.Massless = false, false, false, true
								local m = Instance.new("Motor6D")
								m.Name, m.C0, m.C1 = motor.Name, motor.C0, motor.C1
								m.Part0, m.Part1 = twin[p0], part
								part.Parent = model
								m.Parent = twin[p0]
								twin[p1] = part
								s.pairs[#s.pairs + 1] = { motor, m }
							end
						end
					end
				end
			end)
		end

		----- Sound and body props -----
		local function playSound(name, char, job)
			local folder = RS:FindFirstChild("Emotes")
			local template = folder and folder:FindFirstChild(SOUND_ALIAS[name] or name)
			if template and template:IsA("Folder") then
				if template:GetAttribute("Randomise") then
					-- The server's real odds are not visible to the client, so every variant is equally likely.
					local variants = {}
					for _, child in ipairs(template:GetChildren()) do
						if child:IsA("Sound") then
							variants[#variants + 1] = child
						end
					end
					template = #variants > 0 and variants[math.random(#variants)] or nil
				else
					-- Not random: join-in sound, else the solo one ("IT'S YOU!?", "The Cruler").
					template = template:FindFirstChild("Collab") or template:FindFirstChild("Vocal")
						or template:FindFirstChild("Passive")
				end
			end
			local torso = char:FindFirstChild("Torso")
			if not (template and template:IsA("Sound") and torso) then
				return false
			end
			local s = template:Clone()
			s.Looped = not template:GetAttribute("DontLoop")
			s.SoundGroup = SoundService:FindFirstChild("Emotes")
			if name == "Scenario" then
				s:SetAttribute("JSHubVoice", true)
				track(s.DidLoop:Connect(function()
					s.TimePosition = SCENARIO_LEAD_IN
				end))
			end
			s.Parent = torso
			s:Play()
			if name == "Scenario" then
				s.TimePosition = SCENARIO_LEAD_IN
			end
			job[#job + 1] = s
			return s
		end

		local function addProps(name, char, job)
			local stored = props[name]
			if not stored then
				return
			end
			local holder = stored:Clone()
			for _, j in ipairs(holder:GetDescendants()) do
				for _, side in ipairs({ "Part0", "Part1" }) do
					local limb = j:GetAttribute("JS" .. side)
					if limb then
						j[side] = char:FindFirstChild(limb)
					end
				end
				if j:IsA("BasePart") then
					j.CanCollide, j.CanTouch, j.CanQuery, j.Massless, j.Anchored = false, false, false, true, false
				end
			end
			holder.Parent = char
			job[#job + 1] = holder
		end

		-- Copies what the server added to a character for an emote. Cloning the whole character keeps joint
		-- references consistent; joints that point at limbs are stored by limb name.
		local function captureProps(name, char, baseline)
			-- What the VFX module builds itself (rocks, wings, auras) must not be saved, or a replay doubles it.
			local module, fromModule = VFX:FindFirstChild(name), {}
			for _, d in ipairs(module and module:GetDescendants() or {}) do
				fromModule[d.ClassName .. "/" .. d.Name] = true
			end
			local marked = {}
			for _, d in ipairs(char:GetDescendants()) do
				if not baseline[d] and not fromModule[d.ClassName .. "/" .. d.Name] and (d:IsA("BasePart") or d:IsA("Model") or d:IsA("Accessory")
					or d:IsA("JointInstance") or d:IsA("ParticleEmitter") or d:IsA("Trail") or d:IsA("Beam"))
					and not d:FindFirstAncestorOfClass("Tool")
					and d.Name ~= "JSHubAura" and not d:FindFirstAncestor("JSHubAura")
					and d.Name ~= "JSHubProp" and not d:FindFirstAncestor("JSHubProp") then
					d:SetAttribute("JSNew", true)
					marked[#marked + 1] = d
				end
			end
			if #marked == 0 then
				return
			end
			local was = char.Archivable
			char.Archivable = true
			local copy = char:Clone()
			char.Archivable = was
			for _, d in ipairs(marked) do
				d:SetAttribute("JSNew", nil)
			end
			if not copy then
				return
			end
			local roots = {}
			for _, d in ipairs(copy:GetDescendants()) do
				if d:GetAttribute("JSNew") then
					local p, nested = d.Parent, false
					while p and p ~= copy do
						nested = nested or p:GetAttribute("JSNew") == true
						p = p.Parent
					end
					if not nested then
						roots[#roots + 1] = d
					end
				end
			end
			local holder = Instance.new("Folder")
			holder.Name = "JSHubEmoteProps"
			for _, r in ipairs(roots) do
				r.Parent = holder
			end
			for _, j in ipairs(holder:GetDescendants()) do
				if j:IsA("JointInstance") or j:IsA("WeldConstraint") then
					for _, side in ipairs({ "Part0", "Part1" }) do
						local part = j[side]
						if part and not part:IsDescendantOf(holder) then
							j:SetAttribute("JS" .. side, part.Name)
							j[side] = nil
						end
					end
				end
			end
			copy:Destroy()
			props[name] = holder
		end

		----- Preload: an effect whose texture or clip is still downloading shows late or not at all -----
		local preloaded = {}

		local function preloadEmote(name)
			if preloaded[name] then
				return
			end
			local list = {}
			local function add(source)
				if source then
					list[#list + 1] = source
					for _, d in ipairs(source:GetDescendants()) do
						list[#list + 1] = d
					end
				end
			end
			add(VFX:FindFirstChild(name))
			add(Anims:FindFirstChild(name))
			add(RS:FindFirstChild("Emotes") and RS.Emotes:FindFirstChild(SOUND_ALIAS[name] or name))
			local ok = pcall(function()
				game:GetService("ContentProvider"):PreloadAsync(list)
				-- Particle, beam and trail textures can still appear late on their first draw. Draw each one once,
				-- as an almost invisible 1px image, so it is decoded before the effect needs it.
				local gui, labels, seen = Instance.new("ScreenGui"), {}, {}
				gui.Name, gui.ResetOnSpawn, gui.DisplayOrder = "JSHubTextureWarm", false, -1000
				for _, d in ipairs(list) do
					if d:IsA("ParticleEmitter") or d:IsA("Beam") or d:IsA("Trail") or d:IsA("Decal") then
						local url = d.Texture
						if url ~= "" and not seen[url] then
							seen[url] = true
							local label = Instance.new("ImageLabel")
							label.Size, label.BackgroundTransparency = UDim2.fromOffset(1, 1), 1
							label.ImageTransparency, label.Image = 0.99, url
							label.Parent = gui
							labels[#labels + 1] = label
						end
					end
				end
				if #labels > 0 then
					gui.Parent = PlayerGui
					pcall(function()
						game:GetService("ContentProvider"):PreloadAsync(labels)
					end)
					for _ = 1, 5 do
						task.wait()
					end
				end
				gui:Destroy()
			end)
			preloaded[name] = ok or nil
		end

		-- Partner clips without a loop keep their last pose until the emote ends. Otherwise a partner whose clip is
		-- shorter than yours (Combat Gods: 131 s against 140 s) snaps back to standing.
		local function holdEnds(s, dt)
			for t in pairs(s.hold) do
				if t.Length > 0 and not t.Looped then
					local margin = math.max(0.05, state.emoteRate * dt * 2)
					if not s.held[t] and t.IsPlaying and t.TimePosition >= t.Length - margin then
						s.held[t] = true
						t:AdjustSpeed(0)
					elseif not t.IsPlaying and s.started[t] then
						-- A frame hitch let it run out: put it back on the last pose.
						s.held[t] = true
						t:Play(0)
						t:AdjustSpeed(0)
						t.TimePosition = t.Length - 0.02
					end
					s.started[t] = s.started[t] or t.IsPlaying or nil
				end
			end
		end

		----- Stop / start -----
		local function killCutscene()
			local ok, shared_ = pcall(require, RS.Modules.Player.Replication.Global.RunCameraRig.shared)
			if ok and shared_.CurrentRunner then
				pcall(shared_.CurrentRunner)
				shared_.CurrentRunner = nil
			end
		end

		----- Hit effects: the M1 module picks a handler from "EmoteHitEffect" tags on the attacker's character -----
		local function applyHitEffect(name, char)
			if name ~= "Chainsaw Heart" and name ~= "Thunder Goddess" then
				return
			end
			local ok, err = pcall(function()
				local replication = RS.Modules.Player.Replication
				local handlers = require(replication.VFX.Global.M1.CustomEmoteHits)
				-- The game ships a handler for Thunder Goddess only. Chainsaw Heart has the blood and spark
				-- attachments in its Assets (unused by the emote itself) but no handler, so this one is added.
				if name == "Chainsaw Heart" and not handlers[name] then
					local effects = require(replication.EffectUtility)
					local assets = VFX["Chainsaw Heart"].Assets
					local handler = { Hit = function(hit)
						hit.playDefaultSound()
						effects.EmitEffects(assets.root["1"], hit.victimRootPart)
						effects.EmitEffects(assets.leftarm.Main, hit.victimRootPart)
					end }
					handlers[name] = handler
					HOOK_UNDO[#HOOK_UNDO + 1] = function()
						if handlers[name] == handler then
							handlers[name] = nil
						end
					end
				end
				local old = char:FindFirstChild("JSHubHitEffect")
				if old then
					old:Destroy()
				end
				-- Stays until you respawn or use the other hit-effect emote.
				local tag = require(RS.Modules.Shared.Game.EmoteHitStack).Push({ name = "JSHubHitEffect", effect = name, model = char })
				HOOK_UNDO[#HOOK_UNDO + 1] = function()
					tag:Destroy()
				end
			end)
			if not ok then
				warn("[JumpShowdownHub] hit effect " .. name .. ": " .. tostring(err))
			end
		end

		----- Chainsaw Heart: the game welds the module's chainsaw onto you and hands it to the VFX -----
		local wornChainsaw

		local function removeChainsaw()
			if wornChainsaw then
				wornChainsaw:Destroy()
				wornChainsaw = nil
			end
		end
		HOOK_UNDO[#HOOK_UNDO + 1] = removeChainsaw

		local function wearChainsaw(char)
			local module = VFX:FindFirstChild("Chainsaw Heart")
			local template = module and module:FindFirstChild("Chainsaw")
			if not template then
				warn("[JumpShowdownHub] Chainsaw Heart: chainsaw model not found")
				return nil
			end
			local model = template:Clone()
			model.Name = "JSHubChainsaw"
			for _, limbName in ipairs({ "Head", "Left Arm", "Right Arm" }) do
				local piece, limb = model:FindFirstChild(limbName), char:FindFirstChild(limbName)
				local weld = piece and piece:FindFirstChild("Weld")
				if not (weld and limb) then
					warn("[JumpShowdownHub] Chainsaw Heart: cannot weld " .. limbName)
					model:Destroy()
					return nil
				end
				weld.Part0 = limb
			end
			for _, d in ipairs(model:GetDescendants()) do
				if d:IsA("BasePart") then
					d.CanCollide, d.CanTouch, d.CanQuery, d.Massless, d.Anchored = false, false, false, true, false
				end
			end
			model.Parent = char
			wornChainsaw = model
			return model
		end

		-- One private copy of each VFX module is kept for the whole session, so what a module remembers between
		-- uses (Climax Jumping's follower and music) can still be cleaned up later.
		local warped = {} -- emote name -> { mod, s = the session the copy follows }

		local function cleanLingering(name)
			local rec = warped[name]
			if not rec then
				return
			end
			for _, fn in pairs(rec.mod) do
				if type(fn) == "function" and not iscclosure(fn) then
					for _, v in pairs(debug.getupvalues(fn)) do
						pcall(function()
							-- a Job instance, not the Job class (which has "new")
							if type(v) == "table" and rawget(v, "new") == nil and type(v.Task) == "function"
								and type(v.Clean) == "function" then
								v:Clean()
							end
						end)
					end
				end
			end
		end
		HOOK_UNDO[#HOOK_UNDO + 1] = function()
			for name in pairs(warped) do
				cleanLingering(name)
			end
		end

		-- Modules hide your body and accessories and do not always undo it after a cancel.
		local function saveLooks(char)
			local looks = {}
			for _, d in ipairs(char:GetDescendants()) do
				if d:IsA("BasePart") then
					looks[d] = { d.Transparency, d.LocalTransparencyModifier }
				elseif d:IsA("Decal") then
					looks[d] = { d.Transparency }
				end
			end
			return looks
		end

		local function restoreLooks(looks)
			for d, v in pairs(looks) do
				if d.Parent then
					d.Transparency = v[1]
					if v[2] then
						d.LocalTransparencyModifier = v[2]
					end
				end
			end
		end

		local retimed = setmetatable({}, { __mode = "k" }) -- effect -> its own delay attributes, restored on stop

		local function restoreTimings()
			for inst, saved in pairs(retimed) do
				for key, value in pairs(saved) do
					pcall(inst.SetAttribute, inst, key, value)
				end
			end
			table.clear(retimed)
		end

		----- After-effects: what you keep wearing once an emote has finished -----
		-- These modules ship the models but never use them (checked in place version 11161), so the server must
		-- add them. When it does, and that it lasts until respawn, are assumptions.
		local AURA = {
			from = {
				["Black Hole Spell"] = "Parts/Aura", ["Climax Jumping"] = "Parts/Aura",
				["Heian Awakening"] = "Parts/Aura", ["Hermit Purple"] = "Parts/Aura", ["Link Click"] = "Parts/Aura",
				["My World"] = "Parts/Aura", ["Promised Ring"] = "Parts/Aura", ["Thunder Goddess"] = "Parts/Aura",
				["Love Train"] = "Aura", Vollstandig = "Parts/Wings",
			},
			-- First sound once, then the second one for as long as the aura is worn (assumed order).
			music = { ["Promised Ring"] = { "start", "loop" } },
		}

		function AURA.remove()
			if AURA.worn then
				AURA.worn:Destroy()
				AURA.worn = nil
			end
		end
		HOOK_UNDO[#HOOK_UNDO + 1] = AURA.remove

		local function looseParts(part)
			part.Anchored, part.CanCollide, part.CanTouch, part.CanQuery, part.Massless = false, false, false, false, true
		end

		local function weldTo(part, limb)
			looseParts(part)
			part.CFrame = limb.CFrame
			local weld = Instance.new("Weld")
			weld.Name, weld.Part0, weld.Part1, weld.Parent = "JSHubWeld", limb, part, part
		end

		function AURA.playMusic(name, module, holder)
			local order = AURA.music[name]
			if not order then
				return
			end
			local function play(soundName)
				local template = module:FindFirstChild(soundName)
				if not (template and template:IsA("Sound") and holder.Parent) then
					return nil
				end
				local sound = template:Clone()
				sound.SoundGroup = SoundService:FindFirstChild("Emotes")
				sound.Parent = holder
				sound:Play()
				return sound
			end
			local intro = play(order[1])
			if intro then
				intro.Ended:Once(function()
					play(order[2])
				end)
			end
		end

		function AURA.give(name, char)
			local path, module = AURA.from[name], VFX:FindFirstChild(name)
			local torso = char and char:FindFirstChild("Torso")
			if not (path and module and torso) then
				return
			end
			if AURA.worn and AURA.worn.Parent == char and AURA.worn:GetAttribute("Emote") == name then
				return
			end
			local template = module
			for piece in path:gmatch("[^/]+") do
				template = template and template:FindFirstChild(piece)
			end
			if not template then
				warn("[JumpShowdownHub] " .. name .. ": after-effect " .. path .. " not found")
				return
			end
			AURA.remove()
			local model = Instance.new("Model")
			model.Name = "JSHubAura"
			model:SetAttribute("Emote", name)
			local copy = template:Clone()
			local holder -- the part that carries loose emitters and the music
			if copy:IsA("BasePart") then -- My World: one torso-sized part
				weldTo(copy, torso)
				copy.Parent, holder = model, copy
			elseif name == "Vollstandig" then -- wings: a MeshPart on the model's own Motor6D
				local joint = copy:FindFirstChild("Wings")
				if not (joint and joint:IsA("Motor6D")) then
					copy:Destroy()
					model:Destroy()
					warn("[JumpShowdownHub] Vollstandig: wing joint not found")
					return
				end
				for _, d in ipairs(copy:GetDescendants()) do
					if d:IsA("BasePart") then
						looseParts(d)
					end
				end
				joint.Part0 = torso
				copy.Parent = model
			else
				-- Parts named after limbs; a Folder of bare emitters (Love Train) goes on the torso.
				for _, child in ipairs(copy:GetChildren()) do
					local limb = child:IsA("BasePart") and char:FindFirstChild(child.Name)
					if limb then
						weldTo(child, limb)
						child.Parent = model
						if child.Name == "Torso" then
							holder = child
						end
					end
				end
				if not holder then
					holder = Instance.new("Part")
					holder.Name, holder.Size, holder.Transparency = "Torso", torso.Size, 1
					weldTo(holder, torso)
					holder.Parent = model
				end
				for _, child in ipairs(copy:GetChildren()) do
					if child:IsA("Attachment") or child:IsA("ParticleEmitter") then
						child.Parent = holder
					end
				end
				copy:Destroy()
			end
			model.Parent = char
			AURA.worn = model
			if holder then
				AURA.playMusic(name, module, holder)
			end
		end

		-- natural: the animation played to its end, so the effect sounds are left to finish.
		local function stop(natural)
			token += 1
			loading = false
			local s = session
			if not s then
				return
			end
			session = nil
			if natural == true then
				AURA.give(s.name, me.Character)
			end
			for _, c in ipairs(s.conns) do
				c:Disconnect()
			end
			for _, t in ipairs(s.tracks) do
				pcall(function()
					t:Stop(0.1)
					-- Destroyed later: the VFX module cleans up on this track's Stopped event.
					task.delay(1, t.Destroy, t)
				end)
			end
			for i = #s.job, 1, -1 do
				pcall(function()
					s.job[i]:Destroy()
				end)
			end
			if s.shadow then
				s.shadow:Destroy()
				for _, p in ipairs(s.pairs) do
					p[1].Transform = CFrame.identity
				end
			end
			if s.root then
				s.root.Anchored = s.wasAnchored
			end
			if s.slowed then
				-- The same multiply / divide the game's TimesSpeed and DivideSpeed use, so running stays consistent.
				s.slowed.SpeedMultiplier /= SLOW
				if s.hum.Parent then
					s.hum.WalkSpeed /= SLOW
				end
			end
			if s.cutsceneSet then
				killCutscene()
				me:SetAttribute("Cutscenes", s.oldCutscenes)
				workspace.CurrentCamera.CameraType = Enum.CameraType.Custom
			end
			HUB_ENV.JSEmoteCutscene, HUB_ENV.JSEmoteBusy = nil, nil
			task.delay(1, function() -- after the module's own cleanup
				if not session then
					restoreTimings()
				end
			end)
			restoreLooks(s.looks)
			task.delay(0.3, function() -- again, after the module's own cleanup has run
				if not session then
					restoreLooks(s.looks)
				end
			end)
			if natural ~= true then
				removeChainsaw() -- a finished emote leaves it on until the next emote or respawn
				for sound in pairs(s.sounds) do
					pcall(function()
						sound:Stop()
						sound:Destroy()
					end)
				end
				if emoteSfx.cut and me.Character then
					emoteSfx.cut(me.Character, s.name)
				end
				-- Also remove what earlier uses of this emote left behind. Delayed, because the module's own
				-- cleanup runs when the track's Stopped event arrives and would bring the follower back.
				task.delay(0.2, function()
					if not (session and session.name == s.name) then
						cleanLingering(s.name)
					end
				end)
			end
		end

		-- Plays intro, then the looping animation if there is one.
		local function playChain(s, animator, set, priority)
			if not set.intro then
				return nil
			end
			local t = animator:LoadAnimation(set.intro)
			t.Priority = priority
			s.tracks[#s.tracks + 1] = t
			s.mine[t] = true
			t:Play(0.1)
			if animator ~= s.userAnimator and not set.loop then
				s.hold[t] = true
			end
			if set.loop then
				local l = animator:LoadAnimation(set.loop)
				l.Priority, l.Looped = priority, true
				s.tracks[#s.tracks + 1] = l
				s.mine[l] = true
				t.Looped = false
				s.conns[#s.conns + 1] = t.Stopped:Connect(function()
					if session == s then
						l:Play(0.1)
						s.main[animator] = l
					end
				end)
			end
			s.main[animator] = t
			return t
		end

		-- A real-Animator track at near zero weight: the game's VFX modules find it and follow its markers.
		local function ghost(s, animator, animation)
			local t = animator:LoadAnimation(animation)
			t.Priority = Enum.AnimationPriority.Action4
			s.tracks[#s.tracks + 1] = t
			s.ghosts[#s.ghosts + 1] = t
			s.mine[t] = true
			t:Play(0, 0.001)
			return t
		end

		local function runShadowbox(s, partnerAnimator)
			local module = VFX:FindFirstChild("Shadowbox")
			local template = module and module:FindFirstChild("ShadowboxUI")
			local folder = Anims.Shadowbox
			if not template then
				return
			end
			local gui = template:Clone()
			gui.Name = "JSHubShadowbox"
			gui.Enabled = true
			gui.Parent = PlayerGui
			s.job[#s.job + 1] = gui
			local dirs, leading, busy, score = { "Up", "Down", "Left", "Right" }, true, false, 0
			local function move(animator, role, dir)
				local a = anim(folder, role .. "/" .. dir)
				if a then
					local t = animator:LoadAnimation(a)
					t.Priority, t.Looped = Enum.AnimationPriority.Action4, false
					s.tracks[#s.tracks + 1] = t
					s.mine[t] = true
					t:Play(0.05)
				end
			end
			for _, button in ipairs(gui.Holder:GetChildren()) do
				if button:IsA("ImageButton") and table.find(dirs, button.Name) then
					button.Visible = true
					-- Our own handler: the game's would fire Remotes.Emotes.ChooseDirection at the server.
					s.conns[#s.conns + 1] = button.MouseButton1Click:Connect(function()
						if busy or session ~= s then
							return
						end
						busy = true
						local mine, theirs = button.Name, dirs[math.random(4)]
						move(s.userAnimator, leading and "Leader" or "Follower", mine)
						if partnerAnimator then
							move(partnerAnimator, leading and "Follower" or "Leader", theirs)
						end
						if mine == theirs then
							score += leading and 1 or -1
							Rayfield:Notify({ Title = "Shadowbox", Duration = 2,
								Content = ("%s hit, score %+d"):format(leading and "You" or "Friend", score) })
						else
							leading = not leading
							Rayfield:Notify({ Title = "Shadowbox", Duration = 2,
								Content = "Miss, " .. (leading and "you lead" or "friend leads") })
						end
						task.delay(0.8, function()
							busy = false
						end)
					end)
				end
			end
		end

		----- Cutscene speed: the private module copy runs on a clock scaled by the slider -----
		local function buildWarped(rec, module)
			local copy = module:Clone()
			copy.Parent = module.Parent -- some modules require a sibling by relative path (Black Hole Spell)
			local ok, mod = pcall(require, copy)
			copy.Parent = nil
			if not ok or type(mod) ~= "table" then
				return nil
			end
			local TweenService = game:GetService("TweenService")
			local function rate()
				return session == rec.s and state.emoteRate or 1 -- after a stop, pending cleanup runs at normal speed
			end
			local function divisor()
				return math.max(rate(), 0.05) -- for durations handed to code that cannot be paused
			end
			local function wait_(duration)
				local left, spent = duration or 0, 0
				repeat
					local dt = task.wait()
					left -= dt * rate()
					spent += dt
				until left <= 0
				return spent
			end
			local timers = setmetatable({
				wait = wait_,
				delay = function(duration, fn, ...)
					return task.spawn(function(...)
						wait_(duration)
						fn(...)
					end, ...)
				end,
			}, { __index = task })
			local swap = {}
			swap[TweenService] = {
				Create = function(_, inst, info, goal)
					local r = divisor()
					return TweenService:Create(inst, TweenInfo.new(info.Time / r, info.EasingStyle,
						info.EasingDirection, info.RepeatCount, info.Reverses, info.DelayTime / r), goal)
				end,
				GetValue = function(_, ...)
					return TweenService:GetValue(...)
				end,
			}
			-- Modules add up per-frame delta times, so every frame signal hands them a scaled one.
			local function signal(name, dtIndex)
				local real = RunService[name]
				local function scaled(fn)
					return function(...)
						local args = table.pack(...)
						if type(args[dtIndex]) == "number" then
							args[dtIndex] *= rate()
						end
						return fn(table.unpack(args, 1, args.n))
					end
				end
				return {
					Connect = function(_, fn)
						return real:Connect(scaled(fn))
					end,
					Once = function(_, fn)
						return real:Once(scaled(fn))
					end,
					Wait = function()
						local args = table.pack(real:Wait())
						if type(args[dtIndex]) == "number" then
							args[dtIndex] *= rate()
						end
						return table.unpack(args, 1, args.n)
					end,
				}
			end
			local signals = {}
			for name, dtIndex in pairs({ Heartbeat = 1, PreSimulation = 1, PostSimulation = 1, PreRender = 1,
				RenderStepped = 1, PreAnimation = 1, Stepped = 2 }) do
				signals[name] = signal(name, dtIndex)
			end
			swap[RunService] = setmetatable(signals, { __index = function(_, key)
				local v = RunService[key]
				if type(v) == "function" then
					return function(_, ...)
						return v(RunService, ...)
					end
				end
				return v
			end })
			local Debris = game:GetService("Debris")
			swap[Debris] = {
				AddItem = function(_, inst, lifetime)
					Debris:AddItem(inst, (lifetime or 10) / divisor())
				end,
			}

			-- The helpers below keep their own clocks, so each gets a scaled stand-in.
			local function helper(path, build)
				local node = RS.Modules
				for piece in path:gmatch("[^/]+") do
					node = node and node:FindFirstChild(piece)
				end
				local okReq, real = pcall(require, node)
				if okReq and real then
					swap[real] = build(real)
				else
					warn("[JumpShowdownHub] " .. path .. " not found; it will not follow the speed slider")
				end
			end
			local function frameClock(step) -- step(seconds on the scaled clock) returns true when finished
				local elapsed, conn = 0, nil
				conn = RunService.PreRender:Connect(function(dt)
					elapsed += dt * rate()
					if step(elapsed) then
						conn:Disconnect()
					end
				end)
				return conn
			end
			helper("Player/Replication/Global/Yuki_FOV", function(real)
				local function animate(frames, keep, offset, exitTime)
					real.Immune = true
					offset = offset or 0
					local camera, conn, done, paused = workspace.CurrentCamera, nil, false, false
					local function clean()
						if done then
							return
						end
						done = true
						conn:Disconnect()
						real.Immune = false
						if not keep then
							real.Tween(70, { (exitTime or 0.5) / divisor(), Enum.EasingStyle.Quart,
								Enum.EasingDirection.Out })
						end
					end
					camera.FieldOfView = (frames[0] or 0) + offset
					conn = frameClock(function(elapsed)
						local frame = math.ceil(elapsed * 60)
						if frame >= #frames then
							clean()
							return true
						end
						if not paused and frames[frame] then
							camera.FieldOfView = frames[frame] + offset
						end
					end)
					return clean, function(value)
						paused = value
					end
				end
				return setmetatable({
					AnimateWithMoonFile = function(file, ...)
						return animate(require(file), ...)
					end,
					AnimateWithMoonFileTable = animate,
				}, { __index = real })
			end)
			helper("Player/Replication/Global/MoonUtil", function(real)
				return setmetatable({
					AnimateValueWithMoonFileTable = function(inst, property, data, keep, offset, fps, restore)
						local last = 0
						for key in pairs(data) do
							if type(key) == "number" and key > last then
								last = key
							end
						end
						local conn = frameClock(function(elapsed)
							local frame = math.floor(elapsed * (fps or 60))
							local value = data[math.min(frame, last)]
							if value ~= nil then
								pcall(function()
									inst[property] = type(value) == "number" and value + (offset or 0) or value
								end)
							end
							return frame >= last
						end)
						return function()
							conn:Disconnect()
							if not keep and restore ~= nil then
								inst[property] = restore
							end
						end
					end,
				}, { __index = real })
			end)
			local function screenEffect(real)
				return function(options, ...)
					local r, o = divisor(), table.clone(options or {})
					o.LifeTime = (o.LifeTime or 0.3) / r
					for _, key in ipairs({ "TweenIn", "TweenOut" }) do
						if o[key] then
							local t = table.clone(o[key])
							t[1] /= r
							o[key] = t
						end
					end
					return real(o, ...)
				end
			end
			helper("Player/Replication/Global/ColorCorrection", screenEffect)
			helper("Player/Replication/Global/Vignette2", screenEffect)
			helper("TekrinnDialogue", function(real)
				return setmetatable({
					Speak = function(speaker, config, style, duration, ...)
						local r, c = divisor(), table.clone(config or {})
						if c.TypeSpeed then
							c.TypeSpeed /= r
						end
						return real.Speak(speaker, c, style, duration and duration / r, ...)
					end,
				}, { __index = real })
			end)

			helper("Player/Replication/EffectUtility", function(real)
				local TIMINGS = { "EmitDelay", "EmitDuration", "EnableDuration" }
				local function retime(effect)
					if typeof(effect) ~= "Instance" then
						return
					end
					local r = divisor()
					local list = effect:GetDescendants()
					list[#list + 1] = effect
					for _, d in ipairs(list) do
						local saved = retimed[d]
						if not saved and r ~= 1 then
							saved = {}
							for _, key in ipairs(TIMINGS) do
								local v = d:GetAttribute(key)
								if type(v) == "number" then
									saved[key] = v
								end
							end
							retimed[d] = next(saved) and saved or nil
						end
						for key, base in pairs(saved or {}) do
							d:SetAttribute(key, base / r)
						end
					end
				end
				local function prepared(fn)
					return function(effect, ...)
						retime(effect)
						return fn(effect, ...)
					end
				end
				local function wrap(source, names)
					local replaced = {}
					for _, name in ipairs(names) do
						if type(source[name]) == "function" then
							replaced[name] = prepared(source[name])
						end
					end
					return setmetatable(replaced, { __index = source })
				end
				local proxy = wrap(real, { "Emit", "EmitAttachment", "EmitEffects", "EmitEffectsOnBasePart",
					"CloneAndEmit", "CloneAndToggle", "Toggle", "ArcEmit" })
				rawset(proxy, "ToggleForTime", function(effect, seconds, ...)
					retime(effect)
					return real.ToggleForTime(effect, seconds / divisor(), ...)
				end)
				if real.Arc then
					local arc = wrap(real.Arc, { "EmitAttachment", "CloneAndEmit" })
					rawset(arc, "ToggleAttachment", function(effect, on, seconds)
						return real.Arc.ToggleAttachment(effect, on, seconds and seconds / divisor())
					end)
					rawset(proxy, "Arc", arc)
				end
				if real.Forge then
					rawset(proxy, "Forge", wrap(real.Forge, { "emit" }))
				end
				return proxy
			end)

			local seen = {}
			-- Declared before patch: the environments it builds read both of these.
			local scaledClock, clockWorkspace
			local function patch(fn, source)
				local from = not seen[fn] and not iscclosure(fn) and debug.info(fn, "s")
				-- the module itself, or a child module of its private copy (MeshEmit and the like)
				if not from or (from ~= source and from:sub(1, #source + 1) ~= source .. ".") then
					return
				end
				seen[fn] = true
				setfenv(fn, setmetatable({ task = timers, wait = wait_, delay = timers.delay, workspace = clockWorkspace,
					tick = function()
						return scaledClock("tick", tick())
					end,
					os = setmetatable({ clock = function()
						return scaledClock("os", os.clock())
					end }, { __index = os }) },
					{ __index = getfenv(fn) }))
				for i, value in pairs(debug.getupvalues(fn)) do
					if swap[value] then
						debug.setupvalue(fn, i, swap[value])
					elseif type(value) == "function" then
						patch(value, source)
					end
				end
			end
			-- Link Click places every scene and the ending by server time, so it gets a clock that runs at the
			-- slider speed. Only this module: the stand-in cannot be used as a Parent the way workspace can.
			if module.Name == "Link Click" or module.Name == "My World" then
				clockWorkspace = setmetatable({
					GetServerTimeNow = function()
						local real = workspace:GetServerTimeNow()
						rec.clock = (rec.clock or real) + (real - (rec.real or real)) * rate()
						rec.real = real
						return rec.clock
					end,
				}, { __index = function(_, key)
					local v = workspace[key]
					if type(v) == "function" then
						return function(_, ...)
							return v(workspace, ...)
						end
					end
					return v
				end })
			end
			local clocks = {}
			function scaledClock(key, real)
				local c = clocks[key]
				if not c then
					c = { value = real, real = real }
					clocks[key] = c
				end
				c.value += (real - c.real) * rate()
				c.real = real
				return c.value
			end
			local patched, err = pcall(function()
				for _, fn in pairs(mod) do
					if type(fn) == "function" then
						patch(fn, debug.info(fn, "s"))
					end
				end
			end)
			if not patched then
				warn("[JumpShowdownHub] cutscene timers could not be scaled for " .. module.Name .. ": " .. tostring(err))
			end
			return mod
		end

		local function warpedModule(s, module)
			local rec = warped[module.Name]
			if rec then
				rec.s = s
				rec.real = workspace:GetServerTimeNow() -- restart the scaled clock at the real time
				rec.clock = rec.real
				return rec.mod
			end
			rec = { s = s }
			rec.mod = buildWarped(rec, module)
			if rec.mod then
				warped[module.Name] = rec
			end
			return rec.mod
		end

		-- Camera, rig and particle playback that the module spawns follows the slider too.
		local function followCutscene(s, module)
			local textures, animators, emitters, tracks = {}, { [s.realAnimator] = true }, {}, {}
			for _, d in ipairs(module:GetDescendants()) do
				if d:IsA("ParticleEmitter") then
					textures[d.Texture] = true
				end
			end
			s.conns[#s.conns + 1] = workspace.DescendantAdded:Connect(function(d)
				local models = workspace:FindFirstChild("Models")
				local someoneElse = models and d:IsDescendantOf(models)
					and not (me.Character and d:IsDescendantOf(me.Character))
				if d:IsA("Animator") and not someoneElse then
					animators[d] = true
				elseif d:IsA("ParticleEmitter") and textures[d.Texture] then
					emitters[d] = { base = d.TimeScale }
				end
			end)
			s.conns[#s.conns + 1] = RunService.Heartbeat:Connect(function()
				local rate = state.emoteRate
				local own = {}
				for _, t in ipairs(s.tracks) do
					own[t] = true -- applyRate already handles these
				end
				for animator in pairs(animators) do
					if animator.Parent then
						for _, t in ipairs(animator:GetPlayingAnimationTracks()) do
							local mineWalk = animator == s.realAnimator and (s.before[t] or not ACTION[t.Priority])
							if not own[t] and not mineWalk then
								local v = tracks[t]
								if not v or math.abs(t.Speed - v.set) > 0.001 then
									v = { base = t.Speed }
									tracks[t] = v
								end
								v.set = v.base * rate
								t:AdjustSpeed(v.set)
							end
						end
					end
				end
				for emitter, v in pairs(emitters) do
					if v.set and math.abs(emitter.TimeScale - v.set) > 0.001 then
						v.base = emitter.TimeScale -- the module changed it (slow-motion moments)
					end
					v.set = math.min(v.base * rate, 1) -- Roblox caps particle time at 1x
					emitter.TimeScale = v.set
				end
			end)
		end

		local function runVfx(name, char, partner, friendId)
			local module = VFX:FindFirstChild(name)
			if not module or name == "Shadowbox" then
				return
			end
			local ok, mod = true, session and type(setfenv) == "function" and warpedModule(session, module)
			if mod then
				followCutscene(session, module)
			else
				ok, mod = pcall(require, module)
			end
			if not ok or type(mod) ~= "table" then
				warn("[JumpShowdownHub] emote VFX " .. name .. ": " .. tostring(mod))
				return
			end
			if mod.FAH and session then
				local track_ = session.ghosts[1] or session.main[session.realAnimator]
				if track_ then
					session.conns[#session.conns + 1] = track_:GetMarkerReachedSignal("FAH"):Connect(function()
						mod.FAH(char)
					end)
				end
			end
			local fn = mod.Start or mod.OnStart or mod.Add or mod.MONSTER
			if not fn then
				return
			end
			local undo = mod.Remove or mod.End or mod.Stop
			if undo and session then
				session.job[#session.job + 1] = { Destroy = function()
					undo(char)
				end }
			end
			local args = { char }
			if name == "Equivalent Exchange" and session then
				local handle = Instance.new("Folder")
				handle.Name = "JSHubVfxHandle"
				handle.Parent = char
				session.job[#session.job + 1] = handle
				args = { handle }
			end
			local ids = {}
			local list = friendList()
			for i = 1, math.min(4, #list) do
				ids[i] = list[i].Id
			end
			if #ids == 0 then
				ids[1] = me.UserId
			end
			if name == "Chainsaw Heart" then
				args = { char, partner } -- partner is the welded chainsaw here
			elseif name == "Final Matchup" then
				-- The server normally names three extra players; without them the module errors and spawns none.
				local cast, first = {}, #list > 0 and math.random(#list) or 0
				for i, role in ipairs({ "Nagi", "Isagi", "Barou" }) do
					local f = list[(first + i - 2) % math.max(#list, 1) + 1]
					cast[role] = { Id = f and f.Id or me.UserId, Username = f and f.Username or role }
				end
				args = { char, partner, cast }
			elseif VICTIM[name] then
				args = { char, partner }
			elseif name == "Link Click" or name == "My World" then
				args = { char, workspace:GetServerTimeNow() }
			elseif name == "By The Nine" then
				args = { char, Anims[name].AnimationId }
			elseif name == "Climax Jumping" or name == "Spiderverse" then
				args = { char, { Id = friendId or ids[1] } }
			elseif name == "Hermit Purple" then
				args = { char, ids }
			elseif name == "Mic Up" then
				args = { me, char }
			end
			task.spawn(function()
				local okRun, err = pcall(fn, table.unpack(args, 1, 3))
				if not okRun then
					warn("[JumpShowdownHub] emote VFX " .. name .. ": " .. tostring(err))
				end
			end)
		end

		local BLOCKED_STATES = { "Ragdolled", "Stunned", "NoEmote" }
		local CANCEL_KEYS = { [Enum.KeyCode.F] = true, [Enum.KeyCode.Q] = true, [Enum.KeyCode.One] = true,
			[Enum.KeyCode.Two] = true, [Enum.KeyCode.Three] = true, [Enum.KeyCode.Four] = true }

		local function interrupted(s)
			if state.emoteCancel then
				if s.hum.Health < s.health or s.hum.PlatformStand then
					return "hit / ragdolled"
				end
				s.health = s.hum.Health
				local combat = getCombat()
				for _, n in ipairs(BLOCKED_STATES) do
					local ok, on = pcall(function()
						return combat and combat:GetState(n)
					end)
					if ok and on then
						return n
					end
				end
				-- Attacks (including M1 swings), dashes, blocking, hit reactions and real emotes all start an Action track.
				for _, t in ipairs(s.realAnimator:GetPlayingAnimationTracks()) do
					local a = t.Animation
					if a and not s.mine[t] and not s.before[t] and ACTION[t.Priority]
						and t.WeightTarget > 0.01 and emoteOfAnim[a.AnimationId] ~= s.name then
						return "another action"
					end
				end
			end
		end

		-- Sounds the VFX module creates are recognised by the ids it ships with, then follow the speed slider.
		local function followVfxSounds(s, name)
			local module = VFX:FindFirstChild(name)
			if not module then
				return
			end
			local ids = {}
			for _, d in ipairs(module:GetDescendants()) do
				if d:IsA("Sound") then
					ids[d.SoundId] = true
				end
			end
			for _, root in ipairs({ workspace, SoundService, PlayerGui }) do
				s.conns[#s.conns + 1] = root.DescendantAdded:Connect(function(d)
					if d:IsA("Sound") and ids[d.SoundId] and not s.sounds[d] then
						s.sounds[d] = d.PlaybackSpeed
					end
				end)
			end
		end

		local function applyRate(s)
			local rate = state.emoteRate
			for _, t in ipairs(s.tracks) do
				if t.IsPlaying and not s.held[t] and math.abs(t.Speed - rate) > 0.001 then
					t:AdjustSpeed(rate)
				end
			end
			for sound, base in pairs(s.sounds) do
				sound.PlaybackSpeed = base * rate -- pitch follows
			end
		end

		-- Cutscenes that outlast the body animation: seconds (at 1x) before the emote may end.
		local MODULE_END = { ["Link Click"] = 47.2 }

		-- These modules ship a sound they never play; in a real emote the server starts it.
		local MODULE_SFX = { ["Chainsaw Heart"] = "SFX", ["Love Train"] = "SFX", ["Promised Ring"] = "SFX" }

		local function playModuleSfx(s, name, char)
			local module = MODULE_SFX[name] and VFX:FindFirstChild(name)
			local template = module and module:FindFirstChild(MODULE_SFX[name])
			local torso = char:FindFirstChild("Torso")
			if not (template and torso) then
				return
			end
			local sound = template:Clone()
			sound.SoundGroup = SoundService:FindFirstChild(template:GetAttribute("SoundGroup") or "Emotes")
			s.sounds[sound] = sound.PlaybackSpeed
			sound.PlaybackSpeed *= state.emoteRate
			sound.Parent = torso
			sound.Ended:Once(function()
				sound:Destroy()
			end)
			sound:Play()
		end

		-- Climax Jumping: the server welds this prop to you (the Start clip animates HumanoidRootPart > Main).
		local function wearClimaxProp(char, root, job)
			local module = VFX:FindFirstChild("Climax Jumping")
			local folder = module and module:FindFirstChild("Parts")
			local template = folder and folder:FindFirstChild("jimpeestuff")
			local model = template and template:Clone()
			local joint = model and model:FindFirstChild("M6D")
			if not joint then
				warn("[JumpShowdownHub] Climax Jumping: jimpeestuff prop not found")
				return
			end
			for _, d in ipairs(model:GetDescendants()) do
				if d:IsA("BasePart") then
					d.CanCollide, d.CanTouch, d.CanQuery, d.Massless, d.Anchored = false, false, false, true, false
				end
			end
			joint.Part0 = root
			model.Parent = char
			job[#job + 1] = model
		end

		-- Love Train waits for a stand named D4C and Heian Awakening looks for Kamutoke: the server adds both.
		-- Where they attach (root to root, right arm) is an assumption; compare with a real emote.
		local function wearEmoteProp(name, char, root, job)
			local module = VFX:FindFirstChild(name)
			if name == "Love Train" and not char:FindFirstChild("D4C") then
				local template = module and module:FindFirstChild("Stand")
				local model = template and template:Clone()
				local standRoot = model and model:FindFirstChild("HumanoidRootPart")
				if not standRoot then
					warn("[JumpShowdownHub] Love Train: stand model not found")
					return
				end
				model.Name = "D4C"
				for _, d in ipairs(model:GetDescendants()) do
					if d:IsA("BasePart") then
						d.CanCollide, d.CanTouch, d.CanQuery, d.Massless, d.Anchored = false, false, false, true, false
					end
				end
				standRoot.CFrame = root.CFrame
				local weld = Instance.new("Weld")
				weld.Part0, weld.Part1, weld.Parent = root, standRoot, standRoot
				model.Parent = char
				job[#job + 1] = model
			elseif name == "Heian Awakening" and not char:FindFirstChild("Kamutoke", true) then
				local folder = module and module:FindFirstChild("Parts")
				local template = folder and folder:FindFirstChild("Kamutoke")
				local arm = char:FindFirstChild("Right Arm")
				local model = template and template:Clone()
				local joint = model and model:FindFirstChild("M6D", true)
				if not (joint and arm) then
					warn("[JumpShowdownHub] Heian Awakening: Kamutoke prop not found")
					return
				end
				for _, d in ipairs(model:GetDescendants()) do
					if d:IsA("BasePart") then
						d.CanCollide, d.CanTouch, d.CanQuery, d.Massless, d.Anchored = false, false, false, true, false
					end
				end
				joint.Part0 = arm
				model.Parent = char
				job[#job + 1] = model
			end
		end

		----- Props the clips animate but no module builds: the server welds them, so build them from game assets -----
		local PROP = { hands = {} }

		-- side -> the name this emote's clips give that hand's root part (nil side: no articulated hand)
		function PROP.handNames(name)
			if PROP.hands[name] then
				return PROP.hands[name]
			end
			local found, complete, emote = {}, true, Anims:FindFirstChild(name)
			local list = not emote and {} or emote:IsA("Animation") and { emote } or emote:GetDescendants()
			for _, a in ipairs(list) do
				if a:IsA("Animation") and a.Name ~= "Camera" then
					local ok, clip = pcall(function()
						return game:GetService("AnimationClipProvider"):GetAnimationClipAsync(a.AnimationId)
					end)
					complete = complete and ok
					for _, pose in ipairs(ok and clip:GetDescendants() or {}) do
						local side = pose.Name == "Hand.L" and "Left" or pose.Name == "Hand.R" and "Right"
						local rootPose = side and pose:IsA("Pose") and pose.Parent
						if rootPose and rootPose:IsA("Pose") and rootPose.Name ~= side .. " Arm" then
							found[side] = rootPose.Name
						end
					end
				end
			end
			if complete then
				PROP.hands[name] = found
			end
			return found
		end

		local function wrapProp(char, job)
			local model = Instance.new("Model")
			model.Name = "JSHubProp"
			job[#job + 1] = model
			return model
		end

		local function looseAll(inst)
			local list = inst:GetDescendants()
			list[#list + 1] = inst
			for _, d in ipairs(list) do
				if d:IsA("BasePart") then
					d.Anchored, d.CanCollide, d.CanTouch, d.CanQuery, d.Massless = false, false, false, false, true
				end
			end
		end

		-- Promised Ring's hand rigs, on either character. Its own module builds them for itself.
		function PROP.giveHands(char, names, job)
			local module = VFX:FindFirstChild("Promised Ring")
			local parts = module and module:FindFirstChild("Parts")
			for side, rootName in pairs(names) do
				local template = parts and parts:FindFirstChild(side .. "Hand")
				local arm = char:FindFirstChild(side .. " Arm")
				local hand = template and arm and template:Clone()
				local weld = hand and hand:FindFirstChild("Weld")
				if weld and weld.Part1 then
					looseAll(hand)
					for _, d in ipairs(hand:GetChildren()) do
						if d:IsA("BasePart") then
							d.Color = arm.Color
						end
					end
					weld.Part1.Name = rootName
					weld.Part0 = arm
					local model = wrapProp(char, job)
					hand.Parent = model
					model.Parent = char
				else
					warn("[JumpShowdownHub] " .. side .. " hand model not found")
				end
			end
		end

		-- Promised Ring's module welds its hands with the root still called "left" / "right".
		function PROP.renameHands(s, char, names)
			local function rename(child)
				local side = child.Name == "LeftHand" and "Left" or child.Name == "RightHand" and "Right"
				local weld = side and child:FindFirstChild("Weld")
				if weld and weld.Part1 and names[side] then
					weld.Part1.Name = names[side]
				end
			end
			s.conns[#s.conns + 1] = char.ChildAdded:Connect(rename)
		end

		function PROP.wear(s, name, char, root)
			local torso, leftArm = char:FindFirstChild("Torso"), char:FindFirstChild("Left Arm")
			local module = VFX:FindFirstChild(name == "Motivated" and "Judgement Cut End" or name)
			local parts = module and module:FindFirstChild("Parts")
			if not (parts and torso and leftArm) then
				return
			end
			if name == "Vollstandig" then
				local template = parts:FindFirstChild("Quincy cross")
				local cross = template and template:Clone()
				local joint = cross and cross:FindFirstChild("Quincy cross")
				if joint then
					looseAll(cross)
					joint.Part0 = leftArm
					local model = wrapProp(char, s.job)
					cross.Parent = model
					model.Parent = char
				end
			elseif name == "Motivated" then
				-- Judgement Cut End's sword: same part names as this clip animates. A stand-in, not confirmed.
				local template = parts:FindFirstChild("Sword")
				local sword = template and template:Clone()
				if sword and sword:FindFirstChild("SwordGrip") and sword:FindFirstChild("SheatheGrip") then
					looseAll(sword)
					sword.SwordGrip.Part0, sword.SheatheGrip.Part0 = root, root
					local model = wrapProp(char, s.job)
					sword.Parent = model
					model.Parent = char
				end
			elseif name == "Heian Awakening" then -- the second pair of arms, with their own two clips
				local template = parts:FindFirstChild("HeianEmoteArms")
				local arms = template and template:Clone()
				local join = arms and arms:FindFirstChild("Torso") and arms.Torso:FindFirstChild("Join")
				local controller = arms and arms:FindFirstChildOfClass("AnimationController")
				local animator = controller and controller:FindFirstChildOfClass("Animator")
				local intro, loop = arms and arms:FindFirstChild("Arms"), arms and arms:FindFirstChild("Loop")
				if not (join and animator and intro and loop) then
					warn("[JumpShowdownHub] Heian Awakening: extra arms not found")
					return
				end
				looseAll(arms)
				local shirt = char:FindFirstChildOfClass("Shirt")
				for _, d in ipairs(arms:GetDescendants()) do
					if d:IsA("BasePart") and (d.Name == "Left Arm" or d.Name == "Right Arm") then
						d.Color = leftArm.Color
					elseif d:IsA("Decal") and shirt then
						d.Texture = shirt.ShirtTemplate
					end
				end
				join.Part0 = torso
				arms.Name = "JSHubProp"
				arms.Parent = char
				s.job[#s.job + 1] = arms
				local first, after = animator:LoadAnimation(intro), animator:LoadAnimation(loop)
				first.Looped, after.Looped = false, true
				first.Priority, after.Priority = Enum.AnimationPriority.Action, Enum.AnimationPriority.Action
				s.tracks[#s.tracks + 1] = first
				s.tracks[#s.tracks + 1] = after
				s.conns[#s.conns + 1] = first.Stopped:Connect(function()
					if session == s then
						after:Play(0.1)
					end
				end)
				first:Play(0.1)
			end
		end

		----- Games the server normally runs: every outcome is picked here with equal chance -----
		local function runGame(s, name, char, partner, partnerAnimator)
			local folder, module = Anims:FindFirstChild(name), VFX:FindFirstChild(name)
			local okReq, mod = pcall(require, module)
			if not (folder and okReq and partner) then
				warn("[JumpShowdownHub] " .. name .. ": animations, module or opponent missing")
				return
			end
			s.game = true -- the game ends the emote itself, not the first clip that finishes
			local function pause(seconds) -- false once this emote is over
				task.wait(seconds / math.max(state.emoteRate, 0.05))
				return session == s
			end
			local function move(animator, clip)
				local a = animator and anim(folder, clip)
				if not a then
					return
				end
				local t = animator:LoadAnimation(a)
				t.Priority, t.Looped = Enum.AnimationPriority.Action4, false
				s.tracks[#s.tracks + 1] = t
				s.mine[t] = true
				t:Play(0.1)
				return t
			end

			task.spawn(function()
				if name == "Rock Paper Scissors" then
					if not pause(1.5) then
						return
					end
					-- Assumed clip order: 1 rock, 2 paper, 3 scissors. Swap the clips here if the hands disagree.
					local mine, theirs = math.random(3), math.random(3)
					for _, t in ipairs(s.tracks) do
						t:Stop(0.1)
					end
					move(s.userAnimator, tostring(mine))
					move(partnerAnimator, tostring(theirs))
					if not pause(0.5) then
						return
					end
					if mine ~= theirs then
						local won = (mine - theirs) % 3 == 1
						pcall(mod.Result, won and char or partner, won and partner or char)
					end
					if pause(2) then
						stop(true)
					end
					return
				end

				-- UNO: each turn is draw, place or win, one in three each. The card pile is an invisible stand-in.
				local root = char:FindFirstChild("HumanoidRootPart")
				local function pile(side)
					local part = Instance.new("Part")
					part.Name, part.Size, part.Transparency = "JSHubUnoPile", Vector3.new(1, 0.2, 1.4), 1
					part.Anchored, part.CanCollide, part.CanTouch, part.CanQuery = true, false, false, false
					part.CFrame = root.CFrame * CFrame.new(side, -1, -1.5)
					part.Parent = workspace
					s.job[#s.job + 1] = part
					return part
				end
				local deck = { TopDeck = pile(-0.7), DrawPile = pile(0.7) }
				local turns = { { char, s.userAnimator }, { partner, partnerAnimator } }
				local turn = 1
				while pause(1.5) do
					local body, animator = turns[turn][1], turns[turn][2]
					local choice = ({ "Draw", "Place", "Win" })[math.random(3)]
					move(animator, choice)
					if choice == "Draw" then
						task.spawn(pcall, mod.GrabCard, body, deck, false)
					else
						task.spawn(pcall, mod.PlaceCard, body, deck)
						if choice == "Win" then
							pcall(mod.Confetti, body)
							if pause(3) then
								stop(true)
							end
							return
						end
					end
					turn = 3 - turn
				end
			end)
		end

		local start
		function start()
			local name = state.emoteName
			local p = plan(name)
			local char = me.Character
			local hum, root, animator = parts(char)
			if not p then
				return
			end
			if not (hum and root and animator and hum.Health > 0) then
				return
			end
			stop()
			removeChainsaw()
			local mineToken = token
			loading = true
			local partners, friendId = {}, nil
			for i = 1, #p.partners do
				local model, id = buildPartner() -- yields on web calls
				if token ~= mineToken or me.Character ~= char then
					if model then
						model:Destroy()
					end
					return
				end
				if model then
					partners[#partners + 1] = { model = model, set = p.partners[i] }
					friendId = friendId or id
				end
			end
			local handNames = PROP.handNames(name) -- yields the first time
			if token ~= mineToken or me.Character ~= char then
				for _, entry in ipairs(partners) do
					entry.model:Destroy()
				end
				return
			end
			if not preloaded[name] then
				local done = false
				task.spawn(function()
					preloadEmote(name)
					done = true
				end)
				local deadline = os.clock() + 4 -- never hold an emote back longer than this
				while not done and os.clock() < deadline do
					task.wait()
				end
				if token ~= mineToken or me.Character ~= char then
					for _, entry in ipairs(partners) do
						entry.model:Destroy()
					end
					return
				end
			end
			loading = false
			local s = { name = name, hold = {}, held = {}, started = {}, sounds = {}, conns = {}, tracks = {}, ghosts = {}, job = {}, mine = {}, main = {}, before = {},
				hum = hum, health = hum.Health, realAnimator = animator, looks = saveLooks(char), age = 0 }
			for _, t in ipairs(animator:GetPlayingAnimationTracks()) do
				s.before[t] = true
			end
			session = s
			if name == "The Final Showdown" then
				s.conns[#s.conns + 1] = PlayerGui.ChildAdded:Connect(function(gui)
					if gui.Name == "BlackScreen" then
						-- How long the real game holds the black screen is not known; 2 s is an estimate.
						task.delay(2 / math.max(state.emoteRate, 0.05), function()
							if session == s then
								stop(true)
							end
						end)
					end
				end)
			end
			-- Cutscene clips push the torso under the floor; a colliding, free body gets flung by that.
			if state.emoteCancel and not AUTO_MOVE[name] then
				s.root, s.wasAnchored = root, root.Anchored
				root.AssemblyLinearVelocity = Vector3.zero
				root.Anchored = true
			end
			s.conns[#s.conns + 1] = RunService.Stepped:Connect(function()
				for _, limbName in ipairs({ "Torso", "Head" }) do
					local limb = char:FindFirstChild(limbName)
					if limb then
						limb.CanCollide = false -- the Humanoid turns it back on by itself afterwards
					end
				end
			end)
			applyHitEffect(name, char)
			if emoteSfx.allow then
				emoteSfx.allow(char, name)
			end

			s.userAnimator = animator
			if state.emoteLocal then
				s.shadow, s.userAnimator, s.pairs = buildShadow(char)
				followRigJoints(s, char)
				s.conns[#s.conns + 1] = RunService.PreSimulation:Connect(function()
					for _, pair in ipairs(s.pairs) do
						pair[1].Transform = pair[2].Transform
					end
				end)
			end

			-- Cutscene switch: set before the VFX module reads the attribute.
			s.cutsceneSet, s.oldCutscenes = true, me:GetAttribute("Cutscenes")
			HUB_ENV.JSEmoteCutscene, HUB_ENV.JSEmoteBusy = state.emoteCutscene or nil, true
			me:SetAttribute("Cutscenes", state.emoteCutscene)

			-- Shadowbox moves must sit above the stance, not blend with it.
			local stance = name == "Shadowbox" and Enum.AnimationPriority.Action3 or Enum.AnimationPriority.Action4
			local waits = p.waiting ~= nil and #partners > 0
			local joining, main = {}, nil
			if waits then
				local pose = s.userAnimator:LoadAnimation(p.waiting)
				pose.Priority, pose.Looped = stance, true
				s.tracks[#s.tracks + 1] = pose
				s.mine[pose] = true
				s.main[s.userAnimator] = pose
				pose:Play(0.1)
				joining.pose = pose
			else
				main = playChain(s, s.userAnimator, p.user, stance)
			end
			local needsGhost = VFX:FindFirstChild(name) ~= nil and name ~= "Shadowbox"
			if needsGhost then
				if state.emoteLocal and p.user.intro then
					ghost(s, animator, p.user.intro)
				end
				for _, n in ipairs({ "Keyframeless", "Start", "User", "Loop" }) do
					local a = p.folder and anim(p.folder, n)
					if a and a ~= p.user.intro and not (p.ownBody and n == "User") then
						ghost(s, animator, a)
					end
				end
			end

			local firstPartnerAnimator, firstPartner
			for i, entry in ipairs(partners) do
				local model = entry.model
				-- Other clips carry their own layout around your CFrame, so extra partners must not be shifted.
				local offset = PLACEMENT[name] and PLACEMENT[name] * CFrame.new((i - 1) * 3, 0, 0) or CFrame.identity
				if p.waiting then
					-- While waiting, the partner stands in front, facing you. On join it takes the recorded real
					-- placement if one was seen, else an estimate (3 studs in front, facing you).
					entry.joined = FACING * CFrame.new((i - 1) * 3, 0, 0)
					offset = waits and CFrame.new((i - 1) * 3, 0, -5) * CFrame.Angles(0, math.pi, 0) or entry.joined
				end
				entry.offset = offset
				model.HumanoidRootPart.CFrame = root.CFrame * offset
				model.Parent = workspace
				s.job[#s.job + 1] = model
				local bodyParts = {}
				for _, d in ipairs(model:GetDescendants()) do
					if d:IsA("BasePart") then
						bodyParts[#bodyParts + 1] = d
					end
				end
				s.conns[#s.conns + 1] = RunService.PreSimulation:Connect(function()
					if model.Parent and root.Parent then
						model.HumanoidRootPart.CFrame = root.CFrame * entry.offset
						for _, part in ipairs(bodyParts) do
							part.CanCollide = false -- the Humanoid turns it back on for Head and Torso
						end
					end
				end)
				local partnerAnimator = model.Humanoid:FindFirstChildOfClass("Animator")
				if partnerAnimator then
					if waits then
						joining[#joining + 1] = { partnerAnimator, entry.set }
					else
						playChain(s, partnerAnimator, entry.set, stance)
					end
				end
				firstPartner = firstPartner or model
				firstPartnerAnimator = firstPartnerAnimator or partnerAnimator
			end

			followVfxSounds(s, name)
			local function startSound()
				local sound = playSound(name, char, s.job)
				if sound then
					s.sounds[sound] = sound.PlaybackSpeed
					sound.PlaybackSpeed *= state.emoteRate
				end
			end
			if waits then
				task.delay(1.5, function() -- time before the local partner joins
					if session ~= s then
						return
					end
					joining.pose:Stop(0.1)
					for _, entry in ipairs(partners) do
						entry.offset = entry.joined or entry.offset
					end
					main = playChain(s, s.userAnimator, p.user, stance)
					for _, entry in ipairs(joining) do
						playChain(s, entry[1], entry[2], stance)
					end
					startSound()
				end)
			else
				startSound()
			end
			addProps(name, char, s.job)
			if name == "Promised Ring" then
				PROP.renameHands(s, char, handNames)
			elseif not props[name] then
				PROP.giveHands(char, handNames, s.job)
			end
			for _, entry in ipairs(partners) do
				PROP.giveHands(entry.model, handNames, s.job)
			end
			PROP.wear(s, name, char, root)
			playModuleSfx(s, name, char)
			wearEmoteProp(name, char, root, s.job)
			if name == "Climax Jumping" then
				if not char:FindFirstChild("jimpeestuff") then -- a learned prop may already be on
					wearClimaxProp(char, root, s.job)
				end
			end
			if name == "Shadowbox" then
				runShadowbox(s, firstPartnerAnimator)
			elseif name == "Chainsaw Heart" then
				local chainsaw = wearChainsaw(char)
				if chainsaw then
					runVfx(name, char, chainsaw, friendId)
				end
			elseif name == "UNO" or name == "Rock Paper Scissors" then
				runGame(s, name, char, firstPartner, firstPartnerAnimator)
			elseif not VICTIM[name] or firstPartner then
				runVfx(name, char, firstPartner, friendId)
			end

			local mover
			local motion = AUTO_MOVE[name] -- built in, so it is the same for everyone running the script
			if state.emoteCancel then
				local combat = getCombat()
				if combat and type(combat.SpeedMultiplier) == "number" then
					combat.SpeedMultiplier *= SLOW
					hum.WalkSpeed *= SLOW
					s.slowed = combat
				end
				if motion then
					mover = Instance.new("BodyVelocity")
					mover.Name = "JSHubEmoteMove"
					mover.MaxForce = Vector3.new(50000, 0, 50000)
					mover.Velocity = Vector3.zero
					mover.Parent = root
					s.job[#s.job + 1] = mover
				end
			end

			s.conns[#s.conns + 1] = RunService.Heartbeat:Connect(function(dt)
				if session ~= s then
					return
				end
				s.age += dt * state.emoteRate
				if p.seconds and (p.once or state.emoteCancel) and s.age >= p.seconds then
					stop(true)
					return
				end
				if me.Character ~= char or hum.Health <= 0 then
					stop()
					return
				end
				local why = interrupted(s)
				if why then
					warn("[JumpShowdownHub] " .. name .. " cancelled: " .. why)
					stop()
					return
				end
				applyRate(s)
				holdEnds(s, dt)
				if mover and mover.Parent then
					mover.Velocity = root.CFrame:VectorToWorldSpace(Vector3.new(motion.x, 0, motion.z)) * state.emoteRate
				end
				me:SetAttribute("Cutscenes", state.emoteCutscene)
				if not state.emoteCutscene then
					killCutscene()
				end
				local current = s.main[s.userAnimator]
				-- An ended intro that has a loop is handed over by its Stopped connection.
				if not s.game and current and not current.IsPlaying and not (p.user.loop and current == main) then
					-- The cutscene follows the clips on the real Animator, which can outlast your own pose.
					if MODULE_END[name] and state.emoteCutscene and s.age < MODULE_END[name] then
						return
					end
					for _, t in ipairs(s.ghosts) do
						if t.IsPlaying and not t.Looped and state.emoteCancel then
							return
						end
					end
					if state.emoteCancel then
						stop(true)
					elseif #s.ghosts > 0 or next(s.hold) then
						-- Effects, cutscene and partners end with the first pass, so replay the whole emote.
						if not s.restarting then
							s.restarting = true
							AURA.give(s.name, char) -- the first pass is over
							task.defer(function()
								if session == s then
									state.emoteName = s.name
									start()
								end
							end)
						end
					else
						current:Play(0.1) -- play no matter what, until Stop
					end
				end
			end)
			-- Real emotes end when you jump (checked in place version 11161); walking does not end them.
			s.conns[#s.conns + 1] = UIS.JumpRequest:Connect(function()
				if session == s and state.emoteCancel and name ~= "Shadowbox" then
					warn("[JumpShowdownHub] " .. name .. " cancelled: jump")
					stop()
				end
			end)
			s.conns[#s.conns + 1] = UIS.InputBegan:Connect(function(input, processed)
				if not processed and state.emoteCancel and CANCEL_KEYS[input.KeyCode] and name ~= "Shadowbox" then
					warn("[JumpShowdownHub] " .. name .. " cancelled: key " .. input.KeyCode.Name)
					stop()
				end
			end)
		end

		-- Fetch the partner model and the effect assets in the background, so a first use is not late.
		task.spawn(function()
			warmPartner()
			for _, name in ipairs(names) do
				if SCRIPT_DESTROYED then
					return
				end
				if VFX:FindFirstChild(name) then
					preloadEmote(name)
					task.wait(0.5)
				end
			end
		end)

		----- Learner: watches real emotes (yours and other players') for speed and body props -----
		do
			local watch = setmetatable({}, { __mode = "k" })
			local nextScan = 0
			track(RunService.Heartbeat:Connect(function()
				local now = os.clock()
				local folder = workspace:FindFirstChild("Models")
				if now < nextScan or not folder then
					return
				end
				nextScan = now + 0.5
				-- Record how the game places two real players in a join-in emote (starter = Guy, or either Duo).
				local roles = {}
				for _, char in ipairs(folder:GetChildren()) do
					local _, root, animator = parts(char)
					for _, t in ipairs(root and animator and animator:GetPlayingAnimationTracks() or {}) do
						local name = t.Animation and emoteOfAnim[t.Animation.AnimationId]
						local role = name and t.WeightCurrent > 0.5 and t.Animation.Name
						if role == "Guy" or role == "Girl" or role == "Duo" then
							roles[#roles + 1] = { name = name, role = role, root = root }
						end
					end
				end
				for _, a in ipairs(roles) do
					for _, b in ipairs(roles) do
						if a.root ~= b.root and a.name == b.name and not learned["_place_" .. a.name]
							and ((a.role == "Guy" and b.role == "Girl") or (a.role == "Duo" and b.role == "Duo"))
							and (a.root.Position - b.root.Position).Magnitude < 10 then
							local rel = a.root.CFrame:ToObjectSpace(b.root.CFrame)
							local _, yaw = rel:ToOrientation()
							learned["_place_" .. a.name] = { x = rel.X, z = rel.Z, yaw = yaw }
							if writefile then
								pcall(writefile, DATA_FILE, Http:JSONEncode(learned))
							end
						end
					end
				end
				for _, char in ipairs(folder:GetChildren()) do
					local hum, root, animator = parts(char)
					if not (hum and root and animator) or (session and char == me.Character) then
						continue
					end
					local name
					for _, t in ipairs(animator:GetPlayingAnimationTracks()) do
						name = name or (t.Animation and emoteOfAnim[t.Animation.AnimationId])
					end
					local w = watch[char]
					if not w then
						w = {}
						watch[char] = w
					end
					if not name then
						w.name, w.baseline = nil, {}
						for _, d in ipairs(char:GetDescendants()) do
							w.baseline[d] = true
						end
					elseif w.name ~= name then
						w.name, w.since, w.last = name, now, nil
					elseif now - w.since >= 1 then
						if w.baseline and not props[name] then
							captureProps(name, char, w.baseline)
						end
						-- Emoting characters walk at 0.32, so steady movement above 2 studs/s comes from the emote.
						-- The game moves emoters with a BodyVelocity on the root; its value is exact when visible.
						local bv = root:FindFirstChildOfClass("BodyVelocity")
						if bv and bv.Name ~= "JSHubEmoteMove" and bv.MaxForce.X > 0 and bv.Velocity.Magnitude > 2 then
							w.last = root.CFrame:VectorToObjectSpace(Vector3.new(bv.Velocity.X, 0, bv.Velocity.Z))
						end
						local v = bv and bv.Velocity or root.AssemblyLinearVelocity
						local o = root.CFrame:VectorToObjectSpace(Vector3.new(v.X, 0, v.Z))
						if o.Magnitude > 2 and o.Magnitude < 40 and w.last and (o - w.last).Magnitude < 0.5 then
							local x, z = math.floor(o.X * 10 + 0.5) / 10, math.floor(o.Z * 10 + 0.5) / 10
							local old = learned[name]
							if not (old and old.x == x and old.z == z) then
								learned[name] = { x = x, z = z }
								if writefile then
									pcall(writefile, DATA_FILE, Http:JSONEncode(learned))
								end
							end
						end
						w.last = o
					end
				end
			end))
		end

		----- Game emote wheel: list every emote; the ones you do not own stay client-side -----
		-- Finding the game's emote wheel object means searching the whole Lua heap (about 34 ms with getgc here,
		-- a visible stutter). Both users share this: the result is kept, and failed searches back off to 10 s.
		do
			local cache = setmetatable({}, { __mode = "k" }) -- Emotes2 gui -> { list, nextAt, delay }
			local function alive(ui, gui)
				local ok, result = pcall(function()
					local first = ui.Slots and ui.Slots["1"]
					return ui.GUI == gui and first ~= nil and first:IsDescendantOf(gui)
				end)
				return ok and result
			end
			local function search()
				if type(filtergc) == "function" then
					local ok, found = pcall(filtergc, "table", { Keys = { "EmoteData", "SlotTracks", "Slots" } }, false)
					if ok and type(found) == "table" then
						return found
					end
				end
				local found = {}
				for _, o in ipairs(getgc(true)) do
					if type(o) == "table" and rawget(o, "EmoteData") and rawget(o, "SlotTracks") and rawget(o, "Slots") then
						found[#found + 1] = o
					end
				end
				return found
			end
			HUB_ENV.JSFindEmoteWheels = function(gui)
				if not gui then
					return search()
				end
				local entry = cache[gui]
				if not entry then
					entry = { list = {}, nextAt = 0, delay = 1 }
					cache[gui] = entry
				end
				for _, ui in ipairs(entry.list) do
					if alive(ui, gui) then
						return entry.list
					end
				end
				if os.clock() < entry.nextAt then
					return {}
				end
				entry.list = search()
				local good = false
				for _, ui in ipairs(entry.list) do
					good = good or alive(ui, gui)
				end
				entry.delay = good and 1 or math.min(entry.delay * 2, 10)
				entry.nextAt = os.clock() + entry.delay
				return entry.list
			end
		end

		local wheel = { hooked = {}, on = false }
		local METHODS = { "RefreshSwap", "RenderSlot", "LeaveSlot",
			"PressedSlotWithEmote", "Create" }

		local function isLocal(ui, name)
			local data = ui.EmoteData[name]
			return data ~= nil and data.Local == true
		end

		local function localTag(parent, show)
			local tag = parent:FindFirstChild("JSHubLocalTag")
			if not tag then
				tag = Instance.new("TextLabel")
				tag.Name, tag.Text, tag.BackgroundTransparency = "JSHubLocalTag", "local", 1
				tag.AnchorPoint, tag.Position = Vector2.new(1, 0), UDim2.new(1, -4, 0, 0)
				tag.Size, tag.ZIndex = UDim2.fromOffset(34, 12), parent.ZIndex + 5
				tag.Font, tag.TextSize = Enum.Font.Gotham, 10
				tag.TextColor3 = Color3.fromRGB(180, 180, 180)
				tag.Parent = parent
			end
			tag.Visible = show
		end

		-- Wheel dummies normally animate only while hovered.
		local function playDummy(ui, slot)
			local t = ui.SlotTracks[slot]
			if t then
				t:AdjustSpeed(1)
			end
		end

		local function hookWheel(ui)
			local rec = { original = {} }
			wheel.hooked[ui] = rec
			local original = {}
			for _, m in ipairs(METHODS) do
				rec.original[m] = rawget(ui, m)
				original[m] = ui[m]
			end
			ui.RenderSlot = function(self, slot, name)
				original.RenderSlot(self, slot, name)
				if self.Slots[slot] then
					localTag(self.Slots[slot], isLocal(self, name))
					playDummy(self, slot)
				end
			end
			ui.LeaveSlot = function(self, slot)
				original.LeaveSlot(self, slot)
				playDummy(self, slot)
			end
			ui.RefreshSwap = function(self)
				original.RefreshSwap(self)
				if not self.Swap then
					return
				end
				for _, row in ipairs(self.Swap.Body.Contents.Canvas.Scrolling:GetChildren()) do
					if row:IsA("ImageButton") and self.EmoteData[row.Name] then
						localTag(row, isLocal(self, row.Name))
					end
				end
				local owned = 0
				for _, data in pairs(self.EmoteData) do
					owned += data.Local and 0 or 1
				end
				-- The footer counts owned emotes, so the added ones are left out of it.
				local text = self.Swap.Body.Footer.Unlocks.Contents.Text
				text.Text = text.Text:gsub("^%d+", tostring(owned))
			end
			ui.PressedSlotWithEmote = function(self, slot)
				local name = self:GetCurrentSlots()[slot]
				if not (name and isLocal(self, name)) then
					stop()
					return original.PressedSlotWithEmote(self, slot)
				end
				if self.Combat:GetState("NoEmote") then
					self.GUI.Enabled = false
					return
				end
				-- Picking the running emote again restarts it: stop() clears the old effects first.
				stop()
				state.emoteName = name
				task.spawn(start)
				self:Toggle()
			end
			ui.Create = function(self, name, new)
				if isLocal(self, name) then
					self.EmoteData[name] = nil -- you now really own it
				end
				return original.Create(self, name, new)
			end
		end

		local function fillWheel()
			local found = 0
			for _, o in ipairs(HUB_ENV.JSFindEmoteWheels(PlayerGui:FindFirstChild("Emotes2"))) do
				if type(o) == "table" and rawget(o, "EmoteData") and rawget(o, "SlotTracks") and rawget(o, "Slots") then
					found += 1
					if not wheel.hooked[o] then
						hookWheel(o)
					end
					for _, name in ipairs(names) do
						if not o.EmoteData[name] then
							o.EmoteData[name] = { New = false, Local = true }
						end
					end
					o:RefreshSwap()
					o:RenderCurrentPage()
				end
			end
			return found
		end

		local function restoreWheel()
			wheel.on = false
			for ui, rec in pairs(wheel.hooked) do
				pcall(function()
					for _, m in ipairs(METHODS) do
						rawset(ui, m, rec.original[m])
					end
					for name, data in pairs(ui.EmoteData) do
						if data.Local then
							ui.EmoteData[name] = nil
						end
					end
					for _, inst in ipairs(ui.GUI:GetDescendants()) do
						if inst.Name == "JSHubLocalTag" then
							inst:Destroy()
						end
					end
					ui:RefreshSwap()
					ui:RenderCurrentPage()
				end)
			end
			table.clear(wheel.hooked)
		end

		-- Filled on execute, and again whenever the game rebuilds its wheel object.
		local function autoFillWheel()
			if type(getgc) ~= "function" then
				warn("[JumpShowdownHub] getgc is missing; emotes were not added to the wheel.")
				return
			end
			wheel.on = true
			task.spawn(function()
				while wheel.on do
					local gui = PlayerGui:FindFirstChild("Emotes2")
					local live = false
					for ui in pairs(wheel.hooked) do
						live = live or (gui ~= nil and ui.GUI == gui)
					end
					if gui and not live then
						local ok, err = pcall(fillWheel)
						if not ok then
							warn("[JumpShowdownHub] emote wheel: " .. tostring(err))
						end
					end
					task.wait(2)
				end
			end)
		end

		----- Emote volume (owned and local emotes) and the sliders on the game's emote screen -----
		state.emoteVolume = 1
		do
			local volumes = setmetatable({}, { __mode = "k" }) -- sound -> { base, set }
			local rows, panel, dragging = {}, nil, nil
			local TweenService = game:GetService("TweenService")
			-- The wheel itself opens and closes in 0.35 s (Emotes2 module); the panel leaves much faster.
			local SHOW_INFO = TweenInfo.new(0.3, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
			local HIDE_INFO = TweenInfo.new(0.09, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
			local shown, panelTween = false, nil
			local SLIDERS = {
				{ "emoteRate", "Speed", min = 0, max = 10, step = 0.05, format = "%.2fx" },
				{ "emoteVolume", "Volume", min = 0, max = 10, step = 0.05, format = "%.2fx" },
				{ "emoteSlots", "Wheel slots", min = 2, max = 100, step = 1, format = "%d" },
			}
			local CHECKS = { { "emoteLocal", "Fully local" }, { "emoteCancel", "Cancelable" },
				{ "emoteCutscene", "Cutscenes" } }
			local checkRows = {}

			-- Panel position: top-centre of the panel as a fraction of the screen, so it survives a resize.
			local drag = { file = "JSHub_emote_panel.txt", controls = {}, x = 0.5, y = 0.053 }
			state.emoteSlots = 4
			pcall(function()
				if isfile and isfile(drag.file) then
					local saved = game:GetService("HttpService"):JSONDecode(readfile(drag.file))
					local x, y = tonumber(saved.x), tonumber(saved.y)
					if x and y and x >= 0 and x <= 1 and y >= 0 and y <= 1 then
						-- Files from before the panel was centred keep only their height.
						drag.x, drag.y = saved.v == 2 and x or 0.5, y
					end
					local slots = tonumber(saved.slots)
					if slots and slots >= 2 and slots <= 100 then
						state.emoteSlots = math.floor(slots)
					end
				end
			end)
			drag.curX, drag.curY = drag.x, drag.y
			drag.savedX, drag.savedY, drag.savedSlots = drag.x, drag.y, state.emoteSlots

			function drag.stop()
				drag.from = nil
				if writefile and (drag.x ~= drag.savedX or drag.y ~= drag.savedY
					or state.emoteSlots ~= drag.savedSlots) then
					local ok = pcall(writefile, drag.file,
						game:GetService("HttpService"):JSONEncode({ v = 2, x = drag.x, y = drag.y, slots = state.emoteSlots }))
					if ok then
						drag.savedX, drag.savedY, drag.savedSlots = drag.x, drag.y, state.emoteSlots
					end
				end
			end

			function drag.start(input)
				if input.UserInputType ~= Enum.UserInputType.MouseButton1
					and input.UserInputType ~= Enum.UserInputType.Touch then
					return
				end
				-- The panel also receives clicks meant for its sliders, boxes and switches.
				for _, c in ipairs(drag.controls) do
					local p, size = c.AbsolutePosition, c.AbsoluteSize
					local x, y = input.Position.X, input.Position.Y
					if x >= p.X - 4 and x <= p.X + size.X + 4 and y >= p.Y - 4 and y <= p.Y + size.Y + 4 then
						return
					end
				end
				drag.from = { mouse = input.Position, x = drag.x, y = drag.y }
			end

			function drag.move(input)
				local gui = panel and panel.Parent
				if not (drag.from and gui) then
					return
				end
				local screen = gui.AbsoluteSize
				local delta = input.Position - drag.from.mouse
				local half = panel.AbsoluteSize.X / 2 / math.max(screen.X, 1)
				local tall = panel.AbsoluteSize.Y / math.max(screen.Y, 1)
				drag.x = math.clamp(drag.from.x + delta.X / math.max(screen.X, 1), half, math.max(half, 1 - half))
				drag.y = math.clamp(drag.from.y + delta.Y / math.max(screen.Y, 1), 0, math.max(0, 1 - tall))
			end

			-- Eases toward the cursor; the small slide on open/close follows the fade.
			function drag.render(dt)
				local alpha = 1 - math.exp(-18 * dt)
				drag.curX += (drag.x - drag.curX) * alpha
				drag.curY += (drag.y - drag.curY) * alpha
				panel.Position = UDim2.new(drag.curX, 0, drag.curY, panel.GroupTransparency * 16)
			end

			local function wheelPages(getCount, player)
				local Http = game:GetService("HttpService")
				local FILE, OLD_FILE = "JSHub_emote_pages.txt", "JSHub_emote_slots.txt"
				local PER_PAGE = 10
				local saved, rec, nextScan = {}, nil, 0 -- position counted over all pages -> emote

				pcall(function()
					if isfile and isfile(FILE) then
						for k, v in pairs(Http:JSONDecode(readfile(FILE))) do
							if type(k) == "string" and type(v) == "string" then
								saved[k] = v
							end
						end
					elseif isfile and isfile(OLD_FILE) then
						-- Old keys were "page/slot"; only the first page maps onto positions without guessing.
						for k, v in pairs(Http:JSONDecode(readfile(OLD_FILE))) do
							local slot = type(k) == "string" and k:match("^1/(%d+)$")
							if slot and type(v) == "string" then
								saved[slot] = v
							end
						end
					end
				end)

				local function total()
					return math.clamp(math.floor(getCount()), 2, 100)
				end

				-- Full pages of 10; a page is never left with a single slot (11 -> 9 + 2).
				local function pageSizes(count)
					local sizes = {}
					for left = count, 1, -PER_PAGE do
						sizes[#sizes + 1] = math.min(left, PER_PAGE)
					end
					if #sizes > 1 and sizes[#sizes] == 1 then
						sizes[#sizes - 1] -= 1
						sizes[#sizes] = 2
					end
					return sizes
				end

				local function offset()
					local sizes, sum = pageSizes(total()), 0
					for i = 1, math.min(rec.page, #sizes) - 1 do
						sum += sizes[i]
					end
					return sum
				end

				local function native(ui)
					return ui.HasExtraSlots and 8 or 4
				end

				-- The server page and slot behind a position, or nil when you do not own that many.
				local function serverSlot(ui, position)
					local n = native(ui)
					if position > n * ui.MaxOwnedPage then
						return nil
					end
					return (position - 1) // n + 1, (position - 1) % n + 1
				end

				-- Emote names for every position. Positions past the owned ones start with emotes not used yet.
				local function allNames(ui)
					local count, list, used = total(), {}, {}
					for i = 1, count do
						local name = saved[tostring(i)]
						if name and not ui.EmoteData[name] then
							name = nil
						end
						local page, slot = serverSlot(ui, i)
						if not name and page then
							local slots = ui.SlotsByPage[page]
							name = slots and (slots[tostring(slot)] or slots[slot]) or "None"
						end
						if name then
							list[i], used[name] = name, true
						end
					end
					local spare, nextSpare = ui:GetSortedEmotes(), 1
					for i = 1, count do
						if not list[i] then
							while spare[nextSpare] and used[spare[nextSpare]] do
								nextSpare += 1
							end
							list[i] = spare[nextSpare] or "None"
							nextSpare += 1
						end
					end
					return list
				end

				-- Clockwise from the top like the game's wheel; 2 slots sit left and right, 4 on the diagonals.
				local function angleOf(i, count)
					local first = count == 2 and -math.pi / 2 or count == 4 and -math.pi / 4 or 0
					return first + (i - 1) / count * 2 * math.pi
				end

				local function rotationOf(i, count)
					return (math.deg(angleOf(i, count)) - 225 + (90 - 360 / count) / 2) % 360
				end

				-- The same placement the game's BuildWheel uses, with the angles above.
				local function layout(ui)
					local count = ui.SlotCount
					for i = 1, count do
						local key = tostring(i)
						local part, divider = ui.Slots[key], ui.Segments.Dividers:FindFirstChild(key)
						local angle = angleOf(i, count)
						local x, y = math.sin(angle), -math.cos(angle)
						local longest = math.max(math.abs(x), math.abs(y))
						local qx, qy = x / longest, y / longest
						if part then
							part.AnchorPoint = Vector2.new(0.5 - qx * 0.5, 0.5 - qy * 0.5)
							if count == 4 then
								local r = math.abs(math.abs(qx) - math.abs(qy)) * 0.3 + 0.2
								part.Position = UDim2.fromScale(qx * r + 0.5, qy * r + 0.5)
							else
								local r = math.abs(math.abs(x) - math.abs(y)) * 0.15502525316941673 + 0.4949747468305833
								part.Position = UDim2.fromScale(x * r + 0.5, y * r + 0.5)
							end
						end
						if divider then
							divider.Rotation = rotationOf(i, count)
						end
					end
				end

				local function hideSides(ui)
					ui.BuyColumn.Visible = false -- Robux emote buttons and View Rarities
					ui.Limited.Visible = false -- limited emotes and their timer
					ui.Extra.Visible = false -- "Extra Emote Slots / Pages" upsell
				end

				-- Keeps the emote list next to its slot but inside the screen.
				local function placeSwap(ui)
					local panel = ui.SwapPanel
					local holder = panel.Parent
					if not holder then
						return
					end
					panel.AnchorPoint, panel.Position = Vector2.zero, UDim2.fromScale(1, 0)
					local edge = ui.GUI.AbsolutePosition + ui.GUI.AbsoluteSize
					if panel.AbsolutePosition.X + panel.AbsoluteSize.X > edge.X then
						panel.AnchorPoint, panel.Position = Vector2.new(1, 0), UDim2.fromScale(0, 0)
					end
					local over = panel.AbsolutePosition.Y + panel.AbsoluteSize.Y - edge.Y
					if over > 0 and holder.AbsoluteSize.Y > 0 then
						panel.Position -= UDim2.fromScale(0, over / holder.AbsoluteSize.Y)
					end
				end

				local function turn(step)
					local ui = rec.ui
					local sizes = pageSizes(total())
					if #sizes < 2 then
						return
					end
					ui:CloseSwap()
					rec.page = (rec.page - 1 + step) % #sizes + 1
					if sizes[rec.page] ~= ui.SlotCount then
						ui:BuildWheel(native(ui))
					else
						ui:RenderCurrentPage()
						ui:PopSlots(0)
					end
					ui:RefreshPageIndicator()
					game:GetService("SoundService").GUI.Click:Play()
				end

				local function detach()
					local r = rec
					if not r then
						return
					end
					rec = nil -- every wrapper passes through from here on
					for _, c in ipairs(r.connections) do
						c:Disconnect()
					end
					for i = #r.hooks, 1, -1 do
						local h = r.hooks[i]
						if rawget(r.ui, h.name) == h.wrapper then
							rawset(r.ui, h.name, h.own)
						end
					end
					pcall(function()
						local ui = r.ui
						ui.Body.ClipsDescendants = r.clips
						ui.BuyColumn.Visible, ui.Limited.Visible = true, true
						if ui.GUI.Parent then
							ui:BuildWheel(native(ui))
							ui:RefreshCenter()
						end
					end)
				end

				local function attach(ui)
					local r = { ui = ui, page = 1, hooks = {}, connections = {}, clips = ui.Body.ClipsDescendants }
					rec = r

					local function hook(name, replacement)
						local own, inner = rawget(ui, name), ui[name]
						local function wrapper(self, ...)
							if rec ~= r then
								return inner(self, ...)
							end
							return replacement(inner, self, ...)
						end
						rawset(ui, name, wrapper)
						table.insert(r.hooks, { name = name, own = own, wrapper = wrapper })
					end

					hook("GetCurrentSlots", function(_, self)
						local names, slots, first = allNames(self), {}, offset()
						for i = 1, pageSizes(total())[r.page] or 0 do
							slots[tostring(i)] = names[first + i]
						end
						return slots
					end)
					hook("ChangeFocusedEmoteSlot", function(_, self, name)
						local slot = self.FocusingOnSlot
						if not slot then
							return
						end
						local position = offset() + tonumber(slot)
						local page, serverIndex = serverSlot(self, position)
						local data = self.EmoteData[name]
						if page and data and not data.Local then
							-- An owned emote in an owned slot is saved by the game, like normal.
							local remote = self.LuaPlayer.Remotes.Emote.UpdateSlot
							local ok, accepted = pcall(remote.InvokeServer, remote, tostring(serverIndex), name, page)
							if not ok or not accepted then
								return
							end
							local slots = self.SlotsByPage[page] or {}
							self.SlotsByPage[page] = slots
							slots[serverIndex], slots[tostring(serverIndex)] = nil, name
							self.SwapDirty = self.SwapDirty or data.New
							data.New = false
							saved[tostring(position)] = nil
						else
							saved[tostring(position)] = name -- never sent to the server
						end
						if writefile then
							pcall(writefile, FILE, Http:JSONEncode(saved))
						end
						if self.FocusingOnSlot == slot then
							self:CloseSwap()
						end
						self:RenderCurrentPage()
					end)
					hook("BuildWheel", function(inner, self)
						local sizes = pageSizes(total())
						r.page = math.clamp(r.page, 1, #sizes)
						inner(self, sizes[r.page])
						layout(self)
					end)
					hook("ShowSelected", function(inner, self, rotation)
						local i = tonumber(self.HoveredSlot)
						return inner(self, i and rotationOf(i, self.SlotCount) or rotation)
					end)
					hook("RefreshPageIndicator", function(_, self)
						self.Pagination.Center.Indicator.Contents.Text.Text = `{r.page} / {#pageSizes(total())}`
					end)
					hook("RefreshCenter", function(_, self)
						self.UpsellGamepass = nil
						self.Extra.Visible = false
						self.Pagination.Visible = #pageSizes(total()) > 1
						self:RefreshPageIndicator()
					end)
					-- The game's page switching follows server pages; the arrows are handled below instead.
					hook("SwitchPage", function() end)
					hook("OpenSwap", function(inner, self, key)
						inner(self, key)
						if self.FocusingOnSlot == key then
							placeSwap(self)
						end
					end)
					hook("CloseSwap", function(inner, self)
						inner(self)
						hideSides(self)
					end)

					local center = ui.Pagination.Center
					table.insert(r.connections, center.Previous.MouseButton1Click:Connect(function()
						turn(-1)
					end))
					table.insert(r.connections, center.Next.MouseButton1Click:Connect(function()
						turn(1)
					end))
					ui.Body.ClipsDescendants = false -- it cut the emote list off at the right edge
				end

				local function alive(ui, gui)
					local first = ui.Slots and ui.Slots["1"]
					return ui.GUI == gui and first ~= nil and first:IsDescendantOf(gui)
				end

				local connection = game:GetService("RunService").Heartbeat:Connect(function()
					local gui = player.PlayerGui:FindFirstChild("Emotes2")
					if rec and not (gui and alive(rec.ui, gui)) then
						detach()
					end
					if not rec then
						if not (gui and type(getgc) == "function" and os.clock() >= nextScan) then
							return
						end
						nextScan = os.clock() + 1
						for _, o in ipairs(HUB_ENV.JSFindEmoteWheels(gui)) do
							if type(o) == "table" and rawget(o, "EmoteData") and rawget(o, "SlotTracks") and rawget(o, "Slots")
								and alive(o, gui) then
								attach(o)
								break
							end
						end
						if not rec then
							return
						end
					end
					local ui = rec.ui
					hideSides(ui)
					local count, owned = total(), native(ui) * ui.MaxOwnedPage
					if (count ~= rec.count or owned ~= rec.owned) and not ui.FocusingOnSlot then
						rec.count, rec.owned = count, owned
						local sizes = pageSizes(count)
						rec.page = math.clamp(rec.page, 1, #sizes)
						if sizes[rec.page] ~= ui.SlotCount then
							ui:BuildWheel(native(ui))
						else
							ui:RenderCurrentPage()
						end
						ui:RefreshCenter()
					end
				end)

				return function()
					connection:Disconnect()
					detach()
				end
			end

			HOOK_UNDO[#HOOK_UNDO + 1] = wheelPages(function()
				return state.emoteSlots
			end, game:GetService("Players").LocalPlayer)

			local function scale(sound)
				local v = volumes[sound]
				-- A volume we did not write is the game's own value, so it becomes the new base.
				if not v or math.abs(sound.Volume - v.set) > 0.001 then
					v = { base = sound.Volume }
					volumes[sound] = v
				end
				v.set = math.min(v.base * state.emoteVolume, 10)
				sound.Volume = v.set
			end

			local function setValue(spec, value)
				-- "nan" parses as a number and is never equal to itself
				if value and value == value then
					local rounded = spec.step >= 1 and math.floor(value + 0.5) or math.floor(value * 100 + 0.5) / 100
					state[spec[1]] = math.clamp(rounded, spec.min, spec.max)
				end
			end

			-- The speed slider for emotes you own. The server started them; the new animation speed replicates,
			-- the sound pitch is local. weak keys: tracks and sounds die with the emote.
			local speeds = setmetatable({}, { __mode = "k" }) -- track or sound -> { base, set }
			local function speedOne(object, property)
				local rate = state.emoteRate
				local v = speeds[object]
				if not v and rate == 1 then
					return
				end
				if not v or math.abs(object[property] - v.set) > 0.001 then
					v = { base = object[property] }
					speeds[object] = v
				end
				v.set = v.base * rate
				if math.abs(object[property] - v.set) > 0.001 then
					if property == "Speed" then
						object:AdjustSpeed(v.set)
					else
						object[property] = v.set
					end
				end
			end

			local function speedOwned(char, group)
				if session or HUB_ENV.JSEmoteBusy or not char then
					return
				end
				local hum = char:FindFirstChildOfClass("Humanoid")
				local animator = hum and hum:FindFirstChildOfClass("Animator")
				for _, t in ipairs(animator and animator:GetPlayingAnimationTracks() or {}) do
					if t.IsPlaying and t.Animation and emoteOfAnim[t.Animation.AnimationId] then
						speedOne(t, "Speed")
					end
				end
				for _, d in ipairs(group and char:GetDescendants() or {}) do
					if d:IsA("Sound") and d.SoundGroup == group then
						speedOne(d, "PlaybackSpeed")
					end
				end
			end

			-- Scroll up over the slot row for more slots; sinking the input keeps the camera from zooming.
			local SCROLL_ACTION = "JSHubEmoteSlotScroll"
			game:GetService("ContextActionService"):BindActionAtPriority(SCROLL_ACTION, function(_, _, input)
				local row = rows[3]
				if not (shown and panel and panel.Parent and row) then
					return Enum.ContextActionResult.Pass
				end
				local p, size = panel.AbsolutePosition, panel.AbsoluteSize
				local top = row.label.AbsolutePosition.Y
				local x, y = input.Position.X, input.Position.Y
				if x < p.X or x > p.X + size.X or y < top - 4 or y > top + 34 or input.Position.Z == 0 then
					return Enum.ContextActionResult.Pass
				end
				setValue(SLIDERS[3], state.emoteSlots + math.sign(input.Position.Z))
				return Enum.ContextActionResult.Sink
			end, false, 3000, Enum.UserInputType.MouseWheel)

			local function setFrom(spec, bar, x)
				local alpha = math.clamp((x - bar.AbsolutePosition.X) / math.max(bar.AbsoluteSize.X, 1), 0, 1)
				local value = spec.min + alpha * (spec.max - spec.min)
				setValue(spec, math.floor(value / spec.step + 0.5) * spec.step)
			end

			local function text(parent, size, position)
				local label = Instance.new("TextLabel")
				label.Size, label.Position, label.BackgroundTransparency = size, position, 1
				label.Font, label.TextSize = Enum.Font.GothamMedium, 13
				label.TextColor3, label.TextXAlignment = Color3.new(1, 1, 1), Enum.TextXAlignment.Left
				label.Parent = parent
				return label
			end

			local function setShown(on)
				if on == shown then
					return
				end
				shown = on
				if panelTween then
					panelTween:Cancel()
				end
				if on then
					panel.Visible = true
				else
					dragging = nil
					drag.stop()
				end
				panelTween = TweenService:Create(panel, on and SHOW_INFO or HIDE_INFO, {
					GroupTransparency = on and 0 or 1,
				})
				local this = panelTween
				this.Completed:Connect(function(playback)
					if playback == Enum.PlaybackState.Completed and this == panelTween and not shown then
						panel.Visible = false
					end
				end)
				this:Play()
			end

			local function build(gui)
				shown, panelTween = false, nil
				panel = Instance.new("CanvasGroup")
				panel.Name = "JSHubEmoteSliders"
				panel.AnchorPoint, panel.Position = Vector2.new(0.5, 0), UDim2.new(drag.curX, 0, drag.curY, 16)
				panel.Active = true
				panel.InputBegan:Connect(drag.start)
				table.clear(drag.controls)
				panel.GroupTransparency, panel.Visible, panel.BorderSizePixel = 1, false, 0
				panel.Size, panel.ZIndex = UDim2.fromOffset(320, 140), 50
				panel.BackgroundColor3, panel.BackgroundTransparency = Color3.fromRGB(25, 25, 28), 0.3
				panel.ZIndex = 50
				local corner = Instance.new("UICorner")
				corner.Parent = panel
				for i, spec in ipairs(SLIDERS) do
					local y = (i - 1) * 36 + 6
					local label = text(panel, UDim2.new(1, -20, 0, 14), UDim2.fromOffset(10, y))
					local bar = Instance.new("TextButton")
					bar.Text, bar.AutoButtonColor, bar.BorderSizePixel = "", false, 0
					bar.Position, bar.Size = UDim2.fromOffset(10, y + 18), UDim2.new(1, -84, 0, 10)
					bar.BackgroundColor3 = Color3.fromRGB(70, 70, 76)
					bar.Parent = panel
					local fill = Instance.new("Frame")
					fill.BorderSizePixel, fill.BackgroundColor3 = 0, Color3.new(1, 1, 1)
					fill.Parent = bar
					bar.InputBegan:Connect(function(input)
						if input.UserInputType == Enum.UserInputType.MouseButton1
							or input.UserInputType == Enum.UserInputType.Touch then
							dragging = { spec, bar }
							setFrom(spec, bar, input.Position.X)
						end
					end)
					local box = Instance.new("TextBox")
					box.Position, box.Size = UDim2.new(1, -66, 0, y + 6), UDim2.fromOffset(56, 24)
					box.BackgroundColor3, box.BorderSizePixel = Color3.fromRGB(45, 45, 52), 0
					box.Font, box.TextSize, box.TextColor3 = Enum.Font.GothamMedium, 13, Color3.new(1, 1, 1)
					box.ClearTextOnFocus = false
					box.Parent = panel
					box.FocusLost:Connect(function()
						-- accepts "2.5", "2,5" and "2.5x"
						setValue(spec, tonumber((box.Text:gsub(",", "."):gsub("[xX%s]", ""))))
					end)
					table.insert(drag.controls, bar)
					table.insert(drag.controls, box)
					rows[i] = { label = label, fill = fill, box = box }
				end
				for i, spec in ipairs(CHECKS) do
					local x = 10 + (i - 1) * 101
					-- The box shows the state; the box and its name are one click area, like a switch.
					local hit = Instance.new("TextButton")
					hit.Text, hit.BackgroundTransparency = "", 1
					hit.Position, hit.Size, hit.ZIndex = UDim2.fromOffset(x - 4, 112), UDim2.fromOffset(100, 24), 2
					hit.Parent = panel
					local box = Instance.new("Frame")
					box.Position, box.Size = UDim2.fromOffset(x, 116), UDim2.fromOffset(16, 16)
					box.BorderSizePixel = 0
					box.Parent = panel
					local rounded = Instance.new("UICorner")
					rounded.CornerRadius = UDim.new(0, 4)
					rounded.Parent = box
					local label = text(panel, UDim2.fromOffset(78, 16), UDim2.fromOffset(x + 21, 116))
					label.Text = spec[2]
					hit.InputBegan:Connect(function(input)
						if input.UserInputType == Enum.UserInputType.MouseButton1
							or input.UserInputType == Enum.UserInputType.Touch then
							state[spec[1]] = not state[spec[1]]
							stop() -- the running local emote was built with the old setting
						end
					end)
					table.insert(drag.controls, hit)
					checkRows[i] = box
				end
				-- ZIndex is per sibling, so children only need to sit above their own frame.
				panel.Parent = gui
			end

			-- The game shrinks Body's UIScale to close and only disables the ScreenGui 0.35 s later, so a falling
			-- scale is the earliest sign of a close.
			local lastScale, wasEnabled, closing = 1, false, false
			track(RunService.PreRender:Connect(function(dt)
				local gui = panel and panel.Parent
				if not gui then
					return
				end
				local body = gui:FindFirstChild("Body")
				local uiScale = body and body:FindFirstChildOfClass("UIScale")
				local scale = uiScale and uiScale.Scale or 1
				if gui.Enabled and not wasEnabled then
					closing = false
				elseif scale > lastScale then
					closing = false
				elseif scale < lastScale and scale > 0.001 then
					closing = true
				end
				lastScale, wasEnabled = scale, gui.Enabled
				setShown(gui.Enabled and not closing)
				drag.render(dt)
			end))
			track(UIS.InputChanged:Connect(function(input)
				if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement
					or input.UserInputType == Enum.UserInputType.Touch) then
					setFrom(dragging[1], dragging[2], input.Position.X)
				end
				if input.UserInputType == Enum.UserInputType.MouseMovement
					or input.UserInputType == Enum.UserInputType.Touch then
					drag.move(input)
				end
			end))
			track(UIS.InputEnded:Connect(function(input)
				if input.UserInputType == Enum.UserInputType.MouseButton1
					or input.UserInputType == Enum.UserInputType.Touch then
					dragging = nil
					drag.stop()
				end
			end))
			track(UIS.WindowFocusReleased:Connect(function()
				dragging = nil
				drag.stop()
			end))
			track(RunService.Heartbeat:Connect(function()
				local gui = PlayerGui:FindFirstChild("Emotes2")
				if gui and not (panel and panel.Parent == gui) then
					if panel then
						panel:Destroy()
					end
					build(gui)
				end
				for i, row in ipairs(rows) do
					local value = state[SLIDERS[i][1]]
					row.label.Text = SLIDERS[i][2]
					local spec = SLIDERS[i]
					row.fill.Size = UDim2.fromScale(math.clamp((value - spec.min) / (spec.max - spec.min), 0, 1), 1)
					if not row.box:IsFocused() then
						row.box.Text = spec.format:format(value)
					end
				end
				for i, box in ipairs(checkRows) do
					-- white = on, grey (the slider track colour) = off
					box.BackgroundColor3 = state[CHECKS[i][1]] and Color3.new(1, 1, 1) or Color3.fromRGB(70, 70, 76)
				end
				local group = SoundService:FindFirstChild("Emotes")
				local char = me.Character
				for _, d in ipairs(group and char and char:GetDescendants() or {}) do
					if d:IsA("Sound") and d.SoundGroup == group then
						scale(d)
					end
				end
				for sound in pairs(session and session.sounds or {}) do
					if not (char and sound:IsDescendantOf(char) and sound.SoundGroup == group) then
						scale(sound)
					end
				end
				-- Cutscene emotes play their effects and music outside the Emotes group.
				if emoteSfx.each then
					emoteSfx.each(function(sound)
						if not (char and sound:IsDescendantOf(char) and sound.SoundGroup == group) then
							scale(sound)
						end
					end)
				end
				speedOwned(char, group)
			end))
			HOOK_UNDO[#HOOK_UNDO + 1] = function()
				drag.stop()
				game:GetService("ContextActionService"):UnbindAction(SCROLL_ACTION)
				if panel then
					panel:Destroy()
				end
				for sound, v in pairs(volumes) do
					sound.Volume = v.base
				end
			end
		end

		----- Scenario SFX: instant for your own emote and for other players' emotes, as heard on this client -----
		do
			local UNCONFIRMED_TIMEOUT = 1.5 -- a clicked emote the server never starts
			local STOP_GRACE = 0.1
			local folder = RS:FindFirstChild("Emotes")
			local template = folder and folder:FindFirstChild("Scenario")
			local animation = Anims:FindFirstChild("Scenario")
			if template and template:IsA("Sound") and animation and animation:IsA("Animation") then
				task.spawn(function()
					pcall(function()
						game:GetService("ContentProvider"):PreloadAsync({ template })
					end)
				end)

				local voices = {} -- character -> { sound, born, confirmed, lostAt }
				local gameSounds = {} -- the game's own Scenario sounds -> volume before muting, or false

				local function startVoice(char)
					local torso = char and char:FindFirstChild("Torso")
					if not torso or voices[char] then
						return voices[char]
					end
					local sound = template:Clone()
					sound:SetAttribute("JSHubVoice", true)
					sound.Looped = true
					sound.SoundGroup = SoundService:FindFirstChild("Emotes")
					sound.Parent = torso
					sound:Play()
					sound.TimePosition = SCENARIO_LEAD_IN
					track(sound.DidLoop:Connect(function()
						sound.TimePosition = SCENARIO_LEAD_IN
					end))
					voices[char] = { sound = sound, born = os.clock() }
					return voices[char]
				end

				local function stopVoice(char)
					voices[char].sound:Destroy()
					voices[char] = nil
				end

				local function isDoingScenario(char)
					local hum = char:FindFirstChildOfClass("Humanoid")
					local animator = hum and hum:FindFirstChildOfClass("Animator")
					for _, t in ipairs(animator and animator:GetPlayingAnimationTracks() or {}) do
						if t.IsPlaying and t.Animation and t.Animation.AnimationId == animation.AnimationId then
							return true
						end
					end
					return false
				end

				local function watchSound(sound)
					if sound:IsA("Sound") and sound.SoundId == template.SoundId and not sound:GetAttribute("JSHubVoice") then
						gameSounds[sound] = false
					end
				end
				for _, root in ipairs({ workspace, SoundService }) do
					track(root.DescendantAdded:Connect(watchSound))
					for _, d in ipairs(root:GetDescendants()) do
						watchSound(d)
					end
				end

				-- The game's copy is moved to a silent group while ours covers it, so it is not heard twice. Its Volume is
				-- left alone because the emote volume slider manages that.
				local silent = Instance.new("SoundGroup")
				silent.Name, silent.Volume = "JSHubSilent", 0
				silent.Parent = SoundService

				local function unmute(sound)
					local saved = gameSounds[sound]
					if saved then
						sound.SoundGroup = saved.group
						gameSounds[sound] = false
					end
				end

				local function muteGameSounds()
					for sound, saved in pairs(gameSounds) do
						if not sound.Parent then
							gameSounds[sound] = nil
							continue
						end
						local covered, inCharacter = false, false
						for _, p in ipairs(Players:GetPlayers()) do
							local char = p.Character
							if char and sound:IsDescendantOf(char) then
								inCharacter, covered = true, voices[char] ~= nil
								break
							end
						end
						if not inCharacter then
							covered = next(voices) ~= nil
						end
						if covered and not saved then
							gameSounds[sound] = { group = sound.SoundGroup }
							sound.SoundGroup = silent
						elseif not covered then
							unmute(sound)
						end
					end
				end

				track(RunService.Heartbeat:Connect(function()
					local now = os.clock()
					local present = {}
					for _, p in ipairs(Players:GetPlayers()) do
						local char = p.Character
						-- A local emote plays its own copy of the sound.
						if char and not (p == me and HUB_ENV.JSEmoteBusy) then
							present[char] = true
							local voice = voices[char]
							if isDoingScenario(char) then
								voice = voice or startVoice(char)
								if voice then
									voice.confirmed, voice.lostAt = true, nil
								end
							elseif voice and voice.confirmed then
								voice.lostAt = voice.lostAt or now
								if now - voice.lostAt >= STOP_GRACE then
									stopVoice(char)
								end
							elseif voice and now - voice.born >= UNCONFIRMED_TIMEOUT then
								stopVoice(char)
							end
						end
					end
					for char in pairs(voices) do
						if not present[char] then
							stopVoice(char)
						end
					end
					muteGameSounds()
				end))

				-- Your own click: start before the server answers. The hook is installed once per session and stays
				-- inert while no handler is set.
				HUB_ENV.JSHubOnEmoteClick = function(name)
					if name == "Scenario" then
						startVoice(me.Character)
					end
				end
				if not HUB_ENV.JSHubEmoteClickHooked and type(hookmetamethod) == "function"
					and type(getnamecallmethod) == "function" and type(newcclosure) == "function" then
					local original
					original = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
						local handler = HUB_ENV.JSHubOnEmoteClick
						if handler and getnamecallmethod() == "FireServer" and typeof(self) == "Instance"
							and self.Name == "Clicked" and self.Parent and self.Parent.Name == "Emote" then
							task.defer(handler, (...))
						end
						return original(self, ...)
					end))
					HUB_ENV.JSHubEmoteClickHooked = true
				end

				HOOK_UNDO[#HOOK_UNDO + 1] = function()
					HUB_ENV.JSHubOnEmoteClick = nil
					for char in pairs(voices) do
						stopVoice(char)
					end
					for sound in pairs(gameSounds) do
						unmute(sound)
					end
					silent:Destroy()
				end
			else
				warn("[JumpShowdownHub] Scenario sound or animation not found.")
			end
		end

		----- Cancelled cutscene emotes: stop their sounds (real emotes and local ones, yours and other players') -----
		do
			-- Most VFX modules play their SFX outside their cleanup job, so it keeps going after a cancel.
			local END_MARGIN = 0.35 -- seconds from the end that still count as played through
			local GRACE = 0.2 -- time for an intro to hand over to its loop
			local BAN_SECONDS = 30 -- the module's timers can create more sounds after the cancel

			local idEmotes, hasSfx = {}, {} -- SoundId -> { emote = true }
			for _, module in ipairs(VFX:GetChildren()) do
				for _, d in ipairs(module:GetDescendants()) do
					if d:IsA("Sound") and d.SoundId ~= "" then
						idEmotes[d.SoundId] = idEmotes[d.SoundId] or {}
						idEmotes[d.SoundId][module.Name] = true
						hasSfx[module.Name] = true
					end
				end
			end

			local sounds = setmetatable({}, { __mode = "k" })
			local records = {} -- character -> { emote -> { natural, lostAt } }
			local banned = setmetatable({}, { __mode = "k" }) -- character -> { emote -> expiry }

			-- Modules put your own emote sounds in SoundService and other players' under their character.
			local function belongsTo(sound, char)
				if sound:IsDescendantOf(char) then
					return true
				end
				if char ~= me.Character then
					return false
				end
				for _, p in ipairs(Players:GetPlayers()) do
					if p ~= me and p.Character and sound:IsDescendantOf(p.Character) then
						return false
					end
				end
				return true
			end

			local function silence(sound)
				sounds[sound] = nil
				sound:Stop()
				sound:Destroy()
			end

			local function isPlaying(char, emote)
				local hum = char:FindFirstChildOfClass("Humanoid")
				local animator = hum and hum:FindFirstChildOfClass("Animator")
				for _, t in ipairs(animator and animator:GetPlayingAnimationTracks() or {}) do
					if t.IsPlaying and t.Animation and emoteOfAnim[t.Animation.AnimationId] == emote then
						return true
					end
				end
				return false
			end

			local function checkNew(sound)
				local emotes = sounds[sound] and idEmotes[sound.SoundId]
				if not emotes then
					return
				end
				for char, list in pairs(banned) do
					for emote, expiry in pairs(list) do
						if os.clock() >= expiry or isPlaying(char, emote) then
							list[emote] = nil
						elseif emotes[emote] and belongsTo(sound, char) then
							silence(sound)
							return
						end
					end
				end
			end

			local function watch(d)
				if d:IsA("Sound") then
					task.defer(function() -- the SoundId may be set after parenting
						if idEmotes[d.SoundId] then
							sounds[d] = true
							checkNew(d)
						end
					end)
				end
			end
			for _, root in ipairs({ workspace, SoundService, PlayerGui }) do
				track(root.DescendantAdded:Connect(watch))
				for _, d in ipairs(root:GetDescendants()) do
					if d:IsA("Sound") and idEmotes[d.SoundId] then
						sounds[d] = true
					end
				end
			end

			function emoteSfx.cut(char, emote)
				if not hasSfx[emote] then
					return
				end
				banned[char] = banned[char] or {}
				banned[char][emote] = os.clock() + BAN_SECONDS
				for sound in pairs(sounds) do
					local emotes = idEmotes[sound.SoundId]
					if emotes and emotes[emote] and belongsTo(sound, char) then
						silence(sound)
					end
				end
			end

			-- Your own cutscene emote sounds, for the volume slider.
			function emoteSfx.each(fn)
				local char = me.Character
				for sound in pairs(sounds) do
					if char and sound.Parent and belongsTo(sound, char) then
						fn(sound)
					end
				end
			end

			function emoteSfx.allow(char, emote)
				if banned[char] then
					banned[char][emote] = nil
				end
			end

			track(RunService.Heartbeat:Connect(function()
				local now = os.clock()
				local present = {}
				for _, p in ipairs(Players:GetPlayers()) do
					local char = p.Character
					-- Your local emotes are handled by stop().
					if char and not (p == me and HUB_ENV.JSEmoteBusy) then
						present[char] = true
						local playing = {} -- emote -> true when every track is about to end by itself
						local hum = char:FindFirstChildOfClass("Humanoid")
						local animator = hum and hum:FindFirstChildOfClass("Animator")
						for _, t in ipairs(animator and animator:GetPlayingAnimationTracks() or {}) do
							local emote = t.IsPlaying and t.Animation and emoteOfAnim[t.Animation.AnimationId]
							if emote and hasSfx[emote] then
								local ending = not t.Looped and t.Length > 0
									and t.Length - t.TimePosition <= END_MARGIN * math.max(t.Speed, 1)
								playing[emote] = playing[emote] ~= false and ending
							end
						end
						local list = records[char]
						for emote, natural in pairs(playing) do
							list = list or {}
							records[char] = list
							list[emote] = { natural = natural }
							emoteSfx.allow(char, emote)
						end
						for emote, rec in pairs(list or {}) do
							if playing[emote] == nil then
								rec.lostAt = rec.lostAt or now
								if now - rec.lostAt >= GRACE then
									list[emote] = nil
									if not rec.natural then
										emoteSfx.cut(char, emote)
									end
								end
							end
						end
					end
				end
				for char, list in pairs(records) do
					if not present[char] then
						records[char] = nil
						-- Dropped without a cut when a local emote takes over; cut when the character is gone.
						if not char.Parent then
							for emote, rec in pairs(list) do
								if not rec.natural then
									emoteSfx.cut(char, emote)
								end
							end
						end
					end
				end
			end))
		end

		----- The emote controls live in the panel on the game's emote wheel -----
		HUB_ENV.JSEmoteApi = { start = start, stop = stop, plan = plan, count = #names }
		autoFillWheel()
		HOOK_UNDO[#HOOK_UNDO + 1] = function()
			restoreWheel()
			stop()
			HUB_ENV.JSEmoteApi = nil
			for _, t in pairs(templates) do
				t:Destroy()
			end
		end
	end)()

end)()

-- =====================================================================================================================
-- Tab: Utility
-- =====================================================================================================================
local UtilTab = Window:CreateTab("Utility", 4483362458)

UtilTab:CreateSection("Respawn")

UtilTab:CreateButton({
	Name = "Instant Respawn (No Kill, No Void)",
	Callback = function()
		triggerInstantRespawn(true)
	end,
})

UtilTab:CreateButton({
	Name = "Respawn (Reset Character)",
	Callback = function()
		triggerReset()
	end,
})

addToggle(UtilTab, "Auto Void & Death Instant Respawn", "instantRespawn")
addSlider(UtilTab, "Void Respawn Y Threshold", "voidRespawnY", -500, -20, 10)
addToggle(UtilTab, "Ignore In Combat (Respawn & Instant Respawn)", "ignoreInCombatReset")
addToggle(UtilTab, "Instant Respawn Returns to Exact Spot", "instantRespawnInPlace")

UtilTab:CreateSection("Invisibility")

-- Not bound to the config: the Configs tab restores state.invisEnabled through setInvisibilityEnabled, which flips this toggle.
invisRayfieldToggle = UtilTab:CreateToggle({
	Name = "Invisibility",
	CurrentValue = false,
	Callback = function(val)
		setInvisibilityEnabled(val, true)
	end,
})

addToggle(UtilTab, "Show Top-Left Invisibility UI", "invisShowTopLeftUI", function()
	updateInvisHUDVisual()
end)
addSlider(UtilTab, "Ragdoll Underground Depth", "invisDepth", 15, 120, 5, nil, " studs")

UtilTab:CreateSection("FPS Unlocker (more FPS = more side dashes per second at cooldown 0)")

-- The cap is only touched after the unlocker has been switched on; turning it off puts the earlier cap back.
local capBeforeUnlock = nil

local function restoreFpsCap()
	if capBeforeUnlock and type(setfpscap) == "function" then
		pcall(setfpscap, capBeforeUnlock)
		capBeforeUnlock = nil
	end
end

local function applyFpsCap()
	if not state.fpsUnlock then
		restoreFpsCap()
		return
	end
	if type(setfpscap) ~= "function" then
		Rayfield:Notify({ Title = "FPS Unlocker", Content = "Executor has no setfpscap.", Duration = 3 })
		return
	end
	if not capBeforeUnlock then
		local ok, cap = pcall(function()
			return getfpscap()
		end)
		-- Without getfpscap the earlier cap is unknown; 0 means uncapped.
		capBeforeUnlock = ok and type(cap) == "number" and cap or 0
	end
	pcall(setfpscap, state.fpsCap)
end

addToggle(UtilTab, "FPS Unlocker", "fpsUnlock", function()
	applyFpsCap()
end)
addSlider(UtilTab, "FPS Cap", "fpsCap", 60, 1000, 10, function()
	if state.fpsUnlock then
		applyFpsCap()
	end
end)

UtilTab:CreateSection("Keybinds (click, then press a key; Esc = none)")

addKeybindButton(UtilTab, "Hide UI", "keyHide")
addKeybindButton(UtilTab, "Invisibility", "keyInvis")
addKeybindButton(UtilTab, "Respawn", "keyRespawn")
addKeybindButton(UtilTab, "Instant Respawn", "keyInstantRespawn")

UtilTab:CreateSection("Hub")

-- One switch for every Rayfield notification: the "Enjoying this UI library" prompt, hide/show hints and this script's messages.
addToggle(UtilTab, "Block All Notifications", "blockNotifs")

UtilTab:CreateButton({
	Name = "Rejoin Server",
	Callback = function()
		rejoinCurrentServer()
	end,
})


local destroyFinished = false

local function destroyHub()
	-- Save before the teardown below switches the toggles off.
	if CFG_MGR.saveSession then
		pcall(CFG_MGR.saveSession)
		CFG_MGR.saveSession = nil
	end
	if SCRIPT_DESTROYED then
		-- Already being torn down: a caller (a new copy of the hub) waits until that is done.
		while not destroyFinished do
			task.wait()
		end
		return
	end
	SCRIPT_DESTROYED = true
	local used = {
		noclip = state.noclip,
		antiRagdoll = state.antiRagdoll,
		lockOn = state.lockOnEnabled,
		fov = state.fovOverride,
		time = state.timeOverride,
	}

	-- 1. Switch every feature off through its own toggle callback so each one cleans up after itself.
	for _, b in pairs(CFG_MGR.bindings) do
		if b.kind == "Toggle" and b.obj and b.obj.Set and b ~= CFG_MGR.bindings.blockNotifs then
			pcall(function()
				b.obj:Set(false)
			end)
		end
	end
	pcall(setInvisibilityEnabled, false, false)
	for k, v in pairs(state) do
		if v == true and k ~= "blockNotifs" then
			state[k] = false
		end
	end
	pcall(clearESP)
	pcall(clearItemESP)
	pcall(destroyInvisGhost)

	-- 2. Let the still-connected loops run twice with everything off so they restore speeds, cooldown flags and attributes.
	RunService.Heartbeat:Wait()
	RunService.Heartbeat:Wait()

	local plr = getPlayerModule()
	local repAttrs = plr and plr.Replication and plr.Replication.Attributes
	if repAttrs then
		pcall(function()
			repAttrs:SetAttribute("DisabledClientCooldowns", false)
		end)
	end
	LocalPlayer:SetAttribute("AntiFling_Immunity", nil)
	local hum = LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
	if hum then
		if statBackup.jp ~= nil then
			hum.JumpPower = statBackup.jp
		end
	end
	restoreFpsCap()

	-- These do not rely on the toggle callbacks: the window may already be gone.
	pcall(RunService.UnbindFromRenderStep, RunService, "JSHubCamLock")
	pcall(HUB_FLIGHT.set, false)
	pcall(restoreNoclip)
	if used.antiRagdoll then
		restoreRagdollState()
	end
	if used.lockOn then
		pcall(function()
			getCombat().LockOn:reset_lock_on()
		end)
	end
	if used.fov and workspace.CurrentCamera then
		workspace.CurrentCamera.FieldOfView = 70
	end
	if used.time then
		Lighting.ClockTime = origLighting.ClockTime
	end
	pcall(function()
		local flight = ReplicatedStorage.BuildTools.FlightHandler.Flight
		flight.Idle.AnimationId = FLIGHT_ANIM_PRESETS["Default (PS Flight)"].Idle
		flight.Forward.AnimationId = FLIGHT_ANIM_PRESETS["Default (PS Flight)"].Forward
	end)

	-- 3. Put every wrapped game function back, then cut every connection this script made.
	for i = #HOOK_UNDO, 1, -1 do
		pcall(HOOK_UNDO[i])
	end
	table.clear(HOOK_UNDO)
	for _, c in ipairs(TRACKED_CONNS) do
		pcall(function()
			c:Disconnect()
		end)
	end
	table.clear(TRACKED_CONNS)

	-- 4. Remove leftover GUI and then the hub window itself.
	if invisHudGui then
		pcall(function()
			invisHudGui:Destroy()
		end)
	end
	for _, root in ipairs({ gethui and gethui() or nil, CoreGui, PlayerGui }) do
		local leftover = root and root:FindFirstChild("JSHubInvisHUD")
		if leftover then
			pcall(function()
				leftover:Destroy()
			end)
		end
	end

	-- 5. Rayfield's own click handler for the "Destroy GUI" button keeps touching that button's frame for roughly half
	-- a second after the callback returns. Destroying the window earlier throws "ElementIndicator is not a valid member".
	-- So: hide the window, wait for the handler to finish, then destroy the GUI in small batches per frame. Destroying
	-- thousands of rows (the Animation Asset list) in one frame is what froze the game for ~2s.
	local mainFrame = CFG_MGR.mainFrame
	local gui = mainFrame and mainFrame:FindFirstAncestorOfClass("ScreenGui") or nil
	if gui then
		pcall(function()
			gui.Enabled = false
		end)
	end
	task.wait(1)
	if gui and gui.Parent then
		local okD, desc = pcall(function()
			return gui:GetDescendants()
		end)
		if okD and type(desc) == "table" then
			local BATCH = 150
			local count = 0
			for i = #desc, 1, -1 do -- deepest descendants first
				pcall(desc[i].Destroy, desc[i])
				count += 1
				if count % BATCH == 0 then
					RunService.Heartbeat:Wait()
				end
			end
		end
	end
	pcall(function()
		Rayfield:Destroy()
	end)
	destroyFinished = true
	if HUB_ENV.JSHubDestroy == destroyHub then
		HUB_ENV.JSHubDestroy = nil
	end
end

HUB_ENV.JSHubDestroy = destroyHub

-- Another Rayfield script retires older windows by renaming them "Rayfield-Old" and destroying them, which would
-- leave this hub's features running with no window. Destroy the whole hub as soon as that happens.
do
	local hubGui = CFG_MGR.mainFrame and CFG_MGR.mainFrame:FindFirstAncestorOfClass("ScreenGui")
	if hubGui then
		local function onReplaced()
			if not SCRIPT_DESTROYED then
				task.spawn(destroyHub)
			end
		end
		track(hubGui:GetPropertyChangedSignal("Name"):Connect(onReplaced))
		track(hubGui.AncestryChanged:Connect(function()
			if not hubGui:IsDescendantOf(game) then
				onReplaced()
			end
		end))
		track(hubGui.Parent.ChildAdded:Connect(function(child)
			if child ~= hubGui and child:IsA("ScreenGui") and child.Name == "Rayfield" then
				onReplaced()
			end
		end))
	else
		warn("[JumpShowdownHub] Hub window not found; it cannot detect another Rayfield UI replacing it.")
	end
end

UtilTab:CreateButton({
	Name = "Destroy GUI (removes the whole script and all its effects)",
	Callback = function()
		task.spawn(destroyHub)
	end,
})


-- =====================================================================================================================
-- Tab: Quality (lighting, camera shake, cutscenes, plus everything from the old Visuals tab)
-- =====================================================================================================================
;(function() -- own function: a do-block here overflows the 200 local limit
	local QualityTab = Window:CreateTab("Quality", 4483362458)

	----- Lighting -----
	-- Each overridden property remembers the game's own value. If the game writes a new one (map change, day cycle)
	-- while an override is active, that new value becomes the one restored when the override is switched off.
	local saved = {}
	local hiddenAtmospheres = {}
	-- One table rather than separate locals: this scope is at Luau's limit of 200 local registers.
	local UI = { syncing = false } -- brightness slider state, World Scene values, Theme callbacks

	local function override(prop, compute)
		local entry = saved[prop]
		local current = Lighting[prop]
		if not entry then
			entry = { base = current }
			saved[prop] = entry
		elseif current ~= entry.written then
			entry.base = current
		end
		Lighting[prop] = compute(entry.base)
		entry.written = Lighting[prop]
	end

	local function release(prop)
		local entry = saved[prop]
		if entry then
			if Lighting[prop] == entry.written then
				Lighting[prop] = entry.base
			end
			saved[prop] = nil
		end
	end

	local function apply(prop, wanted, compute)
		if wanted then
			override(prop, compute)
		else
			release(prop)
		end
	end

	-- This game has an Atmosphere, which replaces the FogStart / FogEnd / FogColor fog while it is in Lighting.
	local function setAtmosphereHidden(hidden)
		if hidden then
			for _, child in ipairs(Lighting:GetChildren()) do
				if child:IsA("Atmosphere") then
					hiddenAtmospheres[child] = true
					child.Parent = nil
				end
			end
		elseif next(hiddenAtmospheres) then
			local gameAddedOne = Lighting:FindFirstChildOfClass("Atmosphere") ~= nil
			for atmosphere in pairs(hiddenAtmospheres) do
				if not gameAddedOne then
					pcall(function()
						atmosphere.Parent = Lighting
					end)
					gameAddedOne = true
				end
			end
			table.clear(hiddenAtmospheres)
		end
	end

	local function updateLighting()
		local noFog = state.noFog

		setAtmosphereHidden(noFog)
		-- One apply per property: a hub switch wins over the World Scene, which wins over the game's value.
		local scene = UI.sceneProps or {}
		for _, prop in ipairs({ "FogStart", "FogEnd" }) do
			apply(prop, noFog or scene[prop] ~= nil, function()
				return noFog and 100000 or scene[prop]
			end)
		end

		local noShadows = state.lowQuality or state.lowQualityFar
		apply("GlobalShadows", noShadows or scene.GlobalShadows ~= nil, function()
			return not noShadows and scene.GlobalShadows
		end)
		for _, prop in ipairs({
			"Ambient", "OutdoorAmbient", "ClockTime", "ExposureCompensation", "ColorShift_Top", "ColorShift_Bottom",
			"EnvironmentDiffuseScale", "EnvironmentSpecularScale", "FogColor", "GeographicLatitude", "ShadowSoftness",
		}) do
			local skip = prop == "ClockTime" and state.timeOverride
			if not skip then
				apply(prop, scene[prop] ~= nil, function()
					return scene[prop]
				end)
			end
		end
		apply("Brightness", state.brightnessValue >= 0 or scene.Brightness ~= nil, function()
			return state.brightnessValue >= 0 and state.brightnessValue or scene.Brightness
		end)

		-- While the slider is not overriding, keep it showing whatever the game currently uses.
		if state.brightnessValue < 0 and UI.slider then
			local current = Lighting.Brightness
			if current ~= UI.shown then
				UI.shown = current
				UI.syncing = true
				pcall(function()
					UI.slider:Set(current)
				end)
				UI.syncing = false
			end
		end
	end

	----- Camera: shakes and cutscenes -----
	-- The game's own two settings are not enough: many moves pass DontSupportCutsceneSetting to the camera rig or write
	-- the camera directly, and several effects shake the camera without the shared shaker. So game scripts' writes to
	-- the camera's CFrame / CameraType are filtered here by which script is writing.
	local guard = { original = nil, blockedAt = -math.huge, kinds = {} }
	local savedAttributes = {}
	local function want(key)
		-- An emote cutscene started from the Cosmetics tab is let through.
		if key == "noCutscene" and HUB_ENV.JSEmoteCutscene then
			return false
		end
		return state[key]
	end
	local HUB_SOURCE = debug.info(1, "s")

	-- Path of the game module whose function is writing. getcallingscript() is not usable here: it names the loader
	-- LocalScript that owns the thread (PlayerScriptsLoader, Scripts.Game), not the module that writes.
	local function writerSource()
		for level = 1, 12 do
			local source = debug.info(level, "s")
			if not source then
				break
			end
			if source ~= "" and source ~= "[C]" and source ~= HUB_SOURCE then
				return source
			end
		end
		return nil
	end

	local function classify(source)
		local name = string.match(source, "[^%.]+$") or source
		if name == "CameraShake" or string.find(source, ".CameraShake.", 1, true) or name == "camera_shake"
			or name == "Magic Rod" or name == "Human Transmutation"
			or (name == "EffectsModule" and string.find(source, "NewYears", 1, true))
			or (name == "Handgun" and string.find(source, ".Leon.", 1, true)) then
			return "shake"
		end
		-- Scripts that move the camera for normal play.
		if name == "LockOn" or name == "FreecamScript" or name == "spectate" or name == "Arcade" or name == "Boogie Woogie"
			or string.find(source, "CameraModule", 1, true) or string.find(source, "PlayerModule", 1, true)
			or string.find(source, "Modules%.Player%.Character$") or string.find(source, "Byakuya.Misc", 1, true)
			or string.find(source, "BuildTools", 1, true) or string.find(source, ".Commands.", 1, true) then
			return "allow"
		end
		return "other"
	end

	local function shouldBlock(camera, key, value)
		local source = writerSource()
		if not source then
			return false
		end
		local kind = guard.kinds[source]
		if not kind then
			kind = classify(source)
			guard.kinds[source] = kind
		end
		-- FOV is locked against every game script, including the ones allowed to move the camera.
		if key == "FieldOfView" then
			return want("noFovChange")
		end
		if kind == "allow" then
			return false
		end
		if key == "CameraType" then
			return want("noCutscene") and value == Enum.CameraType.Scriptable
		end
		if key == "CameraSubject" then
			local character = LocalPlayer.Character
			return want("noCutscene") and value ~= (character and character:FindFirstChildOfClass("Humanoid"))
		end
		if kind == "shake" then
			-- With only No Cutscenes on, shakes are left to the shake toggle.
			return want("noShake")
		end
		if want("noCutscene") then
			guard.blockedAt = os.clock()
			return true
		end
		-- No Shake alone: a foreign write while the player controls the camera is a shake or kick. Real cutscenes
		-- (CameraType Scriptable, or InCameraAnimation during their exit) are left alone.
		return want("noShake") and camera.CameraType == Enum.CameraType.Custom
			and not LocalPlayer:GetAttribute("InCameraAnimation")
	end

	local function installGuard()
		if guard.original then
			return true
		end
		if type(hookmetamethod) ~= "function"
			or type(checkcaller) ~= "function" or type(newcclosure) ~= "function" then
			return false
		end
		local original
		original = hookmetamethod(game, "__newindex", newcclosure(function(self, key, value)
			if (key == "CFrame" or key == "CameraType" or key == "FieldOfView" or key == "CameraSubject")
				and (state.noShake or state.noCutscene or state.noFovChange or state.noScreenFx)
				and not checkcaller() and self == workspace.CurrentCamera then
				local ok, block = pcall(shouldBlock, self, key, value)
				if ok and block then
					return
				end
			end
			return original(self, key, value)
		end))
		guard.original = original
		return true
	end

	local function removeGuard()
		if guard.original then
			hookmetamethod(game, "__newindex", guard.original)
			guard.original = nil
		end
	end

	-- Holds one of the game's setting attributes at a value and puts the player's own value back afterwards.
	local function forceAttribute(name, wanted, value)
		local current = LocalPlayer:GetAttribute(name)
		if wanted then
			if current ~= value then
				savedAttributes[name] = current
				LocalPlayer:SetAttribute(name, value)
			end
		elseif savedAttributes[name] ~= nil then
			LocalPlayer:SetAttribute(name, savedAttributes[name])
			savedAttributes[name] = nil
		end
	end

	local function lockedFov()
		return state.fovOverride and state.fovValue or 70
	end

	-- TweenService moves the FOV without going through __newindex, so the value is also put back when it changes.
	local function enforceFov()
		local camera = workspace.CurrentCamera
		if camera and want("noFovChange") and camera.FieldOfView ~= lockedFov() then
			camera.FieldOfView = lockedFov()
		end
	end

	local fovConn = nil
	local function watchCamera()
		if fovConn then
			fovConn:Disconnect()
			fovConn = nil
		end
		local camera = workspace.CurrentCamera
		if camera then
			fovConn = track(camera:GetPropertyChangedSignal("FieldOfView"):Connect(enforceFov))
		end
	end
	watchCamera()
	track(workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(watchCamera))

	local function updateCamera()
		forceAttribute("Camera_Shake", want("noShake"), 0)
		-- While a local emote runs it owns the Cutscenes attribute and restores it itself.
		if not HUB_ENV.JSEmoteBusy then
			forceAttribute("Cutscenes", want("noCutscene"), false)
		end
		-- The game's own photosensitivity setting already skips its damage pulses and colour flashes.
		forceAttribute("Epileptic_Mode", want("noFlash"), true)
		enforceFov()
		-- Cutscenes also animate the FOV; hold it while one is being blocked.
		local camera = workspace.CurrentCamera
		if camera and want("noCutscene") and os.clock() - guard.blockedAt < 0.25 then
			camera.FieldOfView = lockedFov()
		end
		if state.noScreenFx then
			local character = LocalPlayer.Character
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			if humanoid and humanoid.CameraOffset ~= Vector3.zero then
				humanoid.CameraOffset = Vector3.zero
			end
		end
	end

	----- Screen effects: post processing, full-screen overlays, letterbox bars -----
	local disabledEffects = {}

	-- "ColorCorrection" is the map's own grade; any other colour correction or bloom is a temporary flash.
	local function isFlashEffect(effect)
		return ((effect:IsA("ColorCorrectionEffect") and effect.Name ~= "ColorCorrection") or effect:IsA("BloomEffect"))
	end

	local function updatePostEffects()
		for _, root in ipairs({ Lighting, workspace.CurrentCamera }) do
			for _, effect in ipairs(root:GetChildren()) do
				if effect:IsA("PostEffect") and effect.Enabled
					and (state.noScreenFx or (state.noFlash and isFlashEffect(effect))
						or (UI.muteGrade and effect.Name == "ColorCorrection")) then
					disabledEffects[effect] = true
					effect.Enabled = false
				end
			end
		end
		for effect in pairs(disabledEffects) do
			if not effect.Parent then
				disabledEffects[effect] = nil
			elseif not (state.noScreenFx or (state.noFlash and isFlashEffect(effect))
				or (UI.muteGrade and effect.Name == "ColorCorrection")) then
				effect.Enabled = true
				disabledEffects[effect] = nil
			end
		end
	end

	-- Whole ScreenGuis are switched off instead of editing their contents, so switching the toggle back off shows
	-- exactly what the game has at that moment (no frame can get stuck on screen).
	local EFFECT_GUIS = { ImpactFrames = true, FXScreen = true, Darken = true, Videos = true }
	local screenGuis = {} -- [ScreenGui] = true
	-- Only objects big enough to cover the screen are checked per frame; size signals keep that set current.
	local watched = {} -- [GuiObject] = AbsoluteSize connection
	local bigOverlays = {} -- [GuiObject] = ScreenGui
	local menuGuis = setmetatable({}, { __mode = "k" }) -- ScreenGuis with buttons are real UI and are never touched
	local hiddenGuis = {} -- [ScreenGui] = true
	local overlayMode = ""
	local overlayConns = {}

	local function measureOverlay(object, gui)
		local camera = workspace.CurrentCamera
		if not camera then
			return
		end
		local size, viewport = object.AbsoluteSize, camera.ViewportSize
		local big = size.X >= viewport.X * 0.85 and size.Y >= viewport.Y * 0.85
		bigOverlays[object] = big and gui or nil
	end

	local function removeOverlayCandidate(object)
		if watched[object] then
			watched[object]:Disconnect()
			watched[object] = nil
		end
		bigOverlays[object] = nil
		screenGuis[object] = nil
	end

	local function addOverlayCandidate(object)
		local gui = object:IsA("ScreenGui") and object or object:FindFirstAncestorOfClass("ScreenGui")
		if not gui or string.sub(gui.Name, 1, 5) == "JSHub" then
			return
		end
		if object:IsA("GuiButton") then
			menuGuis[gui] = true
		elseif object == gui then
			screenGuis[gui] = true
		elseif object:IsA("Frame") or object:IsA("CanvasGroup") or object:IsA("ImageLabel")
			or object:IsA("VideoFrame") or object:IsA("ViewportFrame") then
			screenGuis[gui] = true
			removeOverlayCandidate(object)
			watched[object] = object:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
				measureOverlay(object, gui)
			end)
			measureOverlay(object, gui)
		end
	end

	-- True when the object is on screen right now and actually draws something.
	local function paints(object, gui)
		local node = object
		while node and node ~= gui do
			if node:IsA("GuiObject") and not node.Visible then
				return false
			end
			node = node.Parent
		end
		if object:IsA("VideoFrame") or object.BackgroundTransparency < 0.99 then
			return true
		end
		if object:IsA("ImageLabel") then
			return object.Image ~= "" and object.ImageTransparency < 0.99
		end
		return object:IsA("ViewportFrame") and object.ImageTransparency < 0.99
	end

	local function restoreOverlays()
		for gui in pairs(hiddenGuis) do
			pcall(function()
				gui.Enabled = true
			end)
		end
		table.clear(hiddenGuis)
		for _, conn in ipairs(overlayConns) do
			conn:Disconnect()
		end
		table.clear(overlayConns)
		for _, conn in pairs(watched) do
			conn:Disconnect()
		end
		table.clear(watched)
		table.clear(bigOverlays)
		table.clear(screenGuis)
		table.clear(menuGuis)
	end

	local function updateOverlays()
		local flash, everything = want("noFlash"), state.noScreenFx
		local mode = (flash and "F" or "") .. (everything and "E" or "")
		-- A changed combination starts over, so anything hidden only by the old one comes back.
		if mode ~= overlayMode then
			overlayMode = mode
			restoreOverlays()
		end
		if mode == "" then
			return
		end
		local playerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
		local camera = workspace.CurrentCamera
		if not playerGui or not camera then
			return
		end
		if #overlayConns == 0 then
			for _, object in ipairs(playerGui:GetDescendants()) do
				addOverlayCandidate(object)
			end
			overlayConns[1] = track(playerGui.DescendantAdded:Connect(addOverlayCandidate))
			overlayConns[2] = track(playerGui.DescendantRemoving:Connect(removeOverlayCandidate))
			overlayConns[3] = track(camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
				for object in pairs(watched) do
					local gui = object:FindFirstAncestorOfClass("ScreenGui")
					if gui then
						measureOverlay(object, gui)
					end
				end
			end))
		end

		for gui in pairs(hiddenGuis) do
			if not gui.Parent then
				hiddenGuis[gui] = nil
			elseif gui.Enabled then
				gui.Enabled = false
			end
		end

		local function canHide(gui)
			return not hiddenGuis[gui] and not menuGuis[gui] and gui.Parent ~= nil and gui.Enabled
		end
		local function hide(gui)
			hiddenGuis[gui] = true
			gui.Enabled = false
		end
		for gui in pairs(screenGuis) do
			if canHide(gui) and ((flash and EFFECT_GUIS[gui.Name]) or (everything and gui.Name == "BlackBars")) then
				hide(gui)
			end
		end
		if flash then
			for object, gui in pairs(bigOverlays) do
				if canHide(gui) and paints(object, gui) then
					hide(gui)
				end
			end
		end
	end

	-- Tab toggles reach this too, so switching one off restores immediately instead of on the next frame.
	local function updateScreen()
		updatePostEffects()
		updateOverlays()
	end

	local function onCameraToggle(enabled)
		if enabled and not installGuard() then
			warn("[JumpShowdownHub] Executor lacks hookmetamethod; only the game's own settings are forced.")
		end
		updateCamera()
		updateScreen()
	end

	RunService:BindToRenderStep("JSHubQuality", Enum.RenderPriority.Last.Value, function()
		updateLighting()
		updateCamera()
		updateScreen()
	end)

	HOOK_UNDO[#HOOK_UNDO + 1] = function()
		RunService:UnbindFromRenderStep("JSHubQuality")
		state.noFog, state.noShake, state.noCutscene = false, false, false
		state.brightnessValue = -1
		state.noFovChange, state.noFlash, state.noScreenFx = false, false, false
		updateLighting()
		updateCamera()
		updateScreen()
		restoreOverlays()
		removeGuard()
	end

	----- Low quality -----
	-- Visual only: no remote or game function is filtered, so moves run exactly as before.
	local setLowQuality
	do
		local hidden = setmetatable({}, { __mode = "k" }) -- instance -> { [property] = original value }
		local generation, instant = 0, false
		local FRAME_BUDGET = 0.004 -- seconds of work per frame while switching
		local conn, oldQualityLevel, oldWindShake
		local invisible = NumberSequence.new(1)

		local function change(inst, prop, value)
			local saved = hidden[inst]
			if not saved then
				saved = {}
				hidden[inst] = saved
			end
			if saved[prop] == nil then
				saved[prop] = inst[prop]
			end
			-- Written every time: a pooled effect coming back may have had the value reset by the game.
			inst[prop] = value
		end

		-- Folders that hold only effect objects. Their parts are hidden too, not just their particles.
		local EFFECT_FOLDERS = { "Debris", "PartCache", "Vfx" }
		local function inEffectFolder(inst)
			for _, name in ipairs(EFFECT_FOLDERS) do
				local folder = workspace:FindFirstChild(name)
				if folder and inst:IsDescendantOf(folder) then
					return true
				end
			end
			return false
		end

		local function inMap(inst)
			local map = workspace:FindFirstChild("Map")
			return map ~= nil and inst:IsDescendantOf(map)
		end

		-- Map changes follow the game's own Potato Mode, but are reversible: it destroys textures, this only hides them.
		-- A weather picked in the Theme section stays visible while a Low Quality switch is on.
		local function isChosenWeather(inst)
			if state.weatherChoice == "Game default" then
				return false
			end
			local visuals = workspace:FindFirstChild("Visuals")
			local node = inst
			while node and node ~= workspace do
				if node.Name == "RainEffects" and node.Parent == workspace.Terrain then
					return true
				end
				if node.Parent == visuals and (node.Name == "Snow" or node.Name == "DustStorm") then
					return true
				end
				node = node.Parent
			end
			return false
		end

		local function strip(inst)
			if isChosenWeather(inst) then
				return
			end
			if inst:IsA("ParticleEmitter") or inst:IsA("Trail") or inst:IsA("Beam") then
				-- Transparency rather than Enabled, because Emit() ignores Enabled.
				change(inst, "Transparency", invisible)
				-- Transparent particles are still simulated, so also stop them being produced.
				if inst:IsA("ParticleEmitter") then
					change(inst, "Rate", 0)
				elseif inst:IsA("Trail") then
					change(inst, "Enabled", false)
				end
			elseif inst:IsA("Smoke") or inst:IsA("Fire") or inst:IsA("Sparkles") then
				change(inst, "Enabled", false)
			elseif inst:IsA("BasePart") then
				-- Crater slabs and flying cubes are loose parts directly under Visuals; its models and folders are left alone.
				if inEffectFolder(inst) or inst.Parent == workspace:FindFirstChild("Visuals") then
					change(inst, "LocalTransparencyModifier", 1)
				elseif inMap(inst) and not inst:IsA("Terrain") then
					change(inst, "Material", Enum.Material.Plastic)
				end
			elseif inst:IsA("Decal") then
				-- Texture is a kind of Decal, so this covers both.
				if inEffectFolder(inst) or inMap(inst) or (inst.Parent and hidden[inst.Parent]) then
					change(inst, "Transparency", 1)
				end
			elseif inst:IsA("Light") then
				if inEffectFolder(inst) then
					change(inst, "Enabled", false)
				end
			end
		end

		-- Hiding an emitter after it appears can lose the race with Emit(), so the call itself is dropped while active.
		-- Both forms need covering: emitter:Emit(n), and task.delay(t, emitter.Emit, emitter, n).
		local emitHooked = false
		local function installEmitHook()
			if emitHooked or not (hookfunction and hookmetamethod and newcclosure and getnamecallmethod) then
				return
			end
			emitHooked = true

			local function blocked(object)
				return conn ~= nil and typeof(object) == "Instance" and object.ClassName == "ParticleEmitter"
			end

			local emit = Instance.new("ParticleEmitter").Emit
			local oldEmit
			oldEmit = hookfunction(emit, newcclosure(function(object, ...)
				if blocked(object) then
					return
				end
				return oldEmit(object, ...)
			end))

			local oldNamecall
			oldNamecall = hookmetamethod(game, "__namecall", newcclosure(function(object, ...)
				-- conn first: with Low Quality off, every namecall in the game skips the rest.
				if conn ~= nil and getnamecallmethod() == "Emit" and blocked(object) then
					return
				end
				return oldNamecall(object, ...)
			end))
		end

		-- A broken floor tile is moved about a billion studs up. It is put back on this client only; tiles have no
		-- collision, so this changes nothing but what is drawn.
		local tileConns = {}

		local function keepTile(tile)
			if not tile:IsA("BasePart") then
				return
			end
			local home = tile.Position.Y < 1e6 and tile.CFrame or nil
			tileConns[#tileConns + 1] = tile:GetPropertyChangedSignal("CFrame"):Connect(function()
				if tile.Position.Y < 1e6 then
					home = tile.CFrame
				elseif home then
					tile.CFrame = home
				end
			end)
		end

		local function watchTiles()
			local map = workspace:FindFirstChild("Map")
			local model = map and map:FindFirstChild("Model")
			local props = model and model:FindFirstChild("Props")
			local tiles = props and props:FindFirstChild("Tiles")
			if not tiles then
				return
			end
			tileConns[#tileConns + 1] = tiles.DescendantAdded:Connect(keepTile)
			for _, tile in ipairs(tiles:GetDescendants()) do
				keepTile(tile)
			end
		end

		local function unwatchTiles()
			for _, c in ipairs(tileConns) do
				c:Disconnect()
			end
			table.clear(tileConns)
		end

		-- Spread over frames: the map alone is tens of thousands of parts. A newer switch cancels an older pass.
		local function process(items, fn)
			generation += 1
			local mine = generation
			local function run()
				local started = os.clock()
				for _, item in ipairs(items) do
					if generation ~= mine then
						return
					end
					fn(item)
					if not instant and os.clock() - started > FRAME_BUDGET then
						task.wait()
						started = os.clock()
					end
				end
			end
			if instant then
				run()
			else
				task.spawn(run)
			end
		end

		local function restore(inst)
			local saved = hidden[inst]
			if not saved then
				return
			end
			for prop, value in pairs(saved) do
				pcall(function()
					inst[prop] = value
				end)
			end
			hidden[inst] = nil
		end

		-- Both switches share the clean-up; only the plain Low Quality one lowers the render quality level.
		setLowQuality = function()
			local on = state.lowQuality or state.lowQualityFar
			if on and not conn then
				local ok, err = pcall(installEmitHook)
				if not ok then
					warn("[JumpShowdownHub] Emit hook failed: " .. tostring(err))
				end
				conn = workspace.DescendantAdded:Connect(strip)
				watchTiles()
				oldWindShake = LocalPlayer:GetAttribute("WindShakeEnabled")
				LocalPlayer:SetAttribute("WindShakeEnabled", false)
				process(workspace:GetDescendants(), strip)
			elseif not on and conn then
				conn:Disconnect()
				conn = nil
				unwatchTiles()
				LocalPlayer:SetAttribute("WindShakeEnabled", oldWindShake)
				local items = {}
				for inst in pairs(hidden) do
					items[#items + 1] = inst
				end
				process(items, restore)
			end

			pcall(function()
				local rendering = settings().Rendering
				if state.lowQuality and not state.lowQualityFar then
					oldQualityLevel = oldQualityLevel or rendering.QualityLevel
					rendering.QualityLevel = Enum.QualityLevel.Level01
				elseif oldQualityLevel then
					rendering.QualityLevel = oldQualityLevel
					oldQualityLevel = nil
				end
			end)
		end

		-- On unload everything must be restored before the script is gone, so no frame spreading.
		HOOK_UNDO[#HOOK_UNDO + 1] = function()
			instant = true
			state.lowQuality, state.lowQualityFar = false, false
			setLowQuality()
		end
	end

	----- Theme: local weather -----
	-- Drives the game's own client weather script through the same workspace attributes the server uses.
	-- Attribute writes made here stay on this client.
	do
		local NAMES = { "Rain", "Snow", "Duststorm", "CustomLightingScene" }
		local PRESETS = {
			["No weather"] = { Rain = false, Snow = false, Duststorm = false, CustomLightingScene = "Default" },
			Rain = { Rain = true, Snow = false, Duststorm = false, CustomLightingScene = "Default" },
			Snow = { Rain = false, Snow = true, Duststorm = false, CustomLightingScene = "Snow" },
			Sandstorm = { Rain = false, Snow = false, Duststorm = true, CustomLightingScene = "Duststorm" },
			Tornado = { Rain = false, Snow = false, Duststorm = false, CustomLightingScene = "Tornado" },
		}
		local server, serverSetting, wanted = nil, nil, nil
		local generation = 0
		for _, name in ipairs(NAMES) do
			track(workspace:GetAttributeChangedSignal(name):Connect(function()
				local value = workspace:GetAttribute(name)
				if wanted and value ~= wanted[name] then
					server[name] = value -- the server changed it: remember that, then keep the local choice
					workspace:SetAttribute(name, wanted[name])
				end
			end))
		end

		UI.applyWeather = function(choice)
			generation += 1
			local mine = generation
			wanted = nil
			local preset = PRESETS[choice]
			if not preset then
				if server then
					for _, name in ipairs(NAMES) do
						workspace:SetAttribute(name, server[name])
					end
					LocalPlayer:SetAttribute("Weather", serverSetting)
					server = nil
				end
				return
			end
			if not server then
				server = {}
				for _, name in ipairs(NAMES) do
					server[name] = workspace:GetAttribute(name)
				end
				serverSetting = LocalPlayer:GetAttribute("Weather")
			end
			LocalPlayer:SetAttribute("Weather", true)
			task.spawn(function()
				-- Off first, so weather that is already running restarts with fresh, visible effects.
				workspace:SetAttribute("Rain", false)
				workspace:SetAttribute("Snow", false)
				workspace:SetAttribute("Duststorm", false)
				task.wait(0.2)
				if mine ~= generation then
					return
				end
				wanted = preset
				for _, name in ipairs(NAMES) do
					workspace:SetAttribute(name, preset[name])
				end
			end)
		end

	end

	HOOK_UNDO[#HOOK_UNDO + 1] = function()
		state.weatherChoice = "Game default"
		UI.applyWeather(state.weatherChoice)
	end

	----- Theme: world scene -----
	-- Puts the sky and lighting from the game's own ultimate cutscenes over the current map, on this client only.
	do
		local SCENES = {
			["Edgerunner Moon (Earth in the sky)"] = {
				path = { "Edgerunner", "One Last Showdown", "Lighting" },
				props = {
					Ambient = Color3.fromRGB(70, 70, 70),
					OutdoorAmbient = Color3.fromRGB(53, 51, 46),
					ClockTime = 14.5,
				},
			},
			-- Lighting of Legendary Fixer's ultimate, read from the game's assets (place version 11161).
			["Red Mist Ultimate (black and white)"] = {
				path = { "Gebura Red Mist", "Ultimate", "Environment" },
				attributeProps = true, -- Lighting values are stored as attributes on the Environment folder
				-- The ultimate sets this in code, not in the folder.
				props = { ExposureCompensation = -3 },
				clouds = true,
				muteGrade = true, -- the ultimate switches the map's own colour grade off
				grayMap = true, -- also drains the colour from the map and terrain; characters are left alone
			},
		}
		-- Blur and depth of field are left out: in the cutscene they serve the camera shots.
		local CLASSES = { "Sky", "Atmosphere", "ColorCorrectionEffect", "BloomEffect", "SunRaysEffect" }
		local added, removed = {}, {}

		local function clearScene()
			UI.sceneProps = nil
			if UI.restoreColors then
				UI.restoreColors()
			end
			if UI.muteGrade then
				UI.muteGrade = false
				updatePostEffects()
			end
			for _, inst in ipairs(added) do
				inst:Destroy()
			end
			table.clear(added)
			for _, inst in ipairs(removed) do
				-- If the game has made a new one in the meantime, keep the new one.
				local home = inst:IsA("Clouds") and workspace.Terrain or Lighting
				if not home:FindFirstChildOfClass(inst.ClassName) then
					pcall(function()
						inst.Parent = home
					end)
				end
			end
			table.clear(removed)
		end

		local function toGray(color)
			local value = color.R * 0.299 + color.G * 0.587 + color.B * 0.114
			return Color3.new(value, value, value)
		end

		UI.grayOut = function()
			local parts, materials = {}, {}
			local function grayPart(part)
				if part:IsA("BasePart") and parts[part] == nil then
					parts[part] = part.Color
					part.Color = toGray(part.Color)
				end
			end
			local map = workspace:FindFirstChild("Map")
			if map then
				for _, part in ipairs(map:GetDescendants()) do
					grayPart(part)
				end
			end
			-- Parts streamed in, rebuilt or brought by a map change while the scene is on.
			local connection = workspace.DescendantAdded:Connect(function(object)
				if object:IsA("BasePart") and object:FindFirstAncestor("Map") then
					grayPart(object)
				end
			end)

			local terrain = workspace.Terrain
			for _, material in ipairs(Enum.Material:GetEnumItems()) do
				-- Only terrain materials have a colour; the rest raise an error.
				local ok, color = pcall(terrain.GetMaterialColor, terrain, material)
				if ok then
					materials[material] = color
					terrain:SetMaterialColor(material, toGray(color))
				end
			end

			-- The ultimate's atmosphere is blue-tinted.
			for _, inst in ipairs(added) do
				if inst:IsA("Atmosphere") then
					inst.Color = toGray(inst.Color)
					inst.Decay = toGray(inst.Decay)
				end
			end

			UI.restoreColors = function()
				UI.restoreColors = nil
				connection:Disconnect()
				for part, color in pairs(parts) do
					part.Color = color
				end
				for material, color in pairs(materials) do
					terrain:SetMaterialColor(material, color)
				end
			end
		end

		UI.applyScene = function(choice)
			clearScene()
			local scene = SCENES[choice]
			if scene then
				local folder = ReplicatedStorage:FindFirstChild("Modules")
				for _, name in ipairs({ "Player", "Replication", "VFX", table.unpack(scene.path) }) do
					folder = folder and folder:FindFirstChild(name)
				end
				if not folder then
					Rayfield:Notify({ Title = "World Scene", Content = "That scene's assets were not found.", Duration = 4 })
				else
					for _, template in ipairs(folder:GetChildren()) do
						local isClouds = scene.clouds and template:IsA("Clouds")
						if isClouds or table.find(CLASSES, template.ClassName) then
							local home = isClouds and workspace.Terrain or Lighting
							if isClouds or template:IsA("Sky") or template:IsA("Atmosphere") then
								for _, old in ipairs(home:GetChildren()) do
									if old.ClassName == template.ClassName and not table.find(added, old) then
										table.insert(removed, old)
										old.Parent = nil
									end
								end
							end
							local copy = template:Clone()
							copy.Parent = home
							table.insert(added, copy)
						end
					end

					local props = scene.attributeProps and folder:GetAttributes() or {}
					for prop, value in pairs(scene.props) do
						props[prop] = value
					end
					UI.sceneProps = props
					UI.muteGrade = scene.muteGrade == true

					if scene.grayMap then
						UI.grayOut()
					end
				end
			end
			updateLighting()
		end
	end

	HOOK_UNDO[#HOOK_UNDO + 1] = function()
		state.worldScene = "Normal"
		UI.applyScene(state.worldScene)
	end

	----- UI -----
	QualityTab:CreateSection("Theme")
	addDropdown(QualityTab, "Weather", "weatherChoice", { "Game default", "No weather", "Rain", "Snow", "Sandstorm", "Tornado" }, false, UI.applyWeather)
	addDropdown(
		QualityTab,
		"World Scene",
		"worldScene",
		{ "Normal", "Edgerunner Moon (Earth in the sky)", "Red Mist Ultimate (black and white)" },
		false,
		UI.applyScene
	)
	QualityTab:CreateSection("Graphics")
	addToggle(QualityTab, "Low Quality (no effects)", "lowQuality", setLowQuality)
	addToggle(QualityTab, "Low Quality, Keep My Render Distance", "lowQualityFar", setLowQuality)

	QualityTab:CreateSection("Display")

	local SCREEN_KEYS = { "noShake", "noCutscene", "noFovChange", "noFlash" }
	local screenToggles = {}
	local masterSwitching = false

	-- Switched on in the middle of a cutscene: hand the camera back right away.
	local function releaseCutsceneCamera(val)
		local camera = workspace.CurrentCamera
		if val and camera and LocalPlayer:GetAttribute("InCameraAnimation") then
			camera.CameraType = Enum.CameraType.Custom
		end
	end

	local function setFromMaster(key, value)
		masterSwitching = true
		local toggle = screenToggles[key]
		if toggle then
			pcall(function()
				toggle:Set(value)
			end)
		end
		masterSwitching = false
		state[key] = value
	end

	addToggle(QualityTab, "No Screen Effects (everything below + blur)", "noScreenFx", function(val)
		if SCRIPT_DESTROYED then
			return
		end
		if val then
			local remember = next(state.screenMemory) == nil
			for _, key in ipairs(SCREEN_KEYS) do
				if remember then
					state.screenMemory[key] = state[key] == true
				end
				setFromMaster(key, true)
			end
		else
			for _, key in ipairs(SCREEN_KEYS) do
				if state.screenMemory[key] ~= nil then
					setFromMaster(key, state.screenMemory[key] == true)
				end
			end
			table.clear(state.screenMemory)
		end
		onCameraToggle(val)
		releaseCutsceneCamera(val)
		updateScreen()
	end)

	local function addScreenToggle(name, key, onChange)
		screenToggles[key] = addToggle(QualityTab, name, key, function(val)
			-- A click of your own while the master is on is what gets restored when it goes off.
			if state.noScreenFx and not masterSwitching then
				state.screenMemory[key] = val
			end
			onChange(val)
		end)
	end

	addScreenToggle("Disable ALL Screen Shake", "noShake", onCameraToggle)
	addScreenToggle("True No Cutscenes", "noCutscene", function(val)
		onCameraToggle(val)
		releaseCutsceneCamera(val)
	end)
	addScreenToggle("No FOV Change (game can't change your FOV)", "noFovChange", function(val)
		onCameraToggle(val)
		if not val and not state.fovOverride and workspace.CurrentCamera then
			workspace.CurrentCamera.FieldOfView = 70
		end
	end)
	addScreenToggle("No Screen Flashing", "noFlash", function()
		updateCamera()
		updateScreen()
	end)

	-- Toggles that start on never run their callback, so the camera filter is installed here.
	if state.noShake or state.noCutscene then
		onCameraToggle(true)
	end

	QualityTab:CreateSection("Lighting")
	addToggle(QualityTab, "No Fog", "noFog")
	-- No toggle: moving the slider overrides at once, putting it back on the game's value hands control back.
	local gameBrightness = Lighting.Brightness
	UI.shown = gameBrightness
	UI.syncing = true
	UI.slider = QualityTab:CreateSlider({
		Name = "Brightness",
		Range = { 0, math.max(10, math.ceil(gameBrightness)) },
		Increment = 0.1,
		Suffix = "",
		CurrentValue = gameBrightness,
		Callback = function(val)
			if UI.syncing then
				return
			end
			local entry = saved.Brightness
			local default = entry and entry.base or Lighting.Brightness
			if math.abs(val - default) < 0.05 then
				state.brightnessValue = -1
			else
				state.brightnessValue = val
			end
			updateLighting()
		end,
	})
	UI.syncing = false
	-- Config loading goes through this wrapper so a saved -1 means "game default" instead of being sent to the slider.
	reg("brightnessValue", "Slider", {
		Set = function(_, v)
			if v < 0 then
				state.brightnessValue = -1
				UI.shown = nil
				updateLighting()
			else
				UI.slider:Set(v)
			end
		end,
	})

	QualityTab:CreateSection("Camera & Time")
	addToggle(QualityTab, "Override FOV", "fovOverride", function(val)
		if not val and workspace.CurrentCamera then
			workspace.CurrentCamera.FieldOfView = 70
		end
	end)
	addSlider(QualityTab, "Field of View", "fovValue", 70, 120, 1)

	addToggle(QualityTab, "Override Time of Day", "timeOverride", function(val)
		if not val then
			Lighting.ClockTime = origLighting.ClockTime
		end
	end)
	addSlider(QualityTab, "Time of Day (0 = midnight, 12 = noon)", "clockTimeValue", 0, 24, 0.25, function(val)
		if state.timeOverride then
			Lighting.ClockTime = val
		end
	end, " h")
end)()

-- Tab 7: Configs (Save & Load Hub Settings to File)
do
	local ConfigTab = Window:CreateTab("Configs", 4483362458)
	ConfigTab:CreateSection("Config Files")

	local function ensureConfigFolder()
		if makefolder and isfolder and not isfolder(CFG_MGR.folder) then
			pcall(makefolder, CFG_MGR.folder)
		end
	end
	ensureConfigFolder()

	local function getConfigNames()
		ensureConfigFolder()
		local names = {}
		if listfiles then
			local ok, files = pcall(listfiles, CFG_MGR.folder)
			if ok and type(files) == "table" then
				for _, path in ipairs(files) do
					local fname = tostring(path):match("([^/\\]+)%.json$")
					if fname then
						table.insert(names, fname)
					end
				end
			end
		end
		if #names == 0 then
			table.insert(names, "None Saved")
		end
		return names
	end

	local function sanitizeName(raw)
		local s = tostring(raw or "default"):gsub("[^%w_%-%s]", ""):gsub("^%s+", ""):gsub("%s+$", "")
		return (s ~= "" and s) or "default"
	end

	local function saveConfigByName(name)
		if not writefile then
			Rayfield:Notify({ Title = "Configs", Content = "Executor does not support writefile.", Duration = 3 })
			return false
		end
		ensureConfigFolder()
		local clean = sanitizeName(name)
		local payload = {}
		for k, v in pairs(state) do
			if k ~= "spectateItem" then
				payload[k] = v
			end
		end
		local ok, encoded = pcall(function()
			return HttpService:JSONEncode(payload)
		end)
		if ok and encoded then
			writefile(CFG_MGR.folder .. "/" .. clean .. ".json", encoded)
			CFG_MGR.selectedConfig = clean
			Rayfield:Notify({ Title = "Configs", Content = "Saved config: " .. clean, Duration = 3 })
			return true
		end
		return false
	end

	local applyConfig
	local function loadConfigByName(name, silent)
		if not (readfile and isfile) then
			if not silent then
				Rayfield:Notify({ Title = "Configs", Content = "Executor does not support readfile.", Duration = 3 })
			end
			return false
		end
		local clean = sanitizeName(name)
		if clean == "None Saved" then
			return false
		end
		local path = CFG_MGR.folder .. "/" .. clean .. ".json"
		if not isfile(path) then
			if not silent then
				Rayfield:Notify({ Title = "Configs", Content = "Config not found: " .. clean, Duration = 3 })
			end
			return false
		end
		local okRead, raw = pcall(readfile, path)
		local okDec, decoded = pcall(function()
			return okRead and HttpService:JSONDecode(raw) or nil
		end)
		if not okDec or type(decoded) ~= "table" then
			return false
		end
		applyConfig(decoded, false)
		if not silent then
			Rayfield:Notify({ Title = "Configs", Content = "Loaded config: " .. clean, Duration = 3 })
		end
		return true
	end

	-- onlyChanged skips values that already match, so restoring does not fire callbacks for nothing.
	function applyConfig(decoded, onlyChanged)
		-- Every key is checked against the type of the default so a damaged file cannot put a wrong type into state.
		-- Applied first: the animation list depends on the category, and the four screen toggles load after their master.
		local ORDER = { "animCategory", "noScreenFx" }
		local function applyKey(k, v)
			if state[k] == nil or type(v) ~= type(state[k]) then
				return
			end
			if onlyChanged and HttpService:JSONEncode({ state[k] }) == HttpService:JSONEncode({ v }) then
				return
			end
			state[k] = v
			local b = CFG_MGR.bindings[k]
			if b and b.obj and b.obj.Set then
				pcall(function()
					if b.kind == "Color" then
						b.obj:Set(Color3.fromHex(v))
					elseif b.kind == "Dropdown" then
						b.obj:Set(type(v) == "table" and v or { v })
					elseif b.kind == "Input" then
						b.obj:Set(tostring(v))
					else
						b.obj:Set(v)
					end
				end)
			end
		end
		for _, k in ipairs(ORDER) do
			if decoded[k] ~= nil then
				applyKey(k, decoded[k])
			end
		end
		for k, v in pairs(decoded) do
			if not table.find(ORDER, k) then
				applyKey(k, v)
			end
		end
		-- Loading the toggles above overwrote the remembered values; put the saved ones back.
		if type(decoded.screenMemory) == "table" then
			applyKey("screenMemory", decoded.screenMemory)
		end
		-- Configs saved by the previous version kept these two as separate toggles.
		if decoded.allClientNoCooldown == true or decoded.noWallRunCooldown == true then
			local merged = type(decoded.infDashes) == "table" and table.clone(decoded.infDashes) or {}
			if decoded.allClientNoCooldown == true and not table.find(merged, "Everything") then
				table.insert(merged, "Everything")
			end
			if decoded.noWallRunCooldown == true and not table.find(merged, "Wall Run") then
				table.insert(merged, "Wall Run")
			end
			applyKey("infDashes", merged)
		end
		-- In older configs "fullbright" also removed the fog.
		if decoded.fullbright == true and decoded.noFog == nil then
			applyKey("noFog", true)
		end
		-- Older configs stored a single behind distance.
		if type(decoded.stickOffset) == "number" and decoded.stickZ == nil then
			state.stickZ = decoded.stickOffset
		end
		syncStickSlider()
		if decoded.invisEnabled ~= nil then
			setInvisibilityEnabled(decoded.invisEnabled == true, false)
		end
		if decoded.invisShowTopLeftUI ~= nil then
			updateInvisHUDVisual()
		end
		-- Values that have no control of their own: key binds, ESP window colour and open state, hub window size.
		refreshKeyLabels()
		ESP_WIN.applyTheme()
		if state.espWindowOpen ~= (ESP_WIN.gui ~= nil) then
			ESP_WIN.toggle()
		end
		if HUB_LAYOUT.apply then
			HUB_LAYOUT.apply(state.uiW, state.uiH)
		end
		if isAnyVelMultOverOne() or state.invisEnabled then
			LocalPlayer:SetAttribute("AntiFling_Immunity", true)
		end
	end

	ConfigTab:CreateInput({
		Name = "Config Name",
		PlaceholderText = "default",
		RemoveTextAfterFocusLost = false,
		Callback = function(txt)
			CFG_MGR.configName = txt
		end,
	})

	local ConfigDropdown = ConfigTab:CreateDropdown({
		Name = "Saved Configs",
		Options = getConfigNames(),
		CurrentOption = { getConfigNames()[1] },
		MultipleOptions = false,
		Callback = function(opt)
			CFG_MGR.selectedConfig = type(opt) == "table" and opt[1] or opt
		end,
	})
	CFG_MGR.selectedConfig = getConfigNames()[1]

	ConfigTab:CreateButton({
		Name = "Save Config",
		Callback = function()
			if saveConfigByName(CFG_MGR.configName) then
				local opts = getConfigNames()
				pcall(function()
					ConfigDropdown:Refresh(opts, { CFG_MGR.selectedConfig })
				end)
			end
		end,
	})

	ConfigTab:CreateButton({
		Name = "Load Selected Config",
		Callback = function()
			loadConfigByName(CFG_MGR.selectedConfig, false)
		end,
	})

	ConfigTab:CreateButton({
		Name = "Refresh Config List",
		Callback = function()
			local opts = getConfigNames()
			CFG_MGR.selectedConfig = opts[1]
			pcall(function()
				ConfigDropdown:Refresh(opts, { opts[1] })
			end)
		end,
	})

	ConfigTab:CreateButton({
		Name = "Delete Selected Config",
		Callback = function()
			local target = sanitizeName(CFG_MGR.selectedConfig)
			local path = CFG_MGR.folder .. "/" .. target .. ".json"
			if delfile and isfile and isfile(path) then
				pcall(delfile, path)
				local opts = getConfigNames()
				CFG_MGR.selectedConfig = opts[1]
				pcall(function()
					ConfigDropdown:Refresh(opts, { opts[1] })
				end)
				Rayfield:Notify({ Title = "Configs", Content = "Deleted config: " .. target, Duration = 3 })
			end
		end,
	})

	ConfigTab:CreateButton({
		Name = "Set Selected as Auto-Load",
		Callback = function()
			if writefile and CFG_MGR.selectedConfig and CFG_MGR.selectedConfig ~= "None Saved" then
				ensureConfigFolder()
				writefile(CFG_MGR.autoloadFile, sanitizeName(CFG_MGR.selectedConfig))
				Rayfield:Notify({ Title = "Configs", Content = "Auto-load set to: " .. sanitizeName(CFG_MGR.selectedConfig), Duration = 3 })
			end
		end,
	})

	ConfigTab:CreateButton({
		Name = "Clear Auto-Load",
		Callback = function()
			if delfile and isfile and isfile(CFG_MGR.autoloadFile) then
				pcall(delfile, CFG_MGR.autoloadFile)
				Rayfield:Notify({ Title = "Configs", Content = "Cleared auto-load config.", Duration = 3 })
			end
		end,
	})

	-- Settings are remembered without a file: in the executor's global table (running the script again) and in the
	-- client's teleport settings (rejoin or server hop). Both are gone once Roblox is closed. Only values that differ
	-- from this version's defaults are kept, so an updated script keeps your changes and its new defaults.
	;(function()
		local TeleportService = game:GetService("TeleportService")
		local KEY = "JSHubSettings"
		local function encode(v)
			return HttpService:JSONEncode({ v })
		end
		local defaults = {}
		for k, v in pairs(state) do
			defaults[k] = encode(v)
		end

		local stored = HUB_ENV.JSHubSettings
		if type(stored) ~= "string" then
			local ok, value = pcall(TeleportService.GetTeleportSetting, TeleportService, KEY)
			stored = ok and value or nil
		end

		local last
		local function save()
			local changed = {}
			for k, v in pairs(state) do
				if k ~= "spectateItem" and encode(v) ~= defaults[k] then
					changed[k] = v
				end
			end
			local ok, text = pcall(HttpService.JSONEncode, HttpService, changed)
			if ok and text ~= last then
				last = text
				HUB_ENV.JSHubSettings = text
				pcall(TeleportService.SetTeleportSetting, TeleportService, KEY, text)
			end
		end

		-- After the window has settled and after a file auto-load, so the newest choices win.
		task.delay(1.5, function()
			if SCRIPT_DESTROYED then
				return
			end
			if type(stored) == "string" and stored ~= "" then
				local ok, err = pcall(function()
					applyConfig(HttpService:JSONDecode(stored), true)
				end)
				if not ok then
					warn("[JumpShowdownHub] saved settings were not restored: " .. tostring(err))
					return -- keep what is stored instead of overwriting it
				end
			end
			CFG_MGR.saveSession = save
			while CFG_MGR.saveSession == save and not SCRIPT_DESTROYED do
				save()
				task.wait(1)
			end
		end)
	end)()

	if readfile and isfile and isfile(CFG_MGR.autoloadFile) then
		local okAuto, autoName = pcall(readfile, CFG_MGR.autoloadFile)
		if okAuto and type(autoName) == "string" and autoName ~= "" then
			task.defer(function()
				loadConfigByName(autoName, true)
				-- Auto QTE is always on at start, whatever the saved config says.
				CFG_MGR.bindings.autoQTE.obj:Set(true)
				state.autoQTE = true
			end)
		end
	end
end

-- Repair legacy Rayfield tab hit-targets after every tab has been constructed.
local function repairRayfieldTabHitTargets()
	local roots = { CoreGui, PlayerGui }
	if type(gethui) == "function" then
		local ok, guiRoot = pcall(gethui)
		if ok and guiRoot then
			table.insert(roots, 1, guiRoot)
		end
	end

	local visited = {}
	for _, rootGui in ipairs(roots) do
		if rootGui and not visited[rootGui] then
			visited[rootGui] = true
			for _, obj in ipairs(rootGui:GetDescendants()) do
				if obj.Name == "TabList" and obj:IsA("GuiObject") then
					obj.Active = true
					for _, tabButton in ipairs(obj:GetChildren()) do
						if tabButton:IsA("GuiObject") and tabButton.Name ~= "Placeholder" then
							local hitTarget = tabButton:FindFirstChild("Interact", true)
							if hitTarget and hitTarget:IsA("GuiButton") then
								hitTarget.Visible = true
								hitTarget.Active = true
								hitTarget.Selectable = false
								hitTarget.Modal = false
								hitTarget.ZIndex = math.max(hitTarget.ZIndex, tabButton.ZIndex + 1)
							end
						end
					end
				end
			end
		end
	end
end

task.defer(function()
	task.wait(0.75)
	pcall(repairRayfieldTabHitTargets)
end)
