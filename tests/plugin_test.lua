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
local modules = {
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
	LrTasks = { execute = function(cmd) local _, _, code = os.execute(cmd); return code end },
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

test('should clean up its log files', function()
	equal(capture('ls ' .. quote(work) .. ' | grep -c frame-fit || true'), '0')
end)

os.execute('rm -rf ' .. quote(work))
print(('%d passed, %d failed'):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
