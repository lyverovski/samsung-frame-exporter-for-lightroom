local LrDialogs = import 'LrDialogs'
local LrErrors = import 'LrErrors'
local LrFileUtils = import 'LrFileUtils'
local LrPathUtils = import 'LrPathUtils'
local LrTasks = import 'LrTasks'
local LrView = import 'LrView'

local Support = require 'Support'

local bind = LrView.bind
local shellQuote = Support.shellQuote

local provider = {}

provider.exportPresetFields = {
	{ key = 'frame_folder', default = '' },
	{ key = 'frame_border', default = 'blur' },
}

-- Lightroom renders to a temporary folder when exportLocation is hidden. The metadata
-- section is hidden because the helper writes a clean JPEG without the photo's metadata.
provider.hideSections = { 'exportLocation', 'fileSettings', 'imageSettings', 'metadata', 'video' }
provider.allowFileFormats = { 'TIFF' }
provider.allowColorSpaces = { 'sRGB' }
provider.canExportVideo = false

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

local function forceSettings(settings)
	for key, value in pairs(FORCED_SETTINGS) do
		settings[key] = value
	end
end

local function folderProblem(folder)
	if not folder or folder == '' then
		return 'Choose a folder for the finished photos.'
	end
	if LrFileUtils.exists(folder) ~= 'directory' then
		return 'The chosen folder no longer exists. Choose another folder.'
	end
	if not LrFileUtils.isWritable(folder) then
		return 'The chosen folder is read-only. Choose another folder.'
	end
	return nil
end

--- Applies the fixed render settings and keeps the Export button in step with the folder.
-- @param propertyTable observable export settings
function provider.startDialog(propertyTable)
	forceSettings(propertyTable)
	local function validate()
		propertyTable.LR_cantExportBecause = folderProblem(propertyTable.frame_folder)
	end
	propertyTable:addObserver('frame_folder', validate)
	validate()
end

--- Reapplies the fixed render settings for exports that skip the dialog.
-- The helper also fits the photo itself, because some Lightroom versions ignore this hook.
-- @param exportSettings table
function provider.updateExportSettings(exportSettings)
	forceSettings(exportSettings)
end

--- Builds the plugin's section of the Export dialog.
-- @param f view factory
-- @param propertyTable observable export settings
-- @return array of dialog sections
function provider.sectionsForTopOfDialog(f, propertyTable)
	return {
		{
			title = 'Samsung Frame',
			synopsis = bind { key = 'frame_folder', object = propertyTable },
			bind_to_object = propertyTable,
			spacing = f:control_spacing(),
			f:row {
				f:static_text { title = 'Export to:', alignment = 'right', width = LrView.share 'frame_label' },
				f:static_text { title = bind 'frame_folder', truncation = 'middle', fill_horizontal = 1, width_in_chars = 40 },
				f:push_button {
					title = 'Choose...',
					action = function()
						local chosen = LrDialogs.runOpenPanel {
							title = 'Choose a folder for the finished photos',
							prompt = 'Choose',
							canChooseFiles = false,
							canChooseDirectories = true,
							canCreateDirectories = true,
							allowsMultipleSelection = false,
						}
						if chosen then propertyTable.frame_folder = chosen[1] end
					end,
				},
			},
			f:row {
				f:static_text { title = 'Border:', alignment = 'right', width = LrView.share 'frame_label' },
				f:popup_menu {
					value = bind 'frame_border',
					items = {
						{ title = 'Blurred photo, auto base (dark, or light for very light photos)', value = 'blur' },
						{ title = 'Blurred photo on dark', value = 'blur-black' },
						{ title = 'Blurred photo on light', value = 'blur-white' },
						{ title = 'Solid, auto (black, or white for very light photos)', value = 'auto' },
						{ title = 'Solid black', value = 'black' },
						{ title = 'Solid white', value = 'white' },
					},
				},
			},
			f:static_text { title = 'Every photo is saved as a 3840 x 2160 sRGB JPEG.' },
		},
	}
end

--- Runs the helper on one rendered photo.
-- @return boolean success
-- @return string|nil reason for a failure
local function convert(input, folder, border)
	local name = LrPathUtils.removeExtension(LrPathUtils.leafName(input)) .. '.jpg'
	local output = LrFileUtils.chooseUniqueFileName(LrPathUtils.child(folder, name))
	local log = LrFileUtils.chooseUniqueFileName(
		LrPathUtils.child(LrPathUtils.getStandardFilePath('temp'), 'frame-fit.log'))
	local helper = LrPathUtils.child(LrPathUtils.child(_PLUGIN.path, 'bin'), 'frame-fit')

	local status = LrTasks.execute(string.format('%s %s %s %s > %s 2>&1',
		shellQuote(helper), shellQuote(border), shellQuote(input), shellQuote(output), shellQuote(log)))

	local reason
	if status ~= 0 then
		reason = LrFileUtils.exists(log) and LrFileUtils.readFile(log):gsub('%s+$', '') or ''
		if reason == '' then reason = 'The frame-fit helper failed (status ' .. tostring(status) .. ').' end
	end
	if LrFileUtils.exists(log) then LrFileUtils.delete(log) end
	return status == 0, reason
end

--- Converts each photo as Lightroom finishes rendering it, then reports any problems.
-- @param functionContext LrFunctionContext
-- @param exportContext LrExportContext
function provider.processRenderedPhotos(functionContext, exportContext)
	local settings = exportContext.propertyTable
	local problem = folderProblem(settings.frame_folder)
	if problem then LrErrors.throwUserError(problem) end

	local total = exportContext.exportSession:countRenditions()
	exportContext:configureProgress {
		title = string.format('Exporting %d photo%s for Samsung Frame', total, total == 1 and '' or 's'),
	}

	local exported, failures, enlarged = 0, {}, {}
	for _, rendition in exportContext:renditions { stopIfCanceled = true } do
		local photo = rendition.photo
		local name = photo:getFormattedMetadata('fileName')
		local ok, result = rendition:waitForRender()
		local reason = result
		if ok then
			ok, reason = convert(result, settings.frame_folder, settings.frame_border or 'blur')
		end
		if ok then
			exported = exported + 1
			if Support.isEnlarged(photo:getRawMetadata('croppedDimensions')) then
				enlarged[#enlarged + 1] = name
			end
		else
			failures[#failures + 1] = name .. ': ' .. tostring(reason)
		end
	end

	local summary = Support.summary(failures, enlarged)
	if summary then
		LrDialogs.message(string.format('Exported %d of %d photos', exported, total), summary,
			#failures > 0 and 'warning' or 'info')
	end
end

return provider
