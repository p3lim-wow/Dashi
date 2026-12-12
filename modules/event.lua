local addonName, namespace = ...

--[[ namespace.eventMixin ![](https://img.shields.io/badge/object-teal)
A multi-purpose [event](https://warcraft.wiki.gg/wiki/Events)-[mixin](https://warcraft.wiki.gg/wiki/API:Mixin).

These methods are mixed into `namespace`, and thus are available directly, e.g:

```lua
namespace:RegisterEvent('BAG_UPDATE', function(self, ...)
    -- do something
end)
```
--]]

local eventMixin = {}

local IsEventValid, IsUnitEventValid, IsEventUnitValid; do
	local validateEvent
	if namespace:IsRetail() then
		validateEvent = C_EventUtils.IsEventValid
	else
		local eventValidator = CreateFrame('Frame')
		function validateEvent(event)
			local isValid = pcall(eventValidator.RegisterEvent, eventValidator, event)
			if isValid then
				eventValidator:UnregisterEvent(event)
			end
			return isValid
		end
	end

	-- event validity doesn't change during a session, and this is queried for every missing key
	-- lookup on the namespace (see __index below), so cache the results
	local validEvents = {}
	function IsEventValid(event)
		if validEvents[event] == nil then
			validEvents[event] = validateEvent(event)
		end
		return validEvents[event]
	end

	local unitEventValidator = CreateFrame('Frame')
	function IsUnitEventValid(event, unit)
		-- C_EventUtils.IsEventValid doesn't cover unit events, so we'll have to do this the old fashioned way
		local isValid = pcall(unitEventValidator.RegisterUnitEvent, unitEventValidator, event, unit)
		if isValid then
			unitEventValidator:UnregisterEvent(event)
		end
		return isValid
	end

	local unitValidator = CreateFrame('Frame')
	function IsEventUnitValid(unit)
		local success = pcall(unitValidator.RegisterUnitEvent, unitValidator, 'UNIT_HEALTH', unit)
		if not success then
			return false
		end

		local isRegistered, registeredUnit = unitValidator:IsEventRegistered('UNIT_HEALTH')
		unitValidator:UnregisterEvent('UNIT_HEALTH')

		return isRegistered and registeredUnit == unit
	end
end

local unregisterAllUnitEvents -- defined in the unit events block

do -- regular events
	local eventCallbacks = {}

	-- internal dispatch without argument validation, used for events fired by the game
	local function triggerEvent(event, ...)
		local callbacksForEvent = eventCallbacks[event]
		if callbacksForEvent then
			for _, data in next, callbacksForEvent do
				local success, ret = xpcall(data.callback, geterrorhandler(), data.owner, ...)
				if success and ret then
					-- callbacks can unregister themselves by returning truthy,
					eventMixin.UnregisterEvent(data.owner, event, data.callback)
				end
			end
		end
	end

	local eventHandler = CreateFrame('Frame')
	eventHandler:SetScript('OnEvent', function(_, event, ...)
		triggerEvent(event, ...)
	end)

	--[[ namespace.eventMixin:RegisterEvent(_event_, _callback_) ![](https://img.shields.io/badge/function-blue)
	Registers a [frame `event`](https://warcraft.wiki.gg/wiki/Events) with the `callback` function.  
	If the callback returns truthy it will be unregistered.
	--]]
	function eventMixin:RegisterEvent(event, callback)
		namespace:ArgCheck(event, 1, 'string')
		namespace:ArgCheck(callback, 2, 'function')
		namespace:ArgAssert(IsEventValid(event), 1, 'invalid event')

		if not eventCallbacks[event] then
			eventCallbacks[event] = {}
		end

		for _, data in next, eventCallbacks[event] do
			if data.owner == self and data.callback == callback then
				-- no duplicate event callbacks
				return
			end
		end

		table.insert(eventCallbacks[event], {
			callback = callback,
			owner = self,
		})

		if not eventHandler:IsEventRegistered(event) then
			eventHandler:RegisterEvent(event)
		end
	end

	--[[ namespace.eventMixin:UnregisterEvent(_event_, _callback_) ![](https://img.shields.io/badge/function-blue)
	Unregisters a [frame `event`](https://warcraft.wiki.gg/wiki/Events) from the `callback` function.
	--]]
	function eventMixin:UnregisterEvent(event, callback)
		namespace:ArgCheck(event, 1, 'string')
		namespace:ArgCheck(callback, 2, 'function')
		namespace:ArgAssert(IsEventValid(event), 1, 'invalid event')

		if eventCallbacks[event] then
			for index, data in next, eventCallbacks[event] do
				if data.owner == self and data.callback == callback then
					eventCallbacks[event][index] = nil
					break
				end
			end

			if not next(eventCallbacks[event]) then
				eventHandler:UnregisterEvent(event)
			end
		end
	end

	--[[ namespace.eventMixin:UnregisterAllEvents([_callback_]) ![](https://img.shields.io/badge/function-blue)
	Unregisters all [frame events](https://warcraft.wiki.gg/wiki/Events) and [`unit`](https://warcraft.wiki.gg/wiki/UnitToken)-specific events, or specifically from the `callback` function.
	--]]
	function eventMixin:UnregisterAllEvents(callback)
		namespace:ArgCheck(callback, 1, 'function|nil')

		for event, cbs in next, eventCallbacks do
			for _, data in next, cbs do
				if data.owner == self then
					if callback then
						if data.callback == callback then
							self:UnregisterEvent(event, data.callback)
						end
					else
						self:UnregisterEvent(event, data.callback)
					end
				end
			end
		end

		unregisterAllUnitEvents(self, callback)
	end

	--[[ namespace.eventMixin:IsEventRegistered(_event_, _callback_) ![](https://img.shields.io/badge/function-blue)
	Checks if the [frame `event`](https://warcraft.wiki.gg/wiki/Events) is registered with the `callback` function.
	--]]
	function eventMixin:IsEventRegistered(event, callback)
		namespace:ArgCheck(event, 1, 'string')
		namespace:ArgCheck(callback, 2, 'function')
		namespace:ArgAssert(IsEventValid(event), 1, 'invalid event')

		if eventCallbacks[event] then
			for _, data in next, eventCallbacks[event] do
				if data.owner == self and data.callback == callback then
					return true
				end
			end
		end
	end

	--[[ namespace.eventMixin:TriggerEvent(_event_[, _..._]) ![](https://img.shields.io/badge/function-blue)
	Manually trigger the `event` (with optional arguments) on all registered callbacks.  
	If the callback returns truthy it will be unregistered.
	--]]
	function eventMixin:TriggerEvent(event, ...)
		namespace:ArgCheck(event, 1, 'string')
		namespace:ArgAssert(IsEventValid(event), 1, 'invalid event')

		triggerEvent(event, ...)
	end
end

do -- unit events
	local unitEventCallbacks = {}

	-- internal dispatch without argument validation, used for events fired by the game
	local function triggerUnitEvent(event, unit, ...)
		local callbackEventsForUnit = unitEventCallbacks[unit]
		local callbacksForUnitEvent = callbackEventsForUnit and callbackEventsForUnit[event]
		if callbacksForUnitEvent then
			for _, data in next, callbacksForUnitEvent do
				local success, ret = xpcall(data.callback, geterrorhandler(), data.owner, ...)
				if success and ret then
					-- callbacks can unregister themselves by returning truthy
					eventMixin.UnregisterUnitEvent(data.owner, event, unit, data.callback)
				end
			end
		end
	end

	-- separate event handler for each unit, for easier tracking
	local unitEventHandlers = {}
	local function getUnitEventHandler(unit)
		if not unitEventHandlers[unit] then
			local unitEventHandler = CreateFrame('Frame')
			unitEventHandler:SetScript('OnEvent', function(_, event, ...)
				triggerUnitEvent(event, unit, ...)
			end)
			unitEventHandlers[unit] = unitEventHandler
		end
		return unitEventHandlers[unit]
	end

	--[[ namespace.eventMixin:RegisterUnitEvent(_event_, _...unit_, _callback_) ![](https://img.shields.io/badge/function-blue)
	Registers a [`unit`](https://warcraft.wiki.gg/wiki/UnitToken)-specific [frame `event`](https://warcraft.wiki.gg/wiki/Events) with the `callback` function.  
	If the callback returns truthy it will be unregistered for that unit.
	--]]
	function eventMixin:RegisterUnitEvent(event, ...)
		namespace:ArgCheck(event, 1, 'string')
		namespace:ArgAssert(IsEventValid(event), 1, 'invalid event')

		local numArgs = select('#', ...)
		local callback = select(numArgs, ...)
		namespace:ArgCheck(callback, numArgs + 1, 'function')

		local numUnits = numArgs - 1
		namespace:ArgAssert(numUnits > 0, 2, 'no units')

		for i = 1, numUnits do
			local unit = select(i, ...)
			namespace:ArgCheck(unit, i + 1, 'string')
			namespace:ArgAssert(IsEventUnitValid(unit), i + 1, 'invalid unit')
			namespace:ArgAssert(IsUnitEventValid(event, unit), i + 1, "event '" .. event .. "' is invalid for the unit '" .. unit .. "'")
		end

		for i = 1, numUnits do
			local unit = select(i, ...)
			if not unitEventCallbacks[unit] then
				unitEventCallbacks[unit] = {}
			end

			if not unitEventCallbacks[unit][event] then
				unitEventCallbacks[unit][event] = {}
			end

			local callbackIsRegisteredForUnitEvent
			local callbacksForUnitEvent = unitEventCallbacks[unit][event]
			for _, data in next, callbacksForUnitEvent do
				if data.owner == self and data.callback == callback then
					callbackIsRegisteredForUnitEvent = true
					break
				end
			end

			if not callbackIsRegisteredForUnitEvent then
				table.insert(callbacksForUnitEvent, {
					callback = callback,
					owner = self,
				})

				local unitEventHandler = getUnitEventHandler(unit)
				local isRegistered, registeredUnit = unitEventHandler:IsEventRegistered(event)
				if not isRegistered then
					unitEventHandler:RegisterUnitEvent(event, unit)
				elseif registeredUnit ~= unit then
					error('unit event somehow registered with the wrong unit', 2)
				end
			end
		end
	end

	--[[ namespace.eventMixin:UnregisterUnitEvent(_event_, _...unit_, _callback_) ![](https://img.shields.io/badge/function-blue)
	Unregisters a [`unit`](https://warcraft.wiki.gg/wiki/UnitToken)-specific [frame `event`](https://warcraft.wiki.gg/wiki/Events) from the `callback` function.
	--]]
	function eventMixin:UnregisterUnitEvent(event, ...)
		namespace:ArgCheck(event, 1, 'string')
		namespace:ArgAssert(IsEventValid(event), 1, 'invalid event')

		local numArgs = select('#', ...)
		local callback = select(numArgs, ...)
		namespace:ArgCheck(callback, numArgs + 1, 'function')

		local numUnits = numArgs - 1
		namespace:ArgAssert(numUnits > 0, 2, 'no units')

		for i = 1, numUnits do
			local unit = select(i, ...)
			namespace:ArgCheck(unit, i + 1, 'string')
			namespace:ArgAssert(IsEventUnitValid(unit), i + 1, 'invalid unit')
			namespace:ArgAssert(IsUnitEventValid(event, unit), i + 1, "event '" .. event .. "' is invalid for the unit '" .. unit .. "'")
		end

		for i = 1, numUnits do
			local unit = select(i, ...)
			local callbackEventsForUnit = unitEventCallbacks[unit]
			local callbacksForUnitEvent = callbackEventsForUnit and callbackEventsForUnit[event]
			if callbacksForUnitEvent then
				for index, data in next, callbacksForUnitEvent do
					if data.owner == self and data.callback == callback then
						callbacksForUnitEvent[index] = nil
						break
					end
				end

				if not next(callbacksForUnitEvent) then
					callbackEventsForUnit[event] = nil
					getUnitEventHandler(unit):UnregisterEvent(event)
				end

				if not next(callbackEventsForUnit) then
					unitEventCallbacks[unit] = nil
				end
			end
		end
	end

	function unregisterAllUnitEvents(owner, callback)
		-- used by UnregisterAllEvents
		for unit, callbackEventsForUnit in next, unitEventCallbacks do
			for event, callbacksForUnitEvent in next, callbackEventsForUnit do
				for _, data in next, callbacksForUnitEvent do
					if data.owner == owner and (not callback or data.callback == callback) then
						owner:UnregisterUnitEvent(event, unit, data.callback)
					end
				end
			end
		end
	end

	--[[ namespace.eventMixin:IsUnitEventRegistered(_event_, _...unit_, _callback_) ![](https://img.shields.io/badge/function-blue)
	Checks if the [`unit`](https://warcraft.wiki.gg/wiki/UnitToken)-specific [frame `event`](https://warcraft.wiki.gg/wiki/Events) is registered with the `callback` function.
	--]]
	function eventMixin:IsUnitEventRegistered(event, ...)
		namespace:ArgCheck(event, 1, 'string')
		namespace:ArgAssert(IsEventValid(event), 1, 'invalid event')

		local numArgs = select('#', ...)
		local callback = select(numArgs, ...)
		namespace:ArgCheck(callback, numArgs + 1, 'function')

		local numUnits = numArgs - 1
		namespace:ArgAssert(numUnits > 0, 2, 'no units')

		for i = 1, numUnits do
			local unit = select(i, ...)
			namespace:ArgCheck(unit, i + 1, 'string')
			namespace:ArgAssert(IsEventUnitValid(unit), i + 1, 'invalid unit')
			namespace:ArgAssert(IsUnitEventValid(event, unit), i + 1, "event '" .. event .. "' is invalid for the unit '" .. unit .. "'")
		end

		for i = 1, numUnits do
			local unit = select(i, ...)
			local callbackEventsForUnit = unitEventCallbacks[unit]
			local callbacksForUnitEvent = callbackEventsForUnit and callbackEventsForUnit[event]
			if callbacksForUnitEvent then
				for _, data in next, callbacksForUnitEvent do
					if data.owner == self and data.callback == callback then
						return true
					end
				end
			end
		end
	end

	--[[ namespace.eventMixin:TriggerUnitEvent(_event_, _unit_[, _..._]) ![](https://img.shields.io/badge/function-blue)
	Manually trigger the [`unit`](https://warcraft.wiki.gg/wiki/UnitToken)-specific `event` (with optional arguments) on all registered callbacks.  
	If the callback returns truthy it will be unregistered.
	--]]
	function eventMixin:TriggerUnitEvent(event, unit, ...)
		namespace:ArgCheck(event, 1, 'string')
		namespace:ArgAssert(IsEventValid(event), 1, 'invalid event')
		namespace:ArgAssert(IsEventUnitValid(unit), 2, 'invalid unit')
		namespace:ArgAssert(IsUnitEventValid(event, unit), 2, "event '" .. event .. "' is invalid for the unit '" .. unit .. "'")

		triggerUnitEvent(event, unit, ...)
	end
end

-- expose mixin
namespace.eventMixin = eventMixin

-- event registration through the namespace
setmetatable(namespace, {
	__newindex = function(t, key, value)
		if key == 'OnLoad' then
			--[[ namespace:OnLoad() ![](https://img.shields.io/badge/function-blue)
			Shorthand for the [`ADDON_LOADED`](https://warcraft.wiki.gg/wiki/ADDON_LOADED) event for the addon.

			Usage:
			```lua
			function namespace:OnLoad()
			    -- I'm loaded!
			end
			```
			--]]
			namespace:RegisterEvent('ADDON_LOADED', function(self, name)
				if name == addonName then
					xpcall(value, geterrorhandler(), self)
					return true
				end
			end)
		elseif key == 'OnLogin' then
			--[[ namespace:OnLogin() ![](https://img.shields.io/badge/function-blue)
			Shorthand for the [`PLAYER_LOGIN`](https://warcraft.wiki.gg/wiki/PLAYER_LOGIN) event.

			Usage:
			```lua
			function namespace:OnLogin()
			    -- player has logged in!
			end
			```
			--]]
			namespace:RegisterEvent('PLAYER_LOGIN', function(self)
				xpcall(value, geterrorhandler(), self)
				return true
			end)
		elseif key == 'OnLogout' then
			--[[ namespace:OnLogout() ![](https://img.shields.io/badge/function-blue)
			Shorthand for the [`PLAYER_LOGOUT`](https://warcraft.wiki.gg/wiki/PLAYER_LOGOUT) event.

			Usage:
			```lua
			function namespace:OnLogout()
			    -- player is logging out!
			end
			```
			--]]
			namespace:RegisterEvent('PLAYER_LOGOUT', function(self)
				xpcall(value, geterrorhandler(), self)
				return true
			end)
		elseif type(key) == 'string' and IsEventValid(key) then
			--[[ namespace:_event_ ![](https://img.shields.io/badge/function-blue)
			Registers an event to a method on the namespace with the same name.

			Usage:
			```lua
			function namespace:BAG_UPDATE(bagID)
			    -- do something
			end
			-- or
			namespace.BAG_UPDATE = function(self, bagID)
			    -- do something
			end
			```
			--]]
			eventMixin.RegisterEvent(t, key, value)
		else
			-- default table behaviour
			rawset(t, key, value)
		end
	end,
	__index = function(t, key)
		-- any key that was registered as an event does not exist in the table,
		-- so we'll have to trigger the event handler instead
		if IsEventValid(key) then
			return function(_, ...)
				eventMixin.TriggerEvent(t, key, ...)
			end
		end

		return rawget(t, key)
	end,
})

-- mixin to namespace
Mixin(namespace, eventMixin)
