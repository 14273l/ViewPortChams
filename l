local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local ContentProvider = game:GetService("ContentProvider")
local Workspace = game:GetService("Workspace")

local LocalPlayer = assert(Players.LocalPlayer, "Run this script on the client.")
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")

local Config = {
	Enabled = true,
	TeamCheck = false,
	MaxDistance = math.huge, -- Studs.
	Color = Color3.fromRGB(255, 255, 255), -- White preserves original colors.
	Transparency = 0, -- 0 = opaque, 1 = invisible.
}

local environment = type(getgenv) == "function" and getgenv() or _G

for _, key in ipairs({"__ViewportChams", "__G2LPlayerESP"}) do
	local previous = environment[key]
	if type(previous) == "table"
		and (previous.Kind == "ViewportChams" or previous.Kind == "G2LPlayerESP")
		and type(previous.Destroy) == "function" then
		previous:Destroy()
	end
end

local function create(className, parent, properties)
	local object = Instance.new(className)
	for property, value in pairs(properties) do
		object[property] = value
	end
	object.Parent = parent
	return object
end

local gui = create("ScreenGui", PlayerGui, {
	Name = "ViewportChams",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
})

local viewport = create("ViewportFrame", gui, {
	Name = "Avatars",
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Size = UDim2.fromScale(1, 1),
	Ambient = Color3.fromRGB(200, 200, 200),
	LightColor = Color3.fromRGB(140, 140, 140),
	LightDirection = Vector3.new(-1, -1, -1),
	ImageColor3 = Config.Color,
	ImageTransparency = math.clamp(Config.Transparency, 0, 1),
	Visible = false,
})

local world = create("WorldModel", viewport, {Name = "AvatarWorld"})
local viewportCamera = create("Camera", viewport, {
	Name = "AvatarCamera",
	CameraType = Enum.CameraType.Scriptable,
	FieldOfViewMode = Enum.FieldOfViewMode.Vertical,
})
viewport.CurrentCamera = viewportCamera

local entries = {}
local connections = {}
local destroyed = false
local renderBound = false
local renderName = "ViewportChams_" .. HttpService:GenerateGUID(false)

local function disconnectAll(list)
	for _, connection in ipairs(list) do
		connection:Disconnect()
	end
	table.clear(list)
end

local function hideModel(entry)
	if entry.Model then
		entry.Model.Parent = nil
	end
end

local function clearModel(entry)
	if entry.Model then
		entry.Model:Destroy()
		entry.Model = nil
	end
	table.clear(entry.Links)
	entry.Dirty = true
	entry.RetryAt = 0
end

local function setCharacter(entry, character)
	if entry.Character == character then
		return
	end
	disconnectAll(entry.CharacterConnections)
	clearModel(entry)
	entry.Character = character

	if character then
		local function markDirty()
			entry.Dirty = true
			entry.RetryAt = 0
		end
		table.insert(entry.CharacterConnections, character.DescendantAdded:Connect(markDirty))
		table.insert(entry.CharacterConnections, character.DescendantRemoving:Connect(markDirty))
	end
end

local partProperties = {
	"Size", "Color", "Material", "MaterialVariant", "Reflectance", "Transparency", "CFrame",
}
local meshPartProperties = table.clone(partProperties)
table.insert(meshPartProperties, "TextureID")

local appearanceProperties = {
	Shirt = {"ShirtTemplate", "Color3"},
	Pants = {"PantsTemplate", "Color3"},
	ShirtGraphic = {"Graphic", "Color3"},
	BodyColors = {
		"HeadColor3", "LeftArmColor3", "RightArmColor3",
		"LeftLegColor3", "RightLegColor3", "TorsoColor3",
	},
	CharacterMesh = {"BodyPart", "MeshId", "BaseTextureId", "OverlayTextureId"},
	Decal = {"Texture", "Color3", "Transparency"},
	Texture = {
		"Texture", "Color3", "Transparency",
		"StudsPerTileU", "StudsPerTileV", "OffsetStudsU", "OffsetStudsV",
	},
	SpecialMesh = {"MeshType", "MeshId", "TextureId", "Scale", "Offset", "VertexColor"},
	FileMesh = {"MeshId", "TextureId", "Scale", "Offset", "VertexColor"},
	BlockMesh = {"Scale", "Offset", "VertexColor"},
	CylinderMesh = {"Scale", "Offset", "VertexColor"},
	Bone = {"CFrame", "Transform"},
	Motor6D = {"C0", "C1", "Transform"},
}

local function isRuntimeObject(object)
	return object:IsA("LuaSourceContainer")
		or object:IsA("Animator")
		or object:IsA("Animation")
		or object:IsA("Sound")
		or object:IsA("ParticleEmitter")
		or object:IsA("Trail")
		or object:IsA("Beam")
		or object:IsA("Fire")
		or object:IsA("Smoke")
		or object:IsA("Sparkles")
		or object:IsA("ForceField")
		or object:IsA("Highlight")
		or object:IsA("LayerCollector")
		or object:IsA("Light")
end

local function linkCharacter(source, copy, links)
	local properties = appearanceProperties[source.ClassName]
	if source:IsA("BasePart") then
		properties = source:IsA("MeshPart") and meshPartProperties or partProperties
	end
	if properties then
		table.insert(links, {Source = source, Copy = copy, Properties = properties})
	end

	local buckets, occurrences = {}, {}
	for _, child in ipairs(copy:GetChildren()) do
		local key = child.ClassName .. "\0" .. child.Name
		if not buckets[key] then
			buckets[key] = {}
		end
		table.insert(buckets[key], child)
	end

	for _, child in ipairs(source:GetChildren()) do
		local key = child.ClassName .. "\0" .. child.Name
		local index = (occurrences[key] or 0) + 1
		occurrences[key] = index
		local bucket = buckets[key]
		local match = bucket and bucket[index]
		if match then
			linkCharacter(child, match, links)
		end
	end
end

local function cloneCharacter(character)
	local originals = character:GetDescendants()
	table.insert(originals, character)
	local changedArchivable = {}

	for _, original in ipairs(originals) do
		if not original.Archivable then
			original.Archivable = true
			table.insert(changedArchivable, original)
		end
	end
	local success, copy = pcall(function()
		return character:Clone()
	end)
	for _, original in ipairs(changedArchivable) do
		original.Archivable = false
	end
	if not success or not copy then
		return nil
	end

	for _, object in ipairs(copy:GetDescendants()) do
		if isRuntimeObject(object) then
			object:Destroy()
		end
	end

	for _, object in ipairs(copy:GetDescendants()) do
		if object:IsA("BasePart") then
			object.Anchored = true
			object.CanCollide = false
			object.CanTouch = false
			object.CanQuery = false
			object.CastShadow = false
			object.LocalTransparencyModifier = 0
			if object.Name == "HumanoidRootPart" then
				object.Transparency = 1
			end
		elseif object:IsA("Humanoid") then
			object.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
			object.AutoRotate = false
			object.BreakJointsOnDeath = false
			object.EvaluateStateMachine = false
		elseif object:IsA("JointInstance") or object:IsA("WeldConstraint") then
			local part0, part1 = object.Part0, object.Part1
			if (part0 and not part0:IsDescendantOf(copy))
				or (part1 and not part1:IsDescendantOf(copy)) then
				object:Destroy()
			end
		end
	end

	return copy
end

local function updatePlayer(player, entry, origin)
	local character = player.Character
	setCharacter(entry, character)

	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = humanoid and (humanoid.RootPart or character:FindFirstChild("HumanoidRootPart"))
	local sameTeam = Config.TeamCheck and not LocalPlayer.Neutral and not player.Neutral
		and LocalPlayer.Team ~= nil and player.Team == LocalPlayer.Team

	if not character or not character:IsDescendantOf(Workspace)
		or not humanoid or humanoid.Health <= 0 or not root or sameTeam then
		hideModel(entry)
		return
	end
	if (origin - root.Position).Magnitude > Config.MaxDistance then
		hideModel(entry)
		return
	end

	if entry.Dirty then
		if os.clock() < entry.RetryAt then
			hideModel(entry)
			return
		end
		local model = cloneCharacter(character)
		if not model then
			hideModel(entry)
			entry.RetryAt = os.clock() + 1
			return
		end
		local links = {}
		linkCharacter(character, model, links)
		clearModel(entry)
		entry.Model = model
		entry.Links = links
		entry.Dirty = false

		task.defer(function()
			if destroyed or entry.Model ~= model then
				return
			end
			pcall(function()
				ContentProvider:PreloadAsync({model})
			end)
		end)
	end

	local model = entry.Model
	if not model then
		return
	end
	for _, link in ipairs(entry.Links) do
		local source, copy = link.Source, link.Copy
		if not source:IsDescendantOf(character) or not copy:IsDescendantOf(model) then
			entry.Dirty = true
			hideModel(entry)
			return
		end
		for _, property in ipairs(link.Properties) do
			local value = source[property]
			if source.Name == "HumanoidRootPart" and property == "Transparency" then
				value = 1
			end
			if copy[property] ~= value then
				copy[property] = value
			end
		end
	end
	model.Parent = world
end

local function disposeEntry(entry)
	disconnectAll(entry.PlayerConnections)
	disconnectAll(entry.CharacterConnections)
	clearModel(entry)
end

local function addPlayer(player)
	if player == LocalPlayer or entries[player] then
		return
	end
	local entry = {
		Character = nil,
		Model = nil,
		Links = {},
		Dirty = true,
		RetryAt = 0,
		PlayerConnections = {},
		CharacterConnections = {},
	}
	entries[player] = entry
	table.insert(entry.PlayerConnections, player.CharacterAdded:Connect(function(character)
		setCharacter(entry, character)
	end))
	table.insert(entry.PlayerConnections, player.CharacterRemoving:Connect(function(character)
		if entry.Character == character then
			setCharacter(entry, nil)
		end
	end))
	table.insert(entry.PlayerConnections, player.CharacterAppearanceLoaded:Connect(function(character)
		if entry.Character == character then
			entry.Dirty = true
			entry.RetryAt = 0
		end
	end))
	setCharacter(entry, player.Character)
end

local function removePlayer(player)
	local entry = entries[player]
	if entry then
		disposeEntry(entry)
		entries[player] = nil
	end
end

local controller = {
	Kind = "ViewportChams",
	Config = Config,
	Gui = gui,
	Viewport = viewport,
}

function controller:Destroy()
	if destroyed then
		return
	end
	destroyed = true
	if renderBound then
		RunService:UnbindFromRenderStep(renderName)
		renderBound = false
	end
	disconnectAll(connections)
	for _, entry in pairs(entries) do
		disposeEntry(entry)
	end
	table.clear(entries)
	gui:Destroy()
	if environment.__ViewportChams == self then
		environment.__ViewportChams = nil
	end
end

table.insert(connections, gui.Destroying:Connect(function()
	controller:Destroy()
end))
table.insert(connections, Players.PlayerAdded:Connect(addPlayer))
table.insert(connections, Players.PlayerRemoving:Connect(removePlayer))
for _, player in ipairs(Players:GetPlayers()) do
	addPlayer(player)
end

RunService:BindToRenderStep(renderName, Enum.RenderPriority.Camera.Value + 1, function()
	if destroyed then
		return
	end
	local camera = Workspace.CurrentCamera
	local transparency = math.clamp(Config.Transparency, 0, 1)
	viewport.Visible = Config.Enabled and camera ~= nil and transparency < 1
	viewport.ImageColor3 = Config.Color
	viewport.ImageTransparency = transparency

	if not viewport.Visible then
		for _, entry in pairs(entries) do
			hideModel(entry)
		end
		return
	end

	viewportCamera.CFrame = camera.CFrame
	viewportCamera.Focus = camera.Focus
	viewportCamera.FieldOfView = camera.FieldOfView
	local localCharacter = LocalPlayer.Character
	local localRoot = localCharacter and localCharacter:FindFirstChild("HumanoidRootPart")
	local origin = localRoot and localRoot.Position or camera.CFrame.Position
	for player, entry in pairs(entries) do
		updatePlayer(player, entry, origin)
	end
end)

renderBound = true
environment.__ViewportChams = controller
return controller
