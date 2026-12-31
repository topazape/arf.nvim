-- Keep Snacks-specific placement details out of result and text management.
local M = {}

function M.available()
	local ok, snacks = pcall(require, "snacks")
	if not ok then
		return false, "snacks.nvim is required"
	end
	local env = snacks.image.terminal.env()
	if not env.supported or not env.placeholders then
		return false, "A terminal that supports Snacks inline images is required"
	end
	return true
end

-- Supply the PNG resolution known to the producer before Snacks places it.
function M.prepare(path, dpi)
	assert(type(dpi) == "number" and dpi > 0 and dpi % 1 == 0, "arf.image: dpi must be a positive integer")
	local image = require("snacks").image
	local info = image.convert.convert({ src = path }):tmpfile("png.info")
	if vim.fn.getfsize(info) > 0 then
		return
	end
	local size = image.util.dim(path)
	local metadata = ("PNG %dx%d %dx%d"):format(size.width, size.height, dpi, dpi)
	vim.fn.writefile({ metadata }, info)
end

function M.new(buf, row, path, on_grid, size)
	size = size or require("arf.config").get().image.display
	return require("snacks").image.placement.new(buf, path, {
		pos = { row + 1, 0 },
		range = { row + 1, 0, row + 1, 0 },
		inline = true,
		conceal = false,
		auto_resize = true,
		max_width = size.max_width,
		max_height = size.max_height,
		on_update = function(placement)
			-- Snacks builds the Kitty placeholder grid. Move that grid into our
			-- single output extmark so text and image have an unambiguous order.
			-- eids/ns are internal to Snacks; keep their use confined to this adapter.
			local lines, inline = {}, nil
			for _, id in ipairs(placement.eids) do
				local mark = vim.api.nvim_buf_get_extmark_by_id(buf, placement.ns, id, { details = true })
				local details = mark[3] or {}
				vim.list_extend(lines, details.virt_lines or {})
				inline = details.virt_text or inline
				vim.api.nvim_buf_del_extmark(buf, placement.ns, id)
			end
			placement.eids = {}
			-- Snacks uses virt_text instead of virt_lines for a one-row image.
			if #lines == 0 and inline then
				lines = { inline }
			end
			on_grid(lines)
		end,
	})
end

-- Placement internals are confined to this adapter.
function M.update(image, buf, row)
	image.opts.pos = { row + 1, 0 }
	image.opts.range = { row + 1, 0, row + 1, 0 }
	for _, win in ipairs(vim.fn.win_findbuf(buf)) do
		if vim.api.nvim_win_get_tabpage(win) == vim.api.nvim_get_current_tabpage() then
			image:show()
			break
		end
	end
	image:update()
end

function M.close(image)
	image:close()
end

return M
