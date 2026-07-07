--[[
================================================================================
  CustomCharacterClient (MERGED)  -> ServerStorage, имя "CustomCharacterClient"
================================================================================
  Один общий клиент для ОБОИХ киллеров. Сервер клонирует его в риг при спавне.
  Скрипт читает свой СЛОТ по атрибуту рига "KillerSlot" и конфиг
  ReplicatedStorage.CustomCharacterConfig.Slot<N>.

  • Mode == "Spawning" (слот 1): анимация появления, кат-сцена камеры,
    невидимость до RevealTime, блок движения, способность E (шар), рывок Q,
    удар (ЛКМ).
  • Mode == "Clean" (слот 2): СРАЗУ играбелен — без появления/кат-сцены/блока.
    Движение + прыжок + OverShoulder-камера ПОД ТЕЛОСЛОЖЕНИЕ, удар (ЛКМ),
    бег Shift со стаминой, колесо эмоций (B). E/Q отключены.

  НОВОЕ В ЭТОЙ ВЕРСИИ:
  • Камера, ЗАКРЕПЛЁННАЯ НА КОСТИ рига (Camera.CameraBone в KillerConfig).
    У 2-го киллера (Speakertitan1.0) камера следует за костью
    ValveBipedBip01_Head1_6 и при спавне ставится СБОКУ (3-е лицо, вид с боку).
    Работает только у ВЛАДЕЛЬЦА рига; камеры остальных игроков не трогаются.
  • СОВМЕСТИМОСТЬ С ШИФТ-ЛОКОМ: реализация через Humanoid.CameraOffset
    (CameraSubject остаётся Humanoid), поэтому смотреть можно КАК ОБЫЧНО,
    ТАК И С ШИФТ-ЛОКОМ — без конфликтов, рывков и перезахвата камеры.
    Управление мышью, фикс-зум, прицеливание и FOV-эффекты — без изменений.
  • ТРЁХФАЗНАЯ АНИМАЦИЯ БЛОКА (F) для 2-го и всех будущих киллеров:
    RaiseAnimId (подъём рук) -> HoldAnimId (удержание, loop) -> LowerAnimId
    (опускание рук при отпускании F). Настраивается в KillerConfig -> Block.
    Если новые ID не заданы — работает старый одиночный AnimId, как раньше.
  • МУЗЫКА ПОЯВЛЕНИЯ (2-й киллер и все "чистые" киллеры): пока играет ЗВУК
    появления (Sounds.Spawn), фоновая музыка киллера (CharacterMusic) НЕ
    ЗВУЧИТ. Клиент шлёт "SpawnAnimDone" только когда звук появления ДОИГРАЛ,
    и лишь тогда сервер включает CharacterMusic — наложения треков больше нет.
    Ожидание идёт фоновой задачей: спавн-логика и ввод НЕ задерживаются.
  • НОВОЕ: АНИМАЦИЯ "НА ГРАНИ СМЕРТИ" (HP <= 30%) у 2-го киллера: когда сервер
    ставит флаг рига "LowHealth", клиент ОДИН РАЗ проигрывает анимацию-индикацию
    (свой ID впиши в lowHP.enterId ниже ИЛИ задай Animations.NearDeath в
    KillerConfig слота 2). В этой же стадии сервер режет ИСХОДЯЩИЙ урон киллера
    (LowHealthDmgMult, см. SecondKillerBuilder/applyKillerDamage).
================================================================================
]]

local Players           = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService  = game:GetService("UserInputService")
local RunService        = game:GetService("RunService")
local TweenService      = game:GetService("TweenService")
local Debris            = game:GetService("Debris")

local player    = Players.LocalPlayer
local character = script.Parent
-- ============================================================ --
-- ВЛАДЕЛЕЦ РИГА: кат-сцену появления (захват камеры) должен видеть ТОЛЬКО
-- сам игрок, которому принадлежит этот киллер.
-- ============================================================ --
local IS_OWNER = (player and player.Character == character)
local humanoid  = character:WaitForChild("Humanoid")
local rootPart  = character:WaitForChild("HumanoidRootPart")
local animator  = humanoid:WaitForChild("Animator")

local defAnimate = character:FindFirstChild("Animate")
if defAnimate then defAnimate:Destroy() end

-- ОЧИСТКА ЭФФЕКТОВ ПРЕДЫДУЩЕЙ СМЕРТИ
if IS_OWNER then
	pcall(function()
		local Lighting = game:GetService("Lighting")
		local oldBlur = Lighting:FindFirstChild("KillerDeathBlur")
		if oldBlur then oldBlur:Destroy() end
		local pg = player:FindFirstChildOfClass("PlayerGui")
		if pg then
			local oldDim = pg:FindFirstChild("KillerDeathDim")
			if oldDim then oldDim:Destroy() end
		end
	end)
end

------------------------------------------------------------------------
-- ВЫБОР СЛОТА И КОНФИГА
------------------------------------------------------------------------
local slot = character:GetAttribute("KillerSlot") or 1
local cfgRoot = ReplicatedStorage:WaitForChild("CustomCharacterConfig")
local config  = cfgRoot:WaitForChild("Slot" .. slot)

local remote      = ReplicatedStorage:WaitForChild("CustomCharacterRemote")
local hitRemote   = ReplicatedStorage:WaitForChild("KillerHitRemote")
local emoteRemote = ReplicatedStorage:WaitForChild("KillerEmoteRemote")
local runRemote   = ReplicatedStorage:WaitForChild("KillerRunRemote")
local blockRemote = ReplicatedStorage:WaitForChild("KillerBlockRemote")
local flyRemote   = ReplicatedStorage:WaitForChild("KillerFlyRemote")
local shockRemote = ReplicatedStorage:WaitForChild("KillerShockRemote")
local stunRemote  = ReplicatedStorage:WaitForChild("KillerStunRemote")

local MODE = (config:FindFirstChild("Mode") and config.Mode.Value) or "Clean"
local IS_SPAWNING = (MODE == "Spawning")

local function cfgBool(name, default)
	local v = config:FindFirstChild(name)
	if v == nil then return default end
	return v.Value
end
local HAS_ABILITY = cfgBool("AbilityEnabled", IS_SPAWNING)
local HAS_DASH    = cfgBool("DashEnabled", IS_SPAWNING)
local HAS_SHOCKWAVE = cfgBool("ShockwaveEnabled", false)

------------------------------------------------------------------------
-- ЧТЕНИЕ КОНФИГА
------------------------------------------------------------------------
local animIds = {}
for _, v in ipairs(config:WaitForChild("Animations"):GetChildren()) do animIds[v.Name] = v.Value end

local sndFolder = config:WaitForChild("Sounds")
local soundIds  = {}
-- ДОБАВЛЕНО: "AbilityStart" — звук, играющий СРАЗУ при активации выстрела E.
for _, k in ipairs({ "Idle", "Walk", "Hit", "Spawn", "Ability", "AbilityStart", "Dash" }) do
	local v = sndFolder:FindFirstChild(k); soundIds[k] = v and v.Value or ""
end
local sndVolume = sndFolder:WaitForChild("Volume").Value
local sndMin    = sndFolder:WaitForChild("MinDistance").Value
local sndMax    = sndFolder:WaitForChild("MaxDistance").Value
-- ДОБАВЛЕНО: задержка ОСНОВНОГО звука выстрела (Sounds.AbilityDelay, у киллера 2 = 1.6с)
local abilitySoundDelay = (sndFolder:FindFirstChild("AbilityDelay") and sndFolder.AbilityDelay.Value) or 0
-- ДОБАВЛЕНО: во сколько раз ускоряются звуки шагов при беге (Sounds.RunStepSpeed)
local runStepSpeed = (sndFolder:FindFirstChild("RunStepSpeed") and sndFolder.RunStepSpeed.Value) or 1
if runStepSpeed < 1 then runStepSpeed = 1 end

local function cfgVal(name, default)
	local v = config:FindFirstChild(name); return v and v.Value or default
end

local abilityKey      = cfgVal("AbilityKey", "E")
local abilityCooldown = cfgVal("AbilityCooldown", 6)
local hitCooldown     = cfgVal("HitCooldown", 2)
local dashKey         = cfgVal("DashKey", "Q")
local dashCooldown    = cfgVal("DashCooldown", 15)
local dashSpeed       = cfgVal("DashSpeed", 80)
local dashTime        = cfgVal("DashTime", 0.25)

-- ===== ЗВУКОВАЯ ВОЛНА (Q) — параметры из конфига слота =====
local shockCfg = config:FindFirstChild("Shockwave")
local function shockGet(name, default)
	local v = shockCfg and shockCfg:FindFirstChild(name)
	if v == nil then return default end
	return v.Value
end
local shockKeyName  = shockGet("Key", "Q")
local shockCooldown = shockGet("Cooldown", 10)
local _shockAnimIdRaw = shockGet("AnimId", "")
local shockAnimId   = ""
local shockKeyEnum  = Enum.KeyCode[shockKeyName] or Enum.KeyCode.Q
local lastShock     = -1e9
local lockSpawn       = cfgVal("LockMovementDuringSpawn", false)
local spawnRevealTime = cfgVal("SpawnRevealTime", 15.98)
local hideDuringSpawn = cfgVal("HideDuringSpawn", false)

-- стамина / бег
local maxStamina  = cfgVal("MaxStamina", 100)
local staDrain    = cfgVal("StaminaDrain", 18)
local runWalkSpd  = cfgVal("WalkSpeed", 16)
local runSpeedCfg = cfgVal("RunSpeed", 26)

local _camCfg0    = config:WaitForChild("Camera")
local function camGet(name, default)
	local v = _camCfg0:FindFirstChild(name); return v and v.Value or default
end
local dashFOV     = camGet("DashFOV", 26)
local abilityFOV  = camGet("AbilityFOV", 18)
local shockFOV    = camGet("ShockFOV", 14)
local abilityExplodeFOV = camGet("AbilityExplodeFOV", 12)
local flyFOV      = camGet("FlyFOV", 0)
local hurtFOV     = camGet("HurtFOV", 0)
local flyHoldFOV    = camGet("FlyHoldFOV", 0)
local flyFOVInTime  = camGet("FlyFOVInTime", 0.5)
local flyLandFOV    = camGet("FlyLandFOV", 0)
local flyLandFOVTime = camGet("FlyLandFOVTime", 0.35)
local walkBobSway = camGet("WalkBobSway", 1.0)

-- кат-сцена появления (только слот 1)
local spawnCamActive = false
local spawnCutFrames = {}
do
	local sc = config:FindFirstChild("SpawnCutscene")
	if sc then
		local count = (sc:FindFirstChild("Count") and sc.Count.Value) or 0
		for i = 1, count do
			local v = sc:FindFirstChild("CF" .. i)
			if v and v:IsA("CFrameValue") then table.insert(spawnCutFrames, v.Value) end
		end
	end
end
local function cutsceneCFrameAt(p)
	local n = #spawnCutFrames
	if n == 0 then return nil end
	if n == 1 then return spawnCutFrames[1] end
	local fpos = math.clamp(p, 0, 1) * (n - 1)
	local i = math.floor(fpos) + 1
	if i >= n then return spawnCutFrames[n] end
	local localT = fpos - (i - 1)
	localT = TweenService:GetValue(localT, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)
	return spawnCutFrames[i]:Lerp(spawnCutFrames[i + 1], localT)
end

-- наклоны
local leanF       = config:FindFirstChild("Lean")
local leanEnabled = (leanF and leanF:FindFirstChild("Enabled")) and leanF.Enabled.Value or false
local leanAngle   = (leanF and leanF:FindFirstChild("Angle"))   and leanF.Angle.Value   or 12
local leanSpeed   = (leanF and leanF:FindFirstChild("Speed"))   and leanF.Speed.Value   or 8
local leanInvert  = (leanF and leanF:FindFirstChild("Invert"))  and leanF.Invert.Value  or false

local function fixId(id)
	if id == nil then return "" end
	id = tostring(id):gsub("%s", "")
	if id == "" or id == "0" then return "" end
	if id:find("rbxassetid://") then
		local n = id:match("rbxassetid://(%d+)")
		if n then return "rbxassetid://" .. n end
	end
	if id:match("^%d+$") then return "rbxassetid://" .. id end
	if id:find("://") then return id end
	return id
end
for k, v in pairs(animIds) do animIds[k] = fixId(v) end
for k, v in pairs(soundIds) do soundIds[k] = fixId(v) end
shockAnimId = fixId(_shockAnimIdRaw)

------------------------------------------------------------------------
-- БЛОКИРОВКА ДВИЖЕНИЯ
------------------------------------------------------------------------
local baseWalkSpeed = humanoid.WalkSpeed
local baseJumpPower = humanoid.JumpPower
if baseWalkSpeed <= 0 then baseWalkSpeed = 16 end
if baseJumpPower <= 0 then baseJumpPower = 50 end

local moveLockCount = 0
local controlModule
task.spawn(function()
	pcall(function()
		local ps = player:WaitForChild("PlayerScripts", 10)
		local pm = ps and ps:WaitForChild("PlayerModule", 10)
		if pm then controlModule = require(pm):GetControls() end
	end)
end)

local function lockMovement()
	moveLockCount += 1
	if moveLockCount == 1 then
		humanoid.WalkSpeed = 0
		humanoid.JumpPower = 0
		pcall(function() humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, false) end)
		if controlModule then pcall(function() controlModule:Disable() end) end
	end
	pcall(function() humanoid:Move(Vector3.zero, false) end)
end
local function unlockMovement()
	if moveLockCount > 0 then moveLockCount -= 1 end
	if moveLockCount == 0 then
		humanoid.WalkSpeed = baseWalkSpeed
		humanoid.JumpPower = baseJumpPower
		pcall(function() humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, true) end)
		if controlModule then pcall(function() controlModule:Enable() end) end
	end
end

-- ПРЫЖОК ОТКЛЮЧЁН У ВСЕХ КИЛЛЕРОВ (пробел у 2-го киллера = полёт).
baseJumpPower = 0
humanoid.JumpPower = 0
humanoid.UseJumpPower = true
pcall(function() humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, false) end)
pcall(function() humanoid:SetStateEnabled(Enum.HumanoidStateType.JumpingBegin, false) end)

------------------------------------------------------------------------
-- АНИМАЦИИ
------------------------------------------------------------------------
local tracks = {}
local function loadTrack(name)
	local id = animIds[name]
	if not id or id == "" then return nil end
	if tracks[name] then return tracks[name] end
	local anim = Instance.new("Animation")
	anim.AnimationId = id
	local ok, tr = pcall(function() return animator:LoadAnimation(anim) end)
	if ok and tr then tracks[name] = tr; return tr end
	warn("[KillerClient] Не загрузилась анимация", name, id)
	return nil
end

------------------------------------------------------------------------
-- 3D ЗВУК
------------------------------------------------------------------------
local function configureSound(s)
	s.Volume = sndVolume
	s.RollOffMode = Enum.RollOffMode.InverseTapered
	pcall(function() s.RollOffMinDistance = sndMin end)
	pcall(function() s.RollOffMaxDistance = sndMax end)
end
local sounds = {}
local function makeSound(name, looped)
	local id = soundIds[name]
	if not id or id == "" then return nil end
	local s = Instance.new("Sound")
	s.Name = "Snd_" .. name; s.SoundId = id; s.Looped = looped or false
	configureSound(s); s.Parent = rootPart; sounds[name] = s
	return s
end
makeSound("Idle", true)
makeSound("Walk", true)
makeSound("Hit", false)
makeSound("Spawn", false)
makeSound("Ability", false)
makeSound("AbilityStart", false)   -- звук НАЧАЛА способности (играет сразу при E)
makeSound("Dash", false)

local function playOnce(name)
	local s = sounds[name]; if s then s.TimePosition = 0; s:Play() end
end
local function playSoundAt(part, id)
	if not part or not id or id == "" then return end
	local s = Instance.new("Sound"); s.SoundId = id; configureSound(s)
	s.Parent = part; s:Play(); Debris:AddItem(s, 5)
end

------------------------------------------------------------------------
-- IDLE / WALK
------------------------------------------------------------------------
local idleTrack = loadTrack("Idle")
if idleTrack then idleTrack.Priority = Enum.AnimationPriority.Idle; idleTrack.Looped = true end
local walkTrack = loadTrack("Walk")
if walkTrack then walkTrack.Priority = Enum.AnimationPriority.Movement; walkTrack.Looped = true end

-- ============================================================ --
-- НИЗКОЕ ЗДОРОВЬЕ (HP <= 30%): ОТДЕЛЬНАЯ АНИМАЦИЯ ДВИЖЕНИЯ "раненого" киллера
-- + НОВОЕ: ОДНОРАЗОВАЯ АНИМАЦИЯ "НА ГРАНИ СМЕРТИ" при входе в эту стадию.
-- • lowHP.id      — ID анимации ДВИЖЕНИЯ при низком HP (или Animations.WalkLow).
-- • lowHP.enterId — ID анимации-ИНДИКАЦИИ "на грани смерти": играет ОДИН РАЗ
--   в момент, когда HP падает до порога (или Animations.NearDeath в конфиге).
-- Порог/замедление задаёт сервер; клиент реагирует на флаг рига "LowHealth"
-- (его сервер ставит при HP <= порога и снимает при восстановлении).
-- Всё держим в ОДНОЙ таблице lowHP: main-chunk близок к лимиту 200 регистров Luau.
-- ============================================================ --
local lowHP = { id = "", enterId = "", track = nil, enterTrack = nil, active = false }
-- lowHP.id:      <<< ВПИШИ СВОЙ ID анимации ДВИЖЕНИЯ при низком HP (можно оставить "")
-- lowHP.enterId: <<< ВПИШИ СВОЙ ID анимации "НА ГРАНИ СМЕРТИ" (играет 1 раз при HP <= 30%)
do
	local walkLowId = (animIds.WalkLow and animIds.WalkLow ~= "") and animIds.WalkLow or fixId(lowHP.id)
	if walkLowId and walkLowId ~= "" then
		local a = Instance.new("Animation"); a.AnimationId = walkLowId
		local ok, tr = pcall(function() return animator:LoadAnimation(a) end)
		if ok and tr then
			tr.Priority = Enum.AnimationPriority.Movement
			tr.Looped = true
			lowHP.track = tr
		else
			warn("[KillerClient] Не загрузилась анимация WalkLow", walkLowId)
		end
	end
	-- ============================================================ --
	-- НОВОЕ: анимация "НА ГРАНИ СМЕРТИ". Приоритет Action3: перекрывает
	-- стойку/ходьбу/удар, но НЕ перекрывает смерть (Action4). НЕ зациклена —
	-- проигрывается один раз при входе в стадию низкого HP. Свой персонаж =>
	-- анимация автоматически реплицируется, её видят ВСЕ игроки.
	-- ID берётся из Animations.NearDeath (KillerConfig слота), а если там 0 —
	-- из lowHP.enterId выше.
	-- ============================================================ --
	local enterId = (animIds.NearDeath and animIds.NearDeath ~= "") and animIds.NearDeath or fixId(lowHP.enterId)
	if enterId and enterId ~= "" then
		local a2 = Instance.new("Animation"); a2.AnimationId = enterId
		local ok2, tr2 = pcall(function() return animator:LoadAnimation(a2) end)
		if ok2 and tr2 then
			tr2.Priority = Enum.AnimationPriority.Action3
			tr2.Looped = false
			lowHP.enterTrack = tr2
		else
			warn("[KillerClient] Не загрузилась анимация NearDeath", enterId)
		end
	end
	lowHP.active = (character:GetAttribute("LowHealth") == true)
	lowHP.pick = function()
		if lowHP.active and lowHP.track then return lowHP.track end
		return walkTrack
	end
end

-- ============================================================ --
-- ИЗМЕНЕНО (звуки шагов в полёте): переменные состояния объявлены ВЫШЕ
-- setLoco, чтобы setLoco видела ЛОКАЛЬНУЮ isFlyingNow (раньше объявление
-- было ниже — функция получила бы глобальный nil и проверка не работала бы).
-- ============================================================ --
local spawnDone = false
local isFlyingNow = false
local isStunned = false
local dashing = false
local deathStarted = false
local onDeathCleanupFly = nil

-- ============================================================ --
-- НОВОЕ: АНИМАЦИЯ ГОЛОВЫ ВО ВРЕМЯ РЕПЛИКИ (звук Voice).
-- КАК РАБОТАЕТ: сервер (SecondKillerBuilder) со случайным интервалом
-- (VoiceMinDelay..VoiceMaxDelay) создаёт в HumanoidRootPart звук с именем
-- "CharacterVoice" (ID = Sounds.Voice из KillerConfig). Звук реплицируется
-- на клиент -> мы ловим его через rootPart.ChildAdded и, ПОКА ОН ЗВУЧИТ,
-- крутим по кругу анимацию Animations.VoiceAnim (ID вписывается в
-- KillerConfig рядом с остальными анимациями слота).
--
-- ВАЖНО ПРО "ТОЛЬКО ГОЛОВА": в Roblox анимация двигает ЛИШЬ те кости, у
-- которых есть ключевые кадры. Делай анимацию VoiceAnim только с ключами
-- головы/шеи — тогда двигается одна голова, а ходьба/стойка остального
-- тела не ломаются (они продолжают играть на своих костях).
--
-- ПРИОРИТЕТ Action: перекрывает Idle/Walk на кости шеи, но НЕ перекрывает
-- Hurt (Action2) и Death (Action4) — при ударе/смерти голова отдаётся им.
-- Скрипт живёт в риге ВЛАДЕЛЬЦА, анимация своего персонажа автоматически
-- реплицируется, поэтому движение головы видят ВСЕ игроки.
-- ============================================================ --
local voiceAnimTrack = nil
local function startVoiceHeadAnim(snd)
	local id = animIds.VoiceAnim
	if not id or id == "" then return end                      -- ID не вписан — фича выключена
	if deathStarted or humanoid.Health <= 0 then return end    -- труп головой не двигает

	-- предыдущая реплика ещё "договаривает"? глушим её анимацию (без наслоения)
	if voiceAnimTrack then
		local old = voiceAnimTrack
		voiceAnimTrack = nil
		pcall(function() old:Stop(0.1) end)
		pcall(function() old:Destroy() end)
	end

	local a = Instance.new("Animation"); a.AnimationId = id
	local ok, tr = pcall(function() return animator:LoadAnimation(a) end)
	if not ok or not tr then
		warn("[KillerClient] Не загрузилась анимация VoiceAnim", id)
		return
	end
	voiceAnimTrack = tr
	tr.Priority = Enum.AnimationPriority.Action
	tr.Looped = true          -- крутим, пока звучит голос (если анимация короче реплики)
	tr:Play(0.15)

	-- фоновая задача: ждём конца звука и МЯГКО останавливаем анимацию
	task.spawn(function()
		local finished = false
		local conns = {}
		table.insert(conns, snd.Ended:Connect(function() finished = true end))
		table.insert(conns, snd.AncestryChanged:Connect(function(_, parent)
			if not parent then finished = true end   -- сервер удалил звук (Debris через 12с)
		end))
		local t0 = os.clock()
		repeat
			task.wait(0.1)
		until finished
			or voiceAnimTrack ~= tr                                 -- началась новая реплика
			or deathStarted or humanoid.Health <= 0                 -- смерть — стоп немедленно
			or ((os.clock() - t0) > 1.5 and not snd.IsPlaying)      -- звук остановили/не загрузился
			or (os.clock() - t0) > 15                               -- жёсткая страховка по времени
		for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
		if voiceAnimTrack == tr then voiceAnimTrack = nil end
		pcall(function() tr:Stop(0.2) end)
		pcall(function() tr:Destroy() end)
	end)
end

rootPart.ChildAdded:Connect(function(child)
	if child:IsA("Sound") and child.Name == "CharacterVoice" then
		startVoiceHeadAnim(child)
	end
end)
-- гонка при спавне: звук мог реплицироваться ДО подключения обработчика
for _, child in ipairs(rootPart:GetChildren()) do
	if child:IsA("Sound") and child.Name == "CharacterVoice" and child.IsPlaying then
		startVoiceHeadAnim(child)
	end
end

local locoState = nil
local function setLoco(state)
	if state == locoState then return end
	locoState = state
	if state == "walk" then
		if idleTrack then idleTrack:Stop(0.2) end
		if sounds.Idle then sounds.Idle:Stop() end
		-- при низком HP играем свою анимацию движения (если задана), иначе обычную
		local wt = lowHP.pick()
		if walkTrack and walkTrack ~= wt and walkTrack.IsPlaying then walkTrack:Stop(0.2) end
		if lowHP.track and lowHP.track ~= wt and lowHP.track.IsPlaying then lowHP.track:Stop(0.2) end
		if wt then wt:Play(0.2) end
		-- ============================================================ --
		-- НОВОЕ: звук шагов НЕ запускаем, пока киллер ЛЕТИТ.
		-- Шаги слышны ТОЛЬКО когда он ходит по земле.
		-- ============================================================ --
		if sounds.Walk and not isFlyingNow then sounds.Walk:Play() end
	else
		if walkTrack and walkTrack.IsPlaying then walkTrack:Stop(0.2) end
		if lowHP.track and lowHP.track.IsPlaying then lowHP.track:Stop(0.2) end
		if sounds.Walk then sounds.Walk:Stop() end
		if idleTrack then idleTrack:Play(0.2) end
		if sounds.Idle then sounds.Idle:Play() end
	end
end

-- ============================================================ --
-- Смена флага LowHealth:
--  • НОВОЕ: при ВХОДЕ в стадию "на грани смерти" (флаг false -> true) ОДИН РАЗ
--    играем анимацию-индикацию lowHP.enterTrack (свой ID — см. lowHP.enterId
--    выше или Animations.NearDeath в KillerConfig). При выходе из стадии
--    (HP восстановили) индикацию мягко останавливаем, если ещё играет.
--  • Если сейчас идём — на лету переключаем анимацию движения между обычной
--    и "раненой" (без разрыва движения).
-- ============================================================ --
character:GetAttributeChangedSignal("LowHealth"):Connect(function()
	local wasActive = lowHP.active
	lowHP.active = (character:GetAttribute("LowHealth") == true)
	if lowHP.active and not wasActive
		and lowHP.enterTrack and not deathStarted and humanoid.Health > 0 then
		pcall(function() lowHP.enterTrack:Play(0.15) end)
	elseif not lowHP.active and lowHP.enterTrack and lowHP.enterTrack.IsPlaying then
		pcall(function() lowHP.enterTrack:Stop(0.2) end)
	end
	if locoState == "walk" then
		local wt = lowHP.pick()
		if walkTrack and walkTrack ~= wt and walkTrack.IsPlaying then walkTrack:Stop(0.2) end
		if lowHP.track and lowHP.track ~= wt and lowHP.track.IsPlaying then lowHP.track:Stop(0.2) end
		if wt and not wt.IsPlaying then wt:Play(0.2) end
	end
end)

local moveSmooth, walkSpeedSmooth = 0, 0
RunService.Heartbeat:Connect(function(dt)
	if not spawnDone then return end
	if not humanoid or not humanoid.Parent then return end

	-- Ограничитель диагональной скорости на земле
	if (not isFlyingNow) and (not dashing) and moveLockCount == 0
		and not character:GetAttribute("KnockbackActive") then
		local ws = humanoid.WalkSpeed
		if ws and ws > 0 then
			local v = rootPart.AssemblyLinearVelocity
			local hx, hz = v.X, v.Z
			local horizMag = math.sqrt(hx * hx + hz * hz)
			if horizMag > ws + 0.05 then
				local scale = ws / horizMag
				rootPart.AssemblyLinearVelocity = Vector3.new(hx * scale, v.Y, hz * scale)
			end
		end
	end

	-- ============================================================ --
	-- НОВОЕ (по ТЗ): В ПОЛЁТЕ ЗВУКИ ШАГОВ НЕ ИГРАЮТ.
	-- Пока киллер летит (isFlyingNow), локомоция принудительно = idle,
	-- а звук шагов останавливается, даже если игрок жмёт WASD (в полёте
	-- MoveDirection всё ещё меняется — раньше из-за этого запускался Walk).
	-- Шаги снова играют только после приземления, когда он ходит по земле.
	-- ============================================================ --
	if isFlyingNow then
		moveSmooth = 0
		walkSpeedSmooth = 0
		if locoState ~= "idle" then setLoco("idle") end
		if sounds.Walk and sounds.Walk.IsPlaying then sounds.Walk:Stop() end
		if sounds.Walk and sounds.Walk.PlaybackSpeed ~= 1 then sounds.Walk.PlaybackSpeed = 1 end
		return
	end

	local intent = humanoid.MoveDirection.Magnitude
	moveSmooth = moveSmooth + (intent - moveSmooth) * math.clamp(dt * 12, 0, 1)
	if locoState ~= "walk" then
		if moveSmooth > 0.35 then setLoco("walk") end
	else
		if moveSmooth < 0.12 then setLoco("idle") end
	end
	local activeWalk = lowHP.pick()
	if locoState == "walk" and activeWalk then
		local v = rootPart.AssemblyLinearVelocity
		local horiz = Vector3.new(v.X, 0, v.Z).Magnitude
		walkSpeedSmooth = walkSpeedSmooth + (horiz - walkSpeedSmooth) * math.clamp(dt * 8, 0, 1)
		activeWalk:AdjustSpeed(math.clamp(walkSpeedSmooth / 16, 0.6, 1.6))
		-- ============================================================ --
		-- УСКОРЕНИЕ ЗВУКА ШАГОВ ПРИ БЕГЕ.
		-- PlaybackSpeed звука шагов растёт вместе с реальной скоростью:
		-- при ходьбе = 1.0, при беге (Shift) плавно доходит до RunStepSpeed
		-- (у киллера 2 = 1.5x). Никаких рывков: скорость сглажена тем же
		-- walkSpeedSmooth, что и анимация ходьбы.
		-- ============================================================ --
		if sounds.Walk and runStepSpeed > 1 then
			local rate = math.clamp(walkSpeedSmooth / math.max(runWalkSpd, 1), 1, runStepSpeed)
			sounds.Walk.PlaybackSpeed = rate
		end
	elseif sounds.Walk and sounds.Walk.PlaybackSpeed ~= 1 then
		sounds.Walk.PlaybackSpeed = 1
	end
end)

------------------------------------------------------------------------
-- СТАРТ: ПОЯВЛЕНИЕ (слот 1) ИЛИ ЧИСТЫЙ ЛИСТ (слот 2)
------------------------------------------------------------------------
local _spawnRan = false
task.spawn(function()
	if _spawnRan then return end
	_spawnRan = true

	-- ============================================================ --
	-- НОВОЕ (музыка при появлении): у "чистого" киллера со ЗВУКОМ
	-- появления сервер НЕ включает музыку при спавне. Когда ЗВУК
	-- появления ДОИГРАЛ (или его/анимации не оказалось), клиент-владелец
	-- шлёт "SpawnAnimDone" -> сервер включает CharacterMusic. Сигнал
	-- шлётся РОВНО один раз.
	-- ============================================================ --
	local _spawnMusicSent = false
	local function notifySpawnAnimDone()
		if _spawnMusicSent then return end
		_spawnMusicSent = true
		pcall(function() remote:FireServer("SpawnAnimDone") end)
	end

	local spawnTrack = IS_SPAWNING and loadTrack("Spawn") or nil
	if IS_SPAWNING and spawnTrack then
		spawnTrack.Priority = Enum.AnimationPriority.Action4
		spawnTrack.Looped = false
		spawnTrack.DidLoop:Connect(function() spawnTrack:Stop(0) end)
		playOnce("Spawn")
		local okPlay = pcall(function() spawnTrack:Play(0.1) end)

		do
			local startWait = os.clock()
			repeat task.wait() until spawnTrack.IsPlaying or (os.clock() - startWait) > 0.5
		end
		local spawnPlaying = okPlay and spawnTrack.IsPlaying
		if lockSpawn and spawnPlaying then lockMovement() end

		local cutConn
		if IS_OWNER and #spawnCutFrames > 0 then
			spawnCamActive = true
			local cam0 = workspace.CurrentCamera
			if cam0 then cam0.CameraType = Enum.CameraType.Scriptable end
			local csStart = os.clock()
			local lastP = 0
			cutConn = RunService.RenderStepped:Connect(function()
				local cm = workspace.CurrentCamera
				if not cm then return end
				local total = (spawnTrack.Length and spawnTrack.Length > 0) and spawnTrack.Length or spawnRevealTime
				if total <= 0 then total = 10 end
				local p = (os.clock() - csStart) / total
				if p < lastP then p = lastP else lastP = p end
				cm.CameraType = Enum.CameraType.Scriptable
				local cf = cutsceneCFrameAt(p)
				if cf then cm.CFrame = cf end
			end)
		end

		local finished, revealed = false, false
		local conn = spawnTrack.Stopped:Connect(function() finished = true end)
		local t0 = os.clock()
		repeat
			task.wait()
			if hideDuringSpawn and not revealed and spawnTrack.TimePosition >= spawnRevealTime then
				revealed = true
				remote:FireServer("RevealRig")
			end
		until finished or (os.clock() - t0) > 30
		if conn then conn:Disconnect() end

		if cutConn then cutConn:Disconnect(); cutConn = nil end
		if spawnCamActive then
			spawnCamActive = false
			local cam0 = workspace.CurrentCamera
			if cam0 then
				cam0.CameraType = Enum.CameraType.Custom
				cam0.CameraSubject = humanoid
			end
		end

		if hideDuringSpawn and not revealed then remote:FireServer("RevealRig") end
		if lockSpawn then unlockMovement() end
	else
		-- ЧИСТЫЙ ЛИСТ: появления/кат-сцены/невидимости нет.
		-- НО: если задан ID анимации появления (Animations.Spawn ~= 0),
		-- проигрываем её при спавне с блокировкой движения на её время.
		local cleanSpawnTrack = loadTrack("Spawn")
		-- ============================================================ --
		-- НОВОЕ (музыка появления): если ЗВУК появления (Sounds.Spawn)
		-- реально запустился, сигнал "SpawnAnimDone" уходит, когда ДОИГРАЕТ
		-- ИМЕННО ЗВУК (а не анимация): CharacterMusic на сервере стартует
		-- только после него, и музыка киллера НЕ накладывается на музыку
		-- появления. Ожидание идёт фоновой задачей (task.spawn) — spawnDone
		-- и ввод НЕ задерживаются. Страховочный потолок ожидания 60с (на
		-- случай битого/незагрузившегося ассета звука).
		-- ============================================================ --
		local spawnSoundWaits = false
		if cleanSpawnTrack then
			playOnce("Spawn")
			if IS_OWNER and sounds.Spawn then
				spawnSoundWaits = true
				task.spawn(function()
					local s = sounds.Spawn
					-- ждём фактического старта звука (ассет мог ещё догружаться)
					local t0 = os.clock()
					while not s.IsPlaying and (os.clock() - t0) < 3 do task.wait(0.05) end
					-- ждём окончания ЗВУКА появления; страховочный потолок 60с
					local t1 = os.clock()
					while s.IsPlaying and (os.clock() - t1) < 60 do task.wait(0.1) end
					notifySpawnAnimDone()
				end)
			end
			cleanSpawnTrack.Priority = Enum.AnimationPriority.Action4
			cleanSpawnTrack.Looped = false
			local okPlay = pcall(function() cleanSpawnTrack:Play(0.1) end)

			local startWait = os.clock()
			repeat task.wait() until cleanSpawnTrack.IsPlaying or (os.clock() - startWait) > 0.5

			if okPlay and cleanSpawnTrack.IsPlaying then
				lockMovement()
				local finished = false
				local conn = cleanSpawnTrack.Stopped:Connect(function() finished = true end)
				-- ============================================================ --
				-- ИСПРАВЛЕНО (анимация появления РЕЗКО ОБРЫВАЛАСЬ на стояние):
				--   1) Раньше стоял жёсткий потолок ожидания 5 секунд — если
				--      анимация появления длиннее, она обрезалась на середине
				--      и мгновенно сменялась idle. Теперь ждём РЕАЛЬНУЮ длину
				--      анимации (+запас), страховочный потолок поднят до 30с.
				--   2) Раньше после ожидания ВСЕГДА делался Stop(0.1) — даже
				--      когда трек доиграл сам, это давало резкий рывок.
				--      Теперь Stop вызывается ТОЛЬКО если трек всё ещё играет
				--      (сработала страховка), и с мягким фейдом 0.4с —
				--      анимация плавно перетекает в стояние.
				-- ============================================================ --
				local total = (cleanSpawnTrack.Length and cleanSpawnTrack.Length > 0)
					and (cleanSpawnTrack.Length + 0.25) or 8
				local cap = math.min(math.max(total, 0.25), 30)
				local t0 = os.clock()
				repeat task.wait() until finished or (os.clock() - t0) > cap
				if conn then conn:Disconnect() end
				if cleanSpawnTrack.IsPlaying then
					pcall(function() cleanSpawnTrack:Stop(0.4) end)
				end
				unlockMovement()
			else
				warn("[KillerClient] Анимация появления (Spawn) не запустилась — движение не блокируем.")
				pcall(function() cleanSpawnTrack:Stop(0) end)
			end
		end
		-- ВКЛЮЧАЕМ МУЗЫКУ: если ЗВУКА появления не было (или он не запускался) —
		-- сигнал уходит по-старому: после анимации появления (или сразу).
		-- Если звук был — сигнал отправит фоновая задача выше, когда он доиграет.
		if IS_OWNER and not spawnSoundWaits then notifySpawnAnimDone() end
		if hideDuringSpawn then remote:FireServer("RevealRig") end
	end

	spawnDone = true
	if IS_SPAWNING then remote:FireServer("SpawnFinished") end
	if humanoid.MoveDirection.Magnitude > 0.1 then setLoco("walk") else setLoco("idle") end
end)

------------------------------------------------------------------------
-- УДАР (ЛКМ) — оба слота; СПОСОБНОСТЬ E / РЫВОК Q — только слот 1
------------------------------------------------------------------------
local hitTrack = loadTrack("Hit")
local hitTrack2 = loadTrack("Hit2")
if hitTrack2 then hitTrack2.Looped = false end
local hitTracks = {}
if hitTrack then table.insert(hitTracks, hitTrack) end
if hitTrack2 then table.insert(hitTracks, hitTrack2) end
local hitComboIndex = 0
local abilityTrack = HAS_ABILITY and loadTrack("Ability") or nil
local abilityAirTrack = HAS_ABILITY and loadTrack("AbilityAir") or nil
if abilityAirTrack then abilityAirTrack.Looped = false end
if hitTrack then hitTrack.Looped = false end
if abilityTrack then abilityTrack.Looped = false end
local dashTrack = HAS_DASH and loadTrack("Dash") or nil
if dashTrack then dashTrack.Looped = false end

local shockTrack
if HAS_SHOCKWAVE and shockAnimId ~= "" then
	local a = Instance.new("Animation"); a.AnimationId = shockAnimId
	local ok, tr = pcall(function() return animator:LoadAnimation(a) end)
	if ok and tr then tr.Looped = false; shockTrack = tr end
end

local lastAbility, abilityPlaying = 0, false
local attackBusyUntil = 0
local function isAttackBusy()
	return os.clock() < attackBusyUntil
end
local function setAttackBusy(seconds)
	attackBusyUntil = math.max(attackBusyUntil, os.clock() + (seconds or 0.3))
end
local lastHit, lastDash = 0, 0
local dashKeyEnum = Enum.KeyCode[dashKey] or Enum.KeyCode.Q
local keyEnum = Enum.KeyCode[abilityKey] or Enum.KeyCode.E

local startScreenShake   -- определяется ниже (секция "ТРЯСКА ЭКРАНА")

-- FOV-толчок
local _baseFOV = (workspace.CurrentCamera and workspace.CurrentCamera.FieldOfView) or 70
local _fovTween, _fovToken = nil, 0
local function kickFOV(amount, returnTime, holdTime)
	local cam = workspace.CurrentCamera
	if not cam then return end
	amount = tonumber(amount) or 20
	if amount == 0 then return end
	returnTime = tonumber(returnTime) or 0.6
	holdTime = tonumber(holdTime) or 0
	_fovToken += 1
	local myToken = _fovToken
	if _fovTween then _fovTween:Cancel() end
	cam.FieldOfView = _baseFOV + amount
	local function playReturn()
		if myToken ~= _fovToken then return end
		local c = workspace.CurrentCamera; if not c then return end
		_fovTween = TweenService:Create(c, TweenInfo.new(returnTime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { FieldOfView = _baseFOV })
		_fovTween:Play()
	end
	if holdTime > 0 then task.delay(holdTime, playReturn) else playReturn() end
end

local function holdFOV(amount, inTime)
	local cam = workspace.CurrentCamera
	if not cam then return end
	amount = tonumber(amount) or 0
	if amount == 0 then return end
	inTime = tonumber(inTime) or 0.5
	_fovToken += 1
	local myToken = _fovToken
	if _fovTween then _fovTween:Cancel() end
	_fovTween = TweenService:Create(cam, TweenInfo.new(inTime, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), { FieldOfView = _baseFOV + amount })
	_fovTween:Play()
	return myToken
end

local function releaseFOV(returnTime, overshoot, overshootTime)
	local cam = workspace.CurrentCamera
	if not cam then return end
	returnTime = tonumber(returnTime) or 0.4
	overshoot = tonumber(overshoot) or 0
	overshootTime = tonumber(overshootTime) or returnTime
	_fovToken += 1
	local myToken = _fovToken
	if _fovTween then _fovTween:Cancel() end
	if overshoot ~= 0 then
		cam.FieldOfView = _baseFOV + overshoot
		_fovTween = TweenService:Create(cam, TweenInfo.new(overshootTime, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { FieldOfView = _baseFOV })
		_fovTween:Play()
	else
		_fovTween = TweenService:Create(cam, TweenInfo.new(returnTime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { FieldOfView = _baseFOV })
		_fovTween:Play()
	end
	return myToken
end

local function springFOV(amount, returnTime)
	local cam = workspace.CurrentCamera
	if not cam then return end
	amount = tonumber(amount) or 0
	if amount == 0 then return end
	returnTime = math.max(tonumber(returnTime) or 0.4, 0.05)
	_fovToken += 1
	local myToken = _fovToken
	if _fovTween then _fovTween:Cancel() end
	cam.FieldOfView = _baseFOV + amount
	_fovTween = TweenService:Create(cam, TweenInfo.new(returnTime, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { FieldOfView = _baseFOV })
	_fovTween:Play()
	return myToken
end

local function doDash()
	if dashing then return end
	dashing = true
	local cam = workspace.CurrentCamera
	local dir = (cam and cam.CFrame.LookVector) or rootPart.CFrame.LookVector
	dir = Vector3.new(dir.X, 0, dir.Z)
	if dir.Magnitude < 1e-3 then local lv = rootPart.CFrame.LookVector; dir = Vector3.new(lv.X, 0, lv.Z) end
	if dir.Magnitude < 1e-3 then dir = Vector3.new(0, 0, -1) end
	dir = dir.Unit
	if dashTrack then dashTrack.Priority = Enum.AnimationPriority.Action3; dashTrack.Looped = false; dashTrack:Play(0.05) end
	playOnce("Dash")
	kickFOV(dashFOV, dashTime)
	local t0 = os.clock()
	local conn
	conn = RunService.Heartbeat:Connect(function()
		if isStunned or not rootPart or not rootPart.Parent or (os.clock() - t0) >= dashTime then
			if conn then conn:Disconnect(); conn = nil end
			dashing = false; return
		end
		local vy = rootPart.AssemblyLinearVelocity.Y
		if vy > 0 then vy = 0 end
		rootPart.AssemblyLinearVelocity = Vector3.new(dir.X * dashSpeed, vy, dir.Z * dashSpeed)
		rootPart.AssemblyAngularVelocity = Vector3.zero
	end)
	task.delay(dashTime + 0.3, function()
		if conn then conn:Disconnect(); conn = nil end
		dashing = false
	end)
end

local abilityMouse = player:GetMouse()
abilityMouse.TargetFilter = character
local requestFaceMouse  -- forward-declared; назначается ниже

UserInputService.InputBegan:Connect(function(input, gpe)
	if gpe then return end
	if isStunned then return end

	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		-- УДАР (оба слота)
		if not spawnDone then return end
		if isAttackBusy() then return end
		local now = os.clock()
		if now - lastHit < hitCooldown then return end
		lastHit = now
		do
			local dur = 0.45
			if #hitTracks > 0 then
				local idx = (hitComboIndex % #hitTracks) + 1
				local t = hitTracks[idx]
				if t and t.Length and t.Length > 0 then dur = t.Length end
			end
			setAttackBusy(dur)
		end
		if #hitTracks > 0 then
			hitComboIndex += 1
			local idx = ((hitComboIndex - 1) % #hitTracks) + 1
			local chosen = hitTracks[idx]
			for _, t in ipairs(hitTracks) do
				if t ~= chosen and t.IsPlaying then t:Stop(0.1) end
			end
			chosen.Priority = Enum.AnimationPriority.Action
			chosen:Play(0.1, 6)
		end
		requestFaceMouse()
		playOnce("Hit")
		hitRemote:FireServer()
		if slot == 2 then
			startScreenShake(0.18, 1.4)
		end

	elseif input.KeyCode == keyEnum and HAS_ABILITY then
		-- СПОСОБНОСТЬ E (выстрел)
		if not spawnDone then return end
		if abilityPlaying then return end
		if isAttackBusy() then return end
		local now = os.clock()
		if now - lastAbility < abilityCooldown then return end
		lastAbility = now
		local shotTrack = (isFlyingNow and abilityAirTrack) or abilityTrack
		do
			local dur = 0.6
			if shotTrack and shotTrack.Length and shotTrack.Length > 0 then
				dur = shotTrack.Length
			end
			setAttackBusy(dur)
		end
		local aimPoint
		do
			local cam = workspace.CurrentCamera
			if cam then
				local mp = UserInputService:GetMouseLocation()
				local viewRay = cam:ViewportPointToRay(mp.X, mp.Y)
				local rp = RaycastParams.new()
				rp.FilterType = Enum.RaycastFilterType.Exclude
				rp.FilterDescendantsInstances = { character }
				local res = workspace:Raycast(viewRay.Origin, viewRay.Direction * 5000, rp)
				if res then
					aimPoint = res.Position
				else
					aimPoint = viewRay.Origin + viewRay.Direction * 1000
				end
			end
			if not aimPoint and abilityMouse and abilityMouse.Hit then
				aimPoint = abilityMouse.Hit.Position
			end
			if not aimPoint then
				aimPoint = rootPart.Position + rootPart.CFrame.LookVector * 1000
			end
		end
		remote:FireServer("Ability", aimPoint)
		requestFaceMouse()
		-- ============================================================ --
		-- ЗВУКИ ВЫСТРЕЛА E:
		--   1) СРАЗУ при активации играет звук НАЧАЛА способности
		--      (Sounds.AbilityStart);
		--   2) ОСНОВНОЙ звук выстрела (Sounds.Ability) играет с задержкой
		--      Sounds.AbilityDelay (у киллера 2 = 1.6 секунды после нажатия).
		--      Если задержка не задана (0) — играет сразу, как раньше.
		-- ============================================================ --
		playOnce("AbilityStart")
		if abilitySoundDelay > 0 then
			task.delay(abilitySoundDelay, function() playOnce("Ability") end)
		else
			playOnce("Ability")
		end
		kickFOV(abilityFOV, 0.5, 0.08)
		task.delay(1.6, function() kickFOV(abilityExplodeFOV or 12, 0.5, 0.05) end)
		if shotTrack then
			abilityPlaying = true
			if abilityTrack and abilityTrack ~= shotTrack and abilityTrack.IsPlaying then
				abilityTrack:Stop(0.1)
			end
			if abilityAirTrack and abilityAirTrack ~= shotTrack and abilityAirTrack.IsPlaying then
				abilityAirTrack:Stop(0.1)
			end
			shotTrack.Priority = Enum.AnimationPriority.Action2
			shotTrack.Looped = false
			shotTrack:Play(0.1, 6)
			task.spawn(function()
				local finished = false
				local conn = shotTrack.Stopped:Connect(function() finished = true end)
				local t0 = os.clock()
				repeat task.wait() until finished or (os.clock() - t0) > 15
				if conn then conn:Disconnect() end
				abilityPlaying = false
			end)
		end

	elseif input.KeyCode == dashKeyEnum and HAS_DASH then
		-- РЫВОК Q
		if not spawnDone then return end
		if moveLockCount > 0 then return end
		local now = os.clock()
		if now - lastDash < dashCooldown then return end
		lastDash = now
		doDash()
	end
end)

-- ===== ЗВУКОВАЯ ВОЛНА (Q) — отдельный обработчик (киллер 2) =====
UserInputService.InputBegan:Connect(function(input, gpe)
	if gpe then return end
	if isStunned then return end
	if not HAS_SHOCKWAVE then return end
	if input.KeyCode ~= shockKeyEnum then return end
	if not spawnDone then return end
	if moveLockCount > 0 then return end
	if isFlyingNow then return end
	if isAttackBusy() then return end
	local now = os.clock()
	if now - lastShock < shockCooldown then return end
	lastShock = now

	shockRemote:FireServer()
	kickFOV(shockFOV, 0.55, 0.05)

	requestFaceMouse()
	local sw = shockTrack or abilityTrack
	if sw then
		sw.Priority = Enum.AnimationPriority.Action2
		sw.Looped = false
		sw:Play(0.1, 6)
		local dur = (sw.Length and sw.Length > 0) and sw.Length or 0.6
		setAttackBusy(dur)
	else
		setAttackBusy(0.6)
	end
end)

------------------------------------------------------------------------
-- БЕГ (Shift) со стаминой — оба слота
------------------------------------------------------------------------
local running = false
local function setRun(state)
	if state == running then return end
	if state and isFlyingNow then return end
	running = state
	runRemote:FireServer(state)
end

-- БЛОК (F)
------------------------------------------------------------------------
local blocking = false

local blockCfg     = config:FindFirstChild("Block")
local blockKeyName = (blockCfg and blockCfg:FindFirstChild("Key")) and blockCfg.Key.Value or "F"
local blockSpeedMul = (blockCfg and blockCfg:FindFirstChild("SpeedMultiplier")) and blockCfg.SpeedMultiplier.Value or 0.35
local blockKey = Enum.KeyCode[blockKeyName] or Enum.KeyCode.F

-- ============================================================
-- НОВОЕ: ТРЁХФАЗНАЯ АНИМАЦИЯ БЛОКА (для 2-го киллера и всех будущих).
-- Нажал F: RaiseAnimId (ПОДЪЁМ рук, 1 раз) -> HoldAnimId (УДЕРЖАНИЕ рук
-- на месте, зациклена, пока держишь F). Отпустил F: LowerAnimId
-- (ОПУСКАНИЕ рук, 1 раз). Любая фаза = 0 -> пропускается.
-- Обратная совместимость: если HoldAnimId не задан, удержанием работает
-- старое поле AnimId (то есть текущий киллер 2 ведёт себя как раньше,
-- пока в конфиг не впишут новые ID).
-- blockAnim.gen — счётчик поколений: защищает от быстрых нажатий F
-- (устаревший переход "подъём -> удержание" просто отбрасывается).
-- ============================================================
local blockAnim = { gen = 0 }
do
	local function idOf(fieldName)
		local v = blockCfg and blockCfg:FindFirstChild(fieldName)
		return fixId((v and v.Value) or "")
	end
	local function loadOne(id, looped, label)
		if id == "" then return nil end
		local a = Instance.new("Animation"); a.AnimationId = id
		local ok, tr = pcall(function() return animator:LoadAnimation(a) end)
		if ok and tr then
			tr.Priority = Enum.AnimationPriority.Action2
			tr.Looped = looped
			return tr
		end
		warn("[KillerClient] Не загрузилась анимация блока (" .. label .. ")", id)
		return nil
	end
	local holdId = idOf("HoldAnimId")
	if holdId == "" then holdId = idOf("AnimId") end -- старое поле = удержание
	blockAnim.raise = loadOne(idOf("RaiseAnimId"), false, "подъём рук")
	blockAnim.hold  = loadOne(holdId,              true,  "удержание рук")
	blockAnim.lower = loadOne(idOf("LowerAnimId"), false, "опускание рук")
end

local function setBlock(state)
	if state == blocking then return end
	if state and isFlyingNow then return end
	blocking = state
	blockRemote:FireServer(state)
	blockAnim.gen += 1
	local myGen = blockAnim.gen
	if state then
		humanoid.WalkSpeed = math.max(4, baseWalkSpeed * blockSpeedMul)
		if blockAnim.lower then blockAnim.lower:Stop(0.1) end
		if blockAnim.raise then
			-- фаза 1: подъём рук, затем плавный переход в удержание
			blockAnim.raise:Play(0.1)
			task.spawn(function()
				local tr = blockAnim.raise
				local t0 = os.clock()
				-- ждём фактического старта (Length появляется после загрузки)
				repeat task.wait() until tr.IsPlaying or (os.clock() - t0) > 0.5
				local ln = (tr.Length and tr.Length > 0) and tr.Length or 0.4
				-- запускаем удержание чуть РАНЬШЕ конца подъёма — фазы
				-- перекрываются на время фейда, перехода не видно
				task.wait(math.max(ln - 0.12, 0))
				if blocking and myGen == blockAnim.gen and blockAnim.hold then
					blockAnim.hold:Play(0.15)
				end
			end)
		elseif blockAnim.hold then
			-- подъёма нет — сразу удержание (старое поведение)
			blockAnim.hold:Play(0.1)
		end
	else
		humanoid.WalkSpeed = baseWalkSpeed
		if blockAnim.raise then blockAnim.raise:Stop(0.12) end
		if blockAnim.hold  then blockAnim.hold:Stop(0.12) end
		if blockAnim.lower then
			-- фаза 3: опускание рук (не зациклена — закончится сама)
			blockAnim.lower:Stop(0)
			blockAnim.lower:Play(0.1)
		end
	end
end

UserInputService.InputBegan:Connect(function(input, gpe)
	if gpe then return end
	if isStunned then return end
	if input.KeyCode == Enum.KeyCode.LeftShift or input.KeyCode == Enum.KeyCode.RightShift then
		if not spawnDone then return end
		setRun(true)
	elseif input.KeyCode == blockKey then
		if not spawnDone then return end
		setBlock(true)
	end
end)
UserInputService.InputEnded:Connect(function(input)
	if input.KeyCode == Enum.KeyCode.LeftShift or input.KeyCode == Enum.KeyCode.RightShift then
		setRun(false)
	elseif input.KeyCode == blockKey then
		setBlock(false)
	end
end)

------------------------------------------------------------------------
-- КОЛЕСО ЭМОЦИЙ (B) — оба слота
------------------------------------------------------------------------
local emotesF   = config:FindFirstChild("Emotes")
local emoteOpen = (emotesF and emotesF:FindFirstChild("OpenKey")) and emotesF.OpenKey.Value or "B"
local emoteList = {}
if emotesF then
	local listF = emotesF:FindFirstChild("List")
	if listF then
		for i = 1, 16 do
			local item = listF:FindFirstChild("Emote" .. i)
			if item then
				table.insert(emoteList, {
					index = i,
					name = (item:FindFirstChild("Name") and item.Name.Value) or ("Эмоция " .. i),
					animId = fixId((item:FindFirstChild("AnimId") and item.AnimId.Value) or ""),
				})
			end
		end
	end
end

local emoteGui, wheelOpen = nil, false
local emoteTracks = {}

-- ============================================================ --
-- НОВОЕ: ЭМОЦИЯ ОТМЕНЯЕТСЯ ДВИЖЕНИЕМ ("чтобы убрать — пошевелись").
-- Пока играет эмоция, стоит игроку ПОШЕВЕЛИТЬСЯ (нажать WASD / двинуть
-- стик — любое СВОЁ движение персонажа), анимация эмоции и её музыка
-- сразу убираются. Толчки/knockback от чужих способностей НЕ считаются
-- движением (они не меняют humanoid.MoveDirection), поэтому эмоцию
-- отменяет только намеренное перемещение самого игрока.
--   • track — трек проигрываемой эмоции (Action4);
--   • index — номер эмоции: по нему сервер глушит EmoteMusic
--     (музыка живёт в риге на сервере, поэтому шлём ему сигнал остановки
--      emoteRemote:FireServer(0));
--   • conn  — слушатель Stopped: если эмоция ДОИГРАЛА сама (не зациклена),
--     просто чистим состояние, музыку не трогаем (пусть доиграет как раньше).
-- ============================================================ --
local currentEmote = { track = nil, index = nil, conn = nil }

-- ============================================================ --
-- НОВОЕ: КИЛЛЕР ВО ВРЕМЯ ЭМОЦИИ ВСЕГДА НА ЗЕМЛЕ (анти-подлёт).
-- Часть анимаций эмоций имеет «корневое» движение вверх (root motion) или
-- на миг переводит Humanoid в полёт/прыжок — из-за этого персонаж визуально
-- повисает в воздухе. Чтобы НЕ править анимации вручную (учтены любые
-- анимации), на время эмоции включаем привязку к полу:
--   • при старте лучом вниз находим пол и запоминаем ИСХОДНУЮ высоту рута над
--     ним (emoteGroundOffset) — киллер в этот момент стоит на земле;
--   • каждый кадр повторяем луч и, если рут «всплыл» ВЫШЕ исходной высоты,
--     мягко возвращаем его вниз и гасим положительную вертикальную скорость.
-- Горизонталь (X/Z) не трогаем — толчки/knockback и повороты работают как
-- раньше. Вниз к полу НЕ давим (нормальный присед/склон физика опустит сама).
-- ============================================================ --
local emoteGroundOffset = nil
local emoteGroundConn = nil

local function emoteGroundRaycast()
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character }
	params.IgnoreWater = true
	local origin = rootPart.Position + Vector3.new(0, 3, 0)
	return workspace:Raycast(origin, Vector3.new(0, -300, 0), params)
end

local function stopEmoteGroundLock()
	if emoteGroundConn then
		pcall(function() emoteGroundConn:Disconnect() end)
		emoteGroundConn = nil
	end
	emoteGroundOffset = nil
end

local function startEmoteGroundLock()
	stopEmoteGroundLock()
	-- фиксируем корректную «наземную» высоту рута ПРЯМО СЕЙЧАС (эмоция стартует,
	-- когда киллер стоит на земле неподвижно — движение её отменяет)
	local hit = emoteGroundRaycast()
	if hit then
		emoteGroundOffset = rootPart.Position.Y - hit.Position.Y
	else
		emoteGroundOffset = humanoid.HipHeight + rootPart.Size.Y * 0.5
	end
	if emoteGroundOffset < 0 then emoteGroundOffset = 0 end
	emoteGroundConn = RunService.Heartbeat:Connect(function()
		if not emoteGroundOffset then return end
		if not rootPart or not rootPart.Parent then return end
		local hit2 = emoteGroundRaycast()
		if not hit2 then return end
		local targetY = hit2.Position.Y + emoteGroundOffset
		local cf = rootPart.CFrame
		if cf.Position.Y > targetY + 0.03 then
			rootPart.CFrame = CFrame.new(cf.X, targetY, cf.Z) * (cf - cf.Position)
		end
		local v = rootPart.AssemblyLinearVelocity
		if v.Y > 0 then
			rootPart.AssemblyLinearVelocity = Vector3.new(v.X, 0, v.Z)
		end
	end)
end

local function stopCurrentEmote(fade, stopMusic)
	if not (currentEmote.track or currentEmote.index) then return end
	stopEmoteGroundLock()                  -- снимаем привязку к полу
	if currentEmote.conn then
		pcall(function() currentEmote.conn:Disconnect() end)
		currentEmote.conn = nil
	end
	if currentEmote.track then
		pcall(function() currentEmote.track:Stop(fade or 0.15) end)
	end
	-- сигнал серверу заглушить музыку эмоции (по умолчанию — да)
	if stopMusic ~= false and currentEmote.index then
		pcall(function() emoteRemote:FireServer(0) end)
	end
	currentEmote.track = nil
	currentEmote.index = nil
end

local function playEmote(index, animId)
	stopCurrentEmote(0, false)             -- прежнюю эмоцию убираем без наслоения
	                                       -- (музыку не глушим — новая эмоция её заменит)
	emoteRemote:FireServer(index)          -- сервер включает музыку эмоции
	if not animId or animId == "" then return end
	if not emoteTracks[index] then
		local a = Instance.new("Animation"); a.AnimationId = animId
		local ok, tr = pcall(function() return animator:LoadAnimation(a) end)
		if ok then emoteTracks[index] = tr end
	end
	local tr = emoteTracks[index]
	if not tr then return end
	tr.Priority = Enum.AnimationPriority.Action4
	tr:Play(0.1)
	currentEmote.track = tr
	currentEmote.index = index
	startEmoteGroundLock()                 -- держим киллера на земле весь эмоут
	-- эмоция доиграла сама -> чистим состояние (музыке сигнал НЕ шлём)
	currentEmote.conn = tr.Stopped:Connect(function()
		if currentEmote.conn then
			pcall(function() currentEmote.conn:Disconnect() end)
			currentEmote.conn = nil
		end
		if currentEmote.track == tr then
			currentEmote.track = nil
			currentEmote.index = nil
		end
		stopEmoteGroundLock()               -- эмоция доиграла — снимаем привязку к полу
	end)
end

-- Отмена эмоции движением: как только персонаж реально сдвинулся с места
-- (игрок жмёт клавиши/стик — humanoid.MoveDirection перестаёт быть нулём),
-- убираем текущую эмоцию вместе с музыкой. Пока эмоции нет — почти нулевая
-- нагрузка (мгновенный выход).
RunService.Heartbeat:Connect(function()
	if not currentEmote.track then return end
	if not humanoid or not humanoid.Parent then return end
	if humanoid.MoveDirection.Magnitude > 0.1 then
		stopCurrentEmote(0.15)
	end
end)

local function buildEmoteGui()
	local pg = player:WaitForChild("PlayerGui")
	emoteGui = Instance.new("ScreenGui")
	emoteGui.Name = "KillerEmoteWheel"; emoteGui.ResetOnSpawn = false
	emoteGui.Enabled = false; emoteGui.Parent = pg
	local frame = Instance.new("Frame")
	frame.AnchorPoint = Vector2.new(0.5, 0.5)
	frame.Position = UDim2.fromScale(0.5, 0.5)
	frame.Size = UDim2.fromOffset(260, 60 * math.max(#emoteList, 1) + 10)
	frame.BackgroundColor3 = Color3.fromRGB(20, 20, 24)
	frame.BackgroundTransparency = 0.15; frame.Parent = emoteGui
	Instance.new("UICorner").Parent = frame
	local list = Instance.new("UIListLayout")
	list.Padding = UDim.new(0, 6); list.HorizontalAlignment = Enum.HorizontalAlignment.Center
	list.VerticalAlignment = Enum.VerticalAlignment.Center; list.Parent = frame
	for _, e in ipairs(emoteList) do
		local btn = Instance.new("TextButton")
		btn.Size = UDim2.fromOffset(240, 50)
		btn.BackgroundColor3 = Color3.fromRGB(45, 45, 55)
		btn.TextColor3 = Color3.fromRGB(240, 240, 240)
		btn.Font = Enum.Font.GothamMedium; btn.TextSize = 18
		btn.Text = e.name; btn.Parent = frame
		Instance.new("UICorner").Parent = btn
		btn.MouseButton1Click:Connect(function()
			playEmote(e.index, e.animId)   -- играет эмоцию; отменится движением
			wheelOpen = false; emoteGui.Enabled = false
		end)
	end
end
if #emoteList > 0 then buildEmoteGui() end

UserInputService.InputBegan:Connect(function(input, gpe)
	if gpe then return end
	if isStunned then return end
	if input.KeyCode == (Enum.KeyCode[emoteOpen] or Enum.KeyCode.B) and emoteGui then
		if not spawnDone then return end
		wheelOpen = not wheelOpen
		emoteGui.Enabled = wheelOpen
	end
end)

------------------------------------------------------------------------
-- ТРЯСКА ЭКРАНА (взрыв слота 1, трясёт у всех)
------------------------------------------------------------------------
local SHAKE_NAME = "AbilityCamShake"
local shakeToken = 0
function startScreenShake(duration, magnitude)
	duration = tonumber(duration) or 3
	magnitude = tonumber(magnitude) or 5
	shakeToken += 1
	local myToken = shakeToken
	local startedAt = os.clock()
	pcall(function() RunService:UnbindFromRenderStep(SHAKE_NAME) end)
	RunService:BindToRenderStep(SHAKE_NAME, Enum.RenderPriority.Camera.Value + 1, function()
		if myToken ~= shakeToken then pcall(function() RunService:UnbindFromRenderStep(SHAKE_NAME) end); return end
		local cam = workspace.CurrentCamera
		if not cam then return end
		local elapsed = os.clock() - startedAt
		if elapsed >= duration then pcall(function() RunService:UnbindFromRenderStep(SHAKE_NAME) end); return end
		local k = 1 - (elapsed / duration) * 0.25
		local m = magnitude * k
		local posAmp, rotAmp = m * 0.18, m * 0.6
		local ox = (math.random()-0.5)*2*posAmp
		local oy = (math.random()-0.5)*2*posAmp
		local oz = (math.random()-0.5)*2*posAmp*0.5
		local rx = math.rad((math.random()-0.5)*2*rotAmp)
		local ry = math.rad((math.random()-0.5)*2*rotAmp)
		local rz = math.rad((math.random()-0.5)*2*rotAmp)
		cam.CFrame = cam.CFrame * CFrame.new(ox, oy, oz) * CFrame.Angles(rx, ry, rz)
	end)
end

remote.OnClientEvent:Connect(function(action, p1, p2, p3)
	if action == "PlayAbility" then
		local fromPlayer = p1
		if fromPlayer ~= player then
			local oc = fromPlayer and fromPlayer.Character
			local oh = oc and oc:FindFirstChildOfClass("Humanoid")
			local oa = oh and oh:FindFirstChildOfClass("Animator")
			local orp = oc and oc:FindFirstChild("HumanoidRootPart")
			if oa and animIds.Ability and animIds.Ability ~= "" then
				local a = Instance.new("Animation"); a.AnimationId = animIds.Ability
				local ok, t = pcall(function() return oa:LoadAnimation(a) end)
				if ok and t then t:Play() end
			end
			-- ЗВУКИ ВЫСТРЕЛА У ДРУГИХ ИГРОКОВ: те же тайминги, что у стрелка —
			-- AbilityStart сразу, основной Ability через AbilityDelay.
			playSoundAt(orp, soundIds.AbilityStart)
			if abilitySoundDelay > 0 then
				task.delay(abilitySoundDelay, function()
					playSoundAt(orp, soundIds.Ability)
				end)
			else
				playSoundAt(orp, soundIds.Ability)
			end
		end
	elseif action == "ScreenShake" then
		startScreenShake(p2, p3)

	elseif action == "AbilityExplodeFOV" then
		kickFOV(abilityExplodeFOV or 12, 0.5, 0.05)

	elseif action == "PlayHurt" or action == "PlayDeath" then
		local victimPlayer = p1
		if victimPlayer == player and action == "PlayHurt" then
			kickFOV(hurtFOV, 0.35, 0)
		end

		if action == "PlayDeath" and victimPlayer == player and not deathStarted then
			deathStarted = true
			if onDeathCleanupFly then pcall(onDeathCleanupFly) end
			pcall(lockMovement)
			if walkTrack then pcall(function() walkTrack:Stop(0.1) end) end
			if lowHP.track then pcall(function() lowHP.track:Stop(0.1) end) end
			if lowHP.enterTrack then pcall(function() lowHP.enterTrack:Stop(0.1) end) end
			if idleTrack then pcall(function() idleTrack:Stop(0.1) end) end
			if sounds.Walk then pcall(function() sounds.Walk:Stop() end) end
			if sounds.Idle then pcall(function() sounds.Idle:Stop() end) end
			pcall(function()
				rootPart.AssemblyLinearVelocity = Vector3.zero
				rootPart.AssemblyAngularVelocity = Vector3.zero
				rootPart.Anchored = true
			end)
			pcall(function()
				startScreenShake(2.0, 3)
				local Lighting = game:GetService("Lighting")
				local oldBlur = Lighting:FindFirstChild("KillerDeathBlur")
				if oldBlur then oldBlur:Destroy() end
				local deathBlur = Instance.new("BlurEffect")
				deathBlur.Name = "KillerDeathBlur"
				deathBlur.Size = 0
				deathBlur.Parent = Lighting
				TweenService:Create(deathBlur, TweenInfo.new(1.5, Enum.EasingStyle.Quad), { Size = 24 }):Play()
				local pg = player:FindFirstChildOfClass("PlayerGui")
				if pg then
					local oldGui = pg:FindFirstChild("KillerDeathDim")
					if oldGui then oldGui:Destroy() end
					local dimGui = Instance.new("ScreenGui")
					dimGui.Name = "KillerDeathDim"
					dimGui.ResetOnSpawn = false
					dimGui.IgnoreGuiInset = true
					dimGui.DisplayOrder = 9999
					dimGui.Parent = pg
					local dark = Instance.new("Frame")
					dark.Size = UDim2.fromScale(1, 1)
					dark.BackgroundColor3 = Color3.new(0, 0, 0)
					dark.BackgroundTransparency = 1
					dark.BorderSizePixel = 0
					dark.Parent = dimGui
					TweenService:Create(dark, TweenInfo.new(1.5, Enum.EasingStyle.Quad), { BackgroundTransparency = 0.45 }):Play()
				end
			end)
		end

		local vc = victimPlayer and victimPlayer.Character
		if not vc then return end
		local vh = vc:FindFirstChildOfClass("Humanoid")
		local va = vh and vh:FindFirstChildOfClass("Animator")
		if not va then return end

		local vSlot = vc:GetAttribute("KillerSlot")
		if not vSlot then return end
		local vCfg = cfgRoot:FindFirstChild("Slot" .. vSlot)
		local vAnims = vCfg and vCfg:FindFirstChild("Animations")
		if not vAnims then return end

		local key = (action == "PlayDeath") and "Death" or "Hurt"
		local idVal = vAnims:FindFirstChild(key)
		local id = idVal and fixId(idVal.Value) or ""
		if id == "" then
			if action == "PlayDeath" and victimPlayer == player then
				task.delay(0.6, function()
					pcall(function()
						for _, d in ipairs(character:GetDescendants()) do
							if d:IsA("BasePart") and d.Name ~= "HumanoidRootPart" then
								d.Transparency = 1
							elseif d:IsA("Decal") or d:IsA("Texture") then
								d.Transparency = 1
							end
						end
					end)
					pcall(function() remote:FireServer("DeathFinished") end)
				end)
			end
			return
		end

		local a = Instance.new("Animation"); a.AnimationId = id
		local ok, tr = pcall(function() return va:LoadAnimation(a) end)
		if not ok or not tr then return end

		if action == "PlayDeath" then
			tr.Priority = Enum.AnimationPriority.Action4
			tr.Looped = false
			tr:Play(0.05)
			if victimPlayer == player then
				task.spawn(function()
					local finished = false
					local c = tr.Stopped:Connect(function() finished = true end)
					local total = (tr.Length and tr.Length > 0) and (tr.Length + 0.25) or 5
					local t0 = os.clock()
					repeat task.wait() until finished or (os.clock() - t0) > math.max(total, 1.5)
					if c then c:Disconnect() end
					pcall(function()
						for _, d in ipairs(character:GetDescendants()) do
							if d:IsA("BasePart") and d.Name ~= "HumanoidRootPart" then
								d.Transparency = 1
							elseif d:IsA("Decal") or d:IsA("Texture") then
								d.Transparency = 1
							end
						end
					end)
					pcall(function() remote:FireServer("DeathFinished") end)
				end)
			end
		else
			tr.Priority = Enum.AnimationPriority.Action2
			tr.Looped = false
			tr:Play(0.08, 4)
			tr.Stopped:Connect(function() tr:Destroy() end)
		end
	end
end)

------------------------------------------------------------------------
-- КАМЕРА (OverShoulder). AutoScaleToModel -> подстройка под телосложение.
------------------------------------------------------------------------
local camMode    = camGet("Mode", "OverShoulder")
local autoScale  = camGet("AutoScaleToModel", false)
local otsSens    = camGet("OTSSensitivity", 0.004)
local bobAmp     = camGet("WalkBobAmplitude", 0.35)
local bobFreq    = camGet("WalkBobFrequency", 9)
local camCollide = camGet("CameraCollision", false)

local otsDistance, otsShoulder, otsHeight
if autoScale then
	local mh = character:GetAttribute("ModelHeight") or 6
	otsDistance = mh * camGet("OTSDistanceMul", 1.4)
	otsHeight   = mh * camGet("OTSHeightMul", 0.55)
	otsShoulder = mh * camGet("OTSShoulderMul", 0.4)
else
	otsDistance = camGet("OTSDistance", 8)
	otsShoulder = camGet("OTSShoulder", 1.75)
	otsHeight   = camGet("OTSHeight", 2.5)
end

local camera = workspace.CurrentCamera
local function returnCamera()
	camera.CameraType = Enum.CameraType.Custom
	camera.CameraSubject = humanoid
end

-- ============================================================
-- НОВОЕ: КАМЕРА, ЗАКРЕПЛЁННАЯ НА КОСТИ РИГА (Camera.CameraBone в конфиге).
-- Для 2-го киллера (Speakertitan1.0) камера следует за костью
-- ValveBipedBip01_Head1_6 и при спавне ставится СБОКУ (вид с боку, 3-е лицо).
-- Работает ТОЛЬКО у владельца рига (IS_OWNER) — камеры зрителей не трогаются.
--
-- СОВМЕСТИМО С ШИФТ-ЛОКОМ (Mouse Lock): CameraSubject ОСТАЁТСЯ Humanoid,
-- родная камера Roblox ничем не подменяется. Точка фокуса переносится на
-- кость через Humanoid.CameraOffset (локальные координаты корня) — именно
-- этот механизм родная камера и шифт-лок понимают штатно. Поэтому обычный
-- обзор мышью, включение/выключение шифт-лока, его плечевой сдвиг, фиксация
-- зума, прицеливание E, тряски и FOV-эффекты работают без конфликтов.
-- ВАЖНО: один local-контейнер (таблица) — main chunk близок к лимиту 200
-- регистров Luau, поэтому все поля/функции живут внутри таблицы boneCam.
-- ============================================================
local boneCam = { target = nil, active = false, offset = Vector3.zero }
do
	boneCam.name    = camGet("CameraBone", "")
	boneCam.side    = camGet("CameraSideView", false)
	boneCam.angle   = camGet("CameraSideAngle", 90)
	boneCam.smooth  = camGet("CameraBoneSmoothing", 14)
	boneCam.enabled = IS_OWNER and (camMode == "OverShoulder") and (boneCam.name ~= "")

	-- мировая позиция цели (Bone / Attachment / BasePart — на случай других ригов)
	boneCam.getPos = function()
		local t = boneCam.target
		if not t then return nil end
		local ok, pos = pcall(function()
			if t:IsA("Bone") then
				return t.TransformedWorldCFrame.Position
			elseif t:IsA("Attachment") then
				return t.WorldCFrame.Position
			elseif t:IsA("BasePart") then
				return t.Position
			end
			return nil
		end)
		if ok then return pos end
		return nil
	end
end

if boneCam.enabled then
	task.spawn(function()
		-- ждём кость (риг уже собран сервером, обычно находится мгновенно)
		local target
		for _ = 1, 100 do
			target = character:FindFirstChild(boneCam.name, true)
			if target then break end
			task.wait(0.1)
		end
		if not target then
			warn(("[CustomCharacterClient] Кость камеры '%s' не найдена — оставлена обычная камера"):format(tostring(boneCam.name)))
			return
		end
		boneCam.target = target

		-- вертикальная поправка родной камеры: BaseCamera:GetSubjectPosition
		-- сам приподнимает фокус над корнем (R15: 1.5 стада, иначе 2) —
		-- вычитаем её, чтобы фокус лёг ТОЧНО на кость
		local eyeLift = (humanoid.RigType == Enum.HumanoidRigType.R15)
			and Vector3.new(0, 1.5, 0) or Vector3.new(0, 2, 0)

		boneCam.active = true

		-- слежение за костью каждый кадр через Humanoid.CameraOffset
		-- (со сглаживанием, чтобы резкие анимации головы не трясли камеру;
		-- CameraBoneSmoothing = 0 -> жёстко, без сглаживания)
		RunService.RenderStepped:Connect(function(dt)
			if not (humanoid and humanoid.Parent and rootPart and rootPart.Parent) then return end
			local pos = boneCam.getPos()
			if not pos then return end
			-- переводим мировую позицию кости в ЛОКАЛЬНЫЕ координаты корня —
			-- именно в этой системе координат работает Humanoid.CameraOffset
			local desired = rootPart.CFrame:VectorToObjectSpace(pos - rootPart.Position) - eyeLift
			local sm = tonumber(boneCam.smooth) or 0
			if sm > 0 then
				boneCam.offset = boneCam.offset:Lerp(desired, math.clamp(dt * sm, 0, 1))
			else
				boneCam.offset = desired
			end
			humanoid.CameraOffset = boneCam.offset
		end)

		-- стартовый ВИД СБОКУ: один раз ставим камеру сбоку от киллера
		-- (дальше игрок свободно смотрит как обычно — мышью или с шифт-локом)
		if boneCam.side then
			task.delay(0.2, function()
				if spawnCamActive then return end
				local pos = boneCam.getPos()
				if not (pos and rootPart and rootPart.Parent) then return end
				local sideDir = (rootPart.CFrame * CFrame.Angles(0, math.rad(-(tonumber(boneCam.angle) or 90)), 0)).LookVector
				pcall(function()
					camera.CameraType = Enum.CameraType.Custom
					camera.CFrame = CFrame.lookAt(pos + sideDir * otsDistance + Vector3.new(0, otsHeight * 0.15, 0), pos)
				end)
			end)
		end
	end)
end
-- ============================================================

if camMode == "OverShoulder" then
	humanoid.AutoRotate = true
	if not spawnCamActive then
		camera.CameraType = Enum.CameraType.Custom
		camera.CameraSubject = humanoid -- субъект ВСЕГДА Humanoid: так шифт-лок работает штатно
	end
	pcall(function()
		player.CameraMinZoomDistance = otsDistance
		player.CameraMaxZoomDistance = otsDistance
	end)
	if not camCollide then
		pcall(function() player.CameraMode = Enum.CameraMode.Classic end)
	end

	local baseOffset = Vector3.new(otsShoulder, otsHeight, 0)
	humanoid.CameraOffset = baseOffset

	task.spawn(function()
		for _ = 1, 30 do
			if (not spawnCamActive) and camera.CameraType ~= Enum.CameraType.Custom then
				camera.CameraType = Enum.CameraType.Custom
				camera.CameraSubject = humanoid -- субъект ВСЕГДА Humanoid: так шифт-лок работает штатно
			end
			task.wait(0.1)
		end
	end)

	local bob, bobClock = 0, 0
	local camOff = Vector3.zero
	RunService.RenderStepped:Connect(function(dt)
		if not humanoid or not humanoid.Parent then return end
		if spawnCamActive then return end
		if boneCam.active then return end -- НОВОЕ: в режиме кости CameraOffset ведёт boneCam (кость сама «дышит» анимацией — свой боб не нужен)
		local mag = humanoid.MoveDirection.Magnitude
		local moving = (mag > 0.1) and (moveLockCount == 0) and (humanoid.WalkSpeed > 0)
		bob = bob + ((moving and 1 or 0) - bob) * math.clamp(dt * 3, 0, 1)
		bobClock = bobClock + dt * bobFreq
		local step = math.abs(math.sin(bobClock))
		local bobY = -(step ^ 1.6) * bobAmp * bob
		local bobX = math.sin(bobClock * 0.5) * (bobAmp * 0.55 * walkBobSway) * bob
		local target = Vector3.new(bobX, bobY, 0)
		camOff = camOff:Lerp(target, math.clamp(dt * 9, 0, 1))
		humanoid.CameraOffset = baseOffset + camOff
	end)
else
	returnCamera()
end

------------------------------------------------------------------------
-- ВРЕМЕННЫЙ ПОЛЁТ (ПРОБЕЛ) — только у киллера с Fly.Enabled (2-й киллер)
------------------------------------------------------------------------
local flyCfg = config:FindFirstChild("Fly")
local function flyVal(name, default)
	local v = flyCfg and flyCfg:FindFirstChild(name)
	if v == nil then return default end
	return v.Value
end
local FLY_ENABLED = flyVal("Enabled", false)

local function setupFly()
	local FLY_HEIGHT   = flyVal("Height", 25)
	local FLY_MAXSTA   = flyVal("MaxStamina", 100)
	local FLY_DRAIN    = flyVal("Drain", 16)
	local FLY_REGEN    = flyVal("Regen", 10)
	local FLY_GROUND   = flyVal("GroundDelay", 2.0)
	local FLY_RISE     = flyVal("RiseSpeed", 40)
	local FLY_LANDTIME = flyVal("LandTime", 1.5)

	local FLY_SPEED      = flyVal("FlySpeed", 0)
	local FLY_ACCEL      = flyVal("Accel", 6)
	local FLY_DECEL      = flyVal("Decel", 9)
	local FLY_TURNSPEED  = flyVal("TurnSpeed", 6)
	local FLY_BANK       = math.rad(flyVal("BankAngle", 0))
	local FLY_PITCH      = math.rad(flyVal("PitchAngle", 0))
	local FLY_TILTSMOOTH = flyVal("TiltSmooth", 7)
	local FLY_LEAN_FWD   = math.rad(flyVal("LeanForward", 0.34))

	local FLY_TAKEOFF_A = fixId(flyVal("TakeoffAnim", ""))
	local FLY_FLY_A     = fixId(flyVal("FlyAnim", ""))
	local FLY_LAND_A    = fixId(flyVal("LandAnim", ""))
	local FLY_TAKEOFF_S = fixId(flyVal("TakeoffSound", ""))
	local FLY_FLY_S     = fixId(flyVal("FlySound", ""))
	local FLY_LAND_S    = fixId(flyVal("LandSound", ""))

	local function loadAnimId(id, looped, priority)
		if not id or id == "" then return nil end
		local a = Instance.new("Animation"); a.AnimationId = id
		local ok, tr = pcall(function() return animator:LoadAnimation(a) end)
		if ok and tr then
			tr.Looped = looped and true or false
			if priority then tr.Priority = priority end
			return tr
		end
		return nil
	end
	local takeoffTrack = loadAnimId(FLY_TAKEOFF_A, false, Enum.AnimationPriority.Action3)
	local flyTrack     = loadAnimId(FLY_FLY_A, true,  Enum.AnimationPriority.Action2)
	local landTrack    = loadAnimId(FLY_LAND_A, false, Enum.AnimationPriority.Action3)

	local function makeFlySound(id, looped)
		if not id or id == "" then return nil end
		local snd = Instance.new("Sound")
		snd.SoundId = id; snd.Looped = looped and true or false
		configureSound(snd); snd.Parent = rootPart
		return snd
	end
	local takeoffSnd = makeFlySound(FLY_TAKEOFF_S, false)
	local flySnd     = makeFlySound(FLY_FLY_S, true)
	local landSnd    = makeFlySound(FLY_LAND_S, false)

	local flyStamina = FLY_MAXSTA
	local flyState   = "ground"   -- ground | takeoff | flying | landing
	local landReadyAt = 0

	local flyAtt, flyLV
	local function makeFlyMover()
		flyAtt = Instance.new("Attachment"); flyAtt.Name = "FlyAtt"; flyAtt.Parent = rootPart
		flyLV = Instance.new("LinearVelocity")
		flyLV.Name = "FlyLV"
		flyLV.Attachment0 = flyAtt
		flyLV.RelativeTo = Enum.ActuatorRelativeTo.World
		flyLV.MaxForce = 0
		flyLV.VectorVelocity = Vector3.zero
		flyLV.Parent = rootPart
	end
	makeFlyMover()

	local function clearVertical()
		local v = rootPart.AssemblyLinearVelocity
		rootPart.AssemblyLinearVelocity = Vector3.new(v.X, 0, v.Z)
	end

	local function setFlyStates(on)
		if on then
			humanoid.PlatformStand = true
			flyLV.MaxForce = math.huge
			flyLV.VectorVelocity = Vector3.zero
		else
			flyLV.MaxForce = 0
			flyLV.VectorVelocity = Vector3.zero
			humanoid.PlatformStand = false
		end
		pcall(function() humanoid:SetStateEnabled(Enum.HumanoidStateType.Ragdoll, not on) end)
	end

	local flyCleaned = false
	local function forceFlyCleanup()
		if flyCleaned then return end
		flyCleaned = true
		isFlyingNow = false
		pcall(function() if flyLV then flyLV.MaxForce = 0; flyLV.VectorVelocity = Vector3.zero end end)
		pcall(function() if humanoid then humanoid.PlatformStand = false end end)
		pcall(function() flyRemote:FireServer("SetFlying", false) end)
		pcall(function() flyRemote:FireServer("FlyFX", false) end)
		if flySnd then pcall(function() flySnd:Stop() end) end
		if flyTrack then pcall(function() flyTrack:Stop(0.1) end) end
		if flyHoldFOV ~= 0 then pcall(function() releaseFOV(0.25, 0, 0.25) end) end
		while moveLockCount > 0 do unlockMovement() end
	end
	humanoid.Died:Connect(forceFlyCleanup)
	onDeathCleanupFly = forceFlyCleanup
	rootPart.AncestryChanged:Connect(function(_, parent)
		if parent == nil then forceFlyCleanup() end
	end)

	local function doLanding(impactFromAir)
		if flyState == "landing" or flyState == "ground" then return end
		flyState = "landing"
		isFlyingNow = false
		flyRemote:FireServer("SetFlying", false)
		flyRemote:FireServer("FlyFX", false)
		if flySnd then flySnd:Stop() end
		if flyTrack then flyTrack:Stop(0.1) end
		flyRemote:FireServer("LandImpact", rootPart.Position)
		if landSnd then landSnd.TimePosition = 0; landSnd:Play() end
		if landTrack then landTrack:Play(0.1) end
		releaseFOV(flyLandFOVTime, flyLandFOV, flyLandFOVTime)
		setFlyStates(false)
		clearVertical()
		lockMovement()
		task.delay(FLY_LANDTIME, function()
			if not humanoid or not humanoid.Parent or humanoid.Health <= 0 then return end
			unlockMovement()
			flyState = "ground"
			landReadyAt = os.clock() + FLY_LANDTIME
		end)
	end

	local function startFly()
		if flyState ~= "ground" then return end
		if os.clock() < landReadyAt then return end
		if flyStamina <= 1 then return end
		flyState = "takeoff"
		flyRemote:FireServer("FlyFX", true)
		if takeoffSnd then takeoffSnd.TimePosition = 0; takeoffSnd:Play() end
		if takeoffTrack then takeoffTrack:Play(0.1) end
		do
			local takeoffAmount = (flyFOV ~= 0) and flyFOV or flyHoldFOV
			if takeoffAmount ~= 0 then
				springFOV(takeoffAmount, math.min(flyFOVInTime, FLY_GROUND))
			end
		end
		lockMovement()
		task.delay(FLY_GROUND, function()
			if flyState ~= "takeoff" then return end
			if not humanoid or not humanoid.Parent or humanoid.Health <= 0 then
				forceFlyCleanup(); flyState = "ground"; return
			end
			unlockMovement()
			flyState = "flying"
			setFlyStates(true)
			isFlyingNow = true
			-- ============================================================ --
			-- НОВОЕ (по ТЗ): при переходе в полёт МГНОВЕННО глушим звук шагов
			-- и переводим локомоцию в idle — шаги в воздухе не звучат.
			-- (Основная защита — в цикле Heartbeat, это мгновенная страховка.)
			-- ============================================================ --
			if sounds.Walk then pcall(function() sounds.Walk:Stop() end) end
			setLoco("idle")
			flyRemote:FireServer("SetFlying", true)
			if flyHoldFOV ~= 0 then
				holdFOV(flyHoldFOV, flyFOVInTime)
			end
			if flySnd then flySnd.TimePosition = 0; flySnd:Play() end
			if flyTrack then flyTrack:Play(0.2) end
		end)
	end

	UserInputService.InputBegan:Connect(function(input, gpe)
		if gpe then return end
		if isStunned then return end
		if input.KeyCode ~= Enum.KeyCode.Space then return end
		if not spawnDone then return end
		if flyState == "ground" then
			startFly()
		elseif flyState == "flying" then
			doLanding(false)
		end
	end)

	local baseY = nil
	local flyVelSmooth = Vector3.zero
	local bankRoll  = 0
	local bankPitch = 0
	local leanFwd   = 0
	local flyYaw    = nil
	RunService.Heartbeat:Connect(function(dt)
		if not rootPart or not rootPart.Parent then return end
		if flyState == "flying" and (not humanoid or humanoid.Health <= 0) then
			forceFlyCleanup()
			flyState = "ground"
			return
		end

		if flyState == "flying" then
			if baseY == nil then
				baseY = rootPart.Position.Y
			end
			if flyYaw == nil then
				local _, y0 = rootPart.CFrame:ToOrientation()
				flyYaw = y0
			end
			local targetY = baseY + FLY_HEIGHT
			local curY = rootPart.Position.Y

			local diff = targetY - curY
			local desiredVY
			if math.abs(diff) > 0.15 then
				desiredVY = math.clamp(diff * 6, -FLY_RISE, FLY_RISE)
			else
				desiredVY = 0
			end

			local cam = workspace.CurrentCamera
			local moveX, moveZ = 0, 0
			if UserInputService:IsKeyDown(Enum.KeyCode.W) then moveZ -= 1 end
			if UserInputService:IsKeyDown(Enum.KeyCode.S) then moveZ += 1 end
			if UserInputService:IsKeyDown(Enum.KeyCode.A) then moveX -= 1 end
			if UserInputService:IsKeyDown(Enum.KeyCode.D) then moveX += 1 end
			if isStunned then moveX, moveZ = 0, 0 end
			local targetHVel = Vector3.zero
			local moveDir = Vector3.zero
			if (moveX ~= 0 or moveZ ~= 0) and cam then
				local flySpeed = FLY_SPEED
				if flySpeed <= 0 then
					flySpeed = humanoid.WalkSpeed
					if flySpeed == nil or flySpeed <= 0 then flySpeed = baseWalkSpeed end
					if flySpeed <= 0 then flySpeed = 16 end
				end
				local look = cam.CFrame.LookVector
				look = Vector3.new(look.X, 0, look.Z)
				if look.Magnitude < 1e-3 then look = rootPart.CFrame.LookVector end
				look = look.Unit
				local right = Vector3.new(look.Z, 0, -look.X)
				local dir = (look * -moveZ) + (right * moveX)
				if dir.Magnitude > 1e-3 then
					moveDir = dir.Unit
					targetHVel = moveDir * flySpeed
				end
			end

			local prevVel = flyVelSmooth
			local rate = (targetHVel.Magnitude > 0.01) and FLY_ACCEL or FLY_DECEL
			local a = math.clamp(dt * rate, 0, 1)
			flyVelSmooth = flyVelSmooth + (targetHVel - flyVelSmooth) * a
			if flyVelSmooth.Magnitude < 0.12 then flyVelSmooth = Vector3.zero end
			local hVel = flyVelSmooth

			flyLV.VectorVelocity = Vector3.new(hVel.X, desiredVY, hVel.Z)
			rootPart.AssemblyAngularVelocity = Vector3.zero

			local heading = (hVel.Magnitude > 0.5) and hVel.Unit or moveDir
			if heading.Magnitude > 1e-3 then
				local targetYaw = math.atan2(-heading.X, -heading.Z)
				local dyaw = (targetYaw - flyYaw + math.pi) % (2 * math.pi) - math.pi
				local ty = math.clamp(dt * FLY_TURNSPEED, 0, 1)
				flyYaw = flyYaw + dyaw * ty
			end

			local accelVec = (dt > 0) and ((flyVelSmooth - prevVel) / dt) or Vector3.zero
			local fwd  = Vector3.new(-math.sin(flyYaw), 0, -math.cos(flyYaw))
			local rgt  = Vector3.new(fwd.Z, 0, -fwd.X)
			local lateralAcc = accelVec.X * rgt.X + accelVec.Z * rgt.Z
			local forwardAcc = accelVec.X * fwd.X + accelVec.Z * fwd.Z

			local NORM = 60
			local targetRoll  = math.clamp(-lateralAcc / NORM, -1, 1) * FLY_BANK
			local targetPitch = math.clamp(-forwardAcc / NORM, -1, 1) * FLY_PITCH
			local ts = math.clamp(dt * FLY_TILTSMOOTH, 0, 1)
			bankRoll  = bankRoll  + (targetRoll  - bankRoll)  * ts
			bankPitch = bankPitch + (targetPitch - bankPitch) * ts
			leanFwd = leanFwd + (FLY_LEAN_FWD - leanFwd) * ts

			rootPart.CFrame = CFrame.new(rootPart.CFrame.Position)
				* CFrame.Angles(0, flyYaw, 0)
				* CFrame.Angles(-leanFwd + bankPitch, 0, bankRoll)

			flyStamina = math.max(0, flyStamina - FLY_DRAIN * dt)
			if flyStamina <= 0 then
				doLanding(true)
			end
		else
			baseY = nil
			flyYaw = nil
			isFlyingNow = false
			flyVelSmooth = Vector3.zero
			bankRoll = 0
			bankPitch = 0
			leanFwd = 0
			if flyLV then flyLV.VectorVelocity = Vector3.zero end
			if flyState == "ground" then
				flyStamina = math.min(FLY_MAXSTA, flyStamina + FLY_REGEN * dt)
			end
		end
	end)
end
if FLY_ENABLED then
	setupFly()
end

------------------------------------------------------------------------
-- НАКЛОНЫ В СТОРОНЫ ПРИ ХОДЬБЕ + ПОВОРОТ К МЫШКЕ ПРИ УДАРЕ/ВЫСТРЕЛЕ
------------------------------------------------------------------------
local turnMouse = abilityMouse or player:GetMouse()

local function getAimPoint()
	if turnMouse and turnMouse.Hit then return turnMouse.Hit.Position end
	local cam = workspace.CurrentCamera
	if cam then return cam.CFrame.Position + cam.CFrame.LookVector * 500 end
	return rootPart.Position + rootPart.CFrame.LookVector * 500
end

local function aimYaw()
	local p = getAimPoint()
	local d = Vector3.new(p.X - rootPart.Position.X, 0, p.Z - rootPart.Position.Z)
	if d.Magnitude < 1e-3 then return nil end
	d = d.Unit
	return math.atan2(-d.X, -d.Z)
end

local faceMouseUntil = 0
local FACE_MOUSE_TIME = 0.30
function requestFaceMouse()
	faceMouseUntil = os.clock() + FACE_MOUSE_TIME
end

local leanRoll = 0

local rootJoint
local rootC0Base
local function ensureRootJoint()
	if rootJoint and rootJoint.Parent then return rootJoint end
	local lower = character:FindFirstChild("LowerTorso")
	local holder = lower or rootPart
	local j = holder and holder:FindFirstChild("RootJoint")
	if not j then
		for _, d in ipairs(character:GetDescendants()) do
			if d:IsA("Motor6D") and d.Part0 == rootPart then j = d; break end
		end
	end
	if j and j:IsA("Motor6D") then
		rootJoint = j
		rootC0Base = j.C0
	end
	return rootJoint
end
ensureRootJoint()
character.DescendantAdded:Connect(function(d)
	if (not rootJoint or not rootJoint.Parent) and d:IsA("Motor6D") and d.Name == "RootJoint" then
		ensureRootJoint()
	end
end)

RunService.RenderStepped:Connect(function(dt)
	if not spawnDone then return end
	if not humanoid or not humanoid.Parent or not rootPart or not rootPart.Parent then return end
	if spawnCamActive then return end

	if isFlyingNow then
		leanRoll = 0
		if rootJoint and rootC0Base then rootJoint.C0 = rootC0Base end
		return
	end

	if os.clock() < faceMouseUntil then
		local yaw = aimYaw()
		if yaw then
			local cur = rootPart.CFrame
			local _, curYaw = cur:ToOrientation()
			local diff = (yaw - curYaw + math.pi) % (2 * math.pi) - math.pi
			local a = math.clamp(dt * 16, 0, 1)
			local newYaw = curYaw + diff * a
			rootPart.CFrame = CFrame.new(cur.Position) * CFrame.Angles(0, newYaw, 0)
		end
	end

	local targetRoll = 0
	if leanEnabled and moveLockCount == 0 then
		local md = humanoid.MoveDirection
		if md.Magnitude > 0.1 then
			local cam = workspace.CurrentCamera
			local right
			if cam then
				local rv = cam.CFrame.RightVector
				right = Vector3.new(rv.X, 0, rv.Z)
			end
			if not right or right.Magnitude < 1e-3 then
				local look = rootPart.CFrame.LookVector
				look = Vector3.new(look.X, 0, look.Z)
				right = Vector3.new(look.Z, 0, -look.X)
			end
			if right.Magnitude > 1e-3 then
				right = right.Unit
				local side = md.X * right.X + md.Z * right.Z
				side = math.clamp(side, -1, 1)
				local ang = math.rad(leanAngle)
				targetRoll = -side * ang
				if leanInvert then targetRoll = -targetRoll end
			end
		end
	end
	local follow = 1 - math.exp(-math.max(leanSpeed, 0.01) * dt)
	leanRoll = leanRoll + (targetRoll - leanRoll) * follow

	if leanEnabled then
		if not (rootJoint and rootJoint.Parent and rootC0Base) then ensureRootJoint() end
		if rootJoint and rootC0Base then
			rootJoint.C0 = CFrame.Angles(0, 0, leanRoll) * rootC0Base
		end
	end
end)

------------------------------------------------------------------------
-- ФИДБЕК ПОПАДАНИЯ (хит-маркер)
------------------------------------------------------------------------
do
	local hitGui
	local function ensureHitGui()
		if hitGui and hitGui.Parent then return hitGui end
		local pg = player:WaitForChild("PlayerGui")
		hitGui = Instance.new("ScreenGui")
		hitGui.Name = "KillerHitMarker"
		hitGui.ResetOnSpawn = false
		hitGui.IgnoreGuiInset = true
		hitGui.Parent = pg
		return hitGui
	end

	local function showHitMarker()
		local gui = ensureHitGui()
		local holder = Instance.new("Frame")
		holder.AnchorPoint = Vector2.new(0.5, 0.5)
		holder.Position = UDim2.fromScale(0.5, 0.5)
		holder.Size = UDim2.fromOffset(26, 26)
		holder.BackgroundTransparency = 1
		holder.Parent = gui
		local function bar(rot)
			local b = Instance.new("Frame")
			b.AnchorPoint = Vector2.new(0.5, 0.5)
			b.Position = UDim2.fromScale(0.5, 0.5)
			b.Size = UDim2.fromOffset(12, 3)
			b.BorderSizePixel = 0
			b.BackgroundColor3 = Color3.fromRGB(255, 70, 70)
			b.Rotation = rot
			b.Parent = holder
			TweenService:Create(b, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{ BackgroundTransparency = 1 }):Play()
		end
		bar(45); bar(-45)
		Debris:AddItem(holder, 0.25)
		local hid = soundIds.Hit
		if hid and hid ~= "" then
			local s = Instance.new("Sound")
			s.SoundId = hid; s.Volume = 0.4; s.PlaybackSpeed = 1.6
			s.Parent = workspace.CurrentCamera or rootPart
			s:Play(); Debris:AddItem(s, 1)
		end
	end

	hitRemote.OnClientEvent:Connect(function(action)
		if action == "HitConfirmed" then
			showHitMarker()
		end
	end)
end

------------------------------------------------------------------------
-- СТАН (StunStart / StunEnd) — клиентский эффект у ОГЛУШЁННОГО
------------------------------------------------------------------------
do
	local Lighting = game:GetService("Lighting")
	local STUN_BLUR_NAME = "KillerStunBlur"
	local stunToken   = 0
	local stunBlur    = nil
	local stunSound   = nil
	local stunShakeRunning = false

	local function endStun()
		stunToken += 1
		if not isStunned then return end
		isStunned = false
		stunShakeRunning = false
		shakeToken += 1
		pcall(function() RunService:UnbindFromRenderStep(SHAKE_NAME) end)
		pcall(unlockMovement)
		if stunBlur then
			pcall(function()
				TweenService:Create(stunBlur, TweenInfo.new(0.3), { Size = 0 }):Play()
			end)
			local b = stunBlur; stunBlur = nil
			task.delay(0.35, function() if b then b:Destroy() end end)
		end
		if stunSound then
			pcall(function() stunSound:Stop() end)
			local s = stunSound; stunSound = nil
			task.delay(0.1, function() if s then s:Destroy() end end)
		end
	end

	local function startStun(duration, soundId, soundVolume, blurSize, shakeMag)
		duration   = tonumber(duration) or 10
		blurSize   = tonumber(blurSize) or 18
		shakeMag   = tonumber(shakeMag) or 4
		soundVolume = tonumber(soundVolume) or 6

		stunToken += 1
		local myToken = stunToken
		isStunned = true

		pcall(lockMovement)
		pcall(function() if running then setRun(false) end end)
		pcall(function() if blocking then setBlock(false) end end)

		local existing = Lighting:FindFirstChild(STUN_BLUR_NAME)
		if existing then existing:Destroy() end
		stunBlur = Instance.new("BlurEffect")
		stunBlur.Name = STUN_BLUR_NAME
		stunBlur.Size = 0
		stunBlur.Parent = Lighting
		pcall(function()
			TweenService:Create(stunBlur, TweenInfo.new(0.25), { Size = blurSize }):Play()
		end)

		local sid = fixId(soundId)
		if sid ~= "" then
			stunSound = Instance.new("Sound")
			stunSound.Name = "KillerStunSound"
			stunSound.SoundId = sid
			stunSound.Volume = soundVolume
			stunSound.Looped = false
			stunSound.Parent = workspace.CurrentCamera or rootPart
			stunSound:Play()
		end

		stunShakeRunning = true
		task.spawn(function()
			while stunShakeRunning and myToken == stunToken do
				startScreenShake(0.5, shakeMag)
				task.wait(0.45)
			end
		end)

		task.delay(duration, function()
			if myToken == stunToken then endStun() end
		end)
	end

	stunRemote.OnClientEvent:Connect(function(action, p1, p2, p3, p4, p5)
		if action == "StunStart" then
			startStun(p1, p2, p3, p4, p5)
		elseif action == "StunEnd" then
			endStun()
		end
	end)
end

print(("[KillerClient] online (slot %d, mode %s, autoCam=%s)."):format(slot, MODE, tostring(autoScale)))