-- Runs the plugin outside Lightroom, using a mock SDK and the real frame-fit helper.
package.path = 'SamsungFrame.lrplugin/?.lua;' .. package.path

local passed, failed = 0, 0
local function test(name, body)
	local ok, err = pcall(body)
	if ok then
		passed = passed + 1
		print('ok    ' .. name)
	else
		failed = failed + 1
		print('FAIL  ' .. name .. '\n      ' .. tostring(err))
	end
end
local function equal(actual, expected)
	if actual ~= expected then
		error(('expected %q, got %q'):format(tostring(expected), tostring(actual)), 2)
	end
end
local function contains(text, part)
	if not tostring(text):find(part, 1, true) then
		error(('expected %q to contain %q'):format(tostring(text), part), 2)
	end
end

local function quote(s) return "'" .. s:gsub("'", "'\\''") .. "'" end
local function capture(cmd)
	local pipe = assert(io.popen(cmd))
	local out = pipe:read('*a')
	pipe:close()
	return (out:gsub('%s+$', ''))
end
local function exists(path)
	local f = io.open(path, 'r')
	if f then f:close() end
	return f ~= nil
end

local root = capture('pwd')
local work = capture('mktemp -d')

-- Mock SDK ------------------------------------------------------------------

local messages = {}
local canWrite = false
local uuids = 0
local modules = {
	LrApplication = { activeCatalog = function()
		return { withWriteAccessDo = function(_, title, body) assert(type(title) == 'string'); canWrite = true; body(); canWrite = false end }
	end },
	LrDialogs = { message = function(title, info, style) messages[#messages + 1] = { title = title, info = info, style = style } end },
	LrErrors = { throwUserError = function(text) error(text, 0) end },
	LrFileUtils = {
		exists = function(path) return exists(path) and (os.execute('test -d ' .. quote(path)) and 'directory' or 'file') end,
		isWritable = function(path) return os.execute('test -w ' .. quote(path)) == true end,
		readFile = function(path) local f = assert(io.open(path)); local s = f:read('*a'); f:close(); return s end,
		delete = function(path) return os.remove(path) end,
		chooseUniqueFileName = function(path)
			local stem, ext, n = path:match('^(.*)%.(%w+)$')
			local candidate = path
			n = 1
			while exists(candidate) do n = n + 1; candidate = ('%s-%d.%s'):format(stem, n, ext) end
			return candidate
		end,
	},
	LrPathUtils = {
		child = function(a, b) return a .. '/' .. b end,
		leafName = function(p) return p:match('[^/]+$') end,
		removeExtension = function(p) return (p:gsub('%.%w+$', '')) end,
		getStandardFilePath = function() return work end,
	},
	LrTasks = {
		-- The real frame-tv must never run here, or the tests could reach a real TV.
		execute = function(cmd)
			local tool = quote(root .. '/SamsungFrame.lrplugin/bin/frame-tv')
			if cmd:sub(1, #tool) == tool then
				cmd = ('lua %s %s'):format(quote(root .. '/tests/fake_frame_tv.lua'), quote(work .. '/tv')) .. cmd:sub(#tool + 1)
			end
			local _, _, code = os.execute(cmd)
			return code
		end,
		startAsyncTask = function(body) body() end,
	},
	LrUUID = { generateUUID = function() uuids = uuids + 1; return 'uuid' .. uuids end },
	LrView = { bind = function(x) return x end, share = function(x) return x end },
}
function import(name) return assert(modules[name], 'unmocked module ' .. name) end
_PLUGIN = { path = root .. '/SamsungFrame.lrplugin' }

local Support = require 'Support'
local provider = require 'FrameExportServiceProvider'

local function rendition(name, width, height, opts)
	opts = opts or {}
	local path = work .. '/' .. name .. '.tif'
	return {
		photo = {
			getRawMetadata = function(_, key) assert(key == 'croppedDimensions'); return { width = width, height = height } end,
			getFormattedMetadata = function(_, key) assert(key == 'fileName'); return name .. '.CR3' end,
		},
		waitForRender = function()
			if opts.renderError then return false, opts.renderError end
			if opts.junk then
				local f = assert(io.open(path, 'w')); f:write('junk'); f:close()
			else
				local icon = '/System/Library/CoreServices/DefaultDesktop.heic'
				if not exists(icon) then icon = capture("find /System/Library/Desktop\\ Pictures -name '*.heic' -maxdepth 1 | head -1") end
				assert(os.execute(('sips -s format tiff -z %d %d %s --out %s >/dev/null 2>&1'):format(height, width, quote(icon), quote(path))))
			end
			return true, path
		end,
	}
end

local function export(folder, border, renditions)
	messages = {}
	provider.processRenderedPhotos({}, {
		propertyTable = { frame_folder = folder, frame_border = border },
		exportSession = { countRenditions = function() return #renditions end },
		configureProgress = function() return { isCanceled = function() return false end } end,
		renditions = function(_, args)
			assert(args.stopIfCanceled)
			local i = 0
			return function() i = i + 1; if renditions[i] then return i, renditions[i] end end
		end,
	})
end

local function newFolder(name)
	local path = work .. '/' .. name
	assert(os.execute('mkdir ' .. quote(path)))
	return path
end
local function dimensions(path)
	return capture('sips -g pixelWidth -g pixelHeight -g format ' .. quote(path) .. " | awk 'NR>1{print $2}' | tr '\\n' ' '")
end

-- Support -------------------------------------------------------------------

test('should quote shell arguments safely', function()
	local nasty = "it's $HOME `id` \"x\"; \\ é"
	equal(capture('printf %s ' .. Support.shellQuote(nasty)), nasty)
end)

test('should count a photo as enlarged only when both sides are too small', function()
	equal(Support.isEnlarged({ width = 3000, height = 2000 }), true)
	equal(Support.isEnlarged({ width = 1000, height = 2160 }), false)
	equal(Support.isEnlarged({ width = 3840, height = 1000 }), false)
	equal(Support.isEnlarged(nil), false)
end)

test('should stay silent when there is nothing to report', function()
	equal(Support.summary({}, {}), nil)
end)

test('should shorten long lists in the summary', function()
	local names = {}
	for i = 1, 30 do names[i] = 'p' .. i end
	local text = Support.summary({}, names)
	contains(text, 'p1\n'); contains(text, 'and 15 more')
end)

-- Provider ------------------------------------------------------------------

test('should force an sRGB TIFF no larger than the TV', function()
	local s = { LR_format = 'JPEG', LR_size_doNotEnlarge = true }
	provider.updateExportSettings(s)
	equal(s.LR_format, 'TIFF'); equal(s.LR_export_colorSpace, 'sRGB'); equal(s.LR_size_doNotEnlarge, false)
	equal(s.LR_size_resizeType, 'wh'); equal(s.LR_size_maxWidth, 3840); equal(s.LR_size_maxHeight, 2160)
end)

test('should block export until a folder is chosen', function()
	local observer
	local props = { frame_folder = '', addObserver = function(_, key, f) equal(key, 'frame_folder'); observer = f end }
	provider.startDialog(props)
	contains(props.LR_cantExportBecause, 'folder')
	props.frame_folder = work
	observer(props, 'frame_folder', work)
	equal(props.LR_cantExportBecause, nil)
end)

test('should offer a folder picker and every border the helper accepts', function()
	local controls = {}
	local factory = setmetatable({}, { __index = function(_, kind)
		return function(_, args) controls[kind] = args; return args or 0 end
	end })
	local props = { frame_folder = '' }
	modules.LrDialogs.runOpenPanel = function() return { '/picked' } end
	equal(#provider.sectionsForTopOfDialog(factory, props), 1)
	controls.push_button.action()
	equal(props.frame_folder, '/picked')
	local input = select(2, rendition('menu', 324, 216).waitForRender())
	for _, item in ipairs(controls.popup_menu.items) do
		local output = work .. '/menu-' .. item.value .. '.jpg'
		equal(modules.LrTasks.execute(table.concat({ quote(_PLUGIN.path .. '/bin/frame-fit'), item.value, quote(input), quote(output), '>/dev/null' }, ' ')), 0)
		equal(dimensions(output), '3840 2160 jpeg')
	end
	equal(#controls.popup_menu.items, 6)
	equal(provider.exportPresetFields[2].default, 'blur')
end)

test('should export every shape at exactly 3840 x 2160', function()
	local folder = newFolder("Frame's $photos")
	export(folder, 'auto', { rendition('wide', 3840, 2160), rendition('three-two', 3240, 2160), rendition("tall it's", 1440, 2160) })
	equal(#messages, 0)
	for _, name in ipairs { 'wide', 'three-two', "tall it's" } do
		equal(dimensions(folder .. '/' .. name .. '.jpg'), '3840 2160 jpeg')
	end
end)

test('should number a file instead of overwriting', function()
	local folder = newFolder('twice')
	export(folder, 'white', { rendition('same', 3240, 2160) })
	export(folder, 'black', { rendition('same', 3240, 2160) })
	equal(dimensions(folder .. '/same.jpg'), '3840 2160 jpeg')
	equal(dimensions(folder .. '/same-2.jpg'), '3840 2160 jpeg')
end)

test('should report failures and enlargements but keep going', function()
	local folder = newFolder('mixed')
	export(folder, 'auto', {
		rendition('broken', 6000, 4000, { junk = true }),
		rendition('missing', 6000, 4000, { renderError = 'File is offline' }),
		rendition('small', 300, 200),
	})
	equal(#messages, 1)
	contains(messages[1].title, '1 of 3')
	contains(messages[1].info, 'broken.CR3: Could not read')
	contains(messages[1].info, 'missing.CR3: File is offline')
	contains(messages[1].info, 'small.CR3')
	equal(messages[1].style, 'warning')
	equal(capture('ls -A ' .. quote(folder)), 'small.jpg')
end)

test('should refuse a folder that no longer exists', function()
	local ok, err = pcall(export, work .. '/gone', 'auto', {})
	equal(ok, false)
	contains(err, 'folder')
end)

-- Publish -------------------------------------------------------------------

local publisher = require 'FramePublishServiceProvider'
os.execute('mkdir ' .. quote(work .. '/tv'))

local FAMILY, LIVING = 'Family\tM24\t192.0.2.1', 'Living\tM18\t192.0.2.2'
local function put(name, text)
	local f = assert(io.open(work .. '/tv/' .. name, 'w')); f:write(text); f:close()
end
local function get(name) return capture('cat ' .. quote(work .. '/tv/' .. name) .. ' 2>/dev/null') end
local function reset(images)
	put('tvs', FAMILY .. '\n' .. LIVING .. '\n'); put('images', images or ''); put('fail', ''); put('silent', ''); put('calls', '')
end
local settings = { tv_host = '192.0.2.1', tv_name = 'Family', tv_model = 'M24', frame_border = 'blur' }

local function publish(renditions, overrides)
	messages = {}
	local table_ = {}
	for k, v in pairs(settings) do table_[k] = v end
	for k, v in pairs(overrides or {}) do table_[k] = v end
	for _, r in ipairs(renditions) do
		r.recordPublishedPhotoId = function(self, id) self.publishedPhotoId = id; self.recorded = id end
	end
	publisher.processRenderedPhotos({}, {
		propertyTable = table_,
		exportSession = { countRenditions = function() return #renditions end },
		configureProgress = function() end,
		renditions = function()
			local i = 0
			return function() i = i + 1; if renditions[i] then return i, renditions[i] end end
		end,
	})
	return renditions
end

test('should publish a new photo and remember its id and date', function()
	reset()
	local r = publish({ rendition('p1', 3240, 2160), rendition('p2', 3240, 2160) })
	local id, date = Support.parsePublishedId(r[1].recorded)
	contains(get('images'), '192.0.2.1\t' .. id .. '\t' .. date)
	equal(#messages, 0)
	equal(r[1].recorded ~= r[2].recorded, true)
end)

test('should replace an edited photo and leave other images alone', function()
	reset('192.0.2.1\tMY_F0001\told\n192.0.2.1\tMY_F0002\tmine\n')
	local r = rendition('p1', 3240, 2160)
	r.publishedPhotoId = 'MY_F0002|mine'
	publish({ r })
	contains(get('images'), 'MY_F0001\told')
	equal(get('images'):find('MY_F0002', 1, true), nil)
	equal(r.recorded ~= 'MY_F0002|mine', true)
end)

test('should not record a photo the TV refused, and should say why', function()
	reset(); put('fail', 'The TV refused the request (error -9).')
	local r = publish({ rendition('p1', 3240, 2160) })
	equal(r[1].recorded, nil)
	contains(messages[1].info, 'p1.CR3: The TV refused')
	contains(messages[1].title, '0 of 1')
end)

test('should stop after two failures in a row instead of retrying the whole batch', function()
	reset(); put('fail', 'Could not reach the TV.')
	publish({ rendition('p1', 3240, 2160), rendition('p2', 3240, 2160), rendition('p3', 3240, 2160) })
	equal(select(2, get('calls'):gsub('send', '')), 2)
	contains(messages[1].info, 'Stopped')
end)

test('should not send anything when the TV is off', function()
	reset(); put('tvs', LIVING .. '\n')
	local ok, err = pcall(publish, { rendition('p1', 3240, 2160) })
	equal(ok, false); contains(err, 'Family')
	equal(get('images'), '')
end)

test('should follow a TV whose address changed', function()
	reset(); put('tvs', 'Family\tM24\t192.0.2.9\n')
	publish({ rendition('p1', 3240, 2160) })
	contains(get('images'), '192.0.2.9\t')
end)

test('should never send to a different TV that took over the address', function()
	reset(); put('tvs', 'Living\tM18\t192.0.2.1\nFamily\tM24\t192.0.2.2\n')
	publish({ rendition('p1', 3240, 2160) })
	contains(get('images'), '192.0.2.2\t')
	equal(get('images'):find('192.0.2.1\t', 1, true), nil)
end)

test('should keep two connections apart when they publish at the same time', function()
	reset()
	local a, b = rendition('A', 3240, 2160), rendition('B', 3240, 2160)
	local execute = modules.LrTasks.execute
	-- Lightroom lets other tasks run before a command has created its files.
	modules.LrTasks.execute = function(cmd) coroutine.yield(); return execute(cmd) end
	local tasks = {
		coroutine.create(function() publish({ a }) end),
		coroutine.create(function() publish({ b }, { tv_host = '192.0.2.2', tv_name = 'Living', tv_model = 'M18' }) end),
	}
	local problem
	while coroutine.status(tasks[1]) ~= 'dead' or coroutine.status(tasks[2]) ~= 'dead' do
		for _, task in ipairs(tasks) do
			if coroutine.status(task) ~= 'dead' then
				local ok, err = coroutine.resume(task)
				if not ok then problem = err end
			end
		end
	end
	modules.LrTasks.execute = execute
	equal(problem, nil); equal(#messages, 0)
	contains(get('images'), '192.0.2.1\t' .. a.recorded:gsub('|', '\t'))
	contains(get('images'), '192.0.2.2\t' .. b.recorded:gsub('|', '\t'))
end)

test('should report a failure when the tool gives no result', function()
	reset(); put('silent', 'yes')
	local r = publish({ rendition('p1', 324, 216) })
	equal(r[1].recorded, nil)
	contains(messages[1].info, 'p1.CR3: ')
end)

test('should say when an old version of unknown date is left on the TV', function()
	reset('192.0.2.1\tMY_F0002\tmine\n')
	local r = rendition('p1', 3840, 2160)
	r.publishedPhotoId = 'MY_F0002|'
	publish({ r })
	contains(messages[1].info, 'old version is still on the TV')
	contains(get('images'), 'MY_F0002')
end)

test('should say when a removed photo of unknown date is left on the TV', function()
	reset('192.0.2.1\tMY_F1\ta\n')
	messages = {}
	local done = {}
	publisher.deletePhotosFromPublishedCollection(settings, { 'MY_F1|' }, function(id) done[#done + 1] = id end)
	equal(done[1], 'MY_F1|'); equal(#messages, 1)
	contains(messages[1].info, 'Delete it there'); contains(messages[1].title, 'Family')
	contains(get('images'), 'MY_F1')
end)

test('should explain what to do when the TV has been renamed', function()
	reset(); put('tvs', 'Den\tM24\t192.0.2.1\n')
	local ok, err = pcall(publish, { rendition('p1', 324, 216) })
	equal(ok, false)
	contains(err, 'now called "Den"'); contains(err, 'Test Connection')
	equal(get('images'), '')
end)

test('should delete removed photos and confirm each one', function()
	reset('192.0.2.1\tMY_F1\ta\n192.0.2.1\tMY_F2\tb\n192.0.2.1\tMY_F3\tnot mine\n')
	local done = {}
	publisher.deletePhotosFromPublishedCollection(settings, { 'MY_F1|a', 'MY_F3|mine', 'MY_F9|gone', 'garbage' }, function(id) done[#done + 1] = id end)
	equal(table.concat(done, ','), 'MY_F1|a,MY_F3|mine,MY_F9|gone,garbage')
	equal(get('images'), '192.0.2.1\tMY_F2\tb\n192.0.2.1\tMY_F3\tnot mine')
end)

test('should not confirm deletes when the TV is off', function()
	reset(); put('tvs', '')
	local ok = pcall(publisher.deletePhotosFromPublishedCollection, settings, { 'MY_F1|a' }, function() error('confirmed') end)
	equal(ok, false)
end)

local function dialog(props)
	local controls, observers = { push_button = {} }, {}
	local factory = setmetatable({}, { __index = function(_, kind)
		return function(_, args)
			if kind == 'push_button' then controls.push_button[args.title] = args else controls[kind] = args end
			return args or 0
		end
	end })
	local store = props
	local proxy = setmetatable({ addObserver = function(_, key, f) observers[key] = f end }, {
		__index = store,
		__newindex = function(t, k, v) local changed = store[k] ~= v; store[k] = v; if changed and observers[k] then observers[k](t, k, v) end end,
	})
	publisher.startDialog(proxy)
	publisher.sectionsForTopOfDialog(factory, proxy)
	return proxy, controls
end

test('should set up a TV by finding it', function()
	reset(); put('tvs', FAMILY .. '\n')
	local props, controls = dialog({ tv_host = '', tv_name = '', tv_model = '', frame_border = 'blur' })
	contains(props.LR_cantExportBecause, 'Find')
	controls.push_button['Find My Frame'].action()
	equal(props.tv_host, '192.0.2.1'); equal(props.tv_name, 'Family'); equal(props.LR_cantExportBecause, nil)
end)

test('should let the user pick when there are several TVs', function()
	reset()
	local props, controls = dialog({ tv_host = '', tv_name = '', tv_model = '', frame_border = 'blur' })
	controls.push_button['Find My Frame'].action()
	equal(props.tv_host, ''); equal(#props.tv_items, 2)
	props.tv_host = '192.0.2.2'
	equal(props.tv_name, 'Living'); equal(props.LR_cantExportBecause, nil)
end)

test('should require a typed address to be tested', function()
	reset()
	local props, controls = dialog({ tv_host = '', tv_name = '', tv_model = '', frame_border = 'blur' })
	props.tv_host = '192.0.2.1'
	contains(props.LR_cantExportBecause, 'Test')
	controls.push_button['Test Connection'].action()
	equal(props.tv_name, 'Family'); equal(props.LR_cantExportBecause, nil)
	props.tv_host = '192.0.2.77'
	controls.push_button['Test Connection'].action()
	contains(props.tv_status, 'Could not reach'); contains(props.LR_cantExportBecause, 'Test')
end)

test('should name the collection as set in the connection', function()
	local renamed = 0
	local collection = { name = 'On the Frame' }
	function collection:getName() return self.name end
	function collection:setName(name) assert(canWrite); renamed = renamed + 1; self.name = name; return true end
	local info = { publishService = { getChildCollections = function() return { collection } end } }

	publisher.didCreateNewPublishService({ collection_name = '  Den  ' }, info)
	equal(collection.name, 'Den')
	publisher.didUpdatePublishService({ collection_name = 'Den' }, info)
	equal(renamed, 1)
	publisher.didUpdatePublishService({ collection_name = 'Hall' }, info)
	equal(collection.name, 'Hall')
	-- Blank, and connections made before the setting existed
	publisher.didUpdatePublishService({ collection_name = ' ' }, info)
	equal(collection.name, 'On the Frame')
	publisher.didUpdatePublishService({}, info)
	equal(collection.name, 'On the Frame')
	equal(publisher.getCollectionBehaviorInfo({ collection_name = 'Den' }).defaultCollectionName, 'Den')
end)

test('should offer both services from one plugin', function()
	local info = dofile('SamsungFrame.lrplugin/Info.lua')
	equal(#info.LrExportServiceProvider, 2)
	for _, p in ipairs(info.LrExportServiceProvider) do assert(io.open('SamsungFrame.lrplugin/' .. p.file)):close() end
	equal(publisher.supportsIncrementalPublish, 'only')
end)

test('should leave no temporary files behind', function()
	equal(capture('ls ' .. quote(work) .. ' | grep -cE "^frame-" || true'), '0')
end)

os.execute('rm -rf ' .. quote(work))
print(('%d passed, %d failed'):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
