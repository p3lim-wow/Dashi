local addonName, namespace = ...

local function formatCustom(fmt, value)
	return fmt:format(value)
end

local function defaultSliderFormatter(value)
	return value
end

local function getSliderFormatter(valueFormat)
	if type(valueFormat) == 'string' then
		return GenerateClosure(formatCustom, valueFormat)
	elseif type(valueFormat) == 'function' then
		return valueFormat
	else
		return defaultSliderFormatter
	end
end

-- sliders aren't supported in menus, so we create our own custom element
local function resetSlider(frame)
	frame.slider:UnregisterCallback('OnValueChanged', frame)
	frame.slider:Release()
end

local function createSlider(root, name, getter, setter, minValue, maxValue, valueStep, formatter)
	local element = root:CreateButton(name)
	local subMenu = element:CreateFrame()
	subMenu:AddResetter(resetSlider)
	subMenu:AddInitializer(function(frame)
		local slider = frame:AttachTemplate('MinimalSliderWithSteppersTemplate')
		slider:SetPoint('TOPLEFT', 0, -1)
		slider:SetSize(150, 25)
		slider:RegisterCallback('OnValueChanged', setter, frame)
		slider:Init(getter(), minValue, maxValue, (maxValue - minValue) / valueStep, {
			[MinimalSliderWithSteppersMixin.Label.Right] = formatter
		})
		frame.slider = slider -- ref for resetter

		local pad = 30 -- for the label
		return slider:GetWidth() + pad, slider:GetHeight()
	end)

	return element
end

local function colorPickerClick(data)
	ColorPickerFrame:SetupColorPickerAndShow(data)
end
local function colorPickerChange(setting)
	local r, g, b = ColorPickerFrame:GetColorRGB()
	if #setting.default == 8 then
		local a = ColorPickerFrame:GetColorAlpha()
		namespace:SetOption(setting.key, namespace:CreateColor(r, g, b, a):GenerateHexColor())
	else
		namespace:SetOption(setting.key, namespace:CreateColor(r, g, b):GenerateHexColorNoAlpha())
	end
end
local function colorPickerReset(setting, previousColor)
	local color = namespace:CreateColor(previousColor)
	if #setting.default == 8 then
		namespace:SetOption(setting.key, color:GenerateHexColor())
	else
		namespace:SetOption(setting.key, color:GenerateHexColorNoAlpha())
	end
end

local function menuGetter(setting, value)
	return namespace:GetOption(setting.key) == value
end
local function menuSetter(setting, value)
	namespace:SetOption(setting.key, value)
end

-- the keys of this table define which setting types are valid
local createElement = {}
function createElement.toggle(root, setting)
	return root:CreateCheckbox(setting.title, function()
		return namespace:GetOption(setting.key)
	end, function()
		namespace:SetOption(setting.key, not namespace:GetOption(setting.key))
	end)
end

function createElement.slider(root, setting)
	return createSlider(root, setting.title, function()
		return namespace:GetOption(setting.key)
	end, function(_, value)
		namespace:SetOption(setting.key, value)
	end, setting.minValue, setting.maxValue, setting.valueStep or 1, getSliderFormatter(setting.valueFormat))
end

function createElement.color(root, setting)
	local value = namespace:GetOption(setting.key)
	local r, g, b, a = namespace:CreateColor(value):GetRGBA()
	return root:CreateColorSwatch(setting.title, colorPickerClick, {
		swatchFunc = GenerateClosure(colorPickerChange, setting),
		opacityFunc = GenerateClosure(colorPickerChange, setting),
		cancelFunc = GenerateClosure(colorPickerReset, setting),
		r = r,
		g = g,
		b = b,
		opacity = a,
		hasOpacity = #value == 8,
	})
end

function createElement.menu(root, setting)
	local element = root:CreateButton(setting.title)
	for _, option in next, setting.options do
		element:CreateRadio(
			option.label,
			GenerateClosure(menuGetter, setting),
			GenerateClosure(menuSetter, setting),
			option.value
		)
	end
	return element
end

local function menuTooltip(button, element)
	-- copied logic from MENU_WORLD_MAP_TRACKING filters
	local tooltip = namespace:GetTooltip()
	tooltip:ClearAllPoints()
	tooltip:SetPoint('RIGHT', button, 'LEFT', -3, 0)
	tooltip:SetOwner(button, 'ANCHOR_PRESERVE')
	tooltip:ClearLines()
	tooltip:AddLine(element.text, 1, 1, 1)
	tooltip:AddLine(element.tooltip, nil, nil, nil, true)
	tooltip:Show()
end

local function isRequirementEnabled(setting)
	return not not namespace:GetOption(setting.requires)
end

local function attachNewFeature(seen, key, button)
	-- replicate the "new" filters in MENU_WORLD_MAP_TRACKING, but anchor to the button since
	-- not all element types have a checkbox texture to anchor to
	local tag = MenuTemplates.AttachNewFeatureFrame(button)
	tag:SetPoint('RIGHT', button, 'LEFT')

	-- the tag stays for the rest of the session, just like in the settings panel
	seen[key] = true
end

local function registerMapSettings(savedvariable, settings)
	if not namespace.registeredVariables then
		-- these savedvariables are not handled by other means, let's deal with defaults and
		-- merging ourselves
		if not _G[savedvariable] then
			_G[savedvariable] = {}
		end

		for _, setting in next, settings do
			-- merge or default
			if _G[savedvariable][setting.key] == nil then
				_G[savedvariable][setting.key] = setting.default
			end
		end

		namespace.registeredVariables = savedvariable
	end

	local seen, markSeen = namespace.getSeenSettings(namespace.registeredVariables)
	local newKeys = {}
	for _, setting in next, settings do
		if markSeen then
			seen[setting.key] = true
		elseif not seen[setting.key] then
			newKeys[setting.key] = true
		end
	end

	Menu.ModifyMenu('MENU_WORLD_MAP_TRACKING', function(_, root)
		root:CreateDivider()
		root:CreateTitle((addonName:gsub('(%l)(%u)', '%1 %2')) .. HEADER_COLON)

		for _, setting in next, settings do
			local element = createElement[setting.type](root, setting)

			if setting.tooltip then
				element.tooltip = setting.tooltip
				element:SetOnEnter(menuTooltip)
				element:SetOnLeave(namespace.HideTooltip)
			end

			if setting.requires then
				-- toggles refresh the menu when clicked, so this updates live
				element:SetEnabled(GenerateClosure(isRequirementEnabled, setting))
			end

			if newKeys[setting.key] then
				element:AddInitializer(GenerateClosure(attachNewFeature, seen, setting.key))
			end
		end
	end)
end

--[[ namespace:RegisterMapSettings(_savedvariable_, _settings_) ![](https://img.shields.io/badge/function-blue)
Registers a set of `settings` to inject into the world map tracking menu.  
The values will be stored by the `settings`' objects' `key` in `savedvariables`.

The `settings` object is identical to the one for [namespace:RegisterSettings()](#namespaceregistersettingssavedvariables-settings-), except `parent` is ignored since menus can't indent elements.

If used together with `namespace:RegisterSettings()`, the `savedvariable` must be the same.
--]]
function namespace:RegisterMapSettings(savedvariable, settings)
	namespace:ArgCheck(savedvariable, 1, 'string')
	namespace:ArgAssert(not self.registeredVariables or self.registeredVariables == savedvariable, 1, "savedvariable must match the one used for settings")
	namespace:ArgCheck(settings, 2, 'table')

	-- validate up front, the settings aren't registered until the addon has loaded
	local types = {}
	for _, setting in next, settings do
		namespace:ArgCheck(setting.key, 2, 'string')
		namespace:ArgCheck(setting.title, 2, 'string')
		namespace:ArgCheck(setting.type, 2, 'string')
		namespace:ArgCheck(setting.tooltip, 2, 'string|nil')
		namespace:ArgCheck(setting.requires, 2, 'string|nil')
		namespace:ArgAssert(setting.default ~= nil, 2, "setting '%s' must have a default", setting.key)
		namespace:ArgAssert(not not createElement[setting.type], 2, "setting '%s' has invalid type '%s'", setting.key, setting.type)

		if setting.type == 'slider' then
			namespace:ArgCheck(setting.minValue, 2, 'number')
			namespace:ArgCheck(setting.maxValue, 2, 'number')
			namespace:ArgCheck(setting.valueStep, 2, 'number|nil')
			namespace:ArgCheck(setting.valueFormat, 2, 'string|function|nil')
		elseif setting.type == 'menu' then
			namespace:ArgCheck(setting.options, 2, 'table')
		end

		types[setting.key] = setting.type
	end

	-- dependencies can point at settings defined later in the list
	for _, setting in next, settings do
		if setting.requires then
			namespace:ArgAssert(types[setting.requires] == 'toggle', 2, "setting '%s' can't depend on a missing or non-toggle setting '%s'", setting.key, setting.requires)
		end
	end

	-- ensure we only add the settings after savedvariables are available to the client
	local _, isReady = C_AddOns.IsAddOnLoaded(addonName)
	if isReady then
		registerMapSettings(savedvariable, settings)
	else
		-- don't abuse OnLoad internally
		namespace:RegisterEvent('ADDON_LOADED', function(_, name)
			if name == addonName then
				registerMapSettings(savedvariable, settings)
				return true -- unregister
			end
		end)
	end
end
