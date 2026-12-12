local addonName, namespace = ...

local function onSettingChanged(setting, value)
	namespace:TriggerOptionCallback(setting.variableKey, value)
end

-- local function onOptionChanged(setting, value)
-- 	setting:SetValue(value, true)
-- end

local createCanvas; do
	local canvasMixin = {}
	function canvasMixin:SetDefaultsHandler(callback)
		local button = self:GetParent().Header.DefaultsButton
		button:Show()
		button:SetScript('OnClick', callback)
	end

	function createCanvas(name)
		local frame = CreateFrame('Frame')

		-- replicate header from SettingsListTemplate
		local header = CreateFrame('Frame', nil, frame)
		header:SetPoint('TOPLEFT')
		header:SetPoint('TOPRIGHT')
		header:SetHeight(50)
		frame.Header = header

		local title = header:CreateFontString(nil, 'ARTWORK', 'GameFontHighlightHuge')
		title:SetPoint('TOPLEFT', 7, -22)
		title:SetJustifyH('LEFT')
		title:SetText(string.format('%s - %s', addonName, name))
		header.Title = title

		local defaults = CreateFrame('Button', nil, header, 'UIPanelButtonTemplate')
		defaults:SetPoint('TOPRIGHT', -36, -16)
		defaults:SetSize(96, 22)
		defaults:SetText(SETTINGS_DEFAULTS)
		defaults:Hide()
		header.DefaultsButton = defaults

		local divider = header:CreateTexture(nil, 'ARTWORK')
		divider:SetPoint('TOP', 0, -50)
		divider:SetAtlas('Options_HorizontalDivider', true)

		-- exposed container the addon can use
		local canvas = Mixin(CreateFrame('Frame', nil, frame), canvasMixin)
		canvas:SetPoint('BOTTOMLEFT', 0, 5)
		canvas:SetPoint('BOTTOMRIGHT', -12, 5)
		canvas:SetPoint('TOP', 0, -56)

		return frame, canvas
	end
end

local function formatCustom(fmt, value)
	return fmt:format(value)
end

local function defaultSliderFormatter(value)
	return value
end

local function registerSetting(category, savedvariable, info)
	namespace:ArgCheck(info.key, 3, 'string')
	namespace:ArgCheck(info.title, 3, 'string')
	namespace:ArgCheck(info.type, 3, 'string')
	namespace:ArgCheck(info.requires, 3, 'string|nil')
	namespace:ArgAssert(info.default ~= nil, 3, 'default must be set')

	local uniqueKey = savedvariable .. '_' .. info.key
	local setting = Settings.RegisterAddOnSetting(category, uniqueKey, info.key, _G[savedvariable], type(info.default), info.title, info.default)

	local initializer
	if info.type == 'toggle' then
		initializer = Settings.CreateCheckbox(category, setting, info.tooltip)
	elseif info.type == 'slider' then
		namespace:ArgCheck(info.minValue, 3, 'number')
		namespace:ArgCheck(info.maxValue, 3, 'number')
		namespace:ArgCheck(info.valueFormat, 3, 'string|function|nil')

		local options = Settings.CreateSliderOptions(info.minValue, info.maxValue, info.valueStep or 1)
		if type(info.valueFormat) == 'string' then
			options:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right, GenerateClosure(formatCustom, info.valueFormat))
		elseif type(info.valueFormat) == 'function' then
			options:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right, info.valueFormat)
		else
			options:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right, defaultSliderFormatter)
		end

		initializer = Settings.CreateSlider(category, setting, options, info.tooltip)
	elseif info.type == 'menu' then
		namespace:ArgCheck(info.options, 3, 'table')
		local options = function()
			local container = Settings.CreateControlTextContainer()
			for _, option in next, info.options do
				container:Add(option.value, option.label)
			end
			return container:GetData()
		end

		initializer = Settings.CreateDropdown(category, setting, options, info.tooltip)
	elseif info.type == 'color' then
		initializer = Settings.CreateColorSwatch(category, setting, info.tooltip)
	else
		error('type is invalid') -- TODO: make this prettier
		return
	end

	-- callback when settings change something
	setting:SetValueChangedCallback(onSettingChanged)

	-- callback when we change settings elsewhere
	-- TODO: reconsider this usecase
	-- namespace:RegisterOptionCallback(info.key, GenerateClosure(onOptionChanged, setting))

	-- trigger load callback
	namespace:TriggerOptionCallback(info.key, setting:GetValue())

	return initializer
end

local trackNewSetting; do
	-- Blizzard's own "new" tags are driven by the global NewSettings table, but touching that
	-- taints the game menu, so instead we hook the settings UI and show the tags ourselves
	local newInitializers = {} -- tagged for the whole session, even after being seen
	local unseenCategories = {} -- [category] = {[key] = seenTable}
	local trackedCategories = {} -- categories (and their parents) we manage tags for
	local owner = {}

	local function hasUnseenSettings(category)
		if unseenCategories[category] then
			return true
		end

		for _, subcategory in next, category:GetSubcategories() do
			if unseenCategories[subcategory] then
				return true
			end
		end

		return false
	end

	local function updateSettingTag(frame, initializer)
		if newInitializers[initializer] then
			frame.NewFeature:Show()
		end
	end

	local function updateCategoryTag(button)
		local elementData = button:GetElementData()
		local category = elementData and elementData.data and elementData.data.category
		if not (category and trackedCategories[category] and button.NewFeature) then
			return
		end

		local tag = button.NewFeature
		local isShown = hasUnseenSettings(category) and not not (tag.BGLabel and tag.Label)
		if isShown then
			-- replicate SettingsCategoryListButtonMixin:RefreshNewFeature
			tag.BGLabel:SetPoint('RIGHT', 0.5, -0.5)
			tag.Label:SetPoint('RIGHT', 0, 0)
		end

		tag:SetShown(isShown)
	end

	local hookedButtons = {}
	local function hookCategoryButton(button)
		-- category list buttons get their mixin copied on creation, so hook each instance instead
		if button.RefreshNewFeature and not hookedButtons[button] then
			hookedButtons[button] = true
			hooksecurefunc(button, 'RefreshNewFeature', updateCategoryTag)
			updateCategoryTag(button)
		end
	end

	local function onCategoryButtonInitialized(_, button)
		hookCategoryButton(button)
	end

	local function onCategoryChanged(_, category)
		local keys = unseenCategories[category]
		if keys then
			for key, seen in next, keys do
				seen[key] = true
			end

			unseenCategories[category] = nil

			SettingsPanel:GetCategoryList().ScrollBox:ForEachFrame(updateCategoryTag)
		end
	end

	local isHooked
	local function hookSettingsPanel()
		if isHooked then
			return
		end
		isHooked = true

		-- every control calls SettingsListElementMixin.Init through the mixin table at runtime,
		-- so this covers all setting types, including frames that already exist
		hooksecurefunc(SettingsListElementMixin, 'Init', updateSettingTag)

		local scrollBox = SettingsPanel:GetCategoryList().ScrollBox
		scrollBox:ForEachFrame(hookCategoryButton)
		ScrollUtil.AddInitializedFrameCallback(scrollBox, onCategoryButtonInitialized, owner)

		EventRegistry:RegisterCallback('Settings.CategoryChanged', onCategoryChanged, owner)
	end

	function trackNewSetting(category, initializer, seen, key, markSeen)
		if markSeen then
			seen[key] = true
		elseif not seen[key] then
			newInitializers[initializer] = true

			if not unseenCategories[category] then
				unseenCategories[category] = {}
			end
			unseenCategories[category][key] = seen

			trackedCategories[category] = true
			local parent = category:GetParentCategory()
			if parent then
				trackedCategories[parent] = true
			end

			hookSettingsPanel()
		end
	end
end

local function isSettingEnabled(parentInitializer)
	return not not parentInitializer:GetSetting():GetValue()
end

local function alwaysEnabled()
	return true
end

local settingsCategoryID
local function registerSettings(savedvariable, settings)
	local categoryName = C_AddOns.GetAddOnMetadata(addonName, 'Title')
	local category = Settings.RegisterVerticalLayoutCategory(categoryName)
	Settings.RegisterAddOnCategory(category)
	settingsCategoryID = category:GetID()

	if not _G[savedvariable] then
		-- for some dumb reason RegisterAddOnSetting doesn't initialize the savedvariables table
		_G[savedvariable] = {}
	end

	local seen = _G[savedvariable]._seen
	local markSeen = not seen
	if markSeen then
		-- we don't want to add "new" tags to a freshly installed addon, nor to existing
		-- installs that predate tracking which settings have been seen
		seen = {}
		_G[savedvariable]._seen = seen
	end

	local keys = {}
	local initializers = {}
	local dependents = namespace:T()
	local children = namespace:T()
	for index, setting in next, settings do
		local initializer = registerSetting(category, savedvariable, setting)
		keys[setting.key] = index
		initializers[setting.key] = initializer
		trackNewSetting(category, initializer, seen, setting.key, markSeen)

		if setting.requires then
			dependents[setting.key] = setting.requires
		elseif setting.parent then
			children[setting.key] = setting.parent
		end
	end

	if dependents:count() > 0 then
		for key, requires in next, dependents do
			-- check if there are bad dependencies
			namespace:ArgAssert(not not keys[requires], 2, "setting '%s' can't depend on invalid setting '%s'", key, requires)
			namespace:ArgAssert(settings[keys[requires]].type == 'toggle', 2, "setting '%s' can't depend on a non-toggle setting", key)

			-- depend on "parent" setting
			initializers[key]:SetParentInitializer(initializers[requires], GenerateClosure(isSettingEnabled, initializers[requires]))
		end
	end

	if children:count() > 0 then
		for key, parent in next, children do
			-- check if there are bad dependencies
			namespace:ArgAssert(not not keys[parent], 2, "setting '%s' can't depend on invalid setting '%s'", key, parent)

			-- set "parent" setting
			initializers[key]:SetParentInitializer(initializers[parent], alwaysEnabled)
		end
	end

	-- sub-categories
	for _, info in next, namespace.settingsChildren do
		if info.settings then
			local child = Settings.RegisterVerticalLayoutSubcategory(category, info.name)
			for _, setting in next, info.settings do
				local initializer = registerSetting(child, savedvariable, setting)
				trackNewSetting(child, initializer, seen, setting.key, markSeen)
			end
		elseif info.callback then
			local frame, canvas = createCanvas(info.name)
			Settings.RegisterCanvasLayoutSubcategory(category, frame, info.name)

			-- delay callback until settings are shown
			local shown
			SettingsPanel:HookScript('OnShow', function()
				if not shown then
					info.callback(canvas)
					shown = true
				end
			end)
		end
	end
end

--[[ namespace:RegisterSettings(_savedvariables_, _settings_) ![](https://img.shields.io/badge/function-blue)
Registers a set of `settings` with the interface options panel.  
The values will be stored by the `settings`' objects' `key` in `savedvariables`.

Should be used with the options methods below.

Usage:
```lua
namespace:RegisterSettings('MyAddOnDB', {
    {
        key = 'myToggle',
        type = 'toggle',
        title = 'My Toggle',
        tooltip = 'Longer description of the toggle in a tooltip',
        default = false,
    },
    {
        key = 'mySlider',
        type = 'slider',
        title = 'My Slider',
        tooltip = 'Longer description of the slider in a tooltip',
        default = 0.5,
        minValue = 0.1,
        maxValue = 1.0,
        valueStep = 0.01, -- (optional) step value, defaults to 1
        valueFormat = formatter, -- (optional) callback function or a string for string.format
        requires = 'myToggle', -- (optional) dependency on another setting (must be a "toggle")
    },
    {
        key = 'myMenu',
        type = 'menu',
        title = 'My Menu',
        tooltip = 'Longer description of the menu in a tooltip',
        default = 'key1',
        options = {
            {value = key1, label = 'First option'},
            {value = key2, label = 'Second option'},
            {value = key3, label = 'Third option'},
        },
        parent = 'mySlider', -- (optional) set another setting as its parent (indents this setting)
    },
    {
        key = 'myColor',
        type = 'color',
        title = 'My Color',
        tooltip = 'Longer description of the color in a tooltip',
        default = 'ffff00ff', -- "AARRGGBB" format
    }
})
```
--]]
function namespace:RegisterSettings(savedvariable, settings)
	namespace:ArgCheck(savedvariable, 1, 'string')
	namespace:ArgAssert(not self.registeredVariables, 1, "can't register settings more than once")
	namespace:ArgCheck(settings, 2, 'table')
	self.registeredVariables = savedvariable

	if not self.settingsChildren then
		self.settingsChildren = {}
	end

	-- ensure we only add the settings after savedvariables are available to the client
	local _, isReady = C_AddOns.IsAddOnLoaded(addonName)
	if isReady then
		registerSettings(savedvariable, settings)
	else
		-- don't abuse OnLoad internally
		namespace:RegisterEvent('ADDON_LOADED', function(_, name)
			if name == addonName then
				registerSettings(savedvariable, settings)
				return true -- unregister
			end
		end)
	end
end

--[[ namespace:RegisterSubSettings(_name_, _settings_) ![](https://img.shields.io/badge/function-blue)
Registers a set of `settings` as a sub-category. `name` must be unique.  
The savedvariables will be stored under the main savedvariables in a table entry named after `name`.

The `settings` are identical to that of `namespace:RegisterSettings`.
--]]
function namespace:RegisterSubSettings(name, settings)
	namespace:ArgCheck(name, 1, 'string')
	namespace:ArgAssert(not not self.settingsChildren, 1, "can't register sub-settings without root settings")
	namespace:ArgAssert(not self.settingsChildren[name], 1, "can't register two sub-settings with the same name")
	namespace:ArgCheck(settings, 2, 'table')

	self.settingsChildren[name] = {
		name = name,
		settings = settings,
	}
end

--[[ namespace:RegisterSubSettingsCanvas(_name_, _callback_) ![](https://img.shields.io/badge/function-blue)
Registers a canvas sub-category. This does not handle savedvariables.

`name` must be unique, and `callback` is called with a canvas `frame` as payload.

Canvas frame has a custom method `SetDefaultsHandler` which takes a callback as arg1.
This callback is triggered when the "Defaults" button is clicked.
--]]
function namespace:RegisterSubSettingsCanvas(name, callback)
	namespace:ArgCheck(name, 1, 'string')
	namespace:ArgAssert(not not self.settingsChildren, 1, "can't register sub-settings without root settings")
	namespace:ArgAssert(not self.settingsChildren[name], 1, "can't register two sub-settings with the same name")
	namespace:ArgCheck(callback, 2, 'function')

	self.settingsChildren[name] = {
		name = name,
		callback = callback,
	}
end

--[[ namespace:OpenSettings() ![](https://img.shields.io/badge/function-blue)
Opens the settings panel for this addon.
--]]
function namespace:OpenSettings()
	namespace:Assert(not not settingsCategoryID, 'must register settings first')

	if InCombatLockdown() then
		namespace:Print("Can't open settings this way in combat")
	else
		C_SettingsUtil.OpenSettingsPanel(settingsCategoryID)
	end
end

--[[ namespace:RegisterSettingsSlash(_..._) ![](https://img.shields.io/badge/function-blue)
Wrapper for `namespace:RegisterSlash(...)`, except the callback is provided and will open the settings panel for this addon.
--]]
function namespace:RegisterSettingsSlash(...)
	-- gotta do this dumb shit because `..., callback` is not valid Lua
	local data = {...}
	table.insert(data, function()
		namespace:OpenSettings()
	end)

	namespace:RegisterSlash(unpack(data))
end

--[[ namespace:GetOption(_key_) ![](https://img.shields.io/badge/function-blue)
Returns the value for the given option `key`.
--]]
function namespace:GetOption(key)
	namespace:ArgCheck(key, 1, 'string')
	namespace:Assert(namespace:AreOptionsLoaded(), "options aren't loaded")

	return _G[self.registeredVariables][key]
end

--[[ namespace:SetOption(_key_, _value_) ![](https://img.shields.io/badge/function-blue)
Sets a new `value` to the given options `key`.
--]]
function namespace:SetOption(key, value)
	namespace:ArgCheck(key, 1, 'string')
	namespace:Assert(namespace:AreOptionsLoaded(), "options aren't loaded")
	namespace:ArgAssert(_G[self.registeredVariables][key] ~= nil, 1, "key doesn't exist")

	_G[self.registeredVariables][key] = value -- this circumvents the setting system, bad?
	namespace:TriggerOptionCallback(key, value)
end

--[[ namespace:AreOptionsLoaded() ![](https://img.shields.io/badge/function-blue)
Checks to see if the savedvariables has been loaded in the game.
--]]
function namespace:AreOptionsLoaded()
	return (not not self.registeredVariables) and (not not _G[self.registeredVariables])
end

--[[ namespace:RegisterOptionCallback(_key_, _callback_) ![](https://img.shields.io/badge/function-blue)
Register a `callback` function with the option `key`.
--]]
function namespace:RegisterOptionCallback(key, callback)
	namespace:ArgCheck(key, 1, 'string')
	namespace:ArgCheck(callback, 2, 'function')

	if not self.settingsCallbacks then
		self.settingsCallbacks = {}
	end

	if not self.settingsCallbacks[key] then
		self.settingsCallbacks[key] = {}
	end

	table.insert(self.settingsCallbacks[key], callback)
end

--[[ namespace:TriggerOptionCallback(_key_, _value_) ![](https://img.shields.io/badge/function-blue)
Trigger all registered option callbacks for the given `key`, supplying the `value`.
--]]
function namespace:TriggerOptionCallback(key, value)
	namespace:ArgCheck(key, 1, 'string')

	if self.settingsCallbacks and self.settingsCallbacks[key] then
		for _, callback in next, self.settingsCallbacks[key] do
			xpcall(callback, geterrorhandler(), value)
		end
	end
end

do
	-- sliders aren't supported in menus, so we create our own custom element
	local function resetSlider(frame)
		frame.slider:UnregisterCallback('OnValueChanged', frame)
		frame.slider:Release()
	end

	local function createSlider(root, name, getter, setter, minValue, maxValue, steps, formatter)
		local element = root:CreateButton(name)
		local subMenu = element:CreateFrame()
		subMenu:AddResetter(resetSlider)
		subMenu:AddInitializer(function(frame)
			local slider = frame:AttachTemplate('MinimalSliderWithSteppersTemplate')
			slider:SetPoint('TOPLEFT', 0, -1)
			slider:SetSize(150, 25)
			slider:RegisterCallback('OnValueChanged', setter, frame)
			slider:Init(getter(), minValue, maxValue, (maxValue - minValue) / steps, {
				[MinimalSliderWithSteppersMixin.Label.Right] = formatter or defaultSliderFormatter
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

		-- TODO: menus also has "new feature" flags/textures, see if we can hook into that

		Menu.ModifyMenu('MENU_WORLD_MAP_TRACKING', function(_, root)
			root:CreateDivider()
			root:CreateTitle((addonName:gsub('(%l)(%u)', '%1 %2')) .. HEADER_COLON)

			for _, setting in next, settings do
				local element
				if setting.type == 'toggle' then
					element = root:CreateCheckbox(setting.title, function()
						return namespace:GetOption(setting.key)
					end, function()
						namespace:SetOption(setting.key, not namespace:GetOption(setting.key))
					end)
				elseif setting.type == 'slider' then
					local formatter
					if type(setting.valueFormat) == 'string' then
						formatter = GenerateClosure(formatCustom, setting.valueFormat)
					elseif type(setting.valueFormat) == 'function' then
						formatter = setting.valueFormat
					else
						formatter = defaultSliderFormatter
					end

					element = createSlider(root, setting.title, function()
						return namespace:GetOption(setting.key)
					end, function(_, value)
						namespace:SetOption(setting.key, value)
					end, setting.minValue, setting.maxValue, setting.valueStep or 1, formatter)
				elseif setting.type == 'color' then
					local value = namespace:GetOption(setting.key)
					local r, g, b, a = namespace:CreateColor(value):GetRGBA()
					element = root:CreateColorSwatch(setting.title, colorPickerClick, {
						swatchFunc = GenerateClosure(colorPickerChange, setting),
						opacityFunc = GenerateClosure(colorPickerChange, setting),
						cancelFunc = GenerateClosure(colorPickerReset, setting),
						r = r,
						g = g,
						b = b,
						opacity = a,
						hasOpacity = #value == 8,
					})
				elseif setting.type == 'menu' then
					element = root:CreateButton(setting.title)
					for _, option in next, setting.options do
						element:CreateRadio(
							option.label,
							GenerateClosure(menuGetter, setting),
							GenerateClosure(menuSetter, setting),
							option.value
						)
					end
				end

				if element and setting.tooltip then
					element.tooltip = setting.tooltip
					element:SetOnEnter(menuTooltip)
					element:SetOnLeave(namespace.HideTooltip)
				end
			end
		end)
	end

	--[[ namespace:RegisterMapSettings(_savedvariable_, _settings_) ![](https://img.shields.io/badge/function-blue)
	Registers a set of `settings` to inject into the world map tracking menu.  
	The values will be stored by the `settings`' objects' `key` in `savedvariables`.

	The `settings` object is identical to the one for [namespace:RegisterSetting()](#namespaceregistersettingssavedvariables-settings-).
	--]]
	function namespace:RegisterMapSettings(savedvariable, settings)
		namespace:ArgCheck(savedvariable, 1, 'string')
		namespace:ArgCheck(settings, 2, 'table')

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
end
