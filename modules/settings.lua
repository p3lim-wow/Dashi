local addonName, namespace = ...

local function onSettingChanged(setting, value)
	namespace:TriggerOptionCallback(setting.variableKey, value)
end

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

local function getSliderFormatter(valueFormat)
	if type(valueFormat) == 'string' then
		return GenerateClosure(formatCustom, valueFormat)
	elseif type(valueFormat) == 'function' then
		return valueFormat
	else
		return defaultSliderFormatter
	end
end

-- the keys of this table define which setting types are valid
local createInitializer = {}
function createInitializer.toggle(category, setting, info)
	return Settings.CreateCheckbox(category, setting, info.tooltip)
end

function createInitializer.slider(category, setting, info)
	local options = Settings.CreateSliderOptions(info.minValue, info.maxValue, info.valueStep or 1)
	options:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right, getSliderFormatter(info.valueFormat))

	return Settings.CreateSlider(category, setting, options, info.tooltip)
end

function createInitializer.menu(category, setting, info)
	local options = function()
		local container = Settings.CreateControlTextContainer()
		for _, option in next, info.options do
			container:Add(option.value, option.label)
		end
		return container:GetData()
	end

	return Settings.CreateDropdown(category, setting, options, info.tooltip)
end

function createInitializer.color(category, setting, info)
	return Settings.CreateColorSwatch(category, setting, info.tooltip)
end

local function registerSetting(category, savedvariable, info)
	namespace:ArgCheck(info.key, 3, 'string')
	namespace:ArgCheck(info.title, 3, 'string')
	namespace:ArgCheck(info.type, 3, 'string')
	namespace:ArgCheck(info.requires, 3, 'string|nil')
	namespace:ArgAssert(info.default ~= nil, 3, 'default must be set')
	namespace:ArgAssert(not not createInitializer[info.type], 3, "setting '%s' has invalid type '%s'", info.key, info.type)

	-- validate everything before registering, so a bad setting doesn't leave a half-registered one
	if info.type == 'slider' then
		namespace:ArgCheck(info.minValue, 3, 'number')
		namespace:ArgCheck(info.maxValue, 3, 'number')
		namespace:ArgCheck(info.valueFormat, 3, 'string|function|nil')
	elseif info.type == 'menu' then
		namespace:ArgCheck(info.options, 3, 'table')
	end

	local uniqueKey = savedvariable .. '_' .. info.key
	local setting = Settings.RegisterAddOnSetting(category, uniqueKey, info.key, _G[savedvariable], type(info.default), info.title, info.default)
	local initializer = createInitializer[info.type](category, setting, info)

	-- callback when settings change something
	setting:SetValueChangedCallback(onSettingChanged)

	-- trigger load callback
	namespace:TriggerOptionCallback(info.key, setting:GetValue())

	return initializer
end

local getSeenSettings; do
	local seenStates = {}
	function getSeenSettings(savedvariable)
		local state = seenStates[savedvariable]
		if not state then
			if not _G[savedvariable] then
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

			state = {seen = seen, markSeen = markSeen}
			seenStates[savedvariable] = state
		end

		return state.seen, state.markSeen
	end

	namespace.getSeenSettings = getSeenSettings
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

local function registerCategorySettings(category, savedvariable, settings, seen, markSeen)
	local keys = {}
	local initializers = {}
	local dependents = {}
	local children = {}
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

	-- dependencies are resolved within the category, settings in other categories aren't visible
	for key, requires in next, dependents do
		-- check if there are bad dependencies
		namespace:ArgAssert(not not keys[requires], 2, "setting '%s' can't depend on invalid setting '%s'", key, requires)
		namespace:ArgAssert(settings[keys[requires]].type == 'toggle', 2, "setting '%s' can't depend on a non-toggle setting", key)

		-- depend on "parent" setting
		initializers[key]:SetParentInitializer(initializers[requires], GenerateClosure(isSettingEnabled, initializers[requires]))
	end

	for key, parent in next, children do
		-- check if there are bad dependencies
		namespace:ArgAssert(not not keys[parent], 2, "setting '%s' can't depend on invalid setting '%s'", key, parent)

		-- set "parent" setting
		initializers[key]:SetParentInitializer(initializers[parent], alwaysEnabled)
	end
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

	local seen, markSeen = getSeenSettings(savedvariable)
	registerCategorySettings(category, savedvariable, settings, seen, markSeen)

	-- sub-categories
	for _, info in next, namespace.settingsChildren do
		if info.settings then
			local child = Settings.RegisterVerticalLayoutSubcategory(category, info.name)
			registerCategorySettings(child, savedvariable, info.settings, seen, markSeen)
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
The savedvariables will be stored in the main savedvariables alongside the root settings, so `key`s must be unique across all settings.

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
