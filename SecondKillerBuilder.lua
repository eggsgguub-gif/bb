--[[
================================================================================
  SecondKillerBuilder (MERGED)  -> ServerScriptService (Server Script)
================================================================================
  ОБЪЕДИНЁННАЯ СИСТЕМА (две системы в одной):

  • СЛОТ 1  — "появляющийся" киллер (как было в SecondKillerBuilder):
        анимация появления (Spawn), дым на риге + дым BlackBlock1,
        невидимость до RevealTime, блок движения на время появления,
        кат-сцена камеры (ServerStorage.camera), способность E (шар-снаряд),
        рывок Q, удар (ЛКМ).

  • СЛОТ 2  — "ЧИСТЫЙ ЛИСТ" (как было в killerspawn):
        спавн МГНОВЕННО, БЕЗ появления, БЕЗ дыма, БЕЗ невидимости,
        БЕЗ блока движения, БЕЗ кат-сцены. Только:
        движение + прыжок + OverShoulder-камера ПОД ТЕЛОСЛОЖЕНИЕ модели,
        удар (ЛКМ) с хитбоксом/уроном, бег Shift со стаминой, эмоции (B).

  • 3-й игрок и далее — обычный Roblox-персонаж (не трогаем).
  • Слот освобождается при выходе игрока.

  СТРУКТУРА В ServerStorage:
    ServerStorage.SecondKillerSource   (Model)  — модель киллера 1
    ServerStorage.<имя модели 2>       (Model)  — модель киллера 2 (впиши ниже)
    ServerStorage.CustomCharacterClient (LocalScript) — общий клиент
    ServerStorage.camera               (опц.)   — кадры кат-сцены для СЛОТА 1
================================================================================
]]

------------------------------------------------------------------------
-- ЕДИНЫЙ КОНФИГ ОБОИХ КИЛЛЕРОВ
------------------------------------------------------------------------
------------------------------------------------------------------------
-- КОНФИГ КИЛЛЕРОВ -> вынесен в ModuleScript "KillerConfig" (ReplicatedStorage).
-- Сервер берёт KILLERS / MAX_KILLER_SLOTS / SPAWN_POSITION_CLEAN из модуля.
-- ФОЛБЭК: если модуль не найден/не загрузился (например, забыли положить его
-- в ReplicatedStorage), сервер НЕ падает -- работает с пустым набором и пишет
-- предупреждение. Так старый и новый рабочий процесс совместимы.
------------------------------------------------------------------------
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local KILLERS, MAX_KILLER_SLOTS, SPAWN_POSITION_CLEAN
do
	local cfgModule = ReplicatedStorage:WaitForChild("KillerConfig", 5)
	local ok, cfg = pcall(function()
		return cfgModule and require(cfgModule) or nil
	end)
	if ok and type(cfg) == "table" and type(cfg.KILLERS) == "table" then
		KILLERS = cfg.KILLERS
		MAX_KILLER_SLOTS = cfg.MAX_KILLER_SLOTS or #KILLERS
		SPAWN_POSITION_CLEAN = cfg.SPAWN_POSITION_CLEAN or Vector3.new(1286.557, 125.283, -6.903)
	else
		warn("[Killer] ReplicatedStorage.KillerConfig (ModuleScript) не найден или повреждён -- киллеры отключены. Положи модуль KillerConfig в ReplicatedStorage.")
		KILLERS = {}
		MAX_KILLER_SLOTS = 0
		SPAWN_POSITION_CLEAN = Vector3.new(1286.557, 125.283, -6.903)
	end
end

local RIG_CFG = { AddHumanoidIfMissing = true, ForceRigType = "" }

------------------------------------------------------------------------
local Players           = game:GetService("Players")
local ServerStorage     = game:GetService("ServerStorage")
local InsertService     = game:GetService("InsertService")
local Workspace         = game:GetService("Workspace")
local RunService        = game:GetService("RunService")
local Debris            = game:GetService("Debris")
local TweenService      = game:GetService("TweenService")

------------------------------------------------------------------------
-- REMOTE EVENTS
------------------------------------------------------------------------
local function getRemote(name)
	local r = ReplicatedStorage:FindFirstChild(name)
	if not r then r = Instance.new("RemoteEvent"); r.Name = name; r.Parent = ReplicatedStorage end
	return r
end
local remote      = getRemote("CustomCharacterRemote")  -- появление/способность/тряска
local hitRemote   = getRemote("KillerHitRemote")        -- удар
local emoteRemote = getRemote("KillerEmoteRemote")      -- эмоции
local runRemote   = getRemote("KillerRunRemote")        -- бег (Shift)
local blockRemote = getRemote("KillerBlockRemote")      -- блок (F)
local flyRemote   = getRemote("KillerFlyRemote")        -- полёт (пробел): урон при приземлении
local shockRemote = getRemote("KillerShockRemote")     -- звуковая волна (Q) киллера 2
local stunRemote  = getRemote("KillerStunRemote")      -- стан (клиентский эффект у оглушённого: размытие + звук + тряска)

------------------------------------------------------------------------
-- RATE-LIMIT РЕМОУТОВ (защита от спама FireServer; НЕ анти-чит, не кикает —
-- просто молча отбрасывает слишком частые/невалидные вызовы, чтобы клиент
-- не мог завалить сервер событиями). Современный паттерн: один общий стор
-- + обёртка connectGuarded поверх OnServerEvent.
------------------------------------------------------------------------
local RemoteGuard = {}
do
	-- лимиты вызовов в секунду на игрока для каждого ремоута (с запасом).
	local LIMITS = {
		[hitRemote]   = 12,   -- удары: кулдаун и так режет, лимит на всякий
		[remote]      = 20,   -- способность/события появления
		[emoteRemote] = 6,
		[runRemote]   = 30,   -- состояние бега меняется часто — даём запас
		[blockRemote] = 30,
		[flyRemote]   = 30,
		[shockRemote] = 6,    -- волна Q: кулдаун и так режет, лимит на всякий
	}
	local buckets = setmetatable({}, { __mode = "k" }) -- [player] = {[remote]={tokens,last}}

	function RemoteGuard.allow(remoteObj, plr)
		if typeof(plr) ~= "Instance" or not plr:IsA("Player") then return false end
		local limit = LIMITS[remoteObj] or 20
		local pb = buckets[plr]
		if not pb then pb = {}; buckets[plr] = pb end
		local b = pb[remoteObj]
		local now = os.clock()
		if not b then
			b = { tokens = limit, last = now }; pb[remoteObj] = b
		end
		-- токен-бакет: пополняем по времени, тратим 1 на вызов
		b.tokens = math.min(limit, b.tokens + (now - b.last) * limit)
		b.last = now
		if b.tokens < 1 then return false end
		b.tokens -= 1
		return true
	end

	-- Обёртка: подключает обработчик с авто-проверкой rate-limit и базовой
	-- валидацией, что у игрока есть риг-киллер. Возвращает соединение.
	function RemoteGuard.connect(remoteObj, handler, requireKiller)
		return remoteObj.OnServerEvent:Connect(function(plr, ...)
			if not RemoteGuard.allow(remoteObj, plr) then return end
			if requireKiller then
				local rig = plr.Character
				if not rig or not rig:GetAttribute("KillerSlot") then return end
			end
			handler(plr, ...)
		end)
	end
end


------------------------------------------------------------------------
-- ХЕЛПЕРЫ КОНФИГА
------------------------------------------------------------------------
local function num(parent, name, value)
	local v = Instance.new("NumberValue"); v.Name = name; v.Value = tonumber(value) or 0; v.Parent = parent; return v
end
local function int(parent, name, value)
	local v = Instance.new("IntValue"); v.Name = name; v.Value = math.floor(tonumber(value) or 0); v.Parent = parent; return v
end
local function str(parent, name, value)
	local v = Instance.new("StringValue"); v.Name = name; v.Value = value; v.Parent = parent; return v
end
local function bool(parent, name, value)
	local v = Instance.new("BoolValue"); v.Name = name; v.Value = value and true or false; v.Parent = parent; return v
end
local function vec(parent, name, value)
	local v = Instance.new("Vector3Value"); v.Name = name; v.Value = value; v.Parent = parent; return v
end

local function normalizeAssetId(v)
	if v == nil then return "" end
	if typeof(v) == "number" then
		if v <= 0 then return "" end
		return "rbxassetid://" .. string.format("%.0f", v)
	end
	v = tostring(v):gsub("%s", "")
	if v == "" or v == "0" then return "" end
	if v:match("^%d+$") then return "rbxassetid://" .. v end
	return v
end

------------------------------------------------------------------------
-- ПУБЛИКАЦИЯ КОНФИГА ПО СЛОТАМ (clients читают свой слот по атрибуту KillerSlot)
------------------------------------------------------------------------
local cfgRoot = ReplicatedStorage:FindFirstChild("CustomCharacterConfig")
if cfgRoot then cfgRoot:Destroy() end
cfgRoot = Instance.new("Folder"); cfgRoot.Name = "CustomCharacterConfig"; cfgRoot.Parent = ReplicatedStorage

local function publishSlotConfig(slot, K)
	local cfg = Instance.new("Folder"); cfg.Name = "Slot" .. slot; cfg.Parent = cfgRoot

	str(cfg, "Mode", K.Mode or "Clean")

	-- Анимации
	local fAnim = Instance.new("Folder"); fAnim.Name = "Animations"; fAnim.Parent = cfg
	-- ДОБАВЛЕНО: "VoiceAnim" — анимация ГОЛОВЫ на время реплики (Sounds.Voice).
	-- ДОБАВЛЕНО: "WalkLow" — анимация движения "раненого" киллера (HP <= 30%).
	for _, k in ipairs({ "Idle", "Walk", "WalkLow", "NearDeath", "Hit", "Hit2", "Spawn", "Ability", "AbilityAir", "Dash", "Hurt", "Death", "VoiceAnim" }) do
		str(fAnim, k, normalizeAssetId(K.Animations[k]))
	end

	-- Звуки
	local fSnd = Instance.new("Folder"); fSnd.Name = "Sounds"; fSnd.Parent = cfg
	for _, k in ipairs({ "Idle", "Walk", "Walk2", "Hit", "Spawn", "Ability", "AbilityStart", "Dash", "Damage", "DeathMusic" }) do
		str(fSnd, k, normalizeAssetId(K.Sounds[k]))
	end
	num(fSnd, "Volume", K.Sounds.Volume)
	num(fSnd, "AbilityDelay", K.Sounds.AbilityDelay or 0)   -- задержка звука выстрела после активации E
	num(fSnd, "RunStepSpeed", K.Sounds.RunStepSpeed or 1)   -- ускорение звука шагов при беге
	num(fSnd, "DeathMusicVolume", K.Sounds.DeathMusicVolume)
	num(fSnd, "MinDistance", K.Sounds.MinDistance)
	num(fSnd, "MaxDistance", K.Sounds.MaxDistance)

	-- Боевые / стамина
	num(cfg, "MaxStamina",   K.MaxStamina or 100)
	num(cfg, "StaminaRegen", K.StaminaRegen or 12)
	num(cfg, "StaminaDrain", K.StaminaDrain or 18)
	num(cfg, "RunSpeed",     K.RunSpeed or 26)
	num(cfg, "WalkSpeed",    K.WalkSpeed or 16)
	num(cfg, "HitRange",     K.HitRange or 6)
	num(cfg, "HitCooldown",  K.HitCooldown or 2)

	-- Способность E (флаги наличия способностей)
	bool(cfg, "AbilityEnabled", K.AbilityEnabled)
	bool(cfg, "DashEnabled", K.DashEnabled)
	str(cfg, "AbilityKey", K.Ability.Key)
	num(cfg, "AbilityCooldown", K.Ability.Cooldown)
	do
		local col = K.Ability.Color or Color3.fromRGB(255, 150, 40)
		local cv = Instance.new("Color3Value"); cv.Name = "AbilityColor"; cv.Value = col; cv.Parent = cfg
	end

	-- Рывок Q
	str(cfg, "DashKey", K.Dash.Key)
	num(cfg, "DashCooldown", K.Dash.Cooldown)
	num(cfg, "DashSpeed", K.Dash.Speed)
	num(cfg, "DashTime", K.Dash.Time)

	-- Звуковая волна (Q) — публикуем флаг наличия и параметры (для клиента/превью)
	bool(cfg, "ShockwaveEnabled", K.ShockwaveEnabled)
	do
		local SW = K.Shockwave or {}
		local fSW = Instance.new("Folder"); fSW.Name = "Shockwave"; fSW.Parent = cfg
		str(fSW, "Key", SW.Key or "Q")
		num(fSW, "Cooldown", SW.Cooldown or 10)
		num(fSW, "Damage", SW.Damage or 40)
		num(fSW, "Radius", SW.Radius or 60)
		num(fSW, "RingHeight", SW.RingHeight or 14)
		num(fSW, "Thickness", SW.Thickness or 4)
		num(fSW, "ExpandTime", SW.ExpandTime or 0.45)
		do
			local col = SW.Color or Color3.fromRGB(120, 200, 255)
			local cv = Instance.new("Color3Value"); cv.Name = "Color"; cv.Value = col; cv.Parent = fSW
		end
		str(fSW, "SoundId", normalizeAssetId(SW.SoundId))
		num(fSW, "SoundVolume", SW.SoundVolume or 7)
		num(fSW, "ShakeDuration", SW.ShakeDuration or 0.5)
		num(fSW, "ShakeMagnitude", SW.ShakeMagnitude or 5)
		str(fSW, "AnimId", normalizeAssetId(SW.AnimId))
	end

	-- Блок (F) — анимация блока на удержании
	do
		local B = K.Block or {}
		local fBlock = Instance.new("Folder"); fBlock.Name = "Block"; fBlock.Parent = cfg
		str(fBlock, "Key", B.Key or "F")
		str(fBlock, "AnimId", normalizeAssetId(B.AnimId))
		-- ===== НОВОЕ: трёхфазная анимация блока (подъём -> удержание -> опускание) =====
		-- Если полей в конфиге слота нет — уходят пустые строки, и клиент
		-- работает по-старому (одна зацикленная анимация AnimId).
		str(fBlock, "RaiseAnimId", normalizeAssetId(B.RaiseAnimId))
		str(fBlock, "HoldAnimId",  normalizeAssetId(B.HoldAnimId))
		str(fBlock, "LowerAnimId", normalizeAssetId(B.LowerAnimId))
		num(fBlock, "DamageMultiplier", B.DamageMultiplier or 0.2)
		num(fBlock, "SpeedMultiplier", B.SpeedMultiplier or 0.35)
	end

	-- Полёт (пробел)
	do
		local F = K.Fly or {}
		local fFly = Instance.new("Folder"); fFly.Name = "Fly"; fFly.Parent = cfg
		bool(fFly, "Enabled", F.Enabled)
		num(fFly, "Height", F.Height or 25)
		num(fFly, "MaxStamina", F.MaxStamina or 100)
		num(fFly, "Drain", F.Drain or 16)
		num(fFly, "Regen", F.Regen or 10)
		num(fFly, "GroundDelay", F.GroundDelay or 2.0)
		num(fFly, "RiseSpeed", F.RiseSpeed or 40)
		num(fFly, "LandTime", F.LandTime or 1.5)
		num(fFly, "LandRadius", F.LandRadius or 14)
		num(fFly, "LandDamage", F.LandDamage or 120)
		-- НОВОЕ: скорость/инерция/наклоны полёта (если в конфиге слота не заданы — дефолты)
		num(fFly, "FlySpeed",   F.FlySpeed or 0)      -- 0 = клиент возьмёт скорость ходьбы (старое поведение)
		num(fFly, "Accel",      F.Accel or 6)
		num(fFly, "Decel",      F.Decel or 9)
		num(fFly, "TurnSpeed",  F.TurnSpeed or 6)
		num(fFly, "BankAngle",  F.BankAngle or 0)     -- 0 = без крена (старое поведение)
		num(fFly, "LeanForward", F.LeanForward or 0)
		num(fFly, "PitchAngle", F.PitchAngle or 0)    -- 0 = без тангажа
		num(fFly, "TiltSmooth", F.TiltSmooth or 7)
		str(fFly, "TakeoffAnim", normalizeAssetId(F.TakeoffAnim))
		str(fFly, "TakeoffSound", normalizeAssetId(F.TakeoffSound))
		str(fFly, "FlyAnim", normalizeAssetId(F.FlyAnim))
		str(fFly, "FlySound", normalizeAssetId(F.FlySound))
		str(fFly, "LandAnim", normalizeAssetId(F.LandAnim))
		str(fFly, "LandSound", normalizeAssetId(F.LandSound))
	end

	-- Появление
	bool(cfg, "LockMovementDuringSpawn", K.LockMovementDuringSpawn)
	num(cfg, "SpawnRevealTime", K.Spawn.RevealTime)
	bool(cfg, "HideDuringSpawn", K.Spawn.HideDuringSpawn)

	-- Наклоны
	local fLean = Instance.new("Folder"); fLean.Name = "Lean"; fLean.Parent = cfg
	bool(fLean, "Enabled", K.Lean.Enabled)
	num(fLean, "Angle", K.Lean.Angle)
	num(fLean, "Speed", K.Lean.Speed)
	bool(fLean, "Invert", K.Lean.Invert)

	-- Камера
	local C = K.Camera
	local fCam = Instance.new("Folder"); fCam.Name = "Camera"; fCam.Parent = cfg
	str(fCam, "Mode", C.Mode)
	bool(fCam, "AutoScaleToModel", C.AutoScaleToModel)
	num(fCam, "OTSDistance", C.OTSDistance or 0)
	num(fCam, "OTSShoulder", C.OTSShoulder or 0)
	num(fCam, "OTSHeight", C.OTSHeight or 0)
	num(fCam, "OTSDistanceMul", C.OTSDistanceMul or 1.4)
	num(fCam, "OTSHeightMul", C.OTSHeightMul or 0.55)
	num(fCam, "OTSShoulderMul", C.OTSShoulderMul or 0.4)
	num(fCam, "OTSSensitivity", C.OTSSensitivity)
	bool(fCam, "CameraCollision", C.CameraCollision)
	num(fCam, "MinCollisionDist", C.MinCollisionDist or 1.0)
	num(fCam, "WalkBobAmplitude", C.WalkBobAmplitude)
	num(fCam, "WalkBobFrequency", C.WalkBobFrequency)
	num(fCam, "WalkBobSway", C.WalkBobSway)
	num(fCam, "DashFOV", C.DashFOV or 0)
	num(fCam, "AbilityFOV", C.AbilityFOV or 0)
	num(fCam, "FlyFOV", C.FlyFOV or 0)
	num(fCam, "FlyHoldFOV", C.FlyHoldFOV or 0)
	num(fCam, "FlyFOVInTime", C.FlyFOVInTime or 0.5)
	num(fCam, "FlyLandFOV", C.FlyLandFOV or 0)
	num(fCam, "FlyLandFOVTime", C.FlyLandFOVTime or 0.35)
	num(fCam, "HurtFOV", C.HurtFOV or 0)
	-- ===== НОВОЕ: камера, закреплённая на кости рига (вид сбоку) =====
	-- Публикуем клиенту имя кости и параметры бокового вида. Если в конфиге
	-- слота полей нет — уходят безопасные дефолты ("" = обычная камера).
	str(fCam, "CameraBone", C.CameraBone or "")
	bool(fCam, "CameraSideView", C.CameraSideView == true)
	num(fCam, "CameraSideAngle", C.CameraSideAngle or 90)
	num(fCam, "CameraBoneSmoothing", C.CameraBoneSmoothing or 14)
	vec(fCam, "FollowOffset", C.FollowOffset or Vector3.new(0,0,0))
	num(fCam, "Smoothness", C.Smoothness or 1)
	num(fCam, "LookHeight", C.LookHeight or 0)
	vec(fCam, "FixedPosition", C.FixedPosition or Vector3.new(0,0,0))
	bool(fCam, "LookAtCharacter", C.LookAtCharacter)
	num(fCam, "HoldTime", C.HoldTime or 0)
	bool(fCam, "ReturnToPlayer", C.ReturnToPlayer)
	for i, kf in ipairs(C.Keyframes or {}) do
		local f = Instance.new("Folder"); f.Name = "KF" .. i; f.Parent = fCam
		num(f, "time", kf.time); vec(f, "offset", kf.offset); vec(f, "look", kf.look)
	end

	-- Колесо эмоций
	local fEm = Instance.new("Folder"); fEm.Name = "Emotes"; fEm.Parent = cfg
	local E = K.Emotes or {}
	str(fEm, "OpenKey", E.OpenKey or "B")
	local fList = Instance.new("Folder"); fList.Name = "List"; fList.Parent = fEm
	for i, e in ipairs(E.List or {}) do
		local item = Instance.new("Folder"); item.Name = "Emote" .. i; item.Parent = fList
		str(item, "Name", e.Name or ("Эмоция " .. i))
		str(item, "AnimId", normalizeAssetId(e.AnimId))
		str(item, "MusicId", normalizeAssetId(e.MusicId))
		num(item, "MusicVolume", e.MusicVolume or 4)
	end
end

-- Публикуем конфиги для всех заданных слотов (это просто данные в ReplicatedStorage).
-- Реальная защита от "пустого" слота — в assignSlot: слот не выдаётся,
-- если не собрался шаблон (TEMPLATES[slot] == nil), поэтому клиент рига
-- никогда не будет ждать конфиг слота, который не используется.
for i = 1, MAX_KILLER_SLOTS do
	if KILLERS[i] then publishSlotConfig(i, KILLERS[i]) end
end

------------------------------------------------------------------------
-- КАТ-СЦЕНА ПОЯВЛЕНИЯ (только СЛОТ 1): кадры из ServerStorage.camera
------------------------------------------------------------------------
local function buildSpawnCutscene()
	local camModel = ServerStorage:FindFirstChild("camera")
	if not camModel then
		warn("[Killer] ServerStorage.camera не найден — кат-сцена появления отключена.")
		return
	end
	local framesParent = camModel:FindFirstChild("Frames") or camModel
	local list = {}
	for _, ch in ipairs(framesParent:GetDescendants()) do
		local cf
		if ch:IsA("BasePart") then cf = ch.CFrame
		elseif ch:IsA("Attachment") then cf = ch.WorldCFrame
		elseif ch:IsA("CFrameValue") then cf = ch.Value
		end
		if cf then
			local n = tonumber(string.match(ch.Name, "%d+"))
			table.insert(list, { n = n or (#list + 1), cf = cf })
		end
	end
	if #list < 1 then
		warn("[Killer] В ServerStorage.camera нет кадров — кат-сцена отключена.")
		return
	end
	table.sort(list, function(a, b) return a.n < b.n end)

	-- кат-сцена пишется в КОНФИГ СЛОТА 1
	local slot1 = cfgRoot:FindFirstChild("Slot1")
	if not slot1 then return end
	local f = Instance.new("Folder"); f.Name = "SpawnCutscene"; f.Parent = slot1
	int(f, "Count", #list)
	for i, fr in ipairs(list) do
		local v = Instance.new("CFrameValue"); v.Name = "CF" .. i; v.Value = fr.cf; v.Parent = f
	end
	print(("[Killer] Кат-сцена появления (слот 1): %d кадров."):format(#list))
end
buildSpawnCutscene()

------------------------------------------------------------------------
-- СБОРКА РИГА
------------------------------------------------------------------------
local function resolveBodyMesh(model, bodyPartName)
	if bodyPartName and bodyPartName ~= "" then
		local named = model:FindFirstChild(bodyPartName, true)
		if named and named:IsA("BasePart") then return named end
	end
	local biggest, body = 0, nil
	for _, part in ipairs(model:GetDescendants()) do
		if part:IsA("BasePart") and part.Name ~= "HumanoidRootPart" then
			local vol = part.Size.X * part.Size.Y * part.Size.Z
			if vol > biggest then biggest = vol; body = part end
		end
	end
	return body
end

local function applyBodyMesh(part, meshId)
	if not meshId or meshId == "" or meshId == "rbxassetid://0" then return end
	if part:IsA("MeshPart") then
		local savedSize = part.Size
		pcall(function() part.MeshId = meshId end)
		part.Size = savedSize
	else
		local sm = part:FindFirstChildOfClass("SpecialMesh") or Instance.new("SpecialMesh")
		sm.MeshType = Enum.MeshType.FileMesh
		pcall(function() sm.MeshId = meshId end)
		sm.Parent = part
	end
end

local function getModelBounds(char, root)
	local minX, maxX = math.huge, -math.huge
	local minY, maxY = math.huge, -math.huge
	local minZ, maxZ = math.huge, -math.huge
	local found = false
	for _, d in ipairs(char:GetDescendants()) do
		if d:IsA("BasePart") and d ~= root then
			found = true
			local p, s = d.Position, d.Size
			minX = math.min(minX, p.X - s.X/2); maxX = math.max(maxX, p.X + s.X/2)
			minY = math.min(minY, p.Y - s.Y/2); maxY = math.max(maxY, p.Y + s.Y/2)
			minZ = math.min(minZ, p.Z - s.Z/2); maxZ = math.max(maxZ, p.Z + s.Z/2)
		end
	end
	if not found then return nil end
	return {
		bottomY = minY, topY = maxY,
		centerX = (minX + maxX) / 2, centerZ = (minZ + maxZ) / 2,
		width = maxX - minX, depth = maxZ - minZ,
	}
end

local function extractAsset(container)
	for _, c in ipairs(container:GetChildren()) do
		if c:IsA("Model") then return c end
	end
	local hasPart = false
	for _, c in ipairs(container:GetDescendants()) do
		if c:IsA("BasePart") then hasPart = true; break end
	end
	if not hasPart then return nil end
	local wrap = Instance.new("Model")
	for _, c in ipairs(container:GetChildren()) do c.Parent = wrap end
	return wrap
end

local function loadSource(K)
	if K.CharacterId and K.CharacterId > 0 then
		local ok, container = pcall(function() return InsertService:LoadAsset(K.CharacterId) end)
		if not ok or not container then
			warn("[Killer] LoadAsset не удался:", K.CharacterId, container); return nil
		end
		local a = extractAsset(container); container:Destroy(); return a
	end
	if not K.SourceName or K.SourceName == "" then return nil end
	local src = ServerStorage:FindFirstChild(K.SourceName)
	if not src then warn("[Killer] Нет модели", K.SourceName, "в ServerStorage"); return nil end
	local inner = src:FindFirstChild("StarterCharacter") or src
	return inner:Clone()
end

------------------------------------------------------------------------
-- СКЕЛЕТ-ХИТБОКС ("зона поражения"). Проблема: у меша тела CanCollide=false,
-- а HumanoidRootPart — узкий столбик, поэтому лучи (полёт шара E и пр.)
-- пролетали СКВОЗЬ киллера. Решение: невидимый скелет из query-частей
-- (ноги/торс/голова) по габаритам модели: ФИЗИКЕ НЕ мешает
-- (CanCollide=false, Massless), но ловит Raycast/Spherecast/GetPartBounds*
-- (CanQuery/CanTouch=true). Скелет получают ВСЕ киллеры И боты, т.к.
-- он создаётся прямо в шаблоне рига.
------------------------------------------------------------------------
local function buildHitboxSkeleton(model, root, b, modelHeight)
	local w = math.max(b.width, 2)
	local d = math.max(b.depth, 2)
	local cx, cz = b.centerX, b.centerZ
	local bottomY = b.bottomY
	local function seg(name, sx, sy, sz, yFrac)
		local p = Instance.new("Part")
		p.Name = name
		p.Size = Vector3.new(sx, sy, sz)
		p.CFrame = CFrame.new(cx, bottomY + modelHeight * yFrac, cz)
			* (root.CFrame - root.CFrame.Position)   -- та же ориентация, что у рига
		p.Transparency = 1
		p.CanCollide = false     -- физике не мешает (ходьба/толчки как раньше)
		p.CanQuery = true        -- ЛОВИТ лучи и объёмные проверки
		p.CanTouch = true
		p.Massless = true
		p.Anchored = false
		p.CastShadow = false
		p:SetAttribute("IsHitbox", true)
		p:SetAttribute("OrigTransparency", 1)   -- чтобы reveal после спавна НЕ проявил его
		p.Parent = model
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = root; weld.Part1 = p; weld.Parent = p
		return p
	end
	-- силуэт: ноги (низ, поуже) / торс (широкий) / голова (верх)
	seg("HitboxLegs",  w * 0.55, modelHeight * 0.50, d * 0.55, 0.25)
	seg("HitboxTorso", w * 0.90, modelHeight * 0.34, d * 0.90, 0.67)
	seg("HitboxHead",  w * 0.50, modelHeight * 0.16, d * 0.50, 0.92)
end

local function buildCharacterModel(K)
	local source = loadSource(K)
	if not source then return nil end

	local model = source:IsA("Model") and source or Instance.new("Model")
	if model ~= source then source.Parent = model end
	model.Name = "CustomCharacterRig"

	for _, name in ipairs({ "InitialPoses", "AnimSaves", "Animate", "Health" }) do
		local junk = model:FindFirstChild(name); if junk then junk:Destroy() end
	end
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("AnimationController") then d:Destroy() end
	end

	local bodyMesh = resolveBodyMesh(model, K.BodyPartName)
	if not bodyMesh then warn("[Killer] Нет тела", K.BodyPartName); model:Destroy(); return nil end
	applyBodyMesh(bodyMesh, K.BodyMeshId)

	local root = model:FindFirstChild("HumanoidRootPart")
	if not root then
		root = Instance.new("Part"); root.Name = "HumanoidRootPart"; root.Parent = model
	end

	local b = getModelBounds(model, root)
	if not b then warn("[Killer] Нет габаритов"); model:Destroy(); return nil end
	local modelHeight = math.max(b.topY - b.bottomY, 1)
	local rootCenterY = b.bottomY + modelHeight / 2

	root.Transparency = 1
	root.Anchored = false
	root.Massless = false
	root.CFrame = CFrame.new(b.centerX, rootCenterY, b.centerZ)
		* (bodyMesh.CFrame - bodyMesh.CFrame.Position)

	local hrpWidth = math.max(tonumber(K.HRPWidth) or 1.4, 0.4)

	local hipHeight
	if K.CollisionMode == "RootBox" then
		root.Size = Vector3.new(hrpWidth, modelHeight, hrpWidth)
		root.CanCollide = true
		hipHeight = 0
		for _, d in ipairs(model:GetDescendants()) do
			if d:IsA("BasePart") and d ~= root then
				d.Anchored = false; d.CanCollide = false
				d.Massless = (d ~= bodyMesh)
			end
		end
	else
		-- "Mesh": узкий коллайдер на root (как в killerspawn), меш — визуальный
		root.Size = Vector3.new(hrpWidth, 2, hrpWidth)
		root.CanCollide = true
		hipHeight = math.max(modelHeight / 2 - 1, 0)
		for _, d in ipairs(model:GetDescendants()) do
			if d:IsA("BasePart") and d ~= root then
				d.Anchored = false
				d.CanCollide = false
				d.Massless = (d ~= bodyMesh)
			end
		end
	end

	-- невидимый скелет-хитбокс: зона поражения для чужих выстрелов/лучей
	buildHitboxSkeleton(model, root, b, modelHeight)

	local hum = model:FindFirstChildOfClass("Humanoid")
	if not hum and RIG_CFG.AddHumanoidIfMissing then
		hum = Instance.new("Humanoid")
	end

	if hum then
		hum.Parent = model
		if RIG_CFG.ForceRigType ~= nil and RIG_CFG.ForceRigType ~= "" then
			pcall(function() hum.RigType = Enum.HumanoidRigType[RIG_CFG.ForceRigType] end)
		end
		hum.WalkSpeed = K.WalkSpeed
		hum.JumpPower = 0
		hum.UseJumpPower = true
		-- Прыжок отключён у всех киллеров (пробел у 2-го используется под полёт)
		pcall(function() hum:SetStateEnabled(Enum.HumanoidStateType.Jumping, false) end)
		hum.HipHeight = hipHeight
		hum.AutoRotate = true
		hum.BreakJointsOnDeath = false
		pcall(function() hum.AutomaticScalingEnabled = false end)
		pcall(function()
			hum.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
			hum.NameDisplayDistance = 0
			hum.HealthDisplayDistance = 0
		end)
		if not hum:FindFirstChildOfClass("Animator") then
			Instance.new("Animator").Parent = hum
		end
	else
		warn("[Killer] В риге нет Humanoid.")
	end

	model.PrimaryPart = root

	local oldMotor = root:FindFirstChild("RootJoint"); if oldMotor then oldMotor:Destroy() end
	local motor = Instance.new("Motor6D")
	motor.Name = "RootJoint"; motor.Part0 = root; motor.Part1 = bodyMesh
	motor.C0 = root.CFrame:ToObjectSpace(bodyMesh.CFrame)
	motor.Parent = root

	-- для авто-камеры под телосложение
	model:SetAttribute("ModelHeight", modelHeight)

	print(string.format("[Killer] Риг собран (%s, mode=%s). Тело='%s', высота=%.1f.",
		K.CollisionMode, K.Mode, bodyMesh.Name, modelHeight))
	return model
end

-- собираем шаблоны заранее
local TEMPLATES = {}
for slot = 1, MAX_KILLER_SLOTS do
	local K = KILLERS[slot]
	if K then
		local t = buildCharacterModel(K)
		if t then
			t.Name = "CustomCharacterRig" .. slot
			local old = ServerStorage:FindFirstChild(t.Name); if old then old:Destroy() end
			t.Parent = ServerStorage
			TEMPLATES[slot] = t
		else
			warn("[Killer] Шаблон киллера " .. slot .. " НЕ собран. Проверь SourceName/BodyPartName.")
		end
	end
end

------------------------------------------------------------------------
-- ДЫМ / ВИДИМОСТЬ (используется только СЛОТОМ 1)
------------------------------------------------------------------------
local function partHostsFX(p)
	return p:FindFirstChildWhichIsA("ParticleEmitter")
		or p:FindFirstChildWhichIsA("Smoke")
		or p:FindFirstChildWhichIsA("Fire")
		or p:FindFirstChildWhichIsA("Beam")
end

local function setRigHidden(rig, hidden)
	for _, d in ipairs(rig:GetDescendants()) do
		if d:IsA("BasePart") and d.Name ~= "HumanoidRootPart" and not partHostsFX(d) then
			if hidden then
				if d:GetAttribute("OrigTransparency") == nil then
					d:SetAttribute("OrigTransparency", d.Transparency)
				end
				d.Transparency = 1
			else
				local o = d:GetAttribute("OrigTransparency")
				d.Transparency = (o ~= nil) and o or 0
			end
		elseif d:IsA("Decal") or d:IsA("Texture") then
			if hidden then
				if d:GetAttribute("OrigTransparency") == nil then
					d:SetAttribute("OrigTransparency", d.Transparency)
				end
				d.Transparency = 1
			else
				local o = d:GetAttribute("OrigTransparency")
				d.Transparency = (o ~= nil) and o or 0
			end
		end
	end
end

local function setRigSmoke(rig, on)
	for _, d in ipairs(rig:GetDescendants()) do
		if d:IsA("ParticleEmitter") or d:IsA("Smoke") or d:IsA("Fire") then
			d.Enabled = on
		end
	end
end

-- ============================================================ --
-- ПАРТИКЛЫ ПОЛЁТА (киллер 2): в кастомной модели есть два Attachment на
-- костях (Bone) Main1 и Main2, в каждом — по одному ParticleEmitter.
-- Правило: при СПАВНЕ они всегда ВЫКЛЮЧЕНЫ (см. dressKiller); ВКЛЮЧАЮТСЯ
-- на взлёте и в полёте (клиент шлёт "FlyFX" по flyRemote) и ВЫКЛЮЧАЮТСЯ
-- при приземлении/падении/ходьбе по земле. Переключает именно СЕРВЕР,
-- потому что смена Enabled из LocalScript НЕ реплицируется — а эффект
-- полёта должны видеть ВСЕ игроки.
-- Ищем эмиттеры по предку с именем Main1/Main2 (Bone или Attachment) —
-- так не задеваем ДРУГИЕ партиклы модели (дым появления и т.п.).
-- ============================================================ --
local FLY_FX_HOSTS = { Main1 = true, Main2 = true }
local function setFlyParticles(rig, on)
	if not rig then return end
	on = on and true or false
	for _, d in ipairs(rig:GetDescendants()) do
		if d:IsA("ParticleEmitter") then
			local anc = d.Parent
			while anc and anc ~= rig do
				if FLY_FX_HOSTS[anc.Name] then
					d.Enabled = on
					break
				end
				anc = anc.Parent
			end
		end
	end
end

-- ============================================================ --
-- НОВОЕ: КОНФИГ ЭФФЕКТОВ НИЗКОГО ЗДОРОВЬЯ ВТОРОГО КИЛЛЕРА (HP <= 30%)
-- И ОСТАТОЧНОГО ОГНЯ ПОСЛЕ ВЗРЫВА ШАРА (E).
-- Эти значения — ДЕФОЛТЫ. Обе фичи ВКЛЮЧАЮТСЯ ПО КОНФИГУ: эффект работает у
-- того слота, в KILLERS которого задан соответствующий блок:
--     LowHealth   = { Threshold = 0.30, SpeedMultiplier = 0.8,
--                     DropPartName = "Shoulder_Speaker_R_30", DropLifetime = 20,
--                     ParticleAttachments = { Attachment42 = true, Attachment43 = true } }
--     ExplosionFire = { ModelName = "Fire45", RefBallSize = 22,
--                       MinScale = 0.5, MaxScale = 4, HoldTime = 2, FadeTime = 1.5 }
-- Любые пропущенные поля в этих блоках добираются из дефолтов ниже. Если блока
-- в слоте нет — фича у него НЕ активируется (напр., у слота 1 огня после взрыва нет).
-- ============================================================ --
local LOWHP = {
	Slot = 2,                                   -- слот второго киллера
	Threshold = 0.30,                           -- порог включения эффектов: 30% здоровья
	SpeedMultiplier = 0.8,                      -- замедление бега/ходьбы при низком HP
	DamageMultiplier = 0.7,                     -- <<< НОВОЕ: множитель ИСХОДЯЩЕГО урона киллера при HP <= 30% (0.7 = -30%)
	DropPartName = "Shoulder_Speaker_R_30",     -- деталь/кость, которая отваливается на пол
	DropLifetime = 20,                          -- сколько лежит на полу, сек
	DropTemplateName = "",                      -- Model/Part в ServerStorage, что РЕАЛЬНО падает (для кости скин-меша). Пусто = заглушка-куб
	DropSize = 3,                               -- размер заглушки-куба, если DropTemplateName пуст (студы)
	ParticleAttachments = { Attachment42 = true, Attachment43 = true }, -- где включать огонь (Fire/FireLight/Smoke)
}
local EXPLOSION_FIRE = {
	ModelName  = "Fire45",     -- ServerStorage.Fire45 (Model -> Part "Fire56" -> партиклы Fire566/FireLight546/Smoke546)
	RefBallSize = 6,           -- размер шара, дающий масштаб 1.0
	ScaleMul = 10,            -- <<< ПРЯМОЙ множитель размера огня (2 = вдвое больше). Главный "рычаг размера"
	MinScale = 0.5,            -- мин. масштаб пропорциональной части
	MaxScale = 10,            -- макс. масштаб пропорциональной части
	HoldTime = 5,            -- держим партиклы "пару секунд"
	FadeTime = 1.5,            -- плавное затухание после этого
}

local function keepSmokeAlive(rig, K, durationSec)
	if not (K.SpawnSmoke and K.SpawnSmoke.KeepEnabled) then return end
	task.spawn(function()
		local t0 = os.clock()
		while rig and rig.Parent do
			if rig:GetAttribute("SmokeFading") then break end
			setRigSmoke(rig, true)
			if durationSec and durationSec > 0 and (os.clock() - t0) >= durationSec then break end
			task.wait(0.4)
		end
	end)
end

local function fadeRigSmoke(rig, fadeTime)
	if not rig then return end
	if rig:GetAttribute("SmokeFading") then return end
	rig:SetAttribute("SmokeFading", true)
	fadeTime = (tonumber(fadeTime) and fadeTime > 0) and fadeTime or 2.0
	task.spawn(function()
		local items = {}
		for _, d in ipairs(rig:GetDescendants()) do
			if d:IsA("ParticleEmitter") then table.insert(items, { obj = d, kind = "particle", rate = d.Rate })
			elseif d:IsA("Smoke") then table.insert(items, { obj = d, kind = "smoke", opacity = d.Opacity })
			elseif d:IsA("Fire") then table.insert(items, { obj = d, kind = "fire", size = d.Size, heat = d.Heat })
			end
		end
		if #items == 0 then return end
		local steps = 30
		for i = 1, steps do
			local a = 1 - (i / steps)
			for _, it in ipairs(items) do
				local o = it.obj
				if o and o.Parent then
					if it.kind == "particle" then o.Rate = it.rate * a
					elseif it.kind == "smoke" then o.Opacity = it.opacity * a
					else o.Size = it.size * a; o.Heat = it.heat * a end
				end
			end
			task.wait(fadeTime / steps)
		end
		for _, it in ipairs(items) do
			local o = it.obj
			if o and o.Parent then o.Enabled = false; if it.kind == "particle" then o.Rate = 0 end end
		end
	end)
end

local function revealRig(rig)
	if rig and rig:GetAttribute("SpawnHidden") then
		setRigHidden(rig, false)
		rig:SetAttribute("SpawnHidden", false)
	end
end

local blackBlockSmokeGen = 0
local function setBlackBlockSmoke(K, on)
	local cfg = K.BlackBlockSmoke
	if not cfg or not cfg.PartName or cfg.PartName == "" then return end
	local part = Workspace:FindFirstChild(cfg.PartName)
	if not part then return end
	local smoke = part:FindFirstChildWhichIsA("Smoke", true)
	if not smoke then return end
	if smoke:GetAttribute("BaseOpacity") == nil then
		smoke:SetAttribute("BaseOpacity", smoke.Opacity)
	end
	local baseOpacity = smoke:GetAttribute("BaseOpacity")
	if on then
		smoke.Size = cfg.Size
		smoke.Opacity = baseOpacity
		smoke.Enabled = true
	elseif cfg.FadeOut then
		TweenService:Create(smoke, TweenInfo.new(cfg.FadeTime, Enum.EasingStyle.Quad), { Opacity = 0 }):Play()
		task.delay(cfg.FadeTime, function()
			smoke.Enabled = false
			smoke.Opacity = baseOpacity
		end)
	else
		smoke.Enabled = false
	end
end

------------------------------------------------------------------------
-- АУДИО ПЕРСОНАЖА: музыка + случайные голоса (оба слота)
------------------------------------------------------------------------
local function setupCharacterAudio(rig, K)
	if not rig then return end
	local S = K.Sounds
	local part = rig.PrimaryPart or rig:FindFirstChild("HumanoidRootPart") or rig:FindFirstChildWhichIsA("BasePart")
	if not part then return end

	local musicId = normalizeAssetId(S.Music)
	if musicId ~= "" then
		local existing = part:FindFirstChild("CharacterMusic"); if existing then existing:Destroy() end
		local m = Instance.new("Sound")
		m.Name = "CharacterMusic"; m.SoundId = musicId; m.Looped = true
		m.Volume = tonumber(S.MusicVolume) or 3
		m.RollOffMode = Enum.RollOffMode.InverseTapered
		pcall(function() m.RollOffMinDistance = S.MinDistance end)
		pcall(function() m.RollOffMaxDistance = S.MaxDistance end)
		m.Parent = part
		-- ============================================================ --
		-- НОВОЕ (музыка НЕ накладывается на музыку появления):
		-- у "чистого" киллера (Mode ~= "Spawning") с заданным ЗВУКОМ появления
		-- (Sounds.Spawn) CharacterMusic НЕ включается сразу. Клиент-владелец
		-- шлёт "SpawnAnimDone", когда звук появления ДОИГРАЛ, и только тогда
		-- сервер запускает музыку (см. диспетчер remote ниже).
		-- СТРАХОВОЧНЫЙ ТАЙМАУТ 90с: если сигнал не пришёл (лаг/краш клиента,
		-- игрок вышел) — музыка всё равно включится.
		-- Киллер 1 (Mode == "Spawning") работает как раньше — музыка сразу.
		-- ============================================================ --
		local spawnSndId = normalizeAssetId(S.Spawn)
		local deferMusic = (K.Mode ~= "Spawning") and (spawnSndId ~= "")
		if deferMusic then
			rig:SetAttribute("CharMusicStarted", false)
			task.spawn(function()
				local MUSIC_FALLBACK = 90
				local t0 = os.clock()
				while rig.Parent and m.Parent do
					if rig:GetAttribute("CharMusicStarted") then return end
					if (os.clock() - t0) > MUSIC_FALLBACK then break end
					task.wait(0.25)
				end
				-- страховка: сигнал не пришёл — включаем музыку сами
				if rig.Parent and m.Parent and not m.IsPlaying then
					rig:SetAttribute("CharMusicStarted", true)
					m:Play()
				end
			end)
		else
			rig:SetAttribute("CharMusicStarted", true)
			m:Play()
		end
	end

	-- ============================================================ --
	-- СМЕРТЬ КИЛЛЕРА: при гибели проигрываем АНИМАЦИЮ СМЕРТИ (на клиентах,
	-- через FireAllClients -> видно всем) и ЗАГЛУШАЕМ обычную музыку киллера,
	-- включая вместо неё МУЗЫКУ СМЕРТИ (DeathMusic), слышную всем рядом.
	-- ============================================================ --
	do
		local hum = rig:FindFirstChildOfClass("Humanoid")
		if hum then
			local died = false
			hum.Died:Connect(function()
				if died then return end
				died = true

				-- анимацию смерти проигрывают клиенты (грузят Animations.Death)
				local victimPlayer = Players:GetPlayerFromCharacter(rig)
				remote:FireAllClients("PlayDeath", victimPlayer)

				-- музыка смерти заглушает обычную музыку
				local p = rig.PrimaryPart or rig:FindFirstChild("HumanoidRootPart") or rig:FindFirstChildWhichIsA("BasePart")
				if p then
					local oldMusic = p:FindFirstChild("CharacterMusic")
					if oldMusic then oldMusic:Stop(); oldMusic:Destroy() end
					local deathId = normalizeAssetId(S.DeathMusic)
					if deathId ~= "" then
						local dm = Instance.new("Sound")
						dm.Name = "CharacterDeathMusic"; dm.SoundId = deathId; dm.Looped = false
						dm.Volume = tonumber(S.DeathMusicVolume) or 5
						dm.RollOffMode = Enum.RollOffMode.InverseTapered
						pcall(function() dm.RollOffMinDistance = S.MinDistance end)
						pcall(function() dm.RollOffMaxDistance = S.MaxDistance end)
						dm.Parent = p; dm:Play()
						Debris:AddItem(dm, 30)
					end
				end
			end)
		end
	end

	local voiceId = normalizeAssetId(S.Voice)
	if voiceId ~= "" then
		task.spawn(function()
			while rig and rig.Parent do
				local lo = tonumber(S.VoiceMinDelay) or 8
				local hi = tonumber(S.VoiceMaxDelay) or 22
				if hi < lo then hi = lo end
				task.wait(lo + math.random() * (hi - lo))
				if not (rig and rig.Parent) then break end
				-- ============================================================ --
				-- ИСПРАВЛЕНО (БАГ): раньше цикл реплик проверял только rig.Parent,
				-- поэтому МЁРТВЫЙ киллер продолжал "подавать голос". Теперь при
				-- смерти цикл останавливается — заодно это гарантирует, что
				-- анимация головы (VoiceAnim, играет клиент на время реплики)
				-- не дёрнет голову у трупа.
				-- ============================================================ --
				do
					local hum = rig:FindFirstChildOfClass("Humanoid")
					if hum and hum.Health <= 0 then break end
				end
				local p = rig.PrimaryPart or rig:FindFirstChild("HumanoidRootPart") or part
				if p and p.Parent then
					local v = Instance.new("Sound")
					v.Name = "CharacterVoice"; v.SoundId = voiceId
					v.Volume = tonumber(S.VoiceVolume) or 6
					v.RollOffMode = Enum.RollOffMode.InverseTapered
					pcall(function() v.RollOffMinDistance = S.MinDistance end)
					pcall(function() v.RollOffMaxDistance = S.MaxDistance end)
					v.Parent = p; v:Play()
					Debris:AddItem(v, 12)
				end
			end
		end)
	end
end

------------------------------------------------------------------------
-- НАДЁЖНЫЙ ТОЛЧОК (KNOCKBACK) ЦЕЛИ
------------------------------------------------------------------------
-- ПОЧЕМУ ОТДЕЛЬНАЯ ФУНКЦИЯ: одиночная запись AssemblyLinearVelocity не
-- толкает крупные/тяжёлые риги с активным наземным контроллером Humanoid —
-- скорость гасится в тот же кадр. Здесь толчок держится НЕСКОЛЬКО кадров
-- мувером LinearVelocity, а наземный контроллер цели на это время
-- отключается (PlatformStand), чтобы не мешать. По окончании всё
-- возвращается в норму. Если у цели уже идёт толчок — обновляем его.
--   targetModel  — Model цели (для Humanoid / атрибутов).
--   targetRoot   — HumanoidRootPart цели.
--   velocity     — вектор скорости толчка (направление * сила).
--   duration     — сколько секунд держать толчок.
------------------------------------------------------------------------
-- ============================================================ --
-- ИСПРАВЛЕНО (БАГ: киллер 2 при волне Q улетал за карту):
--   1) Раньше MaxForce = math.huge + PlatformStand: пока шёл толчок,
--      бесконечная сила разгоняла цель БЕЗ трения. Расширяющаяся волна
--      каждые 0.04с по 1.5с продлевала KnockbackUntil (повторными
--      срабатываниями по соседним частям) -> цель бесконечно ускорялась.
--   2) При снятии мувера остаточная AssemblyLinearVelocity (~сила толчка)
--      сохранялась, и тело по инерции улетало далеко за карту.
-- ТЕПЕРЬ толчок — короткий ОДНОРАЗОВЫЙ импульс с ЗАТУХАНИЕМ:
--   • НЕ продлеваем уже идущий толчок (повторные вызовы игнорируются);
--   • держим РОВНО duration, скорость линейно гаснет к нулю;
--   • при завершении ОБНУЛЯЕМ остаточную скорость (нет полёта по инерции);
--   • MaxForce конечный (не math.huge) — нет физических выбросов;
--   • жёсткий лимит модуля скорости толчка (нельзя улететь на пол-карты).
-- ============================================================ --
local KNOCKBACK_MAX_SPEED = 120   -- <<< потолок скорости толчка (студ/с), защита от улёта (поднят, чтобы сила не резалась)
-- ============================================================ --
-- ИСПРАВЛЕНО (БАГ: волна Q второго киллера НЕ толкала первого киллера —
-- он стоял на месте):
--   MaxForce — это СИЛА (ньютоны), а не скорость. Раньше тут стояло
--   конечное значение 60000. Лёгкие цели оно разгоняло, но РИГ ПЕРВОГО
--   КИЛЛЕРА — крупная тяжёлая модель (большой меш, плотные части), и силы
--   60000 НЕ ХВАТАЛО, чтобы преодолеть его массу + наземный контроллер
--   Humanoid -> заданная скорость толчка не достигалась, киллер не отлетал.
--   Теперь MaxForce = math.huge: LinearVelocity мгновенно выдаёт нужную
--   СКОРОСТЬ независимо от массы цели (хоть лёгкой, хоть огромной).
--   Старый улёт за карту давал НЕ huge сам по себе, а БЕСКОНЕЧНОЕ ПРОДЛЕНИЕ
--   толчка (повторными срабатываниями волны). Продление уже убрано
--   (KnockbackActive + затухание + обнуление остаточной скорости ниже),
--   поэтому huge теперь безопасен и работает по целям любого размера.
-- ============================================================ --
local KNOCKBACK_MAX_FORCE = 200000 -- большая, но КОНЕЧНАЯ сила: толкает тяжёлый риг, но без выбросов/вылетов

local function applyKnockback(targetModel, targetRoot, velocity, duration)
	if not targetRoot then return end
	-- ДЕРЖИМ ТОЛЧОК ДОЛЬШЕ: минимум 0.25с, максимум 0.6с — чтобы тяжёлое
	-- тело успело реально сместиться, а не дёрнуться на месте и встать.
	duration = math.clamp(tonumber(duration) or 0.35, 0.25, 0.6)

	-- ОДИН толчок на цель за раз: если уже несёт — НЕ запускаем второй.
	if targetRoot:GetAttribute("KnockbackActive") then return end

	-- ============================================================ --
	-- НОВАЯ РЕАЛИЗАЦИЯ (по ТЗ): попавшего под радиус волны НЕ толкаем
	-- физическим мувером (с тяжёлым ригом + PlatformStand тело просто падало
	-- вниз и не двигалось). Вместо этого:
	--   1) БЛОКИРУЕМ его передвижение (WalkSpeed=0, ставим атрибут
	--      KnockbackActive — клиент по нему отключает свой ввод/ограничитель);
	--   2) ПЛАВНО ПЕРЕНОСИМ модель CFrame'ом строго ГОРИЗОНТАЛЬНО от центра
	--      волны (по направлению velocity) на дистанцию = |velocity| студов,
	--      удерживая высоту над землёй (тело не падает);
	--   3) по окончании РАЗБЛОКИРУЕМ передвижение и возвращаем управление.
	-- velocity здесь задаёт НАПРАВЛЕНИЕ и ДИСТАНЦИЮ отлёта (горизонталь).
	-- ============================================================ --
	velocity = Vector3.new(velocity.X, 0, velocity.Z)   -- только горизонталь
	if velocity.Magnitude < 1e-3 then return end
	if velocity.Magnitude > KNOCKBACK_MAX_SPEED then
		velocity = velocity.Unit * KNOCKBACK_MAX_SPEED
	end
	local dir = velocity.Unit
	-- общая дистанция переноса: сила трактуется как студы-в-секунду * время
	local distance = velocity.Magnitude * duration

	local hum = targetModel and targetModel:FindFirstChildOfClass("Humanoid")
	local savedWalk, savedAuto
	if hum then
		savedWalk = hum.WalkSpeed
		savedAuto = hum.AutoRotate
		pcall(function() hum.WalkSpeed = 0 end)          -- блокируем ходьбу
		pcall(function() hum.AutoRotate = false end)
		pcall(function() hum:Move(Vector3.zero, false) end)
	end

	-- атрибут читает клиент жертвы: пока он стоит — игнорирует свой ввод и
	-- наземный ограничитель скорости.
	targetModel:SetAttribute("KnockbackActive", true)
	targetRoot:SetAttribute("KnockbackActive", true)

	-- гасим любую остаточную скорость, чтобы перенос был чистым
	pcall(function()
		targetRoot.AssemblyLinearVelocity = Vector3.zero
		targetRoot.AssemblyAngularVelocity = Vector3.zero
	end)

	task.spawn(function()
		local startPos = targetRoot.Position
		local rot = targetRoot.CFrame - targetRoot.CFrame.Position  -- сохраняем ориентацию
		local t0 = os.clock()
		local rpDown = RaycastParams.new()
		rpDown.FilterType = Enum.RaycastFilterType.Exclude
		rpDown.FilterDescendantsInstances = { targetModel }

		while targetRoot.Parent do
			local p = (os.clock() - t0) / duration
			if p >= 1 then break end
			-- ease-out: быстро в начале, мягко в конце (как настоящий отлёт)
			local eased = 1 - (1 - p) * (1 - p)
			local targetXZ = startPos + dir * (distance * eased)

			-- УДЕРЖИВАЕМ ВЫСОТУ: луч вниз ищет пол под новой точкой, тело не
			-- падает и не проваливается. Если пола нет — держим исходный Y.
			local keepY = startPos.Y
			local hit = Workspace:Raycast(Vector3.new(targetXZ.X, startPos.Y + 6, targetXZ.Z), Vector3.new(0, -200, 0), rpDown)
			if hit then
				local hipH = (hum and hum.HipHeight) or 0
				keepY = hit.Position.Y + (targetRoot.Size.Y * 0.5) + hipH
			end
			local newPos = Vector3.new(targetXZ.X, keepY, targetXZ.Z)
			pcall(function()
				targetRoot.CFrame = CFrame.new(newPos) * rot
				targetRoot.AssemblyLinearVelocity = Vector3.zero
				targetRoot.AssemblyAngularVelocity = Vector3.zero
			end)
			RunService.Heartbeat:Wait()
		end

		-- РАЗБЛОКИРУЕМ передвижение и возвращаем управление
		pcall(function() targetRoot.AssemblyLinearVelocity = Vector3.zero end)
		if hum and hum.Parent then
			if savedWalk ~= nil then pcall(function() hum.WalkSpeed = savedWalk end) end
			if savedAuto ~= nil then pcall(function() hum.AutoRotate = savedAuto end) end
		end
		if targetModel then
			pcall(function() targetModel:SetAttribute("KnockbackActive", nil) end)
		end
		if targetRoot.Parent then
			targetRoot:SetAttribute("KnockbackActive", nil)
		end
	end)
end

------------------------------------------------------------------------
-- СНАРЯД-ШАР -> ВЗРЫВ -> ТРЯСКА (только СЛОТ 1)
------------------------------------------------------------------------
local fxFolder = Workspace:FindFirstChild("AbilityFX")
if not fxFolder then fxFolder = Instance.new("Folder"); fxFolder.Name = "AbilityFX"; fxFolder.Parent = Workspace end
-- forward-declare: озвучка получения урона (определяется ниже)
local playDamageSound
-- ИСПРАВЛЕНО (краш SecondKillerBuilder:1347 "attempt to call a nil value"):
-- applyKillerDamage вызывается ВНУТРИ fireProjectile (взрыв шара E, ~стр.1347),
-- но сама функция объявлялась `local function` НИЖЕ по файлу. В Luau локальная
-- функция, объявленная позже, НЕ видна замыканию, созданному раньше -> на момент
-- взрыва переменная была nil и игра падала. Делаем forward-declaration здесь
-- (как уже сделано для playDamageSound), а ниже превращаем определение в
-- присваивание `function applyKillerDamage(...)` вместо `local function`.
local applyKillerDamage

------------------------------------------------------------------------
-- ЗВУК ПОЛУЧЕНИЯ УРОНА (3D, у КАЖДОГО киллера свой ID -- берём из его слота).
-- Вызывается ПОСЛЕ нанесения урона цели. Цель сама "озвучивает" своё ранение,
-- поэтому звук берётся из конфига СЛОТА ЦЕЛИ (а не атакующего).
-- victimHum/victimModel -- гуманоид и модель того, кого ударили.
------------------------------------------------------------------------
function playDamageSound(victimHum, victimModel)
	local model = victimModel or (victimHum and victimHum.Parent)
	if not model then return end
	local slot = model:GetAttribute("KillerSlot")   -- звук только у киллеров (у обычных нет слота)
	local K = slot and KILLERS[slot] or nil
	if not K or not K.Sounds then return end

	-- АНИМАЦИЯ ПОЛУЧЕНИЯ УРОНА: говорим клиенту жертвы (и всем остальным —
	-- через FireAllClients) проиграть анимацию "Hurt" на этой модели. Сама
	-- анимация грузится/играется на клиенте (см. CustomCharacterClient).
	-- Не шлём, если у киллера ещё есть здоровье == 0 (он уже умер): тогда
	-- играет анимация смерти, а не получения урона.
	if victimHum and victimHum.Health > 0 then
		local victimPlayer = Players:GetPlayerFromCharacter(model)
		remote:FireAllClients("PlayHurt", victimPlayer)
	end

	local id = normalizeAssetId(K.Sounds.Damage)
	if id == "" then return end                     -- 0 / пусто = без звука
	local part = model.PrimaryPart
		or model:FindFirstChild("HumanoidRootPart")
		or model:FindFirstChildWhichIsA("BasePart")
	if not part then return end

	local s = Instance.new("Sound")
	s.SoundId = id
	s.Volume = K.Sounds.Volume or 5
	s.RollOffMode = Enum.RollOffMode.InverseTapered
	pcall(function() s.RollOffMinDistance = K.Sounds.MinDistance or 280 end)
	pcall(function() s.RollOffMaxDistance = K.Sounds.MaxDistance or 360 end)
	s.Parent = part
	s:Play()
	Debris:AddItem(s, 5)
end

------------------------------------------------------------------------
-- РАЗРУШЕНИЕ КУСКОВ КАРТЫ ПРИ ВЗРЫВЕ + АВТО-ВОССТАНОВЛЕНИЕ ЧЕРЕЗ 10 СЕК
------------------------------------------------------------------------
-- При взрыве реально "выбиваем" части карты в радиусе взрыва (любой формы:
-- работает по любым BasePart мира — пол, стены, объекты). Каждую задетую
-- часть прячем (делаем невидимой, без коллизий) И запоминаем её исходное
-- состояние. Ровно через RESTORE_TIME секунд ВСЁ восстанавливается обратно
-- в точности как было. Решение безопасно:
--   • НЕ трогаем риги киллеров/игроков (есть Humanoid в предках) и FX.
--   • НЕ трогаем заякоренные служебные части эффектов (они в fxFolder).
--   • НЕ дублируем разрушение одной части несколькими взрывами (атрибут-маркер).
--   • Чанки складываем в отдельную папку, чтобы не мешать остальному миру.
------------------------------------------------------------------------
local RESTORE_TIME = 10   -- <<< через сколько секунд карта восстанавливается

local rubbleFolder = Workspace:FindFirstChild("MapRubble")
if not rubbleFolder then
	rubbleFolder = Instance.new("Folder"); rubbleFolder.Name = "MapRubble"; rubbleFolder.Parent = Workspace
end

-- Можно ли разрушать эту часть карты?
local function isDestructiblePart(part)
	if not part:IsA("BasePart") then return false end
	if part.Name == "HumanoidRootPart" then return false end
	-- уже выбита другим взрывом — не трогаем повторно
	if part:GetAttribute("MapChunkBroken") then return false end
	-- не трогаем эффекты/служебные части
	if part:IsDescendantOf(fxFolder) then return false end
	if part:IsDescendantOf(rubbleFolder) then return false end
	-- не трогаем персонажей (киллеры/игроки): у них в предках есть Humanoid
	local model = part:FindFirstAncestorWhichIsA("Model")
	while model do
		if model:FindFirstChildOfClass("Humanoid") then return false end
		model = model.Parent and model.Parent:FindFirstAncestorWhichIsA("Model")
	end
	-- не трогаем террейн-водоросли и т.п. без размера
	return true
end

-- ============================================================ --
-- ДЕФОРМАЦИЯ ПОВЕРХНОСТИ ПРИ ВЗРЫВЕ (вместо полного сноса).
-- ------------------------------------------------------------ --
-- ИЗМЕНЕНО ПО ТЗ: раньше задетые части ПРЯТАЛИСЬ (Transparency = 1,
-- CanCollide = false) — карта реально пропадала. Теперь взрыв ДЕФОРМИРУЕТ
-- поверхность: каждую задетую часть ВДАВЛИВАЕМ от центра взрыва (смещаем
-- внутрь/вниз) и слегка УМЕНЬШАЕМ, образуя "вмятину/кратер". Часть остаётся
-- видимой и проходимой (коллизия сохраняется на новом, вдавленном месте).
-- Чем ближе часть к эпицентру — тем сильнее вмятина. Через RESTORE_TIME
-- секунд исходные размер/позиция плавно возвращаются.
--   • НЕ трогаем риги/FX (см. isDestructiblePart).
--   • Заякоренные части временно держим заякоренными в новой позе, чтобы
--     вмятина не "уехала" под физикой; восстанавливаем исходный Anchored.
-- ============================================================ --
local DENT_MAX_DEPTH = 6      -- <<< макс. глубина вмятины (студы) в эпицентре
local DENT_MIN_SCALE = 0.45   -- <<< насколько максимум сжимается часть (0.45 = до 45% размера)
local BIG_PART_VOLUME = 4000  -- части крупнее этого объёма НЕ двигаем/не сжимаем
-- (это полы/стены целиком) — для них рисуем кратер.

-- ============================================================ --
-- ВИДИМЫЙ КРАТЕР ПРИ ВЗРЫВЕ.
-- Для БОЛЬШИХ заякоренных частей (полы/стены) двигать/сжимать всю деталь
-- бессмысленно — это и был баг \"взрыв не деформирует карту\": центр такой
-- детали далеко от взрыва (t≈0), и она пропускалась, а MeshPart/Union вообще
-- нельзя пере-Size'ить. Поэтому в точке попадания РИСУЕМ воронку: тёмная
-- вдавленная чаша (несколько вложенных дисков), цвет берём от поверхности,
-- чтобы кратер выглядел \"продавленным\" в самой карте. Через RESTORE_TIME
-- кратер плавно исчезает.
-- ============================================================ --
local function spawnCrater(position, radius, surfaceColor, surfaceMaterial)
	local craterRadius = math.clamp(radius * 0.6, 4, 40)
	local holder = Instance.new("Model")
	holder.Name = "BlastCrater"; holder.Parent = rubbleFolder

	-- несколько вложенных дисков (цилиндров), идущих вниз — \"чаша\"
	local rings = 4
	for i = 1, rings do
		local f = (i - 1) / rings           -- 0..~0.75
		local r = craterRadius * (1 - f * 0.7)
		local disk = Instance.new("Part")
		disk.Shape = Enum.PartType.Cylinder
		disk.Anchored = true; disk.CanCollide = false; disk.CanQuery = false; disk.CanTouch = false
		disk.CastShadow = false
		disk.Material = surfaceMaterial or Enum.Material.Slate
		-- к низу темнее — эффект тени в яме
		local shade = 1 - f * 0.55
		local base = surfaceColor or Color3.fromRGB(70, 65, 60)
		disk.Color = Color3.new(base.R * shade, base.G * shade, base.B * shade)
		disk.Size = Vector3.new(0.6, r * 2, r * 2)   -- толщина по оси X (цилиндр лежит)
		-- кладём горизонтально, опускаем глубже с каждым кольцом
		disk.CFrame = CFrame.new(position - Vector3.new(0, 0.2 + f * (DENT_MAX_DEPTH * 0.9), 0))
			* CFrame.Angles(0, 0, math.rad(90))
		disk.Transparency = 0.05 + f * 0.1
		disk.Parent = holder
	end

	-- авто-исчезновение кратера
	task.delay(RESTORE_TIME, function()
		if holder and holder.Parent then
			for _, d in ipairs(holder:GetDescendants()) do
				if d:IsA("BasePart") then
					pcall(function()
						TweenService:Create(d, TweenInfo.new(0.6, Enum.EasingStyle.Quad),
							{ Transparency = 1 }):Play()
					end)
				end
			end
			Debris:AddItem(holder, 0.8)
		end
	end)
end

local function deformMapChunks(position, radius)
	radius = radius or 50
	if radius <= 0 then return end
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { fxFolder, rubbleFolder }
	local hitParts = Workspace:GetPartBoundsInRadius(position, radius, params)

	-- цвет/материал поверхности под взрывом — для кратера. Луч вниз из точки.
	local craterColor, craterMat = Color3.fromRGB(70, 65, 60), Enum.Material.Slate
	do
		local rp = RaycastParams.new()
		rp.FilterType = Enum.RaycastFilterType.Exclude
		rp.FilterDescendantsInstances = { fxFolder, rubbleFolder }
		local downHit = Workspace:Raycast(position + Vector3.new(0, 3, 0), Vector3.new(0, -radius - 10, 0), rp)
		if downHit and downHit.Instance then
			craterColor = downHit.Instance.Color
			craterMat   = downHit.Instance.Material
		end
	end

	for _, part in ipairs(hitParts) do
		if isDestructiblePart(part) then
			local vol = part.Size.X * part.Size.Y * part.Size.Z
			-- РАССТОЯНИЕ ДО БЛИЖАЙШЕЙ ТОЧКИ детали (а не до центра!) — это и
			-- чинило баг: у больших полов центр далеко, но поверхность близко.
			local toLocal = part.CFrame:PointToObjectSpace(position)
			local half = part.Size * 0.5
			local clamped = Vector3.new(
				math.clamp(toLocal.X, -half.X, half.X),
				math.clamp(toLocal.Y, -half.Y, half.Y),
				math.clamp(toLocal.Z, -half.Z, half.Z))
			local closest = part.CFrame:PointToWorldSpace(clamped)
			local dist = (closest - position).Magnitude

			if dist <= radius then
				local t = 1 - math.clamp(dist / radius, 0, 1)
				if t > 0.02 then
					if vol > BIG_PART_VOLUME then
						-- БОЛЬШАЯ ДЕТАЛЬ (пол/стена): не двигаем и не сжимаем целиком.
						-- Видимый кратер в точке взрыва рисует spawnCrater ниже (всегда).
					else
						-- небольшая деталь — реально вдавливаем и сжимаем
						part:SetAttribute("MapChunkBroken", true)
						part:SetAttribute("OrigSizeChunk", part.Size)
						part:SetAttribute("OrigCFrameChunk", part.CFrame)
						part:SetAttribute("OrigAnchoredChunk", part.Anchored)

						local away = part.Position - position
						if away.Magnitude < 1e-3 then away = Vector3.new(0, -1, 0) end
						local dentDir = (away.Unit + Vector3.new(0, -1.2, 0)).Unit
						local depth = DENT_MAX_DEPTH * t
						local scale = 1 - (1 - DENT_MIN_SCALE) * t
						local newSize = part.Size * scale
						local newCFrame = part.CFrame + dentDir * depth

						part.Anchored = true
						pcall(function()
							local info = TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
							TweenService:Create(part, info, { Size = newSize, CFrame = newCFrame }):Play()
						end)

						task.delay(RESTORE_TIME, function()
							if part and part.Parent then
								local os_ = part:GetAttribute("OrigSizeChunk")
								local oc_ = part:GetAttribute("OrigCFrameChunk")
								local oa_ = part:GetAttribute("OrigAnchoredChunk")
								pcall(function()
									local info = TweenInfo.new(0.4, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
									local goal = {}
									if os_ ~= nil then goal.Size = os_ end
									if oc_ ~= nil then goal.CFrame = oc_ end
									local tw = TweenService:Create(part, info, goal)
									tw:Play()
									tw.Completed:Connect(function()
										if oa_ ~= nil and part.Parent then part.Anchored = oa_ end
									end)
								end)
								part:SetAttribute("MapChunkBroken", nil)
								part:SetAttribute("OrigSizeChunk", nil)
								part:SetAttribute("OrigCFrameChunk", nil)
								part:SetAttribute("OrigAnchoredChunk", nil)
							end
						end)
					end
				end
			end
		end
	end

	-- ВСЕГДА рисуем видимый кратер в точке взрыва (даже если рядом только
	-- большой пол) — теперь деформация карты видна гарантированно.
	spawnCrater(position, radius, craterColor, craterMat)
end
-- Совместимость: старое имя destroyMapChunks теперь ДЕФОРМИРУЕТ поверхность.
local destroyMapChunks = deformMapChunks

local function spawnBlastFlash(position, radius, color)
	color = color or Color3.fromRGB(255, 150, 40)
	local flash = Instance.new("Part")
	flash.Name = "BlastFlash"; flash.Shape = Enum.PartType.Ball
	flash.Material = Enum.Material.Neon; flash.Color = color
	flash.Anchored = true; flash.CanCollide = false; flash.CanQuery = false; flash.CastShadow = false
	flash.Size = Vector3.new(1, 1, 1); flash.CFrame = CFrame.new(position)
	flash.Parent = fxFolder
	local light = Instance.new("PointLight")
	light.Color = color; light.Range = math.min(radius * 2, 60); light.Brightness = 8
	light.Parent = flash
	local big = (radius or 50) * 2.2
	TweenService:Create(flash, TweenInfo.new(0.35, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
		{ Size = Vector3.new(big, big, big), Transparency = 1 }):Play()
	TweenService:Create(light, TweenInfo.new(0.35), { Brightness = 0 }):Play()
	Debris:AddItem(flash, 0.6)
end

local function spawnDebris(position, K)
	local A = K.Ability
	local count = A.DebrisCount or 0
	if count <= 0 then return end
	local radius = A.BlastRadius or 50
	local minS = (A.DebrisMinSize and A.DebrisMinSize > 0) and A.DebrisMinSize or radius * 0.05
	local maxS = (A.DebrisMaxSize and A.DebrisMaxSize > 0) and A.DebrisMaxSize or radius * 0.12
	local speed = (A.DebrisSpeed and A.DebrisSpeed > 0) and A.DebrisSpeed or radius * 3
	-- ============================================================ --
	-- ИСПРАВЛЕНО (обломки проваливались под землю): раньше Part создавался
	-- с CanCollide = false, поэтому физика не давала ему опору и он улетал
	-- сквозь пол, а через DebrisLife (2.6с) мгновенно исчезал. Теперь обломки
	-- ФИЗИЧНЫ: сталкиваются с миром (CanCollide = true), падают, отскакивают
	-- и ЛОЖАТСЯ на землю. Живут DebrisSettleLife секунд, потом плавно тают.
	-- ============================================================ --
	local collide = (A.DebrisCollide ~= false)            -- по умолчанию физичны
	local settleLife = A.DebrisSettleLife or (A.DebrisLife or 2.6)
	local fadeTime = math.min(1.2, settleLife * 0.4)      -- хвост на затухание
	for _ = 1, count do
		local p = Instance.new("Part")
		local s = minS + math.random() * (maxS - minS)
		p.Size = Vector3.new(s, s, s)
		-- слегка приподнимаем точку старта, чтобы обломок не родился внутри пола
		p.CFrame = CFrame.new(position + Vector3.new(0, s * 0.5, 0))
			* CFrame.Angles(math.random()*6.28, math.random()*6.28, math.random()*6.28)
		p.CanCollide = collide
		p.CanTouch = false
		p.CastShadow = false
		p.CustomPhysicalProperties = PhysicalProperties.new(A.DebrisDensity or 1.35, 0.3, 0.5)
		if math.random() < (A.DebrisEmberChance or 0.4) then
			p.Material = Enum.Material.Neon; p.Color = Color3.fromRGB(255, 130, 30)
		else
			p.Material = Enum.Material.Slate; p.Color = Color3.fromRGB(40, 35, 32)
		end
		p.Parent = fxFolder
		local dir = Vector3.new(math.random()-0.5, math.random()*0.8+0.2, math.random()-0.5).Unit
		p.AssemblyLinearVelocity = dir * speed
		-- Плавно гасим обломок к концу жизни (только хвостовой отрезок), чтобы он
		-- успел упасть и полежать видимым, а не растворялся ещё в полёте.
		task.delay(math.max(0, settleLife - fadeTime), function()
			if p.Parent then
				TweenService:Create(p, TweenInfo.new(fadeTime, Enum.EasingStyle.Linear),
					{ Transparency = 1 }):Play()
			end
		end)
		Debris:AddItem(p, settleLife)
	end
end

------------------------------------------------------------------------
-- ТРЯСКА ЭКРАНА ПО РАДИУСУ (вместо FireAllClients на всю карту).
-- Шлём "ScreenShake" ТОЛЬКО игрокам, чей персонаж находится в radius студов
-- от точки взрыва. Сила тряски затухает с расстоянием: в эпицентре — полная,
-- у края радиуса — ~35% от неё. Клиентский обработчик НЕ менялся — он
-- получает те же аргументы (pos, duration, magnitude), что и раньше.
------------------------------------------------------------------------
local function fireShakeInRadius(pos, duration, magnitude, radius)
	radius = tonumber(radius) or 150
	magnitude = tonumber(magnitude) or 0
	if radius <= 0 or magnitude <= 0 then return end
	for _, p in ipairs(Players:GetPlayers()) do
		local ch = p.Character
		local r = ch and (ch.PrimaryPart or ch:FindFirstChild("HumanoidRootPart"))
		if r then
			local dist = (r.Position - pos).Magnitude
			if dist <= radius then
				-- затухание: 1.0 в эпицентре -> 0.35 у края радиуса
				local k = 1 - math.clamp(dist / radius, 0, 1)
				local mag = magnitude * (0.35 + 0.65 * k)
				remote:FireClient(p, "ScreenShake", pos, duration, mag)
			end
		end
	end
end

-- ============================================================ --
-- ОСТАТОЧНЫЙ ОГОНЬ ПОСЛЕ ВЗРЫВА ШАРА (E).
-- Клонируем ServerStorage.Fire45 (Model: Part "Fire56" с партиклами
-- Fire566/FireLight546/Smoke546), ставим в точку взрыва НА ЗЕМЛЮ, масштабируем
-- ПРОПОРЦИОНАЛЬНО размеру шара, включаем партиклы, держим пару секунд и ПЛАВНО
-- гасим, затем удаляем. Части анкерим (огонь остаётся на месте взрыва) и не даём
-- им мешать физике/лучам. Всё на сервере -> эффект видят ВСЕ игроки.
-- ============================================================ --
local function spawnResidualFire(pos, ballSize, K)
	local o = (type(K) == "table" and K.ExplosionFire) or {}
	local modelName = o.ModelName or EXPLOSION_FIRE.ModelName
	local refSize   = tonumber(o.RefBallSize) or EXPLOSION_FIRE.RefBallSize
	local scaleMul  = tonumber(o.ScaleMul) or EXPLOSION_FIRE.ScaleMul or 1
	local minS      = tonumber(o.MinScale) or EXPLOSION_FIRE.MinScale
	local maxS      = tonumber(o.MaxScale) or EXPLOSION_FIRE.MaxScale
	local holdT     = tonumber(o.HoldTime) or EXPLOSION_FIRE.HoldTime
	local fadeT     = tonumber(o.FadeTime) or EXPLOSION_FIRE.FadeTime

	local src = ServerStorage:FindFirstChild(modelName)
	if not src then
		warn("[Killer] ServerStorage." .. tostring(modelName) .. " не найден — остаточный огонь пропущен.")
		return
	end
	local model = src:Clone()

	-- ставим НА ЗЕМЛЮ в точку взрыва
	pcall(function() model:PivotTo(CFrame.new(pos)) end)
	-- масштаб ПРОПОРЦИОНАЛЬНО размеру шара (диаметру снаряда) * прямой множитель ScaleMul
	local scale = math.clamp((tonumber(ballSize) or refSize) / math.max(refSize, 0.01), minS, maxS) * scaleMul
	pcall(function() model:ScaleTo(scale) end)

	-- части анкерим на месте взрыва, физике/лучам/урону не мешаем
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("BasePart") then
			d.Anchored = true; d.CanCollide = false
			d.CanQuery = false; d.CanTouch = false; d.CastShadow = false
		end
	end
	model.Parent = fxFolder

	-- включаем эмиттеры и запоминаем базовые значения для плавного затухания
	local items = {}
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("ParticleEmitter") then
			d.Enabled = true; table.insert(items, { obj = d, kind = "particle", rate = d.Rate })
		elseif d:IsA("Fire") then
			d.Enabled = true; table.insert(items, { obj = d, kind = "fire", size = d.Size, heat = d.Heat })
		elseif d:IsA("Smoke") then
			d.Enabled = true; table.insert(items, { obj = d, kind = "smoke", opacity = d.Opacity })
		elseif d:IsA("Light") then
			d.Enabled = true
		end
	end

	-- держим пару секунд, затем ПЛАВНО гасим и удаляем
	task.spawn(function()
		task.wait(holdT)
		if not model.Parent then return end
		local steps = 30
		for i = 1, steps do
			local a = 1 - (i / steps)
			for _, it in ipairs(items) do
				local o2 = it.obj
				if o2 and o2.Parent then
					if it.kind == "particle" then o2.Rate = it.rate * a
					elseif it.kind == "smoke" then o2.Opacity = it.opacity * a
					elseif it.kind == "fire" then o2.Size = it.size * a; o2.Heat = it.heat * a end
				end
			end
			task.wait(fadeT / steps)
		end
		for _, it in ipairs(items) do
			if it.obj and it.obj.Parent then it.obj.Enabled = false end
		end
		if model.Parent then model:Destroy() end
	end)
	-- страховочное удаление
	Debris:AddItem(model, holdT + fadeT + 2)
end

-- ============================================================ --
-- НОВОЕ: ДОП. ЭФФЕКТЫ ШАРА (E).
--  • КРАСНЫЙ ТРЕЙЛ у летящего шара, шириной с сам шар.
--  • Аттачмент ServerStorage.Hit333 кладётся ВНУТРЬ шара, его партиклы
--    масштабируются ПОД РАЗМЕР шара.
--  • После взрыва на ПОЛУ спавнится аттачмент ServerStorage.Attachment0000101
--    с УВЕЛИЧЕННЫМИ партиклами (живёт GroundLifetime секунд).
-- Всё делается на СЕРВЕРЕ -> эффекты видят ВСЕ игроки.
-- ============================================================ --
local BALL_FX = {
	TrailColor       = Color3.fromRGB(255, 0, 0),  -- <<< цвет трейла шара (красный)
	TrailLifetime    = 1.45,                       -- <<< сколько секунд тянется след за шаром
	HitAttachment    = "Hit333",                   -- <<< имя Attachment в ServerStorage (кладётся в шар)
	HitRefBallSize   = 10,                         -- <<< размер шара, при котором партиклы Hit333 играют 1:1 (больше шар -> крупнее партиклы)
	HitScale         = 4,                          -- <<< ПРЯМОЙ множитель размера всех 4 партиклов Hit333 ВНУТРИ шара (СВЕРХ пропорции по размеру шара). 1 = как в модели, 2 = вдвое, 4 = вчетверо и т.д. Увеличь, если партиклы слишком мелкие
	GroundAttachment = "Attachment0000101",        -- <<< имя Attachment в ServerStorage (эффект на полу после взрыва)
	GroundScale      = 10,                          -- <<< во сколько раз УВЕЛИЧИТЬ партиклы наземного эффекта (УВЕЛИЧЕНО: было 20)
	GroundLifetime   = 6,                          -- <<< сколько секунд наземный эффект живёт после взрыва
}

-- умножить размер (и скорость разлёта) всех ParticleEmitter внутри объекта
local function scaleEmitters(container, mul)
	if not container then return end
	mul = tonumber(mul) or 1
	if mul == 1 then return end
	for _, d in ipairs(container:GetDescendants()) do
		if d:IsA("ParticleEmitter") then
			pcall(function()
				local kps = {}
				for _, kp in ipairs(d.Size.Keypoints) do
					table.insert(kps, NumberSequenceKeypoint.new(kp.Time, kp.Value * mul, kp.Envelope * mul))
				end
				d.Size = NumberSequence.new(kps)
			end)
			pcall(function()
				d.Speed = NumberRange.new(d.Speed.Min * mul, d.Speed.Max * mul)
			end)
		end
	end
end

-- включить/выключить все эмиттеры (партиклы/огонь/дым/свет) внутри объекта
local function setEmittersEnabled(container, on)
	if not container then return end
	on = on and true or false
	for _, d in ipairs(container:GetDescendants()) do
		if d:IsA("ParticleEmitter") or d:IsA("Fire") or d:IsA("Smoke") or d:IsA("Light") then
			d.Enabled = on
		end
	end
end

-- клонировать Attachment из ServerStorage по имени. Если вместо аттачмента
-- лежит обёртка (Model/Part) — берём первый Attachment внутри неё.
local function cloneStorageAttachment(name)
	local src = ServerStorage:FindFirstChild(name)
	if not src then
		warn("[Killer] ServerStorage." .. tostring(name) .. " не найден — эффект пропущен.")
		return nil
	end
	if src:IsA("Attachment") then return src:Clone() end
	local att = src:FindFirstChildWhichIsA("Attachment", true)
	if att then return att:Clone() end
	warn("[Killer] Внутри ServerStorage." .. tostring(name) .. " нет Attachment — эффект пропущен.")
	return nil
end

local function fireProjectile(plr, rig, K, aimPoint)
	local A = K.Ability
	local root = rig:FindFirstChild("HumanoidRootPart")
	if not root then return end
	local origin = root.Position + Vector3.new(0, 2, 0)
	local dir = (aimPoint - origin)
	if dir.Magnitude < 1e-3 then dir = root.CFrame.LookVector end
	dir = dir.Unit

	local ball = Instance.new("Part")
	ball.Name = "AbilityБall"; ball.Shape = Enum.PartType.Ball
	ball.Material = Enum.Material.Neon; ball.Color = A.Color or Color3.fromRGB(255, 150, 40)
	ball.Size = Vector3.new(A.ProjectileSize, A.ProjectileSize, A.ProjectileSize)
	ball.CanCollide = false; ball.CanQuery = false; ball.CastShadow = false
	-- ИСПРАВЛЕНИЕ БАГА "шар дёргается вверх/вниз":
	-- раньше Part не был Anchored, поэтому физика тянула его вниз гравитацией,
	-- а скрипт каждый кадр выставлял CFrame -> они боролись и шар трясло.
	-- Теперь позицией шара полностью управляет скрипт.
	ball.Anchored = true
	ball.Massless = true
	ball.CFrame = CFrame.new(origin, origin + dir)  -- ориентируем по направлению полёта
	ball.Parent = fxFolder
	local pl = Instance.new("PointLight"); pl.Color = ball.Color; pl.Range = 30; pl.Brightness = 5; pl.Parent = ball

	-- ===== НОВОЕ: КРАСНЫЙ ТРЕЙЛ за шаром (ширина = размеру шара) =====
	do
		local half = (A.ProjectileSize or 6) * 0.5
		local a0 = Instance.new("Attachment"); a0.Name = "TrailTop";    a0.Position = Vector3.new(0,  half, 0); a0.Parent = ball
		local a1 = Instance.new("Attachment"); a1.Name = "TrailBottom"; a1.Position = Vector3.new(0, -half, 0); a1.Parent = ball
		local trail = Instance.new("Trail")
		trail.Name = "BallTrail"
		trail.Attachment0 = a0
		trail.Attachment1 = a1
		trail.Color = ColorSequence.new(BALL_FX.TrailColor)
		trail.Lifetime = BALL_FX.TrailLifetime
		trail.LightEmission = 1
		trail.FaceCamera = true
		trail.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.15),
			NumberSequenceKeypoint.new(1, 1),
		})
		trail.Parent = ball
	end

	-- ===== НОВОЕ: аттачмент Hit333 из ServerStorage ВНУТРИ шара =====
	-- Партиклы масштабируются под размер шара (ProjectileSize / HitRefBallSize).
	do
		local att = cloneStorageAttachment(BALL_FX.HitAttachment)
		if att then
			att.Position = Vector3.zero
			-- размер = (пропорция по размеру шара) * ПРЯМОЙ множитель HitScale.
			-- HitScale задан выше в BALL_FX — крути его, чтобы 4 партикла были заметнее.
			local mul = math.max((A.ProjectileSize or 6) / math.max(BALL_FX.HitRefBallSize, 0.01), 0.1)
			mul = mul * (BALL_FX.HitScale or 1)
			scaleEmitters(att, mul)
			att.Parent = ball
			setEmittersEnabled(att, true)
		end
	end

	local speed = A.ProjectileSpeed or 130
	local life = A.ProjectileLife or 10
	local rp = RaycastParams.new()
	rp.FilterType = Enum.RaycastFilterType.Exclude
	rp.FilterDescendantsInstances = { rig, fxFolder }

	task.spawn(function()
		local t0 = os.clock()
		local lastPos = origin
		while ball.Parent and (os.clock() - t0) < life do
			local dt = RunService.Heartbeat:Wait()
			local step = speed * dt
			local nextPos = lastPos + dir * step
			-- ЗОНА ПОРАЖЕНИЯ ШАРА: раньше полёт проверялся ТОНКИМ лучом по
			-- центру — гигантский шар "пролетал сквозь" киллеров. Теперь
			-- летит СФЕРА радиусом шара (Spherecast) + скелет-хитбокс на ригах.
			local castR = math.clamp((A.ProjectileSize or 6) * 0.35, 1, 10)
			local okCast, hit = pcall(function()
				return Workspace:Spherecast(lastPos, castR, dir * step, rp)
			end)
			if not okCast then hit = Workspace:Raycast(lastPos, dir * step, rp) end
			if hit then
				-- ВЗРЫВ
				local pos = hit.Position
				ball:Destroy()
				spawnBlastFlash(pos, A.BlastRadius, A.Color)
				spawnDebris(pos, K)
				-- НОВОЕ: остаточный огонь на месте взрыва (ServerStorage.Fire45),
				-- масштаб пропорционален размеру шара, живёт пару секунд и плавно гаснет.
				-- Только для слотов, где в конфиге задан блок ExplosionFire (сейчас — слот 2).
				if type(K) == "table" and K.ExplosionFire then
					spawnResidualFire(pos, A.ProjectileSize, K)
				end
				-- ===== НОВОЕ: доп. эффект на ПОЛУ после взрыва шара =====
				-- Клонируем ServerStorage.Attachment0000101, ставим на землю в
				-- точке взрыва, партиклы делаем БОЛЬШИМИ (GroundScale), живёт
				-- GroundLifetime секунд, затем удаляется.
				do
					local att = cloneStorageAttachment(BALL_FX.GroundAttachment)
					if att then
						local holder = Instance.new("Part")
						holder.Name = "BlastGroundFX"
						holder.Anchored = true; holder.CanCollide = false
						holder.CanQuery = false; holder.CanTouch = false; holder.CastShadow = false
						holder.Transparency = 1; holder.Size = Vector3.new(1, 1, 1)
						-- ищем пол лучом вниз из точки взрыва (если не нашли — сама точка)
						local gp = Workspace:Raycast(pos + Vector3.new(0, 4, 0), Vector3.new(0, -80, 0), rp)
						holder.CFrame = CFrame.new(gp and gp.Position or pos)
						holder.Parent = fxFolder
						att.Position = Vector3.zero
						scaleEmitters(att, BALL_FX.GroundScale)   -- <<< БОЛЬШИЕ партиклы
						att.Parent = holder
						setEmittersEnabled(att, true)
						Debris:AddItem(holder, BALL_FX.GroundLifetime)
					end
				end
				-- РЕАЛЬНОЕ РАЗРУШЕНИЕ КУСКОВ КАРТЫ в радиусе взрыва (восстановится через 10 сек)
				destroyMapChunks(pos, A.BlastRadius or 50)
				-- урон по площади
				local params = OverlapParams.new()
				params.FilterType = Enum.RaycastFilterType.Exclude
				params.FilterDescendantsInstances = { rig, fxFolder }
				local parts = Workspace:GetPartBoundsInRadius(pos, A.BlastRadius or 50, params)
				local done = {}
				for _, pp in ipairs(parts) do
					local m = pp:FindFirstAncestorOfClass("Model")
					if m and m ~= rig then
						local th = m:FindFirstChildOfClass("Humanoid")
						if th and th.Health > 0 and not done[th] then
							done[th] = true
							applyKillerDamage(rig, m, th, (A.Damage or 30))
							playDamageSound(th, m)
						end
					end
				end
				-- звук взрыва (3D, отдельный для КАЖДОГО киллера — берём из его слота)
				local exId = normalizeAssetId(K.Sounds.Explosion)
				if exId ~= "" then
					local marker = Instance.new("Part"); marker.Anchored = true; marker.CanCollide = false
					marker.CanQuery = false; marker.CanTouch = false
					marker.Transparency = 1; marker.Size = Vector3.new(1, 1, 1)
					marker.CFrame = CFrame.new(pos); marker.Parent = fxFolder

					local s = Instance.new("Sound")
					s.SoundId = exId
					s.Volume = K.Sounds.Volume or 6
					s.RollOffMode = Enum.RollOffMode.InverseTapered
					s.RollOffMinDistance = K.Sounds.MinDistance or 280
					s.RollOffMaxDistance = K.Sounds.MaxDistance or 360
					s.Parent = marker

					-- Гарантированное воспроизведение: если ассет ещё не подгружен,
					-- ждём Loaded, иначе :Play() может молча не сработать (это и был
					-- баг "у первого киллера звук пропал").
					local function playAndCleanup()
						s.TimePosition = 0
						s:Play()
						-- держим маркер пока звук не доиграет (с запасом), чтобы Debris
						-- не уничтожил его раньше времени
						local life = 5
						if s.IsLoaded and s.TimeLength and s.TimeLength > 0 then
							life = s.TimeLength + 1
						end
						Debris:AddItem(marker, life)
					end

					if s.IsLoaded then
						playAndCleanup()
					else
						local conn
						conn = s.Loaded:Connect(function()
							if conn then conn:Disconnect() end
							playAndCleanup()
						end)
						-- страховка: если Loaded так и не сработал — всё равно играем
						task.delay(0.5, function()
							if marker.Parent and s.TimePosition == 0 and not s.IsPlaying then
								if conn then conn:Disconnect() end
								playAndCleanup()
							end
						end)
					end
				end
				-- ============================================================ --
				-- ИЗМЕНЕНО ПО ТЗ: тряска экрана при взрыве шара БОЛЬШЕ НЕ на всю
				-- карту (FireAllClients), а ТОЛЬКО у тех, кто в радиусе
				-- Ability.ShakeRadius от эпицентра (с затуханием силы по
				-- расстоянию). Если ShakeRadius не задан в конфиге — берём
				-- BlastRadius * 2.5 как разумный дефолт.
				-- ============================================================ --
				fireShakeInRadius(pos, A.ShakeDuration, A.ShakeMagnitude,
					A.ShakeRadius or ((A.BlastRadius or 50) * 2.5))
				-- КИК FOV у самого стрелка в момент детонации шара E (по умолчанию 12).
				if plr then
					pcall(function() remote:FireClient(plr, "AbilityExplodeFOV") end)
				end
				return
			end
			ball.CFrame = CFrame.new(nextPos, nextPos + dir)
			lastPos = nextPos
		end
		if ball and ball.Parent then ball:Destroy() end
	end)
end

------------------------------------------------------------------------
-- РАСПРЕДЕЛЕНИЕ СЛОТОВ
------------------------------------------------------------------------
local slotOwner = {}
-- ИСПРАВЛЕНО (порядок объявления): hitDebounce объявлен ЗДЕСЬ, выше dressKiller,
-- иначе обработчик Died внутри dressKiller ссылался бы на ГЛОБАЛ (nil) и падал.
local hitDebounce = {}
for i = 1, MAX_KILLER_SLOTS do slotOwner[i] = nil end

local function assignSlot(player)
	for slot = 1, MAX_KILLER_SLOTS do
		-- Слот выдаём ТОЛЬКО если есть и конфиг, и СОБРАННЫЙ шаблон.
		-- Иначе игрок получил бы слот, но dressKiller не смог бы одеть рига
		-- (битое имя модели/тела) -> игрок завис бы без персонажа.
		if slotOwner[slot] == nil and KILLERS[slot] ~= nil and TEMPLATES[slot] ~= nil then
			slotOwner[slot] = player
			return slot
		end
	end
	return nil
end

local function freeSlot(player)
	for slot = 1, MAX_KILLER_SLOTS do
		if slotOwner[slot] == player then slotOwner[slot] = nil end
	end
end

-- ============================================================ --
-- НИЗКОЕ ЗДОРОВЬЕ (HP <= 30%): ХЕЛПЕРЫ.
-- ============================================================ --

-- Включить/выключить партиклы (Fire/FireLight/Smoke), лежащие ВНУТРИ
-- аттачментов с заданными именами (Attachment42/Attachment43). Enabled меняем
-- на СЕРВЕРЕ, чтобы огонь видели ВСЕ. Ищем по предку-аттачменту, поэтому НЕ
-- задеваем другие эффекты модели (дым, партиклы полёта Main1/Main2 и т.п.).
local function setEmittersUnderAttachments(rig, names, on)
	if not rig or not names then return end
	on = on and true or false
	for _, d in ipairs(rig:GetDescendants()) do
		if d:IsA("ParticleEmitter") or d:IsA("Fire") or d:IsA("Smoke") or d:IsA("Light") then
			local anc = d.Parent
			while anc and anc ~= rig do
				if anc:IsA("Attachment") and names[anc.Name] then
					d.Enabled = on
					break
				end
				anc = anc.Parent
			end
		end
	end
end

-- ============================================================ --
-- НОВОЕ: ПАРТИКЛЫ НА РИГЕ НА ВРЕМЯ ВОЛНЫ Q.
-- Внутри модели киллера есть аттачменты Main98989, lkg1, lkg2, lkg3 с
-- партиклами. По умолчанию (стандартный режим) они ВЫКЛЮЧЕНЫ и НЕ ВИДНЫ
-- никому — гасим их при спавне в dressKiller. При активации способности
-- звуковой волны (Q) сервер ВКЛЮЧАЕТ их (видят все игроки), а когда
-- способность заканчивается — снова гасит.
-- ============================================================ --
local SHOCKWAVE_FX_ATTACHMENTS = {
	Main98989 = true,                        -- <<< основной аттачмент эффекта волны
	lkg1 = true, lkg2 = true, lkg3 = true,   -- <<< доп. аттачменты эффекта волны
}
-- НОВОЕ: партиклы включаются НЕ сразу, а через SHOCKWAVE_FX_DELAY секунд после
-- нажатия Q (совпадает с задержкой самой волны). Горят SHOCKWAVE_FX_DURATION
-- секунд с момента ПОЯВЛЕНИЯ, потом гаснут.
local SHOCKWAVE_FX_DELAY    = 1.0            -- <<< задержка ПОЯВЛЕНИЯ партиклов волны после нажатия Q (сек)
-- время расширения волны (~1.5с) + небольшой запас
local SHOCKWAVE_FX_DURATION = 1.6            -- <<< сколько секунд партиклы волны горят ПОСЛЕ появления

-- Папка на Workspace под "отвалившиеся" детали (чтобы не мусорить в модели).
local dropDebrisFolder
local function getDropFolder()
	if dropDebrisFolder and dropDebrisFolder.Parent then return dropDebrisFolder end
	dropDebrisFolder = Workspace:FindFirstChild("KillerDropDebris")
	if not dropDebrisFolder then
		dropDebrisFolder = Instance.new("Folder")
		dropDebrisFolder.Name = "KillerDropDebris"
		dropDebrisFolder.Parent = Workspace
	end
	return dropDebrisFolder
end

-- Разорвать все сочленения (Motor6D/Weld/...) между деталью и остальным ригом.
local function severJoints(part, rig)
	for _, d in ipairs(rig:GetDescendants()) do
		if (d:IsA("Motor6D") or d:IsA("Weld") or d:IsA("WeldConstraint") or d:IsA("ManualWeld"))
			and (d.Part0 == part or d.Part1 == part) then
			d:Destroy()
		end
	end
	for _, c in ipairs(part:GetDescendants()) do
		if c:IsA("Motor6D") or c:IsA("Weld") or c:IsA("WeldConstraint") or c:IsA("ManualWeld") then
			c:Destroy()
		end
	end
end

-- Физически "уронить" BasePart на пол: отвязать от рига, включить физику,
-- вынести в отдельную папку, дать лёгкий импульс и через lifetime плавно убрать.
local function dropBasePart(part, rig, lifetime)
	local cf = part.CFrame
	severJoints(part, rig)
	part.Anchored = false
	part.CanCollide = true
	part.Massless = false
	part.CFrame = cf
	part.Parent = getDropFolder()                 -- вынимаем из рига, чтобы не тянулось за телом
	part.AssemblyLinearVelocity = Vector3.new((math.random()-0.5)*8, 4, (math.random()-0.5)*8)
	part.AssemblyAngularVelocity = Vector3.new((math.random()-0.5)*6, (math.random()-0.5)*6, (math.random()-0.5)*6)
	if lifetime and lifetime > 0 then
		task.delay(math.max(0, lifetime - 1), function()
			if part.Parent then
				pcall(function()
					TweenService:Create(part, TweenInfo.new(1, Enum.EasingStyle.Linear), { Transparency = 1 }):Play()
				end)
			end
		end)
		Debris:AddItem(part, lifetime)
	end
end

-- Клонировать шаблон (Model/Part) из ServerStorage на месте worldCF и уронить.
-- Так «отваливается» деталь даже у СКИН-МЕША: саму кость оторвать нельзя, но её
-- визуальный дубликат-пропс падает на её месте по-настоящему.
local function dropCloneTemplate(tmplName, worldCF, lifetime)
	if not tmplName or tmplName == "" then return false end
	local src = ServerStorage:FindFirstChild(tmplName)
	if not src then
		warn("[Killer] ServerStorage." .. tostring(tmplName) .. " (DropTemplateName) не найден.")
		return false
	end
	local clone = src:Clone()
	if clone:IsA("Model") then
		pcall(function() clone:PivotTo(worldCF) end)
		for _, d in ipairs(clone:GetDescendants()) do
			if d:IsA("BasePart") then d.Anchored = false; d.CanCollide = true; d.Massless = false end
		end
		clone.Parent = getDropFolder()
		local pp = clone.PrimaryPart or clone:FindFirstChildWhichIsA("BasePart", true)
		if pp then pp.AssemblyLinearVelocity = Vector3.new((math.random()-0.5)*8, 4, (math.random()-0.5)*8) end
		Debris:AddItem(clone, lifetime or 20)
		return true
	elseif clone:IsA("BasePart") then
		clone.CFrame = worldCF
		clone.Anchored = false; clone.CanCollide = true; clone.Massless = false
		clone.Parent = getDropFolder()
		clone.AssemblyLinearVelocity = Vector3.new((math.random()-0.5)*8, 4, (math.random()-0.5)*8)
		Debris:AddItem(clone, lifetime or 20)
		return true
	end
	clone:Destroy()
	return false
end

-- Уронить деталь рига. Порядок:
--   1) есть DropTemplateName (Model/Part в ServerStorage) — роняем его КЛОН на
--      месте кости/детали (работает и для скин-меша — лучший вариант);
--   2) named object — ОТДЕЛЬНЫЙ BasePart (модель НЕ скин-меш) — роняем его саму;
--   3) иначе (Bone скин-меша / объект не найден) — роняем видимую ЗАГЛУШКУ-куб
--      размера DropSize на месте кости (саму геометрию кости оторвать нельзя).
local function dropRigPart(rig, cfg)
	if not rig then return end
	local name = cfg.DropPartName
	if not name or name == "" then return end
	local lifetime = tonumber(cfg.DropLifetime) or 20
	local obj = rig:FindFirstChild(name, true)

	-- мировая позиция детали (для клона/заглушки)
	local worldCF
	if obj then
		if obj:IsA("BasePart") then worldCF = obj.CFrame
		elseif obj:IsA("Bone") then
			local ok, cf = pcall(function() return obj.TransformedWorldCFrame end)
			worldCF = ok and cf or nil
		elseif obj:IsA("Attachment") then worldCF = obj.WorldCFrame
		end
	end
	if not worldCF then
		local base = (rig.PrimaryPart and rig.PrimaryPart.Position) or Vector3.zero
		worldCF = CFrame.new(base + Vector3.new(0, 4, 0))
	end

	-- 1) шаблон-пропс из ServerStorage
	if dropCloneTemplate(cfg.DropTemplateName, worldCF, lifetime) then return end

	-- 2) отдельный BasePart (не скин-меш) — роняем его саму
	if obj and obj:IsA("BasePart") and obj ~= rig.PrimaryPart then
		dropBasePart(obj, rig, lifetime)
		return
	end

	-- 3) кость скин-меша / не найдено — заглушка-куб на месте кости
	if not obj then
		warn("[Killer] Деталь '" .. tostring(name) .. "' не найдена в риге " .. rig.Name .. " — роняю заглушку по позиции рута.")
	end
	local size = tonumber(cfg.DropSize) or 3
	local stand = Instance.new("Part")
	stand.Name = name .. "_Fallen"
	stand.Size = Vector3.new(size, size, size)
	stand.CFrame = worldCF
	stand.Color = Color3.fromRGB(60, 60, 65)
	stand.Material = Enum.Material.Metal
	stand.CanCollide = true
	stand.Parent = getDropFolder()
	stand.AssemblyLinearVelocity = Vector3.new((math.random()-0.5)*8, 4, (math.random()-0.5)*8)
	Debris:AddItem(stand, lifetime)
end

-- Следим за здоровьем киллера: при HP <= порога включаем эффекты (флаг
-- LowHealth для клиента -> смена анимации; замедление в цикле стамины; огонь на
-- аттачментах; однократное отпадение детали). При восстановлении HP — гасим
-- флаг и огонь (деталь остаётся упавшей — обратно она не крепится).
local function setupLowHealthFX(rig, K)
	local hum = rig:FindFirstChildOfClass("Humanoid")
	if not hum then return end
	local o = (type(K) == "table" and K.LowHealth) or {}
	local threshold = tonumber(o.Threshold) or LOWHP.Threshold
	local speedMul  = tonumber(o.SpeedMultiplier) or LOWHP.SpeedMultiplier
	local attNames  = o.ParticleAttachments or LOWHP.ParticleAttachments
	local dropCfg = {
		DropPartName     = o.DropPartName or LOWHP.DropPartName,
		DropLifetime     = tonumber(o.DropLifetime) or LOWHP.DropLifetime,
		DropTemplateName = o.DropTemplateName or LOWHP.DropTemplateName,   -- Model/Part в ServerStorage, что реально падает
		DropSize         = tonumber(o.DropSize) or LOWHP.DropSize,          -- размер заглушки, если шаблона нет
	}

	rig:SetAttribute("LowHealthSpeedMult", speedMul)
	-- НОВОЕ: раненый киллер бьёт слабее — множитель читает applyKillerDamage
	local dmgMul = tonumber(o.DamageMultiplier) or LOWHP.DamageMultiplier
	rig:SetAttribute("LowHealthDmgMult", dmgMul)

	-- НОВОЕ: при низком HP (<=30%) МЕНЯЕТСЯ основная музыка киллера.
	-- CharacterMusic — серверный 3D-звук (создаётся в setupCharacterAudio),
	-- поэтому смену слышат ВСЕ рядом. ID берём из K.Sounds.LowHealthMusic
	-- (0/пусто = музыку НЕ трогаем). При восстановлении HP музыка возвращается.
	local S = (type(K) == "table" and K.Sounds) or {}
	local lowMusicId   = normalizeAssetId(S.LowHealthMusic)
	local normMusicId  = normalizeAssetId(S.Music)
	local lowMusicVol  = tonumber(S.LowHealthMusicVolume) or tonumber(S.MusicVolume) or 3
	local normMusicVol = tonumber(S.MusicVolume) or 3
	local function swapLowHealthMusic(low)
		if lowMusicId == "" then return end                    -- ID не задан — музыку не меняем
		local p = rig.PrimaryPart or rig:FindFirstChild("HumanoidRootPart")
		local music = p and p:FindFirstChild("CharacterMusic")
		if not music then return end
		local wasPlaying = music.IsPlaying
		music.SoundId = low and lowMusicId or normMusicId
		music.Volume  = low and lowMusicVol or normMusicVol
		if wasPlaying then music.TimePosition = 0; music:Play() end   -- перезапуск с новой дорожкой
	end

	-- ИЗНАЧАЛЬНО: огонь на аттачментах ВЫКЛЮЧЕН, флаг низкого HP снят.
	setEmittersUnderAttachments(rig, attNames, false)
	rig:SetAttribute("LowHealth", false)

	local dropped = false
	local function evaluate()
		if not rig.Parent then return end
		if hum.Health <= 0 then return end
		local low = (hum.Health / math.max(hum.MaxHealth, 1)) <= threshold
		local was = (rig:GetAttribute("LowHealth") == true)
		if low ~= was then
			rig:SetAttribute("LowHealth", low)                 -- клиент по флагу меняет анимацию движения
			setEmittersUnderAttachments(rig, attNames, low)    -- огонь появляется / исчезает
			swapLowHealthMusic(low)                            -- НОВОЕ: смена основной музыки при низком HP
		end
		if low and not dropped then
			dropped = true
			dropRigPart(rig, dropCfg)                          -- деталь отваливается на пол (один раз за жизнь)
		end
	end

	evaluate()
	hum.HealthChanged:Connect(evaluate)
	pcall(function() hum:GetPropertyChangedSignal("MaxHealth"):Connect(evaluate) end)
end

------------------------------------------------------------------------
-- ПОДМЕНА НА КИЛЛЕРА
------------------------------------------------------------------------
local function dressKiller(player, character, slot)
	local template = TEMPLATES[slot]
	local K = KILLERS[slot]
	if not template then
		warn("[Killer] Нет шаблона для слота", slot, "- игрок остаётся обычным.")
		return nil
	end

	local clientSource = ServerStorage:FindFirstChild("CustomCharacterClient")
	if not clientSource then
		warn("[Killer] Нет LocalScript 'CustomCharacterClient' в ServerStorage.")
	end

	if character then character:Destroy() end

	local rig = template:Clone()
	rig.Name = player.Name
	local def = rig:FindFirstChild("Animate"); if def then def:Destroy() end

	-- позиция спавна
	local pos
	if K.Spawn.UsePosition then pos = K.Spawn.Position else pos = SPAWN_POSITION_CLEAN end
	rig:PivotTo(CFrame.new(pos) + Vector3.new(0, 2, 0))

	rig:SetAttribute("KillerSlot", slot)

	-- ПАРТИКЛЫ ПОЛЁТА (Main1/Main2): при спавне всегда ВЫКЛЮЧЕНЫ.
	-- Включит их сервер по событию "FlyFX" от клиента на взлёте (см. flyRemote).
	setFlyParticles(rig, false)

	-- НОВОЕ: партиклы волны Q (Main98989 / lkg1 / lkg2 / lkg3) при спавне тоже
	-- всегда ВЫКЛЮЧЕНЫ — в стандартном режиме их не видит никто. Включает их
	-- сервер только на время способности звуковой волны (см. shockRemote).
	setEmittersUnderAttachments(rig, SHOCKWAVE_FX_ATTACHMENTS, false)

	local hum = rig:FindFirstChildOfClass("Humanoid")
	if hum then
		hum.WalkSpeed = K.WalkSpeed
		hum.JumpPower = 0
		pcall(function() hum:SetStateEnabled(Enum.HumanoidStateType.Jumping, false) end)
		hum.MaxHealth = K.MaxHealth or 2000
		hum.Health    = hum.MaxHealth
		rig:SetAttribute("Stamina", K.MaxStamina or 100)
		rig:SetAttribute("MaxStamina", K.MaxStamina or 100)
		rig:SetAttribute("WalkSpeed", K.WalkSpeed or 16)
		rig:SetAttribute("RunSpeed", K.RunSpeed or 26)
		-- НОВОЕ: боевые параметры тоже как Attributes (современный доступ
		-- без поиска Value-объектов; Value-конфиг для клиента остаётся).
		rig:SetAttribute("HitDamage", K.HitDamage or 150)
		rig:SetAttribute("HitRange", K.HitRange or 6)
		rig:SetAttribute("HitCooldown", K.HitCooldown or 2)
		-- ИСПРАВЛЕНО: сбрасываем боевые/лётные флаги на свежем риге, чтобы
		-- стейл-атрибут от прошлой жизни (смерть в полёте/блоке) не ломал логику.
		rig:SetAttribute("IsFlying", false)
		rig:SetAttribute("IsBlocking", false)
		rig:SetAttribute("WantRun", false)
		rig:SetAttribute("ActionBusyUntil", 0)   -- сброс окна взаимной блокировки атак
	end

	-- НОВОЕ: эффекты низкого HP (HP <= 30%) — замедление, смена анимации движения,
	-- отпадение детали Shoulder_Speaker_R_30, огонь на аттачментах Attachment42/43.
	-- Включаются ТОЛЬКО для слота, где в конфиге есть блок LowHealth (сейчас — слот 2).
	-- Недостающие поля берутся из дефолтов LOWHP.
	if type(K) == "table" and K.LowHealth then
		setupLowHealthFX(rig, K)
	end

	-- ПОЯВЛЕНИЕ — только для слота с Mode == "Spawning"
	if K.Mode == "Spawning" and K.Spawn.HideDuringSpawn then
		rig:SetAttribute("SpawnHidden", true)
		setRigHidden(rig, true)
	end

	if clientSource and clientSource:IsA("LocalScript") then
		clientSource:Clone().Parent = rig
	end

	rig.Parent = Workspace
	player.Character = rig

	-- дым и аудио появления — только Spawning
	if K.Mode == "Spawning" then
		setRigSmoke(rig, true)
		keepSmokeAlive(rig, K, (K.SpawnSmoke and K.SpawnSmoke.Duration) or 0)
		blackBlockSmokeGen += 1
		local myGen = blackBlockSmokeGen
		setBlackBlockSmoke(K, true)
		local dur = (K.BlackBlockSmoke and K.BlackBlockSmoke.Duration) or 0
		if dur > 0 then
			task.delay(dur, function()
				if myGen == blackBlockSmokeGen then setBlackBlockSmoke(K, false) end
			end)
		end
	end

	setupCharacterAudio(rig, K)

	if hum then
		hum.Died:Once(function()
			pcall(function() hitDebounce[rig] = nil end)
			rig:SetAttribute("IsFlying", false)
			rig:SetAttribute("IsBlocking", false)
			rig:SetAttribute("WasFlying", false)

			-- ЗАМОРОЗКА НА СЕРВЕРЕ: якорим рут, отключаем падение, чтобы тело
			-- не валилось и у наблюдателей. Деспавн — после анимации смерти.
			local r = rig:FindFirstChild("HumanoidRootPart")
			if r then
				r.AssemblyLinearVelocity = Vector3.zero
				r.AssemblyAngularVelocity = Vector3.zero
				r.Anchored = true
			end
			pcall(function() hum.PlatformStand = true end)
			pcall(function() hum:SetStateEnabled(Enum.HumanoidStateType.Dead, true) end)

			-- ждём сигнал от клиента, что анимация смерти доиграла, ИЛИ таймаут
			local done = false
			rig:SetAttribute("DeathFinished", false)
			local conn
			conn = rig:GetAttributeChangedSignal("DeathFinished"):Connect(function()
				if rig:GetAttribute("DeathFinished") then done = true end
			end)
			local t0 = os.clock()
			repeat task.wait() until done or (os.clock() - t0) > 8
			if conn then conn:Disconnect() end

			if rig and rig.Parent then rig:Destroy() end   -- ИСЧЕЗАЕТ
			task.wait(Players.RespawnTime)
			if player.Parent then player:LoadCharacter() end  -- РЕСПАВН
		end)
	end
	return rig
end

------------------------------------------------------------------------
-- ИГРОКИ
------------------------------------------------------------------------
-- ============================================================ --
-- ПРЫЖОК ОТКЛЮЧЁН У ВСЕХ ИГРОКОВ.
-- У киллеров прыжок и так выключен (пробел 2-го киллера = полёт). Здесь
-- глушим прыжок и у ОБЫЧНЫХ игроков (3-й и далее), чтобы прыгать не мог
-- НИКТО. Право на полёт (пробел) есть только у киллера со слотом, где
-- Fly.Enabled = true -- его пробел обрабатывает клиент рига, поэтому
-- отключение штатного прыжка ему не мешает.
-- ============================================================ --
local function disablePlayerJump(character)
	local hum = character:FindFirstChildOfClass("Humanoid") or character:WaitForChild("Humanoid", 5)
	if not hum then return end
	hum.UseJumpPower = true
	hum.JumpPower = 0
	pcall(function() hum.JumpHeight = 0 end)
	pcall(function() hum:SetStateEnabled(Enum.HumanoidStateType.Jumping, false) end)
	-- держим запрет, даже если что-то попытается его вернуть (респаун/скрипты)
	hum:GetPropertyChangedSignal("JumpPower"):Connect(function()
		if hum.JumpPower ~= 0 then hum.JumpPower = 0 end
	end)
end

local function onPlayerAdded(player)
	local slot = assignSlot(player)

	player.CharacterAdded:Connect(function(character)
		task.wait()
		if character:FindFirstChild("CustomCharacterClient") or character:FindFirstChild("RigIsCustom") then
			-- это уже одетый киллер -- прыжок ему отключает сборка рига
			return
		end
		if not slot then
			-- ОБЫЧНЫЙ игрок (нет свободного слота киллера): прыжок убираем
			disablePlayerJump(character)
			return
		end
		local rig = dressKiller(player, character, slot)
		if rig then
			local tag = Instance.new("BoolValue"); tag.Name = "RigIsCustom"; tag.Parent = rig
		else
			-- риг не собрался -> игрок остаётся обычным: всё равно убираем прыжок
			disablePlayerJump(character)
		end
	end)

	if player.Character and slot then
		dressKiller(player, player.Character, slot)
	elseif player.Character then
		disablePlayerJump(player.Character)
	end
end

Players.PlayerAdded:Connect(onPlayerAdded)
for _, p in ipairs(Players:GetPlayers()) do onPlayerAdded(p) end
Players.PlayerRemoving:Connect(function(player) freeSlot(player) end)

------------------------------------------------------------------------
-- УДАР (хитбокс перед киллером)
------------------------------------------------------------------------
-- hitDebounce уже объявлен выше, рядом со slotOwner (одна общая таблица).
-- Здесь НЕ объявляем его заново через local, иначе обработчик удара и очистка
-- в Died работали бы с РАЗНЫМИ таблицами.
local function getKillerCfgForRig(rig)
	local slot = rig:GetAttribute("KillerSlot")
	return slot and KILLERS[slot] or nil
end

-- ПЕРЕИСПОЛЬЗУЕМЫЕ params (не пересоздаём каждый удар) -----------------
local _hitOverlap = OverlapParams.new()
_hitOverlap.FilterType = Enum.RaycastFilterType.Exclude
local _losParams = RaycastParams.new()
_losParams.FilterType = Enum.RaycastFilterType.Exclude

-- ============================================================ --
-- СИСТЕМА СТАНА ОТ СЕРИИ ПОПАДАНИЙ (только 2-й киллер).
-- ------------------------------------------------------------ --
-- Считаем попадания для КАЖДОЙ пары "киллер -> жертва" в скользящем окне.
-- Когда набирается HitsToStun попаданий за Window секунд, на жертву
-- накладывается стан на Duration секунд: сервер ставит атрибут "Stunned",
-- блокирует её действия/движение и шлёт клиенту жертвы эффект (размытие,
-- звук, постоянная тряска). Пока жертва в стане — ВЕСЬ урон по ней
-- умножается на DamageMultiplier. Весь урон киллеров проходит через
-- applyKillerDamage(), поэтому правило едино для удара/выстрела/волны/приземления.
-- ============================================================ --
local stunHits   = {}   -- stunHits[attackerRig][victimModel] = { timestamps... }
local stunActive = {}   -- stunActive[victimModel] = expireClock (для серверной защиты)

local function getStunCfg(rig)
	local K = getKillerCfgForRig(rig)
	if not K or not K.StunEnabled or not K.Stun then return nil end
	return K.Stun
end

-- Снять стан с жертвы (вернуть управление).
local function clearStun(victim)
	if not victim then return end
	stunActive[victim] = nil
	pcall(function() victim:SetAttribute("Stunned", false) end)
	pcall(function() victim:SetAttribute("StunUntil", 0) end)
end

-- Наложить стан на жертву на dur секунд.
local function applyStun(attackerRig, victim, stunCfg)
	if not victim or not victim.Parent then return end
	local hum = victim:FindFirstChildOfClass("Humanoid")
	if not hum or hum.Health <= 0 then return end
	local dur = stunCfg.Duration or 10
	local until_ = os.clock() + dur
	-- продлеваем, если уже застанен
	stunActive[victim] = math.max(stunActive[victim] or 0, until_)
	victim:SetAttribute("Stunned", true)
	victim:SetAttribute("StunUntil", os.clock() + dur)
	-- сервер тоже глушит действия: способности/удары жертвы (если она киллер)
	victim:SetAttribute("ActionBusyUntil", math.max(victim:GetAttribute("ActionBusyUntil") or 0, until_))
	-- движение режем серверно (если есть Humanoid-владелец)
	local vplr = Players:GetPlayerFromCharacter(victim)
	-- клиентский эффект у жертвы: размытие + звук + постоянная тряска
	if vplr then
		stunRemote:FireClient(vplr, "StunStart",
			dur, stunCfg.SoundId or 0, stunCfg.SoundVolume or 6,
			stunCfg.BlurSize or 18, stunCfg.ShakeMagnitude or 4)
	end
	-- авто-снятие
	task.delay(dur, function()
		if (stunActive[victim] or 0) <= os.clock() + 0.05 then
			clearStun(victim)
			if vplr then stunRemote:FireClient(vplr, "StunEnd") end
		end
	end)
end

-- Зарегистрировать попадание attackerRig -> victim и, если набралось, застанить.
local function registerStunHit(attackerRig, victim)
	local stunCfg = getStunCfg(attackerRig)
	if not stunCfg then return end
	if victim == attackerRig then return end
	-- уже в стане — не копим (стан и так наложен), просто выходим
	if (stunActive[victim] or 0) > os.clock() then return end
	local now = os.clock()
	local window = stunCfg.Window or 300
	local byAtk = stunHits[attackerRig]
	if not byAtk then byAtk = {}; stunHits[attackerRig] = byAtk end
	local list = byAtk[victim]
	if not list then list = {}; byAtk[victim] = list end
	-- чистим устаревшие
	local keep = {}
	for _, t in ipairs(list) do
		if now - t <= window then keep[#keep+1] = t end
	end
	keep[#keep+1] = now
	byAtk[victim] = keep
	if #keep >= (stunCfg.HitsToStun or 10) then
		byAtk[victim] = nil   -- сбрасываем счётчик после стана
		applyStun(attackerRig, victim, stunCfg)
	end
end

-- ЕДИНАЯ ТОЧКА НАНЕСЕНИЯ УРОНА киллером. Учитывает блок жертвы, усиление
-- урона по застаненной цели и копит попадания для стана.
function applyKillerDamage(attackerRig, victimModel, victimHum, baseDmg)
	if not victimHum or victimHum.Health <= 0 then return end
	local dmg = baseDmg
	-- НОВОЕ: киллер "на грани смерти" (HP <= 30%, флаг LowHealth) наносит
	-- МЕНЬШЕ урона. Работает для ВСЕХ его атак (удар ЛКМ, шар E, волна Q,
	-- приземление) — весь урон идёт через эту функцию.
	if attackerRig and attackerRig:GetAttribute("LowHealth") then
		dmg *= (attackerRig:GetAttribute("LowHealthDmgMult") or 0.7)
	end
	-- блок жертвы
	if victimModel:GetAttribute("IsBlocking") then
		dmg *= (victimModel:GetAttribute("BlockDamageMultiplier") or 0.2)
	end
	-- усиление урона по застаненной цели
	if (stunActive[victimModel] or 0) > os.clock() or victimModel:GetAttribute("Stunned") then
		local stunCfg = getStunCfg(attackerRig)
		local mult = (stunCfg and stunCfg.DamageMultiplier) or 1.10
		dmg *= mult
	end
	victimHum:TakeDamage(dmg)
	-- копим попадание для стана (по базовому факту попадания)
	registerStunHit(attackerRig, victimModel)
end

RemoteGuard.connect(hitRemote, function(plr)
	local rig = plr.Character
	if not rig then return end
	local hum = rig:FindFirstChildOfClass("Humanoid")
	local root = rig:FindFirstChild("HumanoidRootPart")
	if not hum or hum.Health <= 0 or not root then return end

	local K = getKillerCfgForRig(rig)
	if not K then return end

	-- оглушённый не может действовать
	if rig:GetAttribute("Stunned") then return end

	-- нельзя бить в полёте/блоке — честный темп
	if rig:GetAttribute("IsFlying") then return end
	if rig:GetAttribute("IsBlocking") then return end

	-- ВЗАИМНАЯ БЛОКИРОВКА (сервер, авторитет): нельзя бить, пока идёт выстрел/волна.
	if (rig:GetAttribute("ActionBusyUntil") or 0) > os.clock() then return end

	local now = os.clock()
	if hitDebounce[rig] and now - hitDebounce[rig] < (K.HitCooldown or 1) - 0.05 then return end
	hitDebounce[rig] = now
	-- занимаем окно атаки на время взмаха (грубо = кулдаун удара, но не больше 0.6с)
	rig:SetAttribute("ActionBusyUntil", os.clock() + math.min(K.HitCooldown or 0.5, 0.6))

	-- ЗАДЕРЖКА ХИТБОКСА (только 2-й киллер / слот 2): сам удар (хитбокс + урон)
	-- появляется через 1 сек ПОСЛЕ начала анимации, чтобы визуально попадать под
	-- тайминг. Кулдаун удара (hitDebounce выше) НЕ трогаем — темп атак прежний.
	local hitDelay = (rig:GetAttribute("KillerSlot") == 2) and 1.0 or 0
	local function doMeleeHit()
		if not rig.Parent then return end
		local hum = rig:FindFirstChildOfClass("Humanoid")
		local root = rig:FindFirstChild("HumanoidRootPart")
		if not hum or hum.Health <= 0 or not root then return end

		local range = K.HitRange or 6
		local boxSize = K.HitboxSize or Vector3.new(6, 6, 6)

		-- ============================================================ --
		-- ИСПРАВЛЕНО (удары не доставали второго киллера у больших моделей):
		--   Хитбокс строился у HumanoidRootPart и выдвигался на фикс. range/2.
		--   У огромных кастомных мешей (scale ~12) рут мал и смещён, а тела
		--   киллеров стоят далеко друг от друга -> фикс. коробка 12x10x12 просто
		--   не дотягивалась, а серверная проверка дистанции (maxReach ~25) ещё и
		--   отсекала попадание. Теперь хитбокс и зона досягаемости МАСШТАБИРУЮТСЯ
		--   под рост рига (атрибут ModelHeight, который уже считается при сборке),
		--   а коробка ставится по центру тела, а не у мелкого рута.
		-- ============================================================ --
		local atkHeight = rig:GetAttribute("ModelHeight")
		if not atkHeight or atkHeight <= 0 then
			local ok, ext = pcall(function() return rig:GetExtentsSize() end)
			atkHeight = (ok and ext and ext.Y) or 6
		end
		-- эталонный рост ~6 студов (обычный R6/R15). От ModelHeight масштабируем
		-- размеры хитбокса и зону досягаемости ниже.

		-- Габаритный хитбокс растёт с ростом модели (но не меньше заданного в конфиге).
		boxSize = Vector3.new(
			math.max(boxSize.X, atkHeight * 0.7),
			math.max(boxSize.Y, atkHeight * 0.9),
			math.max(boxSize.Z, atkHeight * 0.7)
		)
		-- Вынос хитбокса вперёд тоже масштабируется, чтобы доставал крупное тело цели.
		local reach = math.max(range, atkHeight * 0.6)

		-- Центр взмаха берём от ВИДИМОГО тела (PrimaryPart/меш), а не от мелкого рута:
		-- так у гигантов коробка стоит на уровне корпуса, а не под ногами.
		local pivot = (rig.PrimaryPart and rig.PrimaryPart.CFrame) or root.CFrame
		local hitCFrame = pivot * CFrame.new(0, 0, -reach / 2)

		local zone = Instance.new("Part")
		zone.Name = "HitZone"; zone.Size = boxSize; zone.CFrame = hitCFrame
		zone.Anchored = true; zone.CanCollide = false; zone.Transparency = 0.55
		zone.Color = Color3.fromRGB(200, 30, 30); zone.Material = Enum.Material.ForceField
		zone.Parent = Workspace; Debris:AddItem(zone, 0.18)

		_hitOverlap.FilterDescendantsInstances = { rig }
		local parts = Workspace:GetPartBoundsInBox(hitCFrame, boxSize, _hitOverlap)

		-- Серверная валидация дистанции + прямая видимость (не сквозь стены).
		-- ИСПРАВЛЕНО: запас досягаемости масштабируется под рост ОБЕИХ моделей —
		-- для гигантов рут-парты далеко друг от друга даже когда тела вплотную,
		-- поэтому фикс. maxReach их отсекал. Теперь учитываем габариты цели.
		local maxReach = reach + boxSize.Magnitude * 0.5 + 4 + atkHeight * 0.5
		_losParams.FilterDescendantsInstances = { rig }
		local function canHit(targetModel, targetRoot)
			if not targetRoot then return true end
			-- расстояние меряем от ВИДИМЫХ тел (PrimaryPart), а не от мелких рутов
			local origin = (rig.PrimaryPart and rig.PrimaryPart.Position) or root.Position
			local targetPos = (targetModel and targetModel.PrimaryPart and targetModel.PrimaryPart.Position) or targetRoot.Position
			-- запас под габариты цели: у крупной модели центр далеко от её края
			local tReach = maxReach
			local tH = targetModel and targetModel:GetAttribute("ModelHeight")
			if tH and tH > 0 then tReach = tReach + tH * 0.5 end
			local delta = targetPos - origin
			local dist = delta.Magnitude
			if dist < 1e-3 then return true end
			if dist > tReach then return false end            -- серверная проверка дистанции
			local res = Workspace:Raycast(origin, delta, _losParams)
			if not res then return true end
			return res.Instance:IsDescendantOf(targetModel or targetRoot.Parent)
		end

		local hitHums = {}
		local anyHit = false
		for _, p in ipairs(parts) do
			local model = p:FindFirstAncestorOfClass("Model")
			-- НЕ бьём только себя и уже задетых в этом взмахе (киллеры бьют друг друга).
			if model and model ~= rig then
				local th = model:FindFirstChildOfClass("Humanoid")
				if th and th.Health > 0 and not hitHums[th] then
					local theirRoot = model:FindFirstChild("HumanoidRootPart") or th.RootPart
					if canHit(model, theirRoot) then
						hitHums[th] = true
						anyHit = true
						applyKillerDamage(rig, model, th, (K.HitDamage or 150))
						playDamageSound(th, model)
					end
				end
			end
		end

		if anyHit then
			hitRemote:FireClient(plr, "HitConfirmed")
		end
	end -- doMeleeHit

	if hitDelay > 0 then
		task.delay(hitDelay, doMeleeHit)
	else
		doMeleeHit()
	end
end)

------------------------------------------------------------------------
-- СПОСОБНОСТЬ E + СОБЫТИЯ ПОЯВЛЕНИЯ (RevealRig / SpawnFinished)
-- (Ability/Reveal используются только слотом 1; для слота 2 клиент их не шлёт)
------------------------------------------------------------------------
RemoteGuard.connect(remote, function(plr, action, p1)
	local rig = plr.Character
	if not rig then return end
	local K = getKillerCfgForRig(rig)
	if not K then return end

	if action == "RevealRig" then
		revealRig(rig)

	elseif action == "SpawnFinished" then
		if K.Mode == "Spawning" then
			revealRig(rig)
			if K.SpawnSmoke and K.SpawnSmoke.FadeAfterSpawn then
				task.delay(K.SpawnSmoke.FadeDelay or 0.3, function()
					fadeRigSmoke(rig, K.SpawnSmoke.FadeTime or 2.0)
				end)
			end
			setBlackBlockSmoke(K, false)
		end

	elseif action == "Ability" then
		if not K.AbilityEnabled then return end   -- у этого киллера нет выстрела
		local hum = rig:FindFirstChildOfClass("Humanoid")
		if not hum or hum.Health <= 0 then return end
		-- оглушённый не может действовать
		if rig:GetAttribute("Stunned") then return end
		-- стрелять В ПОЛЁТЕ РАЗРЕШЕНО; нельзя только в блоке и пока идёт удар/волна
		if rig:GetAttribute("IsBlocking") then return end
		if (rig:GetAttribute("ActionBusyUntil") or 0) > os.clock() then return end
		-- занимаем окно атаки на время задержки выстрела + взмаха (минимум 0.6с)
		rig:SetAttribute("ActionBusyUntil", os.clock() + math.max(0.6, (K.Ability.FireDelay or 0) + 0.2))
		local aimPoint = p1 or (rig:GetPivot().Position + rig:GetPivot().LookVector * 100)
		remote:FireAllClients("PlayAbility", plr)
		task.delay(K.Ability.FireDelay or 0, function()
			if rig.Parent then fireProjectile(plr, rig, K, aimPoint) end
		end)

	elseif action == "SpawnAnimDone" then
		-- ============================================================ --
		-- НОВОЕ: клиент-владелец сообщил, что ЗВУК/анимация ПОЯВЛЕНИЯ доиграли —
		-- включаем отложенную CharacterMusic (создана в setupCharacterAudio,
		-- но не запущена, чтобы музыка киллера не накладывалась на музыку
		-- появления). Повторные сигналы игнорируются (атрибут CharMusicStarted),
		-- двойного запуска нет (страховка not m.IsPlaying).
		-- ============================================================ --
		if not rig:GetAttribute("CharMusicStarted") then
			rig:SetAttribute("CharMusicStarted", true)
			local p = rig.PrimaryPart or rig:FindFirstChild("HumanoidRootPart") or rig:FindFirstChildWhichIsA("BasePart")
			local m = p and p:FindFirstChild("CharacterMusic")
			if m and not m.IsPlaying then m:Play() end
		end

	elseif action == "DeathFinished" then
		if rig then rig:SetAttribute("DeathFinished", true) end
	end
end)

------------------------------------------------------------------------
-- ЭМОЦИИ (B): сервер создаёт слышимую всем музыку у тела
------------------------------------------------------------------------
RemoteGuard.connect(emoteRemote, function(plr, index)
	local rig = plr.Character
	if not rig then return end
	local part = rig.PrimaryPart or rig:FindFirstChild("HumanoidRootPart")

	-- ============================================================ --
	-- НОВОЕ: ОСТАНОВКА ЭМОЦИИ. Клиент шлёт index <= 0, когда игрок ОТМЕНИЛ
	-- эмоцию движением («пошевелился»). Анимацию гасит сам клиент, а музыку
	-- эмоции (EmoteMusic живёт в риге на сервере) глушим здесь и выходим.
	-- ============================================================ --
	if type(index) ~= "number" or index < 1 then
		if part then
			local old = part:FindFirstChild("EmoteMusic"); if old then old:Destroy() end
		end
		return
	end

	local K = getKillerCfgForRig(rig)
	if not K or not K.Emotes then return end
	local e = K.Emotes.List and K.Emotes.List[index]
	if not e then return end
	if not part then return end

	local old = part:FindFirstChild("EmoteMusic"); if old then old:Destroy() end
	local musicId = normalizeAssetId(e.MusicId)
	if musicId ~= "" then
		local m = Instance.new("Sound")
		m.Name = "EmoteMusic"; m.SoundId = musicId; m.Volume = e.MusicVolume or 4
		m.RollOffMode = Enum.RollOffMode.InverseTapered
		pcall(function() m.RollOffMinDistance = K.Sounds.MinDistance end)
		pcall(function() m.RollOffMaxDistance = K.Sounds.MaxDistance end)
		m.Parent = part; m:Play()
		m.Ended:Once(function() if m.Parent then m:Destroy() end end)
		Debris:AddItem(m, 30)
	end
end)

------------------------------------------------------------------------
-- БЕГ (Shift): клиент шлёт состояние, сервер тратит/копит стамину и держит скорость
------------------------------------------------------------------------
RemoteGuard.connect(runRemote, function(plr, wantRun)
	local rig = plr.Character
	if rig then rig:SetAttribute("WantRun", wantRun and true or false) end
end)

-- БЛОК (F): клиент шлёт, держит ли F; сервер ставит атрибут IsBlocking
RemoteGuard.connect(blockRemote, function(plr, isBlocking)
	local rig = plr.Character
	if not rig then return end
	if not rig:GetAttribute("KillerSlot") then return end
	if rig:GetAttribute("Stunned") then return end   -- оглушённый не может действовать
	rig:SetAttribute("IsBlocking", isBlocking and true or false)
	-- мультипликатор урона при блоке берём из конфига киллера (по умолчанию 0.2 = -80%)
	local K = getKillerCfgForRig(rig)
	local mult = (K and K.Block and K.Block.DamageMultiplier) or 0.2
	rig:SetAttribute("BlockDamageMultiplier", mult)
end)

task.spawn(function()
	while true do
		local dt = RunService.Heartbeat:Wait()
		for _, plr in ipairs(Players:GetPlayers()) do
			local rig = plr.Character
			if rig and rig:GetAttribute("KillerSlot") then
				local hum = rig:FindFirstChildOfClass("Humanoid")
				if hum and hum.Health > 0 then
					local maxSta = rig:GetAttribute("MaxStamina") or 100
					local sta = rig:GetAttribute("Stamina") or maxSta
					local walkSp = rig:GetAttribute("WalkSpeed") or 16
					local runSp = rig:GetAttribute("RunSpeed") or 26
					-- НИЗКОЕ ЗДОРОВЬЕ: слегка замедляем бег И ходьбу второго киллера.
					if rig:GetAttribute("LowHealth") then
						local m = rig:GetAttribute("LowHealthSpeedMult") or 1
						walkSp = walkSp * m
						runSp = runSp * m
					end
					local K = getKillerCfgForRig(rig)
					local drain = (K and K.StaminaDrain) or 18
					local regen = (K and K.StaminaRegen) or 12
					local wantRun = rig:GetAttribute("WantRun")

					-- ИСПРАВЛЕНИЕ БАГА БЛОКА: пока киллер блокирует (F) ИЛИ летит,
					-- сервер НЕ перетирает WalkSpeed своей логикой бега. Раньше сервер
					-- каждый кадр возвращал полную скорость поверх замедления от блока ->
					-- клиент и сервер расходились по скорости и киллера "выносило" за хитбокс.
					local isBlocking = rig:GetAttribute("IsBlocking")
					local isFlying   = rig:GetAttribute("IsFlying")

					if isBlocking or isFlying then
						-- скоростью при блоке управляет клиент; при полёте — отдельная логика.
						-- стамину бега при этом просто восстанавливаем (если не летим).
						if not isFlying then
							sta = math.min(maxSta, sta + regen * dt)
						end
					elseif wantRun and sta > 0 then
						sta = math.max(0, sta - drain * dt)
						-- расход стамины только в движении; скорость держим всегда при WantRun
						hum.WalkSpeed = (sta > 0) and runSp or walkSp
					else
						sta = math.min(maxSta, sta + regen * dt)
						hum.WalkSpeed = walkSp
					end
					rig:SetAttribute("Stamina", sta)
				end
			end
		end
	end
end)

-- ПОЛЁТ (пробел): клиент сам двигает риг по высоте (как dash), а серверу шлёт
-- только запросы: установить флаг IsFlying (для цикла стамины выше) и нанести
-- урон по площади при приземлении (кто под ногами — получает урон).
RemoteGuard.connect(flyRemote, function(plr, action, p1)
	local rig = plr.Character
	if not rig or not rig:GetAttribute("KillerSlot") then return end
	local K = getKillerCfgForRig(rig)
	if not K or not K.Fly or not K.Fly.Enabled then return end

	-- ПАРТИКЛЫ ПОЛЁТА (Main1/Main2): клиент сообщает о старте взлёта
	-- ("FlyFX", true) и о посадке/падении ("FlyFX", false); сервер меняет
	-- Enabled у эмиттеров — видно ВСЕМ игрокам. Обрабатываем ДО проверки
	-- стана: ВЫКЛЮЧИТЬ эффект должно быть можно всегда (например, при
	-- авто-посадке из-за кончившейся выносливости во время стана).
	if action == "FlyFX" then
		setFlyParticles(rig, p1 and true or false)
		return
	end

	if rig:GetAttribute("Stunned") then return end   -- оглушённый не может действовать

	if action == "SetFlying" then
		rig:SetAttribute("IsFlying", p1 and true or false)
		-- страховка: партиклы полёта всегда следуют за фактическим состоянием
		-- полёта (если "FlyFX" по какой-то причине не дошёл — состояние всё
		-- равно выровняется здесь: включатся в полёте, погаснут на земле).
		setFlyParticles(rig, p1 and true or false)
		if p1 then
			-- запоминаем, что киллер реально взлетал — нужно для валидации LandImpact
			rig:SetAttribute("WasFlying", true)
		end

	elseif action == "LandImpact" then
		-- ИСПРАВЛЕНО (анти-эксплойт): урон по площади можно нанести ТОЛЬКО если
		-- киллер действительно летал, и не чаще одного раза за приземление.
		-- Иначе клиент мог бы спамить LandImpact и косить всех вокруг без полёта.
		if not rig:GetAttribute("WasFlying") then return end
		local lastLand = rig:GetAttribute("LastLandImpact") or 0
		if (os.clock() - lastLand) < 0.5 then return end
		rig:SetAttribute("LastLandImpact", os.clock())
		rig:SetAttribute("WasFlying", false)

		-- p1 = позиция приземления (Vector3) от клиента; страхуемся серверной позицией
		local root = rig:FindFirstChild("HumanoidRootPart")
		local pos = (typeof(p1) == "Vector3" and p1) or (root and root.Position)
		if not pos then return end
		-- анти-чит: позиция должна быть рядом с реальным рутом (не бьём через всю карту)
		if root and (pos - root.Position).Magnitude > 60 then
			pos = root.Position
		end
		local radius = K.Fly.LandRadius or 14
		local dmg = K.Fly.LandDamage or 120
		local params = OverlapParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = { rig }
		local parts = Workspace:GetPartBoundsInRadius(pos, radius, params)
		local done = {}
		for _, pp in ipairs(parts) do
			local m = pp:FindFirstAncestorOfClass("Model")
			if m and m ~= rig then
				local th = m:FindFirstChildOfClass("Humanoid")
				if th and th.Health > 0 and not done[th] then
					done[th] = true
					applyKillerDamage(rig, m, th, dmg)
					playDamageSound(th)
				end
			end
		end
	end
end)

------------------------------------------------------------------------
-- ЗВУКОВАЯ ВОЛНА (Q) — киллер 2.
-- Клиент шлёт запрос на способность; СЕРВЕР (авторитет):
--   • проверяет кулдаун и наличие способности у слота;
--   • создаёт в Workspace кольцо-парт и РЕЗКО расширяет его на весь радиус
--     (волна 360 градусов вокруг тела киллера) — видно ВСЕМ, т.к. парт в
--     Workspace реплицируется всем клиентам;
--   • наносит урон всем гуманоидам в радиусе;
--   • проигрывает 3D-звук волны и трясёт экраны всех игроков.
------------------------------------------------------------------------
-- ============================================================ --
-- ЗВУКОВАЯ ВОЛНА — РАСШИРЯЮЩИЙСЯ ШАР (по ТЗ).
-- ------------------------------------------------------------ --
-- В центре тела киллера (HumanoidRootPart позиция) спавнится маленький
-- полупрозрачный ШАР (Shape = Ball), который плавно и быстро расширяется
-- до диаметра заметно больше тела (radius*2 студов). Весь срок жизни шар
-- остаётся полупрозрачным (имитация уходящей звуковой волны), лишь слегка
-- "истончается" к концу. ЭТОТ ЖЕ ШАР — ХИТБОКС: урон применяется ПО МЕРЕ
-- расширения (expanding hitbox), т.е. игроки получают урон тогда, когда
-- волна до них "докатилась", а не мгновенно на весь радиус. Урон — 1 раз
-- на цель за каст (общий список задетых). Шаг проверки настраивается ниже.
-- ============================================================ --

-- создаёт визуальный шар (Shape = Ball, ForceField, полупрозрачный) и
-- возвращает его. Сам по себе не наносит урон — хитбокс считается отдельно
-- по диаметру шара в applyExpandingShockwave.
local function spawnShockwaveSphere(center, SW, life)
	local color   = SW.Color or Color3.fromRGB(255, 255, 255)
	local radius  = SW.Radius or 60
	local startD  = 2                  -- маленький круг в центре тела
	local endD    = radius * 2         -- конечный диаметр > тела киллера

	-- основной шар-волна -------------------------------------------------
	local sphere = Instance.new("Part")
	sphere.Name = "ShockwaveSphere"
	sphere.Shape = Enum.PartType.Ball
	sphere.Anchored = true
	sphere.CanCollide = false
	sphere.CanTouch = false
	sphere.CanQuery = false
	sphere.Massless = true
	sphere.CastShadow = false
	sphere.Material = Enum.Material.ForceField   -- полупрозрачный "силовой" вид
	sphere.Color = color
	sphere.Transparency = 0.55                   -- полупрозрачный всю жизнь
	sphere.Size = Vector3.new(startD, startD, startD)
	sphere.CFrame = CFrame.new(center)
	sphere.Parent = fxFolder

	local pl = Instance.new("PointLight")
	pl.Color = color; pl.Range = math.min(radius, 60); pl.Brightness = 3
	pl.Parent = sphere

	-- вторая (внутренняя) оболочка — лёгкий "двойной шар" для объёма ------
	local inner = Instance.new("Part")
	inner.Name = "ShockwaveSphereInner"
	inner.Shape = Enum.PartType.Ball
	inner.Anchored = true
	inner.CanCollide = false
	inner.CanTouch = false
	inner.CanQuery = false
	inner.Massless = true
	inner.CastShadow = false
	inner.Material = Enum.Material.ForceField
	inner.Color = color
	inner.Transparency = 0.75
	inner.Size = Vector3.new(startD, startD, startD)
	inner.CFrame = CFrame.new(center)
	inner.Parent = fxFolder

	-- РАСШИРЕНИЕ за весь срок жизни волны. Шар остаётся видимым (0.55 -> 0.8),
	-- только слегка истончается к концу; внутренняя оболочка чуть отстаёт.
	local info = TweenInfo.new(life, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
	TweenService:Create(sphere, info,
		{ Size = Vector3.new(endD, endD, endD), Transparency = 0.8 }):Play()
	TweenService:Create(inner, TweenInfo.new(life * 0.92, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
		{ Size = Vector3.new(endD * 0.85, endD * 0.85, endD * 0.85), Transparency = 0.92 }):Play()
	TweenService:Create(pl, TweenInfo.new(life), { Brightness = 0 }):Play()

	Debris:AddItem(sphere, life + 0.25)
	Debris:AddItem(inner, life + 0.25)
	return sphere
end

-- EXPANDING HITBOX: пока шар растёт, каждый шаг проверяем, кого уже "достала"
-- волна (текущий радиус), и наносим урон один раз на цель за каст.
local function applyExpandingShockwave(rig, SW, getCenter)
	local maxRadius = SW.Radius or 60
	local dmg       = SW.Damage or 40
	local life      = 1.5    -- длительность волны (~1.5 сек по ТЗ)
	local step      = 0.04   -- шаг проверки (0.03..0.06 сек по ТЗ)

	-- визуал создаём один раз, его рост синхронизирован с life
	spawnShockwaveSphere(getCenter(), SW, life)

	local done = {}   -- [Humanoid] = true — уже задет за этот каст
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { rig, fxFolder }

	task.spawn(function()
		local t0 = os.clock()
		while true do
			if not rig.Parent then break end
			local elapsed = os.clock() - t0
			local p = math.clamp(elapsed / life, 0, 1)
			-- текущий радиус волны = тот же easing (Quint Out), что и у визуала,
			-- чтобы хитбокс совпадал с видимой кромкой шара.
			local eased = 1 - (1 - p) ^ 5
			local curRadius = math.max(1, eased * maxRadius)
			local center = getCenter()

			local parts = Workspace:GetPartBoundsInRadius(center, curRadius, params)
			for _, pp in ipairs(parts) do
				local m = pp:FindFirstAncestorOfClass("Model")
				if m and m ~= rig then
					local th = m:FindFirstChildOfClass("Humanoid")
					if th and th.Health > 0 and not done[th] then
						-- доп. проверка: цель действительно внутри текущего радиуса
						-- (GetPartBoundsInRadius грубоват — меряем по центру тела)
						local tRoot = m.PrimaryPart or m:FindFirstChild("HumanoidRootPart")
						local tPos = tRoot and tRoot.Position or pp.Position
						if (tPos - center).Magnitude <= curRadius + 3 then
							done[th] = true
							applyKillerDamage(rig, m, th, dmg)
							playDamageSound(th, m)
							-- ============================================================ --
							-- ЗАМОРОЗКА ВРАГА НА 1.5с ВО ВРЕМЯ ВОЛНЫ Q.
							-- Каждой задетой цели на 1.5с ставим атрибут "Stunned" и шлём
							-- её клиенту StunStart(1.5) — враг не может действовать и двигаться.
							-- Снимаем через 1.5с (если за это время не пришёл более долгий стан).
							-- ============================================================ --
							do
								local FREEZE = 1.5
								local vplr = Players:GetPlayerFromCharacter(m)
								local until_ = os.clock() + FREEZE
								stunActive[m] = math.max(stunActive[m] or 0, until_)
								pcall(function() m:SetAttribute("Stunned", true) end)
								pcall(function() m:SetAttribute("StunUntil", until_) end)
								pcall(function()
									m:SetAttribute("ActionBusyUntil",
										math.max(m:GetAttribute("ActionBusyUntil") or 0, until_))
								end)
								if vplr then
									pcall(function()
										stunRemote:FireClient(vplr, "StunStart", FREEZE, 0, 6, 14, 4)
									end)
								end
								task.delay(FREEZE, function()
									if (stunActive[m] or 0) <= os.clock() + 0.05 then
										stunActive[m] = nil
										pcall(function() m:SetAttribute("Stunned", false) end)
										pcall(function() m:SetAttribute("StunUntil", 0) end)
										if vplr then pcall(function() stunRemote:FireClient(vplr, "StunEnd") end) end
									end
								end)
							end
							-- ОТТАЛКИВАНИЕ от себя того, в кого попала волна Q.
							-- ============================================================ --
							-- ИСПРАВЛЕНО (Q НЕ ТОЛКАЛА крупные/тяжёлые цели):
							--   Раньше делалась ОДНА запись AssemblyLinearVelocity в один
							--   кадр. У цели с активным наземным контроллером Humanoid
							--   (состояние Running) эта скорость гасилась МГНОВЕННО в тот же
							--   кадр — киллер фактически не отлетал. Теперь толкаем НАДЁЖНО,
							--   мувером LinearVelocity на несколько кадров (см. applyKnockback).
							-- ============================================================ --
							if tRoot then
								-- направление ОТ центра волны к цели (горизонтально)
								local flat = Vector3.new(tPos.X - center.X, 0, tPos.Z - center.Z)
								if flat.Magnitude < 1e-3 then
									-- цель ровно в центре: толкаем по взгляду киллера
									local kRoot = rig:FindFirstChild("HumanoidRootPart")
									flat = kRoot and Vector3.new(kRoot.CFrame.LookVector.X, 0, kRoot.CFrame.LookVector.Z) or Vector3.new(0, 0, -1)
								end
								if flat.Magnitude < 1e-3 then flat = Vector3.new(0, 0, -1) end
								flat = flat.Unit
								local force    = SW.KnockbackForce or 90   -- горизонтальная сила (студ/с)
								local pushTime = SW.KnockbackTime or 0.28  -- сколько держим толчок (сек)
								-- ИСПРАВЛЕНО: толчок СТРОГО ГОРИЗОНТАЛЬНЫЙ (без подброса вверх).
								-- Любой вертикальный компонент у крупного рига отрывал его от земли
								-- и выкидывал за карту. Теперь толкаем только по плоскости от шара.
								local pushVel  = Vector3.new(flat.X, 0, flat.Z) * force
								applyKnockback(m, tRoot, pushVel, pushTime)
							end
						end
					end
				end
			end

			if p >= 1 then break end
			task.wait(step)
		end
	end)
end

RemoteGuard.connect(shockRemote, function(plr)
	local rig = plr.Character
	if not rig or not rig:GetAttribute("KillerSlot") then return end
	-- АНТИ-ЭКСПЛОЙТ: способность есть ТОЛЬКО у второго киллера (слот, где
	-- ShockwaveEnabled = true). Если флаг не выставлен — молча игнорируем.
	local K = getKillerCfgForRig(rig)
	if not K or not K.ShockwaveEnabled or not K.Shockwave then return end
	local hum = rig:FindFirstChildOfClass("Humanoid")
	local root = rig:FindFirstChild("HumanoidRootPart")
	if not hum or hum.Health <= 0 or not root then return end
	if rig:GetAttribute("Stunned") then return end   -- оглушённый не может действовать
	-- нельзя в полёте/блоке
	if rig:GetAttribute("IsFlying") then return end
	if rig:GetAttribute("IsBlocking") then return end
	-- ВЗАИМНАЯ БЛОКИРОВКА: нельзя пускать волну, пока идёт удар/выстрел.
	if (rig:GetAttribute("ActionBusyUntil") or 0) > os.clock() then return end

	local SW = K.Shockwave
	-- СЕРВЕРНЫЙ КУЛДАУН (авторитетный, поверх клиентского)
	local last = rig:GetAttribute("LastShockwave") or -1e9
	local cd = SW.Cooldown or 10
	if (os.clock() - last) < cd - 0.05 then return end
	rig:SetAttribute("LastShockwave", os.clock())
	-- занимаем окно атаки на время задержки волны + взмаха (минимум 1.4с)
	rig:SetAttribute("ActionBusyUntil", os.clock() + 1.4)

	-- ===== ИЗМЕНЕНО: партиклы аттачментов Main98989 / lkg1 / lkg2 / lkg3
	-- включаются С ЗАДЕРЖКОЙ 1 секунда после нажатия Q (SHOCKWAVE_FX_DELAY,
	-- синхронно с появлением самой волны), горят SHOCKWAVE_FX_DURATION секунд
	-- и ГАСНУТ обратно (стандартный режим = выключены, не видны никому).
	task.delay(SHOCKWAVE_FX_DELAY, function()
		if not rig.Parent then return end
		setEmittersUnderAttachments(rig, SHOCKWAVE_FX_ATTACHMENTS, true)
		task.delay(SHOCKWAVE_FX_DURATION, function()
			if rig.Parent then
				setEmittersUnderAttachments(rig, SHOCKWAVE_FX_ATTACHMENTS, false)
			end
		end)
	end)

	-- ЗАДЕРЖКА ВОЛНЫ (Q): анимация идёт первой, а шар/звук/урон появляются
	-- через 1 сек после нажатия. Кулдаун выставлен выше — темп способности прежний.
	task.delay(1.0, function()
		if not rig.Parent then return end
		local hum = rig:FindFirstChildOfClass("Humanoid")
		local root = rig:FindFirstChild("HumanoidRootPart")
		if not hum or hum.Health <= 0 or not root then return end

		-- центр волны = позиция HumanoidRootPart (следим за телом во время роста)
		local function getCenter()
			local r = rig:FindFirstChild("HumanoidRootPart")
			if r then return r.Position end
			return (rig.PrimaryPart and rig.PrimaryPart.Position) or root.Position
		end
		local center = getCenter()

		-- 1) расширяющийся шар-волна (видят все) + EXPANDING HITBOX (урон по
		--    мере докатывания волны, 1 раз на цель за каст)
		applyExpandingShockwave(rig, SW, getCenter)

		-- 2) 3D-звук волны
		local sid = normalizeAssetId(SW.SoundId)
		if sid ~= "" then
			local marker = Instance.new("Part")
			marker.Anchored = true; marker.CanCollide = false; marker.CanQuery = false
			marker.CanTouch = false; marker.Transparency = 1; marker.Size = Vector3.new(1,1,1)
			marker.CFrame = CFrame.new(center); marker.Parent = fxFolder
			local s = Instance.new("Sound")
			s.SoundId = sid; s.Volume = SW.SoundVolume or 7
			s.RollOffMode = Enum.RollOffMode.InverseTapered
			pcall(function() s.RollOffMinDistance = K.Sounds.MinDistance or 280 end)
			pcall(function() s.RollOffMaxDistance = K.Sounds.MaxDistance or 360 end)
			s.Parent = marker; s:Play()
			Debris:AddItem(marker, 5)
		end

		-- 3) тряска экрана у всех
		remote:FireAllClients("ScreenShake", center, SW.ShakeDuration or 0.5, SW.ShakeMagnitude or 5)
	end) -- конец отложенной волны (1 сек)
end)

print("[Killer] MERGED system online. Slot1=Spawning, Slot2=Clean.")