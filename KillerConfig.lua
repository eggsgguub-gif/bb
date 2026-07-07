--[[
================================================================================
  KillerConfig (ModuleScript)  ->  ReplicatedStorage, имя "KillerConfig"
================================================================================
  ЕДИНЫЙ ИСТОЧНИК КОНФИГА ОБОИХ КИЛЛЕРОВ.
  Раньше таблица KILLERS жила прямо в серверном скрипте. Теперь и сервер
  (SecondKillerBuilder), и клиент (CustomCharacterClient) получают её через
  require(этот модуль). Сервер по-прежнему публикует конфиг в
  ReplicatedStorage.CustomCharacterConfig (publishSlotConfig), поэтому чтение
  конфига на клиенте НЕ ломается. Добавляешь новый параметр киллера -- правишь
  ТОЛЬКО здесь (и, если параметр нужен клиенту, одну строку публикации на сервере).
--------------------------------------------------------------------------------
  НОВОЕ В ЭТОЙ ВЕРСИИ (геймплей; все старые значения/ID сохранены как были):
   • HealthRegen  — реген здоровья ВНЕ боя (после Delay секунд без урона).
   • HitDelay     — задержка хитбокса удара после начала анимации (раньше была
                    жёстко зашита в сервере: 1.0с у слота 2). Теперь настраивается.
   • Shockwave.Delay — задержка появления волны Q после нажатия (было жёстко 1.0с).
   • Fly.LandKnockback — сила отталкивания врагов при приземлении киллера 2.
   • Camera.ShockFOV / Camera.AbilityExplodeFOV — импульсы камеры (раньше были
     только дефолтами на клиенте: 14 и 12). Значения по умолчанию не изменились.
================================================================================
]]

local M = {}

-- Точка спавна для "чистого" киллера (слот 2). Слот 1 спавнится по своим координатам.
-- Сколько слотов киллеров может занять игра (1..N)
M.MAX_KILLER_SLOTS = 3  -- <<< увеличивай до 3,4,5... если добавишь KILLERS[3], KILLERS[4] и т.д.

local SPAWN_POSITION_CLEAN = Vector3.new(1286.557, 125.283, -6.903)
M.SPAWN_POSITION_CLEAN = SPAWN_POSITION_CLEAN

-- ============================================================ --
-- НАСТРОЙКИ БОТА-КИЛЛЕРА (временный спавн: клавиша 1 + клик по полу).
-- Читают: KillerBotServer (сервер) и KillerBotSpawnClient (клиент).
-- ============================================================ --
M.BOT = {
	SpawnKey     = "One",  -- <<< клавиша активации режима спавна (Enum.KeyCode)
	Slot         = 3,      -- <<< из какого слота брать модель/статы бота (если шаблон слота не собран — авто-фолбэк на 2, потом 1)
	MaxBots      = 5,      -- <<< максимум живых ботов одновременно
	SpawnCooldown = 1.0,   -- <<< пауза между спавнами одним игроком (сек)
	HealthBar    = true,   -- <<< показывать полоску здоровья над ботом
}

M.KILLERS = {
	-- ============================================================ --
	-- ДОБАВЛЕНИЕ НОВЫХ КИЛЛЕРОВ:
	--   Просто копируй блок [2] и делай [3], [4], [5]... сколько хочешь.
	--   ВАЖНО: ниже есть настройка MAX_KILLER_SLOTS — поставь туда нужное число.
	-- ============================================================ --

	-- ============================================================ --
	-- СЛОТ 1 — ПОЯВЛЯЮЩИЙСЯ КИЛЛЕР (полный набор эффектов)
	-- ============================================================ --
	[1] = {
		Mode = "Spawning",   -- <<< режим слота: "Spawning" = с появлением/дымом/кат-сценой

		-- Источник --------------------------------------------------
		CharacterId  = 0,                  -- 0 = брать из ServerStorage; иначе Asset ID
		SourceName   = "SecondKillerSource",
		BodyPartName = "KillerModel2",
		BodyMeshId   = "rbxassetid://112977247406409",

		-- Физика ----------------------------------------------------
		CollisionMode = "Mesh",
		WalkSpeed     = 16,
		JumpPower     = 50,
		MaxHealth     = 2000,
		HRPWidth      = 1.4,
		LockMovementDuringSpawn = true,

		-- Стамина / бег (Shift) ------------------------------------
		MaxStamina   = 100,
		StaminaRegen = 12,
		StaminaDrain = 18,
		RunSpeed     = 59,

		-- Удар (ЛКМ) ------------------------------------------------
		HitDamage   = 150,
		-- УВЕЛИЧЕНЫ ХИТБОКСЫ: модели киллеров крупные, их рут-парты далеко
		-- друг от друга, поэтому со старым range/box (6) удары не доставали.
		-- Теперь зона удара шире и длиннее — киллеры достают друг друга.
		HitRange    = 12,
		HitboxSize  = Vector3.new(12, 10, 12),
		HitCooldown = 2.80,

		-- Точка спавна (root) ---------------------------------------
		Spawn = {
			UsePosition     = true,
			Position        = Vector3.new(116.457, 51.969, 99.089),
			HideDuringSpawn = true,
			InvisibleUntil  = 15.65,
			RevealTime      = 15.98,
		},

		-- Дым на риге -----------------------------------------------
		SpawnSmoke = {
			KeepEnabled = true, Duration = 0,
			FadeAfterSpawn = true, FadeDelay = 0.3, FadeTime = 2.0,
		},
		-- Дым BlackBlock в Workspace --------------------------------
		BlackBlockSmoke = {
			PartName = "BlackBlock1", Size = 40, Duration = 35,
			FadeOut = true, FadeTime = 1.5,
		},

		-- Анимации --------------------------------------------------
		Animations = {
			Idle    = 107055411985784,
			Walk    = 100144990719665,
			Hit     = 76279436400340,
			Spawn   = 93193621541873,   -- <<< ID анимации ПОЯВЛЕНИЯ (0 = без появления)
			Ability = 130119960242363,
			Dash    = 82882659116377,
			Hurt    = 0,   -- <<< ВПИШИ ID анимации ПОЛУЧЕНИЯ УРОНА киллера 1 (играет когда по нему бьют; 0 = без анимации)
			Death   = 0,   -- <<< ВПИШИ ID анимации СМЕРТИ киллера 1 (играет при смерти; 0 = без анимации)
			VoiceAnim = 0,   -- <<< ВПИШИ ID анимации ГОЛОВЫ киллера 1: играет ПО КРУГУ, пока звучит реплика (Sounds.Voice); 0 = без анимации.
			--     ВАЖНО: анимацию делай ТОЛЬКО с ключевыми кадрами головы/шеи — тогда двигается лишь голова.
			-- эмоции для слота 1 заданы ниже в Emotes (если нужны)
		},

		-- Звуки -----------------------------------------------------
		Sounds = {
			Idle = 108937806059797, Walk = 121898786114609, Hit = 125100774069396,
			Spawn = 122360397412217, Ability = 123149544596183, Dash = 86075847538556,
			Explosion = 109737968662823,
			Damage = 0,   -- <<< ВПИШИ ID звука ПОЛУЧЕНИЯ УРОНА киллера 1 (свой, 0 = без звука)
			DeathMusic = 0, DeathMusicVolume = 5,   -- <<< ВПИШИ ID МУЗЫКИ СМЕРТИ киллера 1 (заглушает обычную музыку при смерти; 0 = без музыки)
			Music = 75406050601188, MusicVolume = 3,
			Voice = 127016030372072, VoiceVolume = 6, VoiceMinDelay = 8, VoiceMaxDelay = 22,
			Volume = 5, MinDistance = 280, MaxDistance = 360,
		},

		-- Способность E (шар) ---------------------------------------
		AbilityEnabled = true,   -- <<< есть ли выстрел E у этого киллера
		DashEnabled    = true,   -- <<< есть ли рывок Q у этого киллера
		Ability = {
			Key = "E", Cooldown = 6, Damage = 30, Range = 150, FireDelay = 1.9,
			Color = Color3.fromRGB(255, 150, 40),  -- цвет шара/взрыва (оранжевый)
			ProjectileSpeed = 130, ProjectileSize = 34, ProjectileLife = 10, BlastRadius = 100,
			ShakeDuration = 3, ShakeMagnitude = 6,
			ShakeRadius = 250,   -- <<< радиус тряски экрана при взрыве шара (студы). Кто дальше — не трясёт
			DebrisCount = 27, DebrisMinSize = 0, DebrisMaxSize = 0, DebrisSpeed = 190,
			DebrisLife = 2.6, DebrisDensity = 1.35, DebrisEmberChance = 0.4,
			-- ОБЛОМКИ ФИЗИЧНЫ: не проваливаются под землю, лежат на полу.
			DebrisCollide = true,    -- <<< обломки сталкиваются с миром
			DebrisSettleLife = 6.0,  -- <<< сколько обломки живут на земле перед исчезновением
		},
		Dash = { Key = "Q", Cooldown = 15, Speed = 160, Time = 2 },

		-- ПОЛЁТ (ПРОБЕЛ) — у этого киллера ОТКЛЮЧЁН -----------------
		Fly = {
			Enabled = false,
			Height = 25, MaxStamina = 100, Drain = 16, Regen = 10,
			GroundDelay = 2.0, RiseSpeed = 40, LandTime = 1.50,
			LandRadius = 14, LandDamage = 120,
			TakeoffAnim = 0, TakeoffSound = 0, FlyAnim = 0, FlySound = 0,
			LandAnim = 0, LandSound = 0,
		},

		-- АНИМАЦИЯ БЛОКА (F) -----------------------------------------
		Block = {
			Key   = "F",
			AnimId = 0,   -- <<< ВПИШИ ID анимации блока для этого киллера (0 = без анимации)
			-- ТРЁХФАЗНЫЙ БЛОК (НОВОЕ): подъём -> удержание (loop) -> опускание.
			-- 0 = фаза пропускается; HoldAnimId = 0 -> удержанием работает AnimId.
			RaiseAnimId = 0,  -- <<< ID анимации ПОДЪЁМА рук (играет 1 раз при нажатии F)
			HoldAnimId  = 0,  -- <<< ID анимации УДЕРЖАНИЯ рук (крутится по кругу, пока держишь F)
			LowerAnimId = 0,  -- <<< ID анимации ОПУСКАНИЯ рук (играет 1 раз при отпускании F)
			DamageMultiplier = 0.2,  -- 0.2 = -80% урона пока держишь F
			SpeedMultiplier  = 0.35, -- замедление ходьбы при блоке
		},

		-- Эмоции (если нужны и слоту 1) ------------------------------
		Emotes = {
			OpenKey = "B",
			List = {
				{ Name = "Эмоция 1", AnimId = 0, MusicId = 0, MusicVolume = 4 },
				{ Name = "Эмоция 2", AnimId = 0, MusicId = 0, MusicVolume = 4 },
				{ Name = "Эмоция 3", AnimId = 0, MusicId = 0, MusicVolume = 4 },
				{ Name = "Эмоция 4", AnimId = 0, MusicId = 0, MusicVolume = 4 },
			},
		},

		Lean = { Enabled = true, Angle = 12, Speed = 8, Invert = false },

		-- Камера (фиксированные значения, как в SecondKillerBuilder) -
		Camera = {
			Mode = "OverShoulder",
			AutoScaleToModel = false,   -- слот 1 использует фикс. значения ниже
			OTSDistance = 70, OTSShoulder = 30, OTSHeight = 35, OTSSensitivity = 0.004,
			WalkBobAmplitude = 2.6, WalkBobFrequency = 4.5, WalkBobSway = 1.0,
			DashFOV = 26, AbilityFOV = 18,
			FlyFOV = 0,    -- <<< импульс FOV при взлёте (у этого киллера полёт отключён)
			HurtFOV = 8,   -- <<< небольшой скачок FOV при получении урона; 0 = без эффекта
			FollowOffset = Vector3.new(0, 0, 0), Smoothness = 1, LookHeight = 0,
			FixedPosition = Vector3.new(23.192, 62.362, 158.724),
			LookAtCharacter = true, HoldTime = 0, ReturnToPlayer = false,
			CameraCollision = false, MinCollisionDist = 1.0,
			Keyframes = {
				{ time = 0.0, offset = Vector3.new(0, 6, 14), look = Vector3.new(0, 2, 0) },
				{ time = 2.0, offset = Vector3.new(5, 3, 8),  look = Vector3.new(0, 2, 0) },
				{ time = 4.0, offset = Vector3.new(0, 3, 10), look = Vector3.new(0, 2, 0) },
			},
		},
	},

	-- ============================================================ --
	-- СЛОТ 2 — ЧИСТЫЙ КИЛЛЕР (без появления/дыма/невидимости/кат-сцены)
	--          >>> ВПИШИ ИМЕНА СВОЕЙ МОДЕЛИ В ПОЛЯ-ЗАГЛУШКИ <<<
	-- ============================================================ --
	[2] = {
		Mode = "Clean",   -- <<< режим слота: "Clean" = ЧИСТЫЙ ЛИСТ (мгновенный спавн)

		-- Источник --------------------------------------------------
		CharacterId  = 0,
		SourceName   = "Speakertitan1.0",     -- <<< имя Model в ServerStorage
		BodyPartName = "lolfk",       -- <<< имя skinned-mesh части
		BodyMeshId   = "rbxassetid://85300434801858",        -- <<< mesh ID 2-й модели (0 = не менять)

		-- Физика ----------------------------------------------------
		CollisionMode = "Mesh",
		WalkSpeed     = 16,
		JumpPower     = 50,
		MaxHealth     = 2000,
		HRPWidth      = 1.4,
		LockMovementDuringSpawn = false,

		-- Стамина / бег (Shift) ------------------------------------
		MaxStamina   = 100,
		StaminaRegen = 12,
		StaminaDrain = 18,
		RunSpeed     = 59,

		-- Удар (ЛКМ) ------------------------------------------------
		HitDamage   = 150,
		-- УВЕЛИЧЕНЫ ХИТБОКСЫ: модели киллеров крупные, их рут-парты далеко
		-- друг от друга, поэтому со старым range/box (6) удары не доставали.
		-- Теперь зона удара шире и длиннее — киллеры достают друг друга.
		HitRange    = 12,
		HitboxSize  = Vector3.new(12, 10, 12),
		HitCooldown = 2.80,

		-- Появление ОТКЛЮЧЕНО (чистый лист) -------------------------
		Spawn = {
			UsePosition     = false,
			Position        = SPAWN_POSITION_CLEAN,
			HideDuringSpawn = false,   -- НЕ прятать тело
			InvisibleUntil  = 0,
			RevealTime      = 0,
		},
		SpawnSmoke      = { KeepEnabled = false },   -- дыма нет
		BlackBlockSmoke = { PartName = "", Size = 0, Duration = 0, FadeOut = false, FadeTime = 0 },

		-- Анимации -------------------------------------------------
		Animations = {
			Idle    = 97509777217218,   -- <<< ID анимации стояния 2-й модели
			Walk    = 140721869761124,   -- <<< ID анимации ходьбы 2-й модели
			Hit     = 99458707842590,   -- <<< ID анимации удара (опц.)
			Hit2    = 130244187166225,                -- <<< ВПИШИ ID ВТОРОЙ анимации удара (чередуется с Hit). 0 = только Hit
			Spawn   = 121256111848701,   -- <<< ID анимации ПОЯВЛЕНИЯ (0 = без появления). Играет при спавне + блокирует движение на её время
			Ability = 108067568804904,   -- способности E нет
			AbilityAir = 70869688871540,   -- <<< ID ОТДЕЛЬНОЙ анимации выстрела E В ПОЛЁТЕ (0 = использовать обычную Ability)
			Dash    = 121166403246873,   -- рывка Q нет
			Hurt    = 106635757188233,   -- <<< ВПИШИ ID анимации ПОЛУЧЕНИЯ УРОНА киллера 2 (играет когда по нему бьют; 0 = без анимации)
			Death   = 112109468648508,   -- <<< ВПИШИ ID анимации СМЕРТИ киллера 2 (играет при смерти; 0 = без анимации)
			VoiceAnim = 104104945320653,   -- <<< ВПИШИ ID анимации ГОЛОВЫ киллера 2: играет ПО КРУГУ, пока звучит реплика (Sounds.Voice); 0 = без анимации.
			--     ВАЖНО: анимацию делай ТОЛЬКО с ключевыми кадрами головы/шеи — тогда двигается лишь голова.
			WalkLow = 0,   -- <<< ВПИШИ ID анимации ДВИЖЕНИЯ при низком HP (<=30%). 0 = останется обычная Walk (замедление/огонь всё равно работают)
			NearDeath = 0,   -- <<< ВПИШИ СВОЙ ID анимации "на грани смерти" (играет 1 раз при HP <= 30%)
		},

		Sounds = {
			Idle = 0,
			Walk  = 79440990779643,
			Walk2 = 140393187466706,              -- <<< ВПИШИ ID ВТОРОГО звука шагов (чередуется с Walk; 0 = только Walk)
			RunStepSpeed = 1.5,     -- <<< во сколько раз ускоряются звуки шагов при беге (1 = не ускорять)
			Hit = 92041081825600,
			Spawn = 98502666586530,
			Ability = 134496253765501,
			AbilityDelay = 1.6,     -- <<< звук выстрела (Ability) играет через 1.6 сек после нажатия E
			AbilityStart = 85509746184447,       -- <<< ВПИШИ ID звука НАЧАЛА способности (играет СРАЗУ при активации E; 0 = без звука)
			Dash = 127518540202548, Explosion = 90122911492007,
			Damage = 92041081825600,
			DeathMusic = 127224092076034, DeathMusicVolume = 5,
			Music = 77442884109619, MusicVolume = 12,
			LowHealthMusic = 0, LowHealthMusicVolume = 12,   -- <<< ВПИШИ ID музыки при HP <= 30% (0 = музыку НЕ менять). Своя громкость (по умолчанию = MusicVolume)
			Voice = 77953795843984, VoiceVolume = 6, VoiceMinDelay = 8, VoiceMaxDelay = 22,
			Volume = 5, MinDistance = 320, MaxDistance = 400,
		},

		-- Выстрел E ВКЛЮЧЁН (но слабее и красного цвета), рывок Q ОТКЛЮЧЁН.
		AbilityEnabled = true,    -- <<< выстрел есть
		DashEnabled    = false,   -- <<< рывка НЕТ
		Ability = {
			Key = "E", Cooldown = 8, Damage = 14, Range = 150, FireDelay = 1.6,  -- <<< выстрел через 1 сек ПОСЛЕ начала анимации
			Color = Color3.fromRGB(220, 30, 30),  -- КРАСНЫЙ шар/взрыв
			ProjectileSpeed = 110, ProjectileSize = 22, ProjectileLife = 8, BlastRadius = 55,
			ShakeDuration = 1.5, ShakeMagnitude = 3,
			ShakeRadius = 190,   -- <<< радиус тряски экрана при взрыве шара (студы). Кто дальше — не трясёт
			-- РАЗРЫВ ЕСТЬ, но СЛАБЕЕ, чем у 1-го киллера: меньше обломков,
			-- меньше скорость разлёта, короче радиус. Тоже физичные (лежат на полу).
			DebrisCount = 10, DebrisMinSize = 0, DebrisMaxSize = 0, DebrisSpeed = 90,
			DebrisLife = 2.6, DebrisDensity = 1.35, DebrisEmberChance = 0.4,
			DebrisCollide = true,
			DebrisSettleLife = 4.0,
		},
		Dash = { Key = "Q", Cooldown = 15, Speed = 160, Time = 2 },

		-- ===== НОВАЯ СПОСОБНОСТЬ: ЗВУКОВАЯ ВОЛНА (Q) — только 2-й киллер ===== --
		-- Вокруг киллера резко расширяется кольцо-парт (волна 360 град.), которую
		-- ВИДЯТ ВСЕ игроки. Всем в радиусе наносится урон. Кнопка Q, кд 10 секунд.
		-- ВАЖНО: у этого киллера DashEnabled = false, поэтому Q свободна под волну.
		ShockwaveEnabled = true,   -- <<< включить звуковую волну на Q
		Shockwave = {
			Key        = "Q",      -- кнопка способности
			Cooldown   = 10,       -- <<< кулдаун (секунды), как в ТЗ
			Damage     = 40,       -- урон всем в радиусе волны
			Radius     = 60,       -- <<< КОНЕЧНЫЙ радиус волны (студы). Резко больше тела киллера
			RingHeight = 14,       -- высота кольца-волны (студы)
			Thickness  = 4,        -- толщина стенки кольца (студы)
			ExpandTime = 0.45,     -- <<< за сколько секунд кольцо РЕЗКО расширяется
			Color = Color3.fromRGB(255, 255, 255),  -- цвет волны (белый)
			SoundId    = 127518540202548,  -- <<< ID звука волны (0 = без звука)
			SoundVolume = 15,
			ShakeDuration  = 0.5,  -- тряска экрана у всех при волне
			ShakeMagnitude = 5,
			-- ОТТАЛКИВАНИЕ (knockback) тех, кого задела волна Q (надёжный толчок
			-- мувером на несколько кадров — работает и по крупным/тяжёлым целям):
			KnockbackForce = 65,  -- <<< сила горизонтального толчка (студ/с). Больше = дальше летит
			KnockbackUp    = 0.0,  -- <<< подброса вверх НЕТ (толчок строго горизонтальный)
			KnockbackTime  = 0.40, -- <<< сколько секунд держится толчок (дольше = дальше отлёт)
			AnimId     = 101806345243790,  -- отдельный взмах ДЛЯ ВОЛНЫ (Hit2, не совпадает с Ability E)
		},

		-- ===== СТАН ОТ СЕРИИ ПОПАДАНИЙ (только 2-й киллер) ===== --
		-- Если киллер 10 раз попадает по ОДНОМУ врагу в течение окна Window секунд
		-- (попадания любым источником: удар ЛКМ, выстрел E, приземление, волна Q),
		-- на врага накладывается СТАН: размытый/мутный экран + звук, полная блокировка
		-- ЛЮБЫХ действий и движения на Duration секунд, постоянная тряска экрана у
		-- оглушённого всё это время. Пока враг в стане, ВЕСЬ урон по нему усилен
		-- DamageMultiplier (1.10 = +10%). Считается для каждой пары киллер->враг.
		StunEnabled = true,        -- <<< включить стан от серии попаданий
		Stun = {
			HitsToStun     = 10,     -- <<< сколько попаданий подряд накладывает стан
			Window         = 300,    -- <<< окно набора попаданий (секунды). 300 = 5 минут
			Duration       = 10,     -- <<< длительность стана (секунды)
			DamageMultiplier = 1.10, -- <<< множитель ВСЕГО урона по оглушённому (1.10 = +10%)
			SoundId        = 127518540202548,      -- <<< ВПИШИ ID звука стана (играет у оглушённого; 0 = без звука)
			SoundVolume    = 6,
			BlurSize       = 18,     -- сила размытия экрана у оглушённого
			ShakeMagnitude = 4,      -- сила постоянной тряски экрана в стане
		},

		-- ===== НИЗКОЕ ЗДОРОВЬЕ (HP <= 30%) — эффекты повреждения 2-го киллера ===== --
		-- При падении HP до порога: своя анимация движения (Animations.WalkLow),
		-- замедление бега/ходьбы, ОДНОРАЗОВОЕ отпадение детали на пол, огонь на
		-- аттачментах. При восстановлении HP выше порога — огонь ГАСНЕТ, скорость и
		-- анимация возвращаются (упавшая деталь остаётся лежать до конца жизни).
		LowHealth = {
			Threshold       = 0.30,                    -- <<< доля HP для включения (0.30 = 30%)
			SpeedMultiplier = 0.8,                     -- <<< замедление бега/ходьбы (0.8 = -20%)
			DamageMultiplier = 0.7,                    -- <<< урон киллера при низком HP (0.7 = -30%)
			DropPartName    = "Shoulder_Speaker_R_30", -- <<< имя кости/детали в модели Speakertitan1.0
			-- ВАЖНО: Shoulder_Speaker_R_30 — это КОСТЬ (Bone) скин-меша, её геометрию
			-- физически оторвать нельзя. Чтобы деталь РЕАЛЬНО падала, положи в
			-- ServerStorage модель/парт "отвалившегося динамика" и впиши её имя сюда:
			DropTemplateName = "",                     -- <<< имя Model/Part в ServerStorage (клон падает на месте кости). Пусто = серый куб-заглушка
			DropSize        = 3,                        -- <<< размер куба-заглушки, если DropTemplateName пуст (студы)
			DropLifetime    = 20,                      -- <<< сколько деталь лежит на полу, сек
			ParticleAttachments = {                    -- <<< аттачменты, чьи партиклы (Fire/FireLight/Smoke) включаются при низком HP
				Attachment42 = true,
				Attachment43 = true,
			},
		},

		-- ===== ОСТАТОЧНЫЙ ОГОНЬ ПОСЛЕ ВЗРЫВА ШАРА (E) ===== --
		-- После детонации шара клонируется ServerStorage.Fire45 (Model -> Part
		-- "Fire56" -> партиклы Fire566/FireLight546/Smoke546), ставится на землю в
		-- точке взрыва, масштабируется ПРОПОРЦИОНАЛЬНО размеру шара, держится
		-- HoldTime секунд и ПЛАВНО гаснет за FadeTime.
		ExplosionFire = {
			ModelName   = "Fire45",  -- <<< имя Model в ServerStorage
			ScaleMul    = 10,       -- <<< РАЗМЕР ОГНЯ. Прямой множитель: 1 = как в модели, 2 = вдвое, 3 = втрое и т.д.
			RefBallSize = 22,        -- <<< размер шара (Ability.ProjectileSize), при котором пропорция = 1.0
			MinScale    = 0.5,       -- <<< нижняя граница пропорциональной части
			MaxScale    = 10,       -- <<< верхняя граница пропорциональной части (ScaleMul применяется СВЕРХ неё)
			HoldTime    = 5,       -- <<< держим партиклы, сек ("пару секунд")
			FadeTime    = 1.5,       -- <<< плавное затухание, сек
		},

		-- ПОЛЁТ (ПРОБЕЛ) — у 2-го киллера ВКЛЮЧЁН. Впиши свои ID (0 = нет).
		Fly = {
			Enabled       = true,
			Height        = 45,    -- <<< на сколько студов поднимается над точкой взлёта
			MaxStamina    = 190,   -- <<< запас выносливости полёта
			Drain         = 16,    -- <<< расход выносливости в секунду в полёте
			Regen         = 10,    -- <<< восстановление в секунду на земле
			GroundDelay   = 1.5,   -- <<< секунд на полу перед взлётом (ТЗ = 2с)
			RiseSpeed     = 69,    -- скорость набора высоты (студ/с)
			LandTime      = 1.50,  -- <<< приземление: стоп движения + кд на новый взлёт
			LandRadius    = 14,    -- <<< радиус урона при приземлении
			LandDamage    = 120,   -- <<< урон тем, кто под ногами

			-- ===== СКОРОСТЬ И ИНЕРЦИЯ ПОЛЁТА (НОВОЕ) =====
			FlySpeed      = 60,    -- <<< ГОРИЗОНТАЛЬНАЯ скорость полёта (студ/с). Отдельно от ходьбы.
			Accel         = 6,     -- <<< отзывчивость разгона (меньше = тяжелее/инертнее)
			Decel         = 9,     -- <<< отзывчивость торможения/остановки (меньше = дольше катится)
			TurnSpeed     = 6,     -- <<< скорость доворота тела по курсу (меньше = шире вираж)

			-- ===== ПЛАВНЫЕ НАКЛОНЫ В ВИРАЖАХ (НОВОЕ, как у джетпака) =====
			BankAngle     = 25,    -- <<< макс. крен (град) при резком развороте
			LeanForward   = 0,    -- наклон вперёд в полёте (градусы); 0 = выключить (увеличен — кринит сильно вперёд)
			PitchAngle    = 15,    -- <<< макс. наклон носом вперёд/назад при разгоне/торможении
			TiltSmooth    = 7,     -- <<< плавность нарастания/спада наклонов (меньше = ленивее)

			TakeoffAnim   = 133546578745076, TakeoffSound = 113059211224073,   -- <<< ID анимации/звука ВЗЛЁТА
			FlyAnim       = 110391669006669, FlySound = 118985980828363,       -- <<< ID анимации/звука ПОЛЁТА (луп)
			LandAnim      = 100009379049572, LandSound = 78942806829634,      -- <<< ID анимации/звука ПРИЗЕМЛЕНИЯ
		},

		-- АНИМАЦИЯ БЛОКА (F) -----------------------------------------
		Block = {
			Key   = "F",
			AnimId = 139874117265916,   -- <<< ВПИШИ ID анимации блока для этого киллера (0 = без анимации)
			-- ===== ТРЁХФАЗНАЯ АНИМАЦИЯ БЛОКА (НОВОЕ) =====
			-- Фазы: RaiseAnimId (ПОДЪЁМ рук, НЕ зацикленная) ->
			--       HoldAnimId  (УДЕРЖАНИЕ рук на месте, зацикленная) ->
			--       LowerAnimId (ОПУСКАНИЕ рук при отпускании F, НЕ зацикленная).
			-- 0 = фаза пропускается. Если HoldAnimId = 0 — удержанием работает
			-- старый AnimId выше (полная обратная совместимость).
			RaiseAnimId = 97836921862078,  -- <<< ID анимации ПОДЪЁМА рук (играет 1 раз при нажатии F)
			HoldAnimId  = 130550778696665 ,  -- <<< ID анимации УДЕРЖАНИЯ рук (крутится по кругу, пока держишь F)
			LowerAnimId = 76195343034051 ,  -- <<< ID анимации ОПУСКАНИЯ рук (играет 1 раз при отпускании F)
			DamageMultiplier = 0.2,  -- 0.2 = -80% урона пока держишь F
			SpeedMultiplier  = 0.35, -- замедление ходьбы при блоке
		},

		-- Колесо эмоций (B) ----------------------------------------
		Emotes = {
			OpenKey = "B",
			List = {
				{ Name = "Эмоция 1", AnimId = 107449200596598, MusicId = 0, MusicVolume = 4 },   -- <<< свои ID
				{ Name = "Эмоция 2", AnimId = 129391356009885, MusicId = 0, MusicVolume = 4 },
				{ Name = "Эмоция 3", AnimId = 83802350818269, MusicId = 0, MusicVolume = 4 },
				{ Name = "Эмоция 4", AnimId = 100366906913709, MusicId = 0, MusicVolume = 4 },
				{ Name = "Эмоция 5", AnimId = 138225467320149, MusicId = 0, MusicVolume = 4 },
			},
		},

		Lean = { Enabled = true, Angle = 12, Speed = 8, Invert = false },

		-- Камера АВТО-ПОД ТЕЛОСЛОЖЕНИЕ (как в killerspawn) ----------
		Camera = {
			Mode = "OverShoulder",
			AutoScaleToModel = true,   -- <<< камера подстраивается под рост меша
			OTSDistanceMul = 1.4,      -- дистанция = рост * коэф (меньше -> ближе)
			OTSHeightMul   = 0.55,     -- высота   = рост * коэф (меньше -> ниже)
			OTSShoulderMul = 0.4,      -- плечо    = рост * коэф
			OTSSensitivity = 0.004,
			CameraCollision = true, MinCollisionDist = 1.0,
			WalkBobAmplitude = 2.6, WalkBobFrequency = 4.5, WalkBobSway = 1.0,
			DashFOV = 0, AbilityFOV = 18,   -- <<< импульс FOV при выстреле E (как у 1-го киллера)
			FlyFOV = 26,                    -- <<< импульс FOV при взлёте (пробел); 0 = без эффекта
			-- ===== ОТДАЛЕНИЕ КАМЕРЫ В ПОЛЁТЕ (НОВОЕ) =====
			FlyHoldFOV     = 22,            -- <<< НА СКОЛЬКО камера ОТДАЛЯЕТСЯ и ДЕРЖИТСЯ весь полёт (0 = выключить удержание)
			FlyFOVInTime   = 0.5,           -- <<< за сколько секунд плавно отдаляется при взлёте
			FlyLandFOV     = 14,            -- <<< РЕЗКИЙ СКАЧОК FOV в момент приземления (overshoot)
			FlyLandFOVTime = 0.30,          -- <<< время возврата скачка после приземления
			HurtFOV = 8,                    -- <<< небольшой скачок FOV при получении урона; 0 = без эффекта
			-- ===== КАМЕРА НА КОСТИ РИГА (НОВОЕ) =====
			-- Камера владельца закрепляется за костью меша Speakertitan1.0 и при
			-- спавне ставится СБОКУ (вид с боку, 3-е лицо). СОВМЕСТИМО С ШИФТ-ЛОКОМ:
			-- смотреть можно и как обычно, и с шифт-локом — без конфликтов. Вращение
			-- мышью, фиксация зума и все FOV-эффекты выше работают как раньше.
			CameraBone = "ValveBipedBip01_Head1_6", -- <<< имя кости; "" = обычная камера (как было)
			CameraSideView = true,                  -- <<< true = при спавне камера встаёт сбоку от киллера
			CameraSideAngle = 90,                   -- <<< 90 = справа, -90 = слева, 180 = спереди, 0 = сзади
			CameraBoneSmoothing = 14,               -- <<< сглаживание слежения за костью (0 = жёстко, без сглаживания)
			FollowOffset = Vector3.new(0, 0, 0), Smoothness = 1, LookHeight = 0,
			FixedPosition = Vector3.new(0, 0, 0),
			LookAtCharacter = true, HoldTime = 0, ReturnToPlayer = false,
			Keyframes = {},
		},
	},

	-- ============================================================ --
	-- СЛОТ 3 — ПОКА ПУСТОЙ (без способностей). Заполни модель/анимации позже,
	--          затем подними MAX_KILLER_SLOTS до 3, чтобы он стал активным.
	-- ============================================================ --
	[3] = {
		Mode = "Clean",

		-- Источник (ВПИШИ свою модель) ------------------------------
		CharacterId  = 0,
		SourceName   = "ВПИШИ_ИМЯ_МОДЕЛИ3",
		BodyPartName = "ВПИШИ_ИМЯ_ТЕЛА3",
		BodyMeshId   = "rbxassetid://0",

		CollisionMode = "Mesh",
		WalkSpeed     = 16,
		JumpPower     = 50,
		MaxHealth     = 2000,
		HRPWidth      = 1.4,
		LockMovementDuringSpawn = false,

		MaxStamina   = 100,
		StaminaRegen = 12,
		StaminaDrain = 18,
		RunSpeed     = 59,

		HitDamage   = 150,
		-- УВЕЛИЧЕНЫ ХИТБОКСЫ: модели киллеров крупные, их рут-парты далеко
		-- друг от друга, поэтому со старым range/box (6) удары не доставали.
		-- Теперь зона удара шире и длиннее — киллеры достают друг друга.
		HitRange    = 12,
		HitboxSize  = Vector3.new(12, 10, 12),
		HitCooldown = 2.80,

		-- ===== ИИ БОТА (когда этот киллер заспавнен КАК БОТ) ===== --
		Bot = {
			AggroRange     = 220,  -- <<< радиус обнаружения цели (студы)
			LeashRange     = 380,  -- <<< дальше этого от цели — бросает погоню и возвращается бродить
			HitDelay       = 0.45, -- <<< задержка хитбокса после начала анимации удара (сек)
			WanderRadius   = 60,   -- <<< радиус брожения вокруг точки спавна, когда цели нет
			WanderInterval = 4.0,  -- <<< как часто выбирает новую точку брожения (сек)
			RunWhileChase  = true, -- <<< бежать (RunSpeed) в погоне, ходить при брожении
			RepathTime     = 0.6,  -- <<< как часто пересчитывать путь к цели (сек)
			ViewAngle      = 150,  -- <<< угол обзора (градусы): не видит за спиной
			ViewRange      = 200,  -- <<< дальность зрения (студы); стены загораживают
			HearRange      = 70,   -- <<< радиус слуха: бегущих слышит без прямой видимости
			ReactionMin    = 0.25, -- <<< мин. задержка реакции при обнаружении цели (сек)
			ReactionMax    = 0.7,  -- <<< макс. задержка реакции (сек)
			MemoryTime     = 1.6,  -- <<< сколько секунд "помнит" цель, потеряв её из виду
			TurnSpeed      = 220,  -- <<< скорость поворота корпуса (град/сек) — плавные довороты без телепортов
			UseAbilities   = true, -- <<< бот САМ анализирует ситуацию и применяет E/Q/блок/полёт слота
			FlyCooldown    = 14,   -- <<< кулдаун прыжка-полёта бота (сек)
		},

		Spawn = {
			UsePosition     = false,
			Position        = SPAWN_POSITION_CLEAN,
			HideDuringSpawn = false,
			InvisibleUntil  = 0,
			RevealTime      = 0,
		},
		SpawnSmoke      = { KeepEnabled = false },
		BlackBlockSmoke = { PartName = "", Size = 0, Duration = 0, FadeOut = false, FadeTime = 0 },

		Animations = {
			Idle = 0, Walk = 0, Hit = 0, Spawn = 0, Ability = 0, Dash = 0,   -- Spawn = ID анимации появления (0 = без появления)
			Hurt = 0,    -- <<< ID анимации ПОЛУЧЕНИЯ УРОНА киллера 3 (играет когда по нему бьют; 0 = без анимации)
			Death = 0,   -- <<< ID анимации СМЕРТИ киллера 3 (играет при смерти; 0 = без анимации)
			VoiceAnim = 0,   -- <<< ВПИШИ ID анимации ГОЛОВЫ киллера 3: играет ПО КРУГУ, пока звучит реплика (Sounds.Voice); 0 = без анимации
		},
		Sounds = {
			Idle = 0, Walk = 0, Hit = 0,
			Spawn = 0, Ability = 0, Dash = 0, Explosion = 0,
			Damage = 0,   -- <<< ID звука получения урона киллера 3 (свой, 0 = без звука)
			DeathMusic = 0, DeathMusicVolume = 5,   -- <<< ID МУЗЫКИ СМЕРТИ киллера 3 (заглушает обычную музыку при смерти; 0 = без музыки)
			Music = 0, MusicVolume = 3,
			Voice = 0, VoiceVolume = 6, VoiceMinDelay = 8, VoiceMaxDelay = 22,
			Volume = 5, MinDistance = 280, MaxDistance = 360,
		},

		-- БЕЗ способностей пока (решим позже) -----------------------
		AbilityEnabled = false,
		DashEnabled    = false,
		Ability = {
			Key = "E", Cooldown = 6, Damage = 0, Range = 150, FireDelay = 1.0,
			Color = Color3.fromRGB(255, 255, 255),
			ProjectileSpeed = 100, ProjectileSize = 20, ProjectileLife = 6, BlastRadius = 40,
			ShakeDuration = 0, ShakeMagnitude = 0,
			ShakeRadius = 150,   -- <<< радиус тряски экрана при взрыве шара (студы)
			DebrisCount = 0, DebrisMinSize = 0, DebrisMaxSize = 0, DebrisSpeed = 0,
			DebrisLife = 2, DebrisDensity = 1, DebrisEmberChance = 0,
		},
		Dash = { Key = "Q", Cooldown = 15, Speed = 160, Time = 2 },

		-- ПОЛЁТ (ПРОБЕЛ) — у этого киллера ОТКЛЮЧЁН -----------------
		Fly = {
			Enabled = false,
			Height = 25, MaxStamina = 100, Drain = 16, Regen = 10,
			GroundDelay = 2.0, RiseSpeed = 40, LandTime = 1.50,
			LandRadius = 14, LandDamage = 120,
			TakeoffAnim = 0, TakeoffSound = 0, FlyAnim = 0, FlySound = 0,
			LandAnim = 0, LandSound = 0,
		},

		Block = {
			Key   = "F",
			AnimId = 0,
			-- ТРЁХФАЗНЫЙ БЛОК (НОВОЕ): подъём -> удержание (loop) -> опускание.
			-- 0 = фаза пропускается; HoldAnimId = 0 -> удержанием работает AnimId.
			RaiseAnimId = 0,  -- <<< ID анимации ПОДЪЁМА рук (играет 1 раз при нажатии F)
			HoldAnimId  = 0,  -- <<< ID анимации УДЕРЖАНИЯ рук (крутится по кругу, пока держишь F)
			LowerAnimId = 0,  -- <<< ID анимации ОПУСКАНИЯ рук (играет 1 раз при отпускании F)
			DamageMultiplier = 0.2,
			SpeedMultiplier  = 0.35,
		},

		Emotes = {
			OpenKey = "B",
			List = {
				{ Name = "Эмоция 1", AnimId = 0, MusicId = 0, MusicVolume = 4 },
				{ Name = "Эмоция 2", AnimId = 0, MusicId = 0, MusicVolume = 4 },
				{ Name = "Эмоция 3", AnimId = 0, MusicId = 0, MusicVolume = 4 },
				{ Name = "Эмоция 4", AnimId = 0, MusicId = 0, MusicVolume = 4 },
			},
		},

		Lean = { Enabled = true, Angle = 12, Speed = 8, Invert = false },

		Camera = {
			Mode = "OverShoulder",
			AutoScaleToModel = true,
			OTSDistanceMul = 1.4, OTSHeightMul = 0.55, OTSShoulderMul = 0.4,
			OTSSensitivity = 0.004,
			CameraCollision = true, MinCollisionDist = 1.0,
			WalkBobAmplitude = 2.6, WalkBobFrequency = 4.5, WalkBobSway = 1.0,
			DashFOV = 0, AbilityFOV = 0,
			FlyFOV = 0,    -- <<< импульс FOV при взлёте (пробел); 0 = без эффекта
			HurtFOV = 0,   -- <<< небольшой скачок FOV при получении урона; 0 = без эффекта
			FollowOffset = Vector3.new(0, 0, 0), Smoothness = 1, LookHeight = 0,
			FixedPosition = Vector3.new(0, 0, 0),
			LookAtCharacter = true, HoldTime = 0, ReturnToPlayer = false,
			Keyframes = {},
		},
	},
}

local function deepFreeze(t)
	for _, v in pairs(t) do
		if type(v) == "table" and not table.isfrozen(v) then deepFreeze(v) end
	end
	return table.freeze(t)
end
return deepFreeze(M)