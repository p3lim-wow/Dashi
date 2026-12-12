local _, namespace = ...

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
