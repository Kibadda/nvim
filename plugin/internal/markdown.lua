if vim.g.loaded_plugin_markdown then
  return
end

vim.g.loaded_plugin_markdown = 1

vim.api.nvim_create_user_command("MarkdownPreview", function()
  require("me.markdown").toggle()
end, {
  desc = "Toggle a live HTML preview of the current buffer in the browser",
  nargs = 0,
})
