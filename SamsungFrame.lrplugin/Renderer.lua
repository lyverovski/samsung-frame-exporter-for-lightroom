-- What the Export and Publish services share: render settings, borders and the helper tools.

local LrFileUtils = import 'LrFileUtils'
local LrPathUtils = import 'LrPathUtils'
local LrTasks = import 'LrTasks'
local LrUUID = import 'LrUUID'

local Support = require 'Support'

local Renderer = {}

Renderer.BORDERS = {
	{ title = 'Blurred photo, auto base (dark, or light for very light photos)', value = 'blur' },
	{ title = 'Blurred photo on dark', value = 'blur-black' },
	{ title = 'Blurred photo on light', value = 'blur-white' },
	{ title = 'Solid, auto (black, or white for very light photos)', value = 'auto' },
	{ title = 'Solid black', value = 'black' },
	{ title = 'Solid white', value = 'white' },
}

local FORCED_SETTINGS = {
	LR_format = 'TIFF',
	LR_tiff_compressionMethod = 'compressionMethod_None',
	LR_export_bitDepth = 8,
	LR_export_colorSpace = 'sRGB',
	LR_size_doConstrain = true,
	LR_size_doNotEnlarge = false,
	LR_size_resizeType = 'wh',
	LR_size_maxWidth = Support.TV_WIDTH,
	LR_size_maxHeight = Support.TV_HEIGHT,
	LR_size_units = 'pixels',
	LR_collisionHandling = 'rename',
}

--- Makes Lightroom render an sRGB TIFF no larger than the TV.
-- @param settings export settings table
function Renderer.forceSettings(settings)
	for key, value in pairs(FORCED_SETTINGS) do
		settings[key] = value
	end
end

--- Returns an unused path in the temporary folder.
-- The name is unique even before the file exists, because two connections can publish at once.
-- @param stem start of the file name
-- @param extension string without a dot
-- @return string
function Renderer.temporaryPath(stem, extension)
	local name = string.format('%s-%s.%s', stem, LrUUID.generateUUID(), extension)
	return LrPathUtils.child(LrPathUtils.getStandardFilePath('temp'), name)
end

--- Deletes a temporary file if it exists.
-- @param path string
function Renderer.discard(path)
	if LrFileUtils.exists(path) then LrFileUtils.delete(path) end
end

local function take(path)
	local text = LrFileUtils.exists(path) and LrFileUtils.readFile(path) or ''
	Renderer.discard(path)
	return (text:gsub('%s+$', ''))
end

--- Runs one of the plugin's command-line tools. Must be called from a task.
-- @param tool name of a file in the plugin's bin folder
-- @param ... string arguments
-- @return boolean success
-- @return string the tool's output, or the reason it failed
function Renderer.run(tool, ...)
	local path = LrPathUtils.child(LrPathUtils.child(_PLUGIN.path, 'bin'), tool)
	local words = { Support.shellQuote(path) }
	for _, argument in ipairs { ... } do
		words[#words + 1] = Support.shellQuote(argument)
	end
	local out = Renderer.temporaryPath('frame-output', 'txt')
	local err = Renderer.temporaryPath('frame-errors', 'txt')
	local status = LrTasks.execute(string.format('%s > %s 2> %s',
		table.concat(words, ' '), Support.shellQuote(out), Support.shellQuote(err)))

	local output, reason = take(out), take(err)
	if status == 0 then return true, output end
	if reason == '' then reason = string.format('The %s helper failed (status %s).', tool, tostring(status)) end
	return false, reason
end

return Renderer
