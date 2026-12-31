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
-- @param leftovers optional array of photos whose old version could not be deleted from the TV
-- @return string|nil nil when there is nothing worth reporting
function Support.summary(failures, enlarged, leftovers)
	local parts = {}
	if #failures > 0 then
		parts[#parts + 1] = list('Not done:', failures)
	end
	if leftovers and #leftovers > 0 then
		parts[#parts + 1] = list('Updated, but the old version is still on the TV. Delete it there:', leftovers)
	end
	if #enlarged > 0 then
		parts[#parts + 1] = list('Enlarged to fit, so they may look soft:', enlarged)
	end
	if #parts == 0 then return nil end
	return table.concat(parts, '\n\n')
end

--- Splits a line of tool output at its tabs, keeping empty fields.
-- @param line string
-- @return array of strings
function Support.fields(line)
	local fields = {}
	for field in (line .. '\t'):gmatch('([^\t]*)\t') do
		fields[#fields + 1] = field
	end
	return fields
end

--- Reads the TVs listed by "frame-tv find".
-- @param output string
-- @return array of tables with name, model and host
function Support.parseTVs(output)
	local tvs = {}
	for line in output:gmatch('[^\n]+') do
		local fields = Support.fields(line)
		if #fields == 3 then
			tvs[#tvs + 1] = { name = fields[1], model = fields[2], host = fields[3] }
		end
	end
	return tvs
end

--- Reports whether an old image may still be on the TV after trying to delete it.
-- "different" is not included: the TV has given the ID to another image, so ours is gone.
-- @param outcome what frame-tv said happened to the image
-- @return boolean
function Support.isLeftBehind(outcome)
	return outcome == 'failed' or outcome == 'unverified'
end

--- Combines an image's ID and date into the one value Lightroom stores per published photo.
-- @return string
function Support.publishedId(id, date)
	return id .. '|' .. date
end

--- Reverses publishedId.
-- @param value string|nil
-- @return string|nil id, nil if the value did not come from publishedId
-- @return string|nil date
function Support.parsePublishedId(value)
	if type(value) ~= 'string' then return nil end
	return value:match('^([^|]+)|(.*)$')
end

return Support
