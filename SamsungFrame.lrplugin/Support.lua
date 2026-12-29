-- Logic with no Lightroom dependencies, so it can be tested with plain Lua.

local Support = {}

Support.TV_WIDTH = 3840
Support.TV_HEIGHT = 2160

local MAX_LISTED = 15

--- Quotes a value so the shell treats it as one literal argument.
-- @param value string
-- @return string
function Support.shellQuote(value)
	return "'" .. value:gsub("'", "'\\''") .. "'"
end

--- Reports whether a photo has to be enlarged to reach the TV's size.
-- @param size table|nil with width and height, after cropping
-- @return boolean
function Support.isEnlarged(size)
	return size ~= nil and size.width < Support.TV_WIDTH and size.height < Support.TV_HEIGHT
end

local function list(heading, items)
	local lines = { heading }
	for i = 1, math.min(#items, MAX_LISTED) do
		lines[#lines + 1] = items[i]
	end
	if #items > MAX_LISTED then
		lines[#lines + 1] = string.format('...and %d more', #items - MAX_LISTED)
	end
	return table.concat(lines, '\n')
end

--- Builds the message shown after an export.
-- @param failures array of "name: reason" strings
-- @param enlarged array of photo names
-- @return string|nil nil when there is nothing worth reporting
function Support.summary(failures, enlarged)
	local parts = {}
	if #failures > 0 then
		parts[#parts + 1] = list('Not exported:', failures)
	end
	if #enlarged > 0 then
		parts[#parts + 1] = list('Enlarged to fit, so they may look soft:', enlarged)
	end
	if #parts == 0 then return nil end
	return table.concat(parts, '\n\n')
end

return Support
