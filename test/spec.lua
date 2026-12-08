-- Test harness for yamb.yazi main.lua
-- Usage: lua test/spec.lua <main.lua> [--expect-legacy]

local main_path = arg[1]
local expect_legacy = arg[2] == "--expect-legacy"

local STATE = {}
local notify_calls = {}
local emit_calls = {}

local function reset()
	STATE = {}
	notify_calls = {}
	emit_calls = {}
end

-- Yazi globals -------------------------------------------------------
local function noop_handle()
	return { drop = function() end }
end

ya = {
	sync = function(fn)
		return function(...)
			return fn(STATE, ...)
		end
	end,
	notify = function(t)
		table.insert(notify_calls, t)
	end,
	emit = function(event, args)
		table.insert(emit_calls, { event = event, args = args })
	end,
	target_family = function()
		return "unix"
	end,
	hide = function()
		return noop_handle()
	end,
	which = function(_)
		return nil
	end,
	input = function(_)
		return nil, 0
	end,
}

ui = {
	hide = function()
		return noop_handle()
	end,
}

Url = function(s)
	return { path = s, scheme = { is_virtual = false } }
end

fs = {
	cha = function(_)
		return nil
	end,
}

cx = {
	active = {
		current = {
			hovered = nil,
		},
	},
}

local M = dofile(main_path)

-- Helpers ------------------------------------------------------------
local function tmp_path()
	local p = os.tmpname()
	os.remove(p)
	return p
end

local function write_file(path, data)
	local f = assert(io.open(path, "wb"))
	f:write(data)
	f:close()
end

local function read_file(path)
	local f = io.open(path, "rb")
	if not f then
		return nil
	end
	local d = f:read("*a")
	f:close()
	return d
end

local function count(t)
	local n = 0
	for _ in pairs(t) do
		n = n + 1
	end
	return n
end

local function check(cond, msg)
	if not cond then
		error(msg or "check failed", 2)
	end
end

local function eq(actual, expected, msg)
	if actual ~= expected then
		error((msg or "value") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual), 2)
	end
end

-- Cases --------------------------------------------------------------
local cases = {}

local function add(name, fn)
	table.insert(cases, { name = name, fn = fn })
end

add("TAB/LF 3 bookmarks unchanged", function()
	local p = tmp_path()
	local data = "a\t/path/a/\tq\nb\t/path/b/\tw\nc\t/path/c/\te\n"
	write_file(p, data)
	reset()
	M.setup(STATE, { path = p })
	eq(count(STATE.bookmarks), 3, "bookmark count")
	eq(STATE.bookmarks["/path/a/"].tag, "a", "a tag")
	eq(STATE.bookmarks["/path/a/"].key, "q", "a key")
	eq(STATE.bookmarks["/path/b/"].tag, "b", "b tag")
	eq(STATE.bookmarks["/path/b/"].key, "w", "b key")
	eq(STATE.bookmarks["/path/c/"].tag, "c", "c tag")
	eq(STATE.bookmarks["/path/c/"].key, "e", "c key")
	eq(read_file(p), data, "file unchanged")
	os.remove(p)
end)

add("CRLF keys have no \\r", function()
	local p = tmp_path()
	local data = "a\t/path/a/\tq\r\nb\t/path/b/\tw\r\nc\t/path/c/\te\r\n"
	write_file(p, data)
	reset()
	M.setup(STATE, { path = p })
	eq(count(STATE.bookmarks), 3, "bookmark count")
	eq(STATE.bookmarks["/path/a/"].key, "q", "a key without CR")
	eq(STATE.bookmarks["/path/b/"].key, "w", "b key without CR")
	eq(STATE.bookmarks["/path/c/"].key, "e", "c key without CR")
	os.remove(p)
end)

add("space-separated lines are invalid", function()
	local p = tmp_path()
	local data = "a       /path/a/       q\nb       /path/b/       w\nc       /path/c/       e\n"
	write_file(p, data)
	reset()
	M.setup(STATE, { path = p })
	eq(count(STATE.bookmarks), 0, "no bookmarks")
	eq(#notify_calls, 1, "one warn notify")
	eq(read_file(p), data, "file unchanged")
	os.remove(p)
end)

add("space-separated path with space is invalid", function()
	local p = tmp_path()
	local data = "a    /path/with space/    q\n"
	write_file(p, data)
	reset()
	M.setup(STATE, { path = p })
	eq(count(STATE.bookmarks), 0, "no bookmarks")
	eq(#notify_calls, 1, "one warn notify")
	eq(read_file(p), data, "file unchanged")
	os.remove(p)
end)

add("comments and blank lines skipped, file unchanged", function()
	local p = tmp_path()
	local data = "# comment\na\t/path/a/\tq\n\n   # indented comment\nb\t/path/b/\tw\n"
	write_file(p, data)
	reset()
	M.setup(STATE, { path = p })
	eq(count(STATE.bookmarks), 2, "bookmark count")
	eq(STATE.bookmarks["/path/a/"].tag, "a", "a tag")
	eq(STATE.bookmarks["/path/b/"].tag, "b", "b tag")
	eq(read_file(p), data, "file unchanged")
	eq(#notify_calls, 0, "no notify")
	os.remove(p)
end)

add("invalid line warns and keeps file", function()
	local p = tmp_path()
	local data = "a\t/path/a/\tq\ngarbage\nb\t/path/b/\tw\n"
	write_file(p, data)
	reset()
	M.setup(STATE, { path = p })
	eq(count(STATE.bookmarks), 2, "bookmark count")
	eq(read_file(p), data, "file unchanged")
	eq(#notify_calls, 1, "one notify")
	eq(notify_calls[1].level, "warn", "warn level")
	check(notify_calls[1].content:find(": 2", 1, true) ~= nil, "notify names line number 2")
	check(notify_calls[1].content:find("will not be changed", 1, true) ~= nil, "notify says file unchanged")
	os.remove(p)
end)

add("missing file is created", function()
	local p = tmp_path()
	reset()
	M.setup(STATE, { path = p })
	check(read_file(p) ~= nil, "file created")
	eq(count(STATE.bookmarks), 0, "no bookmarks")
	os.remove(p)
end)

add("options new path rewrites file (TAB form)", function()
	local p = tmp_path()
	write_file(p, "Old\t/old/\to\n")
	reset()
	M.setup(STATE, {
		path = p,
		bookmarks = { { tag = "New", path = "/new/path/", key = "n" } },
	})
	local d = read_file(p)
	check(d:find("New\t/new/path/\tn", 1, true) ~= nil, "new bookmark written in TAB form")
	check(d:find("Old\t/old/\to", 1, true) ~= nil, "old bookmark kept")
	eq(STATE.bookmarks["/new/path/"].tag, "New", "loaded new bookmark")
	os.remove(p)
end)

add("mixed tab runs", function()
	local p = tmp_path()
	local data = "tag\t\t/path/\tk\n"
	write_file(p, data)
	reset()
	M.setup(STATE, { path = p })
	eq(count(STATE.bookmarks), 1, "bookmark count")
	eq(STATE.bookmarks["/path/"].tag, "tag", "tag")
	eq(STATE.bookmarks["/path/"].key, "k", "key")
	os.remove(p)
end)

add("fzf jump uses parsed path", function()
	local p = tmp_path()
	local data = "a\t/path/a/\tq\nb\t/path/b/\tw\n"
	write_file(p, data)
	reset()
	M.setup(STATE, { path = p, cli = "head -n1" })
	M:entry({ args = { "jump_by_fzf" } })
	local found = false
	for _, call in ipairs(emit_calls) do
		if call.event == "cd" and (call.args.path == "/path/a/" or call.args[1] == "/path/a/") then
			found = true
		end
	end
	check(found, "emitted cd /path/a/")
	os.remove(p)
end)

add("readonly: loads config, no file I/O", function()
	local junk = tmp_path()
	local data = "GARBAGE\tnot a bookmark\n"
	write_file(junk, data)
	local missing = tmp_path()
	reset()
	M.setup(STATE, {
		readonly = true,
		path = junk,
		bookmarks = {
			{ tag = "a", path = "/ca/", key = "a" },
			{ tag = "b", path = "/cb/", key = "b" },
			{ tag = "c", path = "/cc/", key = "c" },
		},
	})
	eq(count(STATE.bookmarks), 3, "3 loaded")
	eq(STATE.bookmarks["/ca/"].tag, "a", "a tag")
	eq(STATE.bookmarks["/cb/"].key, "b", "b key")
	eq(read_file(junk), data, "junk file unchanged")
	reset()
	M.setup(STATE, {
		readonly = true,
		path = missing,
		bookmarks = { { tag = "a", path = "/ca/", key = "a" } },
	})
	check(read_file(missing) == nil, "missing path not created")
	os.remove(junk)
end)

add("readonly: invalid items skipped and named", function()
	local p = tmp_path()
	reset()
	M.setup(STATE, {
		readonly = true,
		path = p,
		bookmarks = {
			{ tag = "ok", path = "/ok/", key = "o" },
			{ tag = "nopath", key = "x" },
			{ tag = "", path = "/emptytag/", key = "y" },
			{ tag = "badkey", path = "/badkey/", key = "zz" },
			{ tag = "dupkey", path = "/dupkey/", key = "o" },
			{ tag = "duppath", path = "/ok/", key = "q" },
		},
	})
	eq(count(STATE.bookmarks), 1, "only valid loaded")
	eq(STATE.bookmarks["/ok/"].tag, "ok", "ok tag")
	eq(#notify_calls, 1, "one notify")
	eq(notify_calls[1].level, "warn", "warn level")
	local c = notify_calls[1].content
	check(c:find("#2", 1, true) ~= nil, "names #2")
	check(c:find("#3", 1, true) ~= nil, "names #3")
	check(c:find("#4", 1, true) ~= nil, "names #4")
	check(c:find("#5", 1, true) ~= nil, "names #5")
	check(c:find("#6", 1, true) ~= nil, "names #6")
	check(c:find("duplicate key 'o'", 1, true) ~= nil, "duplicate key message")
	check(c:find("duplicate path '/ok/'", 1, true) ~= nil, "duplicate path message")
end)

add("readonly: jump_by_fzf uses config and removes temp", function()
	local recorded = {}
	local real_tmpname = os.tmpname
	os.tmpname = function()
		local n = real_tmpname()
		table.insert(recorded, n)
		return n
	end
	reset()
	local ok, err = pcall(function()
		M.setup(STATE, {
			readonly = true,
			cli = "head -n1",
			bookmarks = {
				{ tag = "b", path = "/bbb/", key = "b" },
				{ tag = "a", path = "/aaa/", key = "a" },
			},
		})
		M:entry({ args = { "jump_by_fzf" } })
	end)
	os.tmpname = real_tmpname
	check(ok, tostring(err))
	check(#recorded >= 1, "os.tmpname was used")
	check(read_file(recorded[#recorded]) == nil, "temp file removed")
	local found = false
	for _, call in ipairs(emit_calls) do
		if call.event == "cd" and (call.args.path == "/bbb/" or call.args[1] == "/bbb/") then
			found = true
		end
	end
	check(found, "emitted cd /bbb/")
end)

add("readonly: save and delete_all blocked before prompts", function()
	local p = tmp_path()
	write_file(p, "keep\n")
	local input_calls = 0
	local real_input = ya.input
	ya.input = function()
		input_calls = input_calls + 1
		return nil, 0
	end
	reset()
	M.setup(STATE, { readonly = true, path = p, bookmarks = { { tag = "a", path = "/a/", key = "a" } } })
	M:entry({ args = { "save" } })
	M:entry({ args = { "delete_all" } })
	ya.input = real_input
	eq(input_calls, 0, "no input prompts")
	eq(#notify_calls, 2, "two warns")
	for _, n in ipairs(notify_calls) do
		eq(n.level, "warn", "warn level")
		check(n.content:find("read-only", 1, true) ~= nil, "read-only message")
	end
	eq(read_file(p), "keep\n", "file not written")
	os.remove(p)
end)

add("file mode: option item without key does not crash", function()
	local p = tmp_path()
	reset()
	local ok, err = pcall(function()
		M.setup(STATE, { path = p, bookmarks = { { tag = "nokey", path = "/nokey/" } } })
	end)
	check(ok, tostring(err))
	eq(STATE.bookmarks["/nokey/"].tag, "nokey", "loaded")
	os.remove(p)
end)

add("invalid lines block rewrite with new option", function()
	local p = tmp_path()
	local data = "a\t/path/a/\tq\ngarbage\n"
	write_file(p, data)
	reset()
	M.setup(STATE, { path = p, bookmarks = { { tag = "New", path = "/new/", key = "n" } } })
	eq(read_file(p), data, "file unchanged")
	eq(STATE.bookmarks["/new/"].tag, "New", "option loaded in memory")
	eq(STATE.bookmarks["/path/a/"].tag, "a", "file line loaded in memory")
	os.remove(p)
end)

add("invalid lines block save/delete in file mode", function()
	local p = tmp_path()
	local data = "a\t/path/a/\tq\ngarbage\n"
	write_file(p, data)
	local input_calls, which_calls = 0, 0
	local real_input, real_which = ya.input, ya.which
	ya.input = function()
		input_calls = input_calls + 1
		return nil, 0
	end
	ya.which = function()
		which_calls = which_calls + 1
		return nil
	end
	reset()
	M.setup(STATE, { path = p })
	local before = read_file(p)
	local setup_notifies = #notify_calls
	M:entry({ args = { "save" } })
	M:entry({ args = { "delete_by_key" } })
	M:entry({ args = { "delete_all" } })
	ya.input, ya.which = real_input, real_which
	eq(input_calls, 0, "no input prompts")
	eq(which_calls, 0, "no which prompt")
	eq(read_file(p), before, "file unchanged")
	local notsaved = 0
	for i = setup_notifies + 1, #notify_calls do
		check(notify_calls[i].content:find("Not saved", 1, true) ~= nil, "Not saved message")
		notsaved = notsaved + 1
	end
	eq(notsaved, 3, "three Not saved warns")
	os.remove(p)
end)

add("readonly blocks rename and delete actions", function()
	reset()
	local input_calls, which_calls, popen_calls = 0, 0, 0
	local real_input, real_which, real_popen = ya.input, ya.which, io.popen
	ya.input = function()
		input_calls = input_calls + 1
		return nil, 0
	end
	ya.which = function()
		which_calls = which_calls + 1
		return nil
	end
	io.popen = function()
		popen_calls = popen_calls + 1
		return nil
	end
	M.setup(STATE, { readonly = true, cli = "head -n1", bookmarks = { { tag = "a", path = "/a/", key = "a" } } })
	local n0 = #notify_calls
	M:entry({ args = { "rename_by_key" } })
	M:entry({ args = { "rename_by_fzf" } })
	M:entry({ args = { "delete_by_key" } })
	M:entry({ args = { "delete_by_fzf" } })
	ya.input, ya.which, io.popen = real_input, real_which, real_popen
	eq(input_calls, 0, "no input prompt")
	eq(which_calls, 0, "no which prompt")
	eq(popen_calls, 0, "no fzf")
	eq(#notify_calls - n0, 4, "four read-only warns")
	for i = n0 + 1, #notify_calls do
		check(notify_calls[i].content:find("read-only", 1, true) ~= nil, "read-only message")
	end
end)

add("readonly validation: utf8 key, numeric key, non-table, map", function()
	reset()
	M.setup(STATE, {
		readonly = true,
		bookmarks = {
			{ tag = "umlaut", path = "/u/", key = "ä" },
			{ tag = "num", path = "/n/", key = 7 },
			"x",
		},
	})
	eq(STATE.bookmarks["/u/"].key, "ä", "utf8 key accepted")
	eq(STATE.bookmarks["/n/"].key, "7", "numeric key stringified")
	eq(count(STATE.bookmarks), 2, "two valid items")
	eq(#notify_calls, 1, "one notify")
	check(notify_calls[1].content:find("#3: not a table", 1, true) ~= nil, "non-table named")
	reset()
	M.setup(STATE, {
		readonly = true,
		bookmarks = { ["/a/"] = { tag = "a", path = "/a/", key = "a" } },
	})
	eq(count(STATE.bookmarks), 0, "map yields no bookmarks")
	eq(#notify_calls, 1, "one notify")
	check(notify_calls[1].content:find("must be a list", 1, true) ~= nil, "list warning")
end)

add("TAB empty path invalid, leading spaces trimmed", function()
	local p = tmp_path()
	local data = "a\t\t\tk\na\t  /p/\tk\n"
	write_file(p, data)
	reset()
	M.setup(STATE, { path = p })
	eq(count(STATE.bookmarks), 1, "one valid")
	eq(STATE.bookmarks["/p/"].tag, "a", "path trimmed")
	eq(STATE.bookmarks["/p/"].key, "k", "key")
	eq(read_file(p), data, "file unchanged")
	eq(#notify_calls, 1, "one warn")
	check(notify_calls[1].content:find(": 1", 1, true) ~= nil, "names line 1")
	os.remove(p)
end)

add("fzf temp open failure notifies and skips fzf", function()
	local real_tmp, real_popen = os.tmpname, io.popen
	local popen_calls = 0
	os.tmpname = function()
		return "/nonexistent-yamb-dir/tmp.txt"
	end
	io.popen = function()
		popen_calls = popen_calls + 1
		return nil
	end
	reset()
	M.setup(STATE, { readonly = true, cli = "head -n1", bookmarks = { { tag = "a", path = "/a/", key = "a" } } })
	local n0 = #notify_calls
	M:entry({ args = { "jump_by_fzf" } })
	os.tmpname, io.popen = real_tmp, real_popen
	eq(popen_calls, 0, "no io.popen")
	eq(#notify_calls - n0, 1, "one notify")
	eq(notify_calls[#notify_calls].level, "error", "error level")
	check(notify_calls[#notify_calls].content:find("Cannot create temp file", 1, true) ~= nil, "message")
end)

-- Runner -------------------------------------------------------------
local failed = 0
for i, case in ipairs(cases) do
	local ok, err = pcall(case.fn)
	if ok then
		print(string.format("case %d: PASS  %s", i, case.name))
	else
		failed = failed + 1
		print(string.format("case %d: FAIL  %s -- %s", i, case.name, tostring(err)))
	end
end

local passed = #cases - failed
print(string.format("%d/%d cases passed", passed, #cases))

if expect_legacy then
	os.exit(0)
end
os.exit(failed == 0 and 0 or 1)
