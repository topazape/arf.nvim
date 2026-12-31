-- Run all suites in separate Neovim processes to isolate module/process mocks:
-- nvim --headless -u NONE -l tests/run.lua
local suites = {
	"run_all",
	"execution",
	"inspect",
	"objects",
	"object_handler",
	"help",
	"help_navigation",
	"output",
	"results",
	"session",
	"executor",
	"eval_deadline",
	"r_code",
	"expression",
	"display",
	"image",
	"plots",
	"config",
	"documentation",
	"commands",
	"clipboard",
	"float",
	"highlights",
	"signs",
}
local failed = {}
for _, name in ipairs(suites) do
	local result = vim.system({ vim.v.progpath, "--headless", "-u", "NONE", "-l", "tests/" .. name .. ".lua" }, {
		text = true,
		env = { NVIM_LOG_FILE = vim.fn.tempname() },
	}):wait(60000)
	print("[" .. name .. "]\n" .. result.stdout .. result.stderr)
	if result.code ~= 0 then
		failed[#failed + 1] = name
	end
end
assert(#failed == 0, "Failed suites: " .. table.concat(failed, ", "))
print("All " .. #suites .. " suites passed")
