-- Run with: nvim --headless -u NONE -l tests/run_all.lua
vim.opt.rtp:prepend(vim.fn.getcwd())
local arf = require("arf")
local expressions = {
	{ first = 1, last = 1, code = "x <- 1" },
	{ first = 2, last = 2, code = "print(x)" },
}
package.loaded["arf.expression"] = {
	all = function()
		return expressions
	end,
}
local callbacks, codes, entries, notices = {}, {}, {}, {}
local cleaned = 0
local widths = {}
local interrupts = 0
package.loaded["arf.session"] = {
	ensure = function(_, cb)
		cb(123)
	end,
	stop = function() end,
}
package.loaded["arf.executor"] = {
	interrupt = function(config, cb)
		assert(config.pid == 123, "interrupt targets the active PID")
		interrupts = interrupts + 1
		cb(true)
	end,
	eval = function(code, config, cb, _, before_eval)
		if before_eval and not before_eval() then
			return
		end
		widths[#widths + 1] = config.output.tibble.width
		codes[#codes + 1] = code
		callbacks[#callbacks + 1] = cb
		return function() end
	end,
}
local results = require("arf.results")
local buf = vim.api.nvim_get_current_buf()
vim.notify = function(message)
	notices[#notices + 1] = message
end
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "x <- 1", "print(x)" })
local function complete(err, elapsed_ms, text)
	local cb = table.remove(callbacks, 1)
	assert(cb)
	cb({
		text = text or "",
		elapsed_ms = elapsed_ms,
		error = err,
		cleanup = function()
			cleaned = cleaned + 1
		end,
	})
	vim.wait(20, function()
		return false
	end)
	entries = results.entries(buf)
end
local function reset()
	arf.clear()
	cleaned = 0
	codes, callbacks, entries, notices = {}, {}, {}, {}
	vim.api.nvim_buf_set_lines(0, 0, -1, false, { "x <- 1", "print(x)" })
end
arf.setup({ output = { tibble = { width = "auto" } } })
vim.wo.number = true
local win = vim.api.nvim_get_current_win()
local expected_width = vim.api.nvim_win_get_width(win) - vim.fn.getwininfo(win)[1].textoff
arf.run_all()
assert(widths[1] == expected_width, "auto uses source text width excluding gutters")
assert(arf.config.output.tibble.width == "auto", "auto resolution preserves config")
assert(#codes == 1)
assert(
	vim.deep_equal(vim.api.nvim_buf_get_lines(0, 0, -1, false), { "x <- 1", "print(x)" }),
	"run-all leaves source lines unchanged"
)
local busy_tick = vim.api.nvim_buf_get_changedtick(0)
arf.run_all()
assert(vim.api.nvim_buf_get_changedtick(0) == busy_tick, "busy request does not edit buffer")
assert(#codes == 1 and #notices == 1, "busy guard")
complete(nil, 142)
assert(#codes == 2 and entries[1].first == 0)
complete(nil, 2430)
assert(
	entries[1].result.elapsed_ms == 142 and entries[2].result.elapsed_ms == 2430,
	"retain separate expression timings"
)
assert(#entries == 2 and entries[2].first == 1)
reset()
arf.run_all()
complete("failure")
assert(#codes == 1 and #entries == 1, "stop on R error")
reset()
arf.run_all()
vim.api.nvim_buf_set_lines(0, 1, 2, false, { "print(2)" })
complete()
assert(#codes == 1 and #entries == 1 and cleaned == 0, "keep completed output before edited range")
reset()
arf.run_all()
vim.api.nvim_buf_set_lines(buf, 0, 1, false, { "x <- 2" })
complete()
assert(#codes == 1 and #entries == 0 and cleaned == 1, "discard edited running range")
reset()
arf.run_all()
vim.api.nvim_buf_set_lines(buf, 0, 0, false, { "# title" })
vim.api.nvim_buf_set_lines(buf, 2, 2, false, { "# note" })
complete()
assert(#codes == 2 and entries[1].first == 1 and entries[2].first == 3, "track both ranges")
vim.api.nvim_buf_set_lines(buf, 0, 1, false, {})
vim.api.nvim_buf_set_lines(buf, 0, 1, false, { "x <- 3" })
complete()
assert(entries[1].stale and entries[2].first == 2 and entries[2].status == "ok")
reset()
vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "title", "a", "b", "text", "c", "d", "e" })
local ranges = { { first = 2, last = 3 }, { first = 5, last = 5 }, { first = 6, last = 6 }, { first = 7, last = 7 } }
arf.run_ranges(0, ranges)
vim.api.nvim_buf_set_lines(buf, 5, 6, false, {})
vim.api.nvim_buf_set_lines(buf, 3, 4, false, { "new", "text" })
complete()
assert(codes[1] == "a\nb" and codes[2] == "c" and entries[2].first == 5)
complete()
assert(#codes == 2 and #entries == 2 and ranges[2].first == 5, "stop at deletion without mutating input")
vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "edited" })
local all = require("arf.expression").all
require("arf.expression").all = function()
	error("explicit ranges must not parse the buffer")
end
results.sync_ranges(buf)
require("arf.expression").all = all
reset()
assert(not pcall(arf.run_ranges, buf, { { first = 1, last = 1 }, { first = 2, last = 3 } }))
assert(#codes == 0, "validate all ranges before submission")
arf.run_ranges(buf, { { first = 1, last = 1, code = "x" }, { first = 1, last = 1, code = "y" } })
complete()
complete()
assert(codes[1] == "x" and codes[2] == "y", "preserve exact code for expressions sharing one line")
reset()
arf.run_all()
arf.clear()
complete()
assert(#codes == 1 and #entries == 0, "stop after clear")
reset()
arf.run_all()
arf.stop()
complete()
assert(#codes == 1 and #entries == 0, "stop invalidates callback")
reset()
arf.run_all()
complete()
complete()
assert(#entries == 2, "can run again after stop")
reset()
arf.run(1)
complete()
arf.run(2)
complete()
assert(
	vim.deep_equal(vim.api.nvim_buf_get_lines(0, 0, -1, false), { "x <- 1", "print(x)" }),
	"single runs leave source lines unchanged, including EOF"
)
reset()
arf.run_all()
arf.interrupt()
arf.interrupt()
assert(interrupts == 1, "duplicate interrupt suppressed")
arf.run_all()
assert(#codes == 1 and #notices == 1, "interrupt keeps busy until completion")
complete()
assert(#codes == 1 and #entries == 1, "interrupt prevents subsequent expressions even if completion races")
reset()
arf.run_all()
complete()
complete()
assert(#entries == 2, "can run again after interrupt")
reset()
arf.setup({ inline = { border = "rounded" } })
local first = { { first = 1, last = 1 } }
assert(not pcall(arf.run_ranges, buf, first, { inline = { border = "invalid" } }))
assert(not pcall(arf.run_ranges, buf, first, { inline = { other = "none" } }))
assert(#codes == 0, "reject invalid display options before execution")
local opts = { inline = { border = "none" } }
arf.run_ranges(buf, first, opts)
opts.inline.border = "double"
complete(nil, 15, "plain")
arf.run_ranges(buf, { { first = 2, last = 2 } })
complete(nil, 20, "framed")
local function check_borders()
	local function lines(entry)
		return vim.api.nvim_buf_get_extmark_by_id(buf, results.namespace, entry.mark, { details = true })[3].virt_lines
	end
	assert(lines(entries[1])[1][1][1] == "plain", "per-run border is captured at submission")
	assert(lines(entries[2])[1][1][1]:find("^╭"), "other results retain rounded borders")
	assert(arf.config.inline.border == "rounded")
end
check_borders()
vim.api.nvim_exec_autocmds("VimResized", {})
vim.wait(30, function()
	return false
end)
check_borders()
reset()
assert(arf.supports_range_validation)
assert(arf.run_ranges(buf, {}) == false)
assert(not pcall(arf.run_ranges, buf, first, { validate = false }))
assert(arf.run_ranges(buf, first, {
	validate = function()
		return false
	end,
}) == false)
assert(#codes == 0 and #results.entries(buf) == 0)
local seen = {}
local queue = { { first = 1, last = 1 }, { first = 2, last = 2 }, { first = 1, last = 1 } }
assert(arf.run_ranges(buf, queue, {
	validate = function(source, index, start, last)
		seen[index] = { source, start, last }
		return index == 1
	end,
}) == true)
assert(arf.run_ranges(buf, first) == false, "busy submission")
vim.api.nvim_buf_set_lines(buf, 0, 0, false, { "title" })
complete()
assert(vim.deep_equal(seen, { { buf, 1, 1 }, { buf, 3, 3 } }))
assert(#codes == 1 and #entries == 1 and entries[1].status == "ok")
assert(arf.run_ranges(buf, first) == true, "validation failure releases the queue")
complete()
print("run-all tests passed")
