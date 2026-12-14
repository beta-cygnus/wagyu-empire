--!nonstrict
-- Class database part (M2): 2D GUI. GuiBase > GuiBase2d > GuiObject / LayerCollector, buttons, text, images,
-- scrolling, UI components (layouts, constraints, appearance modifiers), PlayerGui / StarterGui / GuiService.
-- Called by Classes.build.
return function(C, D, Enum)
	local class, En, merge = C.class, C.En, C.merge
	local V2, U2, U, RGB = C.V2, C.U2, C.U, C.RGB
	local ABSTRACT = { abstract = true }
	local SERVICE = { service = true }
	local NOTCREATABLE = { notCreatable = true }

	---------------------------------------------------------------- bases
	class("GuiBase", "Instance", ABSTRACT, {}, {}, {})
	class("GuiBase2d", "GuiBase", ABSTRACT, {
		AbsolutePosition = { "Vector2", nil, true },
		AbsoluteRotation = { "number", nil, true },
		AbsoluteSize = { "Vector2", nil, true },
		AutoLocalize = { "boolean", true },
		RootLocalizationTable = { "Instance:LocalizationTable" },
		SelectionBehaviorDown = En("SelectionBehavior", "Escape"),
		SelectionBehaviorLeft = En("SelectionBehavior", "Escape"),
		SelectionBehaviorRight = En("SelectionBehavior", "Escape"),
		SelectionBehaviorUp = En("SelectionBehavior", "Escape"),
		SelectionGroup = { "boolean", false },
	}, {}, { "SelectionChanged" })

	class("GuiObject", "GuiBase2d", ABSTRACT, {
		Active = { "boolean", false },
		AnchorPoint = { "Vector2", V2(0, 0) },
		AutomaticSize = En("AutomaticSize", "None"),
		BackgroundColor3 = { "Color3", RGB(163, 162, 165) },
		BackgroundTransparency = { "number", 0 },
		BorderColor3 = { "Color3", RGB(27, 42, 53) },
		BorderMode = En("BorderMode", "Outline"),
		BorderSizePixel = { "number", 1 },
		ClipsDescendants = { "boolean", false },
		GuiState = En("GuiState", nil, true),
		Interactable = { "boolean", true },
		LayoutOrder = { "number", 0 },
		NextSelectionDown = { "Instance:GuiObject" },
		NextSelectionLeft = { "Instance:GuiObject" },
		NextSelectionRight = { "Instance:GuiObject" },
		NextSelectionUp = { "Instance:GuiObject" },
		Position = { "UDim2", U2(0, 0, 0, 0) },
		Rotation = { "number", 0 },
		Selectable = { "boolean", false },
		SelectionImageObject = { "Instance:GuiObject" },
		SelectionOrder = { "number", 0 },
		Size = { "UDim2", U2(0, 100, 0, 100) },
		SizeConstraint = En("SizeConstraint", "RelativeXY"),
		Transparency = { "number", 0 },
		Visible = { "boolean", true },
		ZIndex = { "number", 1 },
	}, { "TweenPosition", "TweenSize", "TweenSizeAndPosition" }, {
		"InputBegan", "InputChanged", "InputEnded", "MouseEnter", "MouseLeave", "MouseMoved", "MouseWheelBackward",
		"MouseWheelForward", "SelectionGained", "SelectionLost", "TouchLongPress", "TouchPan", "TouchPinch",
		"TouchRotate", "TouchSwipe", "TouchTap",
	})

	-- shared member groups
	local TEXT = {
		ContentText = { "string", nil, true },
		Font = En("Font", "Legacy"),
		FontFace = { "Font", D.Font.new("rbxasset://fonts/families/LegacyArial.json") },
		LineHeight = { "number", 1 },
		LocalizedText = { "string", nil, true },
		MaxVisibleGraphemes = { "number", -1 },
		RichText = { "boolean", false },
		TextBounds = { "Vector2", nil, true },
		TextColor3 = { "Color3", RGB(27, 42, 53) },
		TextDirection = En("TextDirection", "Auto"),
		TextFits = { "boolean", nil, true },
		TextScaled = { "boolean", false },
		TextSize = { "number", 14 },
		TextStrokeColor3 = { "Color3", RGB(0, 0, 0) },
		TextStrokeTransparency = { "number", 1 },
		TextTransparency = { "number", 0 },
		TextWrapped = { "boolean", false },
		TextXAlignment = En("TextXAlignment", "Center"),
		TextYAlignment = En("TextYAlignment", "Center"),
	}
	local TRUNCATE = { TextTruncate = En("TextTruncate", "None") }
	local IMAGE = {
		Image = { "string", "" },
		ImageColor3 = { "Color3", RGB(255, 255, 255) },
		ImageRectOffset = { "Vector2", V2(0, 0) },
		ImageRectSize = { "Vector2", V2(0, 0) },
		ImageTransparency = { "number", 0 },
		IsLoaded = { "boolean", nil, true },
		ResampleMode = En("ResamplerMode", "Default"),
		ScaleType = En("ScaleType", "Stretch"),
		SliceCenter = { "Rect", D.Rect.new(0, 0, 0, 0) },
		SliceScale = { "number", 1 },
		TileSize = { "UDim2", U2(1, 0, 1, 0) },
	}
	local TEXT_SIZE = { Size = { "UDim2", U2(0, 200, 0, 50) } }

	---------------------------------------------------------------- GuiObjects
	class("Frame", "GuiObject", nil, { Style = En("FrameStyle", "Custom") }, {}, {})

	class("GuiButton", "GuiObject", ABSTRACT, {
		Active = { "boolean", true }, -- Roblox: Instance.new("TextButton").Active == true
		AutoButtonColor = { "boolean", true },
		Modal = { "boolean", false },
		Selectable = { "boolean", true },
		Selected = { "boolean", false },
		Style = En("ButtonStyle", "Custom"),
	}, {}, {
		"Activated", "MouseButton1Click", "MouseButton1Down", "MouseButton1Up", "MouseButton2Click",
		"MouseButton2Down", "MouseButton2Up", "SecondaryActivated",
	})
	class("TextButton", "GuiButton", nil, merge(TEXT, TRUNCATE, TEXT_SIZE, {
		BackgroundColor3 = { "Color3" },
		Text = { "string", "Button" },
	}), {}, {})
	class("ImageButton", "GuiButton", nil, merge(IMAGE, {
		HoverImage = { "string", "" },
		PressedImage = { "string", "" },
	}), {}, {})

	class("TextLabel", "GuiObject", nil, merge(TEXT, TRUNCATE, TEXT_SIZE, {
		BackgroundColor3 = { "Color3" },
		Text = { "string", "Label" },
	}), {}, {})
	class("ImageLabel", "GuiObject", nil, IMAGE, {}, {})
	class("TextBox", "GuiObject", nil, merge(TEXT, TEXT_SIZE, {
		Active = { "boolean", true },
		BackgroundColor3 = { "Color3" },
		ClearTextOnFocus = { "boolean", true },
		CursorPosition = { "number", 1 },
		MultiLine = { "boolean", false },
		PlaceholderColor3 = { "Color3" },
		PlaceholderText = { "string", "" },
		Selectable = { "boolean", true },
		SelectionStart = { "number", -1 },
		ShowNativeInput = { "boolean", true },
		Text = { "string", "TextBox" },
		TextEditable = { "boolean", true },
	}), { "CaptureFocus", "IsFocused", "ReleaseFocus" }, { "FocusLost", "Focused", "ReturnPressedFromOnScreenKeyboard" })

	class("ScrollingFrame", "GuiObject", nil, {
		AbsoluteCanvasSize = { "Vector2", nil, true },
		AbsoluteWindowSize = { "Vector2", nil, true },
		AutomaticCanvasSize = En("AutomaticSize", "None"),
		BottomImage = { "string" },
		CanvasPosition = { "Vector2", V2(0, 0) },
		CanvasSize = { "UDim2", U2(0, 0, 2, 0) },
		ElasticBehavior = En("ElasticBehavior", "WhenScrollable"),
		HorizontalScrollBarInset = En("ScrollBarInset", "None"),
		MidImage = { "string" },
		ScrollBarImageColor3 = { "Color3", RGB(255, 255, 255) },
		ScrollBarImageTransparency = { "number", 0 },
		ScrollBarThickness = { "number", 12 },
		ScrollingDirection = En("ScrollingDirection", "XY"),
		ScrollingEnabled = { "boolean", true },
		TopImage = { "string" },
		VerticalScrollBarInset = En("ScrollBarInset", "None"),
		VerticalScrollBarPosition = En("VerticalScrollBarPosition", "Right"),
	}, {}, {})

	class("ViewportFrame", "GuiObject", nil, {
		Ambient = { "Color3", RGB(200, 200, 200) },
		CurrentCamera = { "Instance:Camera" },
		ImageColor3 = { "Color3", RGB(255, 255, 255) },
		ImageTransparency = { "number", 0 },
		LightColor = { "Color3", RGB(140, 140, 140) },
		LightDirection = { "Vector3", D.Vector3.new(-1, -1, -1) },
	}, {}, {})
	class("CanvasGroup", "GuiObject", nil, {
		GroupColor3 = { "Color3", RGB(255, 255, 255) },
		GroupTransparency = { "number", 0 },
	}, {}, {})
	class("VideoFrame", "GuiObject", nil, {
		IsLoaded = { "boolean", nil, true },
		Looped = { "boolean", false },
		Playing = { "boolean", false },
		TimeLength = { "number", nil, true },
		TimePosition = { "number", 0 },
		Video = { "string", "" },
		Volume = { "number", 1 },
	}, { "Pause", "Play" }, { "DidLoop", "Ended", "Loaded", "Paused", "Played" })

	---------------------------------------------------------------- layer collectors
	class("LayerCollector", "GuiBase2d", ABSTRACT, {
		Enabled = { "boolean", true },
		ResetOnSpawn = { "boolean", true },
		ZIndexBehavior = En("ZIndexBehavior"),
	}, {}, {})
	class("ScreenGui", "LayerCollector", nil, {
		ClipToDeviceSafeArea = { "boolean", true },
		DisplayOrder = { "number", 0 },
		IgnoreGuiInset = { "boolean", false },
		SafeAreaCompatibility = En("SafeAreaCompatibility", "FullscreenExtension"),
		ScreenInsets = En("ScreenInsets", "CoreUISafeInsets"),
	}, {}, {})
	class("SurfaceGuiBase", "LayerCollector", ABSTRACT, {
		Active = { "boolean", true },
		Adornee = { "Instance" },
		Face = En("NormalId", "Front"),
	}, {}, {})
	class("SurfaceGui", "SurfaceGuiBase", nil, {
		AlwaysOnTop = { "boolean", false },
		Brightness = { "number", 1 },
		CanvasSize = { "Vector2", V2(800, 600) },
		ClipsDescendants = { "boolean" },
		LightInfluence = { "number" },
		MaxDistance = { "number" },
		PixelsPerStud = { "number", 50 },
		SizingMode = En("SurfaceGuiSizingMode", "FixedSize"),
		ToolPunchThroughDistance = { "number", 0 },
		ZOffset = { "number", 0 },
	}, {}, {})
	class("BillboardGui", "LayerCollector", nil, {
		Active = { "boolean", false },
		Adornee = { "Instance" },
		AlwaysOnTop = { "boolean", false },
		Brightness = { "number", 1 },
		ClipsDescendants = { "boolean" },
		CurrentDistance = { "number", nil, true },
		DistanceLowerLimit = { "number", 0 },
		DistanceStep = { "number", 0 },
		DistanceUpperLimit = { "number", -1 },
		ExtentsOffset = { "Vector3", D.Vector3.new(0, 0, 0) },
		ExtentsOffsetWorldSpace = { "Vector3", D.Vector3.new(0, 0, 0) },
		LightInfluence = { "number" },
		MaxDistance = { "number" },
		PlayerToHideFrom = { "Instance:Player" },
		Size = { "UDim2", U2(0, 0, 0, 0) },
		SizeOffset = { "Vector2", V2(0, 0) },
		StudsOffset = { "Vector3", D.Vector3.new(0, 0, 0) },
		StudsOffsetWorldSpace = { "Vector3", D.Vector3.new(0, 0, 0) },
	}, {}, {})

	---------------------------------------------------------------- UI components
	class("UIBase", "Instance", ABSTRACT, {}, {}, {})
	class("UIComponent", "UIBase", ABSTRACT, {}, {}, {})
	class("UICorner", "UIComponent", nil, { CornerRadius = { "UDim", U(0, 8) } }, {}, {})
	class("UIStroke", "UIComponent", nil, {
		ApplyStrokeMode = En("ApplyStrokeMode", "Contextual"),
		Color = { "Color3", RGB(0, 0, 0) },
		Enabled = { "boolean", true },
		LineJoinMode = En("LineJoinMode", "Round"),
		Thickness = { "number", 1 },
		Transparency = { "number", 0 },
	}, {}, {})
	class("UIGradient", "UIComponent", nil, {
		Color = { "ColorSequence", D.ColorSequence.new(D.Color3.new(1, 1, 1)) },
		Enabled = { "boolean", true },
		Offset = { "Vector2", V2(0, 0) },
		Rotation = { "number", 0 },
		Transparency = { "NumberSequence", D.NumberSequence.new(0) },
	}, {}, {})
	class("UIPadding", "UIComponent", nil, {
		PaddingBottom = { "UDim", U(0, 0) },
		PaddingLeft = { "UDim", U(0, 0) },
		PaddingRight = { "UDim", U(0, 0) },
		PaddingTop = { "UDim", U(0, 0) },
	}, {}, {})
	class("UIScale", "UIComponent", nil, { Scale = { "number", 1 } }, {}, {})
	class("UIFlexItem", "UIComponent", nil, {
		FlexMode = En("UIFlexMode", "None"),
		GrowRatio = { "number", 0 },
		ItemLineAlignment = En("ItemLineAlignment", "Automatic"),
		ShrinkRatio = { "number", 0 },
	}, {}, {})

	class("UIConstraint", "UIComponent", ABSTRACT, {}, {}, {})
	class("UIAspectRatioConstraint", "UIConstraint", nil, {
		AspectRatio = { "number", 1 },
		AspectType = En("AspectType", "FitWithinMaxSize"),
		DominantAxis = En("DominantAxis", "Width"),
	}, {}, {})
	class("UISizeConstraint", "UIConstraint", nil, {
		MaxSize = { "Vector2", V2(math.huge, math.huge) },
		MinSize = { "Vector2", V2(0, 0) },
	}, {}, {})
	class("UITextSizeConstraint", "UIConstraint", nil, {
		MaxTextSize = { "number", 100 },
		MinTextSize = { "number", 1 },
	}, {}, {})

	class("UILayout", "UIComponent", ABSTRACT, {}, {}, {})
	class("UIGridStyleLayout", "UILayout", ABSTRACT, {
		AbsoluteContentSize = { "Vector2", nil, true },
		FillDirection = En("FillDirection"),
		HorizontalAlignment = En("HorizontalAlignment", "Left"),
		SortOrder = En("SortOrder", "LayoutOrder"),
		VerticalAlignment = En("VerticalAlignment", "Top"),
	}, { "ApplyLayout" }, {})
	class("UIListLayout", "UIGridStyleLayout", nil, {
		FillDirection = En("FillDirection", "Vertical"),
		HorizontalFlex = En("UIFlexAlignment", "None"),
		ItemLineAlignment = En("ItemLineAlignment", "Automatic"),
		Padding = { "UDim", U(0, 0) },
		VerticalFlex = En("UIFlexAlignment", "None"),
		Wraps = { "boolean", false },
	}, {}, {})
	class("UIGridLayout", "UIGridStyleLayout", nil, {
		AbsoluteCellCount = { "Vector2", nil, true },
		CellPadding = { "UDim2", U2(0, 5, 0, 5) },
		CellSize = { "UDim2", U2(0, 100, 0, 100) },
		FillDirection = En("FillDirection", "Horizontal"),
		FillDirectionMaxCells = { "number", 0 },
		StartCorner = En("StartCorner", "TopLeft"),
	}, {}, {})
	class("UIPageLayout", "UIGridStyleLayout", nil, {
		Animated = { "boolean", true },
		Circular = { "boolean", false },
		CurrentPage = { "Instance:GuiObject", nil, true },
		EasingDirection = En("EasingDirection", "Out"),
		EasingStyle = En("EasingStyle", "Back"),
		GamepadInputEnabled = { "boolean", true },
		Padding = { "UDim", U(0, 0) },
		ScrollWheelInputEnabled = { "boolean", true },
		TouchInputEnabled = { "boolean", true },
		TweenTime = { "number", 1 },
	}, { "JumpTo", "JumpToIndex", "Next", "Previous" }, { "PageEnter", "PageLeave", "Stopped" })
	class("UITableLayout", "UIGridStyleLayout", nil, {
		FillEmptySpaceColumns = { "boolean", false },
		FillEmptySpaceRows = { "boolean", false },
		MajorAxis = En("TableMajorAxis", "RowMajor"),
		Padding = { "UDim2", U2(0, 0, 0, 0) },
	}, {}, {})

	---------------------------------------------------------------- PlayerGui / StarterGui / GuiService
	class("BasePlayerGui", "Instance", ABSTRACT, {}, { "GetGuiObjectsAtPosition" }, {})
	class("PlayerGui", "BasePlayerGui", NOTCREATABLE, {
		CurrentScreenOrientation = En("ScreenOrientation", nil, true),
		ScreenOrientation = En("ScreenOrientation"),
		SelectionImageObject = { "Instance:GuiObject" },
	}, { "GetTopbarTransparency", "SetTopbarTransparency" }, { "TopbarTransparencyChangedSignal" })
	class("StarterGui", "BasePlayerGui", SERVICE, {
		ScreenOrientation = En("ScreenOrientation"),
		ShowDevelopmentGui = { "boolean", true },
	}, {
		"GetCore", "GetCoreGuiEnabled", "RegisterGetCore", "RegisterSetCore", "SetCore", "SetCoreGuiEnabled",
	}, {})
	class("GuiService", "Instance", SERVICE, {
		AutoSelectGuiEnabled = { "boolean", true },
		CoreGuiNavigationEnabled = { "boolean", true },
		GuiNavigationEnabled = { "boolean", true },
		MenuIsOpen = { "boolean", false, true },
		PreferredTransparency = { "number", 1, true },
		ReducedMotionEnabled = { "boolean", false, true },
		SelectedObject = { "Instance:GuiObject" },
		TopbarInset = { "Rect", nil, true },
		TouchControlsEnabled = { "boolean", true },
	}, {
		"AddSelectionParent", "AddSelectionTuple", "CloseInspectMenu", "GetEmotesMenuOpen",
		"GetGameplayPausedNotificationEnabled", "GetGuiInset", "GetInspectMenuEnabled", "InspectPlayerFromUserId",
		"IsTenFootInterface", "RemoveSelectionGroup", "Select", "SetEmotesMenuOpen",
		"SetGameplayPausedNotificationEnabled", "SetInspectMenuEnabled",
	}, { "MenuClosed", "MenuOpened" })
end
