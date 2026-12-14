--!nonstrict
-- Class database (M2) spec: inheritance, merged members, defaults, creatable/service flags, enums, and a
-- table-driven check of members known to exist in Roblox.
local D = require("../DataTypes")
local Classes = require("../Classes")
local Enums = require("../Enums")

-- "Class.Prop:type"  property with that exact type name
-- "Class:Method()"   method
-- "Class.Event!"     event
local KNOWN = {
	-- Instance
	"Instance.Name:string", "Instance.Parent:Instance", "Instance.Archivable:boolean", "Instance.ClassName:string",
	"Instance:Clone()", "Instance:Destroy()", "Instance:FindFirstChild()", "Instance:FindFirstChildOfClass()",
	"Instance:FindFirstChildWhichIsA()", "Instance:FindFirstAncestor()", "Instance:GetChildren()",
	"Instance:GetDescendants()", "Instance:GetFullName()", "Instance:IsA()", "Instance:IsDescendantOf()",
	"Instance:IsAncestorOf()", "Instance:WaitForChild()", "Instance:GetAttribute()", "Instance:SetAttribute()",
	"Instance:GetAttributes()", "Instance:GetAttributeChangedSignal()", "Instance:GetPropertyChangedSignal()",
	"Instance:AddTag()", "Instance:RemoveTag()", "Instance:HasTag()", "Instance:GetTags()", "Instance:ClearAllChildren()",
	"Instance.ChildAdded!", "Instance.ChildRemoved!", "Instance.DescendantAdded!", "Instance.DescendantRemoving!",
	"Instance.AncestryChanged!", "Instance.AttributeChanged!", "Instance.Destroying!", "Instance.Changed!",
	-- GuiObject family (checked on concrete classes through inheritance)
	"Frame.AbsolutePosition:Vector2", "Frame.AbsoluteSize:Vector2", "Frame.AbsoluteRotation:number",
	"Frame.Active:boolean", "Frame.AnchorPoint:Vector2", "Frame.AutomaticSize:Enum.AutomaticSize",
	"Frame.BackgroundColor3:Color3", "Frame.BackgroundTransparency:number", "Frame.BorderColor3:Color3",
	"Frame.BorderSizePixel:number", "Frame.BorderMode:Enum.BorderMode", "Frame.ClipsDescendants:boolean",
	"Frame.LayoutOrder:number", "Frame.Position:UDim2", "Frame.Rotation:number", "Frame.Size:UDim2",
	"Frame.SizeConstraint:Enum.SizeConstraint", "Frame.Visible:boolean", "Frame.ZIndex:number",
	"Frame.Selectable:boolean", "Frame.SelectionImageObject:Instance:GuiObject", "Frame.NextSelectionLeft:Instance:GuiObject",
	"Frame.NextSelectionRight:Instance:GuiObject", "Frame.SelectionGroup:boolean", "Frame.Interactable:boolean",
	"Frame:TweenPosition()", "Frame:TweenSize()", "Frame:TweenSizeAndPosition()",
	"Frame.InputBegan!", "Frame.InputChanged!", "Frame.InputEnded!", "Frame.MouseEnter!", "Frame.MouseLeave!",
	"Frame.MouseMoved!", "Frame.SelectionGained!", "Frame.SelectionLost!", "Frame.TouchTap!",
	"TextButton.AutoButtonColor:boolean", "TextButton.Modal:boolean", "TextButton.Selected:boolean",
	"TextButton.Activated!", "TextButton.MouseButton1Click!", "TextButton.MouseButton1Down!",
	"TextButton.MouseButton1Up!", "TextButton.MouseButton2Click!", "ImageButton.Activated!",
	"TextLabel.Text:string", "TextLabel.TextColor3:Color3", "TextLabel.TextSize:number",
	"TextLabel.TextScaled:boolean", "TextLabel.TextWrapped:boolean", "TextLabel.RichText:boolean",
	"TextLabel.Font:Enum.Font", "TextLabel.FontFace:Font", "TextLabel.TextTransparency:number",
	"TextLabel.TextStrokeColor3:Color3", "TextLabel.TextStrokeTransparency:number",
	"TextLabel.TextXAlignment:Enum.TextXAlignment", "TextLabel.TextYAlignment:Enum.TextYAlignment",
	"TextLabel.TextTruncate:Enum.TextTruncate", "TextLabel.TextBounds:Vector2", "TextLabel.TextFits:boolean",
	"TextLabel.LineHeight:number", "TextLabel.MaxVisibleGraphemes:number", "TextLabel.ContentText:string",
	"TextBox.ClearTextOnFocus:boolean", "TextBox.PlaceholderText:string", "TextBox.PlaceholderColor3:Color3",
	"TextBox.MultiLine:boolean", "TextBox.TextEditable:boolean", "TextBox.CursorPosition:number",
	"TextBox:CaptureFocus()", "TextBox:ReleaseFocus()", "TextBox:IsFocused()", "TextBox.FocusLost!", "TextBox.Focused!",
	"ImageLabel.Image:string", "ImageLabel.ImageColor3:Color3", "ImageLabel.ImageTransparency:number",
	"ImageLabel.ImageRectOffset:Vector2", "ImageLabel.ImageRectSize:Vector2", "ImageLabel.ScaleType:Enum.ScaleType",
	"ImageLabel.SliceCenter:Rect", "ImageLabel.SliceScale:number", "ImageLabel.TileSize:UDim2",
	"ImageButton.HoverImage:string", "ImageButton.PressedImage:string",
	"ScrollingFrame.CanvasSize:UDim2", "ScrollingFrame.CanvasPosition:Vector2",
	"ScrollingFrame.AutomaticCanvasSize:Enum.AutomaticSize", "ScrollingFrame.AbsoluteCanvasSize:Vector2",
	"ScrollingFrame.AbsoluteWindowSize:Vector2", "ScrollingFrame.ScrollBarThickness:number",
	"ScrollingFrame.ScrollBarImageColor3:Color3", "ScrollingFrame.ScrollBarImageTransparency:number",
	"ScrollingFrame.ScrollingDirection:Enum.ScrollingDirection", "ScrollingFrame.ScrollingEnabled:boolean",
	"ScrollingFrame.ElasticBehavior:Enum.ElasticBehavior", "ScrollingFrame.VerticalScrollBarInset:Enum.ScrollBarInset",
	"ScrollingFrame.HorizontalScrollBarInset:Enum.ScrollBarInset",
	"CanvasGroup.GroupTransparency:number", "CanvasGroup.GroupColor3:Color3",
	"ViewportFrame.CurrentCamera:Instance:Camera",
	-- layer collectors
	"ScreenGui.Enabled:boolean", "ScreenGui.ResetOnSpawn:boolean", "ScreenGui.DisplayOrder:number",
	"ScreenGui.IgnoreGuiInset:boolean", "ScreenGui.ZIndexBehavior:Enum.ZIndexBehavior", "ScreenGui.ScreenInsets:Enum.ScreenInsets",
	"SurfaceGui.Face:Enum.NormalId", "SurfaceGui.SizingMode:Enum.SurfaceGuiSizingMode", "SurfaceGui.PixelsPerStud:number",
	"SurfaceGui.CanvasSize:Vector2", "SurfaceGui.LightInfluence:number", "SurfaceGui.AlwaysOnTop:boolean",
	"SurfaceGui.Adornee:Instance", "BillboardGui.Size:UDim2", "BillboardGui.StudsOffset:Vector3",
	"BillboardGui.AlwaysOnTop:boolean", "BillboardGui.MaxDistance:number", "BillboardGui.Adornee:Instance",
	-- UI components
	"UICorner.CornerRadius:UDim", "UIStroke.Color:Color3", "UIStroke.Thickness:number", "UIStroke.Transparency:number",
	"UIStroke.ApplyStrokeMode:Enum.ApplyStrokeMode", "UIStroke.LineJoinMode:Enum.LineJoinMode", "UIStroke.Enabled:boolean",
	"UIGradient.Color:ColorSequence", "UIGradient.Transparency:NumberSequence", "UIGradient.Rotation:number",
	"UIGradient.Offset:Vector2", "UIGradient.Enabled:boolean",
	"UIPadding.PaddingTop:UDim", "UIPadding.PaddingBottom:UDim", "UIPadding.PaddingLeft:UDim", "UIPadding.PaddingRight:UDim",
	"UIScale.Scale:number", "UIFlexItem.FlexMode:Enum.UIFlexMode", "UIFlexItem.GrowRatio:number", "UIFlexItem.ShrinkRatio:number",
	"UIListLayout.Padding:UDim", "UIListLayout.FillDirection:Enum.FillDirection",
	"UIListLayout.HorizontalAlignment:Enum.HorizontalAlignment", "UIListLayout.VerticalAlignment:Enum.VerticalAlignment",
	"UIListLayout.SortOrder:Enum.SortOrder", "UIListLayout.AbsoluteContentSize:Vector2", "UIListLayout.Wraps:boolean",
	"UIListLayout.HorizontalFlex:Enum.UIFlexAlignment", "UIListLayout.VerticalFlex:Enum.UIFlexAlignment",
	"UIGridLayout.CellSize:UDim2", "UIGridLayout.CellPadding:UDim2", "UIGridLayout.FillDirectionMaxCells:number",
	"UIGridLayout.StartCorner:Enum.StartCorner", "UIGridLayout.AbsoluteContentSize:Vector2",
	"UISizeConstraint.MinSize:Vector2", "UISizeConstraint.MaxSize:Vector2",
	"UITextSizeConstraint.MinTextSize:number", "UITextSizeConstraint.MaxTextSize:number",
	"UIAspectRatioConstraint.AspectRatio:number", "UIAspectRatioConstraint.AspectType:Enum.AspectType",
	"UIAspectRatioConstraint.DominantAxis:Enum.DominantAxis",
	"UIPageLayout:JumpTo()", "UIPageLayout:Next()", "UIPageLayout:Previous()",
	-- GuiService / StarterGui / PlayerGui
	"GuiService.SelectedObject:Instance:GuiObject", "GuiService:GetGuiInset()", "GuiService.MenuOpened!",
	"StarterGui:SetCore()", "StarterGui:GetCore()", "StarterGui:SetCoreGuiEnabled()", "StarterGui:GetCoreGuiEnabled()",
	-- parts / world
	"Part.Anchored:boolean", "Part.CanCollide:boolean", "Part.CanQuery:boolean", "Part.CanTouch:boolean",
	"Part.CastShadow:boolean", "Part.CFrame:CFrame", "Part.Position:Vector3", "Part.Orientation:Vector3",
	"Part.Size:Vector3", "Part.Color:Color3", "Part.BrickColor:BrickColor", "Part.Material:Enum.Material",
	"Part.Transparency:number", "Part.Reflectance:number", "Part.Shape:Enum.PartType", "Part.TopSurface:Enum.SurfaceType",
	"Part.BottomSurface:Enum.SurfaceType", "Part.Massless:boolean", "Part.Locked:boolean", "Part.CollisionGroup:string",
	"Part.AssemblyLinearVelocity:Vector3", "Part.AssemblyAngularVelocity:Vector3",
	"Part.CustomPhysicalProperties:PhysicalProperties", "Part:GetMass()", "Part:GetTouchingParts()",
	"Part:ApplyImpulse()", "Part:SetNetworkOwner()", "Part:GetPivot()", "Part:PivotTo()", "Part.Touched!", "Part.TouchEnded!",
	"SpawnLocation.Duration:number", "SpawnLocation.Neutral:boolean", "SpawnLocation.Enabled:boolean",
	"SpawnLocation.AllowTeamChangeOnTouch:boolean", "SpawnLocation.TeamColor:BrickColor",
	"MeshPart.MeshId:string", "MeshPart.TextureID:string",
	"Model.PrimaryPart:Instance:BasePart", "Model.ModelStreamingMode:Enum.ModelStreamingMode", "Model.WorldPivot:CFrame",
	"Model:GetBoundingBox()", "Model:GetExtentsSize()", "Model:MoveTo()", "Model:PivotTo()", "Model:GetPivot()",
	"Model:SetPrimaryPartCFrame()", "Model:ScaleTo()", "Model:GetScale()",
	"Workspace.CurrentCamera:Instance:Camera", "Workspace.Gravity:number", "Workspace.DistributedGameTime:number",
	"Workspace.Terrain:Instance:Terrain", "Workspace:Raycast()", "Workspace:GetPartBoundsInBox()",
	"Workspace:GetPartBoundsInRadius()", "Workspace:GetPartsInPart()", "Workspace:GetServerTimeNow()",
	"Camera.CFrame:CFrame", "Camera.FieldOfView:number", "Camera.ViewportSize:Vector2", "Camera.CameraType:Enum.CameraType",
	"Camera.CameraSubject:Instance", "Camera.Focus:CFrame", "Camera:WorldToViewportPoint()", "Camera:WorldToScreenPoint()",
	"Camera:ViewportPointToRay()", "Camera:ScreenPointToRay()",
	"Attachment.Position:Vector3", "Attachment.WorldPosition:Vector3", "Attachment.CFrame:CFrame", "Attachment.WorldCFrame:CFrame",
	"Weld.C0:CFrame", "Weld.C1:CFrame", "Weld.Part0:Instance:BasePart", "Weld.Part1:Instance:BasePart",
	"Motor6D.Transform:CFrame", "WeldConstraint.Part0:Instance:BasePart", "WeldConstraint.Enabled:boolean",
	"PointLight.Brightness:number", "PointLight.Range:number", "PointLight.Color:Color3", "PointLight.Shadows:boolean",
	"PointLight.Enabled:boolean", "SpotLight.Angle:number", "SurfaceLight.Face:Enum.NormalId",
	"Decal.Texture:string", "Decal.Face:Enum.NormalId", "Decal.Transparency:number", "Decal.Color3:Color3",
	"Texture.StudsPerTileU:number", "Highlight.FillColor:Color3", "Highlight.OutlineTransparency:number",
	"Highlight.DepthMode:Enum.HighlightDepthMode", "ParticleEmitter.Rate:number", "ParticleEmitter.Lifetime:NumberRange",
	"ParticleEmitter.Size:NumberSequence", "ParticleEmitter.Color:ColorSequence", "ParticleEmitter:Emit()",
	"Beam.Width0:number", "Beam.Attachment0:Instance:Attachment", "Trail.Lifetime:number",
	-- Lighting
	"Lighting.Ambient:Color3", "Lighting.OutdoorAmbient:Color3", "Lighting.Brightness:number", "Lighting.ClockTime:number",
	"Lighting.GeographicLatitude:number", "Lighting.GlobalShadows:boolean", "Lighting.ExposureCompensation:number",
	"Lighting.EnvironmentDiffuseScale:number", "Lighting.EnvironmentSpecularScale:number", "Lighting.ShadowSoftness:number",
	"Lighting.TimeOfDay:string", "Lighting.FogEnd:number", "Lighting:GetMinutesAfterMidnight()",
	"Atmosphere.Density:number", "Atmosphere.Offset:number", "Atmosphere.Color:Color3", "Atmosphere.Decay:Color3",
	"Atmosphere.Glare:number", "Atmosphere.Haze:number", "ColorCorrectionEffect.TintColor:Color3",
	"ColorCorrectionEffect.Contrast:number", "ColorCorrectionEffect.Saturation:number", "ColorCorrectionEffect.Brightness:number",
	"BloomEffect.Intensity:number", "BloomEffect.Threshold:number", "SunRaysEffect.Spread:number", "BlurEffect.Size:number",
	"Sky.StarCount:number", "Sky.SkyboxUp:string",
	-- sound / prompts / characters
	"Sound.SoundId:string", "Sound.Volume:number", "Sound.Looped:boolean", "Sound.Playing:boolean",
	"Sound.PlaybackSpeed:number", "Sound.TimePosition:number", "Sound.IsPlaying:boolean", "Sound:Play()", "Sound:Stop()",
	"Sound:Pause()", "Sound:Resume()", "Sound.Ended!", "Sound.Loaded!",
	"ProximityPrompt.ActionText:string", "ProximityPrompt.ObjectText:string", "ProximityPrompt.HoldDuration:number",
	"ProximityPrompt.MaxActivationDistance:number", "ProximityPrompt.KeyboardKeyCode:Enum.KeyCode",
	"ProximityPrompt.RequiresLineOfSight:boolean", "ProximityPrompt.Triggered!", "ProximityPrompt.TriggerEnded!",
	"ProximityPromptService.PromptTriggered!", "ClickDetector.MaxActivationDistance:number", "ClickDetector.MouseClick!",
	"Humanoid.Health:number", "Humanoid.MaxHealth:number", "Humanoid.WalkSpeed:number", "Humanoid.JumpPower:number",
	"Humanoid.JumpHeight:number", "Humanoid.HipHeight:number", "Humanoid.DisplayName:string", "Humanoid.RootPart:Instance:BasePart",
	"Humanoid.MoveDirection:Vector3", "Humanoid.Sit:boolean", "Humanoid:MoveTo()", "Humanoid:TakeDamage()",
	"Humanoid:ChangeState()", "Humanoid:GetState()", "Humanoid:EquipTool()", "Humanoid:UnequipTools()",
	"Humanoid.Died!", "Humanoid.HealthChanged!", "Humanoid.MoveToFinished!", "Humanoid.StateChanged!",
	"Animator:LoadAnimation()", "Animation.AnimationId:string", "AnimationTrack:Play()", "AnimationTrack:Stop()",
	"Tool.ToolTip:string", "Tool.Equipped!", "Tool.Activated!",
	-- values / scripts / remotes / tweens
	"IntValue.Value:number", "NumberValue.Value:number", "StringValue.Value:string", "BoolValue.Value:boolean",
	"ObjectValue.Value:Instance", "Vector3Value.Value:Vector3", "CFrameValue.Value:CFrame", "Color3Value.Value:Color3",
	"Script.Enabled:boolean", "Script.Disabled:boolean", "LocalScript.Enabled:boolean",
	"RemoteEvent:FireServer()", "RemoteEvent:FireClient()", "RemoteEvent:FireAllClients()", "RemoteEvent.OnServerEvent!",
	"RemoteEvent.OnClientEvent!", "UnreliableRemoteEvent:FireServer()", "RemoteFunction:InvokeServer()",
	"RemoteFunction:InvokeClient()", "RemoteFunction.OnServerInvoke:function", "RemoteFunction.OnClientInvoke:function",
	"BindableEvent:Fire()", "BindableEvent.Event!", "BindableFunction:Invoke()", "BindableFunction.OnInvoke:function",
	"Tween:Play()", "Tween:Pause()", "Tween:Cancel()", "Tween.Completed!", "Tween.PlaybackState:Enum.PlaybackState",
	"TweenService:Create()", "TweenService:GetValue()",
	-- players / services
	"Players.LocalPlayer:Instance:Player", "Players.MaxPlayers:number", "Players.CharacterAutoLoads:boolean",
	"Players:GetPlayers()", "Players:GetPlayerByUserId()", "Players:GetPlayerFromCharacter()",
	"Players:GetUserThumbnailAsync()", "Players:GetNameFromUserIdAsync()", "Players:GetUserIdFromNameAsync()",
	"Players:GetFriendsAsync()", "Players.PlayerAdded!", "Players.PlayerRemoving!",
	"Player.UserId:number", "Player.DisplayName:string", "Player.AccountAge:number", "Player.LocaleId:string",
	"Player.MembershipType:Enum.MembershipType", "Player.Character:Instance:Model", "Player.Team:Instance:Team",
	"Player.RespawnLocation:Instance:SpawnLocation", "Player:Kick()", "Player:LoadCharacter()", "Player:GetMouse()",
	"Player:IsInGroup()", "Player:GetRankInGroup()", "Player.CharacterAdded!", "Player.CharacterRemoving!", "Player.Chatted!",
	"RunService:IsServer()", "RunService:IsClient()", "RunService:IsStudio()", "RunService:BindToRenderStep()",
	"RunService:UnbindFromRenderStep()", "RunService.Heartbeat!", "RunService.RenderStepped!", "RunService.Stepped!",
	"RunService.PreSimulation!", "RunService.PostSimulation!", "RunService.PreRender!",
	"UserInputService.TouchEnabled:boolean", "UserInputService.KeyboardEnabled:boolean", "UserInputService.MouseEnabled:boolean",
	"UserInputService.GamepadEnabled:boolean", "UserInputService.MouseBehavior:Enum.MouseBehavior",
	"UserInputService:GetLastInputType()", "UserInputService:GetFocusedTextBox()", "UserInputService:IsKeyDown()",
	"UserInputService:GetMouseLocation()", "UserInputService.InputBegan!", "UserInputService.InputEnded!",
	"UserInputService.InputChanged!", "UserInputService.LastInputTypeChanged!", "UserInputService.JumpRequest!",
	"InputObject.KeyCode:Enum.KeyCode", "InputObject.UserInputType:Enum.UserInputType",
	"InputObject.UserInputState:Enum.UserInputState", "InputObject.Position:Vector3", "InputObject.Delta:Vector3",
	"ContextActionService:BindAction()", "ContextActionService:UnbindAction()", "CollectionService:GetTagged()",
	"CollectionService:AddTag()", "CollectionService:GetInstanceAddedSignal()", "Debris:AddItem()",
	"HttpService:JSONEncode()", "HttpService:JSONDecode()", "HttpService:GenerateGUID()", "HttpService:RequestAsync()",
	"DataStoreService:GetDataStore()", "DataStoreService:GetOrderedDataStore()",
	"DataStoreService:GetRequestBudgetForRequestType()", "DataStore:GetAsync()", "DataStore:SetAsync()",
	"DataStore:UpdateAsync()", "DataStore:RemoveAsync()", "DataStore:IncrementAsync()", "OrderedDataStore:GetSortedAsync()",
	"DataStorePages:GetCurrentPage()", "DataStorePages:AdvanceToNextPageAsync()", "DataStorePages.IsFinished:boolean",
	"MarketplaceService.ProcessReceipt:function", "MarketplaceService:PromptProductPurchase()",
	"MarketplaceService:PromptGamePassPurchase()", "MarketplaceService:UserOwnsGamePassAsync()",
	"MarketplaceService:GetProductInfo()", "MarketplaceService.PromptProductPurchaseFinished!",
	"MarketplaceService.PromptGamePassPurchaseFinished!", "PolicyService:GetPolicyInfoForPlayerAsync()",
	"TextService:GetTextSize()", "TextService:FilterStringAsync()", "BadgeService:UserHasBadgeAsync()",
	"TeleportService:TeleportAsync()", "MessagingService:PublishAsync()", "MessagingService:SubscribeAsync()",
	"MemoryStoreService:GetSortedMap()", "AnalyticsService:LogEconomyEvent()", "AnalyticsService:LogCustomEvent()",
	"AnalyticsService:LogOnboardingFunnelStepEvent()", "AnalyticsService:LogProgressionCompleteEvent()",
	"UserService:GetUserInfosByUserIdsAsync()", "SocialService:PromptGameInvite()", "GroupService:GetGroupInfoAsync()",
	"LocalizationService.RobloxLocaleId:string", "ReplicatedFirst:RemoveDefaultLoadingScreen()",
	"DataModel:GetService()", "DataModel:FindService()", "DataModel:BindToClose()", "DataModel.PlaceId:number",
	"DataModel.JobId:string", "DataModel.GameId:number", "Teams:GetTeams()", "Team.TeamColor:BrickColor",
}

return function(t)
	local db = Classes.build(D, D.Enum)
	local E = D.Enum

	t.test("build is consistent (no problems recorded)", function()
		t.eq(db.problems, {}, table.concat(db.problems, "\n"))
	end)

	t.test("inheritance chains and isA", function()
		t.ok(db.isA("Frame", "GuiObject"))
		t.ok(db.isA("Frame", "GuiBase2d"))
		t.ok(db.isA("Frame", "GuiBase"))
		t.ok(db.isA("Frame", "Instance"))
		t.ok(db.isA("TextButton", "GuiButton"))
		t.ok(db.isA("ImageButton", "GuiButton"))
		t.ok(not db.isA("TextLabel", "GuiButton"))
		t.ok(db.isA("ScreenGui", "LayerCollector"))
		t.ok(not db.isA("ScreenGui", "GuiObject"))
		t.ok(db.isA("SurfaceGui", "SurfaceGuiBase"))
		t.ok(db.isA("Part", "FormFactorPart"))
		t.ok(db.isA("Part", "BasePart"))
		t.ok(db.isA("Part", "PVInstance"))
		t.ok(db.isA("SpawnLocation", "Part"))
		t.ok(db.isA("MeshPart", "TriangleMeshPart"))
		t.ok(db.isA("UnionOperation", "PartOperation"))
		t.ok(db.isA("Workspace", "WorldRoot"))
		t.ok(db.isA("Workspace", "Model"))
		t.ok(not db.isA("Model", "BasePart"))
		t.ok(db.isA("UIListLayout", "UIGridStyleLayout"))
		t.ok(db.isA("UIListLayout", "UILayout"))
		t.ok(db.isA("UISizeConstraint", "UIConstraint"))
		t.ok(db.isA("UICorner", "UIComponent"))
		t.ok(db.isA("LocalScript", "Script"))
		t.ok(db.isA("LocalScript", "BaseScript"))
		t.ok(db.isA("ModuleScript", "LuaSourceContainer"))
		t.ok(not db.isA("ModuleScript", "BaseScript"))
		t.ok(db.isA("RemoteEvent", "BaseRemoteEvent"))
		t.ok(db.isA("UnreliableRemoteEvent", "BaseRemoteEvent"))
		t.ok(db.isA("Motor6D", "JointInstance"))
		t.ok(db.isA("Texture", "Decal"))
		t.ok(db.isA("PointLight", "Light"))
		t.ok(db.isA("IntValue", "ValueBase"))
		t.ok(db.isA("DataModel", "ServiceProvider"))
		t.ok(db.isA("PlayerMouse", "Mouse"))
		t.ok(db.isA("OrderedDataStore", "GlobalDataStore"))
		t.ok(db.isA("DataStorePages", "Pages"))
		t.ok(db.isA("Tween", "TweenBase"))
		t.ok(db.isA("Accessory", "Accoutrement"))
		t.ok(db.isA("Tool", "BackpackItem"))
		t.eq(db.get("Frame").super, "GuiObject")
		t.eq(db.get("TextButton").super, "GuiButton")
		t.eq(db.get("Part").super, "FormFactorPart")
		t.eq(db.get("Instance").super, nil)
		t.eq(db.get("NoSuchClass"), nil)
		t.ok(not db.isA("NoSuchClass", "Instance"))
	end)

	t.test("members merge down the chain, overrides win", function()
		local tb = db.get("TextButton")
		t.ok(tb.props.Name ~= nil, "Instance.Name")
		t.ok(tb.props.AbsoluteSize ~= nil, "GuiBase2d.AbsoluteSize")
		t.ok(tb.props.Visible ~= nil, "GuiObject.Visible")
		t.ok(tb.props.AutoButtonColor ~= nil, "GuiButton.AutoButtonColor")
		t.ok(tb.props.Text ~= nil, "TextButton.Text")
		t.ok(tb.methods.Destroy and tb.methods.TweenSize, "methods merged")
		t.ok(tb.events.ChildAdded and tb.events.MouseEnter and tb.events.Activated, "events merged")
		t.eq(db.get("Frame").props.Selectable.default, false)
		t.eq(db.get("TextButton").props.Selectable.default, true)
		t.eq(db.get("UIListLayout").props.FillDirection.default, E.FillDirection.Vertical)
		t.eq(db.get("UIGridLayout").props.FillDirection.default, E.FillDirection.Horizontal)
		t.ok(db.get("Frame").props.Text == nil, "Frame has no Text")
		t.ok(db.get("Frame").events.Activated == nil, "Frame has no Activated")
		t.ok(db.get("TextLabel").props.TextBounds.readonly, "TextBounds read only")
		t.ok(db.get("Frame").props.AbsoluteSize.readonly, "AbsoluteSize read only")
		t.ok(not db.get("Frame").props.Size.readonly, "Size writable")
		t.ok(db.get("Player").props.UserId.readonly, "UserId read only")
		-- raw() keeps only own members
		t.ok(db.raw("TextButton").props.Visible == nil)
		t.ok(db.raw("GuiObject").props.Visible ~= nil)
		-- cached
		t.ok(db.get("Frame") == db.get("Frame"))
	end)

	t.test("defaults are real Roblox values", function()
		local function def(c, p)
			return db.get(c).props[p].default
		end
		t.eq(def("Frame", "Visible"), true)
		t.eq(def("Frame", "Active"), false)
		t.eq(def("Frame", "BackgroundTransparency"), 0)
		t.eq(def("Frame", "BorderSizePixel"), 1)
		t.eq(def("Frame", "ZIndex"), 1)
		t.eq(def("Frame", "LayoutOrder"), 0)
		t.eq(def("Frame", "Rotation"), 0)
		t.eq(def("Frame", "ClipsDescendants"), false)
		t.ok(def("Frame", "AnchorPoint") == D.Vector2.new(0, 0))
		t.ok(def("Frame", "Position") == D.UDim2.new(0, 0, 0, 0))
		t.ok(def("Frame", "Size") == D.UDim2.new(0, 100, 0, 100))
		t.eq(def("Frame", "AutomaticSize"), E.AutomaticSize.None)
		t.ok(def("TextLabel", "Size") == D.UDim2.new(0, 200, 0, 50))
		t.eq(def("TextLabel", "Text"), "Label")
		t.eq(def("TextButton", "Text"), "Button")
		t.eq(def("TextLabel", "TextScaled"), false)
		t.eq(def("TextLabel", "TextWrapped"), false)
		t.eq(def("TextLabel", "RichText"), false)
		t.eq(def("TextLabel", "TextSize"), 14)
		t.eq(def("TextLabel", "TextTransparency"), 0)
		t.eq(def("TextLabel", "TextStrokeTransparency"), 1)
		t.eq(def("TextLabel", "Font"), E.Font.Legacy)
		t.eq(def("TextLabel", "TextXAlignment"), E.TextXAlignment.Center)
		t.eq(def("TextLabel", "TextYAlignment"), E.TextYAlignment.Center)
		t.eq(def("TextLabel", "TextTruncate"), E.TextTruncate.None)
		t.eq(def("TextButton", "AutoButtonColor"), true)
		t.eq(def("TextButton", "Modal"), false)
		t.eq(def("TextBox", "ClearTextOnFocus"), true)
		t.eq(def("TextBox", "MultiLine"), false)
		t.eq(def("TextBox", "PlaceholderText"), "")
		t.eq(def("ImageLabel", "Image"), "")
		t.eq(def("ImageLabel", "ImageTransparency"), 0)
		t.eq(def("ImageLabel", "ScaleType"), E.ScaleType.Stretch)
		t.ok(def("ScrollingFrame", "CanvasSize") == D.UDim2.new(0, 0, 2, 0))
		t.eq(def("ScrollingFrame", "ScrollBarThickness"), 12)
		t.eq(def("ScrollingFrame", "ScrollingEnabled"), true)
		t.eq(def("ScrollingFrame", "ScrollingDirection"), E.ScrollingDirection.XY)
		t.eq(def("ScreenGui", "ResetOnSpawn"), true)
		t.eq(def("ScreenGui", "Enabled"), true)
		t.eq(def("ScreenGui", "DisplayOrder"), 0)
		t.eq(def("ScreenGui", "IgnoreGuiInset"), false)
		t.eq(def("SurfaceGui", "Face"), E.NormalId.Front)
		t.eq(def("SurfaceGui", "PixelsPerStud"), 50)
		t.eq(def("SurfaceGui", "SizingMode"), E.SurfaceGuiSizingMode.FixedSize)
		t.ok(def("UICorner", "CornerRadius") == D.UDim.new(0, 8))
		t.eq(def("UIStroke", "Thickness"), 1)
		t.eq(def("UIStroke", "ApplyStrokeMode"), E.ApplyStrokeMode.Contextual)
		t.eq(def("UIScale", "Scale"), 1)
		t.eq(def("UIListLayout", "SortOrder"), E.SortOrder.LayoutOrder)
		t.ok(def("UIListLayout", "Padding") == D.UDim.new(0, 0))
		t.ok(def("UIGridLayout", "CellSize") == D.UDim2.new(0, 100, 0, 100))
		t.ok(def("UIGridLayout", "CellPadding") == D.UDim2.new(0, 5, 0, 5))
		t.eq(def("UITextSizeConstraint", "MaxTextSize"), 100)
		t.eq(def("UITextSizeConstraint", "MinTextSize"), 1)
		t.eq(def("UISizeConstraint", "MaxSize").X, math.huge)
		t.eq(def("UIAspectRatioConstraint", "AspectRatio"), 1)
		t.eq(def("Part", "Anchored"), false)
		t.eq(def("Part", "CanCollide"), true)
		t.eq(def("Part", "CanTouch"), true)
		t.eq(def("Part", "CanQuery"), true)
		t.eq(def("Part", "CastShadow"), true)
		t.eq(def("Part", "Transparency"), 0)
		t.eq(def("Part", "Reflectance"), 0)
		t.eq(def("Part", "Massless"), false)
		t.eq(def("Part", "Material"), E.Material.Plastic)
		t.eq(def("Part", "Shape"), E.PartType.Block)
		t.eq(def("Part", "CollisionGroup"), "Default")
		t.ok(def("Part", "Color") == D.Color3.fromRGB(163, 162, 165))
		t.ok(def("Part", "CFrame") == D.CFrame.new())
		t.eq(def("SpawnLocation", "Duration"), 10)
		t.eq(def("SpawnLocation", "Neutral"), true)
		t.eq(def("PointLight", "Range"), 8)
		t.eq(def("PointLight", "Brightness"), 1)
		t.eq(def("PointLight", "Shadows"), false)
		t.eq(def("Camera", "FieldOfView"), 70)
		t.eq(def("Workspace", "Gravity"), 196.2)
		t.eq(def("Lighting", "ClockTime"), 14)
		t.eq(def("Lighting", "TimeOfDay"), "14:00:00")
		t.eq(def("Lighting", "GlobalShadows"), true)
		t.eq(def("Sound", "Volume"), 0.5)
		t.eq(def("Sound", "Looped"), false)
		t.eq(def("Sound", "PlaybackSpeed"), 1)
		t.eq(def("Humanoid", "Health"), 100)
		t.eq(def("Humanoid", "MaxHealth"), 100)
		t.eq(def("Humanoid", "WalkSpeed"), 16)
		t.eq(def("Humanoid", "JumpPower"), 50)
		t.eq(def("ProximityPrompt", "ActionText"), "Interact")
		t.eq(def("ProximityPrompt", "HoldDuration"), 0)
		t.eq(def("ProximityPrompt", "MaxActivationDistance"), 10)
		t.eq(def("ProximityPrompt", "KeyboardKeyCode"), E.KeyCode.E)
		t.eq(def("IntValue", "Value"), 0)
		t.eq(def("StringValue", "Value"), "")
		t.eq(def("BoolValue", "Value"), false)
		t.eq(def("ObjectValue", "Value"), nil)
		t.eq(def("Script", "Enabled"), true)
		t.eq(def("Script", "Disabled"), false)
		t.eq(def("Players", "CharacterAutoLoads"), true)
	end)

	t.test("creatable, abstract and service flags", function()
		for _, n in ipairs({ "Frame", "TextLabel", "TextButton", "TextBox", "ImageLabel", "ImageButton", "ScrollingFrame",
			"ScreenGui", "SurfaceGui", "BillboardGui", "UICorner", "UIStroke", "UIListLayout", "UIGridLayout",
			"UIPadding", "UIScale", "UIGradient", "UIFlexItem", "UISizeConstraint", "UITextSizeConstraint", "Part",
			"WedgePart", "SpawnLocation", "Model", "Folder", "PointLight", "Sound", "ProximityPrompt", "Humanoid",
			"RemoteEvent", "RemoteFunction", "BindableEvent", "BindableFunction", "IntValue", "NumberValue",
			"StringValue", "Script", "LocalScript", "ModuleScript", "Attachment", "Camera", "CanvasGroup" }) do
			local d = db.get(n)
			t.ok(d and d.creatable == true and not d.service, n .. " creatable")
		end
		for _, n in ipairs({ "Instance", "GuiObject", "GuiBase2d", "GuiBase", "GuiButton", "LayerCollector",
			"BasePart", "PVInstance", "FormFactorPart", "UIComponent", "UILayout", "UIGridStyleLayout", "UIConstraint",
			"ValueBase", "BaseScript", "LuaSourceContainer", "Light", "JointInstance", "PostEffect", "WorldRoot",
			"ServiceProvider", "Player", "DataModel", "InputObject", "Tween", "Terrain", "PlayerGui" }) do
			local d = db.get(n)
			t.ok(d and d.creatable == false, n .. " not creatable")
		end
		for _, n in ipairs({ "Players", "Workspace", "RunService", "ReplicatedStorage", "ServerScriptService",
			"ServerStorage", "StarterGui", "StarterPlayer", "StarterPack", "ReplicatedFirst", "Teams", "Chat",
			"TestService", "Lighting", "SoundService", "HttpService", "DataStoreService", "MemoryStoreService",
			"MessagingService", "MarketplaceService", "PolicyService", "TextService", "BadgeService",
			"TeleportService", "LocalizationService", "AnalyticsService", "SocialService", "GroupService",
			"TextChatService", "TweenService", "UserInputService", "GuiService", "ContextActionService",
			"CollectionService", "Debris", "ProximityPromptService", "UserService", "PhysicsService" }) do
			local d = db.get(n)
			t.ok(d and d.service == true and d.creatable == false, n .. " service")
			t.ok(db.services[n] == true, n .. " in services")
		end
		t.ok(db.services.Frame == nil)
		t.ok(db.services.Player == nil)
	end)

	t.test("enum data, enum lookups and enum-typed properties", function()
		t.eq(Enums.KeyCode.E, 101)
		t.eq(Enums.KeyCode.A, 97)
		t.eq(Enums.KeyCode.F1, 282)
		t.eq(Enums.KeyCode.Return, 13)
		t.eq(Enums.KeyCode.ButtonA, 1002)
		t.eq(Enums.Material.Plastic, 256)
		t.eq(Enums.Material.Neon, 288)
		t.eq(Enums.Font.Gotham, 17)
		t.eq(Enums.Font.GothamBold, 19)
		t.eq(Enums.Font.RobotoMono, 41)
		t.eq(Enums.ScrollingDirection.XY, 4)
		t.eq(Enums.HumanoidStateType.Dead, 15)
		t.eq(E.TextXAlignment.Left.Value, 0)
		t.eq(E.TextXAlignment.Center.Value, 2)
		t.eq(E.EasingStyle.Quad.Value, 3)
		t.eq(E.SortOrder.LayoutOrder.Value, 2)
		t.eq(E.UserInputType.Touch.Value, 7)
		t.eq(E.Font.GothamMedium.Value, 18)
		t.eq(E.AutomaticSize.XY.Value, 3)
		t.ok(E.Font:FromName("Merriweather") ~= nil)
		t.ok(E.Font:FromValue(37) == E.Font.PatrickHand)
		t.eq(db.get("TextLabel").props.Font.type, "Enum.Font")
		t.eq(db.get("Frame").props.AutomaticSize.type, "Enum.AutomaticSize")
		for name, items in pairs(Enums) do
			local seen = {}
			for item, v in pairs(items) do
				t.ok(type(v) == "number", name .. "." .. item .. " numeric")
				t.ok(seen[v] == nil, name .. " duplicate value " .. tostring(v) .. " (" .. item .. ")")
				seen[v] = true
			end
		end
	end)

	t.test("table-driven known members", function()
		local count, bad = 0, {}
		for _, spec in ipairs(KNOWN) do
			count += 1
			local cls, prop, ty = string.match(spec, "^(%w+)%.(%w+):(.+)$")
			if cls then
				local d = db.get(cls)
				local p = d and d.props[prop]
				if not p then
					table.insert(bad, spec .. " (missing)")
				elseif p.type ~= ty then
					table.insert(bad, spec .. " (type " .. tostring(p.type) .. ")")
				end
			else
				local c2, m = string.match(spec, "^(%w+):(%w+)%(%)$")
				if c2 then
					local d = db.get(c2)
					if not (d and d.methods[m]) then
						table.insert(bad, spec .. " (missing)")
					end
				else
					local c3, ev = string.match(spec, "^(%w+)%.(%w+)!$")
					local d = c3 and db.get(c3)
					if not (d and d.events[ev]) then
						table.insert(bad, spec .. " (missing)")
					end
				end
			end
		end
		t.ok(count >= 150, "at least 150 members checked, got " .. count)
		t.eq(bad, {})
	end)

	t.test("every class has a known super and enum-typed props name existing enums", function()
		for _, n in ipairs(db.names()) do
			local d = db.get(n)
			if n ~= "Instance" then
				t.ok(db.get(d.super) ~= nil, n .. " super " .. tostring(d.super))
			end
			for pn, p in pairs(d.props) do
				if string.sub(p.type, 1, 5) == "Enum." then
					t.ok(Enums[string.sub(p.type, 6)] ~= nil, n .. "." .. pn .. " " .. p.type)
				end
			end
		end
		local s = db.stats()
		t.ok(s.classes > 150 and s.props > 500 and s.enums > 80, "stats " .. s.classes .. "/" .. s.props .. "/" .. s.enums)
	end)

	t.test("validation on a world: enum assignment, read only, unknown members", function()
		local world = t.world({ classes = db, enums = Enums, strict = "warn" })
		local f = world:inRealm("server", function()
			return world.lib.new("TextLabel")
		end)
		f.TextXAlignment = E.TextXAlignment.Left
		t.eq(f.TextXAlignment, E.TextXAlignment.Left)
		t.eq(f.TextScaled, false)
		t.eq(f.Visible, true)
		t.eq(f.Text, "Label")
		t.throws(function()
			f.TextBounds = D.Vector2.new(1, 1)
		end, "read only")
		t.throws(function()
			f.TextSize = "big"
		end)
		t.throws(function()
			world.lib.new("GuiObject")
		end)
		local before = #world.report.unknown
		f.NotARealProperty = 1
		t.ok(#world.report.unknown > before, "unknown property recorded")
	end)

	-- Diagnostic: boots the real game on the mock with this database and prints what validation reports.
	-- Does nothing unless the runner's filter is exactly "boot-probe":
	--   node tools/luau-node/run.mjs --co tools/rbxmock/tests/run.luau boot-probe
	t.test("boot-probe (diagnostic, runs only with filter boot-probe)", function()
		local Host = require("../Host")
		if Host.args()[1] ~= "boot-probe" then
			return
		end
		local Mock = require("../Mock")
		local world = Mock.new({ root = ".", classes = db, enums = Enums, strict = "warn" })
		world:startServer()
		world:advance(3)
		local p = world:addPlayer({ userId = 101, name = "Rancher101" })
		world:startClient(p)
		world:advance(10)
		for _, u in ipairs(world.report.unknown) do
			print("PROBE unknown " .. tostring(u.kind) .. " " .. tostring(u.class) .. "." .. tostring(u.member) .. " @ " .. tostring(u.where))
		end
		for k, n in pairs(world.report.unimplemented) do
			print("PROBE unimplemented " .. k .. " x" .. n)
		end
		for i, e in ipairs(world.report.errors) do
			if i <= 15 then
				print("PROBE error [" .. tostring(e.realm) .. "] " .. string.sub(tostring(e.message), 1, 300))
			end
		end
		print("PROBE errors=" .. #world.report.errors .. " unknown=" .. #world.report.unknown)
		local s = db.stats()
		print(string.format("PROBE stats classes=%d props=%d methods=%d events=%d enums=%d enumItems=%d services=%d",
			s.classes, s.props, s.methods, s.events, s.enums, s.enumItems, s.services))
	end)
end
