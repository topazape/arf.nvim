local M = {}
local function evaluate(codes, result, start, discard, valid, before_eval)
	return require("arf.execution").run(
		codes,
		{ result = result, start = start, discard = discard, valid = valid, before_eval = before_eval }
	)
end

local function source_validity(buf)
	local tick = vim.api.nvim_buf_get_changedtick(buf)
	local results = require("arf.results")
	local generation = results.generation(buf)
	return function()
		return vim.api.nvim_buf_is_loaded(buf)
			and vim.api.nvim_buf_get_changedtick(buf) == tick
			and results.generation(buf) == generation
	end
end

local function run_ranges(buf, ranges, explicit, border, validate)
	if #ranges == 0 then
		vim.notify("arf: No executable R expressions in the buffer", vim.log.levels.WARN)
		return false
	end
	local results = require("arf.results")
	local codes, pending = {}, {}
	local count = vim.api.nvim_buf_line_count(buf)
	for i, range in ipairs(ranges) do
		local first, last = range.first, range.last
		assert(
			type(first) == "number"
				and first % 1 == 0
				and type(last) == "number"
				and last % 1 == 0
				and first >= 1
				and first <= last
				and last <= count,
			"arf: invalid line range " .. i
		)
		local code = range.code
		if code == nil then
			code = table.concat(vim.api.nvim_buf_get_lines(buf, first - 1, last, true), "\n")
		end
		assert(type(code) == "string", "arf: expected R source text for range " .. i)
		codes[i] = code
		pending[i] = { first = first - 1, last = last - 1 }
	end

	local running
	local function valid()
		return vim.api.nvim_buf_is_loaded(buf) and (not running or not running.disposed)
	end
	local function before_eval(index)
		if validate(buf, index, running.first + 1, running.last + 1) ~= true then
			vim.notify("arf: Stopped before an invalid range", vim.log.levels.WARN)
			return false
		end
		return true
	end
	return evaluate(codes, function(result, index)
		if not valid() then
			result.cleanup()
			return false
		end
		results.put(buf, running.first, running.last, result, explicit, border)
		if result.error then
			vim.notify("arf: " .. result.error, vim.log.levels.ERROR)
			return false
		end
		if pending[index + 1] and pending[index + 1].changed then
			vim.notify("arf: Stopped before an edited range", vim.log.levels.WARN)
			return false
		end
	end, function(index)
		local range = pending[index]
		running = results.start(buf, range.first, range.last)
		-- Only the active entry owns the queue, so cancellation drops it too.
		running.pending = pending
		running.index = index
	end, function()
		results.cancel(buf, running)
	end, valid, validate and before_eval)
end

function M.run_ranges(buf, ranges, opts)
	if buf == 0 then
		buf = vim.api.nvim_get_current_buf()
	end
	assert(vim.api.nvim_buf_is_loaded(buf), "arf: expected a loaded buffer")
	assert(vim.islist(ranges), "arf: expected a list of ranges")
	return run_ranges(buf, ranges, true, require("arf.config").range_border(opts), opts and opts.validate)
end

function M.run(first, last)
	local buf = vim.api.nvim_get_current_buf()
	if first ~= nil then
		return M.run_ranges(buf, { { first = first, last = last or first } })
	end
	local expression, err = require("arf.expression").current(buf)
	if not expression then
		return vim.notify("arf: " .. err, vim.log.levels.WARN)
	end
	run_ranges(buf, { expression })
end

function M.run_all()
	local buf = vim.api.nvim_get_current_buf()
	local expressions, err = require("arf.expression").all(buf)
	if not expressions then
		return vim.notify("arf: " .. err, vim.log.levels.WARN)
	end
	run_ranges(buf, expressions)
end

function M.copy_plot()
	local path = require("arf.results").latest_plot()
	if not path then
		return vim.notify("arf: No saved plot to copy", vim.log.levels.WARN)
	end
	require("arf.clipboard").copy(path)
end

function M.clear(buf)
	if not buf or buf == 0 then
		buf = vim.api.nvim_get_current_buf()
	end
	return require("arf.results").clear(buf)
end

function M.output()
	local buf = vim.api.nvim_get_current_buf()
	local row = vim.api.nvim_win_get_cursor(0)[1] - 1
	local entry = require("arf.results").at(buf, row)
	if entry then
		if entry.status == "running" then
			return vim.notify("arf: R is running", vim.log.levels.WARN)
		end
		local lines = require("arf.output").full_lines(entry.result)
		if entry.stale then
			require("arf.output").stale(lines)
		end
		return require("arf.float").open(
			"arf output",
			lines,
			vim.tbl_extend("force", require("arf.config").get().float_window, { owner = buf })
		)
	end
	vim.notify("arf: No saved execution result at the cursor position", vim.log.levels.WARN)
end

---@class arf.InspectOpts
---@field title? string Complete float title; defaults to function(object).

---@param fn string R function name or package::function.
---@param opts? arf.InspectOpts
local function inspect_name(fn, opts, name)
	if opts ~= nil and type(opts) ~= "table" then
		return vim.notify("arf: inspect options must be a table", vim.log.levels.ERROR)
	end
	opts = opts or {}
	if opts.title ~= nil and (type(opts.title) ~= "string" or opts.title:find("[%c]")) then
		return vim.notify("arf: inspect title must be a string without control characters", vim.log.levels.ERROR)
	end
	local inspect = require("arf.inspect")
	local global_only = name ~= nil
	name = name or inspect.object()
	if not name then
		return vim.notify("arf: Place the cursor on an R object name", vim.log.levels.WARN)
	end
	local code, err = inspect.code(fn, name, global_only)
	if not code then
		return vim.notify("arf: " .. err, vim.log.levels.ERROR)
	end
	-- Capture the title now, independently of later changes to the caller's options.
	local display_fn = type(fn) == "table" and "inspect" or (fn == "base::summary" and "summary" or fn)
	local title = opts.title or (display_fn .. "(" .. (global_only and vim.fn.strtrans(name) or name) .. ")")
	local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
	local valid = source_validity(buf)
	evaluate({ code }, function(result)
		-- Inspection is text-only; release any captured plots as well.
		result.cleanup()
		-- Discard stale results and do not steal focus after a window/buffer change.
		if
			valid()
			and vim.api.nvim_win_is_valid(win)
			and vim.api.nvim_get_current_win() == win
			and vim.api.nvim_win_get_buf(win) == buf
		then
			local shown, show_error = pcall(inspect.show, title, result, buf)
			if not shown then
				vim.notify("arf: " .. tostring(show_error), vim.log.levels.ERROR)
			end
		end
	end, nil, nil, valid)
end

function M.inspect(fn, opts)
	return inspect_name(fn, opts)
end

local objects_generation = 0

function M.cancel_objects()
	objects_generation = objects_generation + 1
end

function M.objects()
	objects_generation = objects_generation + 1
	local generation = objects_generation
	local objects = require("arf.objects")
	local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
	local function valid()
		return generation == objects_generation
			and vim.api.nvim_win_is_valid(win)
			and vim.api.nvim_get_current_win() == win
			and vim.api.nvim_win_get_buf(win) == buf
	end
	require("arf.execution").request(objects.fetch, {
		valid = valid,
		result = function(items)
			-- Release the execution guard before a synchronous select callback can
			-- start the chosen inspection.
			vim.schedule(function()
				if not valid() then
					return
				end
				local name_width = 0
				for _, item in ipairs(items) do
					name_width = math.max(name_width, vim.fn.strdisplaywidth(vim.fn.strtrans(item.name)))
				end
				vim.ui.select(items, {
					prompt = "R object:",
					format_item = function(item)
						local name = vim.fn.strtrans(item.name)
						local metadata = {}
						if item.class ~= "" then
							metadata[#metadata + 1] = vim.fn.strtrans(item.class)
						end
						if item.size ~= "" then
							metadata[#metadata + 1] = item.size
						end
						if #metadata == 0 then
							return name
						end
						return name
							.. string.rep(" ", name_width - vim.fn.strdisplaywidth(name) + 2)
							.. "("
							.. table.concat(metadata, " · ")
							.. ")"
					end,
				}, function(item)
					if not item or not valid() then
						return
					end
					vim.ui.select({ "summary", "print" }, { prompt = "Inspect with:" }, function(action)
						if action and valid() then
							inspect_name("base::" .. action, nil, item.name)
						end
					end)
				end)
			end)
		end,
	})
end

return M
