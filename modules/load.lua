local _, namespace = ...

--[[ namespace:IsAddOnEnabled(_addonName_) ![](https://img.shields.io/badge/function-blue)
Checks whether the addon exists, is loadable, and is enabled.
--]]
function namespace:IsAddOnEnabled(name)
	namespace:ArgCheck(name, 1, 'string')
	return C_AddOns.GetAddOnEnableState(name, UnitName('player')) > 0 and (C_AddOns.IsAddOnLoadable(name))
end

local addonCallbacks = {}
--[[ namespace:HookAddOn(_addonName_, _callback_) ![](https://img.shields.io/badge/function-blue)
Registers a hook for when an addon with the name `addonName` loads with a `callback` function.
--]]
function namespace:HookAddOn(addonName, callback)
	namespace:ArgCheck(addonName, 1, 'string')
	namespace:ArgCheck(callback, 2, 'function')

	if C_AddOns.IsAddOnLoaded(addonName) then
		xpcall(callback, geterrorhandler())
	else
		if not addonCallbacks[addonName] then
			addonCallbacks[addonName] = {}
		end

		table.insert(addonCallbacks[addonName], callback)
	end
end

namespace:RegisterEvent('ADDON_LOADED', function(self, addonName)
	local callbacks = addonCallbacks[addonName]
	if callbacks then
		-- addons only load once, so the hooks can be discarded
		addonCallbacks[addonName] = nil

		for _, callback in ipairs(callbacks) do
			xpcall(callback, geterrorhandler())
		end
	end
end)
