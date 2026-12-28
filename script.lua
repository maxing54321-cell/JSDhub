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

	state.shoutCount = math.min(8, #ids) -- the game's own wheel size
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
-- Tab: Max's Blocker (auto block / auto counter)
-- Everything lives inside one function so it adds no top-level locals to the hub.
-- =====================================================================================================================
xpcall(function()
	local BlockerTab = Window:CreateTab("Max's Blocker", 4483362458)
	local VirtualInputManager = game:GetService("VirtualInputManager")

	local BLOCK_KEY = Enum.KeyCode.F -- used when the game's own Block bind can't be read
	local REBLOCK_GAP = 0.03
	local MAX_REBLOCKS = 3
	local COUNTER_HOLD = 0.1
	local PREDICT_MAX_AGE = 1.5
	local PREDICT_RUN_IN = 30
	local BOX_BACK = 1.5
	local NAME_MATCHES = { "m1" }

	local CFG = {
		BOX_STRETCH_PADDING = 0.05,
		BOX_STRETCH_MAX = 15,
		BOX_STRETCH_MIN_SPEED = 3,
		BOX_STRAIGHT_RATIO = 0.6,
		BOX_SIDE_MIN_SPEED = 6,
		BOX_SIDE_RATIO = 0.6,
		BOX_SIDE_MAX = 15,
		BOX_FALL_MIN_SPEED = 5,
		BOX_FALL_MAX = 15,
		BOX_TURN_MIN_SPEED = 1,
		BOX_TURN_MAX = 8,
		DASH_IDS = { ["16482641019"] = true, ["16482659401"] = true },
		EXTRA_DELAY_IDS = {
			["111747193704363"] = 0.13,
			["117323653713532"] = 0.05,
			["138868874756378"] = 0.08,
		},
		DASH_HOLD = 0.15,
		DASH_EXTRA_WIDTH = 3,
		DASH_EXTRA_LENGTH = 2,
		DASH_EXTRA_BACK = 4,
		DASH_EXTRA_DOWN = 3,
	}

	-- Names, order, head images and glow colours as read from the game's character menu (place version 11172).
	-- id = the game's internal character name. counters = move names as they appear in your live moveset.
	local CHARACTERS = {
		{ id = "Jimpee", name = "Jimpee", head = 17189234841, color = { 43, 117, 255 } },
		{ id = "Gojo", name = "Unsealed Sorcerer", head = 83786135201265, color = { 43, 117, 255 } },
		{ id = "Accelerator", name = "Unhinged Esper", head = 111176988430712, color = { 169, 49, 255 } },
		{ id = "Reigen", name = "Greatest Psychic", head = 105614045113235, color = { 90, 255, 115 }, counters = { "Emotional Damage" } },
		{ id = "Reigen2", name = "Greatest Fraud", head = 105614045113235, color = { 147, 255, 154 }, counters = { "Emotional Damage" } },
		{ id = "Kratos", name = "Unwanted God", head = 134067514540526, color = { 255, 124, 64 } },
		{ id = "Chara", name = "Cursed Child", head = 85316557846229, color = { 181, 53, 53 } },
		{ id = "Mori", name = "Godly Highschooler", head = 121021627605403, color = { 8, 140, 255 }, counters = { "Triple Kick Counter", "Godlike Clash" } },
		{ id = "Edward", name = "Short Alchemist", head = 87902082094634, color = { 255, 206, 108 } },
		{ id = "Edgerunner", name = "Edgerunner", head = 90858281260556, color = { 251, 255, 0 }, counters = { "Sandevistan Counter" } },
		{ id = "Guts", name = "Hundred Man Slayer", head = 123583721063278, color = { 63, 63, 63 } },
		{ id = "Byakuya", name = "Sixth Captain", head = 94732474573715, color = { 234, 152, 255 }, counters = { "Shunpo Stance" } },
		{ id = "Mithrix", name = "King of Nothing", head = 114215104549068, color = { 171, 228, 248 } },
		{ id = "GeburaRedMist", name = "Legendary Fixer", head = 81824650773495, color = { 170, 63, 49 } },
		{ id = "Anubis", name = "Living Blade", head = 130648638148519, color = { 232, 56, 255 }, counters = { "Evil Spirit" } },
		{ id = "Hornet", name = "Silk Weaver", head = 79119271285676, color = { 255, 0, 4 }, counters = { "Cross Stitch" } },
		{ id = "Esdeath", name = "Arctic Sovereign", head = 78064551984067, color = { 138, 214, 255 } },
		{ id = "Leon", name = "Resident Killer", head = 135591243993280, color = { 170, 156, 1 }, counters = { "Parry" } },
		{ id = "Ryu", name = "Burning Star", head = 103617416328628, color = { 170, 170, 170 }, counters = { "Sweet Tooth" } },
		{ id = "Sanji", name = "Mr Prince", head = 125479294273017, color = { 255, 230, 87 } },
		{ id = "Walter", name = "World Class Candy Maker", head = 104251648141092, color = { 155, 223, 234 } },
		{ id = "Invincible", name = "The Conquered", head = 101089066666765, color = { 43, 117, 255 } },
		{ id = "MeatyMichael", name = "Meaty Michael", head = 18303618690, color = { 43, 117, 255 } },
		{ id = "StardustCrusader", name = "Stardust Crusader", head = 136505645200132, color = { 43, 117, 255 } },
		{ id = "Hakari", name = "Restless Gambler", head = 132523699170914, color = { 87, 255, 87 } },
		{ id = "Higuruma", name = "日車 寛", head = 107055514369777, color = { 0, 0, 0 } },
		{ id = "JohnSkillBuilder", name = "John Skill Builder", head = 140406224926445, color = { 255, 21, 251 } },
		{ id = "HeianSukuna", name = "The disgraced one.", head = 113598852754072, color = { 170, 63, 49 } },
		{ id = "Yuji", name = "Vessel", head = 79534633251029, color = { 60, 177, 255 } },
	}

	-- Every M1 that can be cancelled (hits 1-4, uptilts, air attack). Downslams are deliberately left out.
	-- Keyed by the game's M1 folder. Anything the game adds later is picked up by the scan below.
	local HIT_IDS = {
		AirAttack = "84811909430445",
		Default = "127314304761047 77891317857963 84446039611604 114159183912233 104908359526635",
		Accelerator = "101101710876334 124127341057164 100901440555342 85853405255331",
		Anubis = "92893455375455 78443495730840 123762736246826 81483118494377 81410141939407",
		Byakuya = "140645882641121 137069238640994 131394523812440 102383361284969 76123601547347",
		Reigen = "85692420698843 75662531587920 130769245088771 103631040324206 94322274666357",
		Chara = "107867399798954 134486729011918 77034551070437 83150158223563 97197916631161",
		Edgerunner = "102875041440001 134933697595606 91251938763353 133137041054089 104687221695130",
		EdgerunnerMech = "120534194540154 101892660119221 73321604360302",
		EdgerunnerUlt = "82042973411933 86749958165677 104421036490446",
		Edward = "122255161541969 123536288219679 103378423517072 78094426361254 111747193704363 117323653713532"
			.. " 138868874756378 127326087751858 106519260820499 96114472595953 119718596152495 98918529373953"
			.. " 101125032367802 75285823449314 99190761366188 110124002061241 122390322799933 98547993648188"
			.. " 119504787531296 133859346678393 74034673320347 102267879051619 118084762184579 76418450257301",
		Esdeath = "73434910089889 135203467819750 83583402503905 90852995742043",
		Garou = "102183168859385 90449270245599 126322683264937 82337015970735",
		GeburaRedMist = "73817809076151 91084371269684 84000550042990 82721318637234 99318741384429 132274824712740",
		Guts = "128348142942769 103660558321769 89606315449850 135770623053954 121804456090043 107142901699579"
			.. " 129853015921300 111391802807521 78048758746277 98814205853585 88617879006131",
		HeianSukuna = "123755238106926 75126539914170 123348879179526 139579677949207 93222168011552",
		Higuruma = "93445747486614 101839427815666 122978463622037 107475205979963",
		Hornet = "131893897709436 134129845570461 97929415765630 124430020094189 115887612754837",
		Invincible = "134991520038945 102436962106666 131996393815968 91032692082312 126646425809035",
		Jimpee = "103896993933229 106223050416840 115646452820010 96455864978299",
		JohnSkillBuilder = "88637553004334 136031609325321",
		Kratos = "130573375727993 114333120271557 131141291261313 70618047941591 83265414209770 113978422458492"
			.. " 74467323861948 112264192271783 91014732452187 71710507815231 110804273799167 124509785398074"
			.. " 113533567296840 120048566272515 119732379976660 135476332821482 74941146446605",
		Leon = "85153683224576 138870026305801 106506738999891 74182117094447",
		MeatyMichael = "122418685662493 129795357696689 111990616612208 96751064863030 100727237576649",
		Mithrix = "128332333129461 93322580333013 110226797290770 127062114452690 96899068968831",
		Mori = "122575871777232 76418923922841 74960987180381 130431844517317 120212532321192 137726055612114"
			.. " 116736602115551 103351049881854 104135364144784 75533535502728 87715931000832",
		Ryu = "109467949691361 113754732125549 127525596184419 136975063483875",
		Sanji = "125497502315079 117390198980353 101748021503413 105653444167860",
		TimmyScythe = "90415158158902 103405601988286 102363188063056 88849877881478",
		Yuji = "80864729715340 81302369328685 76454835912197 89343647742736 127992510113165 119253351121165"
			.. " 133455045981901 126560974769842 76522873439254",
		-- extra ids from the original list that are not in the game's M1 folders
		Extra = "88637555004534 1349336979595606",
	}

	-- spawn animations: never something to block
	local SPAWN_IDS = {
		["17434156910"] = true, ["91963593935088"] = true, ["121531075303079"] = true, ["84898145821164"] = true,
		["123521999706005"] = true, ["114517204401441"] = true, ["129261024488220"] = true,
		["104767391158854"] = true, ["116847186572053"] = true,
	}

	local lookup = {} -- animation id -> true
	local downslams = {} -- "Block Downslams" toggle
	local addedConn
	for _, list in pairs(HIT_IDS) do
		for id in string.gmatch(list, "%d+") do
			lookup[id] = true
		end
	end
	do
		local animations = ReplicatedStorage:FindFirstChild("Animations")
		local function underM1(anim)
			local node = anim.Parent
			while node and node ~= animations do
				if node.Name == "M1" then
					return true
				end
				if node.Name == "Grabbed" then
					return false
				end
				node = node.Parent
			end
			return false
		end
		local function add(anim)
			if not (anim:IsA("Animation") and underM1(anim)) then
				return
			end
			local id = string.match(anim.AnimationId, "%d+")
			local n = anim.Name
			if not id or n:find("Victim") or n == "Death" then
				return
			end
			if n:find("Down") then
				downslams[id] = true
			else
				lookup[id] = true
			end
		end
		for _, anim in ipairs(animations and animations:GetDescendants() or {}) do
			add(anim)
		end
		if animations then
			addedConn = animations.DescendantAdded:Connect(add)
		end
	end
	-- ids from the original list that the game uses as downslams
	downslams["95282539856835"] = true
	downslams["79412347806358"] = true
	for id in pairs(downslams) do
		lookup[id] = nil
	end

	local byName, byId, names = {}, {}, {}
	for _, c in ipairs(CHARACTERS) do
		byName[c.name], byId[c.id] = c, c
		names[#names + 1] = c.name
		c.cfg = {
			blockDelay = 0.1, blockHold = 0.15, blockDistance = 15,
			counterDelay = 0, counterDistance = 15,
		}
	end

	local defaults = {
		blkBlock = false, blkCounter = false, blkSmart = true, blkDodge = false, blkKeyDodge = "", blkDodgeRecharge = 12,
		blkPrecise = false, blkShowBox = false, blkPreview = false,
		blkPredict = false, blkShowRange = false, blkStretch = true, blkTurn = true,
		blkRange = 50, blkPredictDelay = 0.1, blkBoxL = 8, blkBoxH = 10, blkBoxW = 8.25,
		blkStretchHold = 0.15, blkTurnHold = 0.15,
		blkDodgeLead = 0,
		blkAuto = true, blkDownslam = true, blkEarly = 60, blkAfter = 120, blkPingEvery = 250,
	}
	for k, v in pairs(defaults) do
		state[k] = v
	end

	local dead = false
	local conns = { addedConn }
	local heldKeys = {}
	local boxes, boxState, dashes, predicted, watched = {}, {}, {}, {}, {}
	local boxFolder, previewBox, rangePart
	local selected = byId.Gojo

	local function connect(signal, fn)
		local c = signal:Connect(fn)
		conns[#conns + 1] = c
		return c
	end

	----------------------------------------------------------------------------------------------------------------
	-- Game state
	----------------------------------------------------------------------------------------------------------------
	local function repAttr(name)
		local rep = LocalPlayer:FindFirstChild("Replication")
		return rep and rep:GetAttribute(name)
	end

	local function currentCharacter()
		local n = repAttr("CurrentCharacter")
		if type(n) ~= "string" or n == "" then
			local combat = getCombat()
			n = combat and combat.CurrentCharacter
		end
		return byId[n]
	end

	local function inUltimate()
		return repAttr("Ultimate") and true or false
	end

	-- A counter counts only while the move is in your live moveset (so ult-only counters work by themselves)
	-- and is not on cooldown. Returns the move name and the key the game bound to it.
	local function findCounter()
		local c = currentCharacter()
		local combat = getCombat()
		if not (c and c.counters and combat and combat.Attacks) then
			return nil
		end
		for _, move in ipairs(c.counters) do
			local attack = combat.Attacks[move]
			if attack and typeof(attack.Key) == "EnumItem" and attack.Key.EnumType == Enum.KeyCode
				and not (combat.Cooldowns and combat.Cooldowns[move]) then
				return move, attack.Key
			end
		end
		return nil
	end

	local function blockKey()
		local combat = getCombat()
		local attack = combat and combat.Attacks and combat.Attacks.Block
		if attack and typeof(attack.Key) == "EnumItem" and attack.Key.EnumType == Enum.KeyCode then
			return attack.Key
		end
		return BLOCK_KEY
	end

	----------------------------------------------------------------------------------------------------------------
	-- Input
	----------------------------------------------------------------------------------------------------------------
	local function sendKey(key, down)
		local ok, err = pcall(VirtualInputManager.SendKeyEvent, VirtualInputManager, down, key, false, game)
		if not ok then
			warn("[Max's Blocker] can't send", key.Name, err)
		end
		heldKeys[key] = down or nil
	end

	local hitCount = 0
	do
		local healthConn
		local function watchHealth(char)
			if healthConn then
				healthConn:Disconnect()
			end
			local hum = char:WaitForChild("Humanoid", 10)
			if not hum or dead then
				return
			end
			local last = hum.Health
			healthConn = connect(hum.HealthChanged, function(h)
				if h < last then
					hitCount += 1
				end
				last = h
			end)
		end
		if LocalPlayer.Character then
			task.spawn(watchHealth, LocalPlayer.Character)
		end
		connect(LocalPlayer.CharacterAdded, function(char)
			task.spawn(watchHealth, char)
		end)
	end

	-- original behaviour ("Improved blocking" off): every attack gets its own press
	local function pressBlockOriginal(key, hold)
		local attempts = 0
		while not dead do
			local start, hits, gotHit = os.clock(), hitCount, false
			sendKey(key, true)
			while os.clock() - start < hold do
				if dead then
					return
				end
				if hitCount ~= hits then
					gotHit = true
					break
				end
				task.wait()
			end
			if heldKeys[key] then
				sendKey(key, false)
			end
			if not gotHit or attempts >= MAX_REBLOCKS then
				return
			end
			attempts += 1
			task.wait(REBLOCK_GAP)
		end
	end

	-- improved: one owner of the block key; a new attack extends the hold instead of a second thread releasing it early
	local blockUntil, blockRunning = 0, false
	local function doBlock(hold)
		if dead then
			return
		end
		local key = blockKey()
		if not state.blkSmart then
			task.spawn(pressBlockOriginal, key, hold)
			return
		end
		if UserInputService:GetFocusedTextBox() then
			return -- typing in chat: don't type the block key
		end
		blockUntil = math.max(blockUntil, os.clock() + hold)
		if blockRunning then
			return
		end
		blockRunning = true
		task.spawn(function()
			local attempts = 0
			while not dead and os.clock() < blockUntil do
				local hits = hitCount
				sendKey(key, true)
				local rehold = false
				while not dead and os.clock() < blockUntil do
					if hitCount ~= hits and attempts < MAX_REBLOCKS then
						rehold = true
						break
					end
					task.wait()
				end
				sendKey(key, false)
				if not rehold then
					break
				end
				attempts += 1
				task.wait(REBLOCK_GAP)
				if blockUntil > 0 then
					blockUntil = math.max(blockUntil, os.clock() + hold)
				end
			end
			blockRunning = false
		end)
	end

	local lastCounter = 0
	local engine -- timed blocking, created below
	local function doCounter()
		local move, key = findCounter()
		if not move or dead or os.clock() - lastCounter < 0.3 or UserInputService:GetFocusedTextBox() then
			return false
		end
		lastCounter = os.clock()
		engine.release()
		if state.blkSmart then
			blockUntil = 0
			local bk = blockKey()
			if heldKeys[bk] then
				sendKey(bk, false)
			end
		end
		task.spawn(function()
			sendKey(key, true)
			task.wait(COUNTER_HOLD)
			sendKey(key, false)
		end)
		return true
	end

	----------------------------------------------------------------------------------------------------------------
	-- Precise boxes
	----------------------------------------------------------------------------------------------------------------
	local function getRoot(model)
		return model:FindFirstChild("HumanoidRootPart")
	end

	local function isMine(model)
		return model == LocalPlayer.Character or model.Name == LocalPlayer.Name
	end

	local function dashExtras(model)
		local dash = dashes[model]
		if not dash then
			return 0, 0, 0, 0
		end
		local now = os.clock()
		if dash.track and dash.track.IsPlaying then
			dash.untilTime = now + CFG.DASH_HOLD
		elseif now >= dash.untilTime then
			dashes[model] = nil
			return 0, 0, 0, 0
		end
		return CFG.DASH_EXTRA_WIDTH, CFG.DASH_EXTRA_LENGTH, CFG.DASH_EXTRA_BACK, CFG.DASH_EXTRA_DOWN
	end

	local function newPart(name, color, transparency, parent)
		local p = Instance.new("Part")
		p.Name, p.Anchored, p.CanCollide, p.CanTouch, p.CanQuery, p.CastShadow = name, true, false, false, false, false
		p.Color, p.Material, p.Transparency = color, Enum.Material.SmoothPlastic, transparency
		p.Parent = parent
		return p
	end

	local function updateBox(model, box)
		local root = getRoot(model)
		if not root then
			return
		end
		local st = boxState[model]
		if not st then
			st = { stretch = 0, hold = 0, turn = 0, turnDir = 1, turnHold = 0, turnRate = 0,
				side = 0, sideDir = 1, sideHold = 0, fall = 0, fallHold = 0 }
			boxState[model] = st
		end
		local now = os.clock()
		local ping = LocalPlayer:GetNetworkPing()
		local lead = ping * 2 + CFG.BOX_STRETCH_PADDING
		local velocity = root.AssemblyLinearVelocity

		-- forward stretch while they run straight
		local target = 0
		if state.blkStretch then
			local flat = Vector3.new(velocity.X, 0, velocity.Z)
			local speed = flat.Magnitude
			local forward = root.CFrame.LookVector * Vector3.new(1, 0, 1)
			if speed >= CFG.BOX_STRETCH_MIN_SPEED and forward.Magnitude > 0.001 then
				local straight = flat.Unit:Dot(forward.Unit)
				if straight >= CFG.BOX_STRAIGHT_RATIO then
					target = math.min(speed * straight * lead, CFG.BOX_STRETCH_MAX)
				end
			end
		end
		if not state.blkStretch then
			st.stretch, st.hold = 0, 0
		elseif target > 0 then
			st.stretch += (target - st.stretch) * 0.35
			st.hold = now + state.blkStretchHold
		elseif now >= st.hold then
			st.stretch *= 0.65
			if st.stretch < 0.01 then st.stretch = 0 end
		end
		local length = state.blkBoxL + st.stretch

		-- turning: widen toward the side they turn to
		local look = root.CFrame.LookVector
		local yaw = math.atan2(-look.X, -look.Z)
		local lastYaw, lastTime = st.lastYaw, st.lastTime
		st.lastYaw, st.lastTime = yaw, now
		local turnOn = state.blkStretch and state.blkTurn
		local turnTarget, turnSign = 0, 1
		if lastYaw then
			local dt = math.max(now - lastTime, 1 / 240)
			local diff = (yaw - lastYaw + math.pi) % (2 * math.pi) - math.pi
			st.turnRate += (diff / dt - st.turnRate) * 0.5
			if turnOn and math.abs(st.turnRate) >= CFG.BOX_TURN_MIN_SPEED then
				turnTarget = math.min(math.abs(st.turnRate) * lead * length, CFG.BOX_TURN_MAX)
				turnSign = st.turnRate > 0 and 1 or -1
			end
		end
		if not turnOn then
			st.turn, st.turnHold = 0, 0
		elseif turnTarget > 0 then
			if turnSign ~= st.turnDir then st.turn = 0 end
			st.turnDir = turnSign
			st.turn += (turnTarget - st.turn) * 0.35
			st.turnHold = now + state.blkTurnHold
		elseif now >= st.turnHold then
			st.turn *= 0.65
			if st.turn < 0.01 then st.turn = 0 end
		end

		-- side dash / strafe
		local pos = root.Position
		local measured = Vector3.zero
		if st.lastPos then
			measured = (pos - st.lastPos) / math.max(now - st.moveTime, 1 / 240)
			if measured.Magnitude > 300 then measured = Vector3.zero end
		end
		st.lastPos, st.moveTime = pos, now

		local sideTarget, sideSign = 0, 1
		if state.blkStretch then
			local right = root.CFrame.RightVector * Vector3.new(1, 0, 1)
			if right.Magnitude > 0.001 then
				right = right.Unit
				local latA = velocity.X * right.X + velocity.Z * right.Z
				local latB = measured.X * right.X + measured.Z * right.Z
				local source = math.abs(latA) > math.abs(latB) and velocity or measured
				local lateral = math.abs(latA) > math.abs(latB) and latA or latB
				local flatSpeed = Vector3.new(source.X, 0, source.Z).Magnitude
				if math.abs(lateral) >= CFG.BOX_SIDE_MIN_SPEED and flatSpeed > 0
					and math.abs(lateral) / flatSpeed >= CFG.BOX_SIDE_RATIO then
					sideTarget = math.min(math.abs(lateral) * lead, CFG.BOX_SIDE_MAX)
					sideSign = lateral > 0 and -1 or 1
				end
			end
		end
		if not state.blkStretch then
			st.side, st.sideHold = 0, 0
		elseif sideTarget > 0 then
			if sideSign ~= st.sideDir then st.side = 0 end
			st.sideDir = sideSign
			st.side += (sideTarget - st.side) * 0.5
			st.sideHold = now + state.blkStretchHold
		elseif now >= st.sideHold then
			st.side *= 0.65
			if st.side < 0.01 then st.side = 0 end
		end

		-- falling: stretch downward
		local fallTarget = 0
		if state.blkStretch then
			local vy = math.min(velocity.Y, measured.Y)
			if -vy >= CFG.BOX_FALL_MIN_SPEED then
				fallTarget = math.min(-vy * lead, CFG.BOX_FALL_MAX)
			end
		end
		if not state.blkStretch then
			st.fall, st.fallHold = 0, 0
		elseif fallTarget > 0 then
			st.fall += (fallTarget - st.fall) * 0.5
			st.fallHold = now + state.blkStretchHold
		elseif now >= st.fallHold then
			st.fall *= 0.65
			if st.fall < 0.01 then st.fall = 0 end
		end

		local leftExt, rightExt = 0, 0
		if st.turnDir == 1 then leftExt = st.turn else rightExt = st.turn end
		if st.sideDir == 1 then leftExt = math.max(leftExt, st.side) else rightExt = math.max(rightExt, st.side) end

		local dashW, dashL, dashBack, dashDown = dashExtras(model)
		dashDown += st.fall
		local frontLength = length + dashL
		local size = Vector3.new(state.blkBoxW + leftExt + rightExt + dashW, state.blkBoxH + dashDown, frontLength + dashBack)
		if box.Size ~= size then
			box.Size = size
		end
		box.CFrame = root.CFrame * CFrame.new((rightExt - leftExt) / 2, -dashDown / 2, BOX_BACK + (dashBack - frontLength) / 2)
	end

	local function ensureBox(model)
		if dead or boxes[model] or isMine(model) then
			return
		end
		if not boxFolder or not boxFolder.Parent then
			boxFolder = Instance.new("Folder")
			boxFolder.Name = "AnimationDetectorBoxes"
			boxFolder.Parent = workspace
		end
		local box = newPart("PreciseBox", Color3.fromRGB(255, 80, 80), state.blkShowBox and 0.7 or 1, nil)
		boxes[model] = box
		updateBox(model, box)
		box.Parent = boxFolder
	end

	local function removeBox(model)
		if boxes[model] then
			boxes[model]:Destroy()
			boxes[model] = nil
		end
		boxState[model], dashes[model] = nil, nil
	end

	local function syncBoxes()
		if state.blkPrecise or state.blkShowBox or state.dodgeLive then
			for model in pairs(watched) do
				ensureBox(model)
			end
			for _, box in pairs(boxes) do
				box.Transparency = state.blkShowBox and 0.7 or 1
			end
		else
			for model in pairs(boxes) do
				removeBox(model)
			end
		end
	end

	local overlapParams = OverlapParams.new()
	overlapParams.FilterType = Enum.RaycastFilterType.Include
	local function insideBox(model)
		local box, mine = boxes[model], LocalPlayer.Character
		if not (box and box.Parent and mine) then
			return false
		end
		overlapParams.FilterDescendantsInstances = { mine }
		return #workspace:GetPartsInPart(box, overlapParams) > 0
	end

	----------------------------------------------------------------------------------------------------------------
	-- Triggering
	----------------------------------------------------------------------------------------------------------------
	local function schedule(delay, fn)
		if delay <= 0 then
			fn()
		else
			task.delay(delay, fn)
		end
	end

	local function allowed(model)
		if dead or (state.blkPrecise and not insideBox(model)) then
			return false
		end
		return true
	end

	local function inRange(distance, limit)
		return state.blkPrecise or distance <= limit
	end

	-- true when the attack animation was stopped before its natural end (feint, cancel, they got hit)
	local function wasCancelled(animTrack, startedAt)
		return state.blkSmart and not animTrack.IsPlaying
			and animTrack.Length > 0 and os.clock() - startedAt < animTrack.Length / math.max(animTrack.Speed, 1) - 0.05
	end

	----------------------------------------------------------------------------------------------------------------
	-- Auto timing: presses block from the swing's own hit markers, its playback position and the current ping
	----------------------------------------------------------------------------------------------------------------
	--<ENGINE>
	-- env: ping() seconds (round trip), settings() -> early, after, interval; allowed(model); setBlock(on);
	-- blocking(); clipId(id) -> AnimationId; dead()
	local function newBlockEngine(env)
		-- Measured on place 18519254033 v11174 (Edgerunner M1 1-4, ~157 ms ping): damage showed up ~0.28 s after the
		-- swing started on the defender, which is the 0.2 s hit marker at the replicated speed 0.7. So the hit lands on
		-- the defender's own track time, and the press has to leave one round trip (GetNetworkPing) before it.
		local FALLBACK_HIT = 0.2 -- clips without hit markers (air attack, Edgerunner mech)
		local clips, swings = {}, {}
		local holding, pressedAt, repress = false, 0, false
		local ping, nextPing = env.ping(), 0
		local engine = { info = {} }

		local function isHitMarker(marker)
			local name = string.lower(marker.Name)
			if name == "function" then
				name = string.lower(tostring(marker.Value))
			end
			return string.find(name, "^hit") ~= nil or string.find(name, "^finalhit") ~= nil
		end

		function engine.load(id)
			if clips[id] then
				return clips[id]
			end
			local clip = {}
			clips[id] = clip
			task.spawn(function()
				local ok, sequence = pcall(function()
					return game:GetService("AnimationClipProvider"):GetAnimationClipAsync(env.clipId(id))
				end)
				if not (ok and sequence:IsA("KeyframeSequence")) then
					clips[id] = nil -- try again on the next swing
					return
				end
				local first, last, length = nil, nil, 0
				for _, frame in ipairs(sequence:GetKeyframes()) do
					length = math.max(length, frame.Time)
					for _, marker in ipairs(frame:GetMarkers()) do
						if isHitMarker(marker) then
							first = math.min(first or frame.Time, frame.Time)
							last = math.max(last or frame.Time, frame.Time)
						end
					end
				end
				clip.first, clip.last, clip.length = first, last, length
				clip.ready = true
			end)
			return clip
		end

		function engine.add(model, track, id)
			table.insert(swings, { model = model, track = track, clip = engine.load(id), born = os.clock(), position = 0 })
		end

		function engine.cancel(model)
			for i = #swings, 1, -1 do
				if not model or swings[i].model == model then
					table.remove(swings, i)
				end
			end
		end

		local function release()
			if holding then
				holding = false
				env.setBlock(false)
			end
		end

		function engine.release()
			table.clear(swings)
			repress = false
			release()
		end

		function engine.step()
			local now = os.clock()
			local early, after, interval = env.settings()
			if now >= nextPing then
				nextPing = now + interval
				ping = env.ping()
			end
			local want = false
			for i = #swings, 1, -1 do
				local swing = swings[i]
				local track, clip = swing.track, swing.clip
				local playing = track.IsPlaying
				local speed = track.Speed > 0.01 and track.Speed or 1
				if playing then
					swing.position = track.TimePosition
				end
				local first = clip.first or FALLBACK_HIT
				local last = clip.last or (clip.ready and math.min(clip.length, 1.5)) or first

				if now - swing.born > 5 or not swing.model.Parent then
					table.remove(swings, i)
				else
					-- seconds, on this client's clock, until the latest moment a press still reaches the server in time
					local deadline = (first - swing.position) / speed - ping
					if not swing.pressed then
						if not playing and now - swing.born > 0.05 then
							table.remove(swings, i) -- cancelled or feinted before we had to commit
						elseif deadline <= early and env.allowed(swing.model) then
							swing.pressed = now
							swing.releaseAt = now + 0.1
							repress = true
							engine.info = { hit = first / speed, waited = now - swing.born, late = deadline < 0 }
						elseif now - swing.born > last / speed + 0.3 then
							table.remove(swings, i)
						end
					end
					if swing.pressed then
						if playing then
							swing.releaseAt = math.max(swing.releaseAt,
								now + (last - swing.position) / speed - ping + after)
						elseif swing.position < first - 0.05 then
							swing.releaseAt = math.min(swing.releaseAt, now + 0.05) -- cancelled after we pressed
						end
						if now < swing.releaseAt then
							want = true
						else
							table.remove(swings, i)
						end
					end
				end
			end

			if not want or env.dead() then
				repress = false
				release()
			elseif repress and holding then
				release() -- fresh press for every new swing; it goes down again on the next step
			elseif not holding then
				repress = false
				holding, pressedAt = true, now
				env.setBlock(true)
			elseif not env.blocking() and now - pressedAt > ping + 0.25 then
				holding = false -- the game refused or dropped it (stunned, mid-attack): press again
			end
			return ping
		end

		return engine
	end
	--</ENGINE>

	local engineKey -- set while the fallback keyboard path holds the block key
	engine = newBlockEngine({
		ping = function()
			return LocalPlayer:GetNetworkPing()
		end,
		settings = function()
			return state.blkEarly / 1000, state.blkAfter / 1000, state.blkPingEvery / 1000
		end,
		allowed = function(model)
			local mine = LocalPlayer.Character
			local root = mine and mine:FindFirstChild("HumanoidRootPart")
			local theirs = model:FindFirstChild("HumanoidRootPart")
			if not (state.blkBlock and root and theirs) or UserInputService:GetFocusedTextBox() then
				return false
			end
			return allowed(model) and inRange((root.Position - theirs.Position).Magnitude, selected.cfg.blockDistance)
		end,
		setBlock = function(on)
			local combat = getCombat()
			if combat and combat._AttackInputUpdate then
				-- the game's own input path: no key simulation, so it also works with the window unfocused
				local ok, err = pcall(combat._AttackInputUpdate, combat, "Block", on)
				if not ok then
					warn("[Max's Blocker] block input failed:", err)
				end
				if not on and engineKey then
					sendKey(engineKey, false)
					engineKey = nil
				end
			elseif on then
				engineKey = blockKey()
				sendKey(engineKey, true)
			elseif engineKey then
				sendKey(engineKey, false)
				engineKey = nil
			end
		end,
		blocking = function()
			local combat = getCombat()
			local ok, value = pcall(function()
				return combat:GetState("Blocking")
			end)
			return ok and value == true
		end,
		clipId = function(id)
			return "rbxassetid://" .. id
		end,
		dead = function()
			return dead
		end,
	})
	HOOK_UNDO[#HOOK_UNDO + 1] = engine.release

	task.spawn(function()
		for id in pairs(lookup) do
			if dead then
				return
			end
			engine.load(id)
			task.wait()
		end
	end)

	local dodgeSide = "Left"
	local lastDodgeAt, lastSentAt = -math.huge, -math.huge
	-- The server never says when the next perfect dodge is allowed, so "ready" is the time since the last
	-- confirmed one (Dodge Recharge slider).
	local function dodgeReady()
		return os.clock() - lastDodgeAt >= state.blkDodgeRecharge
	end

	local function watchDodgeRemote(remote)
		if remote:IsA("RemoteEvent") or remote:IsA("UnreliableRemoteEvent") then
			-- the game passes the dodger's character model here, not a player name
			connect(remote.OnClientEvent, function(effect, action, character, stop)
				if effect == "Edgerunner/Sandevistan" and action == "DoPerfectDodge" and character == LocalPlayer.Character and not stop then
					lastDodgeAt = os.clock()
				end
			end)
		end
	end
	do
		local folder = ReplicatedStorage:FindFirstChild("Remotes")
		folder = folder and folder:FindFirstChild("Replication")
		if folder then
			for _, remote in ipairs(folder:GetDescendants()) do
				watchDodgeRemote(remote)
			end
			connect(folder.DescendantAdded, watchDodgeRemote)
		else
			warn("[Max's Blocker] replication remotes not found; the dodge dot will stay green")
		end
	end

	local function doDodge()
		local dash = getDash()
		local remote = dash and dash.LuaPlayer.Remotes.Combat:FindFirstChild("AttackInput")
		if not remote then
			return false
		end
		dodgeSide = dodgeSide == "Left" and "Right" or "Left"
		lastSentAt = os.clock()
		remote:FireServer("Dash", true, { DashDirection = dodgeSide })
		return true
	end

	local function newDodgeEngine(env)
		local Players, RS, Http = game:GetService("Players"), game:GetService("ReplicatedStorage"), game:GetService("HttpService")
		local me = Players.LocalPlayer
		local FILE = "JumpShowdownHub_dodge.json"
		-- Measured on place 18519254033 v11172 at ~75 ms ping: a perfect dodge worked when sent 0.13-0.21 s before the
		-- hit arrived on this client, and failed at 0.07 s and at 0.22 s.
		local ARRIVE_EARLY, LATE_LIMIT = 0.07, -0.03
		local HIT_MARKERS = {}
		for word in string.gmatch("hit hitbox dmg fire shoot slash slam stab blast finalhit lasthit explode mobexplode impact kick punch gutpunch cut sweep boom downhit tphit smack slap stomp crush uppercut barrage throw grab catch", "%a+") do
			HIT_MARKERS[word] = true
		end
		-- Per-move data, seconds on the animation's own timeline.
		--   times: when the hit reaches you     range: studs     aim: how directly they must face you (-1 = any)
		-- "tested" = a live cast against Edgerunner on v11174 at ~30 ms ping. Everything else is from the clip's
		-- hit markers or an estimate and has not been tried in game.
		local MOVES = {
			["95445150598735"] = { times = { 0.27 }, range = 12, aim = 0.3 }, -- Self Defense Rush, tested
			["72769760974491"] = { times = { 0.62 }, range = 14, aim = 0.3 }, -- Get A Job, tested
			["135971371591048"] = { times = { 0.78 }, range = 14, aim = 0.3 }, -- Salt Punch, tested
			-- Green Blob: a perfect dodge sent at 1.52 and at 1.62 and a block held from 1.2 all failed to stop the
			-- possession, so no dodge is spent on it.
			["116800889694799"] = { times = {} },
			["76767210298734"] = { times = {} }, -- its older windup, untested
			["104476543743061"] = { times = { 0.22 }, range = 14, aim = -1 }, -- Get A Job second hit
			["94293546487752"] = { times = { 0.22 }, range = 14, aim = -1 },
			["106509309830930"] = { times = { 0.32 }, range = 12, aim = 0.3 }, -- Reigen2 rush
			["96153786918557"] = { times = { 0.75 }, range = 14, aim = 0.3 }, -- Reigen2 Salt Punch
			["97701476853493"] = { times = { 0.62 }, range = 14, aim = 0.3 }, -- Reigen2 Get A Job
			["113593936765001"] = { times = { 0.35 }, range = 14, aim = 0.3 }, -- Emotional Damage counter
			["110907406559791"] = { times = { 0.93 }, range = 14, aim = 0.3 }, -- Mask Remover
			["97398792851721"] = { times = { 0.6 }, range = 30, aim = 0.5 }, -- Psychic Push / Switch
			["126819222446957"] = { times = { 7.98 }, range = 200, aim = 0.8 }, -- 1000% Exorcism beam
			["84258352231872"] = { times = { 4.92, 17.2 }, range = 40, aim = -1 }, -- Crashout explosions
			["121699533186952"] = { times = { 0.7 }, range = 40, aim = 0.3 }, -- Psychic Wave
			["123992100778715"] = { times = { 0.6 }, range = 40, aim = 0.5 }, -- Psychic Bind
			["129128865050156"] = { times = { 0.8 }, range = 50, aim = 0.6 }, -- Psychic Pull
			-- Gojo (hit times recorded on v11174 and matching the clip markers, except where noted)
			["134885816704943"] = { times = { 0.63 }, range = 30, aim = 0.3 }, -- Zero Hour (dashes in)
			["126180632214139"] = { times = { 0.52 }, range = 18, aim = 0.3 }, -- Lapse Blue
			["77258765658888"] = { times = { 0.55 }, range = 22, aim = 0.3 }, -- Reversal Red grab (marker 0.45)
			["17328223121"] = { times = { 0.62 }, range = 14, aim = 0.3 }, -- Palm Strikes
			["112265158225414"] = { times = { 1.2 }, range = 16, aim = 0.3 }, -- Max Blue
			["127194887957291"] = { times = { 0.93 }, range = 20, aim = 0.3 }, -- Singularity Red chant 1 (no markers)
			["102560388068523"] = { times = { 1.42 }, range = 150, aim = 0.9 }, -- chant 2 (no markers)
			["81683955472659"] = { times = { 0.95, 1.48, 2.77 }, range = 200, aim = 0.9 }, -- chant 3 (no markers)
			-- Accelerator
			["17363525337"] = { times = { 0.92 }, range = 30, aim = 0.3 }, -- Bio Electric Burst (dashes in)
			["17415962116"] = { times = { 0.62 }, range = 14, aim = 0.3 }, -- Soundwave Punch
			["118843633382039"] = { times = {} }, -- Tectonic Control: dodges at 0.30, 0.38 and 0.47 all failed
			["101422985354193"] = { times = { 1.02 }, range = 30, aim = -1 }, -- Tectonic Control variant (teleports to you)
			["86329508817928"] = { times = { 0.87 }, range = 14, aim = 0.3 }, -- Accelerated Punishment
		}
		local DEFAULT_REACH = { range = 18, aim = 0.3 }

		local known, clips, threats, recent = {}, {}, {}, {}
		local conns, dead = {}, false
		local learned = { time = {} }
		pcall(function()
			local data = Http:JSONDecode(readfile(FILE))
			learned.time = type(data.time) == "table" and data.time or {}
		end)
		local animations = RS:FindFirstChild("Animations")
		for _, folderName in ipairs({ "Attacks", "Global", "Items" }) do
			local folder = animations and animations:FindFirstChild(folderName)
			for _, a in ipairs(folder and folder:GetDescendants() or {}) do
				local id = a:IsA("Animation") and string.match(a.AnimationId, "%d+")
				local name = id and string.lower(a.Name)
				if id and not (name:find("victim") or name:find("camera") or name == "cam" or name == "death") then
					known[id] = { anim = a, m1 = a:FindFirstAncestor("M1") ~= nil }
				end
			end
		end

		-- hit times read from the clip's markers
		local function loadClip(id)
			if clips[id] then
				return clips[id]
			end
			local clip = { hits = {} }
			clips[id] = clip
			task.spawn(function()
				local ok, sequence = pcall(function()
					return game:GetService("AnimationClipProvider"):GetAnimationClipAsync(known[id].anim.AnimationId)
				end)
				if not (ok and sequence:IsA("KeyframeSequence")) then
					clips[id] = nil
					return
				end
				for _, frame in ipairs(sequence:GetKeyframes()) do
					for _, marker in ipairs(frame:GetMarkers()) do
						local word = string.match(string.lower(marker.Name), "^%a+")
						if word == "function" then
							word = string.match(string.lower(tostring(marker.Value)), "^%a+")
						end
						if word and HIT_MARKERS[word] then
							table.insert(clip.hits, frame.Time)
						end
					end
				end
				table.sort(clip.hits)
			end)
			return clip
		end
		task.spawn(function()
			for id in pairs(known) do
				if dead then
					return
				end
				loadClip(id)
				task.wait()
			end
		end)

		local function myRoot()
			local char = me.Character
			return char and char:FindFirstChild("HumanoidRootPart")
		end

		local function lead()
			return me:GetNetworkPing() + ARRIVE_EARLY + env.extraLead()
		end

		local function reaches(model, range, aim)
			local mine, theirs = myRoot(), model:FindFirstChild("HumanoidRootPart")
			if not (mine and theirs) then
				return false
			end
			local offset = mine.Position - theirs.Position
			local distance = offset.Magnitude
			return distance <= range and (distance < 6 or theirs.CFrame.LookVector:Dot(offset.Unit) >= aim)
		end

		local function canReach(threat)
			if threat.m1 then
				return env.m1Inside(threat.model)
			end
			local move = MOVES[threat.id] or DEFAULT_REACH
			return reaches(threat.model, move.range, move.aim)
		end

		local engine = {}

		-- true = this attack is now handled here
		function engine.onAnimation(model, track, id, isM1)
			if id and isM1 and not known[id] then
				known[id] = { anim = track.Animation, m1 = true }
			end
			local info = id and known[id]
			if not info or dead then
				return false
			end
			local threat = { model = model, track = track, id = id, m1 = info.m1, clip = loadClip(id), born = os.clock(), used = {} }
			table.insert(threats, threat)
			table.insert(recent, threat)
			if #recent > 8 then
				table.remove(recent, 1)
			end
			return true
		end

		local function hitsOf(threat)
			local move = MOVES[threat.id]
			if move then
				return move.times
			end
			if #threat.clip.hits > 0 then
				return threat.clip.hits
			end
			local t = learned.time[threat.id] or (threat.m1 and 0.42)
			return t and { t } or {}
		end

		local function try(threat)
			if env.dodge() then
				threat.dodged = true
			elseif threat.fallback then
				threat.fallback()
			end
		end

		local function stepThreats()
			local now, window = os.clock(), lead()
			for i = #threats, 1, -1 do
				local threat = threats[i]
				local track = threat.track
				if now - threat.born > 25 or not threat.model.Parent or (not track.IsPlaying and now - threat.born > 0.1) then
					table.remove(threats, i) -- finished, cancelled or feinted
				elseif track.IsPlaying and track.Speed > 0.01 then
					for index, t in ipairs(hitsOf(threat)) do
						if not threat.used[index] then
							local remaining = (t - track.TimePosition) / track.Speed
							if remaining < LATE_LIMIT then
								threat.used[index] = true
							elseif remaining <= window and canReach(threat) then
								threat.used[index] = true
								try(threat)
							end
						end
					end
				end
			end
		end

		-- Unknown attack that hurt you: remember where in its animation that happened, and dodge it next time.
		local function learnFromDamage()
			for i = #recent, 1, -1 do
				local threat = recent[i]
				local track = threat.track
				if track.IsPlaying and os.clock() - threat.born < 6 and reaches(threat.model, 60, -1) then
					if not MOVES[threat.id] and #threat.clip.hits == 0 and not threat.m1 and not learned.time[threat.id]
						and track.TimePosition > 0.15 then
						learned.time[threat.id] = track.TimePosition
						pcall(writefile, FILE, Http:JSONEncode(learned))
					end
					return
				end
			end
		end

		do
			local healthConn
			local function watch(char)
				if healthConn then
					healthConn:Disconnect()
				end
				local hum = char:WaitForChild("Humanoid", 10)
				if not hum or dead then
					return
				end
				local last = hum.Health
				healthConn = hum.HealthChanged:Connect(function(health)
					if health < last and env.live() then
						learnFromDamage()
					end
					last = health
				end)
				table.insert(conns, healthConn)
			end
			if me.Character then
				task.spawn(watch, me.Character)
			end
			table.insert(conns, me.CharacterAdded:Connect(watch))
		end

		table.insert(conns, game:GetService("RunService").Heartbeat:Connect(function()
			if env.live() then
				stepThreats()
			end
		end))

		function engine.setFallback(fn)
			local threat = threats[#threats]
			if threat then
				threat.fallback = fn
			end
		end

		function engine.destroy()
			dead = true
			for _, c in ipairs(conns) do
				c:Disconnect()
			end
			table.clear(threats)
			table.clear(recent)
		end

		return engine
	end

	-- M1s use the same hitbox as blocking; everything else uses reach, aim and projectile paths.
	local dodger = newDodgeEngine({
		live = function()
			return state.dodgeLive and not dead
		end,
		m1Inside = function(model)
			ensureBox(model)
			return insideBox(model)
		end,
		dodge = function()
			if os.clock() - lastSentAt < 0.35 then
				return true -- one is already on its way
			end
			return dodgeReady() and doDodge()
		end,
		extraLead = function()
			return state.blkDodgeLead / 1000
		end,
	})
	HOOK_UNDO[#HOOK_UNDO + 1] = dodger.destroy

	local function trigger(model, distance, id, animTrack)
		local function timed()
			if state.blkAuto and state.blkBlock then
				engine.add(model, animTrack, id)
			end
		end
		local cfg = selected.cfg
		local extra = id and CFG.EXTRA_DELAY_IDS[id] or 0
		local startedAt = os.clock()

		local function blockLater()
			if state.blkAuto then
				timed()
			elseif state.blkBlock and inRange(distance, cfg.blockDistance) then
				schedule(cfg.blockDelay + extra - (os.clock() - startedAt), function()
					if state.blkBlock and allowed(model) and not wasCancelled(animTrack, startedAt) then
						doBlock(cfg.blockHold)
					end
				end)
			end
		end

		local counterPlanned = state.blkCounter and findCounter() ~= nil and inRange(distance, cfg.counterDistance)
		if counterPlanned then
			schedule(cfg.counterDelay + extra, function()
				if not state.blkCounter or wasCancelled(animTrack, startedAt) then
					return
				end
				if not (allowed(model) and doCounter()) and state.blkSmart then
					blockLater() -- counter not possible after all: block instead
				end
			end)
			if state.blkSmart then
				return
			end
		end
		blockLater()
	end

	connect(RunService.Heartbeat, function()
		if state.blkPrecise or state.blkShowBox or state.dodgeLive then
			for model, box in pairs(boxes) do
				updateBox(model, box)
			end
		end
		if not dead then
			if state.blkAuto and state.blkBlock then
				engine.step()
			else
				engine.release()
			end
		end
		if dead or not (state.blkPredict and state.blkPrecise) then
			return
		end
		local now = os.clock()
		for model, rec in pairs(predicted) do
			local age = now - rec.start
			if age > PREDICT_MAX_AGE or not model.Parent or not rec.track.IsPlaying then
				predicted[model] = nil
			elseif not rec.fired and insideBox(model) then
				rec.fired = true
				local countered = state.blkCounter and doCounter()
				if not state.blkAuto and not (countered and state.blkSmart) then
					schedule(state.blkPredictDelay + rec.extra - age, function()
						if rec.dead or dead or not (state.blkPredict and state.blkBlock) or not allowed(model) then
							return
						end
						doBlock(selected.cfg.blockHold)
					end)
				elseif state.blkAuto and state.blkBlock and not countered and rec.id then
					engine.add(model, rec.track, rec.id)
				end
			end
		end
	end)

	local function onAnimationPlayed(model, animTrack)
		local animation = animTrack.Animation
		if dead or not animation then
			return
		end
		local id = string.match(animation.AnimationId, "%d+")
		if id and CFG.DASH_IDS[id] then
			dashes[model] = { track = animTrack, untilTime = os.clock() + CFG.DASH_HOLD }
			return
		end
		if not (state.blkBlock or state.blkCounter or state.dodgeLive) then
			return
		end
		if id and SPAWN_IDS[id] then
			return
		end
		local mine = isMine(model)
		if state.dodgeLive and id and not mine then
			local isM1 = lookup[id] == true
			if (isM1 or downslams[id]) and dodger.onAnimation(model, animTrack, id, true) and dodgeReady() then
				if isM1 then
					dodger.setFallback(function()
						if state.blkBlock then
							doBlock(selected.cfg.blockHold)
						end
					end)
				end
				return
			end
			if not (isM1 or downslams[id]) then
				dodger.onAnimation(model, animTrack, id, false) -- moves, skills and items
			end
		end
		if id and downslams[id] and not state.blkDownslam then
			return
		end
		if mine and (state.blkSmart or state.blkAuto) then
			return -- your own attacks never make you block
		end

		local known = id and (lookup[id] or downslams[id])
		if not known then
			local name = string.lower(animation.Name .. " " .. animTrack.Name)
			if not name:find("down") then
				for _, pattern in ipairs(NAME_MATCHES) do
					if name:find(pattern, 1, true) then
						known = true
						break
					end
				end
			end
		end
		if not known then
			return -- only M1s are ever reacted to
		end

		local myRoot = LocalPlayer.Character and getRoot(LocalPlayer.Character)
		local theirRoot = getRoot(model)
		if not (myRoot and theirRoot) then
			return
		end
		local offset = myRoot.Position - theirRoot.Position
		if state.blkAuto and not mine and not (state.blkCounter and findCounter()) then
			-- timed blocking gates on box / distance when it presses, so Predict needs no separate path
			if state.blkBlock and id then
				engine.add(model, animTrack, id)
			end
		elseif state.blkPredict and state.blkPrecise then
			local reach = state.blkRange + PREDICT_RUN_IN
			if not mine and math.abs(offset.X) <= reach and math.abs(offset.Y) <= reach and math.abs(offset.Z) <= reach then
				if predicted[model] then
					predicted[model].dead = true
				end
				predicted[model] = { track = animTrack, id = id, start = os.clock(), fired = false,
					extra = id and CFG.EXTRA_DELAY_IDS[id] or 0 }
			end
		else
			trigger(model, offset.Magnitude, id, animTrack)
		end
	end

	local modelConns = {}
	local function unwatch(model)
		for _, c in ipairs(modelConns[model] or {}) do
			c:Disconnect()
		end
		modelConns[model], watched[model], predicted[model] = nil, nil, nil
		removeBox(model)
	end

	local function watchModel(model)
		if dead or watched[model] then
			return
		end
		local hum = model:FindFirstChildOfClass("Humanoid")
		if not hum then
			return
		end
		local animator = hum:FindFirstChildOfClass("Animator") or hum:WaitForChild("Animator", 5)
		if not animator or dead or watched[model] or not model.Parent then
			return
		end
		watched[model] = true
		if state.blkPrecise or state.blkShowBox or state.dodgeLive then
			ensureBox(model)
		end
		modelConns[model] = {
			animator.AnimationPlayed:Connect(function(animTrack)
				onAnimationPlayed(model, animTrack)
			end),
			model.AncestryChanged:Connect(function()
				if not model:IsDescendantOf(workspace) then
					unwatch(model)
				end
			end),
		}
	end

	for _, d in ipairs(workspace:GetDescendants()) do
		if d:IsA("Humanoid") and d.Parent then
			task.spawn(watchModel, d.Parent)
		end
	end
	connect(workspace.DescendantAdded, function(d)
		if d:IsA("Humanoid") and d.Parent then
			task.spawn(watchModel, d.Parent)
		end
	end)

	----------------------------------------------------------------------------------------------------------------
	-- UI
	----------------------------------------------------------------------------------------------------------------
	local function guiRoots()
		local roots = {}
		local ok, h = pcall(function()
			return gethui()
		end)
		if ok and h then
			roots[1] = h
		end
		roots[#roots + 1] = game:GetService("CoreGui")
		roots[#roots + 1] = LocalPlayer:FindFirstChildOfClass("PlayerGui")
		return roots
	end

	-- Rayfield names each element's frame after the element
	local function findElement(name)
		for _, root in ipairs(guiRoots()) do
			local ok, list = pcall(root.GetDescendants, root)
			for _, d in ipairs(ok and list or {}) do
				if d.Name == name and d:IsA("Frame") and d.Parent and d.Parent:IsA("ScrollingFrame") then
					return d
				end
			end
		end
		return nil
	end

	BlockerTab:CreateSection("Character")
	local status = BlockerTab:CreateParagraph({ Title = "Status", Content = "..." })

	local charSliders = {}
	local counterElements = {}
	local applyingCharacter = false
	local charDropdown
	local dodgeElements = {}

	local function applyCharacter(c)
		selected = c
		applyingCharacter = true
		for _, s in ipairs(charSliders) do
			pcall(s.ctrl.Set, s.ctrl, c.cfg[s.key])
		end
		applyingCharacter = false
		for _, element in ipairs(counterElements) do
			element.Visible = c.counters ~= nil
		end
		for _, element in ipairs(dodgeElements) do
			element.Visible = c.id == "Edgerunner"
		end
	end

	charDropdown = BlockerTab:CreateDropdown({
		Name = "Blocker Character",
		Options = names,
		CurrentOption = { selected.name },
		MultipleOptions = false,
		Callback = function(opt)
			local c = byName[type(opt) == "table" and opt[1] or opt]
			if c and c ~= selected then
				applyCharacter(c)
			end
		end,
	})

	-- head image and the character's menu colour on every dropdown row
	task.spawn(function()
		local element = findElement("Blocker Character")
		local list = element and element:FindFirstChild("List")
		if not list then
			warn("[Max's Blocker] dropdown rows not found; showing names only")
			return
		end
		for _, row in ipairs(list:GetChildren()) do
			local c = byName[row.Name]
			local title = c and row:FindFirstChild("Title")
			if title and not row:FindFirstChild("BlkHead") then
				local color = Color3.fromRGB(c.color[1], c.color[2], c.color[3])
				local z = title.ZIndex

				local glow = Instance.new("Frame")
				glow.Name = "BlkGlow"
				glow.BackgroundColor3 = color
				glow.BorderSizePixel = 0
				glow.Size = UDim2.new(0.55, 0, 1, 0)
				glow.ZIndex = z
				local gradient = Instance.new("UIGradient")
				gradient.Transparency = NumberSequence.new(0.55, 1)
				gradient.Parent = glow
				Instance.new("UICorner", glow).CornerRadius = UDim.new(0, 6)
				glow.Parent = row

				local head = Instance.new("ImageLabel")
				head.Name = "BlkHead"
				head.BackgroundTransparency = 1
				head.Image = "rbxassetid://" .. tostring(c.head)
				head.AnchorPoint = Vector2.new(0, 0.5)
				head.Position = UDim2.new(0, 8, 0.5, 0)
				head.Size = UDim2.fromOffset(26, 26)
				head.ZIndex = z + 1
				head.Parent = row

				title.ZIndex = z + 1
				title.Position = title.Position + UDim2.fromOffset(32, 0)
			end
		end
	end)

	-- The on/off settings live in three multi-select dropdowns. Each one is still its own state key with its own
	-- CFG_MGR binding, so saved configs and the hub's "switch everything off" keep working.
	local menus, flagHooks = {}, {}
	local syncingMenus = false

	local function selectedLabels(menu)
		local list = {}
		for _, item in ipairs(menu.items) do
			if state[item[2]] then
				list[#list + 1] = item[1]
			end
		end
		return list
	end

	local function syncMenus()
		syncingMenus = true
		for _, menu in ipairs(menus) do
			pcall(menu.ctrl.Set, menu.ctrl, selectedLabels(menu))
		end
		syncingMenus = false
	end

	local function applyFlag(key, on)
		state[key] = on
		local hook = flagHooks[key]
		if hook then
			hook(on)
		end
	end

	-- Predict only works on the Precise boxes, so the two are linked in both directions.
	flagHooks.blkPrecise = function(on)
		if not on and state.blkPredict then
			applyFlag("blkPredict", false)
		end
		syncBoxes()
	end
	flagHooks.blkShowBox = syncBoxes
	flagHooks.blkPredict = function(on)
		table.clear(predicted)
		if on and not state.blkPrecise then
			applyFlag("blkPrecise", true)
		end
	end
	flagHooks.blkPreview = function(on)
		if not on and previewBox then
			previewBox:Destroy()
			previewBox = nil
			if LocalPlayer.Character then
				boxState[LocalPlayer.Character] = nil
			end
		end
	end

	local function onMenu(menu, opt)
		if syncingMenus then
			return
		end
		local picked = {}
		for _, label in ipairs(type(opt) == "table" and opt or { opt }) do
			picked[label] = true
		end
		local changed = {}
		for _, item in ipairs(menu.items) do
			local on = picked[item[1]] == true
			if on ~= (state[item[2]] == true) then
				changed[#changed + 1] = { item[2], on }
			end
		end
		for _, change in ipairs(changed) do
			local key, on = change[1], change[2]
			applyFlag(key, on)
			-- the range box is only drawn while Predict runs
			if key == "blkShowRange" and on and not state.blkPredict then
				applyFlag("blkPredict", true)
			elseif key == "blkPredict" and not on then
				applyFlag("blkShowRange", false)
			end
		end
		syncMenus()
	end

	local function flagMenu(name, items)
		local menu = { items = items }
		local labels = {}
		for i, item in ipairs(items) do
			labels[i] = item[1]
			local key = item[2]
			reg(key, "Toggle", {
				Set = function(_, value)
					applyFlag(key, value == true)
					syncMenus()
				end,
			})
		end
		menu.ctrl = BlockerTab:CreateDropdown({
			Name = name,
			Options = labels,
			CurrentOption = selectedLabels(menu),
			MultipleOptions = true,
			Callback = function(opt)
				onMenu(menu, opt)
			end,
		})
		menus[#menus + 1] = menu
	end

	local function charSlider(name, key, minV, maxV, step, suffix)
		local ctrl = BlockerTab:CreateSlider({
			Name = name,
			Range = { minV, maxV },
			Increment = step,
			Suffix = suffix,
			CurrentValue = selected.cfg[key],
			Callback = function(v)
				if not applyingCharacter then
					selected.cfg[key] = math.floor(v * 100 + 0.5) / 100
				end
			end,
		})
		charSliders[#charSliders + 1] = { ctrl = ctrl, key = key }
	end

	BlockerTab:CreateSection("Toggles")
	flagMenu("Actions", {
		{ "Block", "blkBlock" },
		{ "Counter", "blkCounter" },
		{ "Precise (Recommended)", "blkPrecise" },
		{ "Predict", "blkPredict" },
	})
	flagMenu("Behaviour", {
		{ "Improved Blocking", "blkSmart" },
		{ "Stretch Box (Use With Predict)", "blkStretch" },
		{ "Stretch On Turn", "blkTurn" },
	})
	flagMenu("Visuals", {
		{ "Show Box", "blkShowBox" },
		{ "Preview Box On Me", "blkPreview" },
		{ "Show Range Box", "blkShowRange" },
	})

	addToggle(BlockerTab, "Perfect Dodge", "blkDodge")
	addKeybindButton(BlockerTab, "Perfect Dodge Key", "blkKeyDodge")
	addSlider(BlockerTab, "Dodge Recharge", "blkDodgeRecharge", 0, 30, 0.5, nil, " s")
	addSlider(BlockerTab, "Dodge Timing Offset", "blkDodgeLead", -100, 100, 5, nil, " ms")

	local function canDodgeNow()
		local char = LocalPlayer.Character
		return char ~= nil and repAttr("CurrentCharacter") == "Edgerunner" and not char:GetAttribute("Mech")
	end
	KEY_ACTIONS.blkKeyDodge = function()
		if not dead and canDodgeNow() and dodgeReady() then
			doDodge()
		end
	end

	BlockerTab:CreateSection("Auto Timing")
	addToggle(BlockerTab, "Auto Timing (Ping)", "blkAuto")
	addToggle(BlockerTab, "Block Downslams", "blkDownslam")
	local pingText = BlockerTab:CreateParagraph({ Title = "Ping", Content = "..." })
	addSlider(BlockerTab, "Press Early", "blkEarly", 0, 250, 5, nil, " ms")
	addSlider(BlockerTab, "Hold After Hit", "blkAfter", 0, 500, 10, nil, " ms")
	addSlider(BlockerTab, "Ping Scan Every", "blkPingEvery", 50, 2000, 50, nil, " ms")

	do
		local nextText, shown = 0, nil
		connect(RunService.Heartbeat, function()
			if dead or os.clock() < nextText then
				return
			end
			nextText = os.clock() + state.blkPingEvery / 1000
			local ping = LocalPlayer:GetNetworkPing() * 1000
			-- an Edgerunner M1 lands ~285 ms after you see the swing: that - ping - Press Early
			local delay = 285 - ping - state.blkEarly
			local text = string.format("Ping: %d ms\nBlock delay on an Edgerunner M1: %d ms%s", ping, math.max(delay, 0),
				285 - ping < 0 and " (too fast to react to at this ping)" or "")
			local info = engine.info
			if info.hit then
				text ..= string.format("\nLast block: hit at %d ms, pressed after %d ms%s", info.hit * 1000,
					info.waited * 1000, info.late and " (late)" or "")
			end
			if text ~= shown then
				shown = text
				pcall(pingText.Set, pingText, { Title = "Ping", Content = text })
			end
		end)
	end

	BlockerTab:CreateSection("Block (manual timing, used when Auto Timing is off)")
	charSlider("Block Delay", "blockDelay", 0, 1, 0.01, " s")
	charSlider("Block Hold", "blockHold", 0.1, 1, 0.01, " s")
	charSlider("Block Distance", "blockDistance", 0, 200, 1, " studs")

	BlockerTab:CreateSection("Counter Move")
	charSlider("Counter Delay", "counterDelay", 0, 5, 0.01, " s")
	charSlider("Counter Distance", "counterDistance", 0, 200, 1, " studs")

	BlockerTab:CreateSection("Precise Box")
	addSlider(BlockerTab, "Box Length", "blkBoxL", 1, 200, 0.25, nil, " studs")
	addSlider(BlockerTab, "Box Height", "blkBoxH", 1, 100, 0.25, nil, " studs")
	addSlider(BlockerTab, "Box Width", "blkBoxW", 1, 200, 0.25, nil, " studs")
	addSlider(BlockerTab, "Keep Stretch", "blkStretchHold", 0, 5, 0.01, nil, " s")
	addSlider(BlockerTab, "Keep Turn", "blkTurnHold", 0, 5, 0.01, nil, " s")

	BlockerTab:CreateSection("Predict")
	addSlider(BlockerTab, "Predict Range", "blkRange", 1, 500, 1, nil, " studs")
	addSlider(BlockerTab, "Fire After Animation", "blkPredictDelay", 0, 1, 0.01, nil, " s")

	----------------------------------------------------------------------------------------------------------------
	-- Loops: character follow, preview, range box
	----------------------------------------------------------------------------------------------------------------
	local followed, lastStatus, nextPoll = nil, nil, 0
	connect(RunService.RenderStepped, function()
		if dead then
			return
		end
		local char = LocalPlayer.Character
		local root = char and char:FindFirstChild("HumanoidRootPart")
		local wasLive = state.dodgeLive
		state.dodgeLive = state.blkDodge == true and repAttr("CurrentCharacter") == "Edgerunner"
			and char ~= nil and not char:GetAttribute("Mech")
		if state.dodgeLive ~= wasLive then
			syncBoxes()
		end

		if state.blkPreview and root then
			if not previewBox or not previewBox.Parent then
				previewBox = newPart("PreviewBox", Color3.fromRGB(80, 160, 255), 0.6, workspace)
			end
			updateBox(char, previewBox)
		end

		if state.blkPredict and state.blkShowRange and root then
			if not rangePart or not rangePart.Parent then
				rangePart = newPart("PredictRange", Color3.fromRGB(255, 170, 60), 0.85, workspace)
				local outline = Instance.new("SelectionBox")
				outline.Adornee, outline.Color3, outline.LineThickness = rangePart, rangePart.Color, 0.05
				outline.Parent = rangePart
			end
			local side = state.blkRange * 2
			rangePart.Size = Vector3.new(side, side, side)
			rangePart.CFrame = CFrame.new(root.Position)
		elseif rangePart then
			rangePart:Destroy()
			rangePart = nil
		end

		if os.clock() >= nextPoll then
			nextPoll = os.clock() + 0.25
			local c = currentCharacter()
			if c and c ~= followed then
				followed = c
				applyCharacter(c)
				pcall(charDropdown.Set, charDropdown, { c.name })
			end
			local move, key = findCounter()
			local text = string.format("Playing: %s | Ultimate: %s\nCounter ready: %s", c and c.name or "unknown",
				inUltimate() and "yes" or "no", move and (move .. " [" .. key.Name .. "]") or "none")
			if text ~= lastStatus then
				lastStatus = text
				pcall(status.Set, status, { Title = "Status", Content = text })
			end
		end
	end)

	task.spawn(function()
		for _, name in ipairs({ "Counter Delay", "Counter Distance" }) do
			counterElements[#counterElements + 1] = findElement(name)
		end
		local toggleFrame = findElement("Perfect Dodge")
		if toggleFrame then
			-- the key button and slider sit in the same list; the button's name starts with its title
			for _, frame in ipairs(toggleFrame.Parent:GetChildren()) do
				if frame == toggleFrame or frame.Name:find("Dodge ", 1, true) == 1 or frame.Name:find("Perfect Dodge Key", 1, true) == 1 then
					dodgeElements[#dodgeElements + 1] = frame
				end
			end
		end
		applyCharacter(selected)
	end)

	-- hide the game's perfect dodge camera effect and FOV change while Perfect Dodge is on
	local okSandy, sandy = pcall(require, ReplicatedStorage.Modules.Player.Replication.VFX.Edgerunner.Sandevistan)
	if okSandy and type(sandy.DoPerfectDodge) == "function" then
		local original = sandy.DoPerfectDodge
		sandy.DoPerfectDodge = function(character, stop, ...)
			if (state.dodgeLive or os.clock() - lastSentAt < 1) and not stop and character == LocalPlayer.Character then
				return
			end
			return original(character, stop, ...)
		end
		HOOK_UNDO[#HOOK_UNDO + 1] = function()
			sandy.DoPerfectDodge = original
		end
	end

	-- dot right of the Sandevistan bar: lime = perfect dodge ready, red = recharging
	local DOT_READY, DOT_WAIT = Color3.fromRGB(147, 255, 0), Color3.fromRGB(255, 45, 45)
	local dotGui = Instance.new("ScreenGui")
	dotGui.Name = "MaxsBlockerDodgeDot"
	dotGui.ResetOnSpawn = false
	dotGui.DisplayOrder = 50
	local dot = Instance.new("Frame")
	dot.AnchorPoint = Vector2.new(0.5, 0.5)
	dot.BorderSizePixel = 0
	dot.BackgroundColor3 = DOT_READY
	dot.Visible = false
	dot.Parent = dotGui
	Instance.new("UICorner", dot).CornerRadius = UDim.new(1, 0)
	local outline = Instance.new("UIStroke")
	outline.Thickness = 1
	outline.Color = Color3.fromRGB(0, 0, 0)
	outline.Parent = dot
	dotGui.Parent = guiRoots()[1]

	local hotbar, shownReady
	connect(RunService.RenderStepped, function()
		local main = LocalPlayer.PlayerGui:FindFirstChild("Main")
		if not (hotbar and hotbar:IsDescendantOf(LocalPlayer.PlayerGui)) then
			hotbar = main and main:FindFirstChild("Hotbar", true)
		end
		local last -- rightmost move slot
		if hotbar and canDodgeNow() then
			for _, slot in ipairs(hotbar:GetChildren()) do
				if slot:IsA("GuiObject") and slot.Visible and slot:FindFirstChild("Button")
					and (not last or slot.AbsolutePosition.X > last.AbsolutePosition.X) then
					last = slot
				end
			end
		end
		dot.Visible = last ~= nil
		if not last then
			return
		end
		local position, size = last.AbsolutePosition, last.AbsoluteSize
		local holder = main:FindFirstChild("Holder")
		local ultimate = holder and holder:FindFirstChild("Ultimate")
		local bar = ultimate and ultimate:FindFirstChild("DavidBar")
		-- the bar's filled strip sits 64% down its image
		local y = bar and bar.AbsolutePosition.Y + bar.AbsoluteSize.Y * 0.64 or position.Y - size.Y * 0.13
		local diameter = math.floor(size.X * 0.1 + 0.5)
		dot.Size = UDim2.fromOffset(diameter, diameter)
		-- relative to our own ScreenGui, so the top bar inset cancels out
		dot.Position = UDim2.fromOffset(position.X + size.X * 1.2 - dotGui.AbsolutePosition.X, y - dotGui.AbsolutePosition.Y)
		local ready = dodgeReady()
		if ready ~= shownReady then
			shownReady = ready
			game:GetService("TweenService"):Create(dot, TweenInfo.new(0.35, Enum.EasingStyle.Sine), {
				BackgroundColor3 = ready and DOT_READY or DOT_WAIT,
			}):Play()
		end
	end)

	-- runs from the hub's Destroy GUI button
	HOOK_UNDO[#HOOK_UNDO + 1] = function()
		dead = true
		state.dodgeLive = false
		dotGui:Destroy()
		for _, c in ipairs(conns) do
			c:Disconnect()
		end
		for model in pairs(watched) do
			unwatch(model)
		end
		for key in pairs(heldKeys) do
			sendKey(key, false)
		end
		for _, part in pairs({ boxFolder, previewBox, rangePart }) do
			part:Destroy()
		end
	end
end, function(err)
	warn("[JumpShowdownHub] Max's Blocker failed to load:", err, debug.traceback())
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
		-- Emote arms, hands, staffs, wings and props are Models too; only weapons are hidden.
		local emoteModel = obj:IsA("Model") and (HUB_ENV.JSEmoteBusy or obj.Name:sub(1, 5) == "JSHub"
			or obj.Name == "Kamutoke" or obj.Name == "D4C" or obj.Name == "jimpeestuff" or obj.Name == "Quincy cross")
		if not isWeapon or emoteModel or table.find(added, obj) then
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

	local function newRig(char)
		local jointPairs = {}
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
						jointPairs[#jointPairs + 1] = { real = child, shadow = m }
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

		return { wm = wm, model = model, animator = anim, pairs = jointPairs, Destroy = function()
			model:Destroy()
			wm:Destroy()
		end }
	end

	local function buildShadowRig(char)
		destroyShadowRig()
		local rig = newRig(char)
		shadowWM, shadowModel, shadowAnimator = rig.wm, rig.model, rig.animator
		table.move(rig.pairs, 1, #rig.pairs, 1, shadowPairs)
		return rig.animator
	end

	local function removeSkin()
		destroyShadowRig()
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

		-- Attack poses always go on the local shadow rig. Without Local only, idle and movement replicate.
		local shadow = buildShadowRig(char)
		local userAnimator = state.stardustLocalOnly and shadow or animator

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
		load(shadow, "dashUser", find(sp, "Dash", "User"), Enum.AnimationPriority.Action4, false)
		-- Load Default M1 and Dash animations on the user so weapon characters' broken M1s / Stand-off dashes match the copy.
		local defM1 = find(RS, "Animations", "Attacks", "Global", "M1", "Default")
		attack.defM1Ids = {}
		if defM1 then
			for _, step in ipairs({ "1", "2", "3", "4", "Up", "Down" }) do
				local a = find(defM1, step)
				if a and a:IsA("Animation") then
					attack.defM1Ids[a.AnimationId] = true
					local prio = (step == "Up" or step == "Down") and Enum.AnimationPriority.Action2 or Enum.AnimationPriority.Action
					load(shadow, "def_m1_" .. step, a, prio, false)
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
				load(shadow, "def_loop", dLoop, Enum.AnimationPriority.Action2, false)
			end
			if dHit and dHit:IsA("Animation") then
				attack.defDashIds[dHit.AnimationId] = true
				load(shadow, "def_dash", dHit, Enum.AnimationPriority.Action2, false)
			end
		end
		shadowConn = track(RunService.PreSimulation:Connect(function()
			if not state.stardustSkin or SCRIPT_DESTROYED then
				return
			end
			if shadowWM and workspace.CurrentCamera and shadowWM.Parent ~= workspace.CurrentCamera then
				shadowWM.Parent = workspace.CurrentCamera
			end
			local curChar = me.Character
			local curHum = curChar and curChar:FindFirstChildOfClass("Humanoid")
			if not curHum then
				return
			end
			local drive = shouldShadowDrive(curChar, curHum)
			-- Without Local only the copies stay up to date every frame, so the first covered frame is not stale.
			if drive or not state.stardustLocalOnly then
				attack.applyShadowPose(curHum, drive)
			end
		end))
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
	-- A game track the mod covers with its own pose. Only this screen: nothing on the real track is changed.
	local function isCovered(id)
		local kind = attack.ids[id]
		local isDash = kind == "loop" or kind == "dash"
		local isM1 = kind and string.sub(kind, 1, 3) == "m1_"
		return (isDash and (standSummoned or not (attack.defDashIds and attack.defDashIds[id])))
			or (isM1 and (standSummoned or not (attack.defM1Ids and attack.defM1Ids[id])))
			or (attack.fallIds and attack.fallIds[id])
			or id == attack.holsterId
			or attack.blockMap()[id] ~= nil
	end

	attack.applyShadowPose = function(hum, write)
		isSideDashing(hum) -- fills attack.sideIds
		local animator = hum:FindFirstChildOfClass("Animator")
		attack.ids = attack.ids or attackIds()
		ensureFallIds()
		local playing = {}
		for _, source in ipairs(animator and animator:GetPlayingAnimationTracks() or {}) do
			local id = source.Animation and source.Animation.AnimationId
			local block = id and attack.blockMap()[id]
			local asAction = id and (block or attack.sideIds[id])
			local asIs = id and not asAction and not state.stardustLocalOnly and source ~= invisTrack
				and source.Priority ~= Enum.AnimationPriority.Core and not isCovered(id)
			if (asAction or asIs) and shadowAnimator then
				playing[source] = true
				local weight = math.max(source.WeightCurrent, 0.001)
				local copy = attack.dashCopies[source]
				if not copy then
					copy = shadowAnimator:LoadAnimation(block or source.Animation)
					copy.Priority = asAction and Enum.AnimationPriority.Action or source.Priority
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
		if write == false then
			return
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
			return state.stardustLocalOnly
		end
		attack.ids = attack.ids or attackIds()
		ensureFallIds()
		ensureMoveIds()
		if not state.stardustLocalOnly then
			-- the real joints already show the replicated movement; take over only to cover something
			for key, t in pairs(tracks) do
				if t.IsPlaying and (key == "dashUser" or string.sub(key, 1, 4) == "def_") then
					return true
				end
			end
			-- No IsPlaying test: a stopped or finished track still poses the joints while its weight fades out.
			for _, t in ipairs(realAnimator:GetPlayingAnimationTracks()) do
				if t.WeightCurrent > 0.01 and t.Animation and isCovered(t.Animation.AnimationId) then
					return true
				end
			end
			return false
		end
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

	----- Cross Script looks: draws other script users' cosmetics on their characters, on this client -----
	;(function()
		local PeerLook = {}
		local CANDY_MODES = { "Off", "Candy Cane", "Normal Sword (candy texture)", "NORMAL skin :)" }
		local STARDUST, SUMMONED, AURA, CANDY_VFX, PINK = 1, 2, 4, 8, 16
		local peers = {} -- userId -> record
		local conn
		local STEPS = { "1", "2", "3", "4", "Up", "Down" }
		PeerLook.candyModes = CANDY_MODES

		local function has(p, bit)
			return bit32.band(p.bits, bit) ~= 0
		end

		function PeerLook.snapshot()
			local mode = table.find(CANDY_MODES, state.candyMode) or 1
			return (state.stardustSkin and STARDUST or 0) + (state.stardustSkin and standSummoned and SUMMONED or 0)
				+ (state.auraM1 and AURA or 0) + (state.candySkin and CANDY_VFX or 0) + (state.pinkChara and PINK or 0)
				+ (mode - 1) * 32
		end

		-- characters of peers wearing a skin; candy cane swords also carry the chosen mode
		function PeerLook.pinkWearers(list)
			for _, p in pairs(peers) do
				if p.player.Character and has(p, PINK) then
					list[#list + 1] = p.player.Character
				end
			end
			return list
		end

		function PeerLook.caneWearers(map)
			for _, p in pairs(peers) do
				local mode = CANDY_MODES[bit32.rshift(p.bits, 5) + 1]
				if p.player.Character and mode and mode ~= "Off" then
					map[p.player.Character] = mode
				end
			end
			return map
		end

		local function peerOf(value)
			if typeof(value) ~= "Instance" then
				return nil
			end
			for _, p in pairs(peers) do
				local char = p.player.Character
				if char and (value == char or value:IsDescendantOf(char)) then
					return p
				end
			end
			return nil
		end

		function PeerLook.wearsAura(value)
			local p = peerOf(value)
			return p ~= nil and has(p, AURA)
		end

		local function streamIn()
			pcall(function()
				require(RS.VFXStreamer.ClientStreamer):load("Stardust Crusader")
			end)
		end

		-- M1 effect of a peer with the Stardust mod. Returns true when nothing else should play; may rename the character.
		local NAME_ARG = { Swing = { 1, 3 }, SpecialSwing = { 1, 3 }, Hit = { 1, 4 }, Uppercut = { 3, 2 }, ["Down Slam"] = { 3, 2 } }
		function PeerLook.effect(name, args)
			local signature = NAME_ARG[name]
			local p = signature and peerOf(args[signature[1]])
			if not p or not has(p, STARDUST) then
				return false
			end
			if has(p, SUMMONED) then
				if name == "Swing" then
					return true
				elseif name == "Hit" then
					local victim = args[2] and args[2].Parent
					local torso = victim and victim:FindFirstChild("Torso") or args[2]
					if torso then
						pcall(function()
							require(RS.Modules.Player.Replication.VFX["Stardust Crusader"]["Heavy Barrage"]).BarrageHit(torso)
						end)
					end
					return true
				end
			end
			args[signature[2]] = "Stardust Crusader"
			args.n = math.max(args.n, signature[2])
			return false
		end

		local function strip(p)
			if p.rig then
				p.rig.Destroy()
				p.rig = nil
			end
			for _, obj in ipairs(p.added) do
				obj:Destroy()
			end
			table.clear(p.added)
			for part in pairs(p.hiddenParts) do
				part.LocalTransparencyModifier = 0
			end
			table.clear(p.hiddenParts)
			p.stand, p.mover, p.offset, p.shown = nil, nil, nil, nil
			p.tracks, p.seen, p.copies, p.auras = {}, {}, {}, {}
		end

		local function dress(p, char)
			strip(p)
			p.char = char
			local hum = char:WaitForChild("Humanoid", 5)
			local animator = hum and hum:WaitForChild("Animator", 5)
			loadSavedLook()
			if not (look and animator) or peers[p.player.UserId] ~= p or p.player.Character ~= char or not has(p, STARDUST) then
				return
			end
			streamIn()
			local stand = look.stand:Clone()
			stand.Name = "JSHubStand"
			for _, d in ipairs(stand:GetDescendants()) do
				if d:IsA("BasePart") then
					d.CanCollide, d.CanTouch, d.CanQuery, d.Massless, d.Anchored = false, false, false, true, false
				end
			end
			rejoin(stand, char)
			for _, d in ipairs(stand:GetDescendants()) do
				d:SetAttribute("Transparent", true)
			end
			stand.Parent = char
			p.stand, p.added[#p.added + 1] = stand, stand
			for _, part in ipairs(look.parts) do
				if part.Name == "Handle" and part:IsA("MeshPart") then
					local hat = part:Clone()
					hat.CanCollide, hat.CanTouch, hat.CanQuery, hat.Massless, hat.Anchored = false, false, false, true, false
					rejoin(hat, char)
					hat.Parent = char
					p.added[#p.added + 1] = hat
				end
			end
			for _, aura in ipairs(look.auras) do
				local body = char:FindFirstChild(aura.part)
				if body then
					local emitter = aura.emitter:Clone()
					emitter.Enabled = false
					emitter.Parent = body
					p.added[#p.added + 1] = emitter
					p.auras[#p.auras + 1] = emitter
				end
			end
			p.mover = find(stand, "HumanoidRootPart", "Mover")
			if p.mover then
				p.mover.C0 = CFrame.new(STAND_HIDDEN) * p.mover.C0.Rotation
			end
			p.offset = STAND_HIDDEN

			local rig = newRig(char)
			local standAnimator = stand:FindFirstChildWhichIsA("Animator", true)
			local function add(into, key, anim, priority, looped)
				if into and anim then
					local t = into:LoadAnimation(anim)
					t.Priority, t.Looped = priority, looped
					p.tracks[key] = t
				end
			end
			local move = find(RS, "Animations", "Movement", "Stardust Crusader")
			local sp = find(RS, "Animations", "Attacks", "Stardust Crusader", "Star Platinum")
			local P = Enum.AnimationPriority
			add(rig.animator, "idle", find(move, "Idle"), P.Movement, true)
			add(rig.animator, "run", find(move, "Run"), P.Movement, true)
			add(rig.animator, "walk", find(RS, "Animations", "Movement", "Walk"), P.Movement, true)
			add(rig.animator, "dashUser", find(sp, "Dash", "User"), P.Action4, false)
			local defM1 = find(RS, "Animations", "Attacks", "Global", "M1", "Default")
			local defDash = find(RS, "Animations", "Attacks", "Global", "Dash", "Default")
			p.defM1Ids, p.defDashIds = {}, {}
			for _, step in ipairs(STEPS) do
				local a = find(defM1, step)
				if a then
					p.defM1Ids[a.AnimationId] = true
					add(rig.animator, "def_m1_" .. step, a, (step == "Up" or step == "Down") and P.Action2 or P.Action, false)
				end
				add(standAnimator, "m1_" .. step, find(sp, "M1", step), (step == "Up" or step == "Down") and P.Action2 or P.Action,
					false)
			end
			for key, name in pairs({ def_loop = "Loop", def_dash = "Hit" }) do
				local a = find(defDash, name)
				if a then
					p.defDashIds[a.AnimationId] = true
					add(rig.animator, key, a, P.Action2, false)
				end
			end
			add(standAnimator, "standIdle", find(sp, "Idle"), P.Idle, true)
			add(standAnimator, "standFly", find(sp, "Fly"), P.Movement, true)
			add(standAnimator, "dashStand", find(sp, "Dash", "Stand"), P.Action, false)
			add(standAnimator, "dashFinish", find(sp, "Dash", "Hit"), P.Action2, false)
			if p.tracks.standIdle then
				p.tracks.standIdle:Play()
			end
			p.rig = rig
		end

		local function showStand(p, visible)
			if p.shown == visible then
				return
			end
			p.shown = visible
			for _, d in ipairs(p.stand:GetDescendants()) do
				if not d:GetAttribute("Invisible") then
					if d:IsA("BasePart") and d.Name ~= "HumanoidRootPart" then
						d.Transparency = visible and 0 or 1
					elseif d:IsA("ParticleEmitter") then
						d.Enabled = visible
					end
				end
			end
			for _, emitter in ipairs(p.auras) do
				emitter.Enabled = visible
			end
		end

		local function swing(p, key, duration)
			for name, t in pairs(p.tracks) do
				if name ~= key and t.IsPlaying and (string.sub(name, 1, 3) == "m1_" or string.sub(name, 1, 7) == "def_m1_") then
					t:Stop(0.1)
				end
			end
			local t = p.tracks[key]
			if t then
				t:Play(0.05, 1, 1)
				if duration and t.Length > 0 then
					t:AdjustSpeed(math.clamp(t.Length / duration, 0.75, 3))
				end
			end
		end

		local function onAttack(p, source, kind, id)
			local summoned = has(p, SUMMONED)
			local now = os.clock()
			if string.sub(kind, 1, 3) == "m1_" then
				local duration = source.Length > 0 and source.Speed > 0 and source.Length / source.Speed or nil
				if summoned then
					swing(p, kind, duration)
					p.untilTime, p.dashPose = now + (duration or 0.6), false
				elseif not p.defM1Ids[id] then
					swing(p, "def_" .. kind, duration)
				end
				return
			end
			if summoned then
				if kind == "loop" then
					p.untilTime, p.dashPose = now + 1.15, true
					for _, key in ipairs({ "dashStand", "dashUser" }) do
						if p.tracks[key] then
							p.tracks[key]:Play(0.05)
						end
					end
				else
					p.untilTime = now + 0.5
					if p.tracks.dashStand then
						p.tracks.dashStand:Stop(0.05)
					end
					if p.tracks.dashFinish then
						p.tracks.dashFinish:Play(0.05)
					end
				end
			elseif not p.defDashIds[id] then
				local t = p.tracks[kind == "loop" and "def_loop" or "def_dash"]
				if t then
					t:Play(0.05)
				end
			end
		end

		local function body(p, char)
			local hum = char:FindFirstChildOfClass("Humanoid")
			local root = char:FindFirstChild("HumanoidRootPart")
			local animator = hum and hum:FindFirstChildOfClass("Animator")
			if not (root and animator and p.stand and p.stand.Parent == char) then
				return
			end
			local summoned = has(p, SUMMONED)
			if summoned ~= p.summoned then
				p.summoned = summoned
				if summoned then
					local callout = find(RS, "Modules", "Player", "Replication", "VFX", "Stardust Crusader", "Stand", "Callout")
					local standRoot = p.stand:FindFirstChild("HumanoidRootPart")
					if callout and standRoot then
						pcall(function()
							require(RS.Modules.Player.Replication.EffectUtility).EmitEffects(callout, standRoot)
						end)
					end
				end
			end

			attack.ids = attack.ids or attackIds()
			ensureFallIds()
			isSideDashing(hum) -- fills attack.sideIds
			local blocks = attack.blockMap()
			local P = Enum.AnimationPriority
			local covered, busy, looping, mirrored = false, false, false, {}
			for _, source in ipairs(animator:GetPlayingAnimationTracks()) do
				local id = source.Animation and source.Animation.AnimationId
				if not id or source.Priority == P.Core then
					continue
				end
				local kind = attack.ids[id]
				local last = p.seen[source]
				if kind and source.IsPlaying and (not last or source.TimePosition < last - 0.1) then
					onAttack(p, source, kind, id)
				end
				p.seen[source] = source.TimePosition
				looping = looping or (kind == "loop" and source.IsPlaying)
				if source.WeightCurrent <= 0.01 then
					continue
				end
				local block = blocks[id]
				local isM1 = kind and string.sub(kind, 1, 3) == "m1_"
				local isDash = kind == "loop" or kind == "dash"
				local hide = block ~= nil or attack.fallIds[id]
					or (isM1 and (summoned or not p.defM1Ids[id]))
					or (isDash and (summoned or not p.defDashIds[id]))
				local action = attack.sideIds[id] or (source.Priority ~= P.Idle and source.Priority ~= P.Movement)
				covered = covered or (hide and true or false)
				if block or (not hide and action) then
					busy = busy or not hide
					local copy = p.copies[source]
					if not copy then
						copy = p.rig.animator:LoadAnimation(block or source.Animation)
						copy.Priority, copy.Looped = P.Action, source.Looped
						copy:Play(0, 1, 0)
						p.copies[source] = copy
					end
					mirrored[source] = true
					copy:AdjustWeight(math.max(source.WeightCurrent, 0.001), 0)
					if copy.Length > 0 then
						copy.TimePosition = math.min(source.TimePosition, copy.Length - 0.001)
					end
				end
			end
			for source, copy in pairs(p.copies) do
				if not mirrored[source] then
					copy:Stop(0)
					copy:Destroy()
					p.copies[source] = nil
				end
			end
			if not looping and p.tracks.def_loop and p.tracks.def_loop.IsPlaying then
				p.tracks.def_loop:Stop(0.1)
			end

			local velocity = root.AssemblyLinearVelocity
			local speed = Vector3.new(velocity.X, 0, velocity.Z).Magnitude
			local mode = speed > 18 and "run" or speed > 1 and "walk" or "idle"
			for _, key in ipairs({ "idle", "walk", "run" }) do
				local t = p.tracks[key]
				if t then
					if key == mode and not t.IsPlaying then
						t:Play(0.2)
					elseif key ~= mode and t.IsPlaying then
						t:Stop(0.2)
					end
				end
			end

			local cross = HUB_ENV.JSCrossScript
			local emoting = cross and cross.mirrors[p.player.UserId] ~= nil
			local rep = p.player:FindFirstChild("Replication")
			local ragdolled = char:GetAttribute("Ragdolled") or (rep and rep:GetAttribute("Ragdolled"))
			if hum.Health > 0 and not ragdolled and not emoting and (covered or not busy) then
				for _, pair in ipairs(p.rig.pairs) do
					if pair.real.Parent and pair.real.Enabled then
						pair.real.Transform = pair.shadow.Transform
					end
				end
			end

			local attacking = os.clock() < (p.untilTime or 0)
			local offset = not summoned and STAND_HIDDEN
				or attacking and (p.dashPose and STAND_DASH or STAND_ATTACK)
				or emoting and STAND_EMOTE or STAND_IDLE
			showStand(p, summoned)
			if p.mover and p.offset ~= offset then
				p.offset = offset
				game:GetService("TweenService"):Create(p.mover, TweenInfo.new(0.5, Enum.EasingStyle.Quint),
					{ C0 = CFrame.new(offset) * p.mover.C0.Rotation }):Play()
			end
			local fly = p.tracks.standFly
			if fly then
				local flying = summoned and mode == "run" and not attacking
				if flying and not fly.IsPlaying then
					fly:Play(0.2)
				elseif not flying and fly.IsPlaying then
					fly:Stop(0.2)
				end
			end

			for _, obj in ipairs(char:GetChildren()) do
				if obj ~= p.stand and (obj:IsA("Tool") or (obj:IsA("Model") and obj.Name ~= "Stand"))
					and obj.Name:sub(1, 5) ~= "JSHub" and obj.Name ~= "Kamutoke" and obj.Name ~= "D4C"
					and obj.Name ~= "jimpeestuff" and obj.Name ~= "Quincy cross"
					and not (obj.Name == "Axe" and obj:FindFirstChild("Axe")) then
					for _, d in ipairs(obj:GetDescendants()) do
						if d:IsA("BasePart") then
							d.LocalTransparencyModifier = 1
							p.hiddenParts[d] = true
						end
					end
				end
			end
		end

		local function candyVfx(p, on)
			local folder = p.player:FindFirstChild("Replication")
			if not folder then
				return
			end
			if on then
				local current = folder:GetAttribute("AnubisSkin")
				if current ~= "Candy" then
					p.candy = { folder = folder, server = current }
					folder:SetAttribute("AnubisSkin", "Candy")
				end
			elseif p.candy then
				p.candy.folder:SetAttribute("AnubisSkin", p.candy.server)
				p.candy = nil
			end
		end

		local function step()
			for _, p in pairs(peers) do
				candyVfx(p, has(p, CANDY_VFX))
				local char = p.player.Character
				if not has(p, STARDUST) then
					if p.char then
						strip(p)
						p.char = nil
					end
				elseif char and not p.busy then
					if char ~= p.char then
						p.busy = true
						task.spawn(function()
							local ok, err = pcall(dress, p, char)
							p.busy = false
							if not ok then
								warn("[JumpShowdownHub] cross script look: " .. tostring(err))
							end
						end)
					elseif p.rig then
						local ok, err = pcall(body, p, char)
						if not ok and not p.warned then
							p.warned = true
							warn("[JumpShowdownHub] cross script look: " .. tostring(err))
						end
					end
				end
			end
		end

		function PeerLook.set(userId, bits)
			local p = peers[userId]
			if not p then
				local player = Players:GetPlayerByUserId(userId)
				if not player then
					return
				end
				p = { player = player, bits = 0, added = {}, hiddenParts = {}, tracks = {}, seen = {}, copies = {}, auras = {} }
				peers[userId] = p
			end
			p.bits = bits
			conn = conn or track(RunService.PreSimulation:Connect(step))
		end

		function PeerLook.clear(userId)
			local p = peers[userId]
			if p then
				peers[userId] = nil
				strip(p)
				candyVfx(p, false)
			end
			if not next(peers) and conn then
				conn:Disconnect()
				conn = nil
			end
		end

		function PeerLook.clearAll()
			for userId in pairs(table.clone(peers)) do
				PeerLook.clear(userId)
			end
		end

		-- perfect blocks of peers with the mod use the Stardust effect too
		local ok, block = pcall(require, RS.Modules.Player.Replication.VFX.Global.Block)
		if ok and type(block.Parry) == "function" then
			local original = block.Parry
			block.Parry = function(...)
				local args = table.pack(...)
				local p = peerOf(args[1])
				if p and has(p, STARDUST) then
					args[2] = "Stardust Crusader"
					args.n = math.max(args.n, 2)
				end
				return original(table.unpack(args, 1, args.n))
			end
			HOOK_UNDO[#HOOK_UNDO + 1] = function()
				block.Parry = original
			end
		end

		HOOK_UNDO[#HOOK_UNDO + 1] = PeerLook.clearAll
		HUB_ENV.JSPeerLook = PeerLook
	end)()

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
			if state.auraM1 and char and typeof(value) == "Instance" and (value == char or value:IsDescendantOf(char)) then
				return true
			end
			return HUB_ENV.JSPeerLook ~= nil and HUB_ENV.JSPeerLook.wearsAura(value)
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
						local args = table.pack(...)
						if mine(args[signature[1]]) then
							if signature[2] then
								task.spawn(play, args[signature[2]])
							end
							return
						end
						if HUB_ENV.JSPeerLook and HUB_ENV.JSPeerLook.effect(name, args) then
							return
						end
						return original(table.unpack(args, 1, args.n))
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
			local wearers = {}
			if state.pinkChara and me.Character then
				wearers[1] = me.Character
			end
			if HUB_ENV.JSPeerLook then
				HUB_ENV.JSPeerLook.pinkWearers(wearers)
			end
			for inst, undo in pairs(applied) do
				local worn = false
				for _, char in ipairs(wearers) do
					worn = worn or inst:IsDescendantOf(char)
				end
				if not worn then
					pcall(undo)
					applied[inst] = nil
				end
			end
			for _, char in ipairs(wearers) do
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
			local slots = {} -- character -> { mode, owner, pieces, hidden, sheathOwner, sheathPieces }
			local templates = {} -- [mode] = { { part, offset, source }, ... }
			local building, failed = {}, {}
			local sheathTemplate

			local function destroyPieces(list)
				for _, piece in ipairs(list) do
					piece.part:Destroy()
				end
				table.clear(list)
			end

			local function release(char)
				local slot = slots[char]
				if not slot then
					return
				end
				slots[char] = nil
				destroyPieces(slot.pieces)
				destroyPieces(slot.sheathPieces)
				for part in pairs(slot.hidden) do
					part.LocalTransparencyModifier = 0
				end
			end

			local function remove()
				for char in pairs(table.clone(slots)) do
					release(char)
				end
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
			local function updateSheath(char, slot)
				local sheathPieces = slot.sheathPieces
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
				if slot.sheathOwner ~= handle or not sheathPieces[1] or sheathPieces[1].part.Parent ~= sheath then
					destroyPieces(sheathPieces)
					slot.sheathOwner = handle
					attach(sheathTemplate, sheath, handle, sheathPieces)
				end
				for _, piece in ipairs(sheathPieces) do
					local source = sheath:FindFirstChild(piece.source)
					if source then
						source.LocalTransparencyModifier = 1
						slot.hidden[source] = true
						piece.part.Transparency = source.Transparency
					end
				end
			end

			local function wear(char, mode)
				local slot = slots[char]
				if slot and slot.mode ~= mode then
					release(char)
					slot = nil
				end
				if not slot then
					slot = { mode = mode, pieces = {}, hidden = {}, sheathPieces = {} }
					slots[char] = slot
				end
				local pieces = slot.pieces
				if mode == TEXTURED then
					updateSheath(char, slot)
				end
				local sword = char:FindFirstChild("Anubis")
				local handle = sword and sword:FindFirstChild("Handle")
				if not handle then
					destroyPieces(pieces)
					slot.owner = nil
					return
				end
				if not templates[mode] then
					build(mode, sword, handle)
					return
				end
				if slot.owner ~= handle or not pieces[1] or pieces[1].part.Parent ~= sword then
					destroyPieces(pieces)
					slot.owner = handle
					attach(templates[mode], sword, handle, pieces)
				end
				local blade
				for _, name in ipairs(BLADE) do
					local part = sword:FindFirstChild(name)
					if part then
						blade = blade or part
						part.LocalTransparencyModifier = 1
						slot.hidden[part] = true
					end
				end
				-- Follows the sword, so the skin disappears whenever the game hides the blade.
				for _, piece in ipairs(pieces) do
					local source = piece.source and sword:FindFirstChild(piece.source) or blade
					piece.part.Transparency = source and source.Transparency or 0
				end
			end

			local function update()
				local wanted = {}
				if state.candyMode ~= OFF and me.Character then
					wanted[me.Character] = state.candyMode
				end
				if HUB_ENV.JSPeerLook then
					HUB_ENV.JSPeerLook.caneWearers(wanted)
				end
				for char in pairs(table.clone(slots)) do
					if not wanted[char] then
						release(char)
					end
				end
				for char, mode in pairs(wanted) do
					wear(char, mode)
				end
			end

			addDropdown(CosmeticsTab, "Candy cane skin", "candyMode", { OFF, CANE, TEXTURED, BIG }, false, function()
				remove()
				table.clear(failed)
			end)
			track(RunService.PreRender:Connect(update))
			HOOK_UNDO[#HOOK_UNDO + 1] = remove
		end

		addToggle(CosmeticsTab, "Pink Chara skin", "pinkChara", apply)

		local nextApply = 0
		track(RunService.Heartbeat:Connect(function()
			local now = os.clock()
			if (state.pinkChara or next(applied) or HUB_ENV.JSPeerLook) and now >= nextApply then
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
		state.crossScript = false
		local XS = { peers = {}, mirrors = {} } -- Cross Script Connecting
		state.emoteLocal = true
		state.emoteCancel = true
		state.emoteCutscene = true
		state.emotePartner = "Random friend"
		state.emoteRate = 1
		-- Measured on a real emote in place version 11161: walking is multiplied by 0.02 (16 -> 0.32), and
		-- "Boneyard March" also pushes the character forward at 10 studs/s. Other auto-movement is learned by watching.
		local SLOW = 1 / 50 -- the game sends Combat.DivideSpeed(50) for an emote (seen with Boneyard March, v11161)
		-- Emotes the game did not slow when you played the owned one. The game ships no list, so it is recorded live.
		local WALK_FILE, WALKABLE = "JumpShowdownEmoteWalk.json", {}
		if readfile and isfile and isfile(WALK_FILE) then
			local ok, data = pcall(function()
				return Http:JSONDecode(readfile(WALK_FILE))
			end)
			if ok and type(data) == "table" then
				WALKABLE = data
			end
		end
		-- Erased comes from the movement learner's saved file (place version 11161).
		-- The Moon's 4.1 is the foot travel of its "Start" walk cycle (2.73 studs per 0.67 s, place version 11161),
		-- not a measured real emote.
		local AUTO_MOVE = { ["Boneyard March"] = { x = 0, z = -10 }, Erased = { x = 0, z = -28 },
			["The Moon"] = { x = 0, z = -4.1 } }
		-- Paired clips carry their own offsets, so the partner normally shares your CFrame. These pairs would overlap
		-- there; the game places them server-side, so these positions are estimates.
		local FACING = CFrame.new(0, 0, -3) * CFrame.Angles(0, math.pi, 0)
		local BESIDE = CFrame.new(4, 0, 0)
		-- Stars and Hug clips already carry both bodies around one root, and Get Jiggy's only needs the partner turned
		-- round (read from the clips' Torso poses). The 3-player spacing of 4 studs is an estimate.
		local LEFT = CFrame.new(-4, 0, 0)
		local PLACEMENT = { UNO = FACING, ["Rock Paper Scissors"] = FACING, Handshake = FACING, Emperor = BESIDE,
			Stars = CFrame.identity, Hug = CFrame.identity, ["Get Jiggy"] = CFrame.Angles(0, math.pi, 0),
			["Jersey Joe"] = { LEFT, BESIDE },
			["Jitter Bugging"] = BESIDE, Mesmerizer = BESIDE, ["The Moon"] = CFrame.new(0, 0, 3), ["Those Who Know"] = BESIDE,
			-- Their clips put both torsos on the same spot (or there is no partner clip).
			Shadowbox = CFrame.new(0, 0, -4) * CFrame.Angles(0, math.pi, 0), ["Yuta Drag"] = FACING }
		-- The Moon's follower is pulled along behind you and turns to look at you with a short lag. The real
		-- follow is server-side and has not been recorded, so these numbers are tuned by eye, not measured.
		local MOON_FOLLOW = { gap = 3, move = 6, turn = 5, snap = 20 }
		-- Returns a function (dt) -> the follower's next CFrame.
		function MOON_FOLLOW.new(root, start)
			local pos, rot = start.Position, start.Rotation
			local flat = Vector3.new(1, 0, 1)
			return function(dt)
				local lead = root.Position
				if ((pos - lead) * flat).Magnitude > MOON_FOLLOW.snap then
					pos = (root.CFrame * CFrame.new(0, 0, MOON_FOLLOW.gap)).Position
				end
				local away = (pos - lead) * flat
				away = away.Magnitude > 0.05 and away.Unit or -(root.CFrame.LookVector * flat).Unit
				local move = MOON_FOLLOW.move * math.max(state.emoteRate, 1)
				-- Smoothing trails a moving target by speed / move, so aim that much closer to keep the gap.
				local speed = (root.AssemblyLinearVelocity * flat).Magnitude
				local goal = lead + away * math.max(MOON_FOLLOW.gap - speed / move, 2)
				pos = pos:Lerp(Vector3.new(goal.X, lead.Y, goal.Z), 1 - math.exp(-move * dt))
				pos = Vector3.new(pos.X, lead.Y, pos.Z)
				local face = Vector3.new(lead.X, pos.Y, lead.Z)
				if (face - pos).Magnitude > 0.1 then
					rot = rot:Lerp(CFrame.lookAt(pos, face).Rotation, 1 - math.exp(-MOON_FOLLOW.turn * dt))
				end
				return CFrame.new(pos) * rot
			end
		end
		local ACTION = { [Enum.AnimationPriority.Action] = true, [Enum.AnimationPriority.Action2] = true,
			[Enum.AnimationPriority.Action3] = true, [Enum.AnimationPriority.Action4] = true }

		-- Emotes whose VFX Start takes more than the character. Read from each module's Start in place version 11161.
		local VICTIM = { ["Combat Gods"] = true, ["Lets Talk"] = true, Conquest = true,
			["Enuma Elish"] = true, ["I Got This"] = true, ["Judgement Cut End"] = true, Overdrive = true,
			["Projection Sorcery"] = true, ["The Final Showdown"] = true, ["Final Matchup"] = true, ["Black Flash"] = true }
		local KILL = {} -- the game's kill emotes, filled from its own lists by emoteGroups
		-- These modules build their own extra characters, so no dummy is spawned for them.
		local OWN_RIGS = { ["Hermit Purple"] = true, ["Link Click"] = true, ["Climax Jumping"] = true, Spiderverse = true }
		local SOUND_ALIAS = { ["Do Tha Thing"] = "Do The Thing" }

		local GROUPS = { "PAID (ROBUX)", "KILL EMOTES", "UNLISTED", "MULTIPLAYER", "REGULAR" }
		local UNLISTED = 3 -- index in GROUPS of everything no game list names

		-- name -> group, read from the game's own product, kill, player-count and random-roll lists
		local function emoteGroups()
			local group = {}
			local shared_ = RS.Modules.Shared.Game
			local function put(name, index)
				for part in tostring(name):gmatch("[^+]+") do -- "Combat Gods + Isagi" is one product
					local emote = part:match("^%s*(.-)%s*$")
					group[emote] = math.min(group[emote] or index, index)
				end
			end
			local function try(what, fn)
				local ok, err = pcall(fn)
				if not ok then
					warn("[JumpShowdownHub] emote groups, " .. what .. ": " .. tostring(err))
				end
			end
			local Http = game:GetService("HttpService")
			try("products", function()
				for name, product in pairs(require(shared_.Products.Products)) do
					if product.Extra and product.Extra.IsLimitedEmote then
						put(name, 1)
					end
				end
				for name in pairs(require(shared_["Limited Emote Dates"])) do
					put(name, 1)
				end
			end)
			try("kill emotes", function()
				for _, name in ipairs(require(RS.Modules.Player.Character.Combat.UI.Emotes.KillEmoteNames)) do
					put(name, 2)
					KILL[name] = true
				end
			end)
			try("types", function()
				for name, kind in pairs(Http:JSONDecode(workspace:GetAttribute("EmoteTypes"))) do
					put(name, kind == "Kill Emote" and 2 or 4)
					KILL[name] = KILL[name] or kind == "Kill Emote" or nil
				end
			end)
			try("roll list", function()
				for _, name in ipairs(Http:JSONDecode(workspace:GetAttribute("EmoteList"))) do
					put(name, 5)
				end
			end)
			return group
		end

		-- Folders in Animations.Emotes that no game list names (leftovers, unreleased) are listed under UNLISTED; false hides them.
		local SHOW_UNLISTED = true
		local listed = emoteGroups()
		local names, emoteOfAnim = {}, {}
		for _, c in ipairs(Anims:GetChildren()) do
			-- With no list loaded at all, show every folder instead of nothing.
			if SHOW_UNLISTED or listed[c.Name] or not next(listed) then
				names[#names + 1] = c.Name
			end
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
		PLACEMENT["Gang Dance"] = BESIDE
		PLACEMENT.Conga = CFrame.new(0, 0, 3)

		-- Emotes anyone can keep joining get exactly one dummy. The game tags them "Group Emote", except The Moon,
		-- which it lists as "3 Player".
		local UNLIMITED = { ["The Moon"] = true }
		pcall(function()
			for emote, kind in pairs(Http:JSONDecode(workspace:GetAttribute("EmoteTypes"))) do
				if kind == "Group Emote" then
					UNLIMITED[emote] = true
				end
			end
		end)

		-- "Start" here is the starter's own dance (same length as "Duo"), not a waiting pose: "Duo" is the partner's.
		local LEADER_DANCE = { ["Get Jiggy"] = true, ["Jitter Bugging"] = true, Mesmerizer = true, ["Those Who Know"] = true }

		-- Which animations the user plays and which each partner plays.
		local function plan(name)
			local e = Anims:FindFirstChild(name)
			if not e then
				return nil
			end
			if e:IsA("Animation") then
				return { user = { intro = e }, partners = UNLIMITED[name] and { { intro = e } } or {} }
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
			-- The Moon: "Start" is the leader's walk (hands behind the back), "Duo" the follower's (arms forward).
			-- It is not a waiting pose.
			if name == "The Moon" then
				local lead, follow = anim(e, "Start"), anim(e, "Duo")
				if lead and follow then
					user, partners, waiting = { intro = lead }, { { intro = follow } }, nil
				end
			end
			local start = anim(e, "Start")
			if LEADER_DANCE[name] and start and duo then
				user, partners, waiting = { intro = start }, { { intro = duo } }, nil
			elseif name == "Emperor" and start and duo then
				user = { intro = start, loop = anim(e, "Loop") }
				partners, waiting = { { intro = duo, loop = anim(e, "DuoLoop") } }, nil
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
			if UNLIMITED[name] then
				partners = { partners[1] or { intro = user.intro, loop = user.loop } }
			end
			return { user = user, partners = partners, folder = e, waiting = waiting,
				seconds = body and body.seconds, once = body and body.once, ownBody = body ~= nil }
		end

		local function placement(name, i)
			local set = PLACEMENT[name]
			if type(set) == "table" then
				return set[i]
			end
			return set and set * CFrame.new((i - 1) * 3, 0, 0)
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

		local function buildPartner(forceId)
			local choice, key, label, userId = state.emotePartner, nil, nil, nil
			if forceId then
				key, label, userId, choice = forceId, "Partner", forceId, "Random friend"
			elseif choice == "Random friend" then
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
		----- "Popular" music: the game's own sound does not load, so the hub ships a loop -----
		-- Exactly 4 bars at 99 BPM as Ogg Vorbis, which has no MP3 padding gap at the loop point. The dance clip is
		-- 2 bars but 4.8667 s long, so it is sped up by "tempo" to stay on the beat.
		local POPULAR = { tempo = 4.8666668 / (465455 / 48000 / 2), volume = 1,
			file = "JSHub_Popular_loop_v1.ogg", bytes = 174507 }
		do
			local DATA = [[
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]]
			local ok, err = pcall(function()
				if not (isfile(POPULAR.file) and #readfile(POPULAR.file) == POPULAR.bytes) then
					local decode = crypt and crypt.base64decode or base64decode or base64 and base64.decode
					local bytes = decode((DATA:gsub("%s", "")))
					assert(#bytes == POPULAR.bytes, "base64 decode returned " .. #bytes .. " bytes")
					writefile(POPULAR.file, bytes)
				end
				POPULAR.asset = getcustomasset(POPULAR.file)
			end)
			if not ok then
				warn("[JumpShowdownHub] Popular music unavailable: " .. tostring(err))
			end
		end

		function POPULAR.newSound(parent)
			local sound = Instance.new("Sound")
			sound.Name, sound.SoundId, sound.Looped, sound.Volume = "JSHubPopular", POPULAR.asset, true, POPULAR.volume
			sound.RollOffMinDistance, sound.RollOffMaxDistance = 10, 200 -- the game's values for this emote
			sound.SoundGroup = SoundService:FindFirstChild("Emotes")
			sound:SetAttribute("JSHubTempo", true) -- its speed is set by the hub, not by speedOwned
			sound.Parent = parent
			return sound
		end

		local function playSound(name, char, job)
			if name == "Popular" and POPULAR.asset then
				local torso = char:FindFirstChild("Torso")
				if not torso then
					return false
				end
				local sound = POPULAR.newSound(torso)
				sound:Play()
				job[#job + 1] = sound
				return sound
			end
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
			local follow = s:FindFirstChild("Loop")
			if follow and follow:IsA("Sound") then -- Aura Monster, Ironmouse, umamusume
				s.Looped = false
				s.Ended:Once(function()
					if s.Parent then
						follow.Looped = true
						follow.SoundGroup = s.SoundGroup
						follow:Play()
					end
				end)
			end
			s.Parent = torso
			s:Play()
			if name == "Scenario" then
				s.TimePosition = SCENARIO_LEAD_IN
			end
			job[#job + 1] = s
			-- The game's module waits for a server remote, so the hub runs the song box itself (local only).
			if name == "Boombox" and char == me.Character then
				local gui = PlayerGui:FindFirstChild("BoomboxTempUI")
				local frame = gui and gui:FindFirstChild("Frame")
				local box = frame and frame:FindFirstChild("TextBox")
				if box then
					gui.Enabled = true
					local conn = box.FocusLost:Connect(function()
						local id = box.Text:match("%d+")
						if id and s.Parent then
							s.SoundId = "rbxassetid://" .. id
							s.TimePosition = 0
							s:Play()
						end
						gui.Enabled = false
						box.Text = ""
					end)
					job[#job + 1] = { Destroy = function()
						conn:Disconnect()
						gui.Enabled = false
						box.Text = ""
					end }
				end
			end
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
					local margin = math.max(0.05, (s.rate or state.emoteRate) * dt * 2)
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

		local forgeSwaps = {} -- baked Forge settings replaced for the speed slider: { data, key, original }

		local function restoreForge()
			for i = #forgeSwaps, 1, -1 do
				local swap = forgeSwaps[i]
				swap[1][swap[2]] = swap[3]
				forgeSwaps[i] = nil
			end
		end

		-- Forge emitters take counts, durations and TimeScale curves from ReplicatedStorage.VfxLibrary.ForgeFX (not from
		-- attributes) and tween them with TweenService in real time. The game caches each compiled entry by table, so
		-- the slider puts scaled copies in place of the entries and restores the originals on stop. Other players'
		-- copies of the same effects are slowed too while your emote runs.
		local function scaleForge(module, rate)
			restoreForge()
			local folder = RS:FindFirstChild("VfxLibrary")
			local library = folder and folder:FindFirstChild("ForgeFX")
			if not library or math.abs(rate - 1) < 0.001 then
				return
			end
			rate = math.max(rate, 0.05)
			local done = {}
			for _, parent in ipairs(module:GetDescendants()) do
				local id = parent:GetAttribute("ForgeFX")
				local source = type(id) == "string" and library:FindFirstChild(id)
				if source then
					local ok, data = pcall(require, source)
					if ok and type(data) == "table" and not table.isfrozen(data) then
						local count = {}
						for _, child in ipairs(parent:GetChildren()) do
							if child:IsA("ParticleEmitter") or child:IsA("Beam") then
								local n = (count[child.Name] or 0) + 1
								count[child.Name] = n
								local key = data[child.Name .. "#" .. n] ~= nil and child.Name .. "#" .. n or child.Name
								local info = data[key]
								if type(info) == "table" and not done[info] then
									local copy, hasTimeScale = table.clone(info), false
									for _, field in ipairs({ "duration", "delay", "lifetime" }) do
										if type(copy[field]) == "number" then
											copy[field] /= rate
										end
									end
									if copy.tweens then
										local tweens = {}
										for i, tween in ipairs(copy.tweens) do
											local t = table.clone(tween)
											t.duration = (t.duration or 0.1) / rate
											if t.property == "TimeScale" then
												t.from, t.to = math.min(t.from * rate, 1), math.min(t.to * rate, 1)
												hasTimeScale = true
											end
											tweens[i] = t
										end
										copy.tweens = tweens
									end
									if not hasTimeScale and child:IsA("ParticleEmitter") then
										local set = copy.set and table.clone(copy.set) or {}
										set.TimeScale = math.min((set.TimeScale or child.TimeScale) * rate, 1)
										copy.set = set
									end
									done[copy] = true
									forgeSwaps[#forgeSwaps + 1] = { data, key, info }
									data[key] = copy
								end
							end
						end
					end
				end
			end
		end

		local function restoreTimings()
			restoreForge()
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

		AURA.kept = {} -- kind -> instances that stay on after their emote, until respawn or a newer one

		function AURA.drop(kind)
			if AURA.sink then
				return
			end
			for _, inst in ipairs(AURA.kept[kind] or {}) do
				inst:Destroy()
			end
			AURA.kept[kind] = nil
			if kind == "aura" then
				AURA.worn = nil
			end
		end

		function AURA.keep(kind, list)
			if AURA.sink then -- another player's props
				table.move(list, 1, #list, #AURA.sink + 1, AURA.sink)
				return
			end
			if #list > 0 then -- an empty list means the earlier one is still on
				AURA.drop(kind)
				AURA.kept[kind] = list
			end
		end

		function AURA.remove()
			local kinds = {}
			for kind in pairs(AURA.kept) do
				kinds[#kinds + 1] = kind
			end
			for _, kind in ipairs(kinds) do
				AURA.drop(kind)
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

		function AURA.give(name, char, made) -- made: set for another player, who gets the model added to it
			local path, module = AURA.from[name], VFX:FindFirstChild(name)
			local torso = char and char:FindFirstChild("Torso")
			if not (path and module and torso) then
				return
			end
			if not made and AURA.worn and AURA.worn.Parent == char and AURA.worn:GetAttribute("Emote") == name then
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
			if not made then
				AURA.drop("aura")
			end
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
			if made then
				made[#made + 1] = model
			else
				AURA.worn = model
				AURA.kept.aura = { model }
			end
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
			XS.stopped()
			if not s.waiting and s.char == me.Character and s.hum.Health > 0 then
				AURA.give(s.name, s.char)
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
					if session == s or s.remote and XS.mirrors[s.hostId] == s then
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
		-- Your slider for your own emote, the sender's speed for a mirrored one, 1 once either has ended.
		local function liveRate(s)
			if s.remote then
				return XS.mirrors[s.hostId] == s and s.rate or 1
			end
			return session == s and state.emoteRate or 1
		end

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
				return liveRate(rec.s) -- after a stop, pending cleanup runs at normal speed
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

			-- LocalPlayer is left alone: the module's own "is my character in this scene" checks decide what you see.
			if rec.remote and rec.watcher then
				local function nothing()
					return function() end
				end
				-- global sounds become positional ones
				local speaker = Instance.new("Part")
				speaker.Name, speaker.Anchored, speaker.Transparency = "JSHubSpeaker", true, 1
				speaker.CanCollide, speaker.CanTouch, speaker.CanQuery = false, false, false
				speaker.Parent = workspace.CurrentCamera
				HOOK_UNDO[#HOOK_UNDO + 1] = function()
					speaker:Destroy()
				end
				rec.speaker = speaker
				swap[game:GetService("SoundService")] = speaker
				swap[game:GetService("Lighting")] = Instance.new("Folder")
				helper("Player/Replication/Global/RunCameraRig", function()
					return function(_, rig)
						if rig then
							task.defer(function()
								rig.Parent = nil
							end)
						end
						return function() end
					end
				end)
				for _, path in ipairs({ "CameraShake", "DepthOfField", "Vignette", "Vignette2", "ColorCorrection" }) do
					helper("Player/Replication/Global/" .. path, function()
						return nothing
					end)
				end
				helper("Player/Replication/Global/RunCameraRig/CookedAhhCameraPart", function() return nothing end) -- Vollstandig
				helper("Player/Replication/Global/Yuki_FOV", function(real)
					local silent = {}
					for key, value in pairs(real) do
						silent[key] = type(value) == "function" and function() return function() end end or value
					end
					return silent
				end)
				for real, proxy in pairs(swap) do
					if type(real) == "table" and rawget(real, "Forge") then
						rawset(proxy, "ToggleImpactFrames", function() end)
						rawset(proxy, "EmitImpactFrames", function() end)
					end
				end
			end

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
			-- Each sender gets its own copy, so mirrored emotes never share a clock with yours.
			local key = s.remote and module.Name .. "@" .. s.hostId .. (s.watcher and "@watch" or "@part") or module.Name
			local rec = warped[key]
			if rec then
				rec.s = s
				rec.real = workspace:GetServerTimeNow() -- restart the scaled clock at the real time
				rec.clock = rec.real
			else
				rec = { s = s, remote = s.remote, watcher = s.watcher }
				rec.mod = buildWarped(rec, module)
			end
			if rec.speaker then
				local player = Players:GetPlayerByUserId(s.hostId)
				local root = player and player.Character and player.Character:FindFirstChild("HumanoidRootPart")
				if root then
					rec.speaker.CFrame = root.CFrame
				end
			end
			if rec.mod then
				warped[key] = rec
			end
			return rec.mod
		end

		-- Camera, rig and particle playback that the module spawns follows the slider too.
		local function followCutscene(s, module)
			local textures, animators, emitters, tracks = {}, {}, {}, {}
			if s.realAnimator then
				animators[s.realAnimator] = true
			end
			-- A mirrored emote also plays clips on the real players (The Final Showdown waits for a marker on one).
			-- Only clips loaded here are scaled: a replicated track's Animation is not in the game tree, and its
			-- speed already includes the sender's slider.
			for animator in pairs(s.actors or {}) do
				animators[animator] = "actor"
			end
			local folder = Anims:FindFirstChild(s.name)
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
				elseif d:IsA("ParticleEmitter") and textures[d.Texture]
					and not (d.Parent and d.Parent:GetAttribute("ForgeFX")) then -- scaleForge owns these
					emitters[d] = { base = d.TimeScale }
				end
			end)
			local forgeRate = liveRate(s)
			scaleForge(module, forgeRate) -- before the module's Start emits anything
			s.conns[#s.conns + 1] = RunService.Heartbeat:Connect(function()
				local rate = liveRate(s)
				if rate ~= forgeRate then
					forgeRate = rate
					scaleForge(module, rate)
				end
				local own = {}
				-- applyRate already handles the tracks of every running emote
				local running = { s, session }
				for _, mirror in pairs(XS.mirrors) do
					running[#running + 1] = mirror
				end
				for _, emote in pairs(running) do
					for _, t in ipairs(emote.tracks) do
						own[t] = true
					end
				end
				for animator, kind in pairs(animators) do
					if animator.Parent then
						for _, t in ipairs(animator:GetPlayingAnimationTracks()) do
							local mineWalk = animator == s.realAnimator and (s.before[t] or not ACTION[t.Priority])
							local a = t.Animation
							local foreign = kind == "actor" and not (folder and a and a:IsDescendantOf(folder))
							if not own[t] and not mineWalk and not foreign then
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
			local rate = s.rate or state.emoteRate
			local trackRate = rate * (s.name == "Popular" and POPULAR.asset and POPULAR.tempo or 1)
			for _, t in ipairs(s.tracks) do
				if t.IsPlaying and not s.held[t] and math.abs(t.Speed - trackRate) > 0.001 then
					t:AdjustSpeed(trackRate)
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
					local made = {}
					local model = wrapProp(char, made)
					cross.Parent = model
					model.Parent = char
					AURA.keep("cross", made)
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
				AURA.drop("arms")
				arms.Parent = char
				AURA.keep("arms", { arms })
				local first, after = animator:LoadAnimation(intro), animator:LoadAnimation(loop)
				first.Looped, after.Looped = false, true
				first.Priority, after.Priority = Enum.AnimationPriority.Action, Enum.AnimationPriority.Action
				first.Stopped:Once(function()
					if arms.Parent then
						after:Play(0.1)
					end
				end)
				first:Play(0.1, 1, state.emoteRate)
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
		function start(cast, victim)
			cast = cast or {}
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
			-- Cross Script: a kill emote plays on a script user in range, alive or dead, and on a dummy otherwise.
			if XS.on and KILL[name] then
				cast, victim = {}, XS.nearPeer(victim)
			end
			stop()
			if XS.on and not next(cast) and not KILL[name] then
				if not victim and XS.shouldWait(name, p) then
					XS.wait(name, p)
					return
				end
			end
			if name == "Chainsaw Heart" then
				removeChainsaw()
			end
			local mineToken = token
			loading = true
			local partners, friendId = {}, nil
			for i = 1, #p.partners do
				if cast[i] or XS.on and UNLIMITED[name] then
					continue -- with Cross Script, group emotes start alone and script users may join
				end
				local model, id = buildPartner(i == 1 and victim or nil) -- yields on web calls
				if token ~= mineToken or me.Character ~= char then
					if model then
						model:Destroy()
					end
					return
				end
				if model then
					partners[#partners + 1] = { model = model, set = p.partners[i], index = i, userId = id }
					friendId = friendId or id
				end
			end
			-- These modules build the friend themselves and only need to be told who it is.
			local builtFriend = name == "Climax Jumping" or name == "Spiderverse"
			if builtFriend then
				local list = friendList()
				friendId = #list > 0 and list[math.random(#list)].Id or nil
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
				char = char, hum = hum, health = hum.Health, realAnimator = animator, looks = saveLooks(char), age = 0 }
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
			-- Held still, Cancelable or not, unless the game lets you walk in it or moves you itself.
			if not WALKABLE[name] and not AUTO_MOVE[name] then
				s.root, s.wasAnchored = root, root.Anchored
				root.AssemblyLinearVelocity = Vector3.zero
				root.Anchored = true
			end
			-- Cutscene clips push the torso under the floor; a colliding body gets flung by that.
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
			for _, entry in ipairs(partners) do
				local i, model = entry.index, entry.model
				-- Other clips carry their own layout around your CFrame, so extra partners must not be shifted.
				local offset = placement(name, i) or CFrame.identity
				if p.waiting then
					-- While waiting, the partner stands in front, facing you. On join it takes the recorded real
					-- placement if one was seen, else an estimate (3 studs in front, facing you).
					local seen = i == 1 and learned["_place_" .. name] -- recorded from two real players
					entry.joined = seen and CFrame.new(seen.x, 0, seen.z) * CFrame.Angles(0, seen.yaw, 0)
						or placement(name, i) or FACING * CFrame.new((i - 1) * 3, 0, 0)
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
				local emoteFolder = Anims:FindFirstChild(name)
				local pinned = emoteFolder and emoteFolder:FindFirstChild("Victim") and root.CFrame
				local follow = name == "The Moon" and MOON_FOLLOW.new(root, root.CFrame * offset)
				s.conns[#s.conns + 1] = RunService.PreSimulation:Connect(function(dt)
					if model.Parent and root.Parent then
						model.HumanoidRootPart.CFrame = follow and follow(dt) or (pinned or root.CFrame) * entry.offset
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

			s.cast, s.victim = cast, victim
			for i, userId in pairs(cast) do
				local player = Players:GetPlayerByUserId(userId)
				local member, set = player and player.Character, p.partners[i] or p.partners[1]
				if member and set then
					local memberAnimator = XS.actor(s, member, set)
					PROP.giveHands(member, handNames, s.job)
					firstPartner = firstPartner or member
					firstPartnerAnimator = firstPartnerAnimator or memberAnimator
				end
			end
			if victim then
				XS.hideBody(s, victim, partners[1] and partners[1].model)
			end
			local dummies = {}
			for _, entry in ipairs(partners) do
				dummies[entry.index] = entry.userId
			end
			if builtFriend then
				dummies[1] = friendId -- watchers build the same friend
			end
			XS.publish(s, { cast = cast, victim = victim, dummies = dummies })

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
				AURA.drop("hands")
				PROP.renameHands(s, char, handNames) -- its module builds the hands and removes them at the end
			elseif next(handNames) then
				AURA.drop("hands")
				local made = {}
				PROP.giveHands(char, handNames, made)
				AURA.handsEmote = name
				AURA.keep("hands", made)
			end
			for _, entry in ipairs(partners) do
				PROP.giveHands(entry.model, handNames, s.job)
			end
			PROP.wear(s, name, char, root)
			playModuleSfx(s, name, char)
			if name == "Heian Awakening" then -- the Kamutoke stays on
				local made = {}
				wearEmoteProp(name, char, root, made)
				AURA.keep("staff", made)
			else
				wearEmoteProp(name, char, root, s.job)
			end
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
			if not WALKABLE[name] then
				local combat = getCombat()
				if combat and type(combat.SpeedMultiplier) == "number" then
					combat.SpeedMultiplier *= SLOW
					hum.WalkSpeed *= SLOW
					s.slowed = combat
				end
			end
			do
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
				if s.root then
					s.root.Anchored = true -- an emote module must not release you part way through
				end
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
									start(s.cast, s.victim)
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

		----- What you keep wearing, as other script users see it: 4 bytes (aura, hands emote, flags) -----
		do
			local auraNames, emoteNames = {}, table.clone(names)
			for name in pairs(AURA.from) do
				auraNames[#auraNames + 1] = name
			end
			table.sort(auraNames)
			table.sort(emoteNames)
			local FLAGS = { staff = 1, arms = 2, cross = 4 }
			local peers = {} -- userId -> { data, char, made }

			local function worn(kind)
				local item = AURA.kept[kind] and AURA.kept[kind][1]
				return item ~= nil and me.Character ~= nil and item:IsDescendantOf(me.Character)
			end

			function AURA.snapshot()
				local aura = worn("aura") and table.find(auraNames, AURA.worn:GetAttribute("Emote")) or 0
				local hands = worn("hands") and table.find(emoteNames, AURA.handsEmote) or 0
				local flags = 0
				for kind, bit in pairs(FLAGS) do
					flags += worn(kind) and bit or 0
				end
				if aura == 0 and hands == 0 and flags == 0 then
					return ""
				end
				return string.pack(">BHB", aura, hands, flags)
			end

			function AURA.peerClear(userId)
				local peer = peers[userId]
				peers[userId] = nil
				for _, item in ipairs(peer and peer.made or {}) do
					item:Destroy()
				end
			end

			function AURA.peer(userId, data, char)
				local peer = peers[userId]
				if peer and peer.data == data and peer.char == char then
					return
				end
				AURA.peerClear(userId)
				local torso = char and char:FindFirstChild("Torso")
				local root = char and char:FindFirstChild("HumanoidRootPart")
				if not (data and torso and root) then
					return
				end
				peer = { data = data, char = char, made = {} }
				peers[userId] = peer
				task.spawn(function()
					local aura, hands, flags = string.unpack(">BHB", data)
					local made = {}
					local function has(kind)
						return bit32.band(flags, FLAGS[kind]) ~= 0
					end
					local ok, err = pcall(function()
						if auraNames[aura] then
							AURA.give(auraNames[aura], char, made)
						end
						if emoteNames[hands] then
							local handNames = PROP.handNames(emoteNames[hands]) -- may yield
							if peers[userId] == peer then
								PROP.giveHands(char, handNames, made)
							end
						end
						if peers[userId] ~= peer then
							return
						end
						if has("staff") then
							wearEmoteProp("Heian Awakening", char, root, made)
						end
						for kind, emote in pairs({ arms = "Heian Awakening", cross = "Vollstandig" }) do
							if has(kind) then
								AURA.sink = made
								local okWear, wearError = pcall(PROP.wear, { job = made }, emote, char, root)
								AURA.sink = nil
								assert(okWear, wearError)
							end
						end
					end)
					if not ok then
						warn("[JumpShowdownHub] cross script aura: " .. tostring(err))
					end
					if peers[userId] == peer then
						peer.made = made
					else
						for _, item in ipairs(made) do
							item:Destroy()
						end
					end
				end)
			end
		end

		----- Cross Script Connecting: script users in the same server see each other's local emotes -----
		do
			local VICTIM_RANGE, JOIN_RANGE = 20, 10 -- studs
						local function note(text)
				Rayfield:Notify({ Title = "Cross Script", Content = text, Duration = 4 })
			end

			-- What this client tells the others.
			local out = { nonce = 0, joinNonce = 0, joinTo = 0, leaveNonce = 0, leaveTo = 0, scene = "Normal", sceneStamp = 0,
				cos = 0 }
			local SCENE_NAMES = { "Normal", "Edgerunner Moon (Earth in the sky)", "Red Mist Ultimate (black and white)" }
			-- The newest choice wins for everyone.
			local function stampScene()
				out.scene = state.worldScene
				out.sceneStamp = math.max(math.floor(workspace:GetServerTimeNow()), out.sceneStamp + 1)
			end
			local function freshOut()
				out.emote = nil
				if state.worldScene ~= out.scene then
					stampScene()
				end
			end

			local function character(userId)
				local player = Players:GetPlayerByUserId(userId)
				return player and player.Character
			end

			-- Plays one side of an emote on any character, on this client only.
			function XS.actor(s, char, set, lead)
				local hum, root, animator = parts(char)
				if not (hum and root and animator) then
					return nil
				end
				if s.remote then
					s.actors = s.actors or {}
					s.actors[animator] = true
				end
				local shadow, shadowAnimator, joints = buildShadow(char)
				if lead then
					s.userAnimator = shadowAnimator
				end
				followRigJoints({ shadow = shadow, pairs = joints, conns = s.conns }, char)
				s.conns[#s.conns + 1] = RunService.PreSimulation:Connect(function()
					for _, pair in ipairs(joints) do
						pair[1].Transform = pair[2].Transform
					end
				end)
				s.job[#s.job + 1] = { Destroy = function()
					shadow:Destroy()
					for _, pair in ipairs(joints) do
						pair[1].Transform = CFrame.identity
					end
				end }
				return shadowAnimator, playChain(s, shadowAnimator, set, Enum.AnimationPriority.Action4)
			end

			local function prompt(s, root, hostId, emote)
				local p = Instance.new("ProximityPrompt")
				p.ActionText, p.ObjectText = "Pickup", emote -- same look as the game's item pickup
				p.KeyboardKeyCode, p.HoldDuration = Enum.KeyCode.E, 0
				p.MaxActivationDistance, p.RequiresLineOfSight = JOIN_RANGE, false
				p.Parent = root
				s.job[#s.job + 1] = p
				s.conns[#s.conns + 1] = p.Triggered:Connect(function()
					out.joinTo, out.joinNonce = hostId, out.joinNonce + 1
				end)
			end

			-- You are in someone else's emote: your character really moves there, so everyone sees the position.
			local function takePart(s, leadRoot, offset, follow)
				local char = me.Character
				local hum, root = parts(char)
				if not (hum and root) then
					return
				end
				HUB_ENV.JSEmoteBusy = true
				local step = follow and MOON_FOLLOW.new(leadRoot, leadRoot.CFrame * offset)
				s.conns[#s.conns + 1] = RunService.PreSimulation:Connect(function(dt)
					if root.Parent and leadRoot.Parent then
						root.CFrame = step and step(dt) or leadRoot.CFrame * offset
						root.AssemblyLinearVelocity = Vector3.zero
					end
				end)
				s.conns[#s.conns + 1] = RunService.Stepped:Connect(function()
					for _, model in ipairs({ char, leadRoot.Parent }) do
						for _, name in ipairs({ "Torso", "Head" }) do
							local limb = model and model:FindFirstChild(name)
							if limb then
								limb.CanCollide = false
							end
						end
					end
				end)
				s.conns[#s.conns + 1] = UIS.JumpRequest:Connect(function()
					out.leaveTo, out.leaveNonce = s.hostId, out.leaveNonce + 1
					XS.hide(s.hostId)
				end)
				s.job[#s.job + 1] = { Destroy = function()
					HUB_ENV.JSEmoteBusy = session ~= nil or nil
				end }
			end

			-- The server respawns the victim on its own timer, so their new body is kept out of sight until the scene
			-- ends, and shown again then.
			local function hideBody(s, userId, dummy)
				local hidden = {}
				local function restore()
					for part in pairs(hidden) do
						part.LocalTransparencyModifier = 0
					end
					table.clear(hidden)
				end
				local conn = RunService.PreRender:Connect(function()
					local char = character(userId)
					for _, d in ipairs(char and char:GetDescendants() or {}) do
						if d:IsA("BasePart") or d:IsA("Decal") then
							hidden[d], d.LocalTransparencyModifier = true, 1
						end
					end
				end)
				s.conns[#s.conns + 1] = conn
				s.job[#s.job + 1] = { Destroy = restore }
				s.victimUserId = userId
				s.releaseVictim = function() -- they pressed X
					conn:Disconnect()
					restore()
					for _, d in ipairs(dummy and dummy:GetDescendants() or {}) do
						if d:IsA("BasePart") or d:IsA("Decal") then
							d.LocalTransparencyModifier = 1
						end
					end
				end
			end
			XS.hideBody = hideBody

			-- The game's own kill emote X: a copy of PlayerGui.EndKillEmote without its script.
			function XS.skipButton(s, hostId)
				task.spawn(function()
					local playerGui = me:FindFirstChild("PlayerGui")
					local source = playerGui and playerGui:WaitForChild("EndKillEmote", 8)
					if XS.mirrors[hostId] ~= s then
						return
					end
					if not source then
						warn("[JumpShowdownHub] PlayerGui.EndKillEmote not found; no cancel button")
						return
					end
					local gui = source:Clone()
					for _, d in ipairs(gui:GetDescendants()) do
						if d:IsA("LuaSourceContainer") then
							d:Destroy()
						end
					end
					gui.Name, gui.ResetOnSpawn, gui.Enabled = "JSHubEndKillEmote", false, true
					gui.Parent = playerGui
					s.job[#s.job + 1] = gui
					local button = gui:FindFirstChild("Cancel", true)
					if button then
						s.conns[#s.conns + 1] = button.Activated:Connect(function()
							out.leaveTo, out.leaveNonce = hostId, out.leaveNonce + 1
							XS.hide(hostId)
						end)
					end
				end)
			end

			-- You are the victim: keep watching the scene and hold the new body until it ends.
			local function holdVictim(s, leadRoot)
				local camera = workspace.CurrentCamera
				local view = CFrame.lookAt((leadRoot.CFrame * CFrame.new(8, 4, -8)).Position, leadRoot.Position)
				local function watch()
					camera.CameraType, camera.CFrame = Enum.CameraType.Scriptable, view
				end
				watch()
				local held
				-- Holds every living body you get while the scene runs, including one that spawned before this message.
				s.conns[#s.conns + 1] = RunService.PreSimulation:Connect(function()
					local hum, root = parts(me.Character)
					if hum and root and hum.Health > 0 then
						if held ~= root then
							held = root
							watch()
						end
						root.Anchored = true
					end
				end)
				s.job[#s.job + 1] = { Destroy = function()
					if held then
						held.Anchored = false
					end
					local hum = parts(me.Character)
					camera.CameraType = Enum.CameraType.Custom
					if hum then
						camera.CameraSubject = hum
					end
				end }
			end

			function XS.hide(hostId)
				local s = XS.mirrors[hostId]
				if not s then
					return
				end
				XS.mirrors[hostId] = nil
				for _, c in ipairs(s.conns) do
					c:Disconnect()
				end
				for _, t in ipairs(s.tracks) do
					pcall(function()
						t:Stop(0.1)
					end)
				end
				for i = #s.job, 1, -1 do
					pcall(function()
						s.job[i]:Destroy()
					end)
				end
				-- Put the shared effect timings back once nothing slowed is left.
				if s.warped and not session then
					for _, other in pairs(XS.mirrors) do
						if other.warped then
							return
						end
					end
					restoreTimings()
				end
			end

			local function runModule(s, name, char, partner)
				local module = VFX:FindFirstChild(name)
				if not module or name == "Shadowbox" or name == "Chainsaw Heart" or name == "UNO"
					or name == "Rock Paper Scissors" or (VICTIM[name] and not partner) then
					return
				end
				local ok, mod = true, type(setfenv) == "function" and warpedModule(s, module)
				if mod then
					s.warped = true
					followCutscene(s, module)
				else
					ok, mod = pcall(require, module)
				end
				if not ok or type(mod) ~= "table" then
					warn("[JumpShowdownHub] cross script VFX " .. name .. ": " .. tostring(mod))
					return
				end
				local fn = mod.Start or mod.OnStart or mod.Add or mod.MONSTER
				if not fn then
					return
				end
				local args = { char }
				if VICTIM[name] then
					args = { char, partner }
				elseif name == "Link Click" or name == "My World" then
					args = { char, workspace:GetServerTimeNow() }
				elseif name == "By The Nine" then
					args = { char, Anims[name].AnimationId }
				elseif name == "Climax Jumping" or name == "Spiderverse" then
					args = { char, { Id = s.friendId or s.hostId } }
				elseif name == "Hermit Purple" then
					args = { char, { s.hostId } }
				elseif name == "Mic Up" then
					args = { Players:GetPlayerByUserId(s.hostId), char }
				end
				if name == "Final Matchup" then
					local cast = {}
					for _, role in ipairs({ "Nagi", "Isagi", "Barou" }) do
						cast[role] = { Id = s.friendId or s.hostId, Username = role }
					end
					args = { char, partner, cast }
				end
				local undo = mod.Remove or mod.End or mod.Stop
				if undo then
					s.job[#s.job + 1] = { Destroy = function()
						undo(char)
					end }
				end
				task.spawn(function()
					local okRun, err = pcall(fn, table.unpack(args, 1, 3))
					if not okRun then
						warn("[JumpShowdownHub] cross script VFX " .. name .. ": " .. tostring(err))
					end
				end)
			end

			function XS.show(msg)
				XS.hide(msg.id)
				for _, userId in pairs(msg.cast) do
					if userId == me.UserId and session then
						stop() -- joining ends your own emote
					end
				end
				local char = character(msg.id)
				local hum, root, animator = parts(char)
				local p = plan(msg.name)
				if not (hum and root and animator and p) then
					return
				end
				local s = { remote = true, hostId = msg.id, name = msg.name, rate = msg.rate, hold = {}, held = {},
					started = {}, sounds = {}, conns = {}, tracks = {}, ghosts = {}, job = {}, mine = {}, main = {} }
				XS.mirrors[msg.id] = s
				-- A watcher gets the models and positional sound, but not the camera or screen effects.
				s.watcher = msg.victim ~= me.UserId
				for _, userId in pairs(msg.cast) do
					s.watcher = s.watcher and userId ~= me.UserId
				end
				s.friendId = msg.dummies["1"]
				local function current()
					return XS.mirrors[msg.id] == s
				end
				s.conns[#s.conns + 1] = RunService.Heartbeat:Connect(function(dt)
					if char.Parent == nil and msg.victim ~= me.UserId then
						XS.hide(msg.id)
						return
					end
					applyRate(s)
					holdEnds(s, dt)
				end)

				if msg.waiting then
					local pose = p.waiting or Anims:FindFirstChild(msg.name) and anim(Anims[msg.name], "Start") or p.user.intro
					local _, t = XS.actor(s, char, { intro = pose }, true)
					if t then
						t.Looped = true
					end
					prompt(s, root, msg.id, msg.name)
					return
				end

				XS.actor(s, char, p.user, true)
				local handNames = PROP.handNames(msg.name)
				if not current() then
					return
				end
				local first, last, leadRoot = nil, 0, root
				local victimDummy
				local emoteFolder = Anims:FindFirstChild(msg.name)
				local pinned = emoteFolder and emoteFolder:FindFirstChild("Victim") and root.CFrame
				for key in pairs(msg.cast) do
					last = math.max(last, tonumber(key))
				end
				for i = 1, math.max(#p.partners, last) do
					local set = p.partners[i] or p.partners[1]
					-- A Moon follower trails the one in front, so every one of them uses the first slot.
					local offset = placement(msg.name, msg.name == "The Moon" and 1 or i) or (p.waiting and FACING)
						or CFrame.identity
					local unlimited, userId = UNLIMITED[msg.name], msg.cast[tostring(i)]
					if userId then
						local member = userId == me.UserId and me.Character or character(userId)
						if member and set then
							XS.actor(s, member, set)
							PROP.giveHands(member, handNames, s.job)
							first = first or member
							if userId == me.UserId then
								takePart(s, leadRoot, offset, unlimited and msg.name == "The Moon")
							end
							if unlimited then
								leadRoot = member.HumanoidRootPart
							end
						end
					elseif set and not unlimited then
						local model = buildPartner(msg.dummies[tostring(i)])
						if not current() then
							if model then
								model:Destroy()
							end
							return
						end
						if model then
							local follow = msg.name == "The Moon" and MOON_FOLLOW.new(leadRoot, leadRoot.CFrame * offset)
							model.HumanoidRootPart.CFrame = leadRoot.CFrame * offset
							model.Parent = workspace
							victimDummy = victimDummy or model
							s.job[#s.job + 1] = model
							s.conns[#s.conns + 1] = RunService.PreSimulation:Connect(function(dt)
								if model.Parent and root.Parent then
									model.HumanoidRootPart.CFrame = follow and follow(dt) or (pinned or root.CFrame) * offset
									for _, d in ipairs(model:GetChildren()) do
										if d:IsA("BasePart") then
											d.CanCollide = false
										end
									end
								end
							end)
							local partnerAnimator = model.Humanoid:FindFirstChildOfClass("Animator")
							if partnerAnimator then
								playChain(s, partnerAnimator, set, Enum.AnimationPriority.Action4)
							end
							PROP.giveHands(model, handNames, s.job)
							first = first or model
						end
					end
				end
				if msg.victim then
					hideBody(s, msg.victim, victimDummy)
					if msg.victim == me.UserId then
						holdVictim(s, root)
						if KILL[msg.name] then
							XS.skipButton(s, msg.id)
						end
					end
				end
				local sound = playSound(msg.name, char, s.job)
				if sound then
					s.sounds[sound] = sound.PlaybackSpeed
					sound.PlaybackSpeed *= s.rate
				end
				addProps(msg.name, char, s.job)
				AURA.sink = s.job -- their props must not replace what you are wearing
				local okWear, wearError = pcall(PROP.wear, s, msg.name, char, root)
				AURA.sink = nil
				if not okWear then
					warn("[JumpShowdownHub] cross script props " .. msg.name .. ": " .. tostring(wearError))
				end
				playModuleSfx(s, msg.name, char)
				wearEmoteProp(msg.name, char, root, s.job)
				if msg.name == "Climax Jumping" and not char:FindFirstChild("jimpeestuff") then
					wearClimaxProp(char, root, s.job)
				end
				if VFX:FindFirstChild(msg.name) then
					if p.user.intro then
						ghost(s, animator, p.user.intro)
					end
					for _, n in ipairs({ "Keyframeless", "Start", "User", "Loop" }) do
						local a = p.folder and anim(p.folder, n)
						if a and a ~= p.user.intro and not (p.ownBody and n == "User") then
							ghost(s, animator, a)
						end
					end
				end
				-- Skip ahead by the time the message took. Before the module starts: it times its effects from here.
				local late = (math.floor(workspace:GetServerTimeNow() * 100) - msg.stamp) % 65536 / 100
				if late < 60 then
					for _, t in ipairs(s.tracks) do
						if t.Looped and t.Length > 0 then
							t.TimePosition = late * s.rate % t.Length
						elseif t.Length == 0 or late * s.rate < t.Length then
							t.TimePosition = late * s.rate
						end
					end
					if sound and sound.TimeLength > 0 then
						sound.TimePosition = late * s.rate % sound.TimeLength
					end
				end
				followVfxSounds(s, msg.name)
				runModule(s, msg.name, char, first)
				if UNLIMITED[msg.name] and not msg.cast["1"] then
					prompt(s, root, msg.id, msg.name)
				elseif UNLIMITED[msg.name] then
					local mine = false
					for _, userId in pairs(msg.cast) do
						mine = mine or userId == me.UserId
					end
					if not mine then
						prompt(s, root, msg.id, msg.name)
					end
				end
			end

			-- Called by the local emote code.
			function XS.publish(s, extra)
				if not XS.on then
					return
				end
				local e = { name = s.name, rate = state.emoteRate, waiting = extra.waiting, victim = extra.victim,
					cast = {}, dummies = {} }
				for i, userId in pairs(extra.cast or {}) do
					e.cast[tostring(i)] = userId
				end
				for i, userId in pairs(extra.dummies or {}) do
					e.dummies[tostring(i)] = userId
				end
				e.stamp = math.floor(workspace:GetServerTimeNow() * 100) % 65536
				out.emote, out.nonce = e, out.nonce + 1
			end

			function XS.stopped()
				out.emote = nil
			end

			XS.note = note

			-- The preferred user if still in range (replays keep their victim), else the nearest one.
			function XS.nearPeer(preferred)
				local _, root = parts(me.Character)
				if not root then
					return nil
				end
				local best, bestDistance = nil, VICTIM_RANGE
				for userId in pairs(XS.peers) do
					local _, other = parts(character(userId))
					local distance = other and (other.Position - root.Position).Magnitude
					if distance and distance <= VICTIM_RANGE then
						if userId == preferred then
							return userId
						end
						if distance <= bestDistance then
							best, bestDistance = userId, distance
						end
					end
				end
				return best
			end

			function XS.shouldWait(name, p)
				return XS.on and #p.partners > 0 and not UNLIMITED[name]
			end

			-- The opening pose, until another script user presses E.
			function XS.wait(name, p)
				local char = me.Character
				local hum, _, animator = parts(char)
				local s = { name = name, waiting = true, char = char, hum = hum, health = hum.Health, looks = {},
					realAnimator = animator, userAnimator = animator, hold = {}, held = {}, started = {}, sounds = {},
					conns = {}, tracks = {}, ghosts = {}, job = {}, mine = {}, main = {}, before = {}, age = 0 }
				for _, t in ipairs(animator:GetPlayingAnimationTracks()) do
					s.before[t] = true
				end
				session, HUB_ENV.JSEmoteBusy = s, true
				local pose = p.waiting or Anims:FindFirstChild(name) and anim(Anims[name], "Start") or p.user.intro
				local _, t = XS.actor(s, char, { intro = pose }, true)
				if t then
					t.Looped = true
				end
				s.conns[#s.conns + 1] = RunService.Heartbeat:Connect(function()
					if me.Character ~= char or hum.Health <= 0 or interrupted(s) then
						stop()
					end
				end)
				s.conns[#s.conns + 1] = UIS.JumpRequest:Connect(function()
					stop()
				end)
				XS.publish(s, { waiting = true })
			end

			local function onJoin(userId)
				local s = session
				if not s or not (s.waiting or UNLIMITED[s.name]) then
					return
				end
				local cast, index = table.clone(s.cast or {}), 1
				for _, member in pairs(cast) do
					if member == userId then
						return
					end
				end
				while cast[index] do
					index += 1
				end
				cast[index] = userId
				state.emoteName = s.name
				start(cast)
			end

			-- Transport: our state rides on a few invisible animation tracks, whose Speed replicates exactly. The game
			-- only replicates a handful of tracks, so the message is sent in 2-byte pieces that repeat forever.
			-- Each value is seq (2 bits) * 2^22 + piece index * 2^16 + 2 bytes + 1.
			local LANES, TICK, BASE = 4, 0.1, 4100 -- BASE doubles as the protocol version
			local function checksum(data)
				local h = #data
				for i = 1, #data do
					h = (h * 31 + data:byte(i)) % 65536
				end
				return h
			end

			local function carrier()
				local self, tracks, owner, words, seq, last, cursor, nextAt = {}, {}, nil, {}, 0, nil, 0, 0

				function self.clear()
					for _, t in pairs(tracks) do
						pcall(function()
							t:Stop(0)
							t:Destroy()
						end)
					end
					table.clear(tracks)
				end

				function self.send(animator, data)
					assert(#data <= 124, "state too long")
					if data ~= last then
						last, seq, cursor, nextAt = data, (seq + 1) % 4, 0, 0
						words = { #data, checksum(data) }
						for i = 1, #data, 2 do
							words[#words + 1] = data:byte(i) * 256 + (data:byte(i + 1) or 0)
						end
					end
					if animator ~= owner then
						self.clear()
						owner, nextAt = animator, 0
					end
					if os.clock() < nextAt then
						return
					end
					nextAt = os.clock() + TICK
					for lane = 1, LANES do
						local index = cursor % #words
						cursor = index + 1
						local value = seq * 4194304 + index * 65536 + words[index + 1] + 1
						local t = tracks[lane]
						if not t then
							local animation = Instance.new("Animation")
							animation.AnimationId = "rbxassetid://" .. (BASE + lane)
							t = animator:LoadAnimation(animation)
							t.Priority, t.Looped = Enum.AnimationPriority.Core, true
							tracks[lane] = t
						end
						if not t.IsPlaying then
							t:Play(0, 0.001, value)
						else
							t:AdjustSpeed(value)
						end
					end
				end
				return self
			end

			-- One per other player: collects the pieces. read() returns (their carriers are present, a complete message or nil).
			local function receiver()
				local seq, got = nil, {}
				return function(animator)
					local present = false
					for _, t in ipairs(animator:GetPlayingAnimationTracks()) do
						local id = t.Animation and tonumber(t.Animation.AnimationId:match("^rbxassetid://(%d+)$"))
						local value = id and id > BASE and id <= BASE + LANES and math.floor(t.Speed + 0.5) - 1
						if value and value >= 0 then
							present = true
							local s = value // 4194304
							if s ~= seq then
								seq, got = s, {}
							end
							got[value % 4194304 // 65536] = value % 65536
						end
					end
					local length = got[0]
					if not (length and got[1] and length <= 124) then
						return present
					end
					local bytes = {}
					for i = 1, math.ceil(length / 2) do
						local word = got[i + 1]
						if not word then
							return present
						end
						bytes[#bytes + 1] = string.char(word // 256, word % 256)
					end
					local data = table.concat(bytes):sub(1, length)
					return present, checksum(data) == got[1] and data or nil
				end
			end

			local function pack(out)
				local e, flags, parts = out.emote, 0, {}
				local function add(bit, text)
					flags += bit
					parts[#parts + 1] = text
				end
				local function ids(list)
					local items = {}
					for i, userId in pairs(list) do
						items[#items + 1] = string.pack(">BI6", tonumber(i), userId)
					end
					table.sort(items)
					return string.char(#items) .. table.concat(items)
				end
				if e then
					add(1, string.pack(">Bs1BH", out.nonce % 256, e.name, math.clamp(math.floor(e.rate * 20 + 0.5), 0, 255),
						e.stamp))
					if e.waiting then
						flags += 2
					end
					if e.victim then
						add(4, string.pack(">I6", e.victim))
					end
					if next(e.cast) then
						add(8, ids(e.cast))
					end
					if next(e.dummies) then
						add(16, ids(e.dummies))
					end
				end
				if out.joinNonce > 0 then
					add(32, string.pack(">BI6", out.joinNonce % 256, out.joinTo))
				end
				if out.leaveNonce > 0 then
					add(64, string.pack(">BI6", out.leaveNonce % 256, out.leaveTo))
				end
				if out.sceneStamp > 0 then
					add(128, string.pack(">BI4", table.find(SCENE_NAMES, out.scene) or 1, out.sceneStamp))
				end
				-- appended last: a copy without this field just ignores it
				return string.char(flags, out.cos) .. table.concat(parts) .. (out.aura or "")
			end

			local function unpackState(data)
				local flags, at = data:byte(1), 3
				local function has(bit)
					return bit32.band(flags, bit) ~= 0
				end
				local function read(format)
					local values = { string.unpack(format, data, at) }
					at = table.remove(values)
					return table.unpack(values)
				end
				local function ids()
					local list = {}
					for _ = 1, read(">B") do
						local i, userId = read(">BI6")
						list[tostring(i)] = userId
					end
					return list
				end
				local s = { cos = data:byte(2), joinNonce = 0, joinTo = 0, leaveNonce = 0, leaveTo = 0, sceneStamp = 0 }
				if has(1) then
					local nonce, name, rate, stamp = read(">Bs1BH")
					s.nonce = nonce
					s.emote = { name = name, rate = rate / 20, stamp = stamp, waiting = has(2), cast = {}, dummies = {} }
					if has(4) then
						s.emote.victim = read(">I6")
					end
					if has(8) then
						s.emote.cast = ids()
					end
					if has(16) then
						s.emote.dummies = ids()
					end
				end
				if has(32) then
					s.joinNonce, s.joinTo = read(">BI6")
				end
				if has(64) then
					s.leaveNonce, s.leaveTo = read(">BI6")
				end
				if has(128) then
					local index
					index, s.sceneStamp = read(">BI4")
					s.scene = SCENE_NAMES[index]
				end
				if at + 3 <= #data then
					s.aura = data:sub(at, at + 3)
				end
				return s
			end

			local beacon, peers, readers, warned = carrier(), {}, {}, false

			local function drop(userId)
				peers[userId], XS.peers[userId], readers[userId] = nil, nil, nil
				XS.hide(userId)
				AURA.peerClear(userId)
				if HUB_ENV.JSPeerLook then
					HUB_ENV.JSPeerLook.clear(userId)
				end
			end

			local function apply(userId, old, new)
				local e, before = new.emote, old and old.emote
				if e and (not before or old.nonce ~= new.nonce) then
					local msg = table.clone(e)
					msg.id = userId
					task.spawn(XS.show, msg)
				elseif not e and before then
					XS.hide(userId)
				elseif e and XS.mirrors[userId] then
					XS.mirrors[userId].rate = e.rate
				end
				if HUB_ENV.JSPeerLook then
					HUB_ENV.JSPeerLook.set(userId, new.cos)
				end
				if new.scene and new.sceneStamp > out.sceneStamp then
					out.scene, out.sceneStamp = new.scene, new.sceneStamp
					if state.worldScene ~= new.scene and HUB_ENV.JSApplyScene then
						state.worldScene = new.scene
						local dropdown = HUB_ENV.JSSceneDropdown
						if not (dropdown and pcall(dropdown.Set, dropdown, { new.scene })) then
							HUB_ENV.JSApplyScene(new.scene)
						end
					end
				end
				if old and new.joinNonce ~= old.joinNonce and new.joinTo == me.UserId then
					task.spawn(onJoin, userId)
				end
				if old and new.leaveNonce ~= old.leaveNonce then
					local mirror = XS.mirrors[new.leaveTo]
					if mirror and mirror.victimUserId == userId then
						mirror.releaseVictim()
					elseif new.leaveTo == me.UserId then
						if session and session.victimUserId == userId then
							session.releaseVictim() -- the victim pressed X: your emote goes on, as in the game
						else
							stop()
						end
					end
				end
			end

			local function step()
				local _, _, animator = parts(me.Character)
				if animator then
					if state.worldScene ~= out.scene then
						stampScene()
					end
					out.cos = HUB_ENV.JSPeerLook and HUB_ENV.JSPeerLook.snapshot() or 0
					out.aura = AURA.snapshot()
					if out.emote then
						out.emote.rate = state.emoteRate
					end
					beacon.send(animator, pack(out))
				end
				for _, player in ipairs(Players:GetPlayers()) do
					if player ~= me then
						local _, _, other = parts(player.Character)
						local present, data
						if other then
							readers[player.UserId] = readers[player.UserId] or receiver()
							present, data = readers[player.UserId](other)
						end
						local peer = peers[player.UserId]
						if present and peer then
							peer.seen = os.clock()
						end
						if peer and peer.state then
							AURA.peer(player.UserId, peer.state.aura, player.Character)
						end
						if data then
							if not peer then
								peer = {}
								peers[player.UserId], XS.peers[player.UserId] = peer, true
								note(player.DisplayName .. " is connected.")
							end
							peer.seen = os.clock()
							if data ~= peer.data then
								local old = peer.state
								peer.data, peer.state = data, unpackState(data)
								apply(player.UserId, old, peer.state)
							end
						end
					end
				end
				for userId, peer in pairs(table.clone(peers)) do
					-- Tracks vanish while a character respawns, so only drop after a while.
					if not Players:GetPlayerByUserId(userId) or os.clock() - peer.seen > 10 then
						drop(userId)
					end
				end
			end

			local connection
			local function close()
				XS.on = false
				if connection then
					connection:Disconnect()
					connection = nil
				end
				beacon.clear()
				for userId in pairs(table.clone(peers)) do
					drop(userId)
				end
				for userId in pairs(table.clone(XS.mirrors)) do
					XS.hide(userId)
				end
				if HUB_ENV.JSPeerLook then
					HUB_ENV.JSPeerLook.clearAll()
				end
			end

			function XS.set(on)
				close()
				if not on then
					return
				end
				freshOut()
				XS.on = true
				connection = track(RunService.Heartbeat:Connect(function()
					local ok, err = pcall(step)
					if not ok and not warned then
						warned = true
						warn("[JumpShowdownHub] cross script: " .. tostring(err))
					end
				end))
			end

			HOOK_UNDO[#HOOK_UNDO + 1] = close
			HUB_ENV.JSCrossScript = XS
		end

		----- Learner: watches real emotes (yours and other players') for speed and body props -----
		do
			local watch = setmetatable({}, { __mode = "k" })
			local nextScan = 0
			local slowedAt = -math.huge
			local remotes = RS:FindFirstChild("Remotes")
			local divide = remotes and remotes:FindFirstChild("Combat") and remotes.Combat:FindFirstChild("DivideSpeed")
			if divide then
				track(divide.OnClientEvent:Connect(function(amount)
					if type(amount) == "number" and amount >= 10 then
						slowedAt = os.clock()
					end
				end))
			end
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
					local owner = Players:GetPlayerFromCharacter(char)
					if not (hum and root and animator) or (session and char == me.Character)
						or owner and XS.mirrors[owner.UserId] then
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
						local combat = char == me.Character and divide and not HUB_ENV.JSEmoteBusy and getCombat()
						if combat and combat:GetState("Emoting") then
							local walks = (slowedAt < w.since - 1.5 and hum.WalkSpeed >= 8) or nil
							if WALKABLE[name] ~= walks then
								WALKABLE[name] = walks
								if writefile then
									pcall(writefile, WALK_FILE, Http:JSONEncode(WALKABLE))
								end
							end
						end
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
			"PressedSlotWithEmote", "Create", "GetSortedEmotes", "FilterSwap" }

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
			local group = emoteGroups()
			ui.GetSortedEmotes = function(self)
				local list = original.GetSortedEmotes(self)
				table.sort(list, function(a, b)
					local ga, gb = group[a] or UNLISTED, group[b] or UNLISTED
					if ga ~= gb then
						return ga < gb
					end
					return a < b
				end)
				return list
			end
			-- A heading is shown only while the search leaves something under it.
			ui.FilterSwap = function(self, text)
				original.FilterSwap(self, text)
				if not self.Swap then
					return
				end
				local scrolling = self.Swap.Body.Contents.Canvas.Scrolling
				local shown = {}
				for _, row in ipairs(scrolling:GetChildren()) do
					if row:IsA("ImageButton") and row.Visible and self.EmoteData[row.Name] then
						shown[group[row.Name] or UNLISTED] = true
					end
				end
				for index in ipairs(GROUPS) do
					local heading = scrolling:FindFirstChild("JSHubGroup" .. index)
					if heading then
						heading.Visible = shown[index] == true
					end
				end
			end
			local function addHeadings(self)
				local scrolling = self.Swap.Body.Contents.Canvas.Scrolling
				local first, count = {}, {}
				for order, name in ipairs(self:GetSortedEmotes()) do
					local index = group[name] or UNLISTED
					first[index] = first[index] or order
					count[index] = (count[index] or 0) + 1
					local row = scrolling:FindFirstChild(name)
					if row then
						row.LayoutOrder = order * 2
					end
				end
				for index, title in ipairs(GROUPS) do
					local heading = scrolling:FindFirstChild("JSHubGroup" .. index)
					if first[index] then
						if not heading then
							heading = Instance.new("TextLabel")
							heading.Name, heading.BackgroundTransparency = "JSHubGroup" .. index, 1
							heading.Font, heading.TextSize = Enum.Font.GothamBold, 13
							heading.TextColor3 = Color3.fromRGB(255, 210, 90)
							heading.ZIndex = scrolling.ZIndex + 2
							heading.Parent = scrolling
						end
						heading.Text = `{title}  ({count[index]})`
						heading.LayoutOrder = first[index] * 2 - 1
					elseif heading then
						heading:Destroy()
					end
				end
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
				addHeadings(self)
				self:FilterSwap(self.Swap.Header.Input.Contents.TextBox.Text)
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
					o.SwapDirty = true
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
					local all = ui.GUI:GetDescendants()
					table.move(ui.SwapPanel:GetDescendants(), 1, #ui.SwapPanel:GetDescendants(), #all + 1, all)
					for _, inst in ipairs(all) do
						if inst.Parent and (inst.Name == "JSHubLocalTag" or inst.Name:match("^JSHubGroup")) then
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
				{ "emoteSlots", "Wheel slots", min = 2, max = #names, step = 1, format = "%d" },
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
					if slots and slots >= 2 then
						state.emoteSlots = math.min(math.floor(slots), #names)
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
					return math.clamp(math.floor(getCount()), 2, #names)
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

				local SLOT_SIGNALS = { "MouseEnter", "MouseLeave", "MouseButton1Down", "MouseButton1Up", "MouseButton2Down" }

				-- The game's slot boxes are squares that overlap and leave gaps, so their own events are switched off.
				local function muteSlots(ui)
					if not getconnections then
						return
					end
					for _, part in pairs(ui.Slots) do
						for _, signal in ipairs(SLOT_SIGNALS) do
							for _, connection in ipairs(getconnections(part[signal])) do
								connection:Disable()
							end
						end
					end
				end

				-- Hover and click go by pie slice instead: the mouse angle around the wheel's centre.
				local function slices(r)
					local ui = r.ui
					if not getconnections then
						warn("[JumpShowdownHub] getconnections is missing; the wheel keeps the game's square hitboxes.")
						return
					end
					local UIS = game:GetService("UserInputService")
					local TweenService = game:GetService("TweenService")
					local holdThread, pressed

					local function inside(gui, point)
						local at, size = gui.AbsolutePosition, gui.AbsoluteSize
						return point.X >= at.X and point.Y >= at.Y and point.X <= at.X + size.X and point.Y <= at.Y + size.Y
					end

					local function keyAt(input)
						if not ui.GUI.Enabled or ui.Closing then
							return nil
						end
						local point = Vector2.new(input.Position.X, input.Position.Y) -- same space as AbsolutePosition
						if ui.FocusingOnSlot and ui.SwapPanel.Parent and inside(ui.SwapPanel, point) then
							return nil
						end
						local radial = ui.Radial
						local d = point - (radial.AbsolutePosition + radial.AbsoluteSize / 2)
						local radius = d.Magnitude / math.max(radial.AbsoluteSize.X, 1)
						if radius < 0.15 or radius > 0.5 then -- the centre circle and everything outside the wheel
							return nil
						end
						local count = ui.SlotCount
						local turn = (math.atan2(d.X, -d.Y) - angleOf(1, count)) / (2 * math.pi / count)
						return tostring(math.floor(turn + 0.5) % count + 1)
					end

					local function grow(key, factor)
						local part = ui.Slots[key]
						local scale = part and part:FindFirstChildOfClass("UIScale")
						if scale then
							TweenService:Create(scale, TweenInfo.new(0.12, Enum.EasingStyle.Quad),
								{ Scale = (scale:GetAttribute("BaseScale") or 1) * factor }):Play()
						end
					end

					local function cancelHold()
						if holdThread then
							task.cancel(holdThread)
						end
						holdThread, pressed = nil, nil
					end

					local function hover(key)
						if ui.FocusingOnSlot and key ~= ui.FocusingOnSlot then
							key = nil -- while the emote list is open only its own slot reacts
						end
						local old = ui.HoveredSlot
						if key == old then
							return
						end
						if old and old ~= ui.FocusingOnSlot then
							cancelHold()
							ui:LeaveSlot(old)
						end
						if key then
							ui.HoveredSlot = key
							ui:ShowSelected(0) -- the hook above works out the rotation from HoveredSlot
							game:GetService("SoundService").GUI.Hover:Play()
							grow(key, 1.3)
							local dummy = ui.SlotTracks[key]
							if dummy then
								dummy:AdjustSpeed(1)
							end
						end
					end

					local function isClick(input)
						return input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch
					end

					local c = r.connections
					c[#c + 1] = UIS.InputChanged:Connect(function(input)
						if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
							hover(keyAt(input))
						end
					end)
					c[#c + 1] = UIS.InputBegan:Connect(function(input)
						local right = input.UserInputType == Enum.UserInputType.MouseButton2
						local key = (right or isClick(input)) and keyAt(input)
						if not key then
							return
						end
						hover(key)
						if right then
							ui:OpenSwap(key)
							return
						end
						cancelHold()
						pressed = key
						grow(key, 0.9)
						holdThread = task.delay(0.3, function() -- held: open the emote list, like the game
							holdThread = nil
							ui:OpenSwap(key)
							grow(key, 1.3)
						end)
					end)
					c[#c + 1] = UIS.InputEnded:Connect(function(input)
						if not (isClick(input) and holdThread) then
							return
						end
						local key = pressed
						cancelHold()
						if keyAt(input) == key then
							grow(key, 1.12)
							ui:PressedSlotWithEmote(key)
						end
					end)
					c[#c + 1] = ui.GUI:GetPropertyChangedSignal("Enabled"):Connect(function()
						if not ui.GUI.Enabled then
							cancelHold()
							if ui.HoveredSlot then
								ui:LeaveSlot(ui.HoveredSlot)
							end
						end
					end)
					muteSlots(ui)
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
						muteSlots(self)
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
					slices(r)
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
					if d:IsA("Sound") and d.SoundGroup == group and not d:GetAttribute("JSHubTempo") then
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

		----- Popular music for everyone else running the script (and for your own owned emote) -----
		do
			local animation, voices = Anims:FindFirstChild("Popular"), {} -- character -> Sound

			local function dancing(char)
				local hum = char:FindFirstChildOfClass("Humanoid")
				local animator = hum and hum:FindFirstChildOfClass("Animator")
				for _, t in ipairs(animator and animator:GetPlayingAnimationTracks() or {}) do
					if t.IsPlaying and t.WeightTarget > 0.01 and t.Animation
						and t.Animation.AnimationId == animation.AnimationId then
						return t
					end
				end
			end

			local function drop(char)
				voices[char]:Destroy()
				voices[char] = nil
			end

			if POPULAR.asset and animation and animation:IsA("Animation") then
				track(RunService.Heartbeat:Connect(function()
					local present = {}
					for _, p in ipairs(Players:GetPlayers()) do
						local char = p.Character
						-- A hub emote plays its own copy of the music.
						local t = char and not XS.mirrors[p.UserId] and not (p == me and (session or HUB_ENV.JSEmoteBusy))
							and dancing(char)
						local torso = t and char:FindFirstChild("Torso")
						if torso then
							present[char] = true
							local sound = voices[char]
							if not sound or sound.Parent ~= torso then
								if sound then
									drop(char)
								end
								sound = POPULAR.newSound(torso)
								sound:Play()
								sound.TimePosition = (t.TimePosition / POPULAR.tempo) % (465455 / 48000)
								voices[char] = sound
							end
							sound.PlaybackSpeed = math.max(t.Speed, 0) / POPULAR.tempo
							if p ~= me then -- your own character is scaled by the volume slider already
								sound.Volume = math.min(POPULAR.volume * state.emoteVolume, 10)
							end
						end
					end
					for char in pairs(voices) do
						if not present[char] then
							drop(char)
						end
					end
				end))
				HOOK_UNDO[#HOOK_UNDO + 1] = function()
					for char in pairs(voices) do
						drop(char)
					end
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

UtilTab:CreateSection("Cross Script Connecting")
addToggle(UtilTab, "Cross Script Connecting", "crossScript", function(on)
	if HUB_ENV.JSCrossScript then
		HUB_ENV.JSCrossScript.set(on)
	end
end)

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
				if not folder and scene.grayMap then
					-- The game no longer ships this scene's sky and lighting; the black and white map is all code.
					local air = Lighting:FindFirstChildOfClass("Atmosphere")
					if air then
						local copy = air:Clone()
						table.insert(removed, air)
						air.Parent = nil
						copy.Parent = Lighting
						table.insert(added, copy)
					end
					UI.sceneProps = {}
					UI.muteGrade = true
					UI.grayOut()
					Rayfield:Notify({ Title = "World Scene", Content = "Red Mist sky is not in this game version: black and white map only.", Duration = 5 })
				elseif not folder then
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
	HUB_ENV.JSSceneDropdown = addDropdown(
		QualityTab,
		"World Scene",
		"worldScene",
		{ "Normal", "Edgerunner Moon (Earth in the sky)", "Red Mist Ultimate (black and white)" },
		false,
		UI.applyScene
	)
	HUB_ENV.JSApplyScene = UI.applyScene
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
