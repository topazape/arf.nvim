-- Run with: nvim --headless -u NONE -l tests/image.lua
vim.opt.rtp:prepend(vim.fn.getcwd())
local image = require("arf").image
local info = vim.fn.tempname()
local reads = 0
local function convert(opts)
	assert(opts.src == "formula.png")
	return {
		tmpfile = function(_, suffix)
			assert(suffix == "png.info")
			return info
		end,
	}
end
local function dim(path)
	assert(path == "formula.png")
	reads = reads + 1
	return { width = 96, height = 48 }
end
package.loaded.snacks = { image = { convert = { convert = convert }, util = { dim = dim } } }

assert(not pcall(image.prepare, "formula.png", 0))
assert(not pcall(image.prepare, "formula.png", 1.5))
image.prepare("formula.png", 144)
assert(vim.fn.readfile(info)[1] == "PNG 96x48 144x144", "write dimensions and resolution")
image.prepare("formula.png", 180)
assert(reads == 1 and vim.fn.readfile(info)[1] == "PNG 96x48 144x144", "reuse existing metadata")
vim.fn.writefile({}, info)
image.prepare("formula.png", 216)
assert(reads == 2 and vim.fn.readfile(info)[1] == "PNG 96x48 216x216", "repair empty metadata")
vim.fn.delete(info)
print("PNG metadata tests passed")
