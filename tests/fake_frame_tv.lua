-- Stands in for the frame-tv tool. State lives in the folder named by the first argument:
--   tvs     one "name<TAB>model<TAB>host" line per TV that is switched on
--   images  one "host<TAB>id<TAB>date" line per stored image
--   fail    optional; its text is the error for every send and replace
--   silent  optional; if it has text, send and replace succeed but print nothing
--   calls   a log of the commands received
local root, command, host = arg[1], arg[2], arg[3]

local function lines(name)
	local out, f = {}, io.open(root .. '/' .. name)
	if f then for line in f:lines() do out[#out + 1] = line end f:close() end
	return out
end
local function append(name, line)
	local f = assert(io.open(root .. '/' .. name, 'a')); f:write(line, '\n'); f:close()
end
local function fail(text) io.stderr:write(text, '\n'); os.exit(1) end
local function remove(id, date)
	local kept, outcome = {}, 'gone'
	for _, line in ipairs(lines('images')) do
		local h, i, d = line:match('^(.-)\t(.-)\t(.*)$')
		if h == host and i == id then outcome = d == date and 'deleted' or date == '' and 'unverified' or 'different' end
		if not (h == host and i == id and d == date) then kept[#kept + 1] = line end
	end
	local f = assert(io.open(root .. '/images', 'w'))
	for _, line in ipairs(kept) do f:write(line, '\n') end
	f:close()
	return outcome
end
local function store(path)
	local problem = lines('fail')[1]
	if problem then fail(problem) end
	local f = assert(io.open(path, 'rb')); assert(f:read(2) == '\255\216', 'not a JPEG'); f:close()
	local n = #lines('calls')
	local id, date = 'MY_F' .. n, '2026:12:30 11:00:' .. n
	append('images', host .. '\t' .. id .. '\t' .. date)
	return id .. '\t' .. date
end

append('calls', table.concat(arg, ' ', 2, math.min(#arg, 3)))
if command == 'find' then
	for _, tv in ipairs(lines('tvs')) do print(tv) end
	return
end
local print = lines('silent')[1] and command ~= 'check' and function() end or print
local tv
for _, line in ipairs(lines('tvs')) do
	if line:match('[^\t]*$') == host then tv = line end
end
if not tv then fail('Could not reach the TV.') end
if command == 'check' then print((tv:gsub('[^\t]*$', '5.0.1.0')))
elseif command == 'send' then print(store(arg[4]))
elseif command == 'replace' then local new = store(arg[4]); print(new .. '\t' .. remove(arg[5], arg[6]))
elseif command == 'delete' then print(remove(arg[4], arg[5]))
else fail('unknown command') end
