--!nonstrict
-- Class database part (M2): the 3D world. PVInstance > BasePart / Model, Workspace, Camera, Terrain, attachments,
-- joints and constraints, lights, decals, meshes, effects, Lighting and its post effects, sounds, prompts and
-- click detectors, humanoids, animation, tools and accessories. Called by Classes.build.
return function(C, D, Enum)
	local class, En, RGB = C.class, C.En, C.RGB
	local V2, V3, CF = C.V2, C.V3, C.CF
	local ABSTRACT = { abstract = true }
	local SERVICE = { service = true }
	local NOTCREATABLE = { notCreatable = true }

	---------------------------------------------------------------- PVInstance / parts
	class("PVInstance", "Instance", ABSTRACT, {}, { "GetPivot", "PivotTo" }, {})

	class("BasePart", "PVInstance", ABSTRACT, {
		Anchored = { "boolean", false },
		AssemblyAngularVelocity = { "Vector3", V3(0, 0, 0) },
		AssemblyCenterOfMass = { "Vector3", nil, true },
		AssemblyLinearVelocity = { "Vector3", V3(0, 0, 0) },
		AssemblyMass = { "number", nil, true },
		AssemblyRootPart = { "Instance:BasePart", nil, true },
		AudioCanCollide = { "boolean", true },
		BackSurface = En("SurfaceType", "Smooth"),
		BottomSurface = En("SurfaceType"),
		BrickColor = { "BrickColor" },
		CFrame = { "CFrame", CF() },
		CanCollide = { "boolean", true },
		CanQuery = { "boolean", true },
		CanTouch = { "boolean", true },
		CastShadow = { "boolean", true },
		CenterOfMass = { "Vector3", nil, true },
		CollisionGroup = { "string", "Default" },
		Color = { "Color3", RGB(163, 162, 165) },
		CurrentPhysicalProperties = { "PhysicalProperties", nil, true },
		CustomPhysicalProperties = { "PhysicalProperties" },
		EnableFluidForces = { "boolean", true },
		ExtentsCFrame = { "CFrame", nil, true },
		ExtentsSize = { "Vector3", nil, true },
		FrontSurface = En("SurfaceType", "Smooth"),
		LeftSurface = En("SurfaceType", "Smooth"),
		LocalTransparencyModifier = { "number", 0 },
		Locked = { "boolean", false },
		Mass = { "number", nil, true },
		Massless = { "boolean", false },
		Material = En("Material", "Plastic"),
		MaterialVariant = { "string", "" },
		Orientation = { "Vector3", V3(0, 0, 0) },
		PivotOffset = { "CFrame", CF() },
		Position = { "Vector3", V3(0, 0, 0) },
		Reflectance = { "number", 0 },
		ResizeIncrement = { "number", nil, true },
		RightSurface = En("SurfaceType", "Smooth"),
		RootPriority = { "number", 0 },
		Rotation = { "Vector3", V3(0, 0, 0) },
		Size = { "Vector3" },
		TopSurface = En("SurfaceType"),
		Transparency = { "number", 0 },
	}, {
		"ApplyAngularImpulse", "ApplyImpulse", "ApplyImpulseAtPosition", "BreakJoints", "CanCollideWith",
		"CanSetNetworkOwnership", "GetClosestPointOnSurface", "GetConnectedParts", "GetJoints", "GetMass",
		"GetNetworkOwner", "GetNetworkOwnershipAuto", "GetNoCollisionConstraints", "GetRootPart",
		"GetTouchingParts", "GetVelocityAtPosition", "IntersectAsync", "IsGrounded", "Resize", "SetNetworkOwner",
		"SetNetworkOwnershipAuto", "SubtractAsync", "UnionAsync",
	}, { "TouchEnded", "Touched" })

	class("FormFactorPart", "BasePart", ABSTRACT, {}, {}, {})
	class("Part", "FormFactorPart", nil, {
		Shape = En("PartType", "Block"),
		Size = { "Vector3", V3(4, 1.2, 2) },
	}, {}, {})
	class("WedgePart", "FormFactorPart", nil, {}, {}, {})
	class("CornerWedgePart", "BasePart", nil, {}, {}, {})
	class("TrussPart", "BasePart", nil, { Style = En("Style", "AlternatingSupports") }, {}, {})
	class("SpawnLocation", "Part", nil, {
		AllowTeamChangeOnTouch = { "boolean", false },
		Duration = { "number", 10 },
		Enabled = { "boolean", true },
		Neutral = { "boolean", true },
		TeamColor = { "BrickColor" },
	}, {}, {})
	class("Seat", "Part", nil, {
		Disabled = { "boolean", false },
		Occupant = { "Instance:Humanoid", nil, true },
	}, { "Sit" }, {})
	class("VehicleSeat", "BasePart", nil, {
		Disabled = { "boolean", false },
		MaxSpeed = { "number", 25 },
		Occupant = { "Instance:Humanoid", nil, true },
		Steer = { "number", 0 },
		Throttle = { "number", 0 },
		Torque = { "number", 10 },
		TurnSpeed = { "number", 1 },
	}, { "Sit" }, {})
	class("TriangleMeshPart", "BasePart", ABSTRACT, { CollisionFidelity = En("CollisionFidelity") }, {}, {})
	class("MeshPart", "TriangleMeshPart", nil, {
		DoubleSided = { "boolean", nil, true },
		MeshId = { "string", "" },
		MeshSize = { "Vector3", nil, true },
		RenderFidelity = En("RenderFidelity"),
		TextureID = { "string", "" },
	}, { "ApplyMesh" }, {})
	class("PartOperation", "TriangleMeshPart", NOTCREATABLE, {
		RenderFidelity = En("RenderFidelity"),
		SmoothingAngle = { "number", 0 },
		TriangleCount = { "number", nil, true },
		UsePartColor = { "boolean", false },
	}, { "SubstituteGeometry" }, {})
	class("UnionOperation", "PartOperation", nil, {}, {}, {})
	class("NegateOperation", "PartOperation", nil, {}, {}, {})
	class("IntersectOperation", "PartOperation", nil, {}, {}, {})
	class("Terrain", "BasePart", NOTCREATABLE, {
		Decoration = { "boolean", false },
		GrassLength = { "number" },
		WaterColor = { "Color3" },
		WaterReflectance = { "number" },
		WaterTransparency = { "number" },
		WaterWaveSize = { "number" },
		WaterWaveSpeed = { "number" },
	}, {
		"CellCenterToWorld", "CellCornerToWorld", "Clear", "CopyRegion", "FillBall", "FillBlock", "FillCylinder",
		"FillRegion", "FillWedge", "GetMaterialColor", "PasteRegion", "ReadVoxels", "ReplaceMaterial",
		"SetMaterialColor", "WorldToCell", "WorldToCellPreferEmpty", "WorldToCellPreferSolid", "WriteVoxels",
	}, {})

	---------------------------------------------------------------- models / workspace
	class("Model", "PVInstance", nil, {
		LevelOfDetail = En("ModelLevelOfDetail", "Automatic"),
		ModelStreamingMode = En("ModelStreamingMode", "Default"),
		PrimaryPart = { "Instance:BasePart" },
		WorldPivot = { "CFrame" },
	}, {
		"AddPersistentPlayer", "BreakJoints", "GetBoundingBox", "GetExtentsSize", "GetPersistentPlayers",
		"GetPrimaryPartCFrame", "GetScale", "MakeJoints", "MoveTo", "RemovePersistentPlayer",
		"ResetOrientationToIdentity", "ScaleTo", "SetPrimaryPartCFrame", "TranslateBy",
	}, {})
	class("Actor", "Model", nil, {}, { "BindToMessage", "BindToMessageParallel", "SendMessage" }, {})
	class("WorldRoot", "Model", ABSTRACT, {}, {
		"ArePartsTouchingOthers", "Blockcast", "BulkMoveTo", "FindPartOnRay", "FindPartOnRayWithIgnoreList",
		"FindPartOnRayWithWhitelist", "FindPartsInRegion3", "FindPartsInRegion3WithIgnoreList",
		"FindPartsInRegion3WithWhiteList", "GetPartBoundsInBox", "GetPartBoundsInRadius", "GetPartsInPart",
		"Raycast", "Shapecast", "Spherecast",
	}, {})
	class("WorldModel", "WorldRoot", nil, {}, {}, {})
	class("Workspace", "WorldRoot", SERVICE, {
		AllowThirdPartySales = { "boolean", false },
		CurrentCamera = { "Instance:Camera" },
		DistributedGameTime = { "number", 0 },
		FilteringEnabled = { "boolean", true },
		FallenPartsDestroyHeight = { "number", -500 },
		GlobalWind = { "Vector3", V3(0, 0, 0) },
		Gravity = { "number", 196.2 },
		StreamingEnabled = { "boolean" },
		Terrain = { "Instance:Terrain", nil, true },
		TouchesUseCollisionGroups = { "boolean", false },
	}, {
		"GetNumAwakeParts", "GetPhysicsThrottling", "GetRealPhysicsFPS", "GetServerTimeNow", "JoinToOutsiders",
		"PGSIsEnabled", "UnjoinFromOutsiders",
	}, { "PersistentLoaded" })

	class("Camera", "PVInstance", nil, {
		CFrame = { "CFrame", CF() },
		CameraSubject = { "Instance" },
		CameraType = En("CameraType", "Fixed"),
		DiagonalFieldOfView = { "number" },
		FieldOfView = { "number", 70 },
		FieldOfViewMode = En("FieldOfViewMode", "Vertical"),
		Focus = { "CFrame" },
		HeadLocked = { "boolean", true },
		HeadScale = { "number", 1 },
		MaxAxisFieldOfView = { "number" },
		NearPlaneZ = { "number", nil, true },
		VRTiltAndRollEnabled = { "boolean", false },
		ViewportSize = { "Vector2", nil, true },
	}, {
		"GetLargestCutoffDistance", "GetPanSpeed", "GetPartsObscuringTarget", "GetRenderCFrame", "GetRoll",
		"GetTiltSpeed", "Interpolate", "ScreenPointToRay", "SetRoll", "ViewportPointToRay",
		"WorldToScreenPoint", "WorldToViewportPoint", "ZoomToExtents",
	}, { "InterpolationFinished" })

	---------------------------------------------------------------- attachments, joints, constraints
	class("Attachment", "Instance", nil, {
		Axis = { "Vector3" },
		CFrame = { "CFrame", CF() },
		Orientation = { "Vector3", V3(0, 0, 0) },
		Position = { "Vector3", V3(0, 0, 0) },
		SecondaryAxis = { "Vector3" },
		Visible = { "boolean", false },
		WorldAxis = { "Vector3" },
		WorldCFrame = { "CFrame" },
		WorldOrientation = { "Vector3" },
		WorldPosition = { "Vector3" },
		WorldSecondaryAxis = { "Vector3" },
	}, { "GetConstraints" }, {})
	class("Bone", "Attachment", nil, { Transform = { "CFrame", CF() } }, {}, {})

	class("JointInstance", "Instance", ABSTRACT, {
		Active = { "boolean", nil, true },
		C0 = { "CFrame", CF() },
		C1 = { "CFrame", CF() },
		Enabled = { "boolean", true },
		Part0 = { "Instance:BasePart" },
		Part1 = { "Instance:BasePart" },
	}, {}, {})
	class("Weld", "JointInstance", nil, {}, {}, {})
	class("Snap", "JointInstance", nil, {}, {}, {})
	class("Motor", "JointInstance", nil, {
		CurrentAngle = { "number", 0 },
		DesiredAngle = { "number", 0 },
		MaxVelocity = { "number", 0 },
	}, { "SetDesiredAngle" }, {})
	class("Motor6D", "Motor", nil, { Transform = { "CFrame", CF() } }, {}, {})
	class("WeldConstraint", "Instance", nil, {
		Active = { "boolean", nil, true },
		Enabled = { "boolean", true },
		Part0 = { "Instance:BasePart" },
		Part1 = { "Instance:BasePart" },
	}, {}, {})
	class("NoCollisionConstraint", "Instance", nil, {
		Enabled = { "boolean", true },
		Part0 = { "Instance:BasePart" },
		Part1 = { "Instance:BasePart" },
	}, {}, {})
	class("Constraint", "Instance", ABSTRACT, {
		Active = { "boolean", nil, true },
		Attachment0 = { "Instance:Attachment" },
		Attachment1 = { "Instance:Attachment" },
		Color = { "BrickColor" },
		Enabled = { "boolean", true },
		Visible = { "boolean", false },
	}, {}, {})
	class("RopeConstraint", "Constraint", nil, { CurrentDistance = { "number", nil, true }, Length = { "number" }, Restitution = { "number", 0 }, Thickness = { "number" } }, {}, {})
	class("RodConstraint", "Constraint", nil, { CurrentDistance = { "number", nil, true }, Length = { "number" }, Thickness = { "number" } }, {}, {})
	class("SpringConstraint", "Constraint", nil, {
		CurrentLength = { "number", nil, true }, Damping = { "number" }, FreeLength = { "number" }, MaxForce = { "number" }, Stiffness = { "number" },
	}, {}, {})
	class("BallSocketConstraint", "Constraint", nil, { LimitsEnabled = { "boolean", false } }, {}, {})
	class("HingeConstraint", "Constraint", nil, {
		AngularSpeed = { "number" }, AngularVelocity = { "number" }, CurrentAngle = { "number", nil, true },
		LimitsEnabled = { "boolean", false }, LowerAngle = { "number" }, MotorMaxTorque = { "number" },
		ServoMaxTorque = { "number" }, TargetAngle = { "number" }, UpperAngle = { "number" },
	}, {}, {})
	class("AlignPosition", "Constraint", nil, {
		MaxForce = { "number" }, MaxVelocity = { "number" }, Position = { "Vector3" }, Responsiveness = { "number" },
		RigidityEnabled = { "boolean", false },
	}, {}, {})
	class("AlignOrientation", "Constraint", nil, {
		CFrame = { "CFrame" }, MaxAngularVelocity = { "number" }, MaxTorque = { "number" }, Responsiveness = { "number" },
		RigidityEnabled = { "boolean", false },
	}, {}, {})
	class("LinearVelocity", "Constraint", nil, { MaxForce = { "number" }, VectorVelocity = { "Vector3" } }, {}, {})
	class("AngularVelocity", "Constraint", nil, { AngularVelocity = { "Vector3" }, MaxTorque = { "number" } }, {}, {})
	class("VectorForce", "Constraint", nil, { ApplyAtCenterOfMass = { "boolean", false }, Force = { "Vector3" } }, {}, {})

	---------------------------------------------------------------- lights
	class("Light", "Instance", ABSTRACT, {
		Brightness = { "number", 1 },
		Color = { "Color3", RGB(255, 255, 255) },
		Enabled = { "boolean", true },
		Shadows = { "boolean", false },
	}, {}, {})
	class("PointLight", "Light", nil, { Range = { "number", 8 } }, {}, {})
	class("SpotLight", "Light", nil, { Angle = { "number", 90 }, Face = En("NormalId", "Front"), Range = { "number", 16 } }, {}, {})
	class("SurfaceLight", "Light", nil, { Angle = { "number", 90 }, Face = En("NormalId", "Front"), Range = { "number", 16 } }, {}, {})

	---------------------------------------------------------------- decals, meshes, highlights
	class("FaceInstance", "Instance", ABSTRACT, { Face = En("NormalId", "Front") }, {}, {})
	class("Decal", "FaceInstance", nil, {
		Color3 = { "Color3", RGB(255, 255, 255) },
		LocalTransparencyModifier = { "number", 0 },
		Texture = { "string", "" },
		Transparency = { "number", 0 },
		ZIndex = { "number", 1 },
	}, {}, {})
	class("Texture", "Decal", nil, {
		OffsetStudsU = { "number", 0 },
		OffsetStudsV = { "number", 0 },
		StudsPerTileU = { "number", 2 },
		StudsPerTileV = { "number", 2 },
	}, {}, {})
	class("DataModelMesh", "Instance", ABSTRACT, {
		Offset = { "Vector3", V3(0, 0, 0) },
		Scale = { "Vector3", V3(1, 1, 1) },
		VertexColor = { "Vector3", V3(1, 1, 1) },
	}, {}, {})
	class("FileMesh", "DataModelMesh", ABSTRACT, { MeshId = { "string", "" }, TextureId = { "string", "" } }, {}, {})
	class("SpecialMesh", "FileMesh", nil, { MeshType = En("MeshType") }, {}, {})
	class("Highlight", "Instance", nil, {
		Adornee = { "Instance" },
		DepthMode = En("HighlightDepthMode", "AlwaysOnTop"),
		Enabled = { "boolean", true },
		FillColor = { "Color3" },
		FillTransparency = { "number", 0.5 },
		OutlineColor = { "Color3" },
		OutlineTransparency = { "number", 0 },
	}, {}, {})
	class("ClickDetector", "Instance", nil, {
		CursorIcon = { "string", "" },
		MaxActivationDistance = { "number", 32 },
	}, {}, { "MouseClick", "MouseHoverEnter", "MouseHoverLeave", "RightMouseClick" })

	---------------------------------------------------------------- particles and effects
	class("ParticleEmitter", "Instance", nil, {
		Acceleration = { "Vector3", V3(0, 0, 0) },
		Brightness = { "number", 1 },
		Color = { "ColorSequence" },
		Drag = { "number", 0 },
		EmissionDirection = En("NormalId", "Top"),
		Enabled = { "boolean", true },
		Lifetime = { "NumberRange", D.NumberRange.new(5, 10) },
		LightEmission = { "number", 0 },
		LightInfluence = { "number", 0 },
		LockedToPart = { "boolean", false },
		Orientation = En("ParticleOrientation", "FacingCamera"),
		Rate = { "number", 20 },
		RotSpeed = { "NumberRange" },
		Rotation = { "NumberRange" },
		Shape = En("ParticleEmitterShape", "Box"),
		Size = { "NumberSequence" },
		Speed = { "NumberRange", D.NumberRange.new(5) },
		SpreadAngle = { "Vector2", V2(0, 0) },
		Squash = { "NumberSequence" },
		Texture = { "string" },
		TimeScale = { "number", 1 },
		Transparency = { "NumberSequence" },
		VelocityInheritance = { "number", 0 },
		WindAffectsDrag = { "boolean", false },
		ZOffset = { "number", 0 },
	}, { "Clear", "Emit" }, {})
	local BEAMLIKE = {
		Attachment0 = { "Instance:Attachment" },
		Attachment1 = { "Instance:Attachment" },
		Brightness = { "number", 1 },
		Color = { "ColorSequence" },
		Enabled = { "boolean", true },
		FaceCamera = { "boolean", false },
		LightEmission = { "number", 0 },
		LightInfluence = { "number", 0 },
		Texture = { "string", "" },
		TextureLength = { "number", 1 },
		TextureMode = En("TextureMode", "Stretch"),
		Transparency = { "NumberSequence" },
	}
	class("Beam", "Instance", nil, C.merge(BEAMLIKE, {
		CurveSize0 = { "number", 0 },
		CurveSize1 = { "number", 0 },
		Segments = { "number", 10 },
		TextureSpeed = { "number", 1 },
		Width0 = { "number", 1 },
		Width1 = { "number", 1 },
		ZOffset = { "number", 0 },
	}), { "SetTextureOffset" }, {})
	class("Trail", "Instance", nil, C.merge(BEAMLIKE, {
		Lifetime = { "number", 2 },
		MaxLength = { "number", 0 },
		MinLength = { "number", 0.1 },
		WidthScale = { "NumberSequence" },
	}), { "Clear" }, {})
	class("Fire", "Instance", nil, {
		Color = { "Color3" }, Enabled = { "boolean", true }, Heat = { "number" }, SecondaryColor = { "Color3" },
		Size = { "number" }, TimeScale = { "number", 1 },
	}, {}, {})
	class("Smoke", "Instance", nil, {
		Color = { "Color3" }, Enabled = { "boolean", true }, Opacity = { "number" }, RiseVelocity = { "number" },
		Size = { "number" }, TimeScale = { "number", 1 },
	}, {}, {})
	class("Sparkles", "Instance", nil, { Enabled = { "boolean", true }, SparkleColor = { "Color3" }, TimeScale = { "number", 1 } }, {}, {})
	class("Explosion", "Instance", nil, {
		BlastPressure = { "number" }, BlastRadius = { "number" }, DestroyJointRadiusPercent = { "number", 1 },
		ExplosionType = En("ExplosionType"), Position = { "Vector3", V3(0, 0, 0) }, TimeScale = { "number", 1 },
		Visible = { "boolean", true },
	}, {}, { "Hit" })

	---------------------------------------------------------------- Lighting and atmosphere
	class("Lighting", "Instance", SERVICE, {
		Ambient = { "Color3" },
		Brightness = { "number" },
		ClockTime = { "number", 14 },
		ColorShift_Bottom = { "Color3" },
		ColorShift_Top = { "Color3" },
		EnvironmentDiffuseScale = { "number" },
		EnvironmentSpecularScale = { "number" },
		ExposureCompensation = { "number", 0 },
		FogColor = { "Color3" },
		FogEnd = { "number", 100000 },
		FogStart = { "number", 0 },
		GeographicLatitude = { "number" },
		GlobalShadows = { "boolean", true },
		OutdoorAmbient = { "Color3" },
		ShadowSoftness = { "number" },
		Technology = En("Technology"),
		TimeOfDay = { "string", "14:00:00" },
	}, {
		"GetMinutesAfterMidnight", "GetMoonDirection", "GetMoonPhase", "GetSunDirection", "SetMinutesAfterMidnight",
	}, { "LightingChanged" })
	class("Atmosphere", "Instance", nil, {
		Color = { "Color3" }, Decay = { "Color3" }, Density = { "number" }, Glare = { "number", 0 },
		Haze = { "number", 0 }, Offset = { "number" },
	}, {}, {})
	class("Sky", "Instance", nil, {
		CelestialBodiesShown = { "boolean", true },
		MoonAngularSize = { "number", 11 },
		MoonTextureId = { "string" },
		SkyboxBk = { "string" }, SkyboxDn = { "string" }, SkyboxFt = { "string" }, SkyboxLf = { "string" },
		SkyboxOrientation = { "Vector3", V3(0, 0, 0) },
		SkyboxRt = { "string" }, SkyboxUp = { "string" },
		StarCount = { "number", 3000 },
		SunAngularSize = { "number", 21 },
		SunTextureId = { "string" },
	}, {}, {})
	class("Clouds", "Instance", nil, { Color = { "Color3" }, Cover = { "number" }, Density = { "number" }, Enabled = { "boolean", true } }, {}, {})
	class("PostEffect", "Instance", ABSTRACT, { Enabled = { "boolean", true } }, {}, {})
	class("BlurEffect", "PostEffect", nil, { Size = { "number", 24 } }, {}, {})
	class("BloomEffect", "PostEffect", nil, { Intensity = { "number", 0.4 }, Size = { "number", 24 }, Threshold = { "number", 0.95 } }, {}, {})
	class("ColorCorrectionEffect", "PostEffect", nil, {
		Brightness = { "number", 0 }, Contrast = { "number", 0 }, Saturation = { "number", 0 },
		TintColor = { "Color3", RGB(255, 255, 255) },
	}, {}, {})
	class("SunRaysEffect", "PostEffect", nil, { Intensity = { "number", 0.25 }, Spread = { "number", 1 } }, {}, {})
	class("DepthOfFieldEffect", "PostEffect", nil, {
		FarIntensity = { "number" }, FocusDistance = { "number" }, InFocusRadius = { "number" }, NearIntensity = { "number" },
	}, {}, {})

	---------------------------------------------------------------- sound
	class("Sound", "Instance", nil, {
		IsLoaded = { "boolean", nil, true },
		IsPaused = { "boolean", nil, true },
		IsPlaying = { "boolean", nil, true },
		LoopRegion = { "NumberRange" },
		Looped = { "boolean", false },
		PlayOnRemove = { "boolean", false },
		PlaybackLoudness = { "number", 0, true },
		PlaybackRegion = { "NumberRange" },
		PlaybackRegionsEnabled = { "boolean", false },
		PlaybackSpeed = { "number", 1 },
		Playing = { "boolean", false },
		RollOffMaxDistance = { "number", 10000 },
		RollOffMinDistance = { "number", 10 },
		RollOffMode = En("RollOffMode", "Inverse"),
		SoundGroup = { "Instance:SoundGroup" },
		SoundId = { "string", "" },
		TimeLength = { "number", 0, true },
		TimePosition = { "number", 0 },
		Volume = { "number", 0.5 },
	}, { "Pause", "Play", "Resume", "Stop" }, { "DidLoop", "Ended", "Loaded", "Paused", "Played", "Resumed", "Stopped" })
	class("SoundGroup", "Instance", nil, { Volume = { "number", 0.5 } }, {}, {})
	class("SoundEffect", "Instance", ABSTRACT, { Enabled = { "boolean", true }, Priority = { "number", 0 } }, {}, {})
	class("SoundService", "Instance", SERVICE, {
		DistanceFactor = { "number" },
		DopplerScale = { "number", 1 },
		RespectFilteringEnabled = { "boolean", true },
		RolloffScale = { "number", 1 },
	}, { "GetListener", "PlayLocalSound", "SetListener" }, {})

	---------------------------------------------------------------- prompts
	class("ProximityPrompt", "Instance", nil, {
		ActionText = { "string", "Interact" },
		AutoLocalize = { "boolean", true },
		ClickablePrompt = { "boolean", true },
		Enabled = { "boolean", true },
		Exclusivity = En("ProximityPromptExclusivity", "OnePerButton"),
		GamepadKeyCode = En("KeyCode", "ButtonX"),
		HoldDuration = { "number", 0 },
		KeyboardKeyCode = En("KeyCode", "E"),
		MaxActivationDistance = { "number", 10 },
		ObjectText = { "string", "" },
		RequiresLineOfSight = { "boolean", true },
		RootLocalizationTable = { "Instance:LocalizationTable" },
		Style = En("ProximityPromptStyle", "Default"),
		UIOffset = { "Vector2", V2(0, 0) },
	}, { "InputHoldBegin", "InputHoldEnd" }, {
		"PromptButtonHoldBegan", "PromptButtonHoldEnded", "PromptHidden", "PromptShown", "TriggerEnded", "Triggered",
	})
	class("ProximityPromptService", "Instance", SERVICE, {
		Enabled = { "boolean", true },
		MaxPromptsVisible = { "number", 16 },
	}, {}, {
		"PromptButtonHoldBegan", "PromptButtonHoldEnded", "PromptHidden", "PromptShown", "PromptTriggerEnded",
		"PromptTriggered",
	})

	---------------------------------------------------------------- characters
	class("Humanoid", "Instance", nil, {
		AutoJumpEnabled = { "boolean", true },
		AutoRotate = { "boolean", true },
		AutomaticScalingEnabled = { "boolean", true },
		BreakJointsOnDeath = { "boolean", true },
		CameraOffset = { "Vector3", V3(0, 0, 0) },
		DisplayDistanceType = En("HumanoidDisplayDistanceType", "Viewer"),
		DisplayName = { "string", "" },
		EvaluateStateMachine = { "boolean", true },
		FloorMaterial = En("Material", nil, true),
		Health = { "number", 100 },
		HealthDisplayDistance = { "number", 100 },
		HealthDisplayType = En("HumanoidHealthDisplayType", "DisplayWhenDamaged"),
		HipHeight = { "number", 0 },
		Jump = { "boolean", false },
		JumpHeight = { "number", 7.2 },
		JumpPower = { "number", 50 },
		MaxHealth = { "number", 100 },
		MaxSlopeAngle = { "number", 89 },
		MoveDirection = { "Vector3", V3(0, 0, 0), true },
		NameDisplayDistance = { "number", 100 },
		NameOcclusion = En("NameOcclusion"),
		PlatformStand = { "boolean", false },
		RequiresNeck = { "boolean", true },
		RigType = En("HumanoidRigType"),
		RootPart = { "Instance:BasePart", nil, true },
		SeatPart = { "Instance:BasePart", nil, true },
		Sit = { "boolean", false },
		TargetPoint = { "Vector3", V3(0, 0, 0) },
		UseJumpPower = { "boolean" },
		WalkSpeed = { "number", 16 },
		WalkToPart = { "Instance:BasePart" },
		WalkToPoint = { "Vector3", V3(0, 0, 0) },
	}, {
		"AddAccessory", "ApplyDescription", "ApplyDescriptionReset", "BuildRigFromAttachments", "ChangeState",
		"EquipTool", "GetAccessories", "GetAppliedDescription", "GetBodyPartR15", "GetLimb", "GetMoveVelocity",
		"GetPlayingAnimationTracks", "GetState", "GetStateEnabled", "LoadAnimation", "Move", "MoveTo",
		"RemoveAccessories", "ReplaceBodyPartR15", "SetStateEnabled", "TakeDamage", "UnequipTools",
	}, {
		"AnimationPlayed", "Climbing", "Died", "FallingDown", "FreeFalling", "GettingUp", "HealthChanged",
		"Jumping", "MoveToFinished", "PlatformStanding", "Ragdoll", "Running", "Seated", "StateChanged",
		"StateEnabledChanged", "Strafing", "Swimming", "Touched",
	})
	class("HumanoidDescription", "Instance", nil, {}, {}, {})
	class("Animator", "Instance", nil, {}, { "ApplyJointVelocities", "GetPlayingAnimationTracks", "LoadAnimation", "StepAnimations" }, { "AnimationPlayed" })
	class("AnimationController", "Instance", nil, {}, {}, {})
	class("Animation", "Instance", nil, { AnimationId = { "string", "" } }, {}, {})
	class("AnimationTrack", "Instance", NOTCREATABLE, {
		Animation = { "Instance:Animation", nil, true },
		IsPlaying = { "boolean", nil, true },
		Length = { "number", nil, true },
		Looped = { "boolean" },
		Priority = En("AnimationPriority"),
		Speed = { "number", nil, true },
		TimePosition = { "number" },
		WeightCurrent = { "number", nil, true },
		WeightTarget = { "number", nil, true },
	}, { "AdjustSpeed", "AdjustWeight", "GetMarkerReachedSignal", "GetTimeOfKeyframe", "Play", "Stop" }, {
		"DidLoop", "Ended", "KeyframeReached", "Stopped",
	})
	class("Accoutrement", "Instance", nil, { AttachmentPoint = { "CFrame", CF() } }, {}, {})
	class("Accessory", "Accoutrement", nil, {}, {}, {})
	class("BackpackItem", "Instance", ABSTRACT, { TextureId = { "string", "" } }, {}, {})
	class("Tool", "BackpackItem", nil, {
		CanBeDropped = { "boolean", true },
		Enabled = { "boolean", true },
		Grip = { "CFrame" },
		ManualActivationOnly = { "boolean", false },
		RequiresHandle = { "boolean", true },
		ToolTip = { "string", "" },
	}, { "Activate", "Deactivate" }, { "Activated", "Deactivated", "Equipped", "Unequipped" })
end
