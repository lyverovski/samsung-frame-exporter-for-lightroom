local LrApplication = import 'LrApplication'
local LrDialogs = import 'LrDialogs'
local LrErrors = import 'LrErrors'
local LrTasks = import 'LrTasks'
local LrView = import 'LrView'

local Renderer = require 'Renderer'
local Support = require 'Support'

local bind = LrView.bind

-- A TV that has just failed twice is probably off, and each attempt can take a while.
local MAX_FAILURES_IN_A_ROW = 2
local DEFAULT_COLLECTION_NAME = 'On the Frame'

local provider = {}

provider.supportsIncrementalPublish = 'only'
provider.exportPresetFields = {
	{ key = 'tv_host', default = '' },
	{ key = 'tv_name', default = '' },
	{ key = 'tv_model', default = '' },
	{ key = 'frame_border', default = 'blur' },
	{ key = 'collection_name', default = DEFAULT_COLLECTION_NAME },
}
provider.hideSections = { 'exportLocation', 'fileNaming', 'fileSettings', 'imageSettings', 'metadata', 'video' }
provider.allowFileFormats = { 'TIFF' }
provider.allowColorSpaces = { 'sRGB' }
provider.canExportVideo = false

provider.publish_fallbackNameBinding = 'tv_name'
provider.titleForPublishedCollection = 'Photos on the Frame'
provider.titleForGoToPublishedCollection = 'disable'
provider.titleForGoToPublishedPhoto = 'disable'

local function collectionName(settings)
	local name = (settings.collection_name or ''):match('^%s*(.-)%s*$')
	return name ~= '' and name or DEFAULT_COLLECTION_NAME
end

--- Gives each TV one fixed collection, so a photo cannot be on the same TV twice.
-- @param settings table
-- @return table
function provider.getCollectionBehaviorInfo(settings)
	return {
		defaultCollectionName = collectionName(settings),
		defaultCollectionCanBeDeleted = false,
		canAddCollection = false,
		maxCollectionSetDepth = 0,
	}
end

-- Lightroom does not let people rename a service's built-in collection, but a plug-in can.
local function renameCollection(settings, info)
	LrTasks.startAsyncTask(function()
		local name = collectionName(settings)
		-- There is only ever one, because canAddCollection is false.
		local collection = info.publishService:getChildCollections()[1]
		if collection and collection:getName() ~= name then
			LrApplication.activeCatalog():withWriteAccessDo('Rename Published Collection', function()
				collection:setName(name)
			end, { timeout = 10 })
		end
	end)
end

--- Names the collection when a connection is created.
-- @param settings table
-- @param info table with the publishService
function provider.didCreateNewPublishService(settings, info)
	renameCollection(settings, info)
end

--- Renames the collection when a connection's settings are saved.
-- @param settings table
-- @param info table with the publishService
function provider.didUpdatePublishService(settings, info)
	renameCollection(settings, info)
end

--- Republishes only after visual edits, because metadata never reaches the TV.
-- @return table
function provider.metadataThatTriggersRepublish()
	return { default = false }
end

--- Applies the fixed render settings before each publish.
-- @param settings table
function provider.updateExportSettings(settings)
	Renderer.forceSettings(settings)
end

-- Finding the TV -------------------------------------------------------------

local function check(host)
	local ok, output = Renderer.run('frame-tv', 'check', host)
	if not ok then return nil, output end
	local fields = Support.fields(output)
	if #fields < 3 then return nil, 'The frame-tv helper gave no result.' end
	return { name = fields[1], model = fields[2], host = host }
end

--- Finds the address of a connection's TV, even if the router has given it a new one.
-- The name and model must match, so photos never go to a different TV.
local function currentHost(settings)
	local function isOurs(tv)
		return tv ~= nil and tv.name == settings.tv_name and tv.model == settings.tv_model
	end
	local tv, reason = check(settings.tv_host)
	if isOurs(tv) then return settings.tv_host end

	local ok, output = Renderer.run('frame-tv', 'find')
	if ok then
		for _, found in ipairs(Support.parseTVs(output)) do
			if isOurs(found) and check(found.host) then return found.host end
		end
	end
	if tv and tv.model == settings.tv_model then
		reason = string.format('The TV at its address is now called "%s". If you renamed it, open this connection\'s settings, click Test Connection and save.', tv.name)
	end
	LrErrors.throwUserError(string.format('Nothing was changed on "%s". %s', settings.tv_name,
		reason or 'Another TV is using its address, and it could not be found elsewhere on the network.'))
end

-- Settings dialog ------------------------------------------------------------

--- Prepares the connection's settings and keeps the Save button in step with them.
-- @param propertyTable observable settings
function provider.startDialog(propertyTable)
	Renderer.forceSettings(propertyTable)
	propertyTable.tv_found = {}
	propertyTable.tv_items = {}
	propertyTable.tv_status = propertyTable.tv_name ~= '' and ('Connected to ' .. propertyTable.tv_name) or ''
	if propertyTable.tv_host ~= '' then
		propertyTable.tv_items = { { title = propertyTable.tv_name, value = propertyTable.tv_host } }
	end

	local function validate()
		if propertyTable.tv_name ~= '' then
			propertyTable.LR_cantExportBecause = nil
		elseif propertyTable.tv_host == '' then
			propertyTable.LR_cantExportBecause = 'Click Find My Frame, or type the TV\'s address.'
		else
			propertyTable.LR_cantExportBecause = 'Click Test Connection to check the address.'
		end
	end
	propertyTable:addObserver('tv_host', function()
		local tv = propertyTable.tv_found[propertyTable.tv_host]
		propertyTable.tv_name = tv and tv.name or ''
		propertyTable.tv_model = tv and tv.model or ''
		propertyTable.tv_status = tv and ('Found ' .. tv.name) or ''
		validate()
	end)
	propertyTable:addObserver('tv_name', validate)
	validate()
end

local function findTVs(propertyTable)
	propertyTable.tv_status = 'Looking for Frames...'
	local ok, output = Renderer.run('frame-tv', 'find')
	if not ok then
		propertyTable.tv_status = output
		return
	end
	local tvs, found, items = Support.parseTVs(output), {}, {}
	for _, tv in ipairs(tvs) do
		found[tv.host] = tv
		items[#items + 1] = { title = string.format('%s (%s)', tv.name, tv.host), value = tv.host }
	end
	propertyTable.tv_found = found
	propertyTable.tv_items = items
	if #tvs == 0 then
		propertyTable.tv_status = 'No Frame found. Switch the TV on and try again, or type its address.'
	elseif #tvs == 1 then
		propertyTable.tv_host = tvs[1].host
		propertyTable.tv_name, propertyTable.tv_model = tvs[1].name, tvs[1].model
		propertyTable.tv_status = 'Found ' .. tvs[1].name
	else
		propertyTable.tv_status = string.format('Found %d Frames. Choose one from the TV menu.', #tvs)
	end
end

local function testConnection(propertyTable)
	propertyTable.tv_status = 'Connecting...'
	local tv, reason = check(propertyTable.tv_host)
	propertyTable.tv_name = tv and tv.name or ''
	propertyTable.tv_model = tv and tv.model or ''
	propertyTable.tv_status = tv and ('Connected to ' .. tv.name) or reason
end

--- Builds the TV section of the connection's settings.
-- @param f view factory
-- @param propertyTable observable settings
-- @return array of dialog sections
function provider.sectionsForTopOfDialog(f, propertyTable)
	local function label(title)
		return f:static_text { title = title, alignment = 'right', width = LrView.share 'frame_label' }
	end
	local function button(title, action)
		return f:push_button {
			title = title,
			action = function() LrTasks.startAsyncTask(function() action(propertyTable) end) end,
		}
	end
	return {
		{
			title = 'Samsung Frame TV',
			synopsis = bind { key = 'tv_name', object = propertyTable },
			bind_to_object = propertyTable,
			spacing = f:control_spacing(),
			f:row {
				label 'TV:',
				f:popup_menu { value = bind 'tv_host', items = bind 'tv_items', width_in_chars = 34 },
				button('Find My Frame', findTVs),
			},
			f:row {
				label 'Address:',
				f:edit_field { value = bind 'tv_host', width_in_chars = 20 },
				button('Test Connection', testConnection),
			},
			f:row {
				label '',
				f:static_text { title = bind 'tv_status', width_in_chars = 60, height_in_lines = 3, wrap = true },
			},
			f:row {
				label 'Border:',
				f:popup_menu { value = bind 'frame_border', items = Renderer.BORDERS },
			},
			f:row {
				label 'Collection name:',
				f:edit_field { value = bind 'collection_name', width_in_chars = 34 },
			},
			f:static_text { title = 'The TV must be in Art Mode when you publish. Photos already on it are never touched.' },
		},
	}
end

-- Publishing -----------------------------------------------------------------

--- Prepares one rendered photo and puts it on the TV, replacing its earlier version if any.
-- @return string|nil the new published ID, nil on failure
-- @return string|nil reason for a failure
-- @return boolean|nil true if the failure came from the TV
local function send(input, host, border, publishedId)
	local jpeg = Renderer.temporaryPath('frame-photo', 'jpg')
	local ok, output = Renderer.run('frame-fit', border, input, jpeg)
	if not ok then return nil, output, false end

	local oldId, oldDate = Support.parsePublishedId(publishedId)
	if oldId then
		ok, output = Renderer.run('frame-tv', 'replace', host, jpeg, oldId, oldDate)
	else
		ok, output = Renderer.run('frame-tv', 'send', host, jpeg)
	end
	Renderer.discard(jpeg)
	if not ok then return nil, output, true end
	local fields = Support.fields(output)
	if fields[1] == '' then return nil, 'The frame-tv helper gave no result, so the photo may be on the TV already.', true end
	return Support.publishedId(fields[1], fields[2] or ''), Support.isLeftBehind(fields[3]) and 'old version' or nil
end

--- Sends new and edited photos to the TV as Lightroom finishes rendering them.
-- @param functionContext LrFunctionContext
-- @param exportContext LrExportContext
function provider.processRenderedPhotos(functionContext, exportContext)
	local settings = exportContext.propertyTable
	local total = exportContext.exportSession:countRenditions()
	exportContext:configureProgress {
		title = string.format('Publishing %d photo%s to %s', total, total == 1 and '' or 's', settings.tv_name),
	}
	local host = currentHost(settings)

	local published, failures, enlarged, leftovers, failuresInARow = 0, {}, {}, {}, 0
	for _, rendition in exportContext:renditions { stopIfCanceled = true } do
		local photo = rendition.photo
		local name = photo:getFormattedMetadata('fileName')
		local ok, result = rendition:waitForRender()
		local id, reason, isTVFailure
		if ok then
			id, reason, isTVFailure = send(result, host, settings.frame_border or 'blur', rendition.publishedPhotoId)
		else
			reason = result
		end
		if id then
			-- Record at once, so that a later failure cannot lose track of what is on the TV.
			rendition:recordPublishedPhotoId(id)
			published = published + 1
			failuresInARow = 0
			if reason then leftovers[#leftovers + 1] = name end
			if Support.isEnlarged(photo:getRawMetadata('croppedDimensions')) then
				enlarged[#enlarged + 1] = name
			end
		else
			failures[#failures + 1] = name .. ': ' .. tostring(reason)
			failuresInARow = isTVFailure and failuresInARow + 1 or 0
			if failuresInARow >= MAX_FAILURES_IN_A_ROW and published + #failures < total then
				failures[#failures + 1] = 'Stopped, because the TV keeps failing. Publish again to send the rest.'
				break
			end
		end
	end

	local summary = Support.summary(failures, enlarged, leftovers)
	if summary then
		LrDialogs.message(string.format('Published %d of %d photos to %s', published, total, settings.tv_name), summary,
			(#failures > 0 or #leftovers > 0) and 'warning' or 'info')
	end
end

--- Deletes photos that were removed from the collection.
-- The helper leaves alone any image whose date shows that it is not the one published.
-- @param settings table
-- @param publishedIds array of values made by Support.publishedId
-- @param deletedCallback function called with each ID that is dealt with
function provider.deletePhotosFromPublishedCollection(settings, publishedIds, deletedCallback)
	local host = currentHost(settings)
	local leftBehind = 0
	for _, publishedId in ipairs(publishedIds) do
		local id, date = Support.parsePublishedId(publishedId)
		if id then
			local ok, result = Renderer.run('frame-tv', 'delete', host, id, date)
			if not ok then LrErrors.throwUserError(string.format('Could not remove a photo from "%s". %s', settings.tv_name, result)) end
			if Support.isLeftBehind(result) then leftBehind = leftBehind + 1 end
		end
		-- Confirmed even if left behind, because trying again would never succeed.
		deletedCallback(publishedId)
	end
	if leftBehind > 0 then
		LrDialogs.message(string.format('%d removed photo%s may still be on %s', leftBehind, leftBehind == 1 and '' or 's', settings.tv_name),
			'The TV never gave an upload date, so the plugin could not be sure which image to delete. Delete it there.', 'warning')
	end
end

return provider
